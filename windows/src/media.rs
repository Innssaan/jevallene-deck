//! Playback control through Windows' own media sessions (what the volume flyout uses).
//! Works for Spotify without an account or developer key.
use serde_json::{json, Value};
use windows::Media::Control::{
    GlobalSystemMediaTransportControlsSession as Session,
    GlobalSystemMediaTransportControlsSessionManager as Manager,
    GlobalSystemMediaTransportControlsSessionPlaybackStatus as Playback,
};

/// The named program's session, or whatever Windows considers current.
fn session(app: Option<&str>) -> Result<Option<Session>, String> {
    let find = || -> windows::core::Result<Option<Session>> {
        let manager = Manager::RequestAsync()?.join()?;
        match app {
            None => Ok(manager.GetCurrentSession().ok()),
            Some(app) => {
                let app = app.to_lowercase();
                for session in manager.GetSessions()? {
                    if session.SourceAppUserModelId()?.to_string().to_lowercase().contains(&app) {
                        return Ok(Some(session));
                    }
                }
                Ok(None)
            }
        }
    };
    find().map_err(|e| e.message())
}

pub fn execute(action: &str, args: &Value) -> Result<Value, String> {
    let op = args["op"].as_str().unwrap_or("");
    if action == "media.control" && !["play", "pause", "toggle", "next", "prev"].contains(&op) {
        return Err("op must be play, pause, toggle, next or prev".into());
    }
    let app = args["app"].as_str().filter(|a| !a.is_empty());
    let found = session(app)?;
    let text = |e: windows::core::Error| e.message();
    match action {
        "media.control" => {
            let session = found.ok_or(format!("{} has nothing to play", app.unwrap_or("no program")))?;
            let done = match op {
                "play" => session.TryPlayAsync(),
                "pause" => session.TryPauseAsync(),
                "next" => session.TrySkipNextAsync(),
                "prev" => session.TrySkipPreviousAsync(),
                _ => session.TryTogglePlayPauseAsync(),
            }
            .map_err(text)?
            .join()
            .map_err(text)?;
            if done { Ok(json!({})) } else { Err("the program refused that control".into()) }
        }
        "media.status" => {
            let Some(session) = found else { return Ok(json!({ "available": false })) };
            let playing = session.GetPlaybackInfo().and_then(|i| i.PlaybackStatus()).map_err(text)? == Playback::Playing;
            let media = session.TryGetMediaPropertiesAsync().and_then(|op| op.join()).map_err(text)?;
            Ok(json!({
                "available": true, "playing": playing,
                "title": media.Title().map(|t| t.to_string()).unwrap_or_default(),
                "artist": media.Artist().map(|t| t.to_string()).unwrap_or_default(),
            }))
        }
        _ => Err(format!("unknown action \"{action}\"")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Reading only: a test must not pause the user's music.
    #[test]
    fn reads_status_and_rejects_unknown_ops() {
        assert!(execute("media.control", &json!({"op": "explode"})).is_err());
        println!("{}", execute("media.status", &json!({"app": "spotify"})).unwrap());
    }
}
