//! Soundboard (PRD 5.3). One thread owns the audio devices; paths come from the PC's own library.
use rodio::{cpal, cpal::traits::HostTrait, Decoder, DeviceTrait,DeviceSinkBuilder, MixerDeviceSink, Player, Source};
use serde_json::{json, Value};
use std::{
    collections::{HashMap, VecDeque},
    fs::File,
    io::BufReader,
    sync::{mpsc, OnceLock},
    thread,
    time::{Duration, Instant},
};

pub const DEFAULT_STREAMS: usize = 8;
const MAX_QUEUE: usize = 100;
const TICK: Duration = Duration::from_millis(20);

type Result<T> = std::result::Result<T, String>;

#[derive(Clone, Debug, Default)]
pub struct Sound {
    pub id: String,
    pub path: String,
    pub volume: f32,
    /// Output device name; None is the Windows default.
    pub device: Option<String>,
    /// Also play on the default device, so you hear what goes to a virtual microphone.
    pub monitor: bool,
    pub fade_in: Duration,
    pub fade_out: Duration,
}

impl Sound {
    fn from_args(args: &Value) -> Result<Sound> {
        let text = |name: &str| args[name].as_str().map(String::from).ok_or(format!("missing \"{name}\""));
        let fade = |name: &str| match &args[name] {
            Value::Null => Ok(Duration::ZERO),
            v => v.as_u64().filter(|v| *v <= 10_000).map(Duration::from_millis).ok_or(format!("{name} must be 0..10000 ms")),
        };
        Ok(Sound {
            id: text("id")?,
            path: text("path")?,
            volume: args["volume"].as_f64().unwrap_or(100.0).clamp(0.0, 100.0) as f32 / 100.0,
            device: args["device"].as_str().filter(|d| !d.is_empty()).map(String::from),
            monitor: args["monitor"] == true,
            fade_in: fade("fadeIn")?,
            fade_out: fade("fadeOut")?,
        })
    }
}

pub trait Voice {
    fn set_volume(&self, volume: f32);
    fn set_paused(&self, paused: bool);
    fn paused(&self) -> bool;
    fn finished(&self) -> bool;
}

pub trait Output {
    /// Starts one sound. Dropping the voices stops it.
    fn start(&mut self, sound: &Sound, looped: bool) -> Result<Vec<Box<dyn Voice>>>;
}

struct Playing {
    sound: Sound,
    voices: Vec<Box<dyn Voice>>,
    looped: bool,
    queued: bool,
    fading: Option<Instant>,
}

pub struct Board<O: Output> {
    output: O,
    playing: Vec<Playing>,
    queue: VecDeque<Sound>,
    pub limit: usize,
}

impl<O: Output> Board<O> {
    pub fn new(output: O) -> Board<O> {
        Board { output, playing: Vec::new(), queue: VecDeque::new(), limit: DEFAULT_STREAMS }
    }

    fn start(&mut self, sound: Sound, looped: bool, queued: bool) -> Result<()> {
        if self.playing.iter().filter(|p| p.fading.is_none()).count() >= self.limit {
            return Err(format!("{} sounds are already playing", self.limit));
        }
        let voices = self.output.start(&sound, looped)?;
        self.playing.push(Playing { sound, voices, looped, queued, fading: None });
        Ok(())
    }

    /// Stops matching sounds, fading out those that ask for it. None means all of them.
    pub fn stop(&mut self, id: Option<&str>) {
        for p in &mut self.playing {
            if id.is_none_or(|id| p.sound.id == id) && p.fading.is_none() {
                p.fading = Some(Instant::now());
            }
        }
        self.tick();
    }

    fn is_playing(&self, id: &str) -> bool {
        self.playing.iter().any(|p| p.sound.id == id && p.fading.is_none())
    }

    pub fn play(&mut self, sound: Sound, mode: &str) -> Result<()> {
        match mode {
            // Like Discord: pressing again cuts this sound and starts it over; other sounds keep playing.
            "play" => {
                self.playing.retain(|p| p.sound.id != sound.id);
                self.start(sound, false, false)
            }
            "toggle" | "loop" if self.is_playing(&sound.id) => {
                self.stop(Some(&sound.id));
                Ok(())
            }
            "toggle" => self.start(sound, false, false),
            "loop" => self.start(sound, true, false),
            _ => Err("mode must be play, toggle or loop".into()),
        }
    }

    /// Pauses matching sounds, or resumes them if all of them are already paused.
    pub fn pause(&mut self, id: Option<&str>) {
        let matches = |p: &&Playing| id.is_none_or(|id| p.sound.id == id);
        let pause = self.playing.iter().filter(matches).any(|p| p.voices.iter().any(|v| !v.paused()));
        for p in self.playing.iter().filter(matches) {
            p.voices.iter().for_each(|v| v.set_paused(pause));
        }
    }

