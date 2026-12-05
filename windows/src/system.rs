//! Power controls and a small CPU/RAM reading.
use serde_json::{json, Value};
use std::{os::windows::process::CommandExt, sync::Mutex, time::Duration};
use windows_sys::Win32::{
    Foundation::FILETIME,
    System::{
        Power::SetSuspendState,
        Shutdown::LockWorkStation,
        SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX},
        Threading::GetSystemTimes,
    },
};

const CREATE_NO_WINDOW: u32 = 0x0800_0000;

/// Idle and total processor time since boot.
fn times() -> Option<(u64, u64)> {
    let zero = FILETIME { dwLowDateTime: 0, dwHighDateTime: 0 };
    let (mut idle, mut kernel, mut user) = (zero, zero, zero);
    // SAFETY: three valid out pointers.
    if unsafe { GetSystemTimes(&mut idle, &mut kernel, &mut user) } == 0 {
        return None;
    }
    let ticks = |t: FILETIME| (u64::from(t.dwHighDateTime) << 32) | u64::from(t.dwLowDateTime);
    // Kernel time already includes idle time.
    Some((ticks(idle), ticks(kernel) + ticks(user)))
}

/// Processor use since the previous call.
fn cpu() -> u32 {
    static LAST: Mutex<(u64, u64)> = Mutex::new((0, 0));
    let Some((idle, total)) = times() else { return 0 };
    let mut last = LAST.lock().unwrap();
    let (idle_delta, total_delta) = (idle.saturating_sub(last.0), total.saturating_sub(last.1));
    *last = (idle, total);
    if total_delta == 0 {
        return 0;
    }
    (100 - (idle_delta.min(total_delta) * 100 / total_delta)) as u32
}

fn ram() -> u32 {
    // SAFETY: plain data; dwLength is set as the API requires.
    unsafe {
        let mut status: MEMORYSTATUSEX = std::mem::zeroed();
        status.dwLength = std::mem::size_of::<MEMORYSTATUSEX>() as u32;
        if GlobalMemoryStatusEx(&mut status) == 0 {
            return 0;
        }
        status.dwMemoryLoad
    }
}

/// shutdown.exe from the Windows folder, so nothing on PATH can stand in for it.
fn shutdown(args: &[&str]) -> Result<(), String> {
    let root = std::env::var("SystemRoot").unwrap_or_else(|_| "C:\\Windows".into());
    let status = std::process::Command::new(format!("{root}\\System32\\shutdown.exe"))
        .args(args)
        .creation_flags(CREATE_NO_WINDOW)
        .status()
        .map_err(|e| e.to_string())?;
    if status.success() { Ok(()) } else { Err("Windows refused (is a shutdown already pending?)".into()) }
}

pub fn execute(action: &str, args: &Value) -> Result<Value, String> {
    match action {
        "system.status" => Ok(json!({ "cpu": cpu(), "ram": ram() })),
        "system.power" => {
            match args["op"].as_str().ok_or("missing \"op\"")? {
                // SAFETY: takes no arguments.
                "lock" => {
                    if unsafe { LockWorkStation() } == 0 {
                        return Err("Windows would not lock".into());
                    }
                }
                // Delayed on its own thread so the reply leaves before the PC sleeps.
                "sleep" => {
                    std::thread::spawn(|| {
                        std::thread::sleep(Duration::from_millis(700));
                        // SAFETY: plain flags.
                        unsafe { SetSuspendState(false.into(), false.into(), false.into()) };
                    });
                }
                // Ten seconds of grace, which "cancel" can use.
                "shutdown" => shutdown(&["/s", "/t", "10"])?,
                "restart" => shutdown(&["/r", "/t", "10"])?,
                "cancel" => shutdown(&["/a"])?,
                _ => return Err("unknown power operation".into()),
            }
            Ok(json!({}))
        }
        _ => Err(format!("unknown action \"{action}\"")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // A test must never lock, sleep or shut down this PC.
    #[test]
    fn reads_load_and_rejects_unknown_operations() {
        let status = execute("system.status", &Value::Null).unwrap();
        assert!(status["ram"].as_u64().is_some_and(|r| (1..=100).contains(&r)));
        assert!(status["cpu"].as_u64().unwrap() <= 100);
        assert!(execute("system.power", &json!({"op": "explode"})).is_err());
        assert!(execute("system.power", &json!({})).is_err());
    }
}
