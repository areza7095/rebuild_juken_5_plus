# Kontrak MQTT v1 — integrasi ArTunning

[English](../en/mqtt-contract.md) · **Bahasa Indonesia**

> **Status:** rencana. Pendamping machine-readable: [`opcodes.json`](../opcodes.json)
> (frame ECU). Dokumen ini hanya menutup sisi **server ↔ ESP32**. Gambaran umum:
> [`integration.md`](integration.md).

## 1. Aturan

- Prefiks topik: **`artunning/v1/`** — perubahan breaking menaikkan prefiks ke `v2`.
- Setiap payload membawa `"v": 1` dan `"ts"` (epoch milidetik, UTC, waktu ESP32
  disinkronkan via SNTP setelah WiFi nyambung).
- JSON, UTF-8, angka pemisah titik — aturan sama dengan frame ECU.
- QoS: telemetri & perintah = **QoS 1** (at-least-once; server dedupe pada
  `(device_id, ts)`), jejak GPS = QoS 0.
- `retain`: hanya `status/` (state terakhir). Jangan pernah retain `tele/`.

## 2. Autentikasi & ACL

| Klien | Username | Boleh publikasi | Boleh subscribe |
|---|---|---|---|
| ESP32 | `dev-<device_id>` | `artunning/v1/{tele,status,track,ride,cmd_result}/<id>` | `artunning/v1/cmd/<id>`, `artunning/v1/debug/<id>` |
| Server / webapp | `backend` | semua di bawah `artunning/v1/` | semua di bawah `artunning/v1/` |

Password dari provisioning (NVS di device, env di server). Broker mendengarkan di
localhost; ekspos ke internet adalah pilihan operator server (reverse proxy /
Tailscale), tidak wajib untuk v1.

## 3. Topik

| Topik | Arah | QoS | Retain | Payload |
|---|---|---|---|---|
| `artunning/v1/tele/<id>` | ESP → server | 1 | tidak | sampel telemetri (§4.1) |
| `artunning/v1/status/<id>` | ESP → server | 1 | **ya** | status link/kesehatan (§4.2), LWT menyet `online:false` |
| `artunning/v1/ride/<id>` | ESP → server | 1 | tidak | event ride `begin` / `end` (§4.3) |
| `artunning/v1/track/<id>` | ESP → server | 0 | tidak | batch titik GPS (§4.4) |
| `artunning/v1/cmd/<id>` | server → ESP | 1 | tidak | perintah (§4.5) |
| `artunning/v1/cmd_result/<id>` | ESP → server | 1 | tidak | hasil perintah (§4.6) |
| `artunning/v1/debug/<id>` | ESP → server | 0 | tidak | frame TX/RX mentah, mati default (§4.7) |

`<id>` = `device_id` (bisa dikonfigurasi, default dari MAC, mis. `xsr-5cc17a`).

## 4. Payload

### 4.1 `tele/` — sampel telemetri

Satu pesan per frame `A603` (±1 Hz). Nilai **sudah diskalakan** persis seperti app
Android/iOS menskalakan (`Metrics.kt`); nama field mengikuti `MetricKey.id`.

```json
{ "v": 1, "ts": 1794500000123, "rpm": 8234, "tps": 42, "afr": 12.50,
  "eot": 82.3, "map": 101.3, "iat": 31.2, "batt": 13.90,
  "pump": 0.012, "inj": 0.865, "core": 1, "lean": -18.4 }
```

| Key | Tipe | Satuan | Sumber (token `A603`) |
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
| `core` | int | — | index 3 (id core, dibandingkan saat masuk live) |
| `lean` | number | ° | roll IMU, **bukan** token `A603` — lihat di bawah |

`lean` adalah satu-satunya field non-ECU: ESP32 membacanya dari IMU onboard
(MPU-6050 / ICM-42688-P, phase 5) dengan cadence ≈1 Hz yang sama. **Bertanda:
negatif = kiri, positif = kanan** (konvensi dari sisi rider, ±60°). **Opsional** —
key hilang kalau IMU tidak dipasang, jadi konsumen wajib memperlakukannya sebagai
nullable. Karena tidak datang dari `MetricKey.id`, app Android mendapatkannya lewat
perubahan terpisah.

Tidak ada `ride_id` di sini: **server yang menugaskan telemetri ke sebuah ride lewat
jendela waktu** (`rides.started_at … ended_at`), sehingga frame offline yang tertahan
tetap masuk ke ride yang benar.

### 4.2 `status/` — status device (retained)

```json
{ "v": 1, "ts": 1794500000123, "online": true, "ecu": "connected",
  "rssi": -61, "fw": "0.1.0", "fw_state": "idle", "uptime_s": 1842,
  "heap_free": 91244, "buf_depth": 0, "ip": "10.42.0.5" }
```

