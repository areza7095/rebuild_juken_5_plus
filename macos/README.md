# Juken 5 Plus — macOS (SwiftUI)

Rebuild app remap ECU **Bintang Racing Team Juken 5 Plus** sebagai aplikasi macOS native
(Swift 6, SwiftUI, macOS 14+). Transport: **Bluetooth SPP (RFCOMM) · WiFi TCP · USB Serial**.

> Dokumen ini = peta cepat. Sumber kebenaran protokol tetap
> `../docs/en/juken5-protocol-spec.md` + `../docs/opcodes.json`;
> design system: `../docs/design/nomadkit.md`.

## Struktur

```
macos/
├── Package.swift            # 4 target: JukenCore, JukenTransport, JukenMac, JukenCoreTests
├── Info.plist               # merge key (Bluetooth + LocalNetwork usage)
├── xtool.yml                # konfigurasi bundel xtool
├── Sources/
│   ├── JukenCore/           # protokol murni (port dari iOS xsr_juken_5) + bulk + queue
│   │   ├── Opcodes.swift    #   tabel opcode dari codegen (opcodes.json)
│   │   ├── FrameCodec.swift #   parse TX "1B00;" + reply "CODE;token…"
│   │   ├── LineSplitter.swift
│   │   ├── Crc32Stm32.swift #   CRC32 STM32 utk bulk map/cal
│   │   ├── ReplyDispatch.swift
│   │   ├── TelemetryParser.swift  # frame A603 (TPS/BAT/RPM/EOT/AFR/MAP/IAT/PUMP/INJ)
│   │   ├── LiveSession.swift      # state machine: 1B00→1617→160A, keepalive 3s, wd 17s
│   │   ├── Metrics.swift
│   │   ├── BulkTransfer.swift     # marker #B1#/#B2#/#B3# + *eE* + verifikasi CRC
│   │   ├── BulkReceiver.swift     # pengumpul payload berukuran TEPAT (cal/map)
│   │   ├── MapModel.swift         # coreJ6_t: 5 tabel 21×61 + serialisasi round-trip
│   │   ├── CalParser.swift        # cal_t 1012 B: identitas ECU + ecu_pt
│   │   ├── MapRowFrames.swift     # frame tulis baris 2601/2602/2603/2605 + diff
│   │   ├── ParamModel.swift       # Fase 3: 124 field 4 struct + frame 36xx + diff
│   │   ├── LoggerModel.swift      # Fase 4: log_t 28 B + frame 1505/166F/1632/150d + CSV
│   │   ├── AfrHistory.swift       # ring buffer riwayat AFR utk grafik Live
│   │   └── CommandQueue.swift     # korelasi request→balasan + retry (spec §5.1, §6.4)
│   ├── JukenTransport/      # TIDAK tahu protokol — hanya pipa byte (BytePipe)
│   │   ├── BytePipe.swift
│   │   ├── BluetoothTransport.swift  # IOBluetooth RFCOMM (SPP 0x1101 → fallback BRT)
│   │   ├── WifiTransport.swift       # NWConnection TCP, probe 0x00, buffer 4095
│   │   └── SerialTransport.swift     # POSIX termios 8N1 57600 + DTR (cu.* prioritas)
│   │       └─ setBaud 460800 via ioctl IOSSIOSPEED (Fase 4, mode logger)
│   └── JukenMac/            # SwiftUI app (semua di-gate #if os(macOS))
│       ├── JukenMacApp.swift
│       ├── AppViewModel.swift        # orkestrator: tick 250 ms, reconnect 2/5/10/30 s
│       ├── Theme.swift               # token NomadKit (Sand/Ocean/Forest + dark turunan)
│       ├── Components.swift          # StatusCard/Pill, Skeleton, MetricCard, DialGauge
│       ├── ContentView.swift         # NavigationSplitView + toolbar + menu
│       ├── ConnectScreen / LiveScreen / ConsoleScreen.swift
│       ├── MapScreen.swift           # Fase 2: baca/tulis peta + grid heatmap 21×61
│       ├── ParamScreen.swift         # Fase 3: 124 parameter + edit 10 field + verifikasi
│       └── LoggerScreen.swift        # Fase 4: baca log 1505/166F + tabel + grafik + CSV
└── Tests/JukenCoreTests/    # 118 test: 40 golden + 17 bulk/queue + 20 map/cal
                              #          + 20 param + 5 afr + 16 logger
```

