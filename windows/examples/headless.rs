//! Throwaway server for the phone-side tests: no window, no real keystrokes.
//! Prints the QR payload for a fresh offer, then logs every action it would run.
use jevallene_agent::{server, store};
use serde_json::json;

#[tokio::main]
async fn main() -> store::Result<()> {
    let dir = std::env::temp_dir().join(format!("jv-headless-{}", store::random_hex(8)));
    std::fs::create_dir(&dir)?;
    let identity = store::Identity::load_or_create(&dir)?;
    std::fs::remove_dir_all(&dir)?;
    let db = store::Store::in_memory()?;
    db.add_app("Notepad", "C:\\Windows\\notepad.exe")?;
    db.add_sound("Klakson", "C:\\uji\\klakson.wav")?;
    let agent = server::Agent::new(
        db,
        Box::new(|action, args| {
            if action != "app.active" {
                println!("RUN {action} {args}");
            }
            // Made-up state, so the phone's screens have something to show.
            Ok(match action {
                "app.active" => json!({"app": "notepad.exe"}),
                "app.running" => json!({"running": [true]}),
                "audio.get" => json!({
                    "master": {"volume": 60, "muted": false}, "mic": {"volume": 80, "muted": true},
                    "outputs": [{"id": "o1", "name": "Speakers (uji)", "default": true}],
                    "inputs": [{"id": "i1", "name": "Microphone (uji)", "default": true}],
                    "apps": [{"app": "spotify.exe", "volume": 45, "muted": false}],
                }),
                a if a.starts_with("sound.") => json!({"playing": [], "queue": []}),
                "system.status" => json!({"cpu": 23, "ram": 57}),
                "media.status" => json!({"available": true, "playing": true, "title": "Lagu Uji", "artist": "Penyanyi"}),
                "obs.status" => json!({
                    "streaming": false, "recording": true, "scene": "Main", "scenes": ["Main", "Jeda"],
                    "sources": [{"name": "Kamera", "visible": true}], "inputs": [{"name": "Mic", "muted": false}],
                }),
                _ => json!({}),
            })
        }),
    );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let offer = agent.new_offer();
    println!(
        "{{\"v\":1,\"host\":\"127.0.0.1\",\"port\":{},\"fp\":\"{}\",\"token\":\"{}\"}}",
        listener.local_addr()?.port(),
        identity.fingerprint(),
        offer.token
    );
    println!("PIN {}", offer.pin);
    // Creating the file "jv-edit" in the temp folder stands in for an edit made in the PC window.
    let editor = agent.clone();
    std::thread::spawn(move || loop {
        std::thread::sleep(std::time::Duration::from_millis(500));
        let flag = std::env::temp_dir().join("jv-edit");
        if std::fs::remove_file(flag).is_ok() {
            let (mut deck, rev) = editor.deck();
            deck["profiles"][0]["deck"]["pages"][0]["buttons"][0]["label"] = json!("Dari PC");
            println!("EDIT {:?}", editor.set_deck(&deck, Some(rev)));
        }
    });
    server::serve(agent, server::tls_acceptor(&identity)?, listener).await;
    Ok(())
}
