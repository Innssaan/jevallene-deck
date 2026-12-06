//! Keyboard, mouse and launcher actions. Input is parsed completely before anything is sent to Windows.
use serde_json::{json, Value};
use windows_sys::Win32::{
    Foundation::{CloseHandle, HWND, LPARAM},
    System::Threading::{OpenProcess, QueryFullProcessImageNameW, PROCESS_QUERY_LIMITED_INFORMATION},
    UI::{
        Input::KeyboardAndMouse::*,
        Shell::ShellExecuteW,
        WindowsAndMessaging::{
            EnumWindows, GetForegroundWindow, GetWindowThreadProcessId, IsWindowVisible, PostMessageW, SW_SHOWNORMAL,
            WM_CLOSE,
        },
    },
};

const MAX_TEXT: usize = 2000;

/// "ctrl+shift+s" to virtual key codes, in press order.
pub fn parse_keys(combo: &str) -> Result<Vec<u16>, String> {
    let keys = combo
        .split('+')
        .map(|part| {
            let name = part.trim().to_ascii_lowercase();
            let code = match name.as_str() {
                "ctrl" => VK_CONTROL,
                "shift" => VK_SHIFT,
                "alt" => VK_MENU,
                "win" => VK_LWIN,
                "enter" => VK_RETURN,
                "esc" => VK_ESCAPE,
                "tab" => VK_TAB,
                "space" => VK_SPACE,
                "backspace" => VK_BACK,
                "delete" => VK_DELETE,
                "insert" => VK_INSERT,
                "home" => VK_HOME,
                "end" => VK_END,
                "pageup" => VK_PRIOR,
                "pagedown" => VK_NEXT,
                "up" => VK_UP,
                "down" => VK_DOWN,
                "left" => VK_LEFT,
                "right" => VK_RIGHT,
                "printscreen" => VK_SNAPSHOT,
                "playpause" => VK_MEDIA_PLAY_PAUSE,
                "nexttrack" => VK_MEDIA_NEXT_TRACK,
                "prevtrack" => VK_MEDIA_PREV_TRACK,
                "volumeup" => VK_VOLUME_UP,
                "volumedown" => VK_VOLUME_DOWN,
                "mute" => VK_VOLUME_MUTE,
                "-" => VK_OEM_MINUS,
                "=" => VK_OEM_PLUS,
                "," => VK_OEM_COMMA,
                "." => VK_OEM_PERIOD,
                ";" => VK_OEM_1,
                "/" => VK_OEM_2,
                "`" => VK_OEM_3,
                "[" => VK_OEM_4,
                "\\" => VK_OEM_5,
                "]" => VK_OEM_6,
                "'" => VK_OEM_7,
                other => match other.as_bytes() {
                    [c] if c.is_ascii_alphanumeric() => c.to_ascii_uppercase() as u16,
                    [b'f', digits @ ..] => {
                        let n: u16 = std::str::from_utf8(digits).ok().and_then(|d| d.parse().ok()).unwrap_or(0);
                        if !(1..=24).contains(&n) {
                            return Err(format!("unknown key \"{other}\""));
                        }
                        VK_F1 + n - 1
                    }
                    _ => return Err(format!("unknown key \"{other}\"")),
                },
            };
            Ok(code)
        })
        .collect::<Result<Vec<_>, String>>()?;
    if keys.len() > 5 {
        return Err("too many keys".into());
    }
    Ok(keys)
}

fn send(inputs: &[INPUT]) -> Result<(), String> {
    // SAFETY: pointer and length describe the same slice.
    let sent = unsafe { SendInput(inputs.len() as u32, inputs.as_ptr(), std::mem::size_of::<INPUT>() as i32) };
    if sent == inputs.len() as u32 {
        Ok(())
    } else {
        Err("Windows blocked the input (is an administrator window focused?)".into())
    }
}

/// Programs that read the hardware scan code (Discord's global keybinds, many games) ignore a key that has none.
fn scan(code: u16) -> u16 {
    // SAFETY: a plain lookup with no pointers.
    unsafe { MapVirtualKeyW(code as u32, MAPVK_VK_TO_VSC) as u16 }
}

fn key(code: u16, up: bool) -> INPUT {
    // Arrows, navigation, Win and media keys need the extended flag.
    let extended = matches!(code, 0x21..=0x28 | 0x2C..=0x2E | 0x5B | 0xAD..=0xB3);
    let flags = if up { KEYEVENTF_KEYUP } else { 0 } | if extended { KEYEVENTF_EXTENDEDKEY } else { 0 };
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: code, wScan: scan(code), dwFlags: flags, time: 0, dwExtraInfo: 0 } },
    }
}

/// One UTF-16 unit typed as itself, whatever the keyboard layout is.
fn unicode(unit: u16, up: bool) -> INPUT {
    let flags = KEYEVENTF_UNICODE | if up { KEYEVENTF_KEYUP } else { 0 };
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: 0, wScan: unit, dwFlags: flags, time: 0, dwExtraInfo: 0 } },
    }
}

