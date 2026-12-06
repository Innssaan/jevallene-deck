//! TLS WebSocket server implementing ../PROTOCOL.md.
use crate::macros;
use crate::store::{random_hex, Identity, Result, Store};
use futures_util::{SinkExt, StreamExt};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use serde::Serialize;
use serde_json::{json, Value};
use std::{
    collections::{HashMap, VecDeque},
    net::IpAddr,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::{Duration, Instant},
};
use tokio::{net::TcpListener, sync::Semaphore, time::timeout};
use tokio_rustls::TlsAcceptor;
use tokio_tungstenite::tungstenite::{protocol::WebSocketConfig, Message};

const OFFER_TTL: Duration = Duration::from_secs(120);
const FAIL_WINDOW: Duration = Duration::from_secs(600);
const MAX_FAILS: usize = 5;
const RATE_PER_SEC: f64 = 20.0;
const BURST: f64 = 50.0;
const SEEN_IDS: usize = 256;
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);
const IDLE_TIMEOUT: Duration = Duration::from_secs(35);
const MAX_CONNECTIONS: usize = 32;
/// Large enough for a deck with the user's own button pictures.
const MAX_FRAME: usize = 4 * 1024 * 1024;
const MAX_MACROS: usize = 4;
/// The phone refuses to save more than this; the PC editor is held to the same.
pub const MAX_DECK: usize = 3_500_000;

type Outcome = std::result::Result<Value, String>;
/// Everything that touches Windows goes through this, so tests can replace it.
pub type Executor = Box<dyn Fn(&str, &Value) -> Outcome + Send + Sync>;

#[derive(Clone, Serialize)]
pub struct Offer {
    pub token: String,
    pub pin: String,
    #[serde(skip)]
    created: Instant,
    #[serde(skip)]
    fails: usize,
}

struct DeviceState {
    tokens: f64,
    refilled: Instant,
    seen: VecDeque<String>,
}

#[derive(Default)]
struct Guard {
    offer: Option<Offer>,
    fails: HashMap<IpAddr, Vec<Instant>>,
    devices: HashMap<String, DeviceState>,
}

struct Running {
    device: String,
    cancel: Arc<AtomicBool>,
    steps: Value,
}

#[derive(Default)]
struct Live {
    /// Per owner (a device or a macro run): the actions that let go of what it is holding.
    held: HashMap<String, Vec<(String, Value)>>,
    macros: HashMap<u64, Running>,
    macro_errors: HashMap<String, String>,
    /// Open, signed-in connections per device.
    online: HashMap<String, usize>,
}

pub struct Agent {
    pub store: Mutex<Store>,
    guard: Mutex<Guard>,
    live: Mutex<Live>,
    runs: AtomicU64,
    /// Counts deck changes, so an out-of-date phone or PC window cannot overwrite a newer deck.
    deck_rev: AtomicU64,
    /// What the last Discord action did, shown in the PC window so a failure is visible without the phone.
    pub discord_last: Mutex<String>,
    exec: Executor,
}

struct MacroHost<'a> {
    agent: &'a Agent,
    device: &'a str,
    owner: &'a str,
}

impl macros::Host for MacroHost<'_> {
    fn action(&mut self, action: &str, args: &Value) -> std::result::Result<(), String> {
        if !self.agent.store.lock().unwrap().has_device(self.device) {
            return Err("device revoked".into());
        }
        self.agent.perform(self.owner, self.device, action, args).map(|_| ())
    }

    fn active_app(&self) -> String {
        self.agent.active_app()
    }
}

impl Agent {
    pub fn new(store: Store, exec: Executor) -> Arc<Agent> {
        Arc::new(Agent {
            store: Mutex::new(store),
            guard: Mutex::default(),
            live: Mutex::default(),
            runs: AtomicU64::new(0),
            deck_rev: AtomicU64::new(1),
            discord_last: Mutex::new(String::new()),
            exec,
        })
    }

    /// The stored deck (null before the first save) and its revision.
    pub fn deck(&self) -> (Value, u64) {
        let store = self.store.lock().unwrap();
        let deck = store.deck().and_then(|d| serde_json::from_str(&d).ok()).unwrap_or(Value::Null);
        (deck, self.deck_rev.load(Ordering::SeqCst))
    }

