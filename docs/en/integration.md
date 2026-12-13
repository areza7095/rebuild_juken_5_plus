# Integration plan — ESP32 bridge → online telemetry → webapp

**English** · [Bahasa Indonesia](../id/integration.md)

> **Status:** phase 0 firmware code committed (bench bring-up waits for parts) ·
> **phase 1 server-side implemented and verified locally** — broker + per-device ACL,
> MQTT→MySQL ingest (idempotent QoS-1 upsert), Next.js webapp with auth and live gauges
> driven by [`tools/sim-esp.mjs`](../../tools/sim-esp.mjs) ·
> **phase 2 server/webapp side implemented and verified locally** — GPS ingest +
> haversine distance, ride history with Recharts, MapLibre track + live position map,
> multi-motor garage CRUD (photo, purge-on-delete). Still waiting for hardware:
> the ESP32 WiFi/MQTT firmware, the real ECU link, the GPS module, and the phase-1
> exit test (open the web from another phone → gauges move). This document is the
> source of truth for the [`esp/`](../../esp/) target, the server schema and the
> webapp. Companions:
> [protocol spec](juken5-protocol-spec.md) · [`opcodes.json`](../opcodes.json) ·
> [MQTT contract](mqtt-contract.md) · [`schema.sql`](../schema.sql).

## 1. Goal

Remote, online access to the engine level of the BRT Juken 5 Plus ECU from anywhere:

- **live gauges** in a webapp (RPM, TPS, AFR, EOT, MAP, IAT, BATT, PUMP, INJ),
- **ride history** with charts and a **GPS track on a map**,
- **read/write the ECU map** from the web (bulk + STM32-style CRC),
- **alerts to Telegram** (over-temp, lean AFR, low battery, ECU link lost).

The ESP32 is the permanent owner of the ECU link; the phone only needs its hotspot
for internet while riding.

## 2. Decisions

| # | Topic | Decision | Why |
|---|---|---|---|
| 1 | Transport to ECU | **Bluetooth SPP** (module already wired to the ECU) | proven by the Android app; standard SPP UUID `00001101-…` |
| 2 | Link owner | **ESP32 only** — auto-connects whenever ignition is on | phone no longer connects to the ECU; when direct access is needed, unplug the ESP and pair the phone |
| 3 | Phone access | **Webapp** (live / history / map / map R/W / alerts) | one interface everywhere; app unchanged |
| 4 | Android app | stays as a **direct debug tool** (unplug ESP → pair module) | protocol console & frame sender keep their value |
| 5 | Storage | **no SD card** — RAM ring buffer + onboard flash partition | telemetry is ~1 Hz (~150 B/frame); enough for multi-day offline |
| 6 | Uplink | **MQTT QoS 1** — home WiFi + **phone hotspot while riding** | built-in buffering/replay, decoupled channels |
| 7 | Database | **MySQL/MariaDB on own server** | ≈2.6 M rows/year at riding hours — a time-series DB is not needed; one DB for telemetry + relational |
| 8 | Webapp | **Next.js** + MapLibre | SSR, route handlers, free map tiles |
| 9 | Alerts | **Telegram bot** | simplest push channel |
| 10 | Firmware | **ESP-IDF** (chip: **ESP32-WROOM**, Classic BT) | Bluedroid SPP client + fine-grained buffering; ESP32-S3/C3/S2 have **no Classic BT → incompatible** |

## 3. Architecture

```
[ECU Juken 5] ──UART── [BT SPP module] ~~~~ [ESP32-WROOM]
                                                 │ ESP-IDF: SPP client + protocol state machine
                                                 │   1B00 keepalive 3 s → 1617/160A → A603 @1 Hz
                                                 ├─ ring buffer (RAM → flash partition)
                                                 ├─ GPS UART (phase 2)
                                                 └── MQTT QoS1 ──┬── home WiFi
                                                                 └── phone hotspot (while riding)
                                                        │
                    ┌───────────────────────────────────┴─────────────────────────┐
                    │ your server: Mosquitto/EMQX → MySQL/MariaDB ← Next.js       │
                    │                                     └── rule engine → Telegram
                    └─────────────────────────────────────────────────────────────┘
```

## 4. Component responsibilities

