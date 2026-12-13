#if os(macOS)
import Foundation
import SwiftUI
import JukenCore
import JukenTransport

// MARK: - Model UI

enum SidebarRoute: String, CaseIterable, Identifiable {
    case connect, live, console
    // rute: map (Fase 2), params (Fase 3), logger (Fase 4 — roadmap)
    case map, params, logger

    var id: String { rawValue }

    var label: String {
        switch self {
        case .connect: "Connect"
        case .live: "Live"
        case .console: "Console"
        case .map: "Map"
        case .params: "Parameter"
        case .logger: "Logger"
        }
    }

    var icon: String {
        switch self {
        case .connect: "antenna.radiowaves.left.and.right"
        case .live: "gauge.with.needle"
        case .console: "terminal"
        case .map: "map"
        case .params: "slider.horizontal.3"
        case .logger: "waveform.path.ecg"
        }
    }

    /// Fase 1 menyediakan connect/live/console; Fase 2 menambah map;
    /// Fase 3 menambah parameter; logger masih roadmap.
    var available: Bool {
        switch self {
        case .connect, .live, .console, .map, .params: true
        case .logger: false
        }
    }
}

/// Fase pembacaan bulk peta (port MapReadPhase Android).
enum MapReadPhase: Equatable {
    case idle, requesting, readingCal, readingMap, done, failed
}

/// Status baca peta + hasilnya (alur spec bagian 7.1):
/// `1500` → `9500;<crcCal>;<crcMap>` (hex), `1501` → `#B1#` + 1012 byte cal,
/// `1502` → `#B2#` + 10248 byte map; CRC lokal (STM32) divalidasi vs nilai ECU.
struct MapReadState: Equatable {
    var phase: MapReadPhase = .idle
    var received: Int = 0
    var expected: Int = 0
    var error: String?
    var cal: EcuCal?
    var map: EcuMap?
    var calCrc: String?
    var mapCrc: String?
    var calCrcOk: Bool?
    var mapCrcOk: Bool?
    var readAtMs: Int64 = 0

    var isRunning: Bool {
        phase == .requesting || phase == .readingCal || phase == .readingMap
    }

    var isSuccess: Bool { phase == .done && cal != nil && map != nil }

    var progress: Double {
        expected <= 0 ? 0 : Double(received) / Double(expected)
    }

    var phaseLabel: String {
        switch phase {
        case .idle: "Belum ada pembacaan"
        case .requesting: "Minta CRC peta (1500)…"
        case .readingCal: "Membaca cal_t (1501)…"
        case .readingMap: "Membaca coreJ6_t (1502)…"
        case .done: "Peta terbaca"
        case .failed: "Gagal"
        }
    }
}

/// Sel terpilih di grid (row TPS, col RPM).
/// `Sendable` eksplisit: dipakai di `MapGridView.==` yang `nonisolated`.
struct MapCellSel: Equatable, Sendable {
    let row: Int
    let col: Int
}

/// Fase pembacaan parameter (cal_t saja — tanpa peta).
enum ParamPhase: Equatable {
    case idle, reading, done, failed
}

/// Status baca parameter + hasilnya: `1501` → `#B1#` + 1012 byte cal_t,
/// lalu 124 field non-reserve di 4 struct diekstrak (ParamParser).
struct ParamReadState: Equatable {
    var phase: ParamPhase = .idle
    var error: String?
    var values: [String: Int] = [:]
    var readAtMs: Int64 = 0

    var isRunning: Bool { phase == .reading }
    var hasValues: Bool { !values.isEmpty }

    var phaseLabel: String {
        switch phase {
        case .idle: "Belum ada pembacaan"
        case .reading: "Membaca cal_t (1501)…"
        case .done: "Parameter terbaca"
        case .failed: "Gagal"
        }
    }
}

enum TransportKind: String, CaseIterable, Identifiable {
    case bluetooth, wifi, serial
    var id: String { rawValue }

    var label: String {
        switch self {
        case .bluetooth: "Bluetooth SPP"
        case .wifi: "WiFi (TCP)"
        case .serial: "USB Serial"
        }
    }

    var icon: String {
        switch self {
        case .bluetooth: "bolt.horizontal.fill"
        case .wifi: "wifi"
        case .serial: "cable.connector"
        }
    }
}

enum ConnStatus: Equatable {
    case disconnected, connecting, handshaking, liveRequested, streaming, reconnecting, error
}

