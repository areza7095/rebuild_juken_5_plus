# Rencana integrasi — Jembatan ESP32 → telemetri online → webapp

[English](../en/integration.md) · **Bahasa Indonesia**

> **Status:** kode firmware fase 0 sudah di-commit (bench bring-up nunggu parts) ·
> **fase 1 sisi server selesai dan terverifikasi lokal** — broker + ACL per-device,
> ingest MQTT→MySQL (upsert QoS-1 idempoten), webapp Next.js dengan auth dan gauge live
> yang digerakkan [`tools/sim-esp.mjs`](../../tools/sim-esp.mjs) ·
> **fase 2 sisi server/webapp selesai dan terverifikasi lokal** — ingest GPS +
> jarak haversine, riwayat ride dengan Recharts, jejak MapLibre + peta posisi live,
> CRUD garage multi-motor (foto, purge saat hapus). Masih nunggu hardware:
> firmware WiFi/MQTT ESP32, link ECU asli, modul GPS, dan tes keluar fase 1
> (buka web dari HP lain → gauge bergerak). Dokumen ini source of truth untuk target
> [`esp/`](../../esp/), skema server, dan webapp. Pendamping:
> [spesifikasi protokol](juken5-protocol-spec.md) · [`opcodes.json`](../opcodes.json) ·
> [kontrak MQTT](mqtt-contract.md) · [`schema.sql`](../schema.sql).

## 1. Tujuan

Akses online ke level mesin ECU BRT Juken 5 Plus dari mana saja:

- **gauge live** di webapp (RPM, TPS, AFR, EOT, MAP, IAT, BATT, PUMP, INJ),
- **riwayat ride** dengan grafik + **jejak GPS di peta**,
- **baca/tulis map ECU** dari web (bulk + CRC ala STM32),
- **alert ke Telegram** (EOT tinggi, AFR lean, baterai lemah, link ECU putus).

ESP32 adalah pemilik tetap koneksi ke ECU; HP cukup menyediakan hotspot sebagai
internet saat riding.

## 2. Keputusan

| # | Topik | Keputusan | Alasan |
|---|---|---|---|
| 1 | Transport ke ECU | **Bluetooth SPP** (modul yang sudah terpasang di ECU) | terbukti di app Android; UUID SPP standar `00001101-…` |
| 2 | Pemilik link | **ESP32 saja** — auto-connect tiap kontak nyala | HP tidak perlu nyambung ke ECU; kalau butuh akses langsung, cabut ESP lalu pair HP |
| 3 | Akses dari HP | **Webapp** (live / riwayat / peta / baca-tulis map / alert) | satu antarmuka dari mana saja; app tidak diubah |
| 4 | Android app | tetap jadi **alat debug langsung** (cabut ESP → pair modul) | console protokol & pengirim frame tetap berguna |
| 5 | Storage | **tanpa SD** — ring buffer RAM + partisi flash onboard | telemetri ~1 Hz (~150 B/frame); cukup untuk berhari-hari offline |
| 6 | Uplink | **MQTT QoS 1** — WiFi rumah + **hotspot HP saat riding** | buffering/replay bawaan, channel terpisah |
| 7 | Database | **MySQL/MariaDB di server sendiri** | ≈2,6 juta baris/tahun saat jam riding — time-series DB tidak perlu; satu DB buat telemetri + relasional |
| 8 | Webapp | **Next.js** + MapLibre | SSR, route handler, tile peta gratis |
| 9 | Alert | **Telegram bot** | kanal push paling simpel |
| 10 | Firmware | **ESP-IDF** (chip: **ESP32-WROOM**, Classic BT) | Bluedroid SPP client + kontrol buffer halus; ESP32-S3/C3/S2 **tidak punya Classic BT → tidak cocok** |

## 3. Arsitektur