| Component | Owns | Does not own |
|---|---|---|
| **ESP32 firmware** | ECU link (handshake, keepalive, live session, auto-reconnect 2/5/10/30 s), parsing `A603`, buffering, MQTT publish, GPS | UI, ride segmentation, alerts logic |
| **Server** | broker, MySQL (rides, telemetry, gps, maps, alerts), rule engine, Telegram | raw ECU protocol |
| **Webapp** | live view, history/chart queries, map view, map R/W UX (confirmation), alert rules CRUD | direct ECU access |
| **Android app** | direct debug session when ESP is unplugged | being part of the online pipeline |

## 5. Phases

| Phase | Deliverable | Exit criterion |
|---|---|---|
| **0 — bench bring-up** | ESP-IDF skeleton, SPP client, protocol state machine on desk | `1B00 → 1B01` + `A603;…` visible in serial log |
| **1 — online pipeline** | WiFi manager (home + hotspot), MQTT publish, broker + MySQL + webapp **live gauges** | open the web from another phone → gauges move |
| **2 — history + GPS** | ride segmentation, history charts, GPS module, MapLibre track | one ride visible as map track + charts |
| **3 — alerts** | rule engine on server → Telegram | simulated over-temp → push arrives |
| **4 — map read/write** | `cmd/` channel, CRC-checked bulk transfer, `map_versions`, web confirm flow | read map from web, write it back, CRC matches |
| **5 — optional** | IMU/lean analytics, session compare, ECU WiFi transport (AP `192.168.2.6`) | — |

**Progress:** phase 0 code done (host tests: 157 checks, golden vectors from the Kotlin
port) — bench bring-up pending parts · phase 1 **server-side** verified locally
end-to-end (broker ACL, ingest idempotency + ride attribution, auth, SSE live gauges
against the simulator) — the ESP side of phase 1 waits for hardware · phase 2
**server/webapp side** done: GPS `track` batches → `gps_points`, ride distance
recomputed on ride close, `/api/rides` + telemetry/track endpoints, ride history
charts (Recharts), MapLibre track + live position map, garage CRUD with photo and
transactional purge-on-delete, the manual OTA console (upload → verify →
deploy → device adopts the build) and the fleet map `/map` (avatar/dot markers
stacked by zoom, device card popup, `?device=` row sync) — all verified against
the simulator (36-check E2E suite passes; the GPS *hardware* half of phase 2
waits for parts) · phases 3–5 not started.

## 6. Hardware (phase 0/1)

| Part | Spec | Note |
|---|---|---|
| MCU | **ESP32-WROOM-32** devkit | Classic BT required — S3/C3/S2 are BLE-only |
| Power | 12 V → 5 V buck + fuse + load-dump protection | switched by ignition; bulk capacitor for cranking dips |
| GPS (phase 2) | u-blox NEO-6M/7M or BN-880 (UART NMEA) | mounted with clear sky view |
| Optional (phase 5) | IMU (MPU-6050 / ICM-42688-P), buzzer | lean angle, local warnings |
| Placement | near the ECU BT module, antenna away from frame metal | BT range + WiFi/HDR |

## 7. Webapp contract (Next.js route handlers)

Server-side only: MySQL driver + MQTT client live in route handlers; the browser talks
to `/api/*` (SSE for live).

### 7.1 Auth (multi-user)

**Google sign-in is the product login.** A credentials provider is registered **only**
when `AUTH_USER` + `AUTH_PASS` are both set — it exists for local dev and the E2E suites
and must never be set in production. With Google configured the login page renders the
Google button only.

| Env | Meaning |
|---|---|
| `AUTH_GOOGLE_ID` / `AUTH_GOOGLE_SECRET` | OAuth client from Google Cloud Console; consent screen stays **Testing** until you publish it |
| `AUTH_ADMIN_EMAILS` | comma-separated bootstrap admin list (default `areza7095@gmail.com`); matched at sign-in and **never demoted** |
| `AUTH_USER` / `AUTH_PASS` | hidden test login (dev/E2E only — primary username becomes `admin`, any other username with the same password becomes a plain `user`) |
| `AUTH_SECRET` | JWT signing key, `openssl rand -base64 32` |
| `AUTH_URL` | the one origin users open (e.g. `http://localhost:3111`, `http://<app-lxc-ip>:3000`); Google's `redirect_uri` is built from it |

