# ArTunning Monitor — tumpukan server

[English](../../server/README.md) · **Bahasa Indonesia**

MQTT broker (Mosquitto) + ingest (MQTT → MySQL) + webapp (Next.js) sebagai **satu
stack Docker Compose**. MySQL/MariaDB **tidak** di-container di sini — tetap di
LXC stateful yang sudah ada supaya backup tetap jalan.

Dokumen pendamping: [`docs/id/integration.md`](integration.md) ·
[`docs/id/mqtt-contract.md`](mqtt-contract.md) ·
[`docs/schema.sql`](../schema.sql)

## Layout

```
server/
├── docker-compose.yml      mosquitto + ingest + webapp
├── .env.example            salin ke .env, isi, JANGAN PERNAH commit .env
├── webapp.Dockerfile       build multi-stage ../webapp (output standalone)
├── mosquitto/
│   ├── mosquitto.conf      listener 0.0.0.0:1883, password+ACL aktif
│   └── entrypoint.sh       bikin passwd/ACL dari .env saat container start
└── ingest/
    ├── Dockerfile
    └── src/                config.js · db.js · index.js (mysql2 mentah)
```

## Deploy (Proxmox)

1. **Satu LXC Debian 12 baru dengan Docker** (1–2 vCPU / 1–2 GB RAM cukup).
   LXC MySQL/MariaDB yang sudah ada tidak disentuh.
2. Di LXC MySQL, buat database dan load DDL-nya:
   ```bash
   mysql -u root -p < docs/schema.sql     # bikin DB `artunning` + 14 tabel
   mysql -u root -p -e "CREATE USER 'artunning'@'%' IDENTIFIED BY '<pass-kuat>';
                        GRANT ALL ON artunning.* TO 'artunning'@'%'; FLUSH PRIVILEGES;"
   ```
3. Di LXC aplikasi:
   ```bash
   mkdir -p /opt/artunning && cd /opt/artunning
   # salin server/ (dan webapp/) dari repo, atau git clone di sana
   cd server && cp .env.example .env && nano .env
   docker compose up -d --build
   ```
4. Buka `http://<ip-lxc-app>:3000` dan login dengan Google.

### Checklist `.env`

| Variabel | Arti |
|---|---|
| `MQTT_BACKEND_PASSWORD` | password user `backend` (ingest + webapp) |
| `MQTT_DEVICES` | pasangan `device_id:password` untuk ESP32, dipisah spasi |
| `MYSQL_*` / `DATABASE_URL` | menunjuk ke LXC MySQL yang **sudah ada** |
| `AUTH_SECRET` | `openssl rand -base64 32` (atau `npx auth secret`) |
| `AUTH_GOOGLE_ID` / `AUTH_GOOGLE_SECRET` | OAuth client dari Google Cloud Console — **login produk** |
| `AUTH_ADMIN_EMAILS` | daftar admin bootstrap dipisah koma (default `areza7095@gmail.com`) |
| `AUTH_USER` / `AUTH_PASS` | login test tersembunyi — **hanya dev/E2E, jangan di-set di produksi** |
| `TELEGRAM_BOT_TOKEN` | token bot dari BotFather — **kosong = fitur alert Telegram mati**; rahasia, jangan pernah di-commit |
| `TELEGRAM_API_BASE` | origin Bot API (default `https://api.telegram.org`) — untuk E2E ditunjuk ke mock lokal |

Setelan Google (sekali saja):

1. Google Cloud Console → APIs & Services → OAuth consent screen → mode
   **Testing** sudah cukup untuk deploy privat; masukkan alamat yang boleh login
   sebagai test user.
2. Credentials → Create OAuth client ID → **Web application** → Authorized redirect
   URIs, satu per host yang kamu pakai:
   - compose produksi: `http://<ip-lxc-app>:3000/api/auth/callback/google`
   - dev box di LAN (`next start`, port 3111): `http://10.10.10.90:3111/api/auth/callback/google`
   - dev lokal: `http://localhost:3111/api/auth/callback/google`
3. Set `AUTH_URL` di `.env` ke origin yang dibuka user (mis.
   `http://<ip-lxc-app>:3000`) — Next menormalisasi URL request route ke
   `localhost`, sehingga tanpa itu callback OAuth dibangun untuk localhost dan
   login Google hanya jalan dari mesin server itu sendiri.
