//! OBS Studio through obs-websocket v5 on this PC. One short connection per command,
//! so there is nothing to reconnect after OBS restarts.
use base64::{engine::general_purpose::STANDARD, Engine};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    net::{Ipv4Addr, SocketAddr, TcpStream},
    time::Duration,
};
use tokio_tungstenite::tungstenite::{client::client, Message, WebSocket};

type Result<T> = std::result::Result<T, String>;

const TIMEOUT: Duration = Duration::from_secs(4);

fn secret(password: &str, salt: &str, challenge: &str) -> String {
    let hash = |text: String| STANDARD.encode(Sha256::digest(text.as_bytes()));
    hash(hash(format!("{password}{salt}")) + challenge)
}

struct Obs(WebSocket<TcpStream>);

impl Obs {
    fn receive(&mut self, op: u64) -> Result<Value> {
        loop {
            let message = self.0.read().map_err(|e| match e.to_string() {
                e if e.contains("closed") => "OBS closed the connection (check the password in Jevallene Deck)".into(),
                e => format!("OBS did not answer: {e}"),
            })?;
            match message {
                Message::Text(text) => {
                    let value: Value = serde_json::from_str(&text).map_err(|e| e.to_string())?;
                    if value["op"] == op {
                        return Ok(value["d"].clone());
                    }
                }
                Message::Close(_) => return Err("OBS refused the connection (check the password in Jevallene Deck)".into()),
                _ => {}
            }
        }
    }

    fn send(&mut self, op: u64, data: Value) -> Result<()> {
        self.0.send(Message::text(json!({"op": op, "d": data}).to_string())).map_err(|e| e.to_string())
    }

    fn connect(port: u16, password: &str) -> Result<Obs> {
        let address = SocketAddr::from((Ipv4Addr::LOCALHOST, port));
        let stream = TcpStream::connect_timeout(&address, TIMEOUT)
            .map_err(|_| "OBS is not reachable: start OBS and enable Tools > WebSocket Server Settings".to_string())?;
        stream.set_read_timeout(Some(TIMEOUT)).and_then(|()| stream.set_write_timeout(Some(TIMEOUT))).map_err(|e| e.to_string())?;
        let (socket, _) = client(format!("ws://127.0.0.1:{port}"), stream).map_err(|e| e.to_string())?;
        let mut obs = Obs(socket);
        let hello = obs.receive(0)?;
        let mut identify = json!({"rpcVersion": 1, "eventSubscriptions": 0});
        let auth = &hello["authentication"];
        if let (Some(salt), Some(challenge)) = (auth["salt"].as_str(), auth["challenge"].as_str()) {
            identify["authentication"] = json!(secret(password, salt, challenge));
        }
        obs.send(1, identify)?;
        obs.receive(2)?;
        Ok(obs)
    }

    fn request(&mut self, kind: &str, data: Value) -> Result<Value> {
        self.send(6, json!({"requestType": kind, "requestId": "1", "requestData": data}))?;
        let reply = self.receive(7)?;
        let status = &reply["requestStatus"];
        if status["result"] == true {
            Ok(reply["responseData"].clone())
        } else {
            Err(status["comment"].as_str().map(String::from).unwrap_or(format!("OBS refused {kind}")))
        }
    }

    fn status(&mut self) -> Result<Value> {
        let stream = self.request("GetStreamStatus", json!({}))?;
        let record = self.request("GetRecordStatus", json!({}))?;
        let scenes = self.request("GetSceneList", json!({}))?;
        let current = scenes["currentProgramSceneName"].clone();
        let items = self.request("GetSceneItemList", json!({"sceneName": current}))?;
        let inputs = self.request("GetInputList", json!({}))?;
        let mut audio = Vec::new();
        for input in inputs["inputs"].as_array().into_iter().flatten() {
            // Inputs without audio refuse this; they are left out rather than shown as broken.
            if let Ok(mute) = self.request("GetInputMute", json!({"inputName": input["inputName"]})) {
                audio.push(json!({"name": input["inputName"], "muted": mute["inputMuted"]}));
            }
        }
        let names = |list: &Value, key: &str| list.as_array().into_iter().flatten().map(|v| v[key].clone()).collect::<Vec<_>>();
        Ok(json!({
            "streaming": stream["outputActive"], "recording": record["outputActive"], "scene": current,
            "scenes": names(&scenes["scenes"], "sceneName"),
            "sources": items["sceneItems"].as_array().into_iter().flatten()
                .map(|i| json!({"name": i["sourceName"], "visible": i["sceneItemEnabled"]})).collect::<Vec<_>>(),
            "inputs": audio,
        }))
    }
}