## Desain (NomadKit, versi macOS)

- Sidebar `NavigationSplitView` (bukan tab bar WinForms) + toolbar berisi **StatusPill**.
- Gauge **dial RPM kustom** (busur 270°) — tampilan berbeda dari app Windows/Nevron.
- Setiap status SELALU ikon + teks (tidak pernah warna saja); skeleton saat offline-first.
- Warna: Sand `#D4A373` (aksi utama), Ocean `#0891B2` (info), Forest `#166534` (success),
  background `#FFFDF7`. Dark mode = turunan (lihat `Theme.swift`).

## Build & jalankan

### Di Mac (disarankan)

```bash
cd macos
swift test          # 118 unit test (tanpa hardware)
swift run JukenMac  # dev cepat — window SwiftUI
```

Bundel `.app`:

```bash
# opsi A: xtool 2.0 (beta) — butuh macOS toolchain + signing identity
xtool build
# opsi B: Xcode — File > New > Project dari Package.swift, atau drag folder ke Xcode
```

`Info.plist` otomatis meng-merge `NSBluetoothAlwaysUsageDescription`,
`NSBluetoothUsageDescription`, `NSLocalNetworkUsageDescription`.

### Di Windows/WSL (hanya JukenCore + test)

```bash
wsl -d Ubuntu-24.04 -- bash -lc "cd /mnt/c/.../rebuild_juken_5_plus/macos && swift test"
```

Target `JukenMac` di Linux hanya stub cetak pesan; file SwiftUI/IOBluetooth/Network
di-gate `#if os(macOS)` sehingga build Linux tetap hijau.

## Fase 1 — smoke test dengan ECU asli

1. **Transport mana pun** → Connect. Watch log Console:
   - `TX 1B00` → `RX 1B01` (handshake),
   - `TX 1617` → `TX 160A` tiap 500 ms → `RX A603;…` (live streaming).
2. Tab **Live**: dial RPM bergerak, kartu TPS/AFR/MAP/EOT terisi, "data 0 dtk lalu",
   + **grafik riwayat AFR 60 dtk** (zona band Rich/Ideal/Lean/Too lean + legenda teks).
3. Tab **Console**: kirim `160B` → live berhenti (A603 hilang); `160A` → jalan lagi.
4. Cabut kunci/kabel → status **Reconnect** dengan backoff 2/5/10/30 s, lalu kembali live.

## Fase 2 — smoke test peta (Map)

Sesi baca berjalan **otomatis sekali** saat pertama masuk streaming (log:
`Streaming aktif — baca peta otomatis`), atau manual lewat tombol **Baca Peta**:

1. `TX 1500` → `RX 9500;<calCRC>;<mapCRC>` (hex) — 4 dtk.
2. `TX 1501` → `#B1#` + **1012 byte** cal (8 dtk) → identitas ECU muncul
   (nama/tipe/firmware/limiter).
3. `TX 1502` → `#B2#` + **10248 byte** map (8 dtk) → grid 21 TPS × 61 RPM terisi,
   heatmap Ocean→Sand, live kembali otomatis (`1617`/`160A`).
4. Kartu **CRC** menampilkan status verifikasi CRC32 STM32 lokal vs nilai ECU —
   harus "Cocok" (ikon + teks, bukan warna saja).
5. **Edit**: klik sel → isi nilai di panel bawah → Terapkan (sel berubah ditandai
   titik merah + badge "N baris berubah").
6. **Tulis**: tombol merah → konfirmasi → kirim baris berubah
   (`2601/2602/2603/2605;<core>;<tpsIdx>;v0..v60`) → otomatis baca ulang untuk
   verifikasi. `<core>` dari telemetri A603 (fallback `MapNo` cal).

