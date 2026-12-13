#if canImport(Network)
import Foundation
import Network
import JukenCore

/// Transport WiFi TCP ke ECU — endpoint default `192.168.2.6:80` (spec bagian 8.2).
///
/// Setelah stream terbuka, app mengirim **1 byte probe `0x00`** lalu memulai receive
/// loop (buffer 4095 — sama dgn WifiCommHandler Open IL_0048-IL_0068).
/// Timeout connect 10 s (commTimeout app = 10000 ms).
public final class WifiTransport: BytePipe, @unchecked Sendable {
    public let host: String
    public let port: UInt16

    public var endpointLabel: String { "\(host):\(port)" }
    public var onBytes: (([UInt8]) -> Void)?
    public var onClosed: ((String) -> Void)?

    private let stateBox = LockedState()
    public var state: PipeState { stateBox.get }

    private let queue = DispatchQueue(label: "id.arvoid.juken.wifi")
    private var connection: NWConnection?
    private let lock = NSLock()
    private var connectDone = false
    private var closedNotified = false

    private static let connectTimeoutSec: TimeInterval = 10
    private static let maxReceive = 4095

    public init(host: String = "192.168.2.6", port: UInt16 = 80) {
        self.host = host
        self.port = port
    }

    public func connect(completion: @escaping @Sendable (Bool) -> Void) {
        lock.lock()
        connectDone = false
        closedNotified = false
        lock.unlock()
        stateBox.set(.connecting)

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            finishConnect(false, completion)
            return
        }
        let conn = NWConnection(
            host: NWEndpoint.Host(host),
            port: nwPort,
            using: .tcp
        )
        lock.lock(); connection = conn; lock.unlock()

        conn.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready:
                // probe 0x00 (bukti IL: Open IL_0048 -> WriteByte(0x00))
                conn.send(content: Data([0x00]), completion: .contentProcessed { [weak self] err in
                    if let err {
                        self?.finishConnect(false, completion)
                        self?.close(reason: "WiFi probe gagal: \(err.localizedDescription)", notify: true)
                    }
                })
                let first = self.markConnectDone()
                if first {
                    self.stateBox.set(.connected)
                    self.receiveLoop(conn)
                    completion(true)
                }
            case .failed(let err):
                self.finishConnect(false, completion)
                self.close(reason: "WiFi: \(err.localizedDescription)", notify: true)
            case .cancelled:
                self.finishConnect(false, completion)
                self.close(reason: "WiFi dibatalkan", notify: true)
            default:
                break
            }
        }
        conn.start(queue: queue)

        // timeout connect 10 dtk
        queue.asyncAfter(deadline: .now() + Self.connectTimeoutSec) { [weak self] in
            guard let self else { return }
            guard !self.markConnectDone() else { return } // sudah sukses/gagal
            conn.cancel()
            self.close(reason: "WiFi timeout 10 dtk", notify: false)
            completion(false)
        }
    }

    public func send(_ data: Data) {
        lock.lock(); let conn = connection; lock.unlock()
        guard let conn, stateBox.get == .connected else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    public func disconnect(notify: Bool) {
        lock.lock(); let conn = connection; connection = nil; lock.unlock()
        conn?.cancel()
        stateBox.set(.idle)
        if notify { notifyClosed("Terputus manual") }
    }

    // ------------------------------------------------------------------ intern

    private func receiveLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: Self.maxReceive) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.onBytes?(Array(data))
            }
            if let error {
                self.close(reason: "WiFi RX: \(error.localizedDescription)", notify: true)
                return
            }
            if isComplete {
                self.close(reason: "WiFi stream selesai", notify: true)
                return
            }
            if self.stateBox.get == .connected {
                self.receiveLoop(conn)
            }
        }
    }

    /// true hanya pada panggilan pertama ( penyelesai connect satu kali ).
    private func markConnectDone() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if connectDone { return false }
        connectDone = true
        return true
    }

    private func finishConnect(_ ok: Bool, _ completion: @escaping @Sendable (Bool) -> Void) {
        if markConnectDone() { completion(ok) }
    }

    private func close(reason: String, notify: Bool) {
        lock.lock()
        let conn = connection
        connection = nil
        let already = closedNotified
        closedNotified = true
        lock.unlock()
        conn?.cancel()
        if stateBox.get != .idle { stateBox.set(.closed(reason)) }
        if notify, !already { notifyClosed(reason) }
    }

    private func notifyClosed(_ reason: String) {
        onClosed?(reason)
    }
}
#endif
