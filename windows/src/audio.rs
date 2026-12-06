//! Windows Core Audio: master, microphone and per-application volume, and the default devices.
// The COM method must keep its Windows name.
#![allow(non_snake_case)]
use crate::input::process_name;
use serde_json::{json, Value};
use windows::{
    core::{Interface, GUID, HRESULT, PCWSTR},
    Win32::{
        Devices::FunctionDiscovery::PKEY_Device_FriendlyName,
        Media::Audio::{
            eCapture, eCommunications, eConsole, eMultimedia, eRender, Endpoints::IAudioEndpointVolume, ERole,
            IAudioSessionControl2, IAudioSessionManager2, IMMDevice, IMMDeviceEnumerator, ISimpleAudioVolume,
            MMDeviceEnumerator, DEVICE_STATE_ACTIVE,
        },
        System::Com::{CoCreateInstance, CoInitializeEx, CoTaskMemFree, CLSCTX_ALL, COINIT_MULTITHREADED, STGM_READ},
    },
};
use windows_core::{IUnknown, IUnknown_Vtbl};

/// Not documented by Microsoft, but it is how every device switcher sets the default device.
#[windows_core::interface("f8679f50-850a-41cf-9c72-430f290290c8")]
unsafe trait IPolicyConfig: IUnknown {
    // Only the position of SetDefaultEndpoint matters; the methods before it are never called.
    unsafe fn unused1(&self) -> HRESULT;
    unsafe fn unused2(&self) -> HRESULT;
    unsafe fn unused3(&self) -> HRESULT;
    unsafe fn unused4(&self) -> HRESULT;
    unsafe fn unused5(&self) -> HRESULT;
    unsafe fn unused6(&self) -> HRESULT;
    unsafe fn unused7(&self) -> HRESULT;
    unsafe fn unused8(&self) -> HRESULT;
    unsafe fn unused9(&self) -> HRESULT;
    unsafe fn unused10(&self) -> HRESULT;
    unsafe fn SetDefaultEndpoint(&self, id: PCWSTR, role: ERole) -> HRESULT;
}

const POLICY_CONFIG: GUID = GUID::from_u128(0x870af99c_171d_4f9e_af0d_e63df40c2bc9);

#[derive(Debug, PartialEq)]
pub struct Change {
    pub volume: Option<f32>,
    pub delta: Option<f32>,
    pub mute: Option<Option<bool>>, // Some(None) toggles
}

/// Percentages on the wire, 0..1 for Windows. Everything is checked before any device is touched.
pub fn parse_change(args: &Value) -> Result<Change, String> {
    let percent = |name: &str, low: f64| match &args[name] {
        Value::Null => Ok(None),
        v => v
            .as_f64()
            .filter(|v| (low..=100.0).contains(v))
            .map(|v| Some(v as f32 / 100.0))
            .ok_or(format!("{name} is out of range")),
    };
    let mute = match &args["mute"] {
        Value::Null => None,
        Value::Bool(b) => Some(Some(*b)),
        v if v == "toggle" => Some(None),
        _ => return Err("mute must be true, false or \"toggle\"".into()),
    };
    let change = Change { volume: percent("volume", 0.0)?, delta: percent("delta", -100.0)?, mute };
    if change.volume.is_none() && change.delta.is_none() && change.mute.is_none() {
        return Err("nothing to change".into());
    }
    Ok(change)
}

impl Change {
    fn level(&self, now: f32) -> Option<f32> {
        self.volume.or(self.delta.map(|d| (now + d).clamp(0.0, 1.0)))
    }
}

fn percent(level: f32) -> u32 {
    (level * 100.0).round() as u32
}

fn enumerator() -> windows::core::Result<IMMDeviceEnumerator> {
    // SAFETY: repeated initialisation on a thread is allowed and its result can be ignored.
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)
    }
}

fn device_id(device: &IMMDevice) -> windows::core::Result<String> {
    // SAFETY: Windows allocates the string; it is copied and then freed.
    unsafe {
        let raw = device.GetId()?;
        let id = raw.to_string().unwrap_or_default();
        CoTaskMemFree(Some(raw.0 as _));
        Ok(id)
    }
}

/// (id, friendly name, is default) of every active device in one direction.
fn devices(output: bool) -> windows::core::Result<Vec<(String, String, bool)>> {
    let all = enumerator()?;
    let flow = if output { eRender } else { eCapture };
    // SAFETY: plain COM calls on live interfaces.
    unsafe {
        let default = all.GetDefaultAudioEndpoint(flow, eMultimedia).ok().and_then(|d| device_id(&d).ok());
        let list = all.EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE)?;
        (0..list.GetCount()?)
            .map(|i| {
                let device = list.Item(i)?;
                let name = device.OpenPropertyStore(STGM_READ)?.GetValue(&PKEY_Device_FriendlyName)?.to_string();
                let id = device_id(&device)?;
                let is_default = default.as_deref() == Some(id.as_str());
                Ok((id, name, is_default))
            })
            .collect()
    }
}

