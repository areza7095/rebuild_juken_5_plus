import Foundation

// MARK: - Fase 3 - parameter ECU

/// Keempat struct parameter di dalam `cal_t` (docs/opcodes.json `structs.*`).
/// Base offset = posisi struct dalam payload bulk `1501` (1012 byte, little-endian).
public enum ParamStruct: String, CaseIterable, Sendable {
    case ecuPt = "ecu_pt"
    case applT = "appl_t"
    case bikeFt = "Bike_ft"
    case enginePt = "engine_pt"

    /// Base offset struct dalam `cal_t`.
    public var base: Int {
        switch self {
        case .ecuPt: 578
        case .applT: 898
        case .bikeFt: 962
        case .enginePt: 992
        }
    }

    /// Panjang struct (byte).
    public var size: Int {
        switch self {
        case .ecuPt: 256
        case .applT: 64
        case .bikeFt: 29
        case .enginePt: 20
        }
    }

    /// Label tampilan untuk header grup di UI.
    public var label: String {
        switch self {
        case .ecuPt: "ecu_pt - parameter ECU"
        case .applT: "appl_t - parameter aplikasi"
        case .bikeFt: "Bike_ft - konfigurasi motor"
        case .enginePt: "engine_pt - parameter mesin"
        }
    }
}

/// Tipe baca field (semua little-endian, sesuai `Marshal.StructureToPtr`).
public enum ParamKind: String, Sendable {
    case u8, u16, i16

    /// Lebar field dalam byte.
    public var byteWidth: Int {
        switch self {
        case .u8: 1
        case .u16, .i16: 2
        }
    }
}

/// Satu field parameter: lokasi dalam `cal_t` + metadata tampilan.
public struct ParamField: Identifiable, Hashable, Sendable {
    /// Struct induk.
    public let group: ParamStruct
    /// Offset relatif terhadap base struct.
    public let offset: Int
    /// Tipe baca.
    public let kind: ParamKind
    /// Nama field asli dari opcodes.json (mis. "RpmLimit").
    public let name: String
    /// Label tampilan (Indonesia).
    public let label: String
    /// Satuan tampilan; "" bila tidak ada.
    public let unit: String
    /// Opcode `SAVE_*` untuk tulis; nil = hanya-baca.
    public let opcode: Int?
    /// Rentang nilai aman untuk edit UI.
    public let range: ClosedRange<Int>?

    /// id stabil: "ecu_pt.RpmLimit".
    public var id: String { "\(group.rawValue).\(name)" }
    /// Offset absolut dalam `cal_t`.
    public var absOffset: Int { group.base + offset }
    /// Boleh diedit (punya opcode SAVE_* yang tidak ambigu).
    public var isEditable: Bool { opcode != nil }

    public init(
        group: ParamStruct, offset: Int, kind: ParamKind, name: String, label: String,
        unit: String = "", opcode: Int? = nil, range: ClosedRange<Int>? = nil
    ) {
        self.group = group
        self.offset = offset
        self.kind = kind
        self.name = name
        self.label = label
        self.unit = unit
        self.opcode = opcode
        self.range = range
    }
}

// MARK: - Katalog

/// Katalog seluruh field parameter non-reserve di keempat struct.
/// Baris `Reserve*` / `AppResv*` sengaja tidak ditampilkan (tidak bermakna).
public enum ParamCatalog {

    private static func P(
        _ group: ParamStruct, _ offset: Int, _ kind: ParamKind,
        _ name: String, _ label: String,
        unit: String = "", opcode: Int? = nil, range: ClosedRange<Int>? = nil
    ) -> ParamField {
        ParamField(
            group: group, offset: offset, kind: kind, name: name,
            label: label, unit: unit, opcode: opcode, range: range
        )
    }