enum LogDir { case tx, rx, info }

struct LogLine: Identifiable {
    let id = UUID()
    let dir: LogDir
    let text: String
    let timeMs: Int64
}

// MARK: - ViewModel

/// Orkestrator macOS: BytePipe (transport) + LineSplitter/LiveSession/TelemetryParser
/// (protokol murni JukenCore). Timing identik dgn Android/iOS — spec bagian 6:
/// loop tick 250 ms -> LiveSession.tick (keepalive 3 s, retry 160A 500 ms, watchdog 17 s).
@MainActor
final class AppViewModel: ObservableObject {

    // ------------------------------------------------------------------ UI
    @Published var route: SidebarRoute = .connect
    @Published var status: ConnStatus = .disconnected
    @Published var errorMessage: String?

    // endpoint per transport
    @Published var transportKind: TransportKind = .bluetooth
    @Published var host: String = "192.168.2.6"
    @Published var portText: String = "80"
    @Published var btDevices: [BTDeviceDescriptor] = []
    @Published var selectedBTAddress: String = ""
    @Published var serialPorts: [SerialPortDescriptor] = []
    @Published var selectedSerialPath: String = ""

    // session
    @Published var telemetry: TelemetrySample?
    @Published var telemetryAtMs: Int64 = 0
    @Published var endpointLabel: String = ""
    @Published var log: [LogLine] = []

    // peta (Fase 2)
    @Published var mapState = MapReadState()
    /// Salinan kerja utk edit — di-reset dari hasil baca; diganti saat baca ulang.
    @Published var editedMap: EcuMap?
    @Published var selectedTable: MapTableId = .fuelBase
    @Published var selectedCell: MapCellSel?

    // parameter (Fase 3)
    @Published var paramState = ParamReadState()
    /// Edit buffer: `field.id` → nilai baru (hanya field ber-`opcode` SAVE_*).
    @Published var paramEdits: [String: Int] = [:]
    /// Hasil verifikasi terakhir: diff edit vs baca ulang cal_t.
    @Published var paramDiffs: [ParamDiff] = []

    // riwayat AFR utk grafik Live (60 dtk terakhir, tick 250 ms)
    @Published var afrHistory = AfrHistory()

    // ------------------------------------------------------------- internal
    private var pipe: BytePipe?
    private let splitter = LineSplitter()
    private let session = LiveSession()

    // bulk peta (Fase 2)
    private let bulkReceiver = BulkReceiver()
    private var crcCont: CheckedContinuation<CrcReply?, Never>?
    private var bulkCont: CheckedContinuation<[UInt8]?, Never>?
    private var mapReadActive = false
    private var mapReadSeq = 0
    private var mapAutoReadDone = false

    // parameter (Fase 3)
    private var paramReadActive = false
    private var paramReadSeq = 0

    private var tickTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private let reconnectDelaysSec: [UInt64] = [2, 5, 10, 30] // setara ReconnectPolicy Android
    private var manualDisconnect = false

    init() {
        refreshDevices()
    }

    deinit {
        tickTask?.cancel()
        reconnectTask?.cancel()
    }

    /// Pindai ulang daftar endpoint (BT pairing + port serial).
    func refreshDevices() {
        btDevices = BluetoothTransport.pairedDevices()
        if selectedBTAddress.isEmpty || !btDevices.contains(where: { $0.address == selectedBTAddress }) {
            selectedBTAddress = btDevices.first?.address ?? ""
        }
        serialPorts = SerialTransport.listPorts()
        if selectedSerialPath.isEmpty || !serialPorts.contains(where: { $0.path == selectedSerialPath }) {
            selectedSerialPath = serialPorts.first?.path ?? ""
        }
    }

    // -------------------------------------------------------------- koneksi