fn endpoint(output: bool) -> windows::core::Result<IAudioEndpointVolume> {
    let flow = if output { eRender } else { eCapture };
    // SAFETY: plain COM calls on live interfaces.
    unsafe { enumerator()?.GetDefaultAudioEndpoint(flow, eMultimedia)?.Activate(CLSCTX_ALL, None) }
}

fn endpoint_state(output: bool) -> Value {
    // No microphone is a normal state, not an error.
    let read = || -> windows::core::Result<Value> {
        let volume = endpoint(output)?;
        // SAFETY: plain COM calls on a live interface.
        unsafe {
            Ok(json!({"volume": percent(volume.GetMasterVolumeLevelScalar()?), "muted": volume.GetMute()?.as_bool()}))
        }
    };
    read().unwrap_or(Value::Null)
}

/// Every audio session on the default output, with the program that owns it.
fn sessions() -> windows::core::Result<Vec<(String, ISimpleAudioVolume)>> {
    // SAFETY: plain COM calls on live interfaces.
    unsafe {
        let manager: IAudioSessionManager2 =
            enumerator()?.GetDefaultAudioEndpoint(eRender, eMultimedia)?.Activate(CLSCTX_ALL, None)?;
        let list = manager.GetSessionEnumerator()?;
        let mut found = Vec::new();
        for i in 0..list.GetCount()? {
            let session = list.GetSession(i)?;
            let control: IAudioSessionControl2 = session.cast()?;
            let name = match control.GetProcessId() {
                Ok(0) => "system".to_string(),
                Ok(pid) => process_name(pid),
                Err(_) => continue,
            };
            if !name.is_empty() {
                found.push((name, session.cast()?));
            }
        }
        Ok(found)
    }
}

fn state() -> windows::core::Result<Value> {
    let listed = |output| -> windows::core::Result<Vec<Value>> {
        Ok(devices(output)?.into_iter().map(|(id, name, default)| json!({"id": id, "name": name, "default": default})).collect())
    };
    let mut apps: Vec<Value> = Vec::new();
    for (name, volume) in sessions()? {
        if apps.iter().any(|a| a["app"] == name.as_str()) {
            continue;
        }
        // SAFETY: plain COM calls on a live interface.
        let (level, muted) = unsafe { (volume.GetMasterVolume()?, volume.GetMute()?.as_bool()) };
        apps.push(json!({"app": name, "volume": percent(level), "muted": muted}));
    }
    Ok(json!({
        "master": endpoint_state(true), "mic": endpoint_state(false),
        "outputs": listed(true)?, "inputs": listed(false)?, "apps": apps,
    }))
}

fn set(args: &Value) -> Result<(), String> {
    let change = parse_change(args)?;
    let text = |e: windows::core::Error| e.message();
    let context = std::ptr::null();
    match args["target"].as_str() {
        Some(target @ ("master" | "mic")) => {
            let volume = endpoint(target == "master").map_err(text)?;
            // SAFETY: plain COM calls on a live interface; a null event context is allowed.
            unsafe {
                if let Some(level) = change.level(volume.GetMasterVolumeLevelScalar().map_err(text)?) {
                    volume.SetMasterVolumeLevelScalar(level, context).map_err(text)?;
                }
                if let Some(mute) = change.mute {
                    let mute = mute.unwrap_or(!volume.GetMute().map_err(text)?.as_bool());
                    volume.SetMute(mute, context).map_err(text)?;
                }
            }
            Ok(())
        }
        Some("app") => {
            let wanted = args["app"].as_str().ok_or("missing \"app\"")?;
            let matching: Vec<_> =
                sessions().map_err(text)?.into_iter().filter(|(n, _)| n.eq_ignore_ascii_case(wanted)).collect();
            if matching.is_empty() {
                return Err(format!("{wanted} is not using audio right now"));
            }
            // Toggle once, so a program with several sessions does not end up half muted.
            // SAFETY: plain COM calls on live interfaces.
            let muted = unsafe { matching[0].1.GetMute().map_err(text)?.as_bool() };
            for (_, volume) in &matching {
                unsafe {
                    if let Some(level) = change.level(volume.GetMasterVolume().map_err(text)?) {
                        volume.SetMasterVolume(level, context).map_err(text)?;
                    }
                    if let Some(mute) = change.mute {
                        volume.SetMute(mute.unwrap_or(!muted), context).map_err(text)?;
                    }
                }
            }
            Ok(())
        }
        _ => Err("target must be master, mic or app".into()),
    }
}

