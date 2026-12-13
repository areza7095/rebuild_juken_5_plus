#if os(macOS)
import Foundation
import SwiftUI
import JukenCore
import JukenTransport

// MARK: - Model UI

enum SidebarRoute: String, CaseIterable, Identifiable {
    case connect, live, console
    // Fase 2-4 (roadmap): map, params, logger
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

    /// Fase 1 baru menyediakan connect/live/console; sisanya roadmap.
    var available: Bool {
        switch self {
        case .connect, .live, .console: true
        case .map, .params, .logger: false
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

    // ------------------------------------------------------------- internal
    private var pipe: BytePipe?
    private let splitter = LineSplitter()
    private let session = LiveSession()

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
        errorMessage = nil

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
        let lines = splitter.feed(data)
        guard !lines.isEmpty else { return }
        let now = nowMs()
        var txs: [String] = []
        for line in lines {
            appendLog(.rx, line)
            txs += session.onRxLine(line, nowMs: now)
            if ReplyDispatch.parse(line).isTelemetry, let t = TelemetryParser.parse(line) {
                telemetry = t
                telemetryAtMs = now
            }
        }
        if session.connected { syncStatus() }
        if !txs.isEmpty { sendFrames(txs) }
    }

    private func handleClosed(_ reason: String) {
        guard !manualDisconnect else { return }
        tickTask?.cancel()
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