    /// Semua field, berurutan per struct (ecu_pt, appl_t, Bike_ft, engine_pt).
    /// Sumber: docs/opcodes.json `structs.*` (di-generate, jangan diedit manual).
    public static let fields: [ParamField] = [
        // ecu_pt @578 - 256 byte
        P(.ecuPt, 0, .u16, "TpsLow", "TPS minimum", opcode: Opcodes.Write.SAVE_TPS_INITIAL, range: 0...1000),
        P(.ecuPt, 2, .u16, "TpsHigh", "TPS maksimum", opcode: Opcodes.Write.SAVE_TPS_WOT, range: 0...1000),
        P(.ecuPt, 4, .u16, "RpmLimit", "Limiter RPM", unit: "rpm", opcode: Opcodes.Write.SAVE_LIMITER, range: 1000...20000),
        P(.ecuPt, 6, .u16, "RpmVVA", "RPM VVA", unit: "rpm", opcode: Opcodes.Write.SAVE_VVA, range: 0...20000),
        P(.ecuPt, 8, .u16, "Inj2_Enable", "Injektor 2 aktif"),
        P(.ecuPt, 10, .u16, "TpsIdx_Inj2", "Indeks TPS injektor 2"),
        P(.ecuPt, 12, .u16, "RpmInj2", "RPM injektor 2", unit: "rpm"),
        P(.ecuPt, 14, .u16, "TE_Enable", "Turbo aktif"),
        P(.ecuPt, 16, .u16, "RpmStartTurbo", "RPM mulai turbo", unit: "rpm"),
        P(.ecuPt, 18, .u16, "RpmStopTurbo", "RPM berhenti turbo", unit: "rpm"),
        P(.ecuPt, 20, .u16, "FanTemp_Set", "Suhu kipas", unit: "°C", opcode: Opcodes.Write.SAVE_FAN_TEMP, range: 40...150),
        P(.ecuPt, 22, .u16, "RpmIdle_Set", "RPM idle", unit: "rpm", opcode: Opcodes.Write.SAVE_RPM_IDLE, range: 500...3000),
        P(.ecuPt, 24, .u16, "DecTime", "Waktu deselerasi"),
        P(.ecuPt, 26, .u16, "ISMpos_Set", "Posisi ISM"),
        P(.ecuPt, 28, .u16, "Rpm_ShiftLight", "RPM shift light", unit: "rpm", opcode: Opcodes.Write.SAVE_SHIFT_LIGHT, range: 0...20000),
        P(.ecuPt, 30, .u16, "AirTemp_Set", "Suhu udara", unit: "°C"),
        P(.ecuPt, 32, .i16, "FuelAir", "Fuel/air"),
        P(.ecuPt, 34, .u16, "ShiftDelay", "Delay perpindahan"),
        P(.ecuPt, 36, .i16, "WarmUp", "Pemanasan", opcode: Opcodes.Write.SAVE_WARM_UP, range: 0...600),
        P(.ecuPt, 38, .i16, "FuelStart", "Bahan bakar start", opcode: Opcodes.Write.SAVE_FUEL_START, range: 0...300),
        P(.ecuPt, 40, .u16, "BankA_Enable", "Bank A aktif"),
        P(.ecuPt, 42, .u16, "Lo_Range", "Range rendah"),
        P(.ecuPt, 44, .u16, "Mid_Range", "Range tengah"),
        P(.ecuPt, 46, .u16, "Hi_Range", "Range tinggi"),
        P(.ecuPt, 48, .u16, "ST_TpxIdx", "Indeks TPS smart tune"),
        P(.ecuPt, 50, .u16, "ST_RpmStart", "RPM mulai smart tune", unit: "rpm"),
        P(.ecuPt, 52, .u16, "ST_RpmStop", "RPM berhenti smart tune", unit: "rpm"),
        P(.ecuPt, 54, .i16, "ST_Res", "Reserve smart tune"),
        P(.ecuPt, 56, .u16, "JJS_TpsRange", "Range TPS JJS"),
        P(.ecuPt, 58, .u16, "JJS_RpmRange", "Range RPM JJS", unit: "rpm"),
        P(.ecuPt, 60, .u16, "Retard_Temp", "Suhu retard", unit: "°C"),
        P(.ecuPt, 62, .i16, "Retard_Angle", "Sudut retard", unit: "°"),
        P(.ecuPt, 64, .u16, "AP_Enable", "Auto protect aktif"),
        P(.ecuPt, 66, .u16, "AP_Temp", "Suhu auto protect", unit: "°C"),
        P(.ecuPt, 68, .u16, "AP_Limit", "Limit auto protect"),
        P(.ecuPt, 70, .u16, "MapNo", "Nomor peta"),
        P(.ecuPt, 72, .i16, "JF_Cal", "Kalibrasi jet fuel"),
        P(.ecuPt, 74, .u16, "JF_Pos", "Posisi jet fuel"),
        P(.ecuPt, 76, .u16, "JF_Rate", "Laju jet fuel"),
        P(.ecuPt, 78, .u16, "JF_PWidth", "Lebar pulsa jet fuel"),
        P(.ecuPt, 80, .u16, "TCS_Status", "Status TCS"),
        P(.ecuPt, 82, .u16, "TCS_DiffSpd", "Selisih kecepatan TCS"),
        P(.ecuPt, 96, .u16, "StartSA", "Sudut start", unit: "°"),
        P(.ecuPt, 98, .u16, "ImobEn", "Imobilizer aktif"),
        P(.ecuPt, 100, .u16, "ImobLock", "Kunci imobilizer"),
        P(.ecuPt, 102, .u16, "Dwell", "Dwell", opcode: Opcodes.Write.SAVE_DWELL, range: 0...5000),
        P(.ecuPt, 104, .u16, "Key1H", "Key 1 High"),
        P(.ecuPt, 106, .u16, "Key1L", "Key 1 Low"),
        P(.ecuPt, 108, .u16, "Key2H", "Key 2 High"),
        P(.ecuPt, 110, .u16, "Key2L", "Key 2 Low"),
        P(.ecuPt, 112, .u16, "Key3H", "Key 3 High"),
        P(.ecuPt, 114, .u16, "Key3L", "Key 3 Low"),
        P(.ecuPt, 116, .u16, "RUNtime", "Waktu run"),
        P(.ecuPt, 118, .i16, "VBATcal", "Kalibrasi VBAT"),

        // appl_t @898 - 64 byte
        P(.applT, 0, .u16, "START_RPM", "RPM start", unit: "rpm"),
        P(.applT, 2, .u16, "STALL_RPM", "RPM stall", unit: "rpm"),
        P(.applT, 4, .u16, "FUEL_PUMP_TOUT", "Timeout pompa bahan bakar"),
        P(.applT, 6, .u16, "FUEL_ON_MAX", "Maksimum waktu fuel on"),
        P(.applT, 8, .u16, "SATURATION_Timeout", "Timeout saturasi"),
        P(.applT, 10, .u16, "CAL_FM_MACCEL", "Kalibrasi akselerasi"),
        P(.applT, 12, .u16, "CAL_FM_MDECEL", "Kalibrasi deselerasi"),
        P(.applT, 14, .u16, "MSTART_Decay", "Decay start"),
        P(.applT, 16, .u16, "MSTART_Decay_Timeout", "Timeout decay start"),
        P(.applT, 18, .u16, "TIP_IN_VALUE", "Nilai tip-in"),
        P(.applT, 20, .u16, "TIP_IN_Decay", "Decay tip-in"),
        P(.applT, 22, .u16, "TIP_IN_Decay_Timeout", "Timeout decay tip-in"),
        P(.applT, 24, .u16, "TIP_OUT_VALUE", "Nilai tip-out"),
        P(.applT, 26, .u16, "TIP_OUT_Decay", "Decay tip-out"),
        P(.applT, 28, .u16, "TIP_OUT_Decay_Timeout", "Timeout decay tip-out"),
        P(.applT, 30, .u16, "FAN_TEMP_OFFSET", "Offset suhu kipas"),
        P(.applT, 32, .u16, "TEMP_WARNING", "Suhu peringatan", unit: "°C"),
        P(.applT, 34, .u16, "WARNING_INIT_TOUT", "Timeout inisialisasi warning"),
        P(.applT, 36, .u16, "ECO_INIT_TOUT", "Timeout inisialisasi eco"),
        P(.applT, 38, .u16, "MIN_SYNC_RATIO", "Rasio sync minimum"),
        P(.applT, 40, .u16, "MAX_SYNC_RATIO", "Rasio sync maksimum"),
        P(.applT, 42, .u16, "AFRtempCal", "Kalibrasi suhu AFR"),
        P(.applT, 44, .u16, "AFRmin", "AFR minimum"),
        P(.applT, 46, .u16, "AFRmax", "AFR maksimum"),
        P(.applT, 48, .i16, "AFRminVal", "Nilai AFR minimum"),
        P(.applT, 50, .i16, "AFRmaxVal", "Nilai AFR maksimum"),
        P(.applT, 52, .u16, "TempAdj", "Penyesuaian suhu"),

        // Bike_ft @962 - 29 byte
        P(.bikeFt, 0, .u8, "Trans", "Transmisi"),
        P(.bikeFt, 1, .u8, "Cylinder", "Silinder"),
        P(.bikeFt, 2, .u8, "OBD", "OBD"),
        P(.bikeFt, 3, .u8, "TACHO", "Tachometer"),
        P(.bikeFt, 4, .u8, "FTSW", "Switch FTS"),
        P(.bikeFt, 5, .u8, "CHOKE", "Choke"),
        P(.bikeFt, 6, .u8, "MAP_TOOTH_START", "Gigi MAP mulai"),
        P(.bikeFt, 7, .u8, "MAP_TOOTH_END", "Gigi MAP akhir"),
        P(.bikeFt, 8, .u8, "MAP_DROPval", "Nilai drop MAP"),
        P(.bikeFt, 9, .u8, "MAP", "MAP"),
        P(.bikeFt, 10, .u8, "O2", "O2"),
        P(.bikeFt, 11, .u8, "IAT", "IAT"),
        P(.bikeFt, 12, .u8, "MIL_Led", "LED MIL"),
        P(.bikeFt, 13, .u8, "T_IND_Led", "LED indikator suhu"),
        P(.bikeFt, 14, .u8, "ECO_Led", "LED eco"),
        P(.bikeFt, 15, .u8, "ISS", "ISS"),
        P(.bikeFt, 16, .u8, "ABS", "ABS"),
        P(.bikeFt, 17, .u8, "BANK_A", "Bank A"),
        P(.bikeFt, 18, .u8, "ESTOP", "Emergency stop"),
        P(.bikeFt, 19, .u8, "STSW", "Switch ST"),
        P(.bikeFt, 20, .u8, "NSW", "Switch NSW"),
        P(.bikeFt, 21, .u8, "CLTSW", "Switch CLT"),
        P(.bikeFt, 22, .u8, "FAN", "Kipas"),
        P(.bikeFt, 23, .u8, "EX_IN", "EX IN"),
        P(.bikeFt, 24, .u8, "VVA", "VVA"),
        P(.bikeFt, 25, .u8, "LAMP", "Lampu"),
        P(.bikeFt, 26, .u8, "O2H", "Pemanas O2"),
        P(.bikeFt, 27, .u8, "SPEED", "Kecepatan"),
        P(.bikeFt, 28, .u8, "CPS", "CPS"),

        // engine_pt @992 - 20 byte
        P(.enginePt, 0, .u8, "TeethBase", "Gigi dasar"),
        P(.enginePt, 1, .u8, "Teeth", "Jumlah gigi"),
        P(.enginePt, 2, .u8, "GapRatio", "Rasio gap"),
        P(.enginePt, 3, .u8, "Teeth_4C", "Gigi 4 silinder"),
        P(.enginePt, 4, .u8, "MissTooth1", "Miss tooth 1"),
        P(.enginePt, 5, .u8, "MissTooth2", "Miss tooth 2"),
        P(.enginePt, 6, .u8, "TEETHsync", "Sync gigi"),
        P(.enginePt, 7, .u8, "PeriodPoint", "Titik periode"),
        P(.enginePt, 8, .u16, "Tdc", "TDC"),
        P(.enginePt, 10, .u16, "Spark1RefAngle", "Sudut referensi spark 1", unit: "°"),
        P(.enginePt, 12, .u16, "Fuel1RefAngle", "Sudut referensi fuel 1", unit: "°"),
        P(.enginePt, 14, .u16, "Spark2RefAngle", "Sudut referensi spark 2", unit: "°"),
        P(.enginePt, 16, .u16, "Fuel2RefAngle", "Sudut referensi fuel 2", unit: "°"),
        P(.enginePt, 18, .u16, "DeltaTps", "Delta TPS"),

    ]

