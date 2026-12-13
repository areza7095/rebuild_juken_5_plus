import Foundation

/// Parser `cal_t` — layout byte dari docs/opcodes.json `structs.cal_t`:
/// Ecu(ecu_pt 256B) @578, EcuName[21] @835, EcuType[21] @856, SoftVer[21] @877.
/// Semua multi-byte little-endian (`Marshal.StructureToPtr`).
///
/// Murni tanpa I/O — unit-testable.
public enum CalParser {

    public static let size = 1012  // GetCalSize()

    // base ecu_pt di dalam cal_t
    static let offEcuPt = 578
    public static let offTpsLow = offEcuPt + 0    // 578
    public static let offTpsHigh = offEcuPt + 2   // 580
    public static let offRpmLimit = offEcuPt + 4  // 582
    public static let offRpmVva = offEcuPt + 6    // 584
    public static let offMapNo = offEcuPt + 70    // 648 — ecu_pt.MapNo (posisi peta aktif)

    public static let offEcuName = 835
    public static let offEcuType = 856
    public static let offSoftVer = 877

    /// Panjang field teks identitas (CHAR_POINTS).
    public static let strLen = 21

    /// Parse `cal_t` (1012 byte, bulk `1501` / marker `#B1#`).
    public static func parse(_ data: [UInt8]) throws -> EcuCal {
        guard data.count >= size else {
            throw MapError.badSize(got: data.count, expected: size)
        }
        return EcuCal(
            ecuName: ascii(data, offEcuName),
            ecuType: ascii(data, offEcuType),
            softVer: ascii(data, offSoftVer),
            rpmLimit: u16(data, offRpmLimit),
            rpmVva: u16(data, offRpmVva),
            tpsLow: u16(data, offTpsLow),
            tpsHigh: u16(data, offTpsHigh),
            mapNo: u16(data, offMapNo)
        )
    }

    // ------------------------------------------------------------- primitives

    /// u16 little-endian.
    public static func u16(_ data: [UInt8], _ offset: Int) -> Int {
        Int(data[offset]) | (Int(data[offset + 1]) << 8)
    }

    /// i16 little-endian (two's complement).
    public static func i16(_ data: [UInt8], _ offset: Int) -> Int {
        let v = u16(data, offset)
        return v >= 0x8000 ? v - 0x10000 : v
    }

    /// Baca string ASCII ber-terminator NUL sepanjang `strLen` byte.
    /// Karakter non-cetak dibuang supaya tidak ada karakter aneh di UI.
    public static func ascii(_ data: [UInt8], _ offset: Int) -> String {
        var s = ""
        for i in 0..<strLen {
            let c = data[offset + i]
            if c == 0 { break }
            if c >= 0x20 && c <= 0x7E { s.append(Character(UnicodeScalar(c))) }
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}

/// Hasil parse `cal_t` (1012 byte, bulk `1501` / marker `#B1#`).
public struct EcuCal: Equatable, Sendable {
    /// nama ECU (ASCII 21 byte @835)
    public let ecuName: String
    /// tipe ECU (ASCII 21 byte @856)
    public let ecuType: String
    /// versi firmware (ASCII 21 byte @877)
    public let softVer: String
    /// limiter RPM — `ecu_pt.RpmLimit` u16 @582
    public let rpmLimit: Int
    /// rpm VVA — `ecu_pt.RpmVVA` u16 @584
    public let rpmVva: Int
    /// TPS min — `ecu_pt.TpsLow` u16 @578
    public let tpsLow: Int
    /// TPS max — `ecu_pt.TpsHigh` u16 @580
    public let tpsHigh: Int
    /// posisi peta aktif — `ecu_pt.MapNo` u16 @648 (fallback `<core>` utk frame tulis)
    public let mapNo: Int

    public init(
        ecuName: String, ecuType: String, softVer: String,
        rpmLimit: Int, rpmVva: Int, tpsLow: Int, tpsHigh: Int, mapNo: Int
    ) {
        self.ecuName = ecuName
        self.ecuType = ecuType
        self.softVer = softVer
        self.rpmLimit = rpmLimit
        self.rpmVva = rpmVva
        self.tpsLow = tpsLow
        self.tpsHigh = tpsHigh
        self.mapNo = mapNo
    }

    /// Limiter masuk akal untuk display (app resmi pakai fallback 10000).
    public var rpmLimitValid: Bool { (1000...20000).contains(rpmLimit) }

    public static let defaultRpmLimit = 10000
}
