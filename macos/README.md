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
│   │   └── CommandQueue.swift     # korelasi request→balasan + retry (spec §5.1, §6.4)
│   ├── JukenTransport/      # TIDAK tahu protokol — hanya pipa byte (BytePipe)
│   │   ├── BytePipe.swift
│   │   ├── BluetoothTransport.swift  # IOBluetooth RFCOMM (SPP 0x1101 → fallback BRT)
│   │   ├── WifiTransport.swift       # NWConnection TCP, probe 0x00, buffer 4095
│   │   └── SerialTransport.swift     # POSIX termios 8N1 57600 + DTR (cu.* prioritas)
│   └── JukenMac/            # SwiftUI app (semua di-gate #if os(macOS))
│       ├── JukenMacApp.swift
│       ├── AppViewModel.swift        # orkestrator: tick 250 ms, reconnect 2/5/10/30 s
│       ├── Theme.swift               # token NomadKit (Sand/Ocean/Forest + dark turunan)
│       ├── Components.swift          # StatusCard/Pill, Skeleton, MetricCard, DialGauge
│       ├── ContentView.swift         # NavigationSplitView + toolbar + menu
│       └── ConnectScreen / LiveScreen / ConsoleScreen.swift
└── Tests/JukenCoreTests/    # 57 test: 40 golden vector + 17 bulk/queue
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
swift test          # 57 unit test (tanpa hardware)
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
2. Tab **Live**: dial RPM bergerak, kartu TPS/AFR/MAP/EOT terisi, "data 0 dtk lalu".
3. Tab **Console**: kirim `160B` → live berhenti (A603 hilang); `160A` → jalan lagi.
4. Cabut kunci/kabel → status **Reconnect** dengan backoff 2/5/10/30 s, lalu kembali live.

### Catatan transport

- **Bluetooth**: modul BT ECU = SPP classic → wajib **pair dulu** di System Settings →
  Bluetooth (PIN umum 1234/0000). Aplikasi mencari service record UUID `00001101…`
  (`getServiceRecordForUUID` + `getRFCOMMChannelID` out-param) lalu fallback scan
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
  57600 8N1 + DTR — sama dengan app Windows.

## Roadmap (per sesi docs/)

- **Fase 2** — Map: bulk `#B1#`(cal 1012) / `#B2#`(map 10248) via `1501`/`1502`,
  verifikasi CRC `9500`, editor grid 21 TPS × 61 RPM.
- **Fase 3** — Parameter editor (`ecu_pt`/`appl_t`/`Bike_ft`/`engine_pt`, write `0x36xx`).
- **Fase 4** — Data logger: mode `150d;1` (460800 baud), bulk `#B3#` (record 28 B),
  viewer tabel/chart, export CSV.