fn set_default(id: &str) -> Result<(), String> {
    let known = |output| devices(output).is_ok_and(|list| list.iter().any(|d| d.0 == id));
    if !known(true) && !known(false) {
        return Err("that device is not available".into());
    }
    let wide: Vec<u16> = id.encode_utf16().chain([0]).collect();
    // SAFETY: the string is NUL-terminated and outlives the calls.
    unsafe {
        let policy: IPolicyConfig =
            CoCreateInstance(&POLICY_CONFIG, None, CLSCTX_ALL).map_err(|e| e.message())?;
        for role in [eConsole, eMultimedia, eCommunications] {
            policy.SetDefaultEndpoint(PCWSTR(wide.as_ptr()), role).ok().map_err(|e| e.message())?;
        }
    }
    Ok(())
}

/// What Windows used before the phone connected, so "automatic" can put it back (a headset stays a headset).
static BEFORE: std::sync::Mutex<(Option<String>, Option<String>)> = std::sync::Mutex::new((None, None));

/// Phone connected (`cable` true): input and output go to the named devices, usually the virtual cable; an empty name leaves that one alone.
/// Phone gone: the named devices, or for an empty name whatever was default before the phone connected.
fn profile(args: &Value) -> Result<(), String> {
    let cable = args["cable"].as_bool().ok_or("missing \"cable\"")?;
    for output in [true, false] {
        let want = args[if output { "output" } else { "input" }].as_str().unwrap_or("");
        let list = devices(output).map_err(|e| e.message())?;
        let find = |part: &str| list.iter().find(|d| d.1.contains(part)).map(|d| d.0.clone());
        let mut before = BEFORE.lock().unwrap();
        let slot = if output { &mut before.0 } else { &mut before.1 };
        if cable && want.is_empty() {
            continue; // "leave it as it is"
        }
        if cable {
            let id = find(want).ok_or(format!("no device named \"{want}\""))?;
            let now = list.iter().find(|d| d.2).map(|d| d.0.clone());
            if now.as_deref() != Some(id.as_str()) {
                *slot = now;
            }
            set_default(&id)?;
        } else if !want.is_empty() {
            set_default(&find(want).ok_or(format!("no device named \"{want}\""))?)?;
        } else if let Some(id) = slot.take().filter(|id| list.iter().any(|d| &d.0 == id)) {
            set_default(&id)?;
        }
    }
    Ok(())
}

/// Makes the named microphone the default again when Windows moved on to another one (a USB mic that was unplugged and returned).
/// Does nothing while that microphone is absent, so nothing else gets forced.
fn keep_input(part: &str) -> Result<(), String> {
    let list = devices(false).map_err(|e| e.message())?;
    match list.iter().find(|d| d.1.contains(part)) {
        Some(mic) if !mic.2 => set_default(&mic.0),
        _ => Ok(()),
    }
}

/// Friendly names of the input devices, for the "when the phone is connected" picker.
pub fn input_names() -> Vec<String> {
    devices(false).map(|list| list.into_iter().map(|d| d.1).collect()).unwrap_or_default()
}
/// Friendly names of the output devices, for the soundboard's device picker.
pub fn output_names() -> Vec<String> {
    devices(true).map(|list| list.into_iter().map(|d| d.1).collect()).unwrap_or_default()
}

pub fn execute(action: &str, args: &Value) -> Result<Value, String> {
    match action {
        "audio.get" => state().map_err(|e| e.message()),
        "audio.set" => set(args).map(|()| json!({})),
        "audio.device" => set_default(args["id"].as_str().ok_or("missing \"id\"")?).map(|()| json!({})),
        "audio.keep" => keep_input(args["input"].as_str().ok_or("missing \"input\"")?).map(|()| json!({})),
        "audio.profile" => profile(args).map(|()| json!({})),
        _ => Err(format!("unknown action \"{action}\"")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn changes_are_checked_before_anything_is_touched() {
        let change = parse_change(&json!({"delta": -50, "mute": "toggle"})).unwrap();
        assert_eq!(change.level(0.2), Some(0.0));
        assert_eq!(change.mute, Some(None));
        for bad in [json!({}), json!({"volume": 101}), json!({"volume": -1}), json!({"mute": "yes"})] {
            assert!(parse_change(&bad).is_err(), "{bad}");
        }
    }

    // Reading only: a test must never change the user's volume or devices.
    #[test]
    fn reads_the_real_devices() {
        let state = state().unwrap();
        assert!(state["outputs"].is_array() && state["apps"].is_array());
        println!("{state}");
    }
}
