import Foundation

/// Id tabel peta + metadata tampilan (judul + satuan + skala display).
///
/// Skala display diambil dari bukti IL `Form1::GetMapNewPlus` (app resmi):
///  - FuelBase (int16)  -> value / 1000, format 2 desimal -> ms
///    (konsisten dengan ldstr "Base Map Value = 0.00 mS")
///  - IgnTmg   (uint16) -> value / 10,   format 1 desimal
///  - FuelCor1 / InjTmg / FuelCorTB1 -> mentah (tanpa scaling)
public enum MapTableId: String, CaseIterable, Sendable {
    case fuelBase = "fuel_base"
    case injTmg = "inj_tmg"
    case ignTmg = "ign_tmg"
    case fuelCor1 = "fuel_cor1"
    case fuelCorTB1 = "fuel_cor_tb1"

    public var title: String {
        switch self {
        case .fuelBase: "Base Map"
        case .injTmg: "Injector Timing"
        case .ignTmg: "Ignition Timing"
        case .fuelCor1: "Fuel Correction"
        case .fuelCorTB1: "Fuel Cor TB1"
        }
    }

    public var unit: String {
        switch self {
        case .fuelBase: "ms"
        default: ""
        }
    }

    /// Pembagi skala display (bukti IL GetMapNewPlus). 1.0 = mentah.
    public var divisor: Double {
        switch self {
        case .fuelBase: 1000.0
        case .ignTmg: 10.0
        default: 1.0
        }
    }

    /// Jumlah desimal saat format tampil; 0 = angka mentah.
    public var decimals: Int {
        switch self {
        case .fuelBase: 2
        case .ignTmg: 1
        default: 0
        }
    }

    /// Label tampil lengkap, mis. "Base Map (ms)".
    public var display: String {
        unit.isEmpty ? title : "\(title) (\(unit))"
    }

    /// Rentang nilai mentah yang valid utk tipe data struct-nya
    /// (i16 FuelBase, u16 InjTmg/IgnTmg, i8 FuelCor1/FuelCorTB1).
    public var valueRange: ClosedRange<Int> {
        switch self {
        case .fuelBase: -32768...32767
        case .injTmg, .ignTmg: 0...65535
        case .fuelCor1, .fuelCorTB1: -128...127
        }
    }

    /// Opcode tulis 1 baris (`WriteCommand`): 2601/2602/2603/2605.
    /// `nil` = tabel tanpa opcode tulis (FuelCorTB1 — tidak tampil di grid app resmi).
    public var saveOpcode: Int? {
        switch self {
        case .fuelBase: Opcodes.Write.SAVE_FUEL_BASE
        case .injTmg: Opcodes.Write.SAVE_FUEL_INJT
        case .ignTmg: Opcodes.Write.SAVE_IGN_ANGLE
        case .fuelCor1: Opcodes.Write.SAVE_FUEL_COR1
        case .fuelCorTB1: nil
        }
    }
}

/// Satu tabel peta 21 baris (TPS) × 61 kolom (RPM).
/// Indeks flat = `row * cols + col` (inferensi kuat dari UI app:
/// `posisi_tps` 0..20 dan `posisi_rpm` 0..60).
public struct MapTable: Equatable, Sendable {
    public let id: MapTableId
    /// Nilai mentah (integer sesuai tipe struct: i16/u16/i8).
    public var values: [Int]

    public static let rows = 21
    public static let cols = 61
    public static let cells = rows * cols  // 1281

    public init(id: MapTableId, values: [Int]) {
        precondition(values.count == Self.cells, "tabel peta butuh \(Self.cells) nilai")
        self.id = id
        self.values = values
    }

    public func at(_ row: Int, _ col: Int) -> Int {
        values[row * Self.cols + col]
    }

    public mutating func set(_ row: Int, _ col: Int, _ value: Int) {
        values[row * Self.cols + col] = value
    }

    public var min: Int { values.min() ?? 0 }
    public var max: Int { values.max() ?? 0 }

    /// Nilai terformat sesuai skala display resmi app.
    public func format(_ value: Int) -> String {
        if id.divisor == 1.0 && id.decimals == 0 {
            return String(value)
        }
        return String(format: "%.\(id.decimals)f", Double(value) / id.divisor)
    }

    public func formatAt(_ row: Int, _ col: Int) -> String {
        format(at(row, col))
    }

    /// Normalisasi 0..1 untuk skala warna heatmap (bila min == max -> tengah).
    public func normalized(_ value: Int) -> Double {
        let span = max - min
        if span == 0 { return 0.5 }
        return Double(value - min) / Double(span)
    }

    /// Daftar baris yang nilainya berbeda dibanding tabel lain (untuk diff tulis).
    public func changedRows(vs other: MapTable) -> [Int] {
        guard other.values.count == values.count else { return Array(0..<Self.rows) }
        var out: [Int] = []
        for r in 0..<Self.rows {
            let base = r * Self.cols
            for c in 0..<Self.cols where values[base + c] != other.values[base + c] {
                out.append(r)
                break
            }
        }
        return out
    }

    // ------------------------------------------------------------- sumbu axis

    /// Nilai RPM pada kolom [col] — bukti IL `DisplayDataLogger::base_map_live`.
    public static func rpmAt(_ col: Int) -> Int { 1000 + col * 250 }   // col 0..60 -> 1000..16000

