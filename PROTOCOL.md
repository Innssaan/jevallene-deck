# Jevallene Deck Protocol v1

Source of truth for Android (`android/lib/protocol.dart`) and Windows (`windows/src/server.rs`). Based on PRD v1.2 sections 4.3 to 4.5 and 9.2.1.

## Transport

WebSocket over TLS on the LAN. The PC uses a self-signed certificate; the phone pins its SHA-256 fingerprint
(of the DER certificate, 64 hex characters) and never connects past a mismatch.

## QR payload

```json
{"v":1,"host":"192.168.1.10","port":47800,"fp":"<64 hex>","token":"<one-time token>"}
```

The token is single-use and expires after 2 minutes. PIN fallback: the user types host, port and the 6-digit PIN,
and confirms that the fingerprint shown on the phone matches the one on the PC.

## Envelope

Every frame is one JSON object:

```json
{"v":1,"id":"<unique per request>","type":"<type>","payload":{}}
```

| type          | direction | payload                                   |
| ------------- | --------- | ----------------------------------------- |
| `pair`        | phone, PC | `{"secret": token or PIN, "device": name}` |
| `pair.ok`     | PC, phone | `{"deviceId", "credential"}`              |
| `auth`        | phone, PC | `{"deviceId", "credential"}`              |
| `auth.ok`     | PC, phone | `{}`                                      |
| `command`     | phone, PC | `{"action", "args": {}}`                  |
| `ack`         | PC, phone | result data or `{}` (same `id`)         |
| `error`       | PC, phone | `{"code", "message"}` (same `id`)         |
| `ping`/`pong` | both      | `{}`                                      |

## Rules the PC must enforce

- Nothing except `pair`, `auth` and `ping` is accepted before `auth.ok`.
- A repeated command `id` from the same device is acknowledged again but not executed again.
- Rate limit: 20 commands per second per device, burst 50.
- Pairing: 5 failures per 10 minutes per source address, then a 10-minute lockout.
- Unknown `v`, `type` or `action` is rejected with `error`.
- Everything a connection holds down (`*.hold`) is released, and that device's macros are cancelled, when it drops.
- Per-device permissions: `input`, `launch`, `audio`, `sound`, `obs`, `media`, `deck`, `power` (off until the PC owner ticks it). `input` covers `key*`, `mouse*` and `text.type`. Reading (`*.get`, `*.list`,
  `*.status`) and releasing (`down: false`) are always allowed.
- Paths, the OBS port and the OBS password come from the PC; whatever the phone sends for them is discarded.
- Maximum frame size: 4 MiB.

## Discovery

The PC announces `_jevallene._tcp.local.` over mDNS with TXT `fp` (certificate fingerprint). The phone only moves
to an address whose certificate matches the pinned fingerprint.

## Actions

| action | args | ack data |
| --- | --- | --- |
| `key` | `{"keys": "ctrl+shift+s", "repeat"?: 1..100}` | |
| `key.hold` | `{"keys", "down": bool}` | |
| `mouse.click` | `{"button": "left" / "right" / "middle"}` | |
| `mouse.hold` | `{"button", "down": bool}` | |
| `mouse.scroll` | `{"steps": -20..20, not 0}` | |
| `mouse.move` | `{"dx", "dy"}`, each -2000..2000 | |
| `text.type` | `{"text": 1..2000 characters, "enter"?: bool}` | |
| `system.power` | `{"op": "lock" / "sleep" / "shutdown" / "restart" / "cancel"}`; shutdown and restart wait 10 s | |
| `system.status` | | `{"cpu", "ram"}` in percent |
| `launch`, `app.close` | `{"appId"}` from `apps.list`, never a path | |
| `apps.list` | | `{"apps": [{"id", "name", "icon": "data:<base64 PNG>" or null}]}` |
| `apps.running` | | `{"ids": [appId]}`: apps that have a window open |
| `deck.get` | | `{"deck": object or null}` |
| `deck.set` | `{"deck": {"profiles": [...]}}` (or legacy `{"pages": [...]}`) | |
| `status` | | `{"app": active program, "macros": running, "macroError"}` |
| `audio.get` | | `{"master", "mic", "outputs", "inputs", "apps"}` |
| `audio.set` | `{"target": "master" / "mic" / "app", "app"?, "volume"?, "delta"?, "mute"?: bool or "toggle"}` | |
| `audio.device` | `{"id"}` | |
| `sound.list` | | `{"sounds": [{"id", "name"}]}` |
| `sound.play` | `{"id", "mode"?: "play" / "toggle" / "loop", "fadeIn"?, "fadeOut"?}` | `play` (default) restarts that sound from the start |
| `sound.hold` | `{"id", "down": bool, "fadeIn"?, "fadeOut"?}` | |
| `sound.queue` | `{"op": "add" / "remove" / "next" / "clear", "id"?, "index"?}` | |
| `discord.mute`, `discord.deafen` | `{"op"?: "toggle" / "on" / "off"}` | Through Discord's local RPC; the PC adds the application credentials |
| `discord.leave` | `{}` | Leaves the voice channel |
| `sound.pause`, `sound.stop` | `{"id"?}` (none = all) | |
| `sound.status` | | `{"playing", "queue"}` |
| `media.control` | `{"app"?, "op": "play" / "pause" / "toggle" / "next" / "prev"}` | |
| `media.status` | | what Windows media control reports |
| `obs.stream`, `obs.record` | `{"op": "start" / "stop" / "toggle"}` | |
| `obs.scene` | `{"name"}` | |
| `obs.source` | `{"source", "scene"?, "visible"?}` (no `visible` = toggle) | |
| `obs.mute` | `{"input", "mute"?}` (no `mute` = toggle) | |
| `obs.status` | | `{"streaming", "recording", "scene", "scenes", "sources", "inputs"}` |
| `macro.run` | `{"steps": [{"action", "args", "ignoreError"?}]}` | |
| `macro.stop` | | cancels all of this device's macros |

## Macros

Steps are the actions above (except `macro.*` and `deck.*`) plus `delay {ms}`, `stop`, `set {name, value}`,
`repeat {times, steps}`, `if {app} or {var, equals}, then, else`. Limits: 1000 actions, 10 minutes, depth 5,
repeat 100, 4 running macros per device. Every step passes the same permission check as a button.

## Deck revision

`deck.get` returns `rev`; `status` reports the current `rev`; `deck.set` accepts `rev` (the one it was based on), returns the new one, and is refused when stale. `macro.run` with `again: "stop"` stops a running macro with the same steps instead of starting another.