    /// `base` is the revision the change was made from; a stale one is refused.
    pub fn set_deck(&self, deck: &Value, base: Option<u64>) -> std::result::Result<u64, String> {
        if !(deck["pages"].is_array() || deck["profiles"].is_array()) {
            return Err("invalid deck".into());
        }
        let text = deck.to_string();
        if text.len() > MAX_DECK {
            return Err("deck terlalu besar".into());
        }
        // The store lock also keeps the check and the write together.
        let store = self.store.lock().unwrap();
        if base.is_some_and(|b| b != self.deck_rev.load(Ordering::SeqCst)) {
            return Err("deck sudah diubah di tempat lain".into());
        }
        store.set_deck(&text).map_err(|e| e.to_string())?;
        Ok(self.deck_rev.fetch_add(1, Ordering::SeqCst) + 1)
    }

    /// A Discord action. The application credentials and the token are the PC's; a refreshed token is saved.
    pub fn discord(&self, action: &str, args: &Value) -> Outcome {
        let (id, secret, token) = self.store.lock().unwrap().discord();
        let mut full = args.as_object().cloned().unwrap_or_default();
        full.insert("clientId".into(), json!(id));
        full.insert("clientSecret".into(), json!(secret));
        full.insert("token".into(), token);
        let result = (self.exec)(action, &Value::Object(full));
        *self.discord_last.lock().unwrap() = match &result {
            Ok(_) => format!("{action}: berhasil"),
            Err(e) => format!("{action}: {e}"),
        };
        let mut result = result?;
        if let Some(token) = result.as_object_mut().and_then(|o| o.remove("token")) {
            self.store.lock().unwrap().set_discord_token(&token).map_err(|e| e.to_string())?;
        }
        Ok(result)
    }

    pub fn is_online(&self, device: &str) -> bool {
        self.live.lock().unwrap().online.contains_key(device)
    }

    fn connected(self: &Arc<Self>, device: &str) {
        let first = {
            let mut live = self.live.lock().unwrap();
            let first = live.online.is_empty();
            *live.online.entry(device.to_string()).or_default() += 1;
            first
        };
        if first {
            self.phone_audio(true);
        }
    }

    /// With the option on, the PC's default input and output follow whether a phone is connected.
    fn phone_audio(self: &Arc<Self>, cable: bool) {
        if self.store.lock().unwrap().setting("phone_audio").as_deref() != Some("1") {
            return;
        }
        let agent = self.clone();
        std::thread::spawn(move || {
            if !cable {
                // A phone that drops and returns within seconds must not flip the PC's audio back and forth.
                std::thread::sleep(Duration::from_secs(15));
                if !agent.live.lock().unwrap().online.is_empty() {
                    return;
                }
            }
            let [phone_in, phone_out, home_in, home_out] = agent.store.lock().unwrap().phone_audio_devices();
            let (input, output) = if cable { (phone_in, phone_out) } else { (home_in, home_out) };
            let args = json!({ "cable": cable, "input": input, "output": output });
            if let Err(e) = (agent.exec)("audio.profile", &args) {
                eprintln!("could not switch the default audio devices: {e}");
            }
        });
    }

    fn active_app(&self) -> String {
        (self.exec)("app.active", &Value::Null).ok().and_then(|v| v["app"].as_str().map(String::from)).unwrap_or_default()
    }

    fn release(&self, owner: &str) {
        let held = self.live.lock().unwrap().held.remove(owner).unwrap_or_default();
        for (action, args) in held.iter().rev() {
            if let Err(e) = (self.exec)(action, args) {
                eprintln!("could not release {action}: {e}");
            }
        }
    }

    fn stop_macros(&self, device: &str) {
        for run in self.live.lock().unwrap().macros.values().filter(|r| r.device == device) {
            run.cancel.store(true, Ordering::SeqCst);
        }
    }

    /// A lost connection must never leave a key, a button or a macro running.
    fn disconnected(self: &Arc<Self>, device: &str) {
        self.stop_macros(device);
        self.release(device);
        let none_left = {
            let mut live = self.live.lock().unwrap();
            if let Some(count) = live.online.get_mut(device) {
                *count -= 1;
                if *count == 0 {
                    live.online.remove(device);
                }
            }
            live.online.is_empty()
        };
        if none_left {
            self.phone_audio(false);
        }
    }