Redirect URIs (Google Cloud Console → Credentials → your OAuth client):
`http://<lan-ip>:3111/api/auth/callback/google` plus
`http://localhost:3111/api/auth/callback/google` for development.

Without `AUTH_URL`, Auth.js builds those URIs from the request URL — and Next
normalizes route request URLs to `localhost`, so the callback is only reachable
from the server machine itself. Set `AUTH_URL` to that one origin (origin only,
no path, no trailing slash) and open the app from it: session cookies are
per-origin.

Sessions are JWT (the proxy runs Node without touching the DB). The `users` row is
written in the `signIn` callback: Google upserts by email and fills `google_sub` +
profile; a pre-registered row (created from the Users menu) is matched by email so its
role sticks. Sessions minted before this upgrade carry no `uid` and read as signed out —
the user simply logs in once more.

### 7.2 Roles & ownership

| Role | Sees | Extra |
|---|---|---|
| `admin` | every device/ride, incl. unclaimed | `/users` menu (directory, roles, assign/release, delete) |
| `user` | only devices with `owner_id = <their id>` | claim unclaimed motors from the Garage |

- **Claim**: `POST /api/devices` — unknown id → created and owned by the caller;
  unclaimed (`owner_id NULL`) → claimed (`200 {claimed:true}`); owned by someone else →
  **409 `owned_by_other`** (admins reassign from the Users menu instead).
- **Unclaimed devices are admin-only** until claimed.
- **Delete a user** → every motor they owned is released (`owner_id NULL`); rides and
  telemetry history stay with the device. An admin cannot delete their own account, and
  the last admin can never be demoted or deleted.
- **Invisibility over 403**: a non-admin reaching someone else's device/ride gets
  **404** — the resource does not exist for that account. `/api/users*` is admin-only
  (401 unauthenticated, 403 non-admin).
- The SSE stream (`/api/live/stream`) resolves the caller's device set **once at
  connect time** and filters both the replayed snapshot and every `tele` delta; a
  claim/reassign shows up on reconnect.

### 7.3 Routes

| Route | Method | Purpose |
|---|---|---|
| `/api/auth/*` | — | NextAuth v5 handlers (Google + hidden test credentials) |
| `/api/devices` | GET | devices the caller may see + `last_seen`, link state |
| `/api/devices` | POST | register / claim a motor (409 if owned by someone else) |
| `/api/devices/:id` | PATCH/DELETE | garage edit / purge — owner or admin, else 404 |
| `/api/devices/:id/photo` | GET | garage photo bytes (owner or admin) |
| `/api/live/stream` | GET | SSE stream of the latest telemetry snapshot, scoped to the caller |
| `/api/rides?from&to` | GET | ride list, scoped to the caller's devices |
| `/api/rides/:id/telemetry` | GET | time series (selected metrics, downsampled) |
| `/api/rides/:id/track` | GET | GPS track as GeoJSON LineString |
| `/api/users` | GET/POST | user directory (admin) / pre-register an account (admin) |
| `/api/users/:id` | PATCH/DELETE | role, name, assign/release motors, delete account (admin) |
| `/api/map/latest` | GET | latest map bytes (base64) + crc32 + metadata |
| `/api/cmd/map_read` | POST | publish `cmd/map_read`, await `cmd_result` |
| `/api/cmd/map_apply` | POST | write map — requires explicit confirmation token |
| `/api/alerts/rules` `…/:id` | GET/POST/PATCH | alert rule CRUD (admin) |
| `/api/alerts` | GET | fired alerts for the caller's devices (ack state) |
| `/api/alerts/:id/ack` | POST | mark an alert read — per account |
| `/api/alerts/prefs` | GET/PUT | notification matrix / set one motor x rule cell |
| `/api/telegram/bind` | POST | mint the one-time `/start <code>` deep link for the caller |
| `/api/telegram/bind` | GET/DELETE | own binding status / unbind (`?user=<id>`, admin) |
| `/api/telegram/mute` | PUT | pause/resume the caller's notifications, binding kept |
| `/api/telegram/test` | POST | admin: queue a test message through the outbox |
| `/api/telegram/status` | GET | admin: bot identity, poller state, queue health, bindings |

