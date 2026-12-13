# MQTT contract v1 — ArTunning integration

**English** · [Bahasa Indonesia](../id/mqtt-contract.md)

> **Status:** planned. Machine-readable companion: [`opcodes.json`](../opcodes.json) (ECU
> frames). This document covers only the **server ↔ ESP32** side. Overview:
> [`integration.md`](integration.md).

## 1. Rules

- Topic prefix: **`artunning/v1/`** — a breaking change bumps the prefix to `v2`.
- Every payload carries `"v": 1` and `"ts"` (epoch milliseconds, UTC, ESP32 time synced via SNTP after WiFi).
- JSON, UTF-8, `InvariantCulture`-style numbers (dot decimal separator) — same rule as the ECU frames.
- QoS: telemetry & commands = **QoS 1** (at-least-once; server dedupes on `(device_id, ts)`), GPS track = QoS 0.
- `retain`: only `status/` (last-known state). Never retain `tele/`.

## 2. Authentication & ACL

| Client | Username | May publish | May subscribe |
|---|---|---|---|
| ESP32 | `dev-<device_id>` | `artunning/v1/{tele,status,track,ride,cmd_result}/<id>` | `artunning/v1/cmd/<id>`, `artunning/v1/debug/<id>` |
| Server / webapp | `backend` | everything under `artunning/v1/` | everything under `artunning/v1/` |

Passwords come from provisioning (NVS on the device, env on the server). The broker
listens on localhost; exposure to the internet is the server operator's choice
(reverse proxy / Tailscale), not required for v1.

## 3. Topics

| Topic | Dir | QoS | Retain | Payload |
|---|---|---|---|---|
| `artunning/v1/tele/<id>` | ESP → server | 1 | no | telemetry sample (§4.1) |
| `artunning/v1/status/<id>` | ESP → server | 1 | **yes** | link/health state (§4.2), LWT sets `online:false` |
| `artunning/v1/ride/<id>` | ESP → server | 1 | no | ride `begin` / `end` events (§4.3) |
| `artunning/v1/track/<id>` | ESP → server | 0 | no | GPS point batch (§4.4) |
| `artunning/v1/cmd/<id>` | server → ESP | 1 | no | command (§4.5) |
| `artunning/v1/cmd_result/<id>` | ESP → server | 1 | no | command result (§4.6) |
| `artunning/v1/debug/<id>` | ESP → server | 0 | no | raw TX/RX frames, off by default (§4.7) |

`<id>` = `device_id` (configurable, default derived from the MAC, e.g. `xsr-5cc17a`).

## 4. Payloads

### 4.1 `tele/` — telemetry sample

One message per `A603` frame (≈1 Hz). Values are **already scaled** exactly as the
Android/iOS apps scale them (`Metrics.kt`); field names follow `MetricKey.id`.

```json
{ "v": 1, "ts": 1794500000123, "rpm": 8234, "tps": 42, "afr": 12.50,
  "eot": 82.3, "map": 101.3, "iat": 31.2, "batt": 13.90,
  "pump": 0.012, "inj": 0.865, "core": 1, "lean": -18.4 }
```

| Key | Type | Unit | Source (`A603` token) |
|---|---|---|---|
| `rpm` | number | rpm | index 4 |
| `tps` | number | % | index 1 |
| `afr` | number | — | index 6 |
| `eot` | number | °C | index 5 ÷ 10 |
| `map` | number | kPa | index 7 ÷ 10 |
| `iat` | number | °C | index 8 ÷ 10 |
| `batt` | number | V | index 2 |
| `pump` | number | A | index 9 ÷ 1000 |
| `inj` | number | A | index 10 ÷ 1000 |
| `core` | int | — | index 3 (core id, compared on live entry) |
| `lean` | number | ° | IMU roll, **not** an `A603` token — see below |

`lean` is the one non-ECU field: the ESP32 reads it from the onboard IMU
(MPU-6050 / ICM-42688-P, phase 5) at the same ≈1 Hz cadence. **Signed: negative =
left, positive = right** (rider-view convention, ±60°). It is **optional** — the
key is absent when no IMU is fitted, so consumers must treat it as nullable.
Because it does not come from `MetricKey.id`, the Android app gains it as a
separate change.

No `ride_id` here: **the server assigns telemetry to a ride by timestamp window**
(`rides.started_at … ended_at`), so buffered offline frames still land in the right ride.

### 4.2 `status/` — device state (retained)

```json
{ "v": 1, "ts": 1794500000123, "online": true, "ecu": "connected",
  "rssi": -61, "fw": "0.1.0", "fw_state": "idle", "uptime_s": 1842,
  "heap_free": 91244, "buf_depth": 0, "ip": "10.42.0.5" }
```