    pub fn enqueue(&mut self, sound: Sound) -> Result<()> {
        if self.queue.len() >= MAX_QUEUE {
            return Err("the queue is full".into());
        }
        self.queue.push_back(sound);
        self.tick();
        Ok(())
    }

    pub fn remove_queued(&mut self, index: usize) -> Result<()> {
        self.queue.remove(index).map(|_| ()).ok_or_else(|| "no such queue item".into())
    }

    pub fn next(&mut self) {
        for p in &mut self.playing {
            if p.queued && p.fading.is_none() {
                p.queued = false;
                p.fading = Some(Instant::now());
            }
        }
        self.tick();
    }

    pub fn clear_queue(&mut self) {
        self.queue.clear();
    }

    /// Advances fades and the queue, and forgets finished sounds.
    pub fn tick(&mut self) {
        self.playing.retain(|p| {
            if let Some(since) = p.fading {
                let done = since.elapsed().as_secs_f32() / p.sound.fade_out.as_secs_f32().max(f32::EPSILON);
                if done >= 1.0 {
                    return false;
                }
                p.voices.iter().for_each(|v| v.set_volume(p.sound.volume * (1.0 - done)));
            }
            !p.voices.iter().all(|v| v.finished())
        });
        while !self.playing.iter().any(|p| p.queued) {
            let Some(next) = self.queue.pop_front() else { break };
            // A file that cannot be played is skipped, not retried forever.
            if let Err(e) = self.start(next.clone(), false, true) {
                eprintln!("queued sound skipped: {e}");
            }
        }
    }

    pub fn status(&self) -> Value {
        let playing: Vec<Value> = self
            .playing
            .iter()
            .filter(|p| p.fading.is_none())
            .map(|p| json!({"id": p.sound.id, "loop": p.looped, "queued": p.queued, "paused": p.voices.iter().all(|v| v.paused())}))
            .collect();
        json!({"playing": playing, "queue": self.queue.iter().map(|s| s.id.as_str()).collect::<Vec<_>>()})
    }

    pub fn command(&mut self, action: &str, args: &Value) -> Result<Value> {
        if let Some(limit) = args["streams"].as_u64() {
            self.limit = limit.clamp(1, 16) as usize;
        }
        self.tick();
        let id = args["id"].as_str();
        match action {
            "sound.play" => self.play(Sound::from_args(args)?, args["mode"].as_str().unwrap_or("play"))?,
            "sound.hold" => match args["down"].as_bool().ok_or("missing \"down\"")? {
                true => {
                    let sound = Sound::from_args(args)?;
                    self.stop(Some(&sound.id));
                    self.start(sound, true, false)?
                }
                false => self.stop(id),
            },
            "sound.stop" => {
                if id.is_none() {
                    self.clear_queue();
                }
                self.stop(id)
            }
            "sound.pause" => self.pause(id),
            "sound.queue" => match args["op"].as_str() {
                Some("add") => self.enqueue(Sound::from_args(args)?)?,
                Some("remove") => self.remove_queued(args["index"].as_u64().ok_or("missing \"index\"")? as usize)?,
                Some("next") => self.next(),
                Some("clear") => self.clear_queue(),
                _ => return Err("op must be add, remove, next or clear".into()),
            },
            "sound.status" => {}
            _ => return Err(format!("unknown action \"{action}\"")),
        }
        Ok(self.status())
    }
}

#[derive(Default)]
pub struct Speakers {
    /// Opened devices are kept: opening one takes far longer than starting a sound.
    open: HashMap<Option<String>, MixerDeviceSink>,
}

impl Speakers {
    fn voice(&mut self, device: Option<&str>, sound: &Sound, looped: bool) -> Result<Box<dyn Voice>> {
        let key = device.map(String::from);
        if !self.open.contains_key(&key) {
            let builder = match device {
                None => DeviceSinkBuilder::from_default_device(),
                Some(name) => {
                    let found = cpal::default_host()
                        .output_devices()
                        .map_err(|e| e.to_string())?
                        .find(|d| d.description().is_ok_and(|d| d.name() == name))
                        .ok_or(format!("audio device \"{name}\" is not available"))?;
                    DeviceSinkBuilder::from_device(found)
                }
            };
            let mut sink = builder.and_then(|b| b.open_stream()).map_err(|e| e.to_string())?;
            sink.log_on_drop(false);
            self.open.insert(key.clone(), sink);
        }
        let player = Player::connect_new(self.open[&key].mixer());
        player.set_volume(sound.volume);
        let file = BufReader::new(open_file(&sound.path)?);
        // rodio panics on a zero fade; 1 ms is inaudible.
        let fade_in = sound.fade_in.max(Duration::from_millis(1));
        if looped {
            player.append(Decoder::new_looped(file).map_err(|e| e.to_string())?.fade_in(fade_in));
        } else {
            player.append(Decoder::new(file).map_err(|e| e.to_string())?.fade_in(fade_in));
        }
        Ok(Box::new(player))
    }
}