Pages: `/login` (Google or the hidden test form), `/users` (admin only — non-admins get
the 404 page), `/firmware` (admin only), `/alerts`, `/`, `/map`, `/rides`, `/rides/:id`,
`/garage` all scoped by the same rules.

### 7.4 Telegram alerts (phase 3)

One **master bot** for the whole install (created with BotFather); accounts bind their
own chat instead of running one bot each.

| Env | Meaning |
|---|---|
| `TELEGRAM_BOT_TOKEN` | BotFather token — binding, sending and polling all stay off when unset |
| `TELEGRAM_API_BASE` | Bot API origin, default `https://api.telegram.org`; the E2E suites point it at a local mock, so tests never need a real token |

**Binding (per account).** The webapp mints a one-time `https://t.me/<bot>?start=<code>`
link (10 min TTL, single use, held in server memory); the server long-polls `getUpdates`
**only while a code is pending** and otherwise stays idle. A matching `/start` stores
`users.telegram_chat_id` + `telegram_bound_at`. The bound chat may be a DM or a
**group** — commands reach the bot even with privacy mode on, so binding a group works
and gives the fleet one shared channel. One chat per account; `telegram_muted` pauses
notifications without dropping the binding. The token follows the BT-PIN rule: env
only, **never committed**.

**Recipients.** An alert (rule × device) goes to the device owner's chat; alerts for an
unclaimed device go to every admin. A chat receives it only when `telegram_muted` is
false and `notification_prefs` does not mute that pair — preferences are strictly
**per account × motor × rule**, opt-out (no row = enabled).

**Send path (bounded by design).** The rule engine writes `alerts` plus rows in
`telegram_outbox` and never waits on the network. One drainer loop sends sequentially
(≈4 msg/s burst, ≥1 s between two messages to the same chat), honors 429
`retry_after`, circuit-breaks for 30 s after repeated failures, and gives up after
5 attempts (`status=failed`, visible on the admin panel). Flapping is absorbed
upstream by `min_duration_s` + `cooldown_s`, so a reconnect storm cannot fill the
queue; `tele_stale`/`ecu_link` checks run on a ~10 s timer that only exists while
such rules are enabled.

**Admin status.** `/alerts` shows the bot identity (`getMe`), poller state, queue
depth (pending / failed / oldest age / sent last hour), the binding list with detach
buttons, and a test send that travels through the same outbox.

## 8. Safety rules

1. **Telemetry and commands never share a channel** — `tele/` vs `cmd/` (see [MQTT contract](mqtt-contract.md)).
2. **Map writes only with the engine off**, gated in **two layers**: webapp confirmation UI *and* firmware rejecting the command while the engine runs.
3. Every command has a `cmd_id`, a `cmd_result` reply and a 10 s timeout; the server logs it (`cmd_log`).
4. Broker ACL: a device may publish only `tele/status/track/ride/cmd_result` and subscribe only `cmd` (+ optional `debug`).
5. Raw-frame `debug/` topic is off by default (rate-limited when enabled).

## 9. Bench tests & risks

| # | Risk | Test / mitigation |
|---|---|---|
| 1 | BT module model, baud, PIN unknown | identify module; Android app already connects (secure then insecure RFCOMM) — ESP must match baud |
| 2 | SPP client stability | plug/unplug the module repeatedly → auto-reconnect backoff 2/5/10/30 s must recover |
| 3 | WiFi roaming home ↔ hotspot | switch networks mid-live; buffered frames must flush in order |
| 4 | 12 V power quality (load dump, cranking) | protection on the buck input; scope it before trusting it on the bike |
| 5 | ~~`160A` max 25× arbitration between two senders~~ | **resolved** — ESP is the only sender; the phone never talks to the ECU |
| 6 | ECU logger mode 460800 baud | likely too fast over SPP — **not used in v1** (no SD, no logger pulls) |
| 7 | ECU WiFi AP (`192.168.2.6:80`, provisioning `#;8080;…`) | future transport option, phase 5 |

## 10. Related documents

- Protocol: [`juken5-protocol-spec.md`](juken5-protocol-spec.md) + [`opcodes.json`](../opcodes.json) (codegen source for `Opcodes.kt`/`Opcodes.swift`; the ESP port reads the same file)
- MQTT topics & payloads: [`mqtt-contract.md`](mqtt-contract.md)
- MySQL DDL: [`schema.sql`](../schema.sql)