    fn start_macro(self: &Arc<Self>, device: &str, args: &Value) -> Outcome {
        let steps = args["steps"].clone();
        macros::validate(&steps)?;
        let id = self.runs.fetch_add(1, Ordering::SeqCst) + 1;
        let cancel = Arc::new(AtomicBool::new(false));
        {
            let mut live = self.live.lock().unwrap();
            // "again": "stop" makes a second press of the same key end it.
            if args["again"] == "stop" {
                let mut stopped = false;
                for run in live.macros.values().filter(|r| r.device == device && r.steps == steps) {
                    run.cancel.store(true, Ordering::SeqCst);
                    stopped = true;
                }
                if stopped {
                    return Ok(json!({ "stopped": true }));
                }
            }
            if live.macros.values().filter(|r| r.device == device).count() >= MAX_MACROS {
                return Err("too many macros are running".into());
            }
            live.macros.insert(id, Running { device: device.into(), cancel: cancel.clone(), steps: steps.clone() });
            live.macro_errors.remove(device);
        }
        self.store.lock().unwrap().audit(Some(device), "macro run");
        let (agent, device) = (self.clone(), device.to_string());
        std::thread::spawn(move || {
            let owner = format!("macro:{id}");
            let mut host = MacroHost { agent: &agent, device: &device, owner: &owner };
            let result = macros::run(&steps, &mut host, &cancel);
            agent.release(&owner);
            let mut live = agent.live.lock().unwrap();
            live.macros.remove(&id);
            if let Err(e) = result {
                if e != "stopped" {
                    live.macro_errors.insert(device, e);
                }
            }
        });
        Ok(json!({ "runId": id }))
    }

    /// Called only from the PC UI: opening an offer is the user's authorization to pair.
    pub fn new_offer(&self) -> Offer {
        let mut bytes = [0u8; 4];
        getrandom::fill(&mut bytes).expect("OS random generator failed");
        let pin = format!("{:06}", u32::from_le_bytes(bytes) % 1_000_000);
        let offer = Offer { token: random_hex(16), pin, created: Instant::now(), fails: 0 };
        self.guard.lock().unwrap().offer = Some(offer.clone());
        offer
    }

