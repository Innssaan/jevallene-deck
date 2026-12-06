//! SQLite data and the TLS identity (private key protected with Windows DPAPI).
use rusqlite::{params, Connection, OptionalExtension};
use serde::Serialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{error::Error, fs, path::Path};
use windows_sys::Win32::{
    Foundation::LocalFree,
    Security::Cryptography::{CryptProtectData, CryptUnprotectData, CRYPT_INTEGER_BLOB},
};

pub type Result<T> = std::result::Result<T, Box<dyn Error + Send + Sync>>;

const AUDIT_DAYS: u32 = 90;
/// What a paired device can be denied (PRD section 8).
pub const PERMISSIONS: [&str; 8] = ["input", "launch", "audio", "sound", "obs", "media", "deck", "power"];

/// A launcher entry is an existing absolute path or an http(s) URL.
pub fn allowed_target(path: &str) -> bool {
    path.starts_with("https://") || path.starts_with("http://") || (Path::new(path).is_absolute() && Path::new(path).exists())
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(text: &str) -> Option<Vec<u8>> {
    (0..text.len()).step_by(2).map(|i| u8::from_str_radix(text.get(i..i + 2)?, 16).ok()).collect()
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    hex(&Sha256::digest(bytes))
}

pub fn random_hex(len: usize) -> String {
    let mut buf = vec![0u8; len];
    getrandom::fill(&mut buf).expect("OS random generator failed");
    hex(&buf)
}

fn dpapi(data: &[u8], protect: bool) -> Result<Vec<u8>> {
    let input = CRYPT_INTEGER_BLOB { cbData: data.len() as u32, pbData: data.as_ptr() as *mut u8 };
    let mut out = CRYPT_INTEGER_BLOB { cbData: 0, pbData: std::ptr::null_mut() };
    // SAFETY: input outlives the call; out is allocated by Windows and freed below.
    unsafe {
        let null = std::ptr::null();
        let ok = if protect {
            CryptProtectData(&input, null as _, null as _, null as _, null as _, 0, &mut out)
        } else {
            CryptUnprotectData(&input, std::ptr::null_mut(), null as _, null as _, null as _, 0, &mut out)
        };
        if ok == 0 {
            return Err(std::io::Error::last_os_error().into());
        }
        let result = std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec();
        LocalFree(out.pbData as _);
        Ok(result)
    }
}

pub struct Identity {
    pub cert: Vec<u8>,
    pub key: Vec<u8>,
}

impl Identity {
    /// Loads the PC certificate, creating it on first run. A damaged identity is an error, never replaced silently.
    pub fn load_or_create(dir: &Path) -> Result<Identity> {
        let (cert_path, key_path) = (dir.join("cert.der"), dir.join("key.dpapi"));
        if cert_path.exists() || key_path.exists() {
            return Ok(Identity { cert: fs::read(cert_path)?, key: dpapi(&fs::read(key_path)?, false)? });
        }
        let made = rcgen::generate_simple_self_signed(vec!["jevallene".to_string()])?;
        let identity = Identity { cert: made.cert.der().to_vec(), key: made.signing_key.serialize_der() };
        fs::write(key_path, dpapi(&identity.key, true)?)?;
        fs::write(cert_path, &identity.cert)?;
        Ok(identity)
    }

    pub fn fingerprint(&self) -> String {
        sha256_hex(&self.cert)
    }
}

#[derive(Serialize)]
pub struct Device {
    pub id: String,
    pub name: String,
    pub last_seen: String,
    pub denied: Vec<String>,
}

#[derive(Serialize)]
pub struct AuditEntry {
    pub at: String,
    pub device: String,
    pub event: String,
}

#[derive(Serialize)]
pub struct App {
    pub id: String,
    pub name: String,
    pub path: String,
}

#[derive(Serialize)]
pub struct SoundItem {
    pub id: String,
    pub name: String,
    pub path: String,
    pub volume: u32,
    pub device: Option<String>,
    pub monitor: bool,
}

pub struct Store(Connection);

impl Store {
    pub fn open(path: &Path) -> Result<Store> {
        Store::init(Connection::open(path)?)
    }

    pub fn in_memory() -> Result<Store> {
        Store::init(Connection::open_in_memory()?)
    }

    fn init(db: Connection) -> Result<Store> {
        let version: u32 = db.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        db.execute_batch(
            "CREATE TABLE IF NOT EXISTS devices(id TEXT PRIMARY KEY, name TEXT NOT NULL, cred_hash TEXT NOT NULL,
                 last_seen TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
             CREATE TABLE IF NOT EXISTS apps(id TEXT PRIMARY KEY, name TEXT NOT NULL, path TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS audit(at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP, device TEXT, event TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS sounds(id TEXT PRIMARY KEY, name TEXT NOT NULL, path TEXT NOT NULL,
                 volume INTEGER NOT NULL DEFAULT 100, device TEXT, monitor INTEGER NOT NULL DEFAULT 0);",
        )?;
        // Added after version 1; the error only means the column is already there.
        let _ = db.execute("ALTER TABLE devices ADD COLUMN denied TEXT NOT NULL DEFAULT ''", []);
        // Version 3 added "power", which every phone must be granted by hand, old pairings included.
        if version < 3 {
            db.execute_batch(
                "UPDATE devices SET denied = CASE denied WHEN '' THEN 'power' ELSE denied || ',power' END;
                 PRAGMA user_version = 3;",
            )?;
        }
        let store = Store(db);
        store.prune()?;
        Ok(store)
    }

    pub fn audit_days(&self) -> u32 {
        self.setting("audit_days").and_then(|v| v.parse().ok()).unwrap_or(AUDIT_DAYS).clamp(30, 365)
    }

    pub fn prune(&self) -> Result<()> {
        let days = self.audit_days();
        self.0.execute(&format!("DELETE FROM audit WHERE at < datetime('now', '-{days} days')"), [])?;
        Ok(())
    }

    pub fn audit_log(&self) -> Result<Vec<AuditEntry>> {
        let mut q = self.0.prepare(
            "SELECT a.at, COALESCE(d.name, a.device, 'PC'), a.event FROM audit a
             LEFT JOIN devices d ON d.id = a.device ORDER BY a.rowid DESC LIMIT 200",
        )?;
        let rows = q.query_map([], |r| Ok(AuditEntry { at: r.get(0)?, device: r.get(1)?, event: r.get(2)? }))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn allows(&self, device: &str, permission: &str) -> bool {
        self.0
            .query_row("SELECT denied FROM devices WHERE id = ?1", [device], |r| r.get::<_, String>(0))
            .is_ok_and(|denied| !denied.split(',').any(|d| d == permission))
    }

    pub fn set_permission(&self, device: &str, permission: &str, allowed: bool) -> Result<()> {
        if !PERMISSIONS.contains(&permission) {
            return Err("unknown permission".into());
        }
        let current: String = self.0.query_row("SELECT denied FROM devices WHERE id = ?1", [device], |r| r.get(0))?;
        let mut denied: Vec<&str> = current.split(',').filter(|d| !d.is_empty() && *d != permission).collect();
        if !allowed {
            denied.push(permission);
        }
        self.0.execute("UPDATE devices SET denied = ?2 WHERE id = ?1", params![device, denied.join(",")])?;
        self.audit(Some(device), &format!("permission {permission} {}", if allowed { "allowed" } else { "denied" }));
        Ok(())
    }

    /// Configuration only: no devices, credentials, certificate or OBS password.
    pub fn export(&self) -> Result<Value> {
        Ok(json!({
            "version": 1,
            "deck": self.deck().and_then(|d| serde_json::from_str::<Value>(&d).ok()),
            "apps": self.apps()?,
            "sounds": self.sounds()?,
            "settings": {"streams": self.streams(), "audit_days": self.audit_days(), "obs_port": self.obs().0},
        }))
    }

    /// Replaces deck, launcher list and sound library. All or nothing. Returns how many entries
    /// were skipped because their file is not on this PC.
    pub fn import(&self, backup: &Value) -> Result<usize> {
        if backup["version"] != 1 || !backup["apps"].is_array() || !backup["sounds"].is_array() {
            return Err("not a Jevallene Deck backup".into());
        }
        let deck = &backup["deck"];
        if !deck.is_null() && !(deck["pages"].is_array() || deck["profiles"].is_array()) {
            return Err("the backup has an invalid deck".into());
        }
        let tx = self.0.unchecked_transaction()?;
        self.0.execute_batch("DELETE FROM apps; DELETE FROM sounds; DELETE FROM settings WHERE key = 'deck';")?;
        let mut skipped = 0;
        for app in backup["apps"].as_array().into_iter().flatten() {
            match (app["id"].as_str(), app["name"].as_str(), app["path"].as_str()) {
                (Some(id), Some(name), Some(path)) if allowed_target(path) => {
                    self.0.execute("INSERT INTO apps(id, name, path) VALUES(?1, ?2, ?3)", params![id, name, path])?;
                }
                _ => skipped += 1,
            }
        }
        for sound in backup["sounds"].as_array().into_iter().flatten() {
            match (sound["id"].as_str(), sound["name"].as_str(), sound["path"].as_str()) {
                (Some(id), Some(name), Some(path)) if Path::new(path).is_file() => {
                    self.0.execute(
                        "INSERT INTO sounds(id, name, path, volume, device, monitor) VALUES(?1, ?2, ?3, ?4, ?5, ?6)",
                        params![id, name, path, sound["volume"].as_u64().unwrap_or(100).min(100) as u32,
                                sound["device"].as_str(), sound["monitor"] == true],
                    )?;
                }
                _ => skipped += 1,
            }
        }
        if !deck.is_null() {
            self.set_deck(&deck.to_string())?;
        }
        for key in ["streams", "audit_days", "obs_port"] {
            if let Some(value) = backup["settings"][key].as_u64() {
                self.set_setting(key, &value.to_string())?;
            }
        }
        self.audit(None, "configuration restored");
        tx.commit()?;
        Ok(skipped)
    }

    /// Returns (device id, secret credential). Only the hash is kept.
    pub fn add_device(&self, name: &str) -> Result<(String, String)> {
        let (id, credential) = (random_hex(8), random_hex(32));
        self.0.execute(
            "INSERT INTO devices(id, name, cred_hash, denied) VALUES(?1, ?2, ?3, 'power')",
            params![id, name, sha256_hex(credential.as_bytes())],
        )?;
        self.audit(Some(&id), "paired");
        Ok((id, credential))
    }

    pub fn check_device(&self, id: &str, credential: &str) -> bool {
        self.0
            .execute(
                "UPDATE devices SET last_seen = CURRENT_TIMESTAMP WHERE id = ?1 AND cred_hash = ?2",
                params![id, sha256_hex(credential.as_bytes())],
            )
            .is_ok_and(|rows| rows == 1)
    }

    pub fn has_device(&self, id: &str) -> bool {
        self.0.query_row("SELECT 1 FROM devices WHERE id = ?1", [id], |_| Ok(())).is_ok()
    }

    pub fn devices(&self) -> Result<Vec<Device>> {
        let mut q = self.0.prepare("SELECT id, name, last_seen, denied FROM devices ORDER BY name")?;
        let rows = q.query_map([], |r| {
            let denied: String = r.get(3)?;
            let denied = denied.split(',').filter(|d| !d.is_empty()).map(String::from).collect();
            Ok(Device { id: r.get(0)?, name: r.get(1)?, last_seen: r.get(2)?, denied })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn revoke_device(&self, id: &str) -> Result<()> {
        self.0.execute("DELETE FROM devices WHERE id = ?1", [id])?;
        self.audit(Some(id), "revoked");
        Ok(())
    }

    pub fn add_app(&self, name: &str, path: &str) -> Result<()> {
        self.0.execute("INSERT INTO apps(id, name, path) VALUES(?1, ?2, ?3)", params![random_hex(8), name, path])?;
        self.audit(None, &format!("allowed {path}"));
        Ok(())
    }

    pub fn remove_app(&self, id: &str) -> Result<()> {
        self.0.execute("DELETE FROM apps WHERE id = ?1", [id])?;
        Ok(())
    }

    pub fn apps(&self) -> Result<Vec<App>> {
        let mut q = self.0.prepare("SELECT id, name, path FROM apps ORDER BY name")?;
        let rows = q.query_map([], |r| Ok(App { id: r.get(0)?, name: r.get(1)?, path: r.get(2)? }))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn app_path(&self, id: &str) -> Option<String> {
        self.0.query_row("SELECT path FROM apps WHERE id = ?1", [id], |r| r.get(0)).optional().ok().flatten()
    }

    pub fn setting(&self, key: &str) -> Option<String> {
        self.0.query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| r.get(0)).optional().ok().flatten()
    }

    pub fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        self.0.execute("INSERT OR REPLACE INTO settings(key, value) VALUES(?1, ?2)", params![key, value])?;
        Ok(())
    }

    /// The four devices the PC switches between, by name fragment; empty means automatic.
    pub fn phone_audio_devices(&self) -> [String; 4] {
        let get = |key: &str, default: &str| self.setting(key).unwrap_or_else(|| default.to_string());
        [get("phone_in", "CABLE Output"), get("phone_out", ""), get("home_in", "Thronmax"), get("home_out", "")]
    }

    pub fn deck(&self) -> Option<String> {
        self.setting("deck")
    }

    pub fn set_deck(&self, json: &str) -> Result<()> {
        self.set_setting("deck", json)
    }

    /// Simultaneous soundboard streams (PRD 5.3: default 8, alternatively 4 or 16).
    pub fn streams(&self) -> usize {
        self.setting("streams").and_then(|v| v.parse().ok()).filter(|v| [4, 8, 16].contains(v)).unwrap_or(8)
    }

    /// OBS websocket port and password. The password is kept protected with DPAPI.
    pub fn obs(&self) -> (u16, String) {
        let port = self.setting("obs_port").and_then(|v| v.parse().ok()).unwrap_or(4455);
        let password = self
            .setting("obs_password")
            .and_then(|v| unhex(&v))
            .and_then(|v| dpapi(&v, false).ok())
            .and_then(|v| String::from_utf8(v).ok())
            .unwrap_or_default();
        (port, password)
    }

    pub fn set_obs(&self, port: u16, password: &str) -> Result<()> {
        self.set_setting("obs_port", &port.to_string())?;
        self.set_setting("obs_password", &hex(&dpapi(password.as_bytes(), true)?))
    }

    fn protected(&self, key: &str) -> Option<String> {
        self.setting(key).and_then(|v| unhex(&v)).and_then(|v| dpapi(&v, false).ok()).and_then(|v| String::from_utf8(v).ok())
    }

    fn set_protected(&self, key: &str, value: &str) -> Result<()> {
        self.set_setting(key, &hex(&dpapi(value.as_bytes(), true)?))
    }

    /// The Discord application's Client ID, its secret and the saved sign-in token (Null if none). The last two are kept with DPAPI.
    pub fn discord(&self) -> (String, String, Value) {
        let token = self.protected("discord_token").and_then(|t| serde_json::from_str(&t).ok()).unwrap_or(Value::Null);
        (self.setting("discord_id").unwrap_or_default(), self.protected("discord_secret").unwrap_or_default(), token)
    }

    /// New credentials mean the old sign-in no longer applies.
    pub fn set_discord(&self, id: &str, secret: &str) -> Result<()> {
        self.set_setting("discord_id", id)?;
        self.set_protected("discord_secret", secret)?;
        self.set_protected("discord_token", "null")
    }

    pub fn set_discord_token(&self, token: &Value) -> Result<()> {
        self.set_protected("discord_token", &token.to_string())
    }

    pub fn add_sound(&self, name: &str, path: &str) -> Result<()> {
        self.0.execute("INSERT INTO sounds(id, name, path) VALUES(?1, ?2, ?3)", params![random_hex(8), name, path])?;
        Ok(())
    }

    pub fn update_sound(&self, id: &str, volume: u32, device: Option<&str>, monitor: bool) -> Result<()> {
        self.0.execute(
            "UPDATE sounds SET volume = ?2, device = ?3, monitor = ?4 WHERE id = ?1",
            params![id, volume.min(100), device, monitor],
        )?;
        Ok(())
    }

    pub fn remove_sound(&self, id: &str) -> Result<()> {
        self.0.execute("DELETE FROM sounds WHERE id = ?1", [id])?;
        Ok(())
    }

    pub fn sounds(&self) -> Result<Vec<SoundItem>> {
        let mut q = self.0.prepare("SELECT id, name, path, volume, device, monitor FROM sounds ORDER BY name")?;
        let rows = q.query_map([], |r| {
            Ok(SoundItem {
                id: r.get(0)?,
                name: r.get(1)?,
                path: r.get(2)?,
                volume: r.get(3)?,
                device: r.get(4)?,
                monitor: r.get(5)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn sound(&self, id: &str) -> Option<SoundItem> {
        self.sounds().ok()?.into_iter().find(|s| s.id == id)
    }

    pub fn audit(&self, device: Option<&str>, event: &str) {
        if let Err(e) = self.0.execute("INSERT INTO audit(device, event) VALUES(?1, ?2)", params![device, event]) {
            eprintln!("audit log failed: {e}");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn backup_restores_configuration_without_secrets() {
        let store = Store::in_memory().unwrap();
        let (device, credential) = store.add_device("hp").unwrap();
        store.set_obs(4455, "rahasia").unwrap();
        store.add_app("Web", "https://example.com").unwrap();
        store.set_deck(r#"{"pages":[]}"#).unwrap();
        let backup = store.export().unwrap();
        let text = backup.to_string();
        assert!(!text.contains("rahasia") && !text.contains(&credential) && !text.contains(&device));

        let other = Store::in_memory().unwrap();
        assert_eq!(other.import(&backup).unwrap(), 0);
        assert_eq!(other.apps().unwrap()[0].id, store.apps().unwrap()[0].id);
        assert_eq!(other.deck(), store.deck());

        let mut broken = backup.clone();
        broken["apps"][0]["path"] = json!("C:\\not\\here.exe");
        assert_eq!(other.import(&broken).unwrap(), 1);
        assert!(other.import(&json!({"version": 2})).is_err());
        assert!(other.deck().is_some());
    }

    #[test]
    fn obs_password_is_stored_protected() {
        let store = Store::in_memory().unwrap();
        store.set_obs(4460, "rahasia").unwrap();
        assert_eq!(store.obs(), (4460, "rahasia".to_string()));
        assert!(!store.setting("obs_password").unwrap().contains(&hex(b"rahasia")));
    }

    #[test]
    fn identity_survives_restart_and_key_is_not_plaintext() {
        let dir = std::env::temp_dir().join(format!("jv-{}", random_hex(8)));
        fs::create_dir(&dir).unwrap();
        let first = Identity::load_or_create(&dir).unwrap();
        let second = Identity::load_or_create(&dir).unwrap();
        assert_eq!(first.fingerprint(), second.fingerprint());
        assert_eq!(first.key, second.key);
        assert_ne!(fs::read(dir.join("key.dpapi")).unwrap(), first.key);
        fs::remove_dir_all(dir).unwrap();
    }
}
