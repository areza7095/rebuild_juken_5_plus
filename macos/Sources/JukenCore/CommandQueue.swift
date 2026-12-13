import Foundation

/// Antrian perintah TX dengan korelasi request -> balasan + retry (spec bagian 5.1 & 6.4).
///
/// Perilaku app desktop (CommManagement.BulkCommandProcess):
///  - kirim satu perintah, catat `commandOut` = opcode yang menunggu balasan;
///  - balasan yang cocok (CommandValuePairs) melepas antrian;
///  - poll tiap 10 ms; timeout -> hitung ulang, `RetryTimeoutCount--`, kirim ulang;
///  - percobaan habis -> buang antrian ("BulkCommandTimeout too long").
public final class CommandQueue {
    public struct Entry: Equatable, Sendable {
        public let command: Int
        public let param: String
        public init(command: Int, param: String = "") {
            self.command = command
            self.param = param
        }
    }

    public enum Outcome: Equatable, Sendable {
        case sent(Entry)
        case matched(replyCode: Int, Entry)
        case retry(Entry, remaining: Int)
        case dropped(Entry, reason: String)
        case idle
    }

    /// Default sama dgn app: RetryTimeoutCount = 10 saat mengirim (ctor = 2).
    public var maxRetry: Int
    private var queue: [Entry] = []
    private var current: Entry?
    private var retryLeft: Int

    public init(maxRetry: Int = 10) {
        self.maxRetry = maxRetry
        self.retryLeft = maxRetry
    }

    public var isEmpty: Bool { queue.isEmpty && current == nil }
    public var pendingCount: Int { queue.count + (current == nil ? 0 : 1) }

    /// Opcode yang sedang menunggu balasan (setara CommManagement.commandOut).
    public private(set) var commandOut: Int = 0

    public func enqueue(_ entry: Entry) {
        queue.append(entry)
    }

    public func enqueue(command: Int, param: String = "") {
        enqueue(Entry(command: command, param: param))
    }

    /// Ambil perintah berikutnya untuk dikirim (bila idle). Mengaktifkan `commandOut`.
    public func nextToSend() -> Entry? {
        guard current == nil, !queue.isEmpty else { return nil }
        let e = queue.removeFirst()
        current = e
        commandOut = e.command
        retryLeft = maxRetry
        return e
    }

    /// Balasan masuk: cocokkan dgn korelasi (spec bagian 5.1). true bila antrian selesai.
    public func onReply(_ replyCode: Int) -> Bool {
        guard let e = current, let expected = COMMAND_TO_REPLY[e.command] else { return false }
        if expected == replyCode {
            current = nil
            commandOut = 0
            return true
        }
        return false
    }

    /// Dipanggil pada tick poll (10 ms dlm app): bila belum ada balasan -> retry/drop.
    public func onPollTimeout() -> Outcome {
        guard let e = current else { return .idle }
        retryLeft -= 1
        if retryLeft > 0 {
            return .retry(e, remaining: retryLeft)
        }
        current = nil
        commandOut = 0
        return .dropped(e, reason: "BulkCommandTimeout too long")
    }

    public func reset() {
        queue.removeAll()
        current = nil
        commandOut = 0
        retryLeft = maxRetry
    }
}