    fn pair(&self, from: IpAddr, secret: &str, name: &str) -> std::result::Result<(String, String), &'static str> {
        let mut guard = self.guard.lock().unwrap();
        let fails = guard.fails.entry(from).or_default();
        fails.retain(|at| at.elapsed() < FAIL_WINDOW);
        if fails.len() >= MAX_FAILS {
            return Err("locked");
        }
        let ok = guard
            .offer
            .as_ref()
            .is_some_and(|o| o.created.elapsed() < OFFER_TTL && (secret == o.token || secret == o.pin));
        if !ok {
            guard.fails.entry(from).or_default().push(Instant::now());
            if let Some(offer) = guard.offer.as_mut() {
                offer.fails += 1;
                if offer.fails >= MAX_FAILS {
                    guard.offer = None;
                }
            }
            return Err("bad_secret");
        }
        guard.offer = None;
        drop(guard);
        let name: String = name.chars().filter(|c| !c.is_control()).take(40).collect();
        self.store.lock().unwrap().add_device(&name).map_err(|_| "storage")
    }

    /// Ok(None) means a repeated id: acknowledge it, but do not run it again.
    fn command(self: &Arc<Self>, device: &str, id: &str, payload: &Value) -> std::result::Result<Option<Value>, (&'static str, String)> {
        {
            let mut guard = self.guard.lock().unwrap();
            let state = guard.devices.entry(device.to_string()).or_insert_with(|| DeviceState {
                tokens: BURST,
                refilled: Instant::now(),
                seen: VecDeque::new(),
            });
            state.tokens = (state.tokens + state.refilled.elapsed().as_secs_f64() * RATE_PER_SEC).min(BURST);
            state.refilled = Instant::now();
            if state.tokens < 1.0 {
                return Err(("rate_limited", "too many commands".into()));
            }
            state.tokens -= 1.0;
            if state.seen.iter().any(|seen| seen == id) {
                return Ok(None);
            }
            state.seen.push_back(id.to_string());
            if state.seen.len() > SEEN_IDS {
                state.seen.pop_front();
            }
        }
        self.run(device, payload).map(Some).map_err(|e| ("failed", e))
    }

    fn run(self: &Arc<Self>, device: &str, payload: &Value) -> Outcome {
        let action = payload["action"].as_str().ok_or("missing \"action\"")?;
        let args = &payload["args"];
        match action {
            "macro.run" => self.start_macro(device, args),
            "macro.stop" => {
                self.stop_macros(device);
                Ok(json!({}))
            }
            "status" => {
                let app = self.active_app();
                let mut live = self.live.lock().unwrap();
                let running = live.macros.values().filter(|r| r.device == device).count();
                let rev = self.deck_rev.load(Ordering::SeqCst);
                Ok(json!({"app": app, "macros": running, "macroError": live.macro_errors.remove(device), "rev": rev}))
            }
            _ => self.perform(device, device, action, args),
        }
    }

    /// Replaces the phone's sound id with the file and settings the PC holds for it.
    /// Anything path-like sent by the phone is discarded.
    pub fn with_sound(&self, args: &Value) -> Outcome {
        let mut full = serde_json::Map::new();
        for key in ["id", "down", "mode", "op", "index", "fadeIn", "fadeOut"] {
            if !args[key].is_null() {
                full.insert(key.into(), args[key].clone());
            }
        }
        let store = self.store.lock().unwrap();
        let needs_file = !matches!(args["op"].as_str(), Some("remove" | "next" | "clear")) && args["down"] != false;
        if needs_file {
            let id = args["id"].as_str().ok_or("missing \"id\"")?;
            let sound = store.sound(id).ok_or("no such sound")?;
            full.insert("path".into(), json!(sound.path));
            full.insert("volume".into(), json!(sound.volume));
            full.insert("device".into(), json!(sound.device));
            full.insert("monitor".into(), json!(sound.monitor));
        }
        full.insert("streams".into(), json!(store.streams()));
        Ok(Value::Object(full))
    }

    /// One action, from a button or a macro step. `owner` is who gets it released if they vanish.
    fn perform(&self, owner: &str, device: &str, action: &str, args: &Value) -> Outcome {
        let store = || self.store.lock().unwrap();
        // Letting go is always allowed.
        if args["down"] != false {
            if let Some(needed) = permission(action) {
                if !store().allows(device, needed) {
                    return Err(format!("this phone is not allowed to use \"{needed}\""));
                }
            }
        }
        match action {
            "apps.list" => {
                let apps = store().apps().map_err(|e| e.to_string())?;
                // Paths stay on the PC.
                Ok(json!({ "apps": apps.iter()
                    .map(|a| json!({"id": a.id, "name": a.name, "icon": crate::icons::of(&a.path)}))
                    .collect::<Vec<_>>() }))
            }
            // Like apps.list this only reads; ids go out, paths stay here.
            "apps.running" => {
                let apps = store().apps().map_err(|e| e.to_string())?;
                let paths: Vec<&str> = apps.iter().map(|a| a.path.as_str()).collect();
                let answer = (self.exec)("app.running", &json!({ "paths": paths }))?;
                let ids: Vec<_> = apps.iter().enumerate().filter(|(i, _)| answer["running"][i] == true).map(|(_, a)| &a.id).collect();
                Ok(json!({ "ids": ids }))
            }
            "deck.get" => {
                let (deck, rev) = self.deck();
                Ok(json!({ "deck": deck, "rev": rev }))
            }
            "deck.set" => Ok(json!({ "rev": self.set_deck(&args["deck"], args["rev"].as_u64())? })),
            "launch" | "app.close" => {
                let id = args["appId"].as_str().ok_or("missing \"appId\"")?;
                let path = store().app_path(id).ok_or("not in the allowed list")?;
                store().audit(Some(device), &format!("{action} {path}"));
                (self.exec)(action, &json!({ "path": path }))
            }
            "key" | "text.type" | "mouse.click" | "mouse.scroll" | "mouse.move" | "system.status" | "audio.get" | "audio.set" | "audio.device" => {
                (self.exec)(action, args)
            }
            "media.control" | "media.status" => (self.exec)(action, args),
            "system.power" => {
                store().audit(Some(device), &format!("power {}", args["op"].as_str().unwrap_or("?")));
                (self.exec)(action, args)
            }
            "obs.stream" | "obs.record" | "obs.scene" | "obs.source" | "obs.mute" | "obs.status" => {
                // The port and password are the PC's; whatever the phone sends for them is replaced.
                let mut full = args.as_object().cloned().unwrap_or_default();
                let (port, password) = store().obs();
                full.insert("port".into(), json!(port));
                full.insert("password".into(), json!(password));
                (self.exec)(action, &Value::Object(full))
            }
            "discord.mute" | "discord.deafen" | "discord.leave" => self.discord(action, args),
            "sound.list" => {
                let sounds = store().sounds().map_err(|e| e.to_string())?;
                // Paths stay on the PC.
                Ok(json!({ "sounds": sounds.iter().map(|s| json!({"id": s.id, "name": s.name})).collect::<Vec<_>>() }))
            }
            "sound.stop" | "sound.pause" | "sound.status" => (self.exec)(action, args),
            "sound.play" | "sound.queue" => (self.exec)(action, &self.with_sound(args)?),
            "key.hold" | "mouse.hold" | "sound.hold" => {
                let down = args["down"].as_bool().ok_or("missing \"down\"")?;
                let result = if action == "sound.hold" {
                    (self.exec)(action, &self.with_sound(args)?)?
                } else {
                    (self.exec)(action, args)?
                };
                let mut undo = args.clone();
                undo["down"] = json!(false);
                let mut live = self.live.lock().unwrap();
                let held = live.held.entry(owner.to_string()).or_default();
                held.retain(|(a, u)| !(a == action && *u == undo));
                if down {
                    held.push((action.to_string(), undo));
                }
                Ok(result)
            }
            _ => Err("unknown action".into()),
        }
    }
}
/// The permission an action needs; None for reading and for control words.
fn permission(action: &str) -> Option<&'static str> {
    let (group, verb) = action.split_once('.').unwrap_or((action, ""));
    match (group, verb) {
        (_, "status" | "get" | "list") => None,
        ("key" | "mouse" | "text", _) => Some("input"),
        ("system", _) => Some("power"),
        ("launch" | "app", _) => Some("launch"),
        ("audio" | "discord", _) => Some("audio"),
        ("sound", _) => Some("sound"),
        ("obs", _) => Some("obs"),
        ("media", _) => Some("media"),
        ("deck", _) => Some("deck"),
        _ => None,
    }
}