fn mouse(flags: u32, data: i32) -> INPUT {
    mouse_at(flags, data, 0, 0)
}

fn mouse_at(flags: u32, data: i32, dx: i32, dy: i32) -> INPUT {
    INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 { mi: MOUSEINPUT { dx, dy, mouseData: data as _, dwFlags: flags, time: 0, dwExtraInfo: 0 } },
    }
}

fn buttons(name: &str) -> Result<(u32, u32), String> {
    match name {
        "left" => Ok((MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP)),
        "right" => Ok((MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP)),
        "middle" => Ok((MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP)),
        _ => Err("unknown mouse button".into()),
    }
}

/// Full path of the program that owns a window.
fn window_path(window: HWND) -> Option<String> {
    let mut pid = 0;
    // SAFETY: an invalid window only leaves pid at zero.
    unsafe { GetWindowThreadProcessId(window, &mut pid) };
    process_path(pid)
}

fn process_path(pid: u32) -> Option<String> {
    // SAFETY: the buffer length is passed with the buffer, and the process handle is closed.
    unsafe {
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if process.is_null() {
            return None;
        }
        let mut buf = [0u16; 1024];
        let mut len = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(process, 0, buf.as_mut_ptr(), &mut len);
        CloseHandle(process);
        (ok != 0).then(|| String::from_utf16_lossy(&buf[..len as usize]))
    }
}

/// Executable name of a process, lower case; empty if Windows will not say.
pub fn process_name(pid: u32) -> String {
    process_path(pid).unwrap_or_default().rsplit('\\').next().unwrap_or_default().to_lowercase()
}

fn active_app() -> String {
    let mut pid = 0;
    // SAFETY: a null window only leaves pid at zero.
    unsafe { GetWindowThreadProcessId(GetForegroundWindow(), &mut pid) };
    process_name(pid)
}

/// Every visible window with the path of the program that owns it.
fn windows_open() -> Vec<(HWND, String)> {
    unsafe extern "system" fn visit(window: HWND, data: LPARAM) -> i32 {
        // SAFETY: data is the Vec passed to EnumWindows below, which outlives the enumeration.
        let found = unsafe { &mut *(data as *mut Vec<(HWND, String)>) };
        if unsafe { IsWindowVisible(window) } != 0 {
            if let Some(path) = window_path(window) {
                found.push((window, path));
            }
        }
        1
    }
    let mut found: Vec<(HWND, String)> = Vec::new();
    // SAFETY: the callback only runs during this call.
    unsafe { EnumWindows(Some(visit), &mut found as *mut Vec<(HWND, String)> as LPARAM) };
    found
}

/// Asks every visible window of a program to close, as clicking its X would. Nothing is killed.
fn close_app(path: &str) -> Result<(), String> {
    let target = crate::target::of(path);
    let mut found = 0;
    for (window, program) in windows_open() {
        if target.matches(&program) {
            // SAFETY: posting to a window that has since gone only fails.
            unsafe { PostMessageW(window, WM_CLOSE, 0, 0) };
            found += 1;
        }
    }
    if found > 0 { Ok(()) } else { Err("that program has no open window".into()) }
}

/// For each path, whether its program has a window open.
fn running(paths: &Value) -> Result<Value, String> {
    let open = windows_open();
    let running: Vec<bool> = paths
        .as_array()
        .ok_or("missing \"paths\"")?
        .iter()
        .map(|path| {
            let target = crate::target::of(path.as_str().unwrap_or_default());
            open.iter().any(|(_, program)| target.matches(program))
        })
        .collect();
    Ok(json!({ "running": running }))
}
/// `launch` and `app.close` receive a path that the server took from the allowlist, never from the phone.
pub fn execute(action: &str, args: &Value) -> Result<Value, String> {
    if action.starts_with("audio.") {
        return crate::audio::execute(action, args);
    }
    if action.starts_with("sound.") {
        return crate::sound::execute(action, args);
    }
    if action.starts_with("discord.") {
        return crate::discord::execute(action, args);
    }
    if action.starts_with("obs.") {
        return crate::obs::execute(action, args);
    }
    if action.starts_with("media.") {
        return crate::media::execute(action, args);
    }
    if action.starts_with("system.") {
        return crate::system::execute(action, args);
    }
    if action == "app.running" {
        return running(&args["paths"]);
    }
    if action == "app.active" {
        return Ok(json!({ "app": active_app() }));
    }
    perform(action, args).map(|()| json!({}))
}