4. Salin client ID/secret ke `.env` sebagai `AUTH_GOOGLE_ID` / `AUTH_GOOGLE_SECRET`,
   lalu `docker compose up -d webapp`.

Role & kepemilikan motor: admin melihat semuanya (dan mendapat menu `/users` untuk
ganti role, assign/release motor, serta hapus akun); user biasa hanya melihat motor
miliknya dan bisa claim motor yang belum di-claim dari Garage. Menghapus user akan
melepas motor miliknya kembali ke status belum di-claim — riwayat ride tetap ada.
Detail: [`docs/id/integration.md` §7](integration.md).

Broker mendengarkan di `0.0.0.0:1883` — **LAN only**. ESP32 menjangkaunya dari
WiFi rumah atau hotspot HP. Pajakan ke internet sepenuhnya pilihanmu
(Tailscale / reverse proxy) dan tidak dibutuhkan untuk v1
([kontrak §2](mqtt-contract.md)).

## Verifikasi tanpa hardware

```bash
# terminal 1: simulator (publish status retained, ride begin/end, tele 1 Hz)
cd <repo> && node tools/sim-esp.mjs --duration 300

# terminal 2: pantau feed mentah sebagai user backend
mosquitto_sub -h <ip-lxc-app> -u backend -P '<MQTT_BACKEND_PASSWORD>' \
  -t 'artunning/v1/#' -v

# terminal 3: API webapp
curl -s http://<ip-lxc-app>:3000/api/devices | jq
```

Kriteria selesai fase 1: **buka web dari HP lain → gauge bergerak.**

Opsi simulator:

| Flag | Efek |
|---|---|
| `--duration 300` | jalan 300 dtk (default 60) |
| `--device xsr-5cc17a` | device id (harus cocok dengan entri di `MQTT_DEVICES`) |
| `--interval 0.5` | rate telemetri dalam detik (default 1) |
| `--no-ride` | lewati `ride/` begin/end |
| `--drop 10 5` | matikan uplink di t=10 dtk selama 5 dtk → LWT nyala, frame di-buffer lalu flush berurutan saat reconnect |

### Log verifikasi lokal (tanpa hardware)

Dijalankan di dev box Windows dengan config/DDL yang memang di-shipe di sini —
`mosquitto 2.1.2` + ACL hasil generate, MariaDB 10.11 lokal + `docs/schema.sql`,
`next build && next start`, dan `tools/sim-esp.mjs` sebagai device:

| Cek | Hasil |
|---|---|
| Auth/ACL broker | `backend` bebas pub/sub di bawah `artunning/v1/#`; `dev-<id>` hanya sampai `tele/status/track/ride/cmd_result` miliknya sendiri (publish) dan `cmd`/`debug` (subscribe) — 3 probe ke topik lain tidak pernah sampai; password salah + anonim ditolak saat connect |
| Ingest → MySQL | device ter-upsert, ride terbuka/tutup dengan `duration_s`, semua baris tele teratribusi ke ride yang terbuka; `duplicate(device_id,ts) = 0`, `unmatched_ride = 0` |
| Idempotensi QoS-1 | replay sampel identik tidak menambah baris dan nilai tetap (`8 → 8`, PASS) |
| E2E webapp (9 cek) | unauth `/` → **302** `/login`; unauth `/api/devices` + SSE → **401**; login gagal → tanpa cookie session; login sukses → cookie session; authed `/api/devices` → device dari MySQL; authed SSE → event `snapshot` + `tele`; gauge bergerak (RPM `3635 → 3139`, EOT `109,2 → 111,4 °C` dalam 12 dtk) |

Catatan Next.js 16.4.5: `middleware-manifest.json` memang **kosong** untuk
`proxy.ts` (proxy runtime Node) — itu expected; matcher-nya ada di
`.next/server/functions-config-manifest.json`. Jaga `src/proxy.ts` hanya
meng-export satu function (`default` atau bernama `proxy`) plus `config`
opsional — jangan re-export apa pun lagi dari file itu.

### Fase 2 (riwayat + GPS + garage) — log verifikasi lokal

Box yang sama, DDL yang sama, ditambah **upgrade `devices`** dari
`docs/schema.sql` (menambah `model` / `plate` / `photo` / `photo_mime` — untuk DB
fase 1 yang sudah ada jalankan blok `ALTER TABLE` di bagian bawah
`docs/schema.sql`; install baru sudah langsung dapat dari `CREATE TABLE`):