fn frame(id: &str, kind: &str, payload: Value) -> Message {
    Message::text(json!({"v": 1, "id": id, "type": kind, "payload": payload}).to_string())
}

fn error(id: &str, code: &str, message: &str) -> Message {
    frame(id, "error", json!({"code": code, "message": message}))
}

/// Returns the reply and whether the connection must close.
fn handle(agent: &Arc<Agent>, from: IpAddr, device: &mut Option<String>, text: &str) -> (Message, bool) {
    let Ok(msg) = serde_json::from_str::<Value>(text) else {
        return (error("", "bad_message", "not JSON"), true);
    };
    let id = msg["id"].as_str().unwrap_or("");
    let payload = &msg["payload"];
    if msg["v"] != 1 || id.is_empty() || id.len() > 64 || !payload.is_object() {
        return (error(id, "bad_message", "invalid envelope"), true);
    }
    let field = |name: &str| payload[name].as_str().unwrap_or("");
    match (msg["type"].as_str().unwrap_or(""), device.as_deref()) {
        ("ping", _) => {
            let revoked = device.as_deref().is_some_and(|d| !agent.store.lock().unwrap().has_device(d));
            (frame(id, "pong", json!({})), revoked)
        }
        ("pair", None) => match agent.pair(from, field("secret"), field("device")) {
            Ok((device_id, credential)) => {
                (frame(id, "pair.ok", json!({"deviceId": device_id, "credential": credential})), true)
            }
            Err(code) => (error(id, code, "pairing refused"), true),
        },
        ("auth", None) => {
            if agent.store.lock().unwrap().check_device(field("deviceId"), field("credential")) {
                *device = Some(field("deviceId").to_string());
                agent.connected(field("deviceId"));
                (frame(id, "auth.ok", json!({})), false)
            } else {
                (error(id, "unauthorized", "unknown or revoked device"), true)
            }
        }
        ("command", Some(device)) => {
            if !agent.store.lock().unwrap().has_device(device) {
                return (error(id, "unauthorized", "device revoked"), true);
            }
            match agent.command(device, id, payload) {
                Ok(data) => (frame(id, "ack", data.unwrap_or_else(|| json!({}))), false),
                Err((code, message)) => (error(id, code, &message), false),
            }
        }
        _ => (error(id, "unauthorized", "not allowed"), true),
    }
}

pub fn tls_acceptor(identity: &Identity) -> Result<TlsAcceptor> {
    let config = rustls::ServerConfig::builder().with_no_client_auth().with_single_cert(
        vec![CertificateDer::from(identity.cert.clone())],
        PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(identity.key.clone())),
    )?;
    Ok(TlsAcceptor::from(Arc::new(config)))
}

