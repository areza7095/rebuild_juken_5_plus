import Foundation

// Fase 4 — data logger ECU: parser `log_t` (28 byte little-endian), frame TX
// jalur logger, parse balasan ukuran `9505`, dan builder export CSV.
//
// Sumber: docs/en/juken5-protocol-spec.md bagian 7.1 (bulk `166F` → `#B3#` +
// kelipatan `GetLogSize()` = 28 byte + `*eE*`), bagian 10.1 (layout log_t),
// docs/opcodes.json (REQ_LOG_SIZE `1505` / SEND_LOG_SIZE `9505` /
// RESET_LOGGER `1632` / literal `150d;0|1` — SwitchBaudrate).
//
// ⚠️ Skala field log_t TIDAK terdokumentasi di docs. Nilai terukur memakai
// asumsi setara frame A603 (bagian 9): EOT/ MAP/ IAT ÷10, PUMP/ INJ ÷1000,
// AFR/ TPS/ VBat ÷10, PW ÷1000 (ms), RPM mentah. Semua aksesur terukur
// diberi komentar ASUMSI, dan CSV selalu menyertakan kolom `*_raw`
// (nilai mentah apa adanya dari ECU) supaya bisa diverifikasi ulang.

/// Satu sampel data logger `log_t` — 28 byte, little-endian, tanpa packing
/// khusus (spec bagian 10.1; offset = `Marshal.OffsetOf` app Windows).
public struct LogRecord: Equatable, Identifiable, Sendable {
    /// Nomor sampel 0-based (urut dalam payload — dipakai id Table/CSV).
    public let id: Int
    public let tpsIdx: Int      // u8  @0  — indeks titik TPS (0..20)
    public let rpmIdx: Int      // u8  @1  — indeks titik RPM (0..60)
    public let afr: Int         // u16 @2
    public let eTemp: Int       // u16 @4  — EOT (suhu mesin)
    public let aTemp: Int       // u16 @6  — IAT (suhu udara masuk)
    public let map: Int         // u16 @8
    public let vBat: Int        // u16 @10
    public let eRpm: Int        // u16 @12
    public let tps: Int         // u16 @14
    public let iPull: Int       // u16 @16 — IPump (arus pump)
    public let iInj: Int        // u16 @18 — IInj (arus injektor)
    public let pw: Int          // u16 @20 — pulse width
    public let aTempEx: Int     // u16 @22 — IAT Ex
    public let timerSpeed: Int  // u16 @24
    public let speed: Int       // u16 @26

    /// Parse 28 byte mulai offset `off` (payload dijamin >= off + 28 oleh parser).
    public init(id: Int, bytes: [UInt8], at off: Int) {
        self.id = id
        tpsIdx = Int(bytes[off])
        rpmIdx = Int(bytes[off + 1])
        afr = Self.u16(bytes, off + 2)
        eTemp = Self.u16(bytes, off + 4)
        aTemp = Self.u16(bytes, off + 6)
        map = Self.u16(bytes, off + 8)
        vBat = Self.u16(bytes, off + 10)
        eRpm = Self.u16(bytes, off + 12)
        tps = Self.u16(bytes, off + 14)
        iPull = Self.u16(bytes, off + 16)
        iInj = Self.u16(bytes, off + 18)
        pw = Self.u16(bytes, off + 20)
        aTempEx = Self.u16(bytes, off + 22)
        timerSpeed = Self.u16(bytes, off + 24)
        speed = Self.u16(bytes, off + 26)
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> Int {
        Int(b[i]) | (Int(b[i + 1]) << 8)   // little-endian
    }

    // ------------------------------------------------------------ nilai terukur
    // ASUMSI SKALA (setara A603, bagian 9) — BELUM terverifikasi utk log_t.

    public var afrValue: Double { Double(afr) / 10 }        // A603 AFR "12.5"
    public var eTempC: Double { Double(eTemp) / 10 }        // A603 EOT×10
    public var aTempC: Double { Double(aTemp) / 10 }        // A603 IAT×10
    public var mapKPa: Double { Double(map) / 10 }          // A603 MAP×10
    public var vBatVolt: Double { Double(vBat) / 10 }       // A603 BAT "12.6"
    public var rpmValue: Double { Double(eRpm) }            // A603 RPM mentah
    public var tpsPercent: Double { Double(tps) / 10 }      // A603 TPS "%"
    public var pumpAmps: Double { Double(iPull) / 1000 }    // A603 PUMP×1000
    public var injAmps: Double { Double(iInj) / 1000 }      // A603 INJ×1000
    public var pwMs: Double { Double(pw) / 1000 }           // µs→ms (asumsi)
    public var aTempExC: Double { Double(aTempEx) / 10 }    // IAT Ex ÷10
    // timerSpeed & speed: TANPA skala diketahui — tampil mentah (raw).
}

/// Frame TX jalur logger (spec bagian 7.1, 8.1, 11).
public enum LoggerFrames {
    /// `1505` REQ_LOG_SIZE — ECU membalas `9505;…` (satuan belum terdokumentasi).
    public static func requestSize() -> String {
        FrameCodec.buildLine(command: Opcodes.BulkCommand.REQ_LOG_SIZE)
    }