    /// Nilai TPS (%) pada baris [row].
    public static func tpsAt(_ row: Int) -> Int { row * 5 }            // row 0..20 -> 0..100
}

/// Hasil parse `coreJ6_t` — 5 tabel peta.
public struct EcuMap: Equatable, Sendable {
    public var tables: [MapTable]

    public init(tables: [MapTable]) {
        self.tables = tables
    }

    public func table(_ id: MapTableId) -> MapTable? {
        tables.first { $0.id == id }
    }

    public subscript(_ id: MapTableId) -> MapTable? { table(id) }

    /// Ubah 1 sel (edit UI). Nilai dikembalikan setelah di-clamp ke rentang tipe data.
    @discardableResult
    public mutating func setValue(table id: MapTableId, row: Int, col: Int, value: Int) -> Int {
        guard row >= 0, row < MapTable.rows, col >= 0, col < MapTable.cols,
              let idx = tables.firstIndex(where: { $0.id == id })
        else { return value }
        let clamped = min(max(value, id.valueRange.lowerBound), id.valueRange.upperBound)
        tables[idx].set(row, col, clamped)
        return clamped
    }

    // ------------------------------------------------------------- serialisasi

    /// Parse `coreJ6_t` (10248 byte, bulk `1502` / marker `#B2#`).
    ///
    /// Layout (docs/opcodes.json `structs.coreJ6_t`, bukti IL Marshal.SizeOf=10248):
    ///  - FuelBase    int16[1281] @0     (2562 B)
    ///  - InjTmg      uint16[1281] @2562 (2562 B)
    ///  - IgnTmg      uint16[1281] @5124 (2562 B)
    ///  - FuelCor1    int8[1281]   @7686 (1281 B)
    ///  - FuelCorTB1  int8[1281]   @8967 (1281 B)
    public static func parse(_ data: [UInt8]) throws -> EcuMap {
        guard data.count >= BulkSizes.map else {
            throw MapError.badSize(got: data.count, expected: BulkSizes.map)
        }
        return EcuMap(tables: [
            MapTable(id: .fuelBase, values: i16Array(data, offFuelBase)),
            MapTable(id: .injTmg, values: u16Array(data, offInjTmg)),
            MapTable(id: .ignTmg, values: u16Array(data, offIgnTmg)),
            MapTable(id: .fuelCor1, values: s8Array(data, offFuelCor1)),
            MapTable(id: .fuelCorTB1, values: s8Array(data, offFuelCorTB1)),
        ])
    }

    /// Susun ulang byte `coreJ6_t` dari 5 tabel (round-trip dengan `parse`).
    public func serialize() -> [UInt8] {
        var out = [UInt8](repeating: 0, count: BulkSizes.map)
        writeI16(table(.fuelBase) ?? empty(.fuelBase), Self.offFuelBase, into: &out)
        writeU16(table(.injTmg) ?? empty(.injTmg), Self.offInjTmg, into: &out)
        writeU16(table(.ignTmg) ?? empty(.ignTmg), Self.offIgnTmg, into: &out)
        writeS8(table(.fuelCor1) ?? empty(.fuelCor1), Self.offFuelCor1, into: &out)
        writeS8(table(.fuelCorTB1) ?? empty(.fuelCorTB1), Self.offFuelCorTB1, into: &out)
        return out
    }

    private func empty(_ id: MapTableId) -> MapTable {
        MapTable(id: id, values: [Int](repeating: 0, count: MapTable.cells))
    }

    // ------------------------------------------------------------- offsets

    static let offFuelBase = 0
    static let offInjTmg = 2562
    static let offIgnTmg = 5124
    static let offFuelCor1 = 7686
    static let offFuelCorTB1 = 8967

    // ------------------------------------------------------------- helpers

    static func i16Array(_ d: [UInt8], _ off: Int) -> [Int] {
        (0..<MapTable.cells).map { CalParser.i16(d, off + $0 * 2) }
    }

    static func u16Array(_ d: [UInt8], _ off: Int) -> [Int] {
        (0..<MapTable.cells).map { CalParser.u16(d, off + $0 * 2) }
    }

    static func s8Array(_ d: [UInt8], _ off: Int) -> [Int] {
        (0..<MapTable.cells).map { Int(Int8(bitPattern: d[off + $0])) }
    }

    private func writeI16(_ t: MapTable, _ off: Int, into out: inout [UInt8]) {
        for (i, v) in t.values.enumerated() {
            let u = UInt16(truncatingIfNeeded: Int16(clamping: v))
            out[off + i * 2] = UInt8(u & 0xFF)
            out[off + i * 2 + 1] = UInt8(u >> 8)
        }
    }

    private func writeU16(_ t: MapTable, _ off: Int, into out: inout [UInt8]) {
        for (i, v) in t.values.enumerated() {
            let u = UInt16(truncatingIfNeeded: v)
            out[off + i * 2] = UInt8(u & 0xFF)
            out[off + i * 2 + 1] = UInt8(u >> 8)
        }
    }

    private func writeS8(_ t: MapTable, _ off: Int, into out: inout [UInt8]) {
        for (i, v) in t.values.enumerated() {
            out[off + i] = UInt8(bitPattern: Int8(clamping: v))
        }
    }
}

public enum MapError: Error, Equatable, CustomStringConvertible {
    case badSize(got: Int, expected: Int)

    public var description: String {
        switch self {
        case let .badSize(got, expected):
            "payload peta butuh \(expected) byte, diterima \(got)"
        }
    }
}
