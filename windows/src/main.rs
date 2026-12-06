#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use jevallene_agent::{audio, icons, input, server, sound, store, system};
use serde_json::{json, Value};
use std::{path::Path, sync::Arc};
use tauri::{
    menu::{Menu, MenuItem},
    tray::TrayIconBuilder,
    Manager, State, WindowEvent,
};

const PORT: u16 = 47800;

struct App {
    agent: Arc<server::Agent>,
    fingerprint: String,
    server_error: Option<String>,
    /// Kept alive so the phone can keep finding this PC.
    _discovery: Option<mdns_sd::ServiceDaemon>,
    /// What the last drag and drop did, shown in the window.
    dropped: std::sync::Mutex<String>,
}

/// Announces the PC on the LAN. Only an address hint: the phone still pins the certificate.
fn announce(fingerprint: &str) -> Result<mdns_sd::ServiceDaemon, mdns_sd::Error> {
    let name = std::env::var("COMPUTERNAME").unwrap_or_else(|_| "PC".into());
    let daemon = mdns_sd::ServiceDaemon::new()?;
    let service = mdns_sd::ServiceInfo::new(
        "_jevallene._tcp.local.",
        &name,
        &format!("{name}.local."),
        "",
        PORT,
        &[("fp", fingerprint)][..],
    )?
    .enable_addr_auto();
    daemon.register(service)?;
    Ok(daemon)
}

fn addresses() -> Vec<String> {
    let mut list: Vec<(String, String)> = local_ip_address::list_afinet_netifas()
        .unwrap_or_default()
        .into_iter()
        .filter_map(|(name, ip)| match ip {
            std::net::IpAddr::V4(v4) if v4.is_private() => Some((name, v4.to_string())),
            _ => None,
        })
        .collect();
    // Virtual adapters are rarely what the phone can reach.
    list.sort_by_key(|(name, _)| {
        let n = name.to_lowercase();
        ["virtual", "vethernet", "vmware", "wsl", "tailscale"].iter().any(|v| n.contains(v))
    });
    list.into_iter().map(|(_, ip)| ip).collect()
}

#[tauri::command]
fn overview(app: State<App>) -> Result<Value, String> {
    // Before the store lock: deck() takes it too.
    let rev = app.agent.deck().1;
    let store = app.agent.store.lock().unwrap();
    Ok(json!({
        "fingerprint": app.fingerprint,
        "port": PORT,
        "addresses": addresses(),
        "error": app.server_error,
        "dropped": *app.dropped.lock().unwrap(),
        "autostart": system::autostart(),
        "phoneAudio": store.setting("phone_audio").as_deref() == Some("1"),
        "phoneAudioDevices": store.phone_audio_devices(),
        "inputs": audio::input_names(),
        "devices": store.devices().map_err(|e| e.to_string())?.iter().map(|d| {
            json!({"id": d.id, "name": d.name, "last_seen": d.last_seen, "denied": d.denied, "online": app.agent.is_online(&d.id)})
        }).collect::<Vec<_>>(),
        "deckRev": rev,
        "apps": store.apps().map_err(|e| e.to_string())?,
        "sounds": store.sounds().map_err(|e| e.to_string())?,
        "outputs": audio::output_names(),
        "permissions": store::PERMISSIONS,
        "streams": store.streams(),
        "auditDays": store.audit_days(),
        "obsPort": store.obs().0,
        "obsPasswordSet": !store.obs().1.is_empty(),
        "discordId": store.discord().0,
        "discordSecretSet": !store.discord().1.is_empty(),
        "discordLinked": store.discord().2.is_object(),
        "discordLast": *app.agent.discord_last.lock().unwrap(),
    }))
}

fn text<T>(result: store::Result<T>) -> Result<T, String> {
    result.map_err(|e| e.to_string())
}

#[tauri::command]
fn set_permission(app: State<App>, id: String, permission: String, allowed: bool) -> Result<(), String> {
    text(app.agent.store.lock().unwrap().set_permission(&id, &permission, allowed))
}

#[tauri::command]
fn add_sound(app: State<App>, name: String, path: String) -> Result<(), String> {
    add_to_board(&app, &name, &path)
}