    /// `166F` REQ_LOG_DATA — ECU mengirim `#B3#` + kelipatan 28 byte + `*eE*`.
    public static func requestData() -> String {
        FrameCodec.buildLine(command: Opcodes.BulkCommand.REQ_LOG_DATA)
    }

    /// `1632` RESET_LOGGER — menghapus data logger di ECU (DESTRUKTIF).
    public static func reset() -> String {
        FrameCodec.buildLine(command: Opcodes.Read.RESET_LOGGER)
    }

    /// `150d;1` — ECU pindah ke 460800 (mode logger cepat; literal opcodes.json).
    public static func baudFast() -> String {
        FrameCodec.buildRawLine("150d;1")
    }

    /// `150d;0` — ECU kembali ke 57600 (baud normal).
    public static func baudNormal() -> String {
        FrameCodec.buildRawLine("150d;0")
    }
}

public enum LoggerParser {
    /// `GetLogSize()` = `Marshal.SizeOf(log_t)` = 28 byte per sampel.
    public static let recordSize = BulkSizes.log

    /// Parse balasan `9505;…` (SEND_LOG_SIZE) → perkiraan ukuran.
    ///
    /// Format satuan TIDAK terdokumentasi (byte? sampel?) — parse best-effort:
    /// token pertama setelah kode dicoba desimal dulu, lalu heksadesimal.
    /// Mengembalikan nil bila baris bukan `9505` / tidak ada angka valid.
    /// Kegagalan parse TIDAK menggagalkan baca — data tetap ditarik via `166F`.
    public static func parseSizeReply(_ line: String) -> Int? {
        let r = ReplyDispatch.parse(line)
        guard r.code == Opcodes.BulkReply.SEND_LOG_SIZE, r.parts.count >= 2 else { return nil }
        let token = r.parts[1].trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty else { return nil }
        if let v = Int(token, radix: 10) { return v }
        return Int(token, radix: 16)
    }

    /// Parse payload bulk `#B3#…*eE*` → daftar `log_t`.
    /// Mengembalikan nil bila ukuran bukan kelipatan 28 (payload korup).
    public static func parseRecords(_ payload: [UInt8]) -> [LogRecord]? {
        guard payload.count % recordSize == 0 else { return nil }
        var out: [LogRecord] = []
        out.reserveCapacity(payload.count / recordSize)
        var off = 0
        var idx = 0
        while off < payload.count {
            out.append(LogRecord(id: idx, bytes: payload, at: off))
            off += recordSize
            idx += 1
        }
        return out
    }
}

/// Export CSV data logger.
///
/// Baris pertama = komentar `#` berisi caveat skala (belum terverifikasi),
/// lalu header kolom (pasangan `*_raw` + nilai terukur), lalu satu baris
/// per sampel. Pemisah `,`, desimal `.` (locale POSIX — aman untuk Excel
/// maupun tool lain).
public enum LoggerCSV {
    public static let caveat =
        "Juken 5 Plus log export — skala field log_t belum terverifikasi di docs; "
        + "nilai terukur memakai asumsi setara A603 (EOT/MAP/IAT/ATempEx/AFR/TPS/VBat: /10, "
        + "PUMP/INJ/PW: /1000, RPM mentah); kolom *_raw = nilai mentah dari ECU."

    public static let header =
        "no,tps_idx,rpm_idx,"
        + "afr_raw,afr,etemp_raw,etemp_c,atemp_raw,atemp_c,"
        + "map_raw,map_kpa,vbat_raw,vbat_v,erpm,tps_raw,tps_pct,"
        + "ipump_raw,ipump_a,iinj_raw,iinj_a,pw_raw,pw_ms,"
        + "atemp_ex_raw,atemp_ex_c,timerspeed_raw,speed_raw"

    /// Susun isi file CSV (diakhiri newline).
    public static func build(records: [LogRecord]) -> String {
        var lines: [String] = []
        lines.reserveCapacity(records.count + 2)
        lines.append("# " + caveat)
        lines.append(header)
        for r in records { lines.append(row(r)) }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func row(_ r: LogRecord) -> String {
        let cells: [String] = [
            String(r.id + 1),
            String(r.tpsIdx),
            String(r.rpmIdx),
            String(r.afr), fmt(r.afrValue, 1),
            String(r.eTemp), fmt(r.eTempC, 1),
            String(r.aTemp), fmt(r.aTempC, 1),
            String(r.map), fmt(r.mapKPa, 1),
            String(r.vBat), fmt(r.vBatVolt, 2),
            String(r.eRpm),
            String(r.tps), fmt(r.tpsPercent, 1),
            String(r.iPull), fmt(r.pumpAmps, 3),
            String(r.iInj), fmt(r.injAmps, 3),
            String(r.pw), fmt(r.pwMs, 3),
            String(r.aTempEx), fmt(r.aTempExC, 1),
            String(r.timerSpeed),
            String(r.speed),
        ]
        return cells.joined(separator: ",")
    }

    /// Format angka CSV: `String(format:)` tanpa locale → desimal SELALU `.`
    /// (bukan pemisah locale sistem) — aman dibaca Excel maupun tool lain.
    private static func fmt(_ v: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", v)
    }
}