/// `args` already carries the port and password the PC holds.
pub fn execute(action: &str, args: &Value) -> Result<Value> {
    let text = |name: &str| args[name].as_str().filter(|v| !v.is_empty()).ok_or(format!("missing \"{name}\""));
    // Everything is checked before connecting.
    let plan: Option<(String, Value)> = match action {
        "obs.stream" | "obs.record" => {
            let what = if action == "obs.stream" { "Stream" } else { "Record" };
            let op = match text("op")? {
                "start" => "Start",
                "stop" => "Stop",
                "toggle" => "Toggle",
                _ => return Err("op must be start, stop or toggle".into()),
            };
            Some((format!("{op}{what}"), json!({})))
        }
        "obs.scene" => Some(("SetCurrentProgramScene".into(), json!({"sceneName": text("name")?}))),
        "obs.mute" => {
            let input = text("input")?;
            Some(match &args["mute"] {
                Value::Bool(mute) => ("SetInputMute".into(), json!({"inputName": input, "inputMuted": mute})),
                _ => ("ToggleInputMute".into(), json!({"inputName": input})),
            })
        }
        "obs.source" => {
            text("source")?;
            None
        }
        "obs.status" => None,
        _ => return Err(format!("unknown action \"{action}\"")),
    };
    let mut obs = Obs::connect(args["port"].as_u64().unwrap_or(4455) as u16, args["password"].as_str().unwrap_or(""))?;
    if let Some((kind, data)) = plan {
        obs.request(&kind, data)?;
        return Ok(json!({}));
    }
    if action == "obs.status" {
        return obs.status();
    }
    let scene = match args["scene"].as_str().filter(|s| !s.is_empty()) {
        Some(scene) => json!(scene),
        None => obs.request("GetSceneList", json!({}))?["currentProgramSceneName"].clone(),
    };
    let found = obs.request("GetSceneItemId", json!({"sceneName": scene, "sourceName": text("source")?}))?;
    let item = json!({"sceneName": scene, "sceneItemId": found["sceneItemId"]});
    let visible = match args["visible"].as_bool() {
        Some(visible) => visible,
        None => obs.request("GetSceneItemEnabled", item.clone())?["sceneItemEnabled"] != true,
    };
    let mut change = item;
    change["sceneItemEnabled"] = json!(visible);
    obs.request("SetSceneItemEnabled", change)?;
    Ok(json!({}))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{net::TcpListener, thread};
    use tokio_tungstenite::tungstenite::accept;

    /// A stand-in for OBS: checks the password handshake and records the requests.
    fn fake(password: &'static str) -> (u16, thread::JoinHandle<Vec<Value>>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = thread::spawn(move || {
            let mut ws = accept(listener.accept().unwrap().0).unwrap();
            let hello = json!({"op": 0, "d": {"rpcVersion": 1, "authentication": {"salt": "s", "challenge": "c"}}});
            ws.send(Message::text(hello.to_string())).unwrap();
            let mut seen = Vec::new();
            while let Ok(Message::Text(text)) = ws.read() {
                let msg: Value = serde_json::from_str(&text).unwrap();
                let reply = if msg["op"] == 1 {
                    if msg["d"]["authentication"] != secret(password, "s", "c").as_str() {
                        let _ = ws.close(None);
                        let _ = ws.flush();
                        break;
                    }
                    json!({"op": 2, "d": {}})
                } else {
                    seen.push(msg["d"].clone());
                    let data = match msg["d"]["requestType"].as_str().unwrap() {
                        "GetSceneList" => json!({"currentProgramSceneName": "Main"}),
                        "GetSceneItemId" => json!({"sceneItemId": 7}),
                        "GetSceneItemEnabled" => json!({"sceneItemEnabled": true}),
                        _ => json!({}),
                    };
                    json!({"op": 7, "d": {"requestStatus": {"result": true}, "responseData": data}})
                };
                ws.send(Message::text(reply.to_string())).unwrap();
            }
            seen
        });
        (port, server)
    }

    #[test]
    fn toggles_a_source_after_authenticating() {
        let (port, server) = fake("pw");
        execute("obs.source", &json!({"source": "Cam", "port": port, "password": "pw"})).unwrap();
        let seen = server.join().unwrap();
        let last = seen.last().unwrap();
        assert_eq!(last["requestType"], "SetSceneItemEnabled");
        assert_eq!(last["requestData"], json!({"sceneName": "Main", "sceneItemId": 7, "sceneItemEnabled": false}));
    }

    #[test]
    fn wrong_password_and_bad_args_fail() {
        let (port, server) = fake("pw");
        assert!(execute("obs.record", &json!({"op": "start", "port": port, "password": "no"})).is_err());
        assert!(server.join().unwrap().is_empty());
        assert!(execute("obs.record", &json!({"op": "explode"})).is_err());
        assert!(execute("obs.scene", &json!({})).is_err());
    }
}
