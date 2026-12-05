//! Macro engine (PRD 5.5). Steps are ordinary actions plus a few control words; limits are fixed.
use serde_json::Value;
use std::{
    collections::HashMap,
    sync::atomic::{AtomicBool, Ordering},
    thread,
    time::{Duration, Instant},
};

pub const MAX_ACTIONS: usize = 1000;
const MAX_TIME: Duration = Duration::from_secs(600);
const MAX_DEPTH: usize = 5;
const MAX_TIMES: u64 = 100;

type Result<T> = std::result::Result<T, String>;

pub trait Host {
    fn action(&mut self, action: &str, args: &Value) -> Result<()>;
    /// Executable name of the focused window, lower case.
    fn active_app(&self) -> String;
}

/// Rejects a macro that could never run within the limits, before anything is executed.
pub fn validate(steps: &Value) -> Result<()> {
    fn walk(steps: &Value, depth: usize, total: &mut usize) -> Result<()> {
        for step in steps.as_array().ok_or("steps must be a list")? {
            *total += 1;
            if *total > MAX_ACTIONS {
                return Err("macro is too long".into());
            }
            let args = &step["args"];
            match step["action"].as_str().ok_or("a step has no action")? {
                "repeat" => {
                    if depth >= MAX_DEPTH {
                        return Err("loops are nested too deeply".into());
                    }
                    if !args["times"].as_u64().is_some_and(|t| (1..=MAX_TIMES).contains(&t)) {
                        return Err("repeat must be 1..100 times".into());
                    }
                    walk(&args["steps"], depth + 1, total)?;
                }
                "if" => {
                    if depth >= MAX_DEPTH {
                        return Err("conditions are nested too deeply".into());
                    }
                    walk(&args["then"], depth + 1, total)?;
                    if !args["else"].is_null() {
                        walk(&args["else"], depth + 1, total)?;
                    }
                }
                // A macro cannot start or stop macros, or rewrite the deck.
                a if a.starts_with("macro.") || a.starts_with("deck.") => return Err(format!("\"{a}\" cannot be a step")),
                _ => {}
            }
        }
        Ok(())
    }
    walk(steps, 0, &mut 0)
}

enum Flow {
    Next,
    Stop,
}

struct Run<'a> {
    host: &'a mut dyn Host,
    cancel: &'a AtomicBool,
    started: Instant,
    done: usize,
    vars: HashMap<String, String>,
}

impl Run<'_> {
    fn check(&mut self) -> Result<()> {
        if self.cancel.load(Ordering::SeqCst) {
            return Err("stopped".into());
        }
        if self.started.elapsed() > MAX_TIME {
            return Err("macro ran longer than 10 minutes".into());
        }
        Ok(())
    }

    fn steps(&mut self, steps: &Value) -> Result<Flow> {
        for step in steps.as_array().into_iter().flatten() {
            self.check()?;
            self.done += 1;
            if self.done > MAX_ACTIONS {
                return Err("macro ran more than 1000 actions".into());
            }
            let args = &step["args"];
            let flow = match step["action"].as_str().unwrap_or("") {
                "delay" => {
                    let mut left = Duration::from_millis(args["ms"].as_u64().unwrap_or(0).min(600_000));
                    // Sleep in slices so Stop takes effect during a long delay.
                    while !left.is_zero() {
                        self.check()?;
                        let slice = left.min(Duration::from_millis(50));
                        thread::sleep(slice);
                        left -= slice;
                    }
                    Flow::Next
                }
                "stop" => Flow::Stop,
                "set" => {
                    let name = args["name"].as_str().ok_or("set needs a name")?;
                    let value = args["value"].as_str().unwrap_or("");
                    self.vars.insert(name.to_string(), value.to_string());
                    Flow::Next
                }
                "repeat" => {
                    let mut flow = Flow::Next;
                    for _ in 0..args["times"].as_u64().unwrap_or(0).min(MAX_TIMES) {
                        flow = self.steps(&args["steps"])?;
                        if matches!(flow, Flow::Stop) {
                            break;
                        }
                    }
                    flow
                }
                "if" => {
                    let yes = match (args["app"].as_str(), args["var"].as_str()) {
                        (Some(app), _) => self.host.active_app().eq_ignore_ascii_case(app),
                        (None, Some(var)) => {
                            self.vars.get(var).map(String::as_str).unwrap_or("") == args["equals"].as_str().unwrap_or("")
                        }
                        _ => return Err("condition needs \"app\" or \"var\"".into()),
                    };
                    self.steps(&args[if yes { "then" } else { "else" }])?
                }
                action => {
                    if let Err(e) = self.host.action(action, args) {
                        if step["ignoreError"] != true {
                            return Err(format!("{action}: {e}"));
                        }
                    }
                    Flow::Next
                }
            };
            if matches!(flow, Flow::Stop) {
                return Ok(Flow::Stop);
            }
        }
        Ok(Flow::Next)
    }
}