    func connect() {
        tickTask?.cancel()
        reconnectTask?.cancel()
        reconnectAttempt = 0
        manualDisconnect = false
        telemetry = nil
        afrHistory.removeAll()
        errorMessage = nil
        resetMapState()
        resetParamState()

        guard let pipe = makePipe() else { return }
        self.pipe = pipe
        endpointLabel = pipe.endpointLabel
        status = .connecting
        appendLog(.info, "Menghubungkan ke \(pipe.endpointLabel)…")

        pipe.onBytes = { [weak self] bytes in
            Task { @MainActor [weak self] in self?.handleBytes(bytes) }
        }
        pipe.onClosed = { [weak self] reason in
            Task { @MainActor [weak self] in self?.handleClosed(reason) }
        }

        pipe.connect { [weak self] success in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if success {
                    self.appendLog(.info, "Transport tersambung — handshake 1B00…")
                    let tx = self.session.onConnected(nowMs: self.nowMs())
                    self.sendFrames(tx)
                    self.startTick()
                    self.syncStatus()
                } else {
                    self.status = .error
                    self.errorMessage = "Gagal koneksi ke \(self.endpointLabel)"
                    self.appendLog(.info, "connect gagal")
                }
            }
        }
    }

    func disconnect() {
        manualDisconnect = true
        tickTask?.cancel()
        reconnectTask?.cancel()
        reconnectAttempt = 0
        pipe?.disconnect(notify: false)
        pipe = nil
        session.onDisconnected()
        splitter.reset()
        cancelBulkWaiters()
        resetMapState()
        status = .disconnected
        errorMessage = nil
        appendLog(.info, "Terputus manual")
    }

    /// Satu percobaan koneksi; bila sukses -> handshake `1B00` dikirim.
    private func tryConnectOnce() async -> Bool {
        guard let pipe = makePipe() else { return false }
        self.pipe = pipe
        endpointLabel = pipe.endpointLabel
        pipe.onBytes = { [weak self] bytes in
            Task { @MainActor [weak self] in self?.handleBytes(bytes) }
        }
        pipe.onClosed = { [weak self] reason in
            Task { @MainActor [weak self] in self?.handleClosed(reason) }
        }
        let ok: Bool = await withCheckedContinuation { cont in
            pipe.connect { success in cont.resume(returning: success) }
        }
        guard ok else { return false }
        let tx = session.onConnected(nowMs: nowMs())
        sendFrames(tx)
        return true
    }

    /// Susun pipe sesuai transport terpilih; nil + pesan error bila konfigurasi kurang.
    private func makePipe() -> BytePipe? {
        switch transportKind {
        case .bluetooth:
            guard !selectedBTAddress.isEmpty else {
                status = .error
                errorMessage = "Pilih perangkat Bluetooth dulu (pair di System Settings bila belum)"
                appendLog(.info, "BT belum dipilih")
                return nil
            }
            return BluetoothTransport(address: selectedBTAddress)
        case .wifi:
            guard let p = UInt16(portText), p > 0 else {
                status = .error
                errorMessage = "Port tidak valid"
                appendLog(.info, "port tidak valid")
                return nil
            }
            return WifiTransport(host: host, port: p)
        case .serial:
            guard !selectedSerialPath.isEmpty else {
                status = .error
                errorMessage = "Port serial tidak ditemukan — colok adaptor USB lalu Refresh"
                appendLog(.info, "serial belum dipilih")
                return nil
            }
            return SerialTransport(path: selectedSerialPath)
        }
    }

    // ----------------------------------------------------- loop sesi & timing

    private func startTick() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled else { return }
                let tx = self.session.tick(nowMs: self.nowMs())
                if !tx.isEmpty { self.sendFrames(tx) }
                if self.session.linkLost {
                    self.handleLinkLost()
                    return
                }
                self.syncStatus()
            }
        }
    }

    private func sendFrames(_ frames: [String]) {
        guard let pipe else { return }
        for f in frames {
            pipe.send(Data(FrameCodec.ascii(f)))
            appendLog(.tx, f.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    // --------------------------------------------------------------- RX / TX

    private func handleBytes(_ data: [UInt8]) {
        // Jalur bulk: saat pengumpulan payload aktif, byte diserap mentah ke BulkReceiver.
        // Payload biner — jangan dilewatkan ke LineSplitter (bisa memecah byte acak jadi baris).
        if bulkReceiver.active {
            handleBulkBytes(data)
            return
        }
        let lines = splitter.feed(data)
        guard !lines.isEmpty else { return }
        let now = nowMs()
        var txs: [String] = []
        for line in lines {
            appendLog(.rx, line)
            let reply = ReplyDispatch.parse(line)
            // Balasan CRC bulk "9500;<crcCal>;<crcMap>" (hex) -> lengkapi penunggu.
            if reply.code == Opcodes.BulkReply.FeedBack_CRC,
               reply.parts.count >= 3,
               let pending = crcCont
            {
                crcCont = nil
                pending.resume(returning: BulkParser.parseCrcReply(line))
            }
            txs += session.onRxLine(line, nowMs: now)
            if reply.isTelemetry, let t = TelemetryParser.parse(line) {
                telemetry = t
                telemetryAtMs = now
                afrHistory.append(AfrPoint(timeMs: now, value: t.afrRaw))
            }
        }
        if session.connected { syncStatus() }
        if !txs.isEmpty { sendFrames(txs) }

        // AUTO-READ sekali per sesi, begitu streaming (A603 pertama) — port Android.
        // Ditunda bila sesi parameter sedang berjalan (flag belum di-set ulang).
        if !mapAutoReadDone, !mapReadActive, !paramReadActive, session.state == .streaming {
            mapAutoReadDone = true
            appendLog(.info, "Streaming aktif — baca peta otomatis (cal + map)")
            requestMapRead()
        }
    }

    /// Salurkan byte saat bulk aktif; lengkapi penunggu saat payload ukuran tepat tercapai.
    private func handleBulkBytes(_ data: [UInt8]) {
        if let payload = bulkReceiver.feed(data) {
            bulkReceiver.cancel()  // selesai — sisa byte (end marker *eE*) dibuang
            appendLog(.info, "Payload bulk lengkap: \(payload.count) byte")
            let cont = bulkCont
            bulkCont = nil
            cont?.resume(returning: payload)
        } else {
            // Progres byte utk UI (received/expected).
            let got = bulkReceiver.received
            let exp = bulkReceiver.expected
            if mapState.received != got || mapState.expected != exp {
                mapState.received = got
                mapState.expected = exp
            }
        }
    }

    private func handleClosed(_ reason: String) {
        guard !manualDisconnect else { return }
        tickTask?.cancel()
        cancelBulkWaiters()  // baca peta sedang jalan -> gagal cepat, jangan nunggu timeout
        appendLog(.info, "Koneksi terputus: \(reason)")
        scheduleReconnect(reason)
    }

    private func handleLinkLost() {
        appendLog(.info, "Link lost — tidak ada balasan echo >17 dtk")
        pipe?.disconnect(notify: false)
        scheduleReconnect("link lost")
    }

    private func scheduleReconnect(_ reason: String) {
        if let t = reconnectTask, !t.isCancelled { return }
        status = .reconnecting
        errorMessage = "Reconnect (\(reason))"
        reconnectTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard self.reconnectAttempt < self.reconnectDelaysSec.count else {
                    self.status = .error
                    self.errorMessage = "Reconnect otomatis habis (\(reason)). Tekan Connect."
                    self.appendLog(.info, "Reconnect otomatis habis")
                    return
                }
                let d = self.reconnectDelaysSec[self.reconnectAttempt]
                self.reconnectAttempt += 1
                self.appendLog(.info, "Reconnect dalam \(d)s…")
                try? await Task.sleep(nanoseconds: d * 1_000_000_000)
                if await self.tryConnectOnce() {
                    self.reconnectAttempt = 0
                    self.startTick()
                    self.syncStatus()
                    return
                }
            }
        }
    }

    // ----------------------------------------------------------------- aksi

    func startLive() {
        guard session.connected else { return }
        sendFrames(session.requestLive(nowMs: nowMs()))
        syncStatus()
        appendLog(.info, "Meminta mode live…")
    }

    func stopLive() {
        guard session.connected else { return }
        sendFrames(session.stopLive(nowMs: nowMs()))
        syncStatus()
    }

    /// Kirim frame mentah dari Console (auto tambah CRLF bila belum ada).
    func sendRaw(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        guard pipe != nil else {
            appendLog(.info, "Belum tersambung — kirim dibatalkan")
            return
        }
        sendFrames([t.hasSuffix("\r\n") ? t : t + "\r\n"])
    }

    /// true bila transport tersambung (untuk tombol aksi di toolbar/menu).
    var isConnected: Bool {
        switch status {
        case .disconnected, .error: false
        default: true
        }
    }

    func clearLog() {
        log.removeAll()
    }

    // ----------------------------------------------------------------- peta

    /// Reset seluruh state peta (connect/disconnect — data lama jangan nyangkut).
    private func resetMapState() {
        cancelBulkWaiters()
        mapReadSeq += 1        // batalkan sesi baca yang sedang berjalan
        mapReadActive = false
        mapAutoReadDone = false
        mapState = MapReadState()
        editedMap = nil
        selectedCell = nil
    }

    /// Reset seluruh state parameter (connect/disconnect — data lama jangan nyangkut).
    private func resetParamState() {
        cancelBulkWaiters()
        paramReadSeq += 1      // batalkan sesi baca yang sedang berjalan
        paramReadActive = false
        paramState = ParamReadState()
        paramEdits = [:]
        paramDiffs = []
    }

    /// Lepas penunggu async agar tidak menggantung saat koneksi putus.
    private func cancelBulkWaiters() {
        bulkReceiver.cancel()
        if let c = crcCont { crcCont = nil; c.resume(returning: nil) }
        if let c = bulkCont { bulkCont = nil; c.resume(returning: nil) }
    }

    /// Mulai sesi baca peta (sekali jalan pada satu waktu).
    func requestMapRead() {
        guard isConnected else {
            appendLog(.info, "Tidak tersambung — baca peta butuh koneksi")
            return
        }
        guard !mapReadActive else { return }
        guard !paramReadActive else {
            appendLog(.info, "Baca parameter masih berjalan — tunggu selesai dulu")
            return
        }
        startMapRead()
    }

    private func startMapRead() {
        mapReadActive = true
        mapReadSeq += 1
        let seq = mapReadSeq
        Task { @MainActor [weak self] in
            await self?.runMapRead(seq: seq)
            // hanya task SESI TERAKHIR yang boleh melepas flag
            // (sesi lama bisa masih menyusul setelah disconnect + baca baru)
            guard let self, self.mapReadSeq == seq else { return }
            self.mapReadActive = false
        }
    }

    /// Alur baca (spec bagian 7.1) — port `EcUService.runMapRead`:
    ///  1. keluar live dulu (160B) + drain — telemetri A603 dilarang nimpa payload biner;
    ///  2. TX `1500` → tunggu `9500;<crcCal>;<crcMap>` (4 dtk);
    ///  3. TX `1501` → `#B1#` + 1012 byte cal (8 dtk) → `CalParser.parse`;
    ///  4. TX `1502` → `#B2#` + 10248 byte map (8 dtk) → `EcuMap.parse`;
    ///  5. CRC lokal (STM32) divalidasi vs nilai ECU;
    ///  6. kembali live bila sebelumnya sedang live.
    ///
    /// `seq` = nomor urut sesi baca; setelah tiap `await`, sesi yang sudah
    /// kadaluarsa (disconnect / sesi baru) batal total — jangan nimpa state.
    private func runMapRead(seq: Int) async {
        let wasLive = session.state == .streaming || session.state == .liveRequested
        mapState = MapReadState(phase: .requesting)
        if wasLive {
            sendFrames(session.stopLive(nowMs: nowMs()))
            syncStatus()
            try? await Task.sleep(nanoseconds: 400_000_000)  // drain sisa frame live
        }
        guard mapReadSeq == seq else { return }

        // (2) CRC kedua tabel
        appendLog(.info, "Minta CRC peta (1500)…")
        guard let crc = await waitCrcReply(timeoutMs: 4000) else {
            guard mapReadSeq == seq else { return }
            failMapRead("Timeout / koneksi terputus — tidak ada balasan CRC (9500)")
            resumeLive(wasLive)
            return
        }
        guard mapReadSeq == seq else { return }

        // (3) cal_t
        appendLog(.info, "Minta cal_t (1501)…")
        mapState.phase = .readingCal
        guard let calBytes = await requestBulk(.cal, command: Opcodes.BulkCommand.REQ_PARAM) else {
            guard mapReadSeq == seq else { return }
            failMapRead("Timeout — ECU tidak kirim cal_t (1012 byte)")
            resumeLive(wasLive)
            return
        }
        guard let cal = try? CalParser.parse(calBytes) else {
            failMapRead("cal_t tidak valid (\(calBytes.count) byte)")
            resumeLive(wasLive)
            return
        }
        guard mapReadSeq == seq else { return }

        // (4) coreJ6_t
        appendLog(.info, "Minta coreJ6_t (1502)…")
        mapState.phase = .readingMap
        guard let mapBytes = await requestBulk(.map, command: Opcodes.BulkCommand.REQ_MAP) else {
            guard mapReadSeq == seq else { return }
            failMapRead("Timeout — ECU tidak kirim coreJ6_t (10248 byte)")
            resumeLive(wasLive)
            return
        }
        guard let map = try? EcuMap.parse(mapBytes) else {
            failMapRead("coreJ6_t tidak valid (\(mapBytes.count) byte)")
            resumeLive(wasLive)
            return
        }
        guard mapReadSeq == seq else { return }

        // (5) verifikasi CRC lokal vs nilai ECU ("New Get Map Complete Finish CRC")
        let calOk = BulkParser.verify(payload: calBytes, expected: crc.calCRC)
        let mapOk = BulkParser.verify(payload: mapBytes, expected: crc.mapCRC)
        let crcCal = String(format: "%08X", crc.calCRC)
        let crcMap = String(format: "%08X", crc.mapCRC)

        mapState = MapReadState(
            phase: .done,
            received: BulkSizes.map,
            expected: BulkSizes.map,
            cal: cal,
            map: map,
            calCrc: crcCal,
            mapCrc: crcMap,
            calCrcOk: calOk,
            mapCrcOk: mapOk,
            readAtMs: nowMs()
        )
        editedMap = map
        selectedCell = nil
        appendLog(
            .info,
            "Peta terbaca: \(cal.ecuName.isEmpty ? "?" : cal.ecuName)"
                + " · limiter \(cal.rpmLimitValid ? String(cal.rpmLimit) : "?") rpm"
                + " · CRC \(calOk && mapOk ? "cocok" : "TIDAK cocok")"
        )

        // (6) kembali live
        resumeLive(wasLive)
    }

    /// TX `1500`, tunggu `9500;…` (hex) dengan timeout.
    private func waitCrcReply(timeoutMs: Int64) async -> CrcReply? {
        await withCheckedContinuation { (cont: CheckedContinuation<CrcReply?, Never>) in
            crcCont = cont
            sendFrames([FrameCodec.buildLine(command: Opcodes.BulkCommand.REQ_CRC)])
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeoutMs) * 1_000_000)
                if let pending = self.crcCont {
                    self.crcCont = nil
                    pending.resume(returning: nil)
                }
            }
        }
    }

    /// TX 1 perintah bulk, tunggu payload tepat ukuran target (timeout 8 dtk).
    private func requestBulk(_ target: BulkReceiver.Target, command: Int) async -> [UInt8]? {
        splitter.reset()             // buang sisa baris live terpotong
        bulkReceiver.begin(target)   // siap terima SEBELUM TX supaya byte awal nggak kelewat
        mapState.received = 0
        mapState.expected = target.size
        let payload: [UInt8]? = await withCheckedContinuation { (cont: CheckedContinuation<[UInt8]?, Never>) in
            bulkCont = cont
            sendFrames([FrameCodec.buildLine(command: command)])
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if let pending = self.bulkCont {
                    self.bulkCont = nil
                    pending.resume(returning: nil)
                }
            }
        }
        bulkReceiver.cancel()  // timeout -> berhenti serap byte; jalur baris normal pulih
        return payload
    }

    private func failMapRead(_ message: String) {
        mapState.phase = .failed
        mapState.error = message
        appendLog(.info, "Baca peta gagal: \(message)")
    }

    private func resumeLive(_ wasLive: Bool) {
        // jangan kirim apa pun bila link sudah dianggap putus (reconnect/error)
        guard wasLive, session.connected,
              status != .reconnecting, status != .error
        else { return }
        sendFrames(session.requestLive(nowMs: nowMs()))
        syncStatus()
        appendLog(.info, "Kembali ke mode live…")
    }

    // ----------------------------------------------------------- parameter

    /// Mulai sesi baca parameter (cal_t saja — tanpa peta; sekali jalan).
    func requestParamRead() {
        guard isConnected else {
            appendLog(.info, "Tidak tersambung — baca parameter butuh koneksi")
            return
        }
        guard !paramReadActive else { return }
        guard !mapReadActive else {
            appendLog(.info, "Baca peta masih berjalan — tunggu selesai dulu")
            return
        }
        startParamRead()
    }

    private func startParamRead() {
        paramReadActive = true
        paramReadSeq += 1
        let seq = paramReadSeq
        Task { @MainActor [weak self] in
            await self?.runParamRead(seq: seq)
            // hanya task SESI TERAKHIR yang boleh melepas flag
            guard let self, self.paramReadSeq == seq else { return }
            self.paramReadActive = false
        }
    }

    /// Alur baca parameter: keluar live (160B) + drain → TX `1501` →
    /// `#B1#` + 1012 byte cal_t → `ParamParser.readAll` (124 field) →
    /// kembali live. Edit/diff lama dibuang — hasil baca baru jadi acuan.
    private func runParamRead(seq: Int) async {
        let wasLive = session.state == .streaming || session.state == .liveRequested
        paramState = ParamReadState(phase: .reading)
        paramDiffs = []
        if wasLive {
            sendFrames(session.stopLive(nowMs: nowMs()))
            syncStatus()
            try? await Task.sleep(nanoseconds: 400_000_000)  // drain sisa frame live
        }
        guard paramReadSeq == seq else { return }

        appendLog(.info, "Minta cal_t utk parameter (1501)…")
        guard let calBytes = await requestBulk(.cal, command: Opcodes.BulkCommand.REQ_PARAM) else {
            guard paramReadSeq == seq else { return }
            failParamRead("Timeout / koneksi terputus — ECU tidak kirim cal_t (1012 byte)")
            resumeLive(wasLive)
            return
        }
        guard paramReadSeq == seq else { return }

        let values = ParamParser.readAll(calBytes)
        guard !values.isEmpty else {
            failParamRead("cal_t tidak valid (\(calBytes.count) byte)")
            resumeLive(wasLive)
            return
        }
        paramState = ParamReadState(phase: .done, values: values, readAtMs: nowMs())
        paramEdits = [:]
        appendLog(.info, "Parameter terbaca: \(values.count) field")
        resumeLive(wasLive)
    }

    private func failParamRead(_ message: String) {
        paramState.phase = .failed
        paramState.error = message
        appendLog(.info, "Baca parameter gagal: \(message)")
    }

    /// Buang semua edit parameter — kembali ke kondisi hasil baca.
    func discardParamEdits() {
        guard !paramEdits.isEmpty else { return }
        paramEdits = [:]
        appendLog(.info, "Edit parameter dibuang")
    }

    /// Tulis parameter yang diedit ke ECU (`36xx;value` — format BELUM
    /// terverifikasi, lihat `ParamWriteFrames`), lalu baca ulang cal_t dan
    /// tampilkan diff verifikasi per field.
    func writeParamsToEcu() {
        guard isConnected else {
            appendLog(.info, "Belum tersambung — tulis dibatalkan")
            return
        }
        guard !paramReadActive, !mapReadActive else {
            appendLog(.info, "Masih ada sesi baca berjalan — tunggu selesai dulu")
            return
        }
        guard paramState.hasValues else {
            appendLog(.info, "Belum ada parameter terbaca — baca dulu sebelum tulis")
            return
        }
        guard !paramEdits.isEmpty else {
            appendLog(.info, "Tidak ada perubahan parameter untuk ditulis")
            return
        }

        let before = paramState.values
        var frames: [String] = []
        var sent: [String: Int] = [:]
        for f in ParamCatalog.editable {          // urut katalog — deterministik
            guard let raw = paramEdits[f.id] else { continue }
            // clamp dulu supaya nilai yang DIKIRIM = nilai yang diverifikasi
            let v = f.range.map { min(max(raw, $0.lowerBound), $0.upperBound) } ?? raw
            guard let line = ParamWriteFrames.frame(f, value: v) else { continue }
            frames.append(line)
            sent[f.id] = v
        }
        guard !frames.isEmpty else {
            appendLog(.info, "Tidak ada parameter valid untuk ditulis")
            return
        }

        sendFrames(frames)
        appendLog(.info, "Tulis \(frames.count) parameter (36xx — belum terverifikasi)…")

        paramReadActive = true
        paramReadSeq += 1
        let seq = paramReadSeq
        Task { @MainActor [weak self] in
            // beri waktu ECU memproses frame sebelum baca ulang
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self else { return }
            if self.paramReadSeq == seq, self.isConnected {
                await self.verifyParamWrite(seq: seq, before: before, edits: sent)
            }
            if self.paramReadSeq == seq { self.paramReadActive = false }
        }
    }

    /// Baca ulang cal_t lalu bandingkan dengan nilai yang dikirim (diff).
    private func verifyParamWrite(seq: Int, before: [String: Int], edits: [String: Int]) async {
        let wasLive = session.state == .streaming || session.state == .liveRequested
        if wasLive {
            sendFrames(session.stopLive(nowMs: nowMs()))
            syncStatus()
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        guard paramReadSeq == seq else { return }

        paramState.phase = .reading           // values lama tetap tampil di UI
        appendLog(.info, "Verifikasi parameter: baca ulang cal_t (1501)…")
        guard let calBytes = await requestBulk(.cal, command: Opcodes.BulkCommand.REQ_PARAM) else {
            guard paramReadSeq == seq else { return }
            paramState.phase = .failed
            paramState.error = "Gagal verifikasi — baca ulang cal_t timeout; nilai ECU tidak diketahui"
            appendLog(.info, "Verifikasi parameter gagal: timeout cal_t")
            resumeLive(wasLive)
            return
        }
        guard paramReadSeq == seq else { return }

        let after = ParamParser.readAll(calBytes)
        paramState = ParamReadState(
            phase: after.isEmpty ? .failed : .done,
            error: after.isEmpty ? "cal_t tidak valid saat verifikasi" : nil,
            values: after.isEmpty ? before : after,
            readAtMs: nowMs()
        )
        paramDiffs = ParamVerifier.diff(before: before, edits: edits, after: after)
        paramEdits = [:]
        let ok = paramDiffs.filter(\.isOk).count
        appendLog(.info, "Verifikasi parameter: \(ok)/\(paramDiffs.count) cocok dengan ECU")
        resumeLive(wasLive)
    }

    // ------------------------------------------------------------ tulis peta

    /// Jumlah baris berubah (edit vs hasil baca) — utk label UI & tombol tulis.
    var mapDirtyRowCount: Int {
        guard let orig = mapState.map, let edited = editedMap, orig != edited else { return 0 }
        return MapRowFrames.changedRowCount(original: orig, edited: edited)
    }

    /// Buang semua edit — kembali ke kondisi hasil baca.
    func discardMapEdits() {
        if let m = mapState.map { editedMap = m }
        appendLog(.info, "Edit peta dibuang")
    }

    /// Set 1 sel hasil edit (nilai dikembalikan setelah di-clamp ke rentang tipe data).
    func setMapCell(_ sel: MapCellSel, value: Int) -> Int? {
        guard editedMap != nil else { return nil }
        return editedMap?.setValue(table: selectedTable, row: sel.row, col: sel.col, value: value)
    }

    /// Tulis baris yang berubah ke ECU (`2601/2602/2603/2605`), lalu baca ulang
    /// untuk verifikasi. `<core>` diambil dari telemetri A603 (idx 3); fallback `MapNo`.
    func writeMapToEcu() {
        guard isConnected else {
            appendLog(.info, "Belum tersambung — tulis dibatalkan")
            return
        }
        guard let orig = mapState.map, let edited = editedMap else {
            appendLog(.info, "Belum ada peta terbaca — baca dulu sebelum tulis")
            return
        }
        let core = telemetry?.coreId ?? mapState.cal?.mapNo ?? 0
        let rows = MapRowFrames.writeDiff(original: orig, edited: edited, core: core)
        guard !rows.isEmpty else {
            appendLog(.info, "Tidak ada perubahan untuk ditulis")
            return
        }
        sendFrames(rows.map { $0.2 })
        appendLog(.info, "Tulis \(rows.count) baris peta (core \(core))…")
        // Verifikasi: baca ulang CRC + peta setelah ECU memproses.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.appendLog(.info, "Verifikasi: baca ulang peta…")
            self.requestMapRead()
        }
    }

    /// Umur telemetri terakhir (detik) — untuk indikator staleness; nil bila belum ada data.
    func telemetryAgeSec(nowMs: Int64? = nil) -> Int64? {
        guard telemetryAtMs > 0 else { return nil }
        // catatan: parameter `nowMs` menimpa nama method -> panggil via self.
        let now = nowMs ?? self.nowMs()
        return max(0, (now - telemetryAtMs) / 1000)
    }

    // --------------------------------------------------------------- intern

    private func syncStatus() {
        switch session.state {
        case .idle: if !manualDisconnect { status = .disconnected }
        case .handshaking: status = .handshaking
        case .liveRequested: status = .liveRequested
        case .streaming: status = .streaming
        }
    }

    private func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func appendLog(_ dir: LogDir, _ text: String) {
        log.append(LogLine(dir: dir, text: text, timeMs: nowMs()))
        if log.count > 500 {
            log.removeFirst(log.count - 500)
        }
    }
}
#endif