> ⚠️ **Format tulis**: bukti penuh di docs hanya untuk `2602` (bukti IL
> `Form1.SetTextTelemetri`); `2601/2603/2605` diasumsikan simetris. Selalu cek
> hasil baca-ulang + CRC setelah tulis pertama kali. `FuelCorTB1` tidak punya
> opcode tulis (read-only, sama dgn app resmi).

## Fase 3 — parameter (baca + tulis terverifikasi)

Tab **Parameter** (sidebar) menampilkan **124 field non-reserve** dari 4 struct
dalam `cal_t` (base: `ecu_pt`@578, `appl_t`@898, `Bike_ft`@962, `engine_pt`@992):

1. **Baca Parameter** → `TX 1501` → `#B1#` + 1012 byte (tanpa peta/CRC) →
   seluruh field terisi + status "124/124 field" per grup.
2. **Cari** (label/nama field) + **filter struct** (`ecu_pt`/`appl_t`/`Bike_ft`/
   `engine_pt`); satuan tampil (rpm, °C, °) — nilai mentah little-endian
   (u8/u16/i16, signed sesuai `opcodes.json`).
3. **Edit** hanya 10 field ber-opcode `SAVE_*` (ditandai ikon pensil +
   "bisa diedit"): TPS min/max (`3612`/`3613`), limiter (`3605`), VVA (`3617`),
   suhu kipas (`361A`), idle (`360F`), shift light (`361D`), warm-up (`360E`),
   fuel start (`360D`), dwell (`360A`) — divalidasi rentang per field.
4. **Tulis ke ECU** → konfirmasi → frame `36xx;<value>` per field → baca ulang
   `1501` → **kartu Hasil Verifikasi**: diff per field (lama → dikirim vs
   nilai ECU) dengan status ikon + teks "cocok / tidak cocok".

> ⚠️ **Format tulis BELUM terverifikasi**: satu-satunya frame `36xx` yang
> terdokumentasi di spec (§10.7) adalah `360C;<a>;<b>;<c>` (SAVE_TPS_RATE).
> Format `36xx;<value>` untuk 10 opcode di atas adalah asumsi simetris —
> UI selalu menampilkan caveat ini, dan verifikasi baca-ulang cal_t wajib
> sebelum nilai dianggap tersimpan.

## Fase 4 — data logger (baca + viewer + export)

Tab **Logger** (sidebar) menarik data logger ECU (`log_t`, 28 byte per sampel):

1. **Baca Log** → `TX 1505` → balasan `9505;…` (4 dtk; **satuan belum
   terdokumentasi** — parse best-effort desimal→heks, gagal parse bukan
   penghalang) → `TX 166F` → `#B3#` + payload **kelipatan 28** + `*eE*`
   (timeout 20 dtk). Payload disusun `BulkAssembler` berbasis end-marker
   dengan **aturan alignment**: pola `*eE*` hanya diterima pada offset
   kelipatan 28 — menolak pola end-marker kebetulan di dalam biner.
2. **CRC_LOG** = `Crc32Stm32(payload)` dihitung lokal dan ditampilkan
   (docs tidak menyediakan nilai acuan ECU utk log).
3. **Viewer**: dua tabel (SwiftUI `TableColumnBuilder` maks 10 kolom per
   tabel) — *Parameter utama* (No, AFR, EOT, IAT, MAP, VBat, RPM, TPS, PW,
   Pump/Inj) + *Indeks & sensor tambahan* (No, TPS idx, RPM idx, IATx,
   Timer, Speed), berbagi toggle **Raw** (nilai mentah ECU vs nilai
   terukur), **grafik AFR per sampel** (zona band Rich/Ideal/Lean/Too lean,
   downsample maks 800 titik), ringkasan sampel/payload/CRC/balasan 9505.
4. **Export CSV** (NSSavePanel): baris caveat skala + header pasangan kolom
   `*_raw` + nilai terukur (desimal `.` locale POSIX).
