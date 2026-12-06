//! Discord through its local RPC pipe, the way Stream Deck's plugin does it: no keybinds, and it
//! works whichever window is in front. The user authorizes this PC once, in Discord.
use serde_json::{json, Value};
use std::{
    fs::{File, OpenOptions},
    io::{Read, Write},
    os::windows::process::CommandExt,
    process::{Command, Stdio},
    sync::mpsc,
    thread,
    time::Duration,
};

type Result<T> = std::result::Result<T, String>;

/// The first command waits for the user to press Authorize in Discord.
// Linking may wait for the user to press Authorize; a button press must answer before the phone gives up (8 s).
const LINK_TIMEOUT: Duration = Duration::from_secs(75);
// A local pipe answers in milliseconds; a longer wait would hold every other button behind it.
const PRESS_TIMEOUT: Duration = Duration::from_millis(1500);
static BUSY: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
/// Where the last Discord conversation stood, so a timeout can say what Discord never answered.
static STAGE: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());
const REDIRECT: &str = "http://127.0.0.1";
const SCOPES: [&str; 3] = ["rpc", "rpc.voice.read", "rpc.voice.write"];
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

struct Rpc<S> {
    io: S,
    nonce: u64,
}

impl<S: Read + Write> Rpc<S> {
    /// Opcodes: 0 handshake, 1 frame, 2 close, 3 ping, 4 pong.
    fn send(&mut self, op: u32, body: &Value) -> Result<()> {
        let body = body.to_string();
        let mut frame = Vec::with_capacity(8 + body.len());
        frame.extend(op.to_le_bytes());
        frame.extend((body.len() as u32).to_le_bytes());
        frame.extend(body.as_bytes());
        self.io.write_all(&frame).and_then(|()| self.io.flush()).map_err(|e| e.to_string())
    }

    fn read(&mut self) -> Result<(u32, Value)> {
        let closed = |e: std::io::Error| format!("Discord closed the connection: {e}");
        let mut head = [0u8; 8];
        self.io.read_exact(&mut head).map_err(closed)?;
        let op = u32::from_le_bytes(head[..4].try_into().unwrap());
        let len = u32::from_le_bytes(head[4..].try_into().unwrap()) as usize;
        if len > 1 << 20 {
            return Err("Discord sent an oversized message".into());
        }
        let mut body = vec![0; len];
        self.io.read_exact(&mut body).map_err(closed)?;
        Ok((op, serde_json::from_slice(&body).map_err(|e| e.to_string())?))
    }

    fn open(io: S, client_id: &str) -> Result<Self> {
        let mut rpc = Rpc { io, nonce: 0 };
        rpc.send(0, &json!({"v": 1, "client_id": client_id}))?;
        loop {
            let (op, msg) = rpc.read()?;
            if op == 2 || msg["evt"] == "ERROR" {
                let why = msg["message"].as_str().or(msg["data"]["message"].as_str()).unwrap_or("check the Client ID");
                return Err(format!("Discord refused the connection: {why}"));
            }
            if msg["evt"] == "READY" {
                return Ok(rpc);
            }
        }
    }

    /// One command and its answer; events that arrive in between are skipped.
    fn call(&mut self, cmd: &str, args: Value) -> Result<Value> {
        *STAGE.lock().unwrap() = cmd.to_string();
        self.nonce += 1;
        let nonce = self.nonce.to_string();
        self.send(1, &json!({"cmd": cmd, "args": args, "nonce": nonce}))?;
        loop {
            let (op, msg) = self.read()?;
            if op == 3 {
                self.send(4, &msg)?;
            } else if msg["nonce"] == nonce.as_str() {
                if msg["evt"] == "ERROR" {
                    return Err(format!("Discord: {}", msg["data"]["message"].as_str().unwrap_or("error")));
                }
                return Ok(msg["data"].clone());
            }
        }
    }
}

/// Signs in with the saved token; if it is gone or expired, refreshes it or asks the user to authorize.
/// Returns the new token when there is one to save.
fn login<S: Read + Write>(
    rpc: &mut Rpc<S>,
    client_id: &str,
    token: &Value,
    exchange: &dyn Fn(&[(&str, &str)]) -> Result<Value>,
) -> Result<Option<Value>> {
    if let Some(access) = token["access_token"].as_str() {
        if rpc.call("AUTHENTICATE", json!({"access_token": access})).is_ok() {
            return Ok(None);
        }
    }
    let refreshed = token["refresh_token"].as_str().and_then(|r| exchange(&[("grant_type", "refresh_token"), ("refresh_token", r)]).ok());
    let fresh = match refreshed {
        Some(fresh) => fresh,
        None => {
            let answer = rpc.call("AUTHORIZE", json!({"client_id": client_id, "scopes": SCOPES}))?;
            let code = answer["code"].as_str().ok_or("Discord gave no authorization code")?;
            exchange(&[("grant_type", "authorization_code"), ("code", code), ("redirect_uri", REDIRECT)])?
        }
    };
    let access = fresh["access_token"].as_str().ok_or("Discord gave no token")?;
    rpc.call("AUTHENTICATE", json!({"access_token": access}))?;
    Ok(Some(fresh))
}