pub async fn serve(agent: Arc<Agent>, acceptor: TlsAcceptor, listener: TcpListener) {
    let slots = Arc::new(Semaphore::new(MAX_CONNECTIONS));
    loop {
        let Ok((tcp, peer)) = listener.accept().await else {
            tokio::time::sleep(Duration::from_millis(200)).await;
            continue;
        };
        let Ok(slot) = slots.clone().try_acquire_owned() else { continue };
        let (agent, acceptor) = (agent.clone(), acceptor.clone());
        tokio::spawn(async move {
            let _slot = slot;
            let limits = WebSocketConfig::default().max_message_size(Some(MAX_FRAME)).max_frame_size(Some(MAX_FRAME));
            let handshake = async {
                let tls = acceptor.accept(tcp).await.ok()?;
                tokio_tungstenite::accept_async_with_config(tls, Some(limits)).await.ok()
            };
            let Ok(Some(mut ws)) = timeout(HANDSHAKE_TIMEOUT, handshake).await else { return };
            let mut device = None;
            let connected = Instant::now();
            loop {
                // Unauthenticated clients get one short window; pings must not extend it.
                let wait = match device {
                    Some(_) => IDLE_TIMEOUT,
                    None => HANDSHAKE_TIMEOUT.saturating_sub(connected.elapsed()),
                };
                let Ok(Some(Ok(message))) = timeout(wait, ws.next()).await else { break };
                let Message::Text(text) = message else { continue };
                let (reply, close) = handle(&agent, peer.ip(), &mut device, text.as_str());
                if ws.send(reply).await.is_err() || close {
                    break;
                }
            }
            if let Some(device) = &device {
                agent.disconnected(device);
            }
            let _ = ws.close(None).await;
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    const IP: IpAddr = IpAddr::V4(std::net::Ipv4Addr::LOCALHOST);

    fn agent() -> (Arc<Agent>, Arc<AtomicUsize>) {
        let runs = Arc::new(AtomicUsize::new(0));
        let counter = runs.clone();
        let exec: Executor = Box::new(move |_, _| {
            counter.fetch_add(1, Ordering::SeqCst);
            Ok(json!({}))
        });
        (Agent::new(Store::in_memory().unwrap(), exec), runs)
    }

    fn say(agent: &Arc<Agent>, device: &mut Option<String>, id: &str, kind: &str, payload: Value) -> (Value, bool) {
        let text = json!({"v": 1, "id": id, "type": kind, "payload": payload}).to_string();
        let (reply, close) = handle(agent, IP, device, &text);
        (serde_json::from_str(reply.to_text().unwrap()).unwrap(), close)
    }

    fn paired(agent: &Arc<Agent>) -> Option<String> {
        let offer = agent.new_offer();
        let (reply, _) = say(agent, &mut None, "p", "pair", json!({"secret": offer.token, "device": "phone"}));
        let mut device = None;
        let (auth, close) = say(agent, &mut device, "a", "auth", reply["payload"].clone());
        assert_eq!((auth["type"].as_str(), close), (Some("auth.ok"), false));
        device
    }

    fn key(agent: &Arc<Agent>, device: &mut Option<String>, id: &str) -> Value {
        say(agent, device, id, "command", json!({"action": "key", "args": {"keys": "a"}})).0
    }

    #[test]
    fn a_stale_deck_never_overwrites_a_newer_one() {
        let (agent, _) = agent();
        let mut device = paired(&agent);
        assert!(agent.is_online(device.as_deref().unwrap()));
        let set = |device: &mut Option<String>, id: &str, rev: u64| {
            say(&agent, device, id, "command", json!({"action": "deck.set", "args": {"deck": {"pages": []}, "rev": rev}})).0
        };
        assert_eq!(set(&mut device, "1", 1)["payload"]["rev"], 2);
        assert_eq!(agent.set_deck(&json!({"pages": [1]}), Some(2)), Ok(3));
        assert_eq!(set(&mut device, "2", 2)["type"], "error");
        assert_eq!(agent.deck().0["pages"][0], 1);
        agent.disconnected(device.as_deref().unwrap());
        assert!(!agent.is_online(device.as_deref().unwrap()));
    }

    #[test]
    fn pressing_again_stops_only_that_macro() {
        let (agent, _) = agent();
        let mut device = paired(&agent);
        let wait = json!([{"action": "delay", "args": {"ms": 5000}}]);
        let mut run = |id: &str, args: Value| say(&agent, &mut device, id, "command", json!({"action": "macro.run", "args": args})).0["payload"].clone();
        assert!(run("1", json!({"steps": wait, "again": "stop"}))["runId"].is_number());
        let other = json!([{"action": "delay", "args": {"ms": 4000}}]);
        assert!(run("2", json!({"steps": other, "again": "stop"}))["runId"].is_number());
        assert_eq!(run("3", json!({"steps": wait, "again": "stop"}))["stopped"], true);
        let live = agent.live.lock().unwrap();
        let cancelled: Vec<bool> = live.macros.values().map(|r| r.cancel.load(std::sync::atomic::Ordering::SeqCst)).collect();
        assert_eq!(cancelled.iter().filter(|c| **c).count(), 1);
    }

    #[test]
    fn nothing_runs_before_auth() {
        let (agent, runs) = agent();
        let (reply, close) = say(&agent, &mut None, "1", "command", json!({"action": "key"}));
        assert_eq!((reply["payload"]["code"].as_str(), close), (Some("unauthorized"), true));
        let (reply, _) = say(&agent, &mut None, "2", "auth", json!({"deviceId": "x", "credential": "y"}));
        assert_eq!(reply["type"], "error");
        assert_eq!(runs.load(Ordering::SeqCst), 0);
    }

    #[test]
    fn offer_is_single_use() {
        let (agent, _) = agent();
        let offer = agent.new_offer();
        assert!(agent.pair(IP, &offer.pin, "a").is_ok());
        assert!(agent.pair(IP, &offer.pin, "b").is_err());
    }

    #[test]
    fn expired_offer_is_refused() {
        let (agent, _) = agent();
        let offer = agent.new_offer();
        agent.guard.lock().unwrap().offer.as_mut().unwrap().created -= OFFER_TTL;
        assert_eq!(agent.pair(IP, &offer.token, "a"), Err("bad_secret"));
    }

    #[test]
    fn five_wrong_guesses_lock_out_and_kill_the_offer() {
        let (agent, _) = agent();
        let offer = agent.new_offer();
        for _ in 0..MAX_FAILS {
            assert_eq!(agent.pair(IP, "nope", "a"), Err("bad_secret"));
        }
        assert_eq!(agent.pair(IP, &offer.pin, "a"), Err("locked"));
        let other: IpAddr = "10.0.0.2".parse().unwrap();
        assert_eq!(agent.pair(other, &offer.pin, "a"), Err("bad_secret"));
    }

    #[test]
    fn repeated_id_runs_once_and_revoked_device_is_cut_off() {
        let (agent, runs) = agent();
        let mut device = paired(&agent);
        assert_eq!(key(&agent, &mut device, "c1")["type"], "ack");
        assert_eq!(key(&agent, &mut device, "c1")["type"], "ack");
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        agent.store.lock().unwrap().revoke_device(device.as_deref().unwrap()).unwrap();
        assert_eq!(key(&agent, &mut device, "c2")["payload"]["code"], "unauthorized");
        assert_eq!(runs.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn holds_and_macros_are_released_when_the_phone_vanishes() {
        let log = Arc::new(Mutex::new(Vec::<String>::new()));
        let seen = log.clone();
        let exec: Executor = Box::new(move |action, args| {
            seen.lock().unwrap().push(format!("{action} {}", args["down"]));
            Ok(json!({}))
        });
        let agent = Agent::new(Store::in_memory().unwrap(), exec);
        let mut device = paired(&agent);
        let hold = json!({"action": "key.hold", "args": {"keys": "w", "down": true}});
        assert_eq!(say(&agent, &mut device, "h", "command", hold).0["type"], "ack");
        let steps = json!([{"action": "mouse.hold", "args": {"button": "left", "down": true}},
                           {"action": "delay", "args": {"ms": 60000}}]);
        let run = json!({"action": "macro.run", "args": {"steps": steps}});
        assert_eq!(say(&agent, &mut device, "m", "command", run).0["type"], "ack");
        let wait = |done: &dyn Fn() -> bool| {
            for _ in 0..200 {
                if done() {
                    return;
                }
                std::thread::sleep(Duration::from_millis(10));
            }
            panic!("timed out");
        };
        wait(&|| log.lock().unwrap().len() == 2);
        agent.disconnected(device.as_deref().unwrap());
        wait(&|| agent.live.lock().unwrap().macros.is_empty());
        let mut done = log.lock().unwrap().clone();
        done.sort();
        assert_eq!(done, ["key.hold false", "key.hold true", "mouse.hold false", "mouse.hold true"]);
    }

    #[test]
    fn sounds_come_from_the_pc_library_never_from_the_phone() {
        let log = Arc::new(Mutex::new(Vec::<Value>::new()));
        let seen = log.clone();
        let exec: Executor = Box::new(move |_, args| {
            seen.lock().unwrap().push(args.clone());
            Ok(json!({}))
        });
        let store = Store::in_memory().unwrap();
        store.add_sound("Horn", "C:\\sounds\\horn.wav").unwrap();
        let id = store.sounds().unwrap()[0].id.clone();
        let agent = Agent::new(store, exec);
        let mut device = paired(&agent);
        let play = json!({"action": "sound.play", "args": {"id": id, "path": "C:\\evil.exe", "device": "x"}});
        assert_eq!(say(&agent, &mut device, "1", "command", play).0["type"], "ack");
        let bad = json!({"action": "sound.play", "args": {"id": "nope", "path": "C:\\evil.exe"}});
        assert_eq!(say(&agent, &mut device, "2", "command", bad).0["type"], "error");
        let log = log.lock().unwrap();
        assert_eq!(log.len(), 1);
        assert_eq!((log[0]["path"].as_str(), log[0]["device"].as_str()), (Some("C:\\sounds\\horn.wav"), None));
    }

    #[test]
    fn denied_permissions_apply_to_buttons_and_macro_steps() {
        let (agent, runs) = agent();
        let mut device = paired(&agent);
        let id = device.clone().unwrap();
        agent.store.lock().unwrap().set_permission(&id, "input", false).unwrap();
        assert_eq!(key(&agent, &mut device, "1")["type"], "error");
        let run = json!({"action": "macro.run", "args": {"steps": [{"action": "key", "args": {"keys": "a"}}]}});
        assert_eq!(say(&agent, &mut device, "2", "command", run).0["type"], "ack");
        std::thread::sleep(Duration::from_millis(200));
        let status = say(&agent, &mut device, "3", "command", json!({"action": "status"})).0;
        assert!(status["payload"]["macroError"].as_str().unwrap().contains("not allowed"));
        // Only the status request's active window lookup reached the executor.
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        agent.store.lock().unwrap().set_permission(&id, "input", true).unwrap();
        assert_eq!(key(&agent, &mut device, "4")["type"], "ack");
    }

    #[test]
    fn power_is_off_until_the_pc_owner_allows_it() {
        let (agent, runs) = agent();
        let mut device = paired(&agent);
        let lock = json!({"action": "system.power", "args": {"op": "lock"}});
        assert_eq!(say(&agent, &mut device, "1", "command", lock.clone()).0["type"], "error");
        assert_eq!(runs.load(Ordering::SeqCst), 0);
        agent.store.lock().unwrap().set_permission(device.as_deref().unwrap(), "power", true).unwrap();
        assert_eq!(say(&agent, &mut device, "2", "command", lock).0["type"], "ack");
        assert_eq!(runs.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn discord_gets_the_pcs_credentials_and_a_new_token_is_kept() {
        let seen = Arc::new(Mutex::new(Value::Null));
        let log = seen.clone();
        let exec: Executor = Box::new(move |_, args| {
            *log.lock().unwrap() = args.clone();
            Ok(json!({"mute": true, "token": {"access_token": "t"}}))
        });
        let agent = Agent::new(Store::in_memory().unwrap(), exec);
        agent.store.lock().unwrap().set_discord("42", "sec").unwrap();
        // Whatever the phone sends for the credentials is replaced.
        let result = agent.discord("discord.mute", &json!({"clientSecret": "phone"})).unwrap();
        assert_eq!(result, json!({"mute": true}));
        assert_eq!(seen.lock().unwrap()["clientSecret"], "sec");
        assert_eq!(agent.store.lock().unwrap().discord().2, json!({"access_token": "t"}));
        assert_eq!(permission("discord.leave"), Some("audio"));
    }

    #[test]
    fn the_pcs_audio_follows_the_phone_only_when_the_option_is_on() {
        let seen = Arc::new(Mutex::new(Vec::new()));
        let log = seen.clone();
        let exec: Executor = Box::new(move |action, args| {
            log.lock().unwrap().push(format!("{action} {}", args["cable"]));
            Ok(json!({}))
        });
        let agent = Agent::new(Store::in_memory().unwrap(), exec);
        paired(&agent);
        std::thread::sleep(Duration::from_millis(100));
        assert!(seen.lock().unwrap().is_empty(), "off by default");

        let agent = {
            let log = seen.clone();
            let exec: Executor = Box::new(move |action, args| {
                log.lock().unwrap().push(format!("{action} {}", args["cable"]));
                Ok(json!({}))
            });
            Agent::new(Store::in_memory().unwrap(), exec)
        };
        agent.store.lock().unwrap().set_setting("phone_audio", "1").unwrap();
        paired(&agent);
        for _ in 0..200 {
            if !seen.lock().unwrap().is_empty() {
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        assert_eq!(*seen.lock().unwrap(), ["audio.profile true"]);
    }

    #[test]
    fn rate_limit_and_allowlist() {
        let (agent, runs) = agent();
        let mut device = paired(&agent);
        let (reply, _) = say(&agent, &mut device, "l", "command", json!({"action": "launch", "args": {"appId": "C:\\Windows\\System32\\cmd.exe"}}));
        assert_eq!(reply["type"], "error");
        assert_eq!(runs.load(Ordering::SeqCst), 0);
        let limited = (0..80).filter(|i| key(&agent, &mut device, &i.to_string())["payload"]["code"] == "rate_limited").count();
        assert!(limited >= 25, "{limited}");
    }
}