- `ecu`: `connecting | connected | live | disconnected`
- `fw_state`: `idle | updating | applying | rolled_back` — state OTA (§4.5); key
  absen saat `idle`. Selama `updating`, `fw_pct` (0–100) menyertai supaya webapp
  bisa menampilkan progres unduhan. `rolled_back` berarti build baru gagal boot
  pertama dan bootloader kembali ke slot sebelumnya (disimpan sampai percobaan
  update berikutnya supaya pengguna melihatnya).
- `buf_depth`: frame yang menunggu di ring buffer (nol = uplink lancar)
- LWT (last will): `{"v":1,"online":false}` di topik yang sama → server menandai device offline.

### 4.3 `ride/` — event sesi

```json
{ "v": 1, "event": "begin", "ts": 1794500000123 }
{ "v": 1, "event": "end",   "ts": 1794503600123 }
```

`begin` dipublikasikan saat link mencapai `live` setelah ≥60 dtk offline; `end` saat
link putus atau kontak mati. Server membuat/memperbarui baris `rides`; telemetri di
dalam jendela itu milik ride tersebut.

### 4.4 `track/` — batch GPS (QoS 0)

Dipublikasikan tiap 5 dtk selama ada fix; titik di dalamnya di-batch.

```json
{ "v": 1, "ts": 1794500000123, "fix": true, "points": [
  { "ts": 1794500000000, "lat": -6.1944, "lon": 106.8231, "alt": 12.3,
    "kph": 47.5, "hdg": 91.2, "sats": 11 } ] }
```

### 4.5 `cmd/` — perintah (server → ESP)

```json
{ "v": 1, "cmd_id": "8f14e45f-…", "cmd": "map_read", "args": {}, "ts": 1794500000123 }
```

| `cmd` | `args` | Perilaku |
|---|---|---|
| `ping` | — | cek liveness → `cmd_result` berisi `uptime_s` |
| `reboot` | — | restart ESP32 |
| `map_read` | — | ambil bulk map (`#B2#`, 10248 B + CRC32) → result berisi base64 + `crc32` |
| `map_write` | `data_b64`, `crc32` | tulis bulk map; **ditolak kecuali mesin mati** (gerbang firmware) |
| `update` | `url`, `sha256`, `size`, `version` | OTA pull satu build lewat HTTPS: verifikasi SHA-256, tulis slot A/B yang tidak aktif, reboot. **Ditolak kecuali mesin mati** (gerbang sama dengan `map_write`). Meng-ack dengan `cmd_result` segera; progres unduhan lewat `status` (`fw_state`/`fw_pct`, §4.2); hasil setelah boot lewat `fw` + `fw_state` — build yang gagal boot pertama dibalikkan bootloader (`rolled_back`) |

Timeout: server menunggu `cmd_result` selama **10 dtk**, lalu menandai
`cmd_log.status = timeout`.

### 4.6 `cmd_result/` — balasan (ESP → server)

```json
{ "v": 1, "cmd_id": "8f14e45f-…", "ok": true, "error": null,
  "result": { }, "ts": 1794500001123 }
```

`ok:false` membawa `error` dari himpunan tetap: `busy | engine_on | crc_mismatch |
ecu_no_reply | invalid_args | timeout | download_failed | sha_mismatch`.
Untuk `update`, `cmd_result` pertama hanya menerima atau menolak permintaan
(`stage:"downloading"` saat diterima); sisanya dilaporkan lewat `status/`.

### 4.7 `debug/` — frame mentah (opsional, mati default)

```json
{ "v": 1, "ts": 1794500000123, "dir": "tx", "line": "160A" }
```

Di-rate-limit (≤20 msg/dtk) dan di belakang ACL — ini kembaran cloud dari debug
console Android.

## 5. Buffering & urutan

- ESP32 menyimpan **ring buffer** (RAM dulu, lalu partisi flash onboard) saat uplink
  putus; saat reconnect di-flush **sesuai urutan publikasi** dengan QoS 1.
- Duplikasi pengiriman itu wajar → server upsert pada `(device_id, ts)` untuk `tele`
  dan mengabaikan `cmd_id` ganda di `cmd_log`.
- `track/` sengaja QoS 0: titik hilang masih bisa diterima, titik basi tidak.

## 6. Contoh alur

```
boot → status {online:true, ecu:connecting} → SPP connect → 1B00/1B01 → 1617/160A
     → status {ecu:live} → ride {begin}
     → tele ×N (1 Hz) → … riding, hotspot putus → ring buffer tumbuh (buf_depth > 0)
     → hotspot balik → status + flush tele tertahan (urut) → ride {end} saat kontak mati
server: membuat ride, menugaskan sampel tertahan lewat jendela waktu, rule engine dapat memicu alert Telegram

update (mesin mati, pemicu manual dari webapp):
webapp → cmd {update, url, sha256, version} → cmd_result {ok, stage:downloading}
     → status {fw_state:updating, fw_pct:0…100} → status {fw_state:applying} → reboot
     → boot build baru → status {fw:<baru>, fw_state:idle}          (sukses)
     → boot gagal → bootloader balik → status {fw_state:rolled_back} (terlihat di webapp)
```