    /// Field dalam satu struct (urutan katalog).
    public static func fields(in group: ParamStruct) -> [ParamField] {
        fields.filter { $0.group == group }
    }

    /// Field yang boleh diedit (punya opcode SAVE_*).
    public static var editable: [ParamField] {
        fields.filter { $0.isEditable }
    }

    /// Cari field by id ("ecu_pt.RpmLimit"); nil bila tidak ada.
    public static func field(id: String) -> ParamField? {
        fields.first { $0.id == id }
    }
}

// MARK: - Parser

/// Baca nilai field dari payload `cal_t` (1012 byte, bulk `1501`).
/// Murni tanpa I/O - unit-testable, sama seperti CalParser.
public enum ParamParser {

    /// Baca satu field; nil bila payload terlalu pendek utk offset tsb.
    public static func value(_ data: [UInt8], _ field: ParamField) -> Int? {
        let at = field.absOffset
        guard at >= 0, at + field.kind.byteWidth <= data.count else { return nil }
        switch field.kind {
        case .u8:  return Int(data[at])
        case .u16: return CalParser.u16(data, at)
        case .i16: return CalParser.i16(data, at)
        }
    }

    /// Baca semua field katalog -> dictionary by `field.id`.
    public static func readAll(_ data: [UInt8]) -> [String: Int] {
        var out: [String: Int] = [:]
        out.reserveCapacity(ParamCatalog.fields.count)
        for f in ParamCatalog.fields {
            if let v = value(data, f) { out[f.id] = v }
        }
        return out
    }
}