```
[ECU Juken 5] ──UART── [Modul BT SPP] ~~~~ [ESP32-WROOM]
                                                 │ ESP-IDF: SPP client + state machine protokol
                                                 │   keepalive 1B00 3 dtk → 1617/160A → A603 @1 Hz
                                                 ├─ ring buffer (RAM → partisi flash)
                                                 ├─ GPS UART (fase 2)
                                                 └── MQTT QoS1 ──┬── WiFi rumah
                                                                 └── hotspot HP (saat riding)
                                                        │
                    ┌───────────────────────────────────┴─────────────────────────┐
                    │ server lo: Mosquitto/EMQX → MySQL/MariaDB ← Next.js         │
                    │                                     └── rule engine → Telegram
                    └─────────────────────────────────────────────────────────────┘
```

## 4. Tanggung jawab komponen

| Komponen | Memiliki | Tidak memiliki |
|---|---|---|
| **Firmware ESP32** | link ECU (handshake, keepalive, sesi live, auto-reconnect 2/5/10/30 dtk), parse `A603`, buffering, publish MQTT, GPS | UI, segmentasi ride, logika alert |
| **Server** | broker, MySQL (rides, telemetri, gps, map, alert), rule engine, Telegram | protokol ECU mentah |
| **Webapp** | tampilan live, query riwayat/grafik, tampilan peta, UX baca/tulis map (konfirmasi), CRUD rule alert | akses langsung ke ECU |
| **Android app** | sesi debug langsung saat ESP dicabut | bagian dari pipeline online |

## 5. Fase

| Fase | Keluaran | Kriteria selesai |
|---|---|---|
| **0 — bench bring-up** | kerangka ESP-IDF, SPP client, state machine protokol di meja kerja | `1B00 → 1B01` + `A603;…` terlihat di log serial |
| **1 — pipeline online** | WiFi manager (rumah + hotspot), publish MQTT, broker + MySQL + **gauge live webapp** | buka web dari HP lain → gauge bergerak |
| **2 — riwayat + GPS** | segmentasi ride, grafik riwayat, modul GPS, jejak di MapLibre | satu ride tampil sebagai jejak peta + grafik |
| **3 — alert** | rule engine di server → Telegram | simulasi EOT tinggi → notif masuk |
| **4 — baca/tulis map** | channel `cmd/`, transfer bulk + CRC, `map_versions`, alur konfirmasi web | baca map dari web, tulis balik, CRC cocok |
| **5 — opsional** | analitik lean/IMU, perbandingan sesi, transport WiFi ECU (AP `192.168.2.6`) | — |

**Progres:** kode fase 0 selesai (host test: 157 cek, golden vector dari port Kotlin) —
bench bring-up nunggu parts · fase 1 **sisi server** terverifikasi lokal end-to-end
(ACL broker, idempotensi ingest + atribusi ride, auth, gauge live SSE terhadap
simulator) — sisi ESP fase 1 nunggu hardware · fase 2 **sisi server/webapp** selesai:
batch `track` GPS → `gps_points`, jarak ride dihitung ulang saat ride ditutup,
`/api/rides` + endpoint telemetri/jejak, grafik riwayat ride (Recharts), jejak
MapLibre + peta posisi live, CRUD garage dengan foto dan purge transaksional,
konsol OTA manual (upload → verifikasi → deploy → device adopsi build), plus
peta armada `/map` (marker avatar/dot menumpuk per zoom, kartu device saat
diklik, sinkron `?device=` dari baris) — semua terverifikasi terhadap simulator
(suite E2E 36 cek lulus; sisi *hardware* GPS fase 2 nunggu parts) · fase 3–5
belum mulai.

## 6. Hardware (fase 0/1)

| Komponen | Spesifikasi | Catatan |
|---|---|---|
| MCU | devkit **ESP32-WROOM-32** | Classic BT wajib — S3/C3/S2 hanya BLE |
| Power | buck 12 V → 5 V + fuse + proteksi load dump | nyala ikut kontak; kapasitor besar untuk saat cranking |
| GPS (fase 2) | u-blox NEO-6M/7M atau BN-880 (UART NMEA) | pasang dengan pandangan langit jelas |
| Opsional (fase 5) | IMU (MPU-6050 / ICM-42688-P), buzzer | lean angle, peringatan lokal |
| Pemasangan | dekat modul BT ECU, antenna jauh dari logam rangka | jangkauan BT + WiFi |