- `ecu`: `connecting | connected | live | disconnected`
- `fw_state`: `idle | updating | applying | rolled_back` — OTA state (§4.5); the
  key is absent when `idle`. While `updating`, `fw_pct` (0–100) rides along so the
  webapp can show download progress. `rolled_back` means a new build failed its
  first boot and the bootloader reverted to the previous slot (kept until the
  next update attempt so the user sees it).
- `buf_depth`: frames waiting in the ring buffer (nonzero = uplink was down)
- LWT (last will): `{"v":1,"online":false}` on the same topic → server marks the device offline.

### 4.3 `ride/` — session events

```json
{ "v": 1, "event": "begin", "ts": 1794500000123 }
{ "v": 1, "event": "end",   "ts": 1794503600123 }
```

`begin` is published when the link reaches `live` after ≥60 s offline; `end` on link
loss or ignition off. The server creates/updates the `rides` row; telemetry inside the
window belongs to that ride.

### 4.4 `track/` — GPS batch (QoS 0)

Published every 5 s while a fix exists; batched points inside.

```json
{ "v": 1, "ts": 1794500000123, "fix": true, "points": [
  { "ts": 1794500000000, "lat": -6.1944, "lon": 106.8231, "alt": 12.3,
    "kph": 47.5, "hdg": 91.2, "sats": 11 } ] }
```

### 4.5 `cmd/` — commands (server → ESP)

```json
{ "v": 1, "cmd_id": "8f14e45f-…", "cmd": "map_read", "args": {}, "ts": 1794500000123 }
```

| `cmd` | `args` | Behavior |
|---|---|---|
| `ping` | — | liveness check → `cmd_result` with `uptime_s` |
| `reboot` | — | restart the ESP32 |
| `map_read` | — | fetch map bulk (`#B2#`, 10248 B + CRC32) → result carries base64 + `crc32` |
| `map_write` | `data_b64`, `crc32` | write map bulk; **rejected unless the engine is off** (firmware gate) |
| `update` | `url`, `sha256`, `size`, `version` | OTA pull of one build over HTTPS: verify SHA-256, write the inactive A/B slot, reboot. **Rejected unless the engine is off** (same gate as `map_write`). Acks with `cmd_result` immediately; download progress rides on `status` (`fw_state`/`fw_pct`, §4.2); the outcome after boot rides on `fw` + `fw_state` — a build that fails its first boot is reverted by the bootloader (`rolled_back`) |

Timeout: the server waits **10 s** for `cmd_result`, then marks `cmd_log.status = timeout`.

### 4.6 `cmd_result/` — replies (ESP → server)

```json
{ "v": 1, "cmd_id": "8f14e45f-…", "ok": true, "error": null,
  "result": { }, "ts": 1794500001123 }
```

`ok:false` carries `error` from a fixed set: `busy | engine_on | crc_mismatch |
ecu_no_reply | invalid_args | timeout | download_failed | sha_mismatch`.
For `update` the first `cmd_result` only accepts or refuses the request
(`stage:"downloading"` on accept); everything after it is reported on `status/`.

### 4.7 `debug/` — raw frames (optional, off by default)

```json
{ "v": 1, "ts": 1794500000123, "dir": "tx", "line": "160A" }
```

Rate-limited (≤20 msg/s) and behind ACL — this is the cloud twin of the Android
debug console.

## 5. Buffering & ordering

- The ESP32 keeps a **ring buffer** (RAM first, then the onboard flash partition) when
  the uplink is down; on reconnect it flushes **in publish order** with QoS 1.
- Duplicate delivery is expected → the server upserts on `(device_id, ts)` for `tele`
  and ignores repeated `cmd_id`s in `cmd_log`.
- GPS `track/` is QoS 0 on purpose: lost points are acceptable, stale ones are not.

## 6. Example flow

```
boot → status {online:true, ecu:connecting} → SPP connect → 1B00/1B01 → 1617/160A
     → status {ecu:live} → ride {begin}
     → tele ×N (1 Hz) → … riding, hotspot drops → ring buffer grows (buf_depth > 0)
     → hotspot back → status + buffered tele flush (in order) → ride {end} on ignition off
server: creates ride, assigns buffered samples by ts window, rule engine may fire Telegram alert

update (engine off, manual trigger from the webapp):
webapp → cmd {update, url, sha256, version} → cmd_result {ok, stage:downloading}
     → status {fw_state:updating, fw_pct:0…100} → status {fw_state:applying} → reboot
     → boot new build → status {fw:<new>, fw_state:idle}          (success)
     → boot fails → bootloader reverts → status {fw_state:rolled_back} (visible in webapp)
```