/// A file, or every new audio file in a folder. Used by the form, the pickers and drag and drop.
fn add_to_board(app: &App, name: &str, path: &str) -> Result<(), String> {
    let (name, path) = (name.trim(), path.trim().trim_matches('"'));
    let target = Path::new(path);
    if !target.is_absolute() {
        return Err("Isi path lengkap file suara atau folder.".into());
    }
    let stem = |file: &Path| file.file_stem().and_then(|s| s.to_str()).unwrap_or("suara").to_string();
    if !target.is_dir() {
        sound::probe(path)?;
        let name = if name.is_empty() { stem(target) } else { name.to_string() };
        return text(app.agent.store.lock().unwrap().add_sound(&name, path));
    }
    // A folder: take every audio file that is not on the board yet; unreadable ones are skipped.
    let known: Vec<String> = app.agent.store.lock().unwrap().sounds().map_err(|e| e.to_string())?.into_iter().map(|s| s.path).collect();
    let mut added = 0;
    for file in sound::files_in(target)? {
        let Some(path) = file.to_str() else { continue };
        if known.iter().any(|k| k == path) || sound::probe(path).is_err() {
            continue;
        }
        text(app.agent.store.lock().unwrap().add_sound(&stem(&file), path))?;
        added += 1;
    }
    if added == 0 { Err("Tidak ada file suara baru di folder itu.".into()) } else { Ok(()) }
}

/// Plays the sound on this PC exactly as the phone would, and stops it on a second press.
#[tauri::command]
fn test_sound(app: State<App>, id: String) -> Result<(), String> {
    let args = app.agent.with_sound(&json!({"id": id, "mode": "toggle"}))?;
    sound::execute("sound.play", &args).map(|_| ())
}

/// The Windows "open" window, so no path has to be typed. Async: a dialog must not block the app's main thread.
#[tauri::command]
async fn pick(kind: String) -> Vec<String> {
    let dialog = rfd::FileDialog::new();
    let picked = match kind.as_str() {
        "sounds" => dialog.add_filter("Suara", &sound::AUDIO_TYPES).pick_files().unwrap_or_default(),
        "folder" => dialog.pick_folder().into_iter().collect(),
        "backup" => dialog.add_filter("Cadangan", &["json"]).pick_file().into_iter().collect(),
        _ => dialog.pick_file().into_iter().collect(),
    };
    picked.into_iter().filter_map(|p| p.to_str().map(String::from)).collect()
}

#[tauri::command]
fn set_phone_audio(app: State<App>, on: bool, devices: [String; 4]) -> Result<(), String> {
    let store = app.agent.store.lock().unwrap();
    text(store.set_setting("phone_audio", if on { "1" } else { "0" }))?;
    for (key, name) in ["phone_in", "phone_out", "home_in", "home_out"].into_iter().zip(devices) {
        text(store.set_setting(key, &name))?;
    }
    Ok(())
}

#[tauri::command]
fn set_autostart(on: bool) -> Result<(), String> {
    system::set_autostart(on)
}

/// What the window's deck editor needs. Paths are not part of it.
#[tauri::command]
fn get_deck(app: State<App>) -> Result<Value, String> {
    let (deck, rev) = app.agent.deck();
    let store = app.agent.store.lock().unwrap();
    let apps: Vec<_> = store.apps().map_err(|e| e.to_string())?.iter()
        .map(|a| json!({"id": a.id, "name": a.name, "icon": icons::of(&a.path)}))
        .collect();
    let sounds: Vec<_> = store.sounds().map_err(|e| e.to_string())?.iter().map(|s| json!({"id": s.id, "name": s.name})).collect();
    Ok(json!({"deck": deck, "rev": rev, "apps": apps, "sounds": sounds}))
}

#[tauri::command]
fn save_deck(app: State<App>, deck: Value, rev: u64) -> Result<u64, String> {
    app.agent.set_deck(&deck, Some(rev))
}

/// Asks where to save one page. False if the dialog was closed.
#[tauri::command]
async fn export_page(name: String, page: Value) -> Result<bool, String> {
    let name: String = name.chars().filter(|c| c.is_alphanumeric() || " -_".contains(*c)).collect();
    let Some(path) = rfd::FileDialog::new().add_filter("Halaman", &["json"]).set_file_name(format!("halaman-{name}.json")).save_file() else {
        return Ok(false);
    };
    std::fs::write(path, page.to_string()).map_err(|e| e.to_string())?;
    Ok(true)
}

/// The chosen page file, parsed. The window checks its shape before using it.
#[tauri::command]
async fn import_page() -> Result<Option<Value>, String> {
    let Some(path) = rfd::FileDialog::new().add_filter("Halaman", &["json"]).pick_file() else { return Ok(None) };
    if std::fs::metadata(&path).map_err(|e| e.to_string())?.len() > server::MAX_DECK as u64 {
        return Err("File halaman terlalu besar.".into());
    }
    let text = std::fs::read_to_string(path).map_err(|e| e.to_string())?;
    serde_json::from_str(&text).map(Some).map_err(|_| "Bukan file halaman yang sah.".into())
}