5. **Reset Logger** → `1632` (RESET_LOGGER) dengan konfirmasi — menghapus
   data logger di ECU secara permanen.
6. **Baud cepat 460800** (`150d;1`): toggle **hanya USB Serial** — host
   pindah baud via ioctl `IOSSIOSPEED` (`_IOW('T',2,speed_t)` = `0x80085402`,
   sleep 200 ms sesuai spec §11), kembali `150d;0` + 57600. Transport
   BT/WiFi menampilkan peringatan teks + ikon dan toggle mati (modul BT/WiFi
   ECU tetap 57600 — memaksa 460800 memutus link; lihat
   `docs/id/integration.md` baris 248). Saat disconnect, mode cepat otomatis
   mengirim `150d;0` dulu sebelum port ditutup.
7. Sesi baca saling **cross-guard** dengan peta/parameter (sekali jalan),
   live dihentikan dulu saat baca (payload biner tidak boleh ketimpa A603),
   lalu live kembali otomatis.

> ⚠️ **Skala `log_t` belum terverifikasi**: docs hanya mendokumentasikan
> layout offset (§10.1), bukan skala per field. UI + CSV memakai asumsi
> setara frame A603 (§9): EOT/MAP/IAT/AFR/TPS/VBat ÷10, PUMP/INJ/PW ÷1000,
> RPM mentah; `TimerSpeed`/`Speed` tampil mentah. Caveat selalu tampil di
> UI, dan CSV menyertakan semua kolom `*_raw` agar mudah diverifikasi terhadap
> tangkapan frame A603.

### Catatan transport

- **Bluetooth**: modul BT ECU = SPP classic → wajib **pair dulu** di System Settings →
  Bluetooth (PIN umum 1234/0000). Aplikasi mencari service record UUID `00001101…`
  (`getServiceRecord(for:)` + `getRFCOMMChannelID` out-param) lalu fallback scan
  channel RFCOMM 1…9.
  **Status API: terverifikasi** terhadap header SDK macOS asli
  (`IOBluetoothDevice.h` / `IOBluetoothRFCOMMChannel.h` / `IOBluetoothSDPUUID.h`)
  + kode Swift nyata yang berjalan di macOS (bthelper, CornucopiaStreams):
  `openRFCOMMChannelSync(_:withChannelID:delegate:)`, `writeSync(_:length:)`
  (chunk per MTU — tidak ada `writeData`), delegate
  `rfcommChannelData(_:data:length:)` dengan `length: Int` (size_t → Int).
  Yang belum diverifikasi di sini: perilaku runtime (pairing, cache SDP) — uji di Mac.
- **WiFi**: join AP WiFi ECU dulu (default `192.168.2.6:80`); probe `0x00` otomatis.
- **Serial**: `cu.usbserial-*` diprioritaskan atas `tty.*` (tidak menunggu DCD);
  57600 8N1 + DTR — sama dengan app Windows; mode logger 460800 lewat
  `setBaud` (ioctl `IOSSIOSPEED`) di tab Logger.

## Roadmap (per sesi docs/)

- **Fase 2 (SELESAI)** — Map: bulk `#B1#`(cal 1012) / `#B2#`(map 10248) via `1501`/`1502`,
  verifikasi CRC `9500`, editor grid 21 TPS × 61 RPM, tulis baris `260x`.
- **Fase 3 (SELESAI)** — Parameter: baca `1501` → 124 field non-reserve di 4 struct,
  pencarian + satuan, edit 10 field ber-opcode `SAVE_*` (`36xx;value` — **belum
  terverifikasi**), verifikasi diff baca ulang cal_t.
- **Fase 4 (SELESAI)** — Data logger: ukuran `1505`→`9505` (best-effort), bulk
  `#B3#` end-marker kelipatan 28 via `166F`, CRC_LOG lokal, viewer tabel
  (toggle Raw) + grafik AFR per sampel, export CSV, reset `1632` (konfirmasi),
  mode cepat `150d;1` 460800 khusus USB Serial (IOSSIOSPEED).