| Cek | Hasil |
|---|---|
| Ingest GPS | batch `track` sim → `gps_points` dengan dedupe `(device_id,ts)`; `rides.distance_m` dihitung ulang pakai haversine saat ride ditutup (25 titik → `distance_m = 395`) |
| API daftar ride | `/api/rides?limit=&device=` urut terbaru-dulu berisi durasi/jarak/status; unauth → **401** |
| API telemetri | `/api/rides/:id/telemetry?metrics=rpm,tps,afr&max=100` → titik rata-rata per bucket, whitelist metrik; id bukan angka → **400** |
| API jejak | `/api/rides/:id/track` → GeoJSON `LineString` (28 koordinat), ≤2000 titik, properti `maxKph` + array preview `times`/`speeds`/`leans`/`rpms`/`tps`/`afrs`/`eots` (per-vertex, selaras indeks — probe rute membacanya) |
| CRUD garage | create (regex ID, duplikat → **409**, id salah → **400**), PATCH json + multipart, foto ≤2 MB (tipe salah → **415**) disajikan dari `/api/devices/:id/photo` (daftar tidak pernah select blob) |
| Purge saat hapus | `DELETE /api/devices/:id` dalam **satu transaksi**: `{device:1, rides:1, telemetry:20, gps:20, maps:0, cmds:0, alerts:0}` — MySQL konfirmasi 0 orphan; snapshot SSE live ikut dibuang supaya motor keluar dari switcher/peta |
| Suite E2E (36 cek) | `webapp-e2e-phase2.ps1`: login → daftar ride/filter/multi-motor → telemetri + jejak → pipeline lean (telemetri → join jejak → halaman ride) → array preview → readout halaman ride → daftar device/create/409/400/patch → upload/serve foto/415 → hapus purge/404/foto-hilang → firmware OTA (upload/dup 409/versi salah 400 → saji bin + cocok SHA-256 → deploy offline 409 → deploy manual 202 → outcome reconcile `ok` → device adopsi versi → board + halaman) → unauth 401 — **36 PASS / 0 FAIL** |

Dua aturan Next 16.4.5 yang sering kena di sini (sudah ditangani di kode):

- **Cache Components**: `params` / `searchParams` harus di-await *di dalam*
  `<Suspense>` halaman (di-await di level page memblokir prerender); komponen
  client yang membaca data URL tidak boleh berada di luar boundary. Karena itu
  `SiteHeader` menurunkan link aktif dari `window.location.pathname` di dalam
  effect — tanpa `usePathname`.
- **Export route divalidasi**: state bersama (Map `snapshots` SSE) hidup di
  `src/lib/live-snapshots.ts`, bukan di `route.ts`, supaya handler DELETE
  garage bisa membuang snapshot device yang dihapus tanpa meng-import module
  route.

Catatan MapLibre: v6 menurunkan URL worker dari `import.meta.url`, yang
di-rewrite Turbopack menjadi path yang 404 (atau kena auth proxy) — peta lalu
nyala tanpa tile sama sekali dan mencatat *Worker failed to load*. Komponen
peta kini memakai **mapcn** (registry shadcn `@mapcn/map` — source di-vendor
ke `src/components/ui/map.tsx`, di-patch: `setWorkerUrl('/maplibre-worker')`
menggantikan default unpkg CDN). Route tersebut men-stream
`node_modules/maplibre-gl/dist/maplibre-gl-worker.mjs` (dikecualikan dari
auth proxy karena fetch worker tidak dijamin membawa cookie session), dan
`ui/map.tsx` meng-import `maplibre-gl/dist/maplibre-gl.css` secara eksplisit —
library-nya tidak menyuntik style-nya sendiri.

Tema terang/gelap: `next-themes` (`attribute="class"`) dengan tombol di
`SiteHeader` menyetel class `.dark` di `<html>`; mapcn mendeteksinya lewat
MutationObserver dan menukar style peta (CARTO positron ↔ dark-matter)
otomatis, begitu juga halaman lain lewat varian `dark:` Tailwind.