## 7. Kontrak webapp (route handler Next.js)

Hanya sisi server: driver MySQL + client MQTT hidup di route handler; browser bicara
ke `/api/*` (SSE untuk live).

### 7.1 Autentikasi (multi-user)

**Login produk adalah Google.** Provider credentials **hanya didaftarkan** kalau
`AUTH_USER` + `AUTH_PASS` keduanya di-set — itu untuk local dev dan suite E2E, dan
tidak boleh di-set di produksi. Kalau Google sudah dikonfigurasi, halaman login hanya
menampilkan tombol Google.

| Env | Arti |
|---|---|
| `AUTH_GOOGLE_ID` / `AUTH_GOOGLE_SECRET` | OAuth client dari Google Cloud Console; consent screen tetap **Testing** sampai kamu publish |
| `AUTH_ADMIN_EMAILS` | daftar admin bootstrap dipisah koma (default `areza7095@gmail.com`); dicocokkan saat sign-in dan **tidak pernah diturunkan** |
| `AUTH_USER` / `AUTH_PASS` | login test tersembunyi (hanya dev/E2E — username utama jadi `admin`, username lain dengan password sama jadi `user` biasa) |
| `AUTH_SECRET` | kunci tanda tangan JWT, `openssl rand -base64 32` |
| `AUTH_URL` | satu origin yang dibuka user (mis. `http://localhost:3111`, `http://<ip-lxc-app>:3000`); `redirect_uri` Google dibangun darinya |

URI redirect (Google Cloud Console → Credentials → OAuth client-mu):
`http://<ip-lan>:3111/api/auth/callback/google` plus
`http://localhost:3111/api/auth/callback/google` untuk development.

Tanpa `AUTH_URL`, Auth.js membangun URI itu dari URL request — dan Next
menormalisasi URL request route ke `localhost`, sehingga callback hanya bisa
dijangkau dari mesin server itu sendiri. Set `AUTH_URL` ke origin tersebut
(hanya origin, tanpa path, tanpa slash di akhir) dan buka aplikasi dari origin
itu: cookie sesi diper-origin.

Sesi pakai JWT (proxy jalan di Node tanpa menyentuh database). Baris `users` ditulis di
callback `signIn`: Google upsert berdasarkan email lalu mengisi `google_sub` + profil;
baris yang sudah didaftarkan manual (dari menu Users) dicocokkan lewat email sehingga
role-nya tetap berlaku. Sesi yang dibuat sebelum upgrade ini tidak punya `uid` dan
terbaca sebagai belum login — cukup login ulang sekali.

### 7.2 Role & kepemilikan

| Role | Yang terlihat | Tambahan |
|---|---|---|
| `admin` | semua device/ride, termasuk yang belum di-claim | menu `/users` (daftar akun, role, assign/release, hapus) |
| `user` | hanya device dengan `owner_id = id miliknya` | bisa claim motor yang belum di-claim dari Garage |

- **Claim**: `POST /api/devices` — id belum ada → dibuat dan langsung milik pemanggil;
  belum di-claim (`owner_id NULL`) → di-claim (`200 {claimed:true}`); sudah milik orang
  lain → **409 `owned_by_other`** (admin reassign lewat menu Users).
- **Device yang belum di-claim hanya terlihat admin** sampai ada yang claim.
- **Hapus user** → semua motor yang ia milik dilepas (`owner_id NULL`); riwayat ride dan
  telemetri tetap menempel di device. Admin tidak bisa menghapus akunnya sendiri, dan
  admin terakhir tidak pernah bisa diturunkan atau dihapus.
- **Invisible, bukan 403**: non-admin yang menembus device/ride milik orang lain mendapat
  **404** — sumber daya itu memang tidak ada untuk akun tersebut. `/api/users*` khusus
  admin (401 belum login, 403 non-admin).
