import Foundation

/// Transfer bulk ECU — marker `#B1#` / `#B2#` / `#B3#` … `*eE*` + CRC32 STM32 (spec bagian 7).
///
/// Alur RX bulk (CommManagement.ProcessBulkReceiveMessage):
///  1. balasan `9500;<calCRC_hex>;<mapCRC_hex>` (hex tanpa 0x) berisi CRC yang dihitung ECU;
///  2. request `1501` (REQ_PARAM) / `1502` (REQ_MAP) / `166F` (REQ_LOG) memicu payload biner
///     yang diawali marker begin dan diakhiri `*eE*\r\n`;
///  3. panjang payload diharapkan: cal = 1012, map = 10248, log = kelipatan 28;
///  4. CRC lokal (Crc32Stm32) harus sama dengan nilai dari frame `9500`.
public enum BulkSizes {
    public static let cal = 1012   // GetCalSize() — cal_t
    public static let map = 10248  // GetMapSize() — coreJ6_t
    public static let log = 28     // GetLogSize() — log_t per sampel
}

/// Hasil balasan CRC `9500;<calCRC>;<mapCRC>` (hex besar/kecil bebas).
public struct CrcReply: Equatable, Sendable {
    public let calCRC: UInt32
    public let mapCRC: UInt32

    public init(calCRC: UInt32, mapCRC: UInt32) {
        self.calCRC = calCRC
        self.mapCRC = mapCRC
    }
}

public enum BulkParser {
    /// Parse frame `9500;5A3F;9BC1` (3 token) — nilai heksadesimal.
    /// `2 token` = jalur CRC log (tanpa CRC map) -> nil (ditangani terpisah).
    public static func parseCrcReply(_ line: String) -> CrcReply? {
        let r = ReplyDispatch.parse(line)
        guard r.code == Opcodes.BulkReply.FeedBack_CRC, r.parts.count >= 3 else { return nil }
        guard
            let cal = UInt32(r.parts[1].trimmingCharacters(in: .whitespaces), radix: 16),
            let map = UInt32(r.parts[2].trimmingCharacters(in: .whitespaces), radix: 16)
        else { return nil }
        return CrcReply(calCRC: cal, mapCRC: map)
    }

    /// CRC lokal atas payload vs nilai ECU — "New Get Map Complete Finish CRC" / "Failed".
    public static func verify(payload: [UInt8], expected: UInt32) -> Bool {
        UInt32(bitPattern: Crc32Stm32.compute(payload)) == expected
    }
}

/// Penyusun payload bulk dari byte-stream mentah.
///
/// Modus non-bulk (LineSplitter dgn filter charset) membuang karakter biner — karena itu
/// saat `BulkReceive = true` app mengumpulkan byte apa adanya. Assembler ini menerima byte
/// mentah, mencari marker begin, lalu mengumpulkan sampai marker end `*eE*`.
public final class BulkAssembler {
    public enum Kind: String, Sendable {
        case cal = "#B1#"
        case map = "#B2#"
        case log = "#B3#"
    }

    public enum Result: Equatable, Sendable {
        /// Payload lengkap (tanpa marker begin/end) + jenisnya.
        case complete(kind: Kind, payload: [UInt8])
    }

    private static let endMarker: [UInt8] = Array("*eE*".utf8)

    private var collecting = false
    private var kind: Kind?
    private var buf: [UInt8] = []
    private var search: [UInt8] = []  // penampung parsial marker begin saat menyusut
    /// Alignment payload utk deteksi end marker: log hanya boleh selesai pada
    /// kelipatan 28 (GetLogSize) — menolak pola `*eE*` kebetulan di dalam
    /// payload biner pada posisi tak sejajar. Cal/map = nil (ukuran pasti,
    /// ditangani BulkReceiver).
    private var align: Int?

    public init() {}

    /// Feed byte mentah; kembalikan payload yang selesai pada feed ini (bisa lebih dari satu
    /// bila back-to-back). Byte di luar sesi bulk diabaikan.
    public func feed(_ data: [UInt8]) -> [Result] {
        var out: [Result] = []
        var i = 0
        while i < data.count {
            if !collecting {
                // cek kecocokan marker begin (mungkin terpotong antar feed)
                search.append(data[i])
                if search.count > 4 { search.removeFirst(search.count - 4) }
                if let k = Kind(rawValue: String(decoding: search, as: UTF8.self)), search.count == 4 {
                    collecting = true
                    kind = k
                    align = (k == .log) ? BulkSizes.log : nil
                    buf.removeAll(keepingCapacity: true)
                    search.removeAll()
                }
                i += 1
            } else {
                buf.append(data[i])
                i += 1
                // cari marker end di ekor buffer
                if buf.count >= Self.endMarker.count {
                    let tail = buf.suffix(Self.endMarker.count)
                    if Array(tail) == Self.endMarker {
                        let payloadLen = buf.count - Self.endMarker.count
                        // tolak pola end marker "kebetulan" pada posisi tak sejajar
                        // (khusus log: payload harus kelipatan 28)
                        let aligned = align.map { payloadLen % $0 == 0 } ?? true
                        if aligned {
                            let payload = Array(buf.dropLast(Self.endMarker.count))
                            if let k = kind { out.append(.complete(kind: k, payload: payload)) }
                            collecting = false
                            kind = nil
                            align = nil
                            buf.removeAll(keepingCapacity: true)
                        }
                    }
                }
            }
        }
        return out
    }

    public func reset() {
        collecting = false
        kind = nil
        align = nil
        buf.removeAll(keepingCapacity: false)
        search.removeAll(keepingCapacity: false)
    }

    /// true bila sedang mengumpulkan payload (untuk indikator progres UI).
    public var isCollecting: Bool { collecting }

    /// Byte terkumpul sejauh ini (progres: received/target).
    public var received: Int { buf.count }
}