fn open_file(path: &str) -> Result<File> {
    File::open(path).map_err(|e| format!("cannot open the sound file: {e}"))
}

pub const AUDIO_TYPES: [&str; 5] = ["mp3", "wav", "ogg", "flac", "m4a"];

/// The audio files directly inside a folder, by name.
pub fn files_in(dir: &std::path::Path) -> Result<Vec<std::path::PathBuf>> {
    let mut files: Vec<_> = std::fs::read_dir(dir)
        .map_err(|e| e.to_string())?
        .filter_map(|entry| Some(entry.ok()?.path()))
        .filter(|path| {
            let extension = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
            path.is_file() && AUDIO_TYPES.contains(&extension.as_str())
        })
        .collect();
    files.sort();
    Ok(files)
}

/// Whether the file can be played, checked when it is added so a bad file fails on the PC.
pub fn probe(path: &str) -> Result<()> {
    Decoder::new(BufReader::new(open_file(path)?)).map(|_| ()).map_err(|e| format!("not a supported audio file: {e}"))
}

impl Voice for Player {
    fn set_volume(&self, volume: f32) {
        Player::set_volume(self, volume)
    }
    fn set_paused(&self, paused: bool) {
        if paused { self.pause() } else { self.play() }
    }
    fn paused(&self) -> bool {
        self.is_paused()
    }
    fn finished(&self) -> bool {
        self.empty()
    }
}

impl Output for Speakers {
    fn start(&mut self, sound: &Sound, looped: bool) -> Result<Vec<Box<dyn Voice>>> {
        let result = (|| {
            let mut voices = vec![self.voice(sound.device.as_deref(), sound, looped)?];
            if sound.monitor && sound.device.is_some() {
                voices.push(self.voice(None, sound, looped)?);
            }
            Ok(voices)
        })();
        // A device that was unplugged must be reopened next time.
        if result.is_err() {
            self.open.clear();
        }
        result
    }
}

type Request = (String, Value, mpsc::Sender<Result<Value>>);