- Stream SSE (`/api/live/stream`) menentukan set device pemanggil **sekali saat
  koneksi dibuka** dan menyaring snapshot ulangan maupun setiap delta `tele`;
  claim/reassign baru terlihat setelah reconnect.

### 7.3 Route

| Route | Method | Fungsi |
|---|---|---|
| `/api/auth/*` | — | handler NextAuth v5 (Google + kredensial test tersembunyi) |
| `/api/devices` | GET | device yang boleh dilihat pemanggil + `last_seen`, status link |
| `/api/devices` | POST | daftar / claim motor (409 kalau sudah milik orang lain) |
| `/api/devices/:id` | PATCH/DELETE | edit / purge garage — pemilik atau admin, selain itu 404 |
| `/api/devices/:id/photo` | GET | byte foto garage (pemilik atau admin) |
| `/api/live/stream` | GET | stream SSE snapshot telemetri terbaru, dibatasi pemanggil |
| `/api/rides?from&to` | GET | daftar ride, dibatasi device milik pemanggil |
| `/api/rides/:id/telemetry` | GET | deret waktu (metrik terpilih, downsample) |
| `/api/rides/:id/track` | GET | jejak GPS sebagai GeoJSON LineString |
| `/api/users` | GET/POST | daftar user (admin) / daftarkan akun manual (admin) |
| `/api/users/:id` | PATCH/DELETE | role, nama, assign/release motor, hapus akun (admin) |
| `/api/map/latest` | GET | byte map terakhir (base64) + crc32 + metadata |
| `/api/cmd/map_read` | POST | publish `cmd/map_read`, tunggu `cmd_result` |
| `/api/cmd/map_apply` | POST | tulis map — wajib token konfirmasi eksplisit |
| `/api/alerts/rules` `…/:id` | GET/POST/PATCH | CRUD rule alert (admin) |
| `/api/alerts` | GET | alert yang pernah menyala untuk device pemanggil (status ack) |
| `/api/alerts/:id/ack` | POST | tandai sudah dibaca — per akun |
| `/api/alerts/prefs` | GET/PUT | matriks notifikasi / set satu sel motor x rule |
| `/api/telegram/bind` | POST | buat deep link `/start <code>` sekali pakai untuk pemanggil |
| `/api/telegram/bind` | GET/DELETE | status ikatan sendiri / lepas ikatan (`?user=<id>`, admin) |
| `/api/telegram/mute` | PUT | jeda/lanjutkan notifikasi pemanggil, ikatan tetap ada |
| `/api/telegram/test` | POST | admin: antrekan pesan tes lewat outbox |
| `/api/telegram/status` | GET | admin: identitas bot, state poller, kesehatan antrean, daftar ikatan |

Halaman: `/login` (Google atau form test tersembunyi), `/users` (khusus admin —
non-admin mendapat halaman 404), `/firmware` (khusus admin), `/alerts`, `/`, `/map`,
`/rides`, `/rides/:id`, `/garage` — semuanya dibatasi oleh aturan yang sama.

### 7.4 Telegram (fase 3)

Satu **bot master** untuk seluruh instalasi (dibuat via BotFather); tiap akun mengikat
chat-nya sendiri, bukan menjalankan bot masing-masing.

| Env | Arti |
|---|---|
| `TELEGRAM_BOT_TOKEN` | token dari BotFather — binding, pengiriman dan polling semuanya mati kalau kosong |
| `TELEGRAM_API_BASE` | origin Bot API, default `https://api.telegram.org`; suite E2E menunjukkannya ke mock lokal sehingga test tidak butuh token asli |

**Binding (per akun).** Webapp membuat link `https://t.me/<bot>?start=<code>` sekali
pakai (TTL 10 menit, sekali pakai, disimpan di memori server); server long-poll
`getUpdates` **hanya saat ada kode pending**, selebihnya idle. `/start` yang cocok
menyimpan `users.telegram_chat_id` + `telegram_bound_at`. Chat yang diikat boleh DM
atau **grup** — command tetap diterima bot walau privacy mode aktif, jadi binding grup
bekerja dan memberi armada satu kanal bersama. Satu chat per akun; `telegram_muted`
jeda notifikasi tanpa melepas ikatan. Token mengikuti aturan PIN BT: hanya di env,
**tidak pernah di-commit**.