fn act<S: Read + Write>(rpc: &mut Rpc<S>, action: &str, args: &Value) -> Result<Value> {
    match action {
        "discord.mute" | "discord.deafen" => {
            let key = if action == "discord.mute" { "mute" } else { "deaf" };
            let now = rpc.call("GET_VOICE_SETTINGS", json!({}))?[key].as_bool().unwrap_or(false);
            let want = match args["op"].as_str().unwrap_or("toggle") {
                "toggle" => !now,
                "on" => true,
                _ => false,
            };
            rpc.call("SET_VOICE_SETTINGS", json!({ key: want }))?;
            Ok(json!({ key: want }))
        }
        "discord.leave" => {
            rpc.call("SELECT_VOICE_CHANNEL", json!({"channel_id": null, "force": true}))?;
            Ok(json!({}))
        }
        _ => Ok(json!({})), // discord.link: signing in was the whole job
    }
}

fn pipe() -> Result<File> {
    (0..10)
        .find_map(|i| OpenOptions::new().read(true).write(true).open(format!(r"\\.\pipe\discord-ipc-{i}")).ok())
        .ok_or_else(|| "Discord is not running: start the Discord app".into())
}

/// shortcut: the token request goes through curl.exe (part of Windows 10 and later), to avoid an HTTP
/// client dependency for one call every few days; replace it if curl is ever missing.
fn exchange(client_id: &str, secret: &str, extra: &[(&str, &str)]) -> Result<Value> {
    let encode = |s: &str| -> String {
        s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-._~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect()
    };
    let mut form = vec![("client_id", client_id), ("client_secret", secret)];
    form.extend_from_slice(extra);
    let body = form.iter().map(|(k, v)| format!("{k}={}", encode(v))).collect::<Vec<_>>().join("&");
    // The secret goes through stdin, not the command line, where other programs could read it.
    let mut child = Command::new("curl.exe")
        .args(["-sS", "--max-time", "15", "-X", "POST", "https://discord.com/api/oauth2/token", "--data-binary", "@-"])
        .creation_flags(CREATE_NO_WINDOW)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|_| "curl.exe is missing (Windows 10 or later includes it)".to_string())?;
    child.stdin.take().ok_or("no stdin")?.write_all(body.as_bytes()).map_err(|e| e.to_string())?;
    let out = child.wait_with_output().map_err(|e| e.to_string())?;
    let answer: Value = serde_json::from_slice(&out.stdout)
        .map_err(|_| format!("no answer from Discord's sign-in server: {}", String::from_utf8_lossy(&out.stderr).trim()))?;
    if answer["access_token"].is_string() {
        return Ok(answer);
    }
    let why = answer["error_description"].as_str().or(answer["error"].as_str()).unwrap_or("check the Client ID and Secret");
    Err(format!("Discord refused the sign-in: {why}"))
}

fn run(action: &str, args: &Value, client_id: &str, secret: &str) -> Result<Value> {
    *STAGE.lock().unwrap() = "handshake".into();
    let mut rpc = Rpc::open(pipe()?, client_id)?;
    // A token that was just authorized is lost if the action itself then fails; pressing Connect first avoids that.
    let fresh = login(&mut rpc, client_id, &args["token"], &|extra| exchange(client_id, secret, extra))?;
    let mut result = act(&mut rpc, action, args)?;
    if let Some(token) = fresh {
        result["token"] = token;
    }
    Ok(result)
}