Basemap & konten peta: `map-view.tsx` jadi wrapper tipis di atas mapcn dan
memakai komponennya apa adanya — `<MapControls />` (zoom + kompas), marker
live (`MapMarker` + dot biru default `MarkerContent`, label di `MarkerTooltip`),
dan jejak ride (`MapRoute` dengan gaya default mapcn: `#4285F4`, lebar 3,
opasitas 0.8) — plus controller fit buatan sendiri karena mapcn tidak punya
auto-fit. Gaya peta murni CARTO (positron / dark-matter), tanpa layer tambahan;
DEM/hillshade pernah ada lewat proxy `/terrarium/:z/:x/:y` tapi sudah dibuang
bersama fiturnya. Atribusi tetap otomatis: © OSM + © CARTO dari source style.

### Multi-user (Google login, role, kepemilikan) — log verifikasi lokal

Box yang sama, `docs/schema.sql` sudah di-upgrade dengan **snippet multi-user**
(menambah tabel `users` + `devices.owner_id`), webapp di-build ulang dan
di-restart dengan `AUTH_USER`/`AUTH_PASS` terisi (creds Google di box ini masih
kosong):

| Cek | Hasil |
|---|---|
| Halaman login | menampilkan form credentials selama Google belum dikonfigurasi; payload RSC berisi `{"google":false,"testLogin":true}` — flag dibaca per request (`connection()`), tidak pernah di-bake saat build |
| Role | sesi admin membawa `role:"admin"`; username kedua dengan password sama login sebagai `user` |
| Scoping | non-admin `GET /api/devices` → hanya motor sendiri (0 sebelum claim, 1 sesudah); `GET /api/rides` → hanya device sendiri; detail/telemetri/jejak ride milik orang lain → **404** |
| Alur claim | motor belum di-claim → `POST /api/devices` → `200 {claimed:true}`; claim ulang milik sendiri → **409**; claim motor yang sudah diambil → **409 `owned_by_other`** |
| Tulis lintas user | PATCH/DELETE pada device milik orang lain → **404** (invisible, bukan 403) |
| Menu Users | `/api/users` → **403** untuk non-admin, halaman `/users` → body 404; admin mendapat direktori + pilih role + assign/release + hapus |
| Guard | admin terakhir tidak bisa diturunkan (**409**), admin tidak bisa hapus diri sendiri (**409**), hapus user melepas motornya (`devicesReleased ≥ 1`) dan riwayat ride tetap utuh |
| Banner error | aksi yang ditolak tetap menampilkan pesannya setelah direktori di-refresh (reload tidak lagi menghapusnya) |
| Suite E2E (34 cek) | `webapp-e2e-users.ps1`: login → direktori → create/dup/email-salah → scoping → claim → isolasi ride → 404 lintas user → guard role → assign/release → hapus/melepas → **34 PASS / 0 FAIL** |
| Regresi | `webapp-e2e-phase2.ps1` tetap **36 PASS / 0 FAIL** |

Sesi yang dibuat sebelum upgrade ini tidak punya `uid` di JWT dan terbaca sebagai
belum login — pengguna cukup login ulang sekali setelah deploy.

## Operasi

```bash
docker compose logs -f ingest     # pipa MQTT -> MySQL
docker compose logs -f mosquitto  # keputusan ACL/auth broker
docker compose up -d --build      # redeploy setelah git pull
```

- **Nambah device**: tambahkan `id:password` ke `MQTT_DEVICES`, lalu
  `docker compose up -d mosquitto`. ACL dibuat ulang saat start.
- **Ganti kredensial**: edit `.env`, `docker compose up -d mosquitto`.
- **Retention**: telemetri mentah dipurge setelah 90 hari — SQL-nya dikomentari
  di bagian bawah [`docs/schema.sql`](../schema.sql) (cron/event scheduler jadi
  urusan fase 2+).

## Kenapa Prisma hanya di webapp

Ingest adalah pipa tulis-banyak yang polos: `mysql2` mentah dengan
`ON DUPLICATE KEY UPDATE` eksplisit — tanpa ORM di jalur panas. Prisma hidup di
webapp sebagai lapisan query/validasi yang mencerminkan
[`docs/schema.sql`](../schema.sql). **Tanpa Prisma migration**: DDL selamanya
dimiliki `docs/schema.sql`, jadi `prisma db push` / `migrate` sengaja tidak
pernah dijalankan.