#[tauri::command]
fn update_sound(app: State<App>, id: String, volume: u32, device: Option<String>, monitor: bool) -> Result<(), String> {
    let device = device.filter(|d| !d.is_empty());
    text(app.agent.store.lock().unwrap().update_sound(&id, volume, device.as_deref(), monitor))
}

#[tauri::command]
fn remove_sound(app: State<App>, id: String) -> Result<(), String> {
    text(app.agent.store.lock().unwrap().remove_sound(&id))
}

#[tauri::command]
fn set_options(app: State<App>, streams: u32, audit_days: u32) -> Result<(), String> {
    let store = app.agent.store.lock().unwrap();
    text(store.set_setting("streams", &streams.to_string()))?;
    text(store.set_setting("audit_days", &audit_days.to_string()))?;
    text(store.prune())
}

/// An empty password keeps the stored one.
#[tauri::command]
fn set_obs(app: State<App>, port: u16, password: String) -> Result<(), String> {
    let store = app.agent.store.lock().unwrap();
    let password = if password.is_empty() { store.obs().1 } else { password };
    text(store.set_obs(port, &password))
}

/// An empty secret keeps the stored one.
#[tauri::command]
fn set_discord(app: State<App>, client_id: String, secret: String) -> Result<(), String> {
    let store = app.agent.store.lock().unwrap();
    let secret = if secret.is_empty() { store.discord().1 } else { secret };
    text(store.set_discord(client_id.trim(), secret.trim()))
}

/// Signs in to Discord once. Discord asks the user to press Authorize.
#[tauri::command]
async fn link_discord(app: State<'_, App>) -> Result<(), String> {
    let agent = app.agent.clone();
    tauri::async_runtime::spawn_blocking(move || agent.discord("discord.link", &Value::Null).map(|_| ())).await.map_err(|e| e.to_string())?
}

#[tauri::command]
fn audit_log(app: State<App>) -> Result<Vec<store::AuditEntry>, String> {
    text(app.agent.store.lock().unwrap().audit_log())
}

#[tauri::command]
fn export_backup(app: State<App>) -> Result<String, String> {
    let backup = text(app.agent.store.lock().unwrap().export())?;
    let dir = Path::new(&std::env::var("USERPROFILE").map_err(|e| e.to_string())?).join("Documents").join("Jevallene Deck");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let seconds = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_err(|e| e.to_string())?.as_secs();
    let file = dir.join(format!("backup-{seconds}.json"));
    std::fs::write(&file, serde_json::to_string_pretty(&backup).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    Ok(file.display().to_string())
}

#[tauri::command]
fn import_backup(app: State<App>, path: String) -> Result<usize, String> {
    let raw = std::fs::read_to_string(path.trim().trim_matches('"')).map_err(|e| e.to_string())?;
    let backup: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    text(app.agent.store.lock().unwrap().import(&backup))
}

#[tauri::command]
fn pair_offer(app: State<App>, host: String) -> Result<Value, String> {
    let offer = app.agent.new_offer();
    let payload = json!({"v": 1, "host": host, "port": PORT, "fp": app.fingerprint, "token": offer.token});
    let svg = qrcode::QrCode::new(payload.to_string())
        .map_err(|e| e.to_string())?
        .render::<qrcode::render::svg::Color>()
        .min_dimensions(240, 240)
        .build();
    Ok(json!({"pin": offer.pin, "svg": svg}))
}

#[tauri::command]
fn revoke(app: State<App>, id: String) -> Result<(), String> {
    app.agent.store.lock().unwrap().revoke_device(&id).map_err(|e| e.to_string())
}

#[tauri::command]
fn add_app(app: State<App>, name: String, path: String) -> Result<(), String> {
    let (name, path) = (name.trim(), path.trim().trim_matches('"'));
    if name.is_empty() || !store::allowed_target(path) {
        return Err("Isi nama, lalu path lengkap yang ada di PC ini atau URL http(s).".into());
    }
    app.agent.store.lock().unwrap().add_app(name, path).map_err(|e| e.to_string())
}

#[tauri::command]
fn desktop_shortcuts(handle: tauri::AppHandle) -> Vec<(String, String)> {
    let mut folders: Vec<_> = handle.path().desktop_dir().into_iter().collect();
    folders.extend(std::env::var_os("PUBLIC").map(|p| Path::new(&p).join("Desktop")));
    let start = r"Microsoft\Windows\Start Menu\Programs";
    folders.extend(std::env::var_os("APPDATA").map(|p| Path::new(&p).join(start)));
    folders.extend(std::env::var_os("ProgramData").map(|p| Path::new(&p).join(start)));
    jevallene_agent::icons::shortcuts(&folders)
}

#[tauri::command]
fn remove_app(app: State<App>, id: String) -> Result<(), String> {
    app.agent.store.lock().unwrap().remove_app(&id).map_err(|e| e.to_string())
}

fn start() -> store::Result<App> {
    let dir = Path::new(&std::env::var("APPDATA")?).join("Jevallene Deck");
    std::fs::create_dir_all(&dir)?;
    let identity = store::Identity::load_or_create(&dir)?;
    let agent = server::Agent::new(store::Store::open(&dir.join("deck.db"))?, Box::new(input::execute));
    let acceptor = server::tls_acceptor(&identity)?;
    // Bind now so "port in use" can be shown in the window.
    let server_error = match std::net::TcpListener::bind(("0.0.0.0", PORT)) {
        Ok(listener) => {
            listener.set_nonblocking(true)?;
            let agent = agent.clone();
            tauri::async_runtime::spawn(async move {
                match tokio::net::TcpListener::from_std(listener) {
                    Ok(listener) => server::serve(agent, acceptor, listener).await,
                    Err(e) => eprintln!("server failed: {e}"),
                }
            });
            None
        }
        Err(e) => Some(format!("Port {PORT} tidak bisa dipakai: {e}")),
    };
    let fingerprint = identity.fingerprint();
    let discovery = announce(&fingerprint).map_err(|e| eprintln!("discovery unavailable: {e}")).ok();
    Ok(App { agent, fingerprint, server_error, _discovery: discovery, dropped: Default::default() })
}

fn show(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        let _ = window.set_focus();
    }
}