/// `args` carries clientId, clientSecret and the saved token, added by the server; the phone never sends them.
pub fn execute(action: &str, args: &Value) -> Result<Value> {
    if !["discord.mute", "discord.deafen", "discord.leave", "discord.link"].contains(&action) {
        return Err(format!("unknown action \"{action}\""));
    }
    if !["toggle", "on", "off"].contains(&args["op"].as_str().unwrap_or("toggle")) {
        return Err("op must be toggle, on or off".into());
    }
    let text = |key: &str| args[key].as_str().filter(|s| !s.is_empty()).map(String::from);
    let (Some(id), Some(secret)) = (text("clientId"), text("clientSecret")) else {
        return Err("Discord is not set up: open the Jevallene Deck window on the PC, section Discord".into());
    };
    let action_name = action;
    let (action, args) = (action.to_string(), args.clone());
    let (send, receive) = mpsc::channel();
    // The pipe has no read timeout, so a stuck Discord is abandoned instead of waited on.
    let press = action != "discord.link";
    // A previous press still stuck on the pipe: say so at once instead of queueing behind it.
    if press && BUSY.swap(true, std::sync::atomic::Ordering::SeqCst) {
        return Err(format!("Discord is stuck at step {}: restart the Discord app", STAGE.lock().unwrap()));
    }
    thread::spawn(move || {
        let result = run(&action, &args, &id, &secret);
        if press {
            BUSY.store(false, std::sync::atomic::Ordering::SeqCst);
        }
        let _ = send.send(result);
    });
    let wait = if action_name == "discord.link" { LINK_TIMEOUT } else { PRESS_TIMEOUT };
    receive.recv_timeout(wait).map_err(|_| format!("Discord did not answer at step {}", STAGE.lock().unwrap()))?
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{net::TcpListener, net::TcpStream};

    /// A stand-in for Discord: answers the handshake and records every command.
    fn fake(muted: bool, accepted_token: &'static str) -> (TcpStream, thread::JoinHandle<Vec<(String, Value)>>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let client = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
        let server = thread::spawn(move || {
            let mut rpc = Rpc { io: listener.accept().unwrap().0, nonce: 0 };
            let mut seen = Vec::new();
            let (op, _) = rpc.read().unwrap();
            assert_eq!(op, 0);
            rpc.send(1, &json!({"cmd": "DISPATCH", "evt": "READY", "data": {}})).unwrap();
            while let Ok((_, msg)) = rpc.read() {
                let cmd = msg["cmd"].as_str().unwrap().to_string();
                let bad = cmd == "AUTHENTICATE" && msg["args"]["access_token"] != accepted_token;
                let data = match cmd.as_str() {
                    "GET_VOICE_SETTINGS" => json!({"mute": muted, "deaf": false}),
                    "AUTHORIZE" => json!({"code": "abc"}),
                    _ => json!({}),
                };
                let evt = if bad { json!("ERROR") } else { Value::Null };
                rpc.send(1, &json!({"cmd": cmd, "data": data, "evt": evt, "nonce": msg["nonce"]})).unwrap();
                seen.push((cmd, msg["args"].clone()));
            }
            seen
        });
        (client, server)
    }

    #[test]
    fn mute_toggles_from_the_current_state_and_a_good_token_needs_no_authorize() {
        let (io, server) = fake(false, "tok");
        let mut rpc = Rpc::open(io, "1").unwrap();
        let no_exchange = |_: &[(&str, &str)]| -> Result<Value> { Err("must not be called".into()) };
        assert!(login(&mut rpc, "1", &json!({"access_token": "tok"}), &no_exchange).unwrap().is_none());
        assert_eq!(act(&mut rpc, "discord.mute", &json!({})).unwrap(), json!({"mute": true}));
        drop(rpc);
        let seen = server.join().unwrap();
        assert_eq!(seen.last().unwrap(), &("SET_VOICE_SETTINGS".to_string(), json!({"mute": true})));
    }

    #[test]
    fn an_expired_token_is_refreshed_and_failing_that_the_user_is_asked() {
        let (io, server) = fake(false, "new");
        let mut rpc = Rpc::open(io, "1").unwrap();
        let exchange = |extra: &[(&str, &str)]| -> Result<Value> {
            match extra[0].1 {
                "refresh_token" => Err("refresh refused".into()),
                _ => Ok(json!({"access_token": "new", "refresh_token": "r2"})),
            }
        };
        let token = json!({"access_token": "old", "refresh_token": "r"});
        let fresh = login(&mut rpc, "1", &token, &exchange).unwrap().unwrap();
        assert_eq!(fresh["access_token"], "new");
        act(&mut rpc, "discord.leave", &json!({})).unwrap();
        drop(rpc);
        let cmds: Vec<_> = server.join().unwrap().into_iter().map(|(c, _)| c).collect();
        assert_eq!(cmds, ["AUTHENTICATE", "AUTHORIZE", "AUTHENTICATE", "SELECT_VOICE_CHANNEL"]);
    }

    #[test]
    fn bad_input_fails_before_touching_discord() {
        let set_up = json!({"clientId": "1", "clientSecret": "s"});
        assert!(execute("discord.explode", &set_up).is_err());
        assert!(execute("discord.mute", &json!({"op": "x", "clientId": "1", "clientSecret": "s"})).is_err());
        assert!(execute("discord.mute", &json!({})).unwrap_err().contains("not set up"));
    }
}