// MARK: - Frame tulis

/// Susun frame tulis parameter: `36xx;<value>` via FrameCodec.
///
/// PENTING: satu-satunya format `36xx` yang terdokumentasi di spec
/// (bagian 10.7) adalah `360C;<a>;<b>;<c>` (SAVE_TPS_RATE). Format
/// `36xx;<value>` utk opcode lain adalah asumsi simetris dan BELUM
/// terverifikasi di ECU asli - UI wajib menampilkan caveat ini.
public enum ParamWriteFrames {

    /// Frame utk satu field; nil bila field bukan editable.
    /// Nilai di-clamp dulu ke rentang UI bila ada.
    public static func frame(_ field: ParamField, value: Int) -> String? {
        guard let opcode = field.opcode else { return nil }
        var v = value
        if let r = field.range {
            v = min(max(v, r.lowerBound), r.upperBound)
        }
        return FrameCodec.buildLine(command: opcode, param: String(v))
    }
}

// MARK: - Verifikasi tulis

/// Hasil verifikasi satu field setelah tulis (baca ulang cal_t).
public struct ParamDiff: Identifiable, Hashable, Sendable {
    /// id field ("ecu_pt.RpmLimit").
    public let id: String
    /// Label tampilan.
    public let label: String
    /// Nilai sebelum tulis.
    public let oldValue: Int
    /// Nilai yang dikirim (sudah di-clamp).
    public let expected: Int
    /// Nilai hasil baca ulang cal_t.
    public let actual: Int

    /// true bila ECU benar-benar menyimpan nilai baru.
    public var isOk: Bool { actual == expected }

    public init(id: String, label: String, oldValue: Int, expected: Int, actual: Int) {
        self.id = id
        self.label = label
        self.oldValue = oldValue
        self.expected = expected
        self.actual = actual
    }
}

/// Bandingkan nilai sebelum tulis, edit yang dikirim, dan hasil baca ulang.
public enum ParamVerifier {
    /// Urutan hasil mengikuti urutan `edits`.
    public static func diff(
        before: [String: Int], edits: [String: Int], after: [String: Int]
    ) -> [ParamDiff] {
        edits.compactMap { (id, expected) in
            guard let field = ParamCatalog.field(id: id),
                  let old = before[id], let actual = after[id]
            else { return nil }
            return ParamDiff(
                id: id, label: field.label,
                oldValue: old, expected: expected, actual: actual
            )
        }
    }
}