pub fn execute(action: &str, args: &Value) -> Result<Value> {
    static ENGINE: OnceLock<mpsc::Sender<Request>> = OnceLock::new();
    let engine = ENGINE.get_or_init(|| {
        let (send, receive) = mpsc::channel::<Request>();
        thread::spawn(move || {
            let mut board = Board::new(Speakers::default());
            loop {
                match receive.recv_timeout(TICK) {
                    Ok((action, args, reply)) => {
                        // A decoder that panics on a bad file must not kill the engine for good.
                        let done = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| board.command(&action, &args)));
                        let _ = reply.send(done.unwrap_or_else(|p| {
                            let why = p.downcast_ref::<String>().cloned().or(p.downcast_ref::<&str>().map(|s| s.to_string()));
                            Err(format!("the soundboard crashed: {}", why.unwrap_or_default()))
                        }));
                    }
                    Err(mpsc::RecvTimeoutError::Timeout) => {
                        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| board.tick()));
                    }
                    Err(mpsc::RecvTimeoutError::Disconnected) => break,
                }
            }
        });
        send
    });
    let (reply, answer) = mpsc::channel();
    engine.send((action.to_string(), args.clone(), reply)).map_err(|_| "the soundboard stopped")?;
    answer.recv_timeout(Duration::from_secs(5)).map_err(|_| "the soundboard did not answer")?
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{cell::Cell, rc::Rc};

    #[derive(Clone, Default)]
    struct Fake {
        volume: Rc<Cell<f32>>,
        paused: Rc<Cell<bool>>,
        done: Rc<Cell<bool>>,
    }

    impl Voice for Fake {
        fn set_volume(&self, v: f32) {
            self.volume.set(v)
        }
        fn set_paused(&self, p: bool) {
            self.paused.set(p)
        }
        fn paused(&self) -> bool {
            self.paused.get()
        }
        fn finished(&self) -> bool {
            self.done.get()
        }
    }

    #[derive(Default)]
    struct Silent(Vec<(String, Fake)>);

    impl Output for Silent {
        fn start(&mut self, sound: &Sound, _: bool) -> Result<Vec<Box<dyn Voice>>> {
            if sound.id == "broken" {
                return Err("broken".into());
            }
            let voice = Fake::default();
            self.0.push((sound.id.clone(), voice.clone()));
            Ok(vec![Box::new(voice)])
        }
    }

    fn run(board: &mut Board<Silent>, action: &str, mut args: Value) -> Result<Value> {
        if args["id"].is_string() {
            args["path"] = json!("x.wav");
        }
        board.command(action, &args)
    }

    fn ids(status: &Value) -> Vec<&str> {
        status["playing"].as_array().unwrap().iter().map(|p| p["id"].as_str().unwrap()).collect()
    }

    #[test]
    fn overlap_limit_toggle_pause_and_stop() {
        let mut board = Board::new(Silent::default());
        let b = &mut board;
        run(b, "sound.play", json!({"id": "a", "streams": 2})).unwrap();
        // Pressing the same sound again restarts it instead of stacking a second copy.
        assert_eq!(ids(&run(b, "sound.play", json!({"id": "a"})).unwrap()), ["a"]);
        run(b, "sound.play", json!({"id": "c"})).unwrap();
        assert!(run(b, "sound.play", json!({"id": "b"})).is_err());
        run(b, "sound.play", json!({"id": "a"})).unwrap(); // a restart still works at the limit
        run(b, "sound.stop", json!({"id": "c"})).unwrap();
        let status = run(b, "sound.play", json!({"id": "a", "mode": "toggle"})).unwrap();
        assert!(ids(&status).is_empty());
        run(b, "sound.play", json!({"id": "b", "mode": "loop"})).unwrap();
        assert_eq!(run(b, "sound.pause", json!({})).unwrap()["playing"][0]["paused"], true);
        assert_eq!(run(b, "sound.pause", json!({})).unwrap()["playing"][0]["paused"], false);
        assert!(ids(&run(b, "sound.stop", json!({})).unwrap()).is_empty());
    }

    #[test]
    fn queue_plays_in_order_and_skips_broken_files() {
        let mut board = Board::new(Silent::default());
        for id in ["a", "broken", "b", "c"] {
            run(&mut board, "sound.queue", json!({"op": "add", "id": id})).unwrap();
        }
        assert_eq!(ids(&board.status()), ["a"]);
        board.output.0[0].1.done.set(true);
        board.tick();
        assert_eq!(ids(&board.status()), ["b"]);
        run(&mut board, "sound.queue", json!({"op": "next"})).unwrap();
        assert_eq!(ids(&board.status()), ["c"]);
        assert!(run(&mut board, "sound.queue", json!({"op": "remove", "index": 0})).is_err());
    }

    #[test]
    fn hold_fades_out_on_release() {
        let mut board = Board::new(Silent::default());
        run(&mut board, "sound.hold", json!({"id": "a", "down": true, "volume": 80, "fadeOut": 60})).unwrap();
        run(&mut board, "sound.hold", json!({"id": "a", "down": false})).unwrap();
        thread::sleep(Duration::from_millis(30));
        board.tick();
        let faded = board.output.0[0].1.volume.get();
        assert!(faded > 0.0 && faded < 0.8, "{faded}");
        thread::sleep(Duration::from_millis(50));
        board.tick();
        assert!(board.playing.is_empty());
        assert!(run(&mut board, "sound.play", json!({"id": "a", "fadeIn": 20000})).is_err());
    }

    // Decoding only, no device: a test must never make noise on the user's PC.
    #[test]
    fn probe_accepts_wav_and_rejects_text() {
        let folder = std::env::temp_dir().join(format!("jv-{}", crate::store::random_hex(8)));
        std::fs::create_dir_all(folder.join("sub.mp3")).unwrap();
        for file in ["b.WAV", "a.mp3", "notes.txt"] {
            std::fs::write(folder.join(file), b"x").unwrap();
        }
        let found: Vec<_> = files_in(&folder).unwrap().iter().map(|p| p.file_name().unwrap().to_owned()).collect();
        assert_eq!(found, ["a.mp3", "b.WAV"]);
        std::fs::remove_dir_all(&folder).unwrap();
        let dir = std::env::temp_dir();
        let name = crate::store::random_hex(8);
        let (wav, text) = (dir.join(format!("{name}.wav")), dir.join(format!("{name}.mp3")));
        let samples = [0u8; 800];
        let mut bytes = b"RIFF".to_vec();
        bytes.extend((36 + samples.len() as u32).to_le_bytes());
        bytes.extend(b"WAVEfmt ");
        for field in [16u32, 0x0001_0001, 8000, 16000, 0x0010_0002] {
            bytes.extend(field.to_le_bytes());
        }
        bytes.extend(b"data");
        bytes.extend((samples.len() as u32).to_le_bytes());
        bytes.extend(samples);
        std::fs::write(&wav, bytes).unwrap();
        std::fs::write(&text, b"not audio at all").unwrap();
        assert_eq!(probe(wav.to_str().unwrap()), Ok(()));
        assert!(probe(text.to_str().unwrap()).is_err());
        std::fs::remove_file(wav).unwrap();
        std::fs::remove_file(text).unwrap();
    }
}
