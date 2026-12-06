//! The program behind an allowed path. Desktop shortcuts (.lnk) point somewhere else.
use windows::{
    core::{Interface, HSTRING},
    Win32::{
        System::Com::{CoCreateInstance, CoInitializeEx, IPersistFile, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, STGM_READ},
        UI::Shell::{IShellLinkW, ShellLink},
    },
};

#[derive(Debug, PartialEq)]
pub enum Target {
    Exact(String),
    /// Squirrel apps (Discord, Slack…): the shortcut starts Update.exe, the app runs from a versioned subfolder.
    Under(String, String),
}

impl Target {
    pub fn matches(&self, process: &str) -> bool {
        let process = process.to_lowercase();
        match self {
            Target::Exact(path) => process == path.to_lowercase(),
            Target::Under(folder, exe) => {
                process.starts_with(&format!("{}\\", folder.to_lowercase())) && process.ends_with(&format!("\\{}", exe.to_lowercase()))
            }
        }
    }
}

/// Where a .lnk points and the arguments it passes.
fn shortcut(path: &str) -> windows::core::Result<(String, String)> {
    // SAFETY: COM is initialised for this thread (repeat calls are harmless) and the buffers outlive the calls.
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let link: IShellLinkW = CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER)?;
        link.cast::<IPersistFile>()?.Load(&HSTRING::from(path), STGM_READ)?;
        let (mut target, mut arguments) = ([0u16; 1024], [0u16; 1024]);
        link.GetPath(&mut target, std::ptr::null_mut(), 0)?;
        link.GetArguments(&mut arguments)?;
        let text = |buf: &[u16]| String::from_utf16_lossy(&buf[..buf.iter().position(|&c| c == 0).unwrap_or(buf.len())]);
        Ok((text(&target), text(&arguments)))
    }
}

fn from_parts(target: String, arguments: &str) -> Target {
    let started = arguments.split_whitespace().skip_while(|a| *a != "--processStart").nth(1);
    match (target.rsplit_once('\\'), started) {
        (Some((folder, file)), Some(exe)) if file.eq_ignore_ascii_case("update.exe") => {
            Target::Under(folder.to_string(), exe.trim_matches('"').to_string())
        }
        _ => Target::Exact(target),
    }
}

pub fn of(path: &str) -> Target {
    if path.to_lowercase().ends_with(".lnk") {
        if let Ok((target, arguments)) = shortcut(path) {
            return from_parts(target, &arguments);
        }
    }
    Target::Exact(path.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn follows_shortcuts_and_updaters() {
        let cmd = "C:\\Windows\\System32\\cmd.exe";
        let link_path = std::env::temp_dir().join(format!("jevallene-{}.lnk", std::process::id()));
        // SAFETY: as in shortcut(); writes one file in the temp folder.
        unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
            let link: IShellLinkW = CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER).unwrap();
            link.SetPath(&HSTRING::from(cmd)).unwrap();
            link.cast::<IPersistFile>().unwrap().Save(&HSTRING::from(link_path.as_path()), true).unwrap();
        }
        let target = of(link_path.to_str().unwrap());
        let _ = std::fs::remove_file(&link_path);
        assert!(target.matches(cmd), "{target:?}");

        let discord = from_parts("C:\\a\\Discord\\Update.exe".into(), "--processStart Discord.exe");
        assert!(discord.matches("C:\\a\\Discord\\app-1.0\\Discord.exe"));
        assert!(!discord.matches("C:\\a\\DiscordCanary\\app-1.0\\Discord.exe"));
        assert!(!discord.matches("C:\\a\\Discord\\Update.exe"));
    }
}