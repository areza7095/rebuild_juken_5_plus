import Foundation

/// Status koneksi transport (untuk UI + log).
public enum PipeState: Equatable, Sendable {
    case idle
    case connecting
    case connected
    case closed(String)  // alasan penutupan
}

/// Kontrak "pipa byte" — transport TIDAK tahu apa-apa soal protokol ECU
/// (konvensi monorepo: transport dipisah dari protokol).
///
/// Lifecycle:
///  - `connect(completion:)` -> completion(true) saat siap kirim (sudah termasuk
///    handshake awal transport, mis. probe 0x00 untuk WiFi);
///  - data masuk lewat `onBytes` (thread transport — penerima WAJIB hop ke MainActor);
///  - penutupan tak terduga lewat `onClosed(alasan)`; `disconnect(notify:)` menutup
///    paksa (`notify:false` = tanpa event, untuk disconnect manual).
public protocol BytePipe: AnyObject {
    /// Label endpoint untuk UI/log, mis. "BT AA:BB:…", "192.168.2.6:80", "cu.usbserial-0".
    var endpointLabel: String { get }
    var state: PipeState { get }
    var onBytes: (([UInt8]) -> Void)? { get set }
    var onClosed: ((String) -> Void)? { get set }
    func connect(completion: @escaping @Sendable (Bool) -> Void)
    func send(_ data: Data)
    func disconnect(notify: Bool)
}

/// Penyimpanan state kecil yang aman diakses dari thread mana pun.
final class LockedState: @unchecked Sendable {
    private let lock = NSLock()
    private var value: PipeState

    init(_ initial: PipeState = .idle) { value = initial }

    var get: PipeState {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set(_ v: PipeState) {
        lock.lock(); value = v; lock.unlock()
    }
}
