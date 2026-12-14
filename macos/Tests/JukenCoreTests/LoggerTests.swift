import XCTest
@testable import JukenCore

/// Unit test Fase 4 — data logger: parser `log_t` 28 byte, balasan `9505`,
/// frame TX logger, aturan alignment end marker log, dan export CSV.
final class LoggerTests: XCTestCase {

    // MARK: - Payload contoh

    /// Susun 28 byte `log_t` little-endian dari nilai per field.
    private func recordBytes(
        tpsIdx: Int = 3,
        rpmIdx: Int = 7,
        afr: Int = 125,
        eTemp: Int = 852,
        aTemp: Int = 345,
        map: Int = 1013,
        vBat: Int = 126,
        eRpm: Int = 3450,
        tps: Int = 125,
        iPull: Int = 1520,
        iInj: Int = 890,
        pw: Int = 3500,
        aTempEx: Int = 410,
        timerSpeed: Int = 55,
        speed: Int = 78
    ) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 28)
        b[0] = UInt8(tpsIdx)
        b[1] = UInt8(rpmIdx)
        func put(_ v: Int, _ off: Int) {
            b[off] = UInt8(v & 0xFF)
            b[off + 1] = UInt8((v >> 8) & 0xFF)
        }
        put(afr, 2)
        put(eTemp, 4)
        put(aTemp, 6)
        put(map, 8)
        put(vBat, 10)
        put(eRpm, 12)
        put(tps, 14)
        put(iPull, 16)
        put(iInj, 18)
        put(pw, 20)
        put(aTempEx, 22)
        put(timerSpeed, 24)
        put(speed, 26)
        return b
    }

    // MARK: - Ukuran & parse log_t

    func testUkuranRecordLog28Byte() {
        XCTAssertEqual(LoggerParser.recordSize, 28)
        XCTAssertEqual(LoggerParser.recordSize, BulkSizes.log)
    }

    func testParseSatuRecordSemuaFieldLittleEndian() throws {
        let payload = recordBytes()
        let records = try XCTUnwrap(LoggerParser.parseRecords(payload))
        XCTAssertEqual(records.count, 1)
        let r = records[0]
        XCTAssertEqual(r.id, 0)
        XCTAssertEqual(r.tpsIdx, 3)
        XCTAssertEqual(r.rpmIdx, 7)
        XCTAssertEqual(r.afr, 125)
        XCTAssertEqual(r.eTemp, 852)
        XCTAssertEqual(r.aTemp, 345)
        XCTAssertEqual(r.map, 1013)
        XCTAssertEqual(r.vBat, 126)
        XCTAssertEqual(r.eRpm, 3450)
        XCTAssertEqual(r.tps, 125)
        XCTAssertEqual(r.iPull, 1520)
        XCTAssertEqual(r.iInj, 890)
        XCTAssertEqual(r.pw, 3500)
        XCTAssertEqual(r.aTempEx, 410)
        XCTAssertEqual(r.timerSpeed, 55)
        XCTAssertEqual(r.speed, 78)
    }

    func testParseMultiRecordUrutPerSampel() throws {
        let p1 = recordBytes(tpsIdx: 0, rpmIdx: 0, eRpm: 1000)
        let p2 = recordBytes(tpsIdx: 1, rpmIdx: 2, eRpm: 2000)
        let p3 = recordBytes(tpsIdx: 2, rpmIdx: 4, eRpm: 3000)
        let records = try XCTUnwrap(LoggerParser.parseRecords(p1 + p2 + p3))
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records.map(\.id), [0, 1, 2])
        XCTAssertEqual(records.map(\.tpsIdx), [0, 1, 2])
        XCTAssertEqual(records.map(\.eRpm), [1000, 2000, 3000])
    }

    func testParsePayloadBukanKelipatan28MengembalikanNil() {
        XCTAssertNil(LoggerParser.parseRecords([UInt8](repeating: 1, count: 27)))
        XCTAssertNil(LoggerParser.parseRecords([UInt8](repeating: 1, count: 30)))
        XCTAssertNil(LoggerParser.parseRecords([UInt8](repeating: 1, count: 1)))
    }

    func testParsePayloadKosongMengembalikanArrayKosong() {
        // `#B3#*eE*` (logger kosong) = kelipatan 28 -> valid, 0 sampel.
        XCTAssertEqual(LoggerParser.parseRecords([])?.count, 0)
    }

    func testAksesurSkalaAsumsiA603() {
        let r = LogRecord(id: 0, bytes: recordBytes(), at: 0)
        XCTAssertEqual(r.afrValue, 12.5, accuracy: 0.001)
        XCTAssertEqual(r.eTempC, 85.2, accuracy: 0.001)
        XCTAssertEqual(r.aTempC, 34.5, accuracy: 0.001)
        XCTAssertEqual(r.mapKPa, 101.3, accuracy: 0.001)
        XCTAssertEqual(r.vBatVolt, 12.6, accuracy: 0.001)
        XCTAssertEqual(r.rpmValue, 3450, accuracy: 0.001)
        XCTAssertEqual(r.tpsPercent, 12.5, accuracy: 0.001)
        XCTAssertEqual(r.pumpAmps, 1.520, accuracy: 0.001)
        XCTAssertEqual(r.injAmps, 0.890, accuracy: 0.001)
        XCTAssertEqual(r.pwMs, 3.5, accuracy: 0.001)
        XCTAssertEqual(r.aTempExC, 41.0, accuracy: 0.001)
        // timerSpeed & speed tanpa skala -> tetap mentah
        XCTAssertEqual(r.timerSpeed, 55)
        XCTAssertEqual(r.speed, 78)
    }

    // MARK: - Balasan ukuran 9505

    func testParseSizeReplyDesimal() {
        XCTAssertEqual(LoggerParser.parseSizeReply("9505;2800"), 2800)
        XCTAssertEqual(LoggerParser.parseSizeReply("9505;0"), 0)
    }

    func testParseSizeReplyHeksFallback() {
        // token bukan desimal valid -> coba heksadesimal (aturan best-effort)
        XCTAssertEqual(LoggerParser.parseSizeReply("9505;AF0"), 0xAF0)
        XCTAssertEqual(LoggerParser.parseSizeReply("9505;af0"), 0xAF0)
    }

    func testParseSizeReplyTanpaPayloadAtauBukan9505Nil() {
        XCTAssertNil(LoggerParser.parseSizeReply("9505"))
        XCTAssertNil(LoggerParser.parseSizeReply("9505;"))
        XCTAssertNil(LoggerParser.parseSizeReply("9500;5A3F;9BC1"))
        XCTAssertNil(LoggerParser.parseSizeReply("A603;12;12.6;0;3450;852;12.5;1013;345;1520;890"))
    }

    // MARK: - Frame TX logger

    func testFrameLoggerSesuaiSpesifikasi() {
        XCTAssertEqual(LoggerFrames.requestSize(), "1505\r\n")
        XCTAssertEqual(LoggerFrames.requestData(), "166F\r\n")
        XCTAssertEqual(LoggerFrames.reset(), "1632\r\n")
        // literal baud dari opcodes.json (huruf kecil "d" — persis dokumentasi)
        XCTAssertEqual(LoggerFrames.baudFast(), "150d;1\r\n")
        XCTAssertEqual(LoggerFrames.baudNormal(), "150d;0\r\n")
    }

    // MARK: - Aturan alignment end marker (BulkAssembler .log)

    func testAssemblerLogTolakEndMarkerTakSejajar() {
        let a = BulkAssembler()
        // pola *eE* di offset 12 (12 bukan kelipatan 28) -> DITOLAK,
        // payload asli 28 byte tetap utuh sampai end marker sejajar.
        var payload = [UInt8](repeating: 0x41, count: 28)
        payload.replaceSubrange(12..<16, with: Array("*eE*".utf8))
        let out = a.feed(Array("#B3#".utf8) + payload + Array("*eE*".utf8))
        XCTAssertEqual(out.count, 1)
        guard case .complete(let kind, let p)? = out.first else { return XCTFail("bukan complete") }
        XCTAssertEqual(kind, .log)
        XCTAssertEqual(p, payload)  // 28 byte penuh, pola *eE* di dalam tetap data
    }

    func testAssemblerLogTolakEndMarkerDiAkhirTakKelipatan28() {
        let a = BulkAssembler()
        // 26 byte lalu *eE* (26 bukan kelipatan 28) -> DITOLAK; 4 byte pola
        // tetap menetap di buffer sbg data (total 30).
        let out = a.feed(Array("#B3#".utf8) + [UInt8](repeating: 0x42, count: 26) + Array("*eE*".utf8))
        XCTAssertTrue(out.isEmpty)
        XCTAssertTrue(a.isCollecting)
        // +26 byte lagi lalu *eE* sejajar: total payload 56 (2 record) -> selesai
        let out2 = a.feed([UInt8](repeating: 0x43, count: 26) + Array("*eE*".utf8))
        XCTAssertEqual(out2.count, 1)
        guard case .complete(_, let p)? = out2.first else { return XCTFail("bukan complete") }
        XCTAssertEqual(p.count, 56)
    }

    func testAssemblerCalTidakTerpengaruhAturanAlignment() {
        // cal/map tetap bebas ukuran (ditangani BulkReceiver utk baca biasa)
        let a = BulkAssembler()
        let out = a.feed(Array("#B1#".utf8) + [UInt8](repeating: 7, count: 16) + Array("*eE*".utf8))
        XCTAssertEqual(out.count, 1)
        guard case .complete(let kind, let p)? = out.first else { return XCTFail("bukan complete") }
        XCTAssertEqual(kind, .cal)
        XCTAssertEqual(p.count, 16)
    }

    // MARK: - Export CSV

    func testCsvBarisPertamaCaveatDanHeader() {
        let csv = LoggerCSV.build(records: [LogRecord(id: 0, bytes: recordBytes(), at: 0)])
        let lines = csv.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertTrue(lines[0].hasPrefix("# "))
        XCTAssertTrue(lines[0].contains("belum terverifikasi"))
        XCTAssertEqual(lines[1], LoggerCSV.header)
        // header: 26 kolom (pasangan raw + terukur)
        XCTAssertEqual(LoggerCSV.header.split(separator: ",").count, 26)
        XCTAssertTrue(csv.hasSuffix("\n"))
    }

    func testCsvIsiBarisSampel() {
        let records = [
            LogRecord(id: 0, bytes: recordBytes(), at: 0),
            LogRecord(id: 1, bytes: recordBytes(tpsIdx: 9, eRpm: 8000), at: 0),
        ]
        let csv = LoggerCSV.build(records: records)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 4)  // caveat + header + 2 sampel

        let cells = lines[2].split(separator: ",").map(String.init)
        XCTAssertEqual(cells.count, 26)
        XCTAssertEqual(cells[0], "1")      // no (1-based)
        XCTAssertEqual(cells[1], "3")      // tps_idx
        XCTAssertEqual(cells[3], "125")    // afr_raw
        XCTAssertEqual(cells[4], "12.5")   // afr (desimal '.')
        XCTAssertEqual(cells[12], "12.60") // vbat_v (%.2f)
        XCTAssertEqual(cells[17], "1.520") // ipump_a (%.3f)
        XCTAssertEqual(cells[25], "78")    // speed_raw

        let cells2 = lines[3].split(separator: ",").map(String.init)
        XCTAssertEqual(cells2[0], "2")
        XCTAssertEqual(cells2[1], "9")
        XCTAssertEqual(cells2[13], "8000") // erpm
    }

    func testCsvLocalePosixDesimalTitik() {
        // angka desimal WAJIB memakai '.' (bukan koma locale sistem)
        let csv = LoggerCSV.build(records: [LogRecord(id: 0, bytes: recordBytes(), at: 0)])
        XCTAssertTrue(csv.contains(",12.5,"))
        XCTAssertFalse(csv.contains(",12,5,"))
    }
}