fn main() {
    tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![
            overview, pair_offer, revoke, add_app, pick, test_sound, set_autostart, set_phone_audio, get_deck, save_deck, export_page, import_page, desktop_shortcuts, remove_app, set_permission, add_sound, update_sound, remove_sound,
            set_options, set_obs, set_discord, link_discord, audit_log, export_backup, import_backup
        ])
        .setup(|app| {
            app.manage(start().map_err(|e| e.to_string())?);
            // The microphone stays the default through unplugging and replugging; "keep_input" empty turns it off.
            let agent = app.state::<App>().agent.clone();
            std::thread::spawn(move || loop {
                let (name, phone_switch) = {
                    let store = agent.store.lock().unwrap();
                    (store.setting("keep_input").unwrap_or_else(|| "Thronmax".into()), store.setting("phone_audio").as_deref() == Some("1"))
                };
                // With the phone-follows option on, that option decides the input instead.
                if !name.is_empty() && !phone_switch {
                    let _ = input::execute("audio.keep", &serde_json::json!({ "input": name }));
                }
                std::thread::sleep(std::time::Duration::from_secs(3));
            });
            // Started by Windows at sign-in: stay in the tray.
            if std::env::args().any(|a| a == "--hidden") {
                if let Some(window) = app.get_webview_window("main") {
                    window.hide()?;
                }
            }
            let open = MenuItem::with_id(app, "open", "Buka", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "Keluar", true, None::<&str>)?;
            TrayIconBuilder::new()
                .icon(app.default_window_icon().cloned().ok_or("missing icon")?)
                .tooltip("Jevallene Deck")
                .menu(&Menu::with_items(app, &[&open, &quit])?)
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "open" => show(app),
                    "quit" => app.exit(0),
                    _ => {}
                })
                .build(app)?;
            Ok(())
        })
        .on_window_event(|window, event| {
            // Sound files or folders dragged onto the window go straight to the soundboard.
            if let WindowEvent::DragDrop(tauri::DragDropEvent::Drop { paths, .. }) = event {
                let app = window.state::<App>();
                let failed: Vec<String> = paths
                    .iter()
                    .filter_map(|path| {
                        let problem = add_to_board(&app, "", path.to_str()?).err()?;
                        Some(format!("{}: {problem}", path.file_name()?.to_string_lossy()))
                    })
                    .collect();
                *app.dropped.lock().unwrap() = if failed.is_empty() {
                    format!("{} item ditambahkan ke Soundboard.", paths.len())
                } else {
                    failed.join(" · ")
                };
            }
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
            }
        })
        .run(tauri::generate_context!())
        .expect("failed to start Jevallene Deck");
}