**Penerima.** Alert (rule × device) dikirim ke chat pemilik device; alert device yang
belum di-claim dikirim ke semua admin. Chat menerima hanya jika `telegram_muted` false
dan `notification_prefs` tidak membisukan pasangan itu — preferensi murni **per akun ×
motor × rule**, opt-out (tanpa baris = aktif).

**Jalur kirim (dibatasi sejak desain).** Rule engine hanya menulis `alerts` + baris di
`telegram_outbox` dan tidak pernah menunggu jaringan. Satu loop drainer mengirim
berurutan (≈4 dtk/s burst, ≥1 dtk antar dua pesan ke chat yang sama), menghormati 429
`retry_after`, circuit-break 30 dtk setelah gagal beruntun, dan berhenti setelah 5
percobaan (`status=failed` → panel admin). Flapping diserap di hulu oleh
`min_duration_s` + `cooldown_s`, sehingga badai reconnect tidak bisa membanjiri
antrean; cek `tele_stale`/`ecu_link` jalan di timer ~10 dtk yang hanya hidup kalau
rule semacam itu aktif.

**Status admin.** `/alerts` menampilkan identitas bot (`getMe`), state poller, kedalaman
antrean (pending / failed / umur tertua / terkirim 1 jam), daftar ikatan dengan tombol
lepas, dan tes kirim yang menempuh outbox yang sama.

## 8. Aturan keselamatan

1. **Telemetri dan perintah tidak pernah berbagi channel** — `tele/` vs `cmd/` (lihat [kontrak MQTT](mqtt-contract.md)).
2. **Tulis map hanya saat mesin mati**, dijaga **dua lapis**: UI konfirmasi webapp *dan* firmware menolak perintah selama mesin hidup.
3. Setiap perintah punya `cmd_id`, balasan `cmd_result`, dan timeout 10 dtk; server mencatatnya (`cmd_log`).
4. ACL broker: device hanya boleh publikasi `tele/status/track/ride/cmd_result` dan subscribe `cmd` (+ `debug` opsional).
5. Topic frame mentah `debug/` mati secara default (rate-limited saat diaktifkan).

## 9. Test bench & risiko

| # | Risiko | Test / mitigasi |
|---|---|---|
| 1 | Tipe/baud/PIN modul BT belum diketahui | identifikasi modul; app Android sudah bisa konek (secure lalu insecure RFCOMM) — ESP harus cocok baud-nya |
| 2 | Stabilitas SPP client | cabut-pasang modul berulang → auto-reconnect backoff 2/5/10/30 dtk harus pulih |
| 3 | Roaming WiFi rumah ↔ hotspot | pindah jaringan saat live; frame tersimpan harus terkirim berurutan |
| 4 | Kualitas daya 12 V (load dump, cranking) | proteksi di input buck; scope dulu sebelum dipercaya di motor |
| 5 | ~~Arbitrasi `160A` maks 25× antar dua pengirim~~ | **selesai** — ESP satu-satunya pengirim; HP tidak pernah ngomong ke ECU |
| 6 | Mode logger ECU 460800 baud | kemungkinan terlalu cepat lewat SPP — **tidak dipakai di v1** (tanpa SD, tanpa tarik logger) |
| 7 | AP WiFi ECU (`192.168.2.6:80`, provisioning `#;8080;…`) | opsi transport masa depan, fase 5 |

## 10. Dokumen terkait

- Protokol: [`juken5-protocol-spec.md`](juken5-protocol-spec.md) + [`opcodes.json`](../opcodes.json) (sumber codegen `Opcodes.kt`/`Opcodes.swift`; port ESP membaca file yang sama)
- Topik & payload MQTT: [`mqtt-contract.md`](mqtt-contract.md)
- DDL MySQL: [`schema.sql`](../schema.sql)