/// Runs a validated macro to its end, an error, or cancellation.
pub fn run(steps: &Value, host: &mut dyn Host, cancel: &AtomicBool) -> Result<()> {
    Run { host, cancel, started: Instant::now(), done: 0, vars: HashMap::new() }.steps(steps).map(|_| ())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[derive(Default)]
    struct Fake(Vec<String>);

    impl Host for Fake {
        fn action(&mut self, action: &str, _: &Value) -> Result<()> {
            self.0.push(action.to_string());
            if action == "boom" { Err("no".into()) } else { Ok(()) }
        }
        fn active_app(&self) -> String {
            "obs64.exe".into()
        }
    }

    fn go(steps: Value) -> (Result<()>, Vec<String>) {
        let mut host = Fake::default();
        let result = validate(&steps).and_then(|()| run(&steps, &mut host, &AtomicBool::new(false)));
        (result, host.0)
    }

    fn a(name: &str) -> Value {
        json!({"action": name, "args": {}})
    }

    #[test]
    fn repeat_condition_variable_and_stop() {
        let (result, ran) = go(json!([
            {"action": "repeat", "args": {"times": 2, "steps": [a("x")]}},
            {"action": "set", "args": {"name": "mode", "value": "live"}},
            {"action": "if", "args": {"var": "mode", "equals": "live", "then": [a("y")], "else": [a("no")]}},
            {"action": "if", "args": {"app": "OBS64.exe", "then": [a("z"), a("stop")]}},
            a("after"),
        ]));
        assert!(result.is_ok());
        assert_eq!(ran, ["x", "x", "y", "z"]);
    }

    #[test]
    fn errors_stop_unless_ignored() {
        let (result, ran) = go(json!([{"action": "boom", "args": {}, "ignoreError": true}, a("boom"), a("after")]));
        assert!(result.is_err());
        assert_eq!(ran, ["boom", "boom"]);
    }

    #[test]
    fn limits_hold() {
        let deep = (0..6).fold(a("x"), |inner, _| json!({"action": "repeat", "args": {"times": 1, "steps": [inner]}}));
        assert!(go(json!([deep])).0.is_err());
        assert!(go(json!([{"action": "repeat", "args": {"times": 101, "steps": []}}])).0.is_err());
        assert!(go(json!([a("macro.run")])).0.is_err());
        let (result, ran) = go(json!([{"action": "repeat", "args": {"times": 100, "steps": vec![a("x"); 20]}}]));
        assert!(result.is_err());
        assert!(ran.len() < MAX_ACTIONS);
    }

    #[test]
    fn cancel_interrupts_a_delay() {
        let cancel = AtomicBool::new(false);
        let steps = json!([{"action": "delay", "args": {"ms": 60000}}]);
        let started = Instant::now();
        thread::scope(|s| {
            let handle = s.spawn(|| run(&steps, &mut Fake::default(), &cancel));
            thread::sleep(Duration::from_millis(100));
            cancel.store(true, Ordering::SeqCst);
            assert_eq!(handle.join().unwrap(), Err("stopped".to_string()));
        });
        assert!(started.elapsed() < Duration::from_secs(5));
    }
}