fn perform(action: &str, args: &Value) -> Result<(), String> {
    let text = |name: &str| args[name].as_str().ok_or(format!("missing \"{name}\""));
    let down = || args["down"].as_bool().ok_or("missing \"down\"".to_string());
    match action {
        "key" => {
            let codes = parse_keys(text("keys")?)?;
            let times = match &args["repeat"] {
                Value::Null => 1,
                n => n.as_u64().filter(|n| (1..=100).contains(n)).ok_or("repeat must be 1..100")?,
            };
            let mut inputs: Vec<INPUT> = codes.iter().map(|&c| key(c, false)).collect();
            inputs.extend(codes.iter().rev().map(|&c| key(c, true)));
            (0..times).try_for_each(|_| send(&inputs))
        }
        "text.type" => {
            let text = text("text")?;
            if text.is_empty() || text.chars().count() > MAX_TEXT {
                return Err(format!("text must be 1..{MAX_TEXT} characters"));
            }
            let mut inputs = Vec::new();
            for unit in text.encode_utf16().filter(|&u| u != u16::from(b'\r')) {
                if unit == u16::from(b'\n') {
                    inputs.extend([key(VK_RETURN, false), key(VK_RETURN, true)]);
                } else {
                    inputs.extend([unicode(unit, false), unicode(unit, true)]);
                }
            }
            if args["enter"] == true {
                inputs.extend([key(VK_RETURN, false), key(VK_RETURN, true)]);
            }
            inputs.chunks(64).try_for_each(send)
        }
        "key.hold" => {
            let codes = parse_keys(text("keys")?)?;
            let inputs: Vec<INPUT> = if down()? {
                codes.iter().map(|&c| key(c, false)).collect()
            } else {
                codes.iter().rev().map(|&c| key(c, true)).collect()
            };
            send(&inputs)
        }
        "mouse.click" => {
            let (down, up) = buttons(text("button")?)?;
            send(&[mouse(down, 0), mouse(up, 0)])
        }
        "mouse.hold" => {
            let (press, release) = buttons(text("button")?)?;
            send(&[mouse(if down()? { press } else { release }, 0)])
        }
        "mouse.move" => {
            let axis = |name: &str| match &args[name] {
                Value::Null => Ok(0),
                n => n.as_i64().filter(|n| (-2000..=2000).contains(n)).ok_or(format!("{name} must be -2000..2000")),
            };
            send(&[mouse_at(MOUSEEVENTF_MOVE, 0, axis("dx")? as i32, axis("dy")? as i32)])
        }
        "app.close" => close_app(text("path")?),
        "mouse.scroll" => {
            let steps = args["steps"].as_i64().filter(|s| (-20..=20).contains(s) && *s != 0);
            send(&[mouse(MOUSEEVENTF_WHEEL, steps.ok_or("steps must be -20..20")? as i32 * 120)])
        }
        "launch" => {
            let wide = |s: &str| s.encode_utf16().chain([0]).collect::<Vec<u16>>();
            let (verb, path) = (wide("open"), wide(text("path")?));
            // SAFETY: both strings are NUL-terminated and live for the call.
            let result = unsafe {
                ShellExecuteW(std::ptr::null_mut(), verb.as_ptr(), path.as_ptr(), std::ptr::null(), std::ptr::null(), SW_SHOWNORMAL)
            };
            if result as usize > 32 { Ok(()) } else { Err("Windows could not open it".into()) }
        }
        _ => Err(format!("unknown action \"{action}\"")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_carry_a_scan_code() {
        for code in [VK_F17, VK_F19, b'A' as u16, VK_CONTROL] {
            assert_ne!(scan(code), 0, "{code}");
        }
    }

    #[test]
    fn punctuation_keys_parse() {
        for combo in ["ctrl+-", "ctrl+=", "ctrl+,", "win+.", "ctrl+/", "ctrl+`", "ctrl+[", "ctrl+]", "ctrl+\\", "ctrl+;", "ctrl+'"] {
            assert_eq!(parse_keys(combo).unwrap().len(), 2, "{combo}");
        }
        assert!(parse_keys("ctrl+?").is_err());
    }

    // Only parsing and rejection are tested: a test must not type into the user's windows.
    #[test]
    fn parses_and_rejects() {
        assert_eq!(parse_keys("ctrl+shift+s").unwrap(), vec![VK_CONTROL, VK_SHIFT, b'S' as u16]);
        assert_eq!(parse_keys("F12").unwrap(), vec![VK_F12]);
        for bad in ["", "ctrl+", "f0", "f25", "foo", "a+b+c+d+e+f"] {
            assert!(parse_keys(bad).is_err(), "{bad}");
        }
        assert!(execute("shell", &Value::Null).is_err());
        assert!(execute("mouse.scroll", &serde_json::json!({"steps": 999})).is_err());
        assert!(execute("mouse.click", &serde_json::json!({"button": "x"})).is_err());
        assert!(execute("mouse.move", &serde_json::json!({"dx": 5000})).is_err());
        assert!(execute("key", &serde_json::json!({"keys": "a", "repeat": 101})).is_err());
        assert!(execute("key.hold", &serde_json::json!({"keys": "a"})).is_err());
        assert!(execute("text.type", &serde_json::json!({"text": ""})).is_err());
        assert!(execute("text.type", &serde_json::json!({"text": "a".repeat(MAX_TEXT + 1)})).is_err());
    }
}
