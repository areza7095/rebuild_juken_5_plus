import XCTest
@testable import JukenCore

/// Unit test Fase 3: katalog field parameter (4 struct dalam cal_t),
/// parser nilai, frame tulis `36xx;value`, dan verifikasi diff pasca-tulis.
/// Sumber layout: docs/opcodes.json `structs.*` (ecu_pt@578, appl_t@898,
/// Bike_ft@962, engine_pt@992 — little-endian).
final class ParamTests: XCTestCase {

    // MARK: - Fixture cal_t sintetis (1012 byte)

    /// Nilai unik per offset supaya offset/salah-baca langsung ketahuan.
    private func testValue(at: Int, kind: ParamKind) -> Int {
        switch kind {
        case .u8:  return at % 256
        case .u16: return 1000 + at          // 1000...2011 — muat di u16
        case .i16: return -(at + 1)          // negatif — uji two's complement
        }
    }

    private func writeValue(_ v: Int, at: Int, kind: ParamKind, into d: inout [UInt8]) {
        switch kind {
        case .u8:
            d[at] = UInt8(truncatingIfNeeded: v)
        case .u16:
            d[at] = UInt8(truncatingIfNeeded: v & 0xFF)
            d[at + 1] = UInt8(truncatingIfNeeded: (v >> 8) & 0xFF)
        case .i16:
            let u = UInt16(bitPattern: Int16(truncatingIfNeeded: v))
            d[at] = UInt8(u & 0xFF)
            d[at + 1] = UInt8(u >> 8)
        }
    }

    /// cal_t 1012 byte; setiap field katalog diisi nilai unik sesuai tipenya.
    private func makeCalBytes() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: CalParser.size)
        for f in ParamCatalog.fields {
            writeValue(testValue(at: f.absOffset, kind: f.kind),
                       at: f.absOffset, kind: f.kind, into: &d)
        }
        return d
    }

    // MARK: - Katalog

    func testCatalogCountPerStruct() {
        XCTAssertEqual(ParamCatalog.fields.count, 124)
        XCTAssertEqual(ParamCatalog.fields(in: .ecuPt).count, 54)
        XCTAssertEqual(ParamCatalog.fields(in: .applT).count, 27)
        XCTAssertEqual(ParamCatalog.fields(in: .bikeFt).count, 29)
        XCTAssertEqual(ParamCatalog.fields(in: .enginePt).count, 14)
    }

    func testNoReserveFields() {
        for f in ParamCatalog.fields {
            XCTAssertFalse(f.name.hasPrefix("Reserve"), f.name)
            XCTAssertFalse(f.name.hasPrefix("AppResv"), f.name)
        }
    }

    func testFieldIdsUnique() {
        let ids = ParamCatalog.fields.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testAllOffsetsInsideStructAndCal() {
        for f in ParamCatalog.fields {
            XCTAssertGreaterThanOrEqual(f.offset, 0, f.id)
            XCTAssertLessThanOrEqual(f.offset + f.kind.byteWidth, f.group.size, f.id)
            XCTAssertLessThanOrEqual(f.absOffset + f.kind.byteWidth, CalParser.size, f.id)
        }
    }

    /// Konsistensi dgn offset yang sudah dipakai CalParser (sumber sama).
    func testCatalogMatchesCalParserOffsets() {
        XCTAssertEqual(ParamCatalog.field(id: "ecu_pt.TpsLow")?.absOffset, CalParser.offTpsLow)
        XCTAssertEqual(ParamCatalog.field(id: "ecu_pt.TpsHigh")?.absOffset, CalParser.offTpsHigh)
        XCTAssertEqual(ParamCatalog.field(id: "ecu_pt.RpmLimit")?.absOffset, CalParser.offRpmLimit)
        XCTAssertEqual(ParamCatalog.field(id: "ecu_pt.RpmVVA")?.absOffset, CalParser.offRpmVva)
        XCTAssertEqual(ParamCatalog.field(id: "ecu_pt.MapNo")?.absOffset, CalParser.offMapNo)
        // base struct vs docs/opcodes.json structs.cal_t
        XCTAssertEqual(ParamStruct.ecuPt.base, 578)
        XCTAssertEqual(ParamStruct.applT.base, 898)
        XCTAssertEqual(ParamStruct.bikeFt.base, 962)
        XCTAssertEqual(ParamStruct.enginePt.base, 992)
    }

    // MARK: - Field editable (10)

    func testEditableSetIsExactlyTen() {
        let editable = ParamCatalog.editable
        XCTAssertEqual(editable.count, 10)
        for f in editable {
            XCTAssertNotNil(f.opcode, f.id)
            XCTAssertNotNil(f.range, f.id)
            XCTAssertEqual(f.group, .ecuPt, f.id)  // smua di ecu_pt
        }
    }

    func testEditableOpcodeMapping() {
        let expect: [String: Int] = [
            "ecu_pt.TpsLow":         Opcodes.Write.SAVE_TPS_INITIAL,
            "ecu_pt.TpsHigh":        Opcodes.Write.SAVE_TPS_WOT,
            "ecu_pt.RpmLimit":       Opcodes.Write.SAVE_LIMITER,
            "ecu_pt.RpmVVA":         Opcodes.Write.SAVE_VVA,
            "ecu_pt.FanTemp_Set":    Opcodes.Write.SAVE_FAN_TEMP,
            "ecu_pt.RpmIdle_Set":    Opcodes.Write.SAVE_RPM_IDLE,
            "ecu_pt.Rpm_ShiftLight": Opcodes.Write.SAVE_SHIFT_LIGHT,
            "ecu_pt.WarmUp":         Opcodes.Write.SAVE_WARM_UP,
            "ecu_pt.FuelStart":      Opcodes.Write.SAVE_FUEL_START,
            "ecu_pt.Dwell":          Opcodes.Write.SAVE_DWELL,
        ]
        XCTAssertEqual(expect.count, ParamCatalog.editable.count)
        for (id, opcode) in expect {
            XCTAssertEqual(ParamCatalog.field(id: id)?.opcode, opcode, id)
        }
    }

    func testEditableRangesSane() {
        let limiter = ParamCatalog.field(id: "ecu_pt.RpmLimit")!
        XCTAssertEqual(limiter.range, 1000...20000)
        let fan = ParamCatalog.field(id: "ecu_pt.FanTemp_Set")!
        XCTAssertEqual(fan.range, 40...150)
        for f in ParamCatalog.editable {
            guard let r = f.range else { XCTFail(f.id); continue }
            XCTAssertLessThan(r.lowerBound, r.upperBound, f.id)
        }
    }

    // MARK: - Parser

    func testReadAllReturnsEveryCatalogField() {
        let values = ParamParser.readAll(makeCalBytes())
        XCTAssertEqual(values.count, ParamCatalog.fields.count)
    }

    func testParseValuePerKind() {
        let d = makeCalBytes()
        // u16 besar — offset 582 (RpmLimit) dgn nilai unik
        let rpmLimit = ParamCatalog.field(id: "ecu_pt.RpmLimit")!
        XCTAssertEqual(ParamParser.value(d, rpmLimit), 1000 + 582)
        // i16 negatif — WarmUp @614 (578+36) harus terbaca minus
        let warmUp = ParamCatalog.field(id: "ecu_pt.WarmUp")!
        XCTAssertEqual(warmUp.kind, .i16)
        XCTAssertEqual(ParamParser.value(d, warmUp), -(warmUp.absOffset + 1))
        // u8 — Cylinder @963 (Bike_ft+1)
        let cyl = ParamCatalog.field(id: "Bike_ft.Cylinder")!
        XCTAssertEqual(cyl.kind, .u8)
        XCTAssertEqual(ParamParser.value(d, cyl), 963 % 256)
    }

    func testParseEveryFieldRoundTrip() {
        let d = makeCalBytes()
        for f in ParamCatalog.fields {
            XCTAssertEqual(
                ParamParser.value(d, f), testValue(at: f.absOffset, kind: f.kind),
                "salah baca \(f.id) @\(f.absOffset)"
            )
        }
    }

    func testValueNilWhenPayloadTooShort() {
        let short = [UInt8](repeating: 0, count: 580)  // < 582 (RpmLimit)
        let rpmLimit = ParamCatalog.field(id: "ecu_pt.RpmLimit")!  // @582
        XCTAssertNil(ParamParser.value(short, rpmLimit))
        let engine = ParamCatalog.field(id: "engine_pt.DeltaTps")! // @1010
        XCTAssertNil(ParamParser.value(short, engine))
        XCTAssertNil(ParamParser.value([UInt8](repeating: 0, count: 100), engine))
    }

    // MARK: - Frame tulis

    func testWriteFrameFormat() {
        let limiter = ParamCatalog.field(id: "ecu_pt.RpmLimit")!
        XCTAssertEqual(ParamWriteFrames.frame(limiter, value: 12000), "3605;12000\r\n")
        let tpsLow = ParamCatalog.field(id: "ecu_pt.TpsLow")!
        XCTAssertEqual(ParamWriteFrames.frame(tpsLow, value: 150), "3612;150\r\n")
        let fan = ParamCatalog.field(id: "ecu_pt.FanTemp_Set")!
        XCTAssertEqual(ParamWriteFrames.frame(fan, value: 95), "361A;95\r\n")
    }

    func testWriteFrameClampsToRange() {
        let limiter = ParamCatalog.field(id: "ecu_pt.RpmLimit")!
        XCTAssertEqual(ParamWriteFrames.frame(limiter, value: 99999), "3605;20000\r\n")
        XCTAssertEqual(ParamWriteFrames.frame(limiter, value: 10), "3605;1000\r\n")
    }

    func testWriteFrameNilForReadonlyField() {
        let mapNo = ParamCatalog.field(id: "ecu_pt.MapNo")!
        XCTAssertNil(mapNo.opcode)
        XCTAssertNil(ParamWriteFrames.frame(mapNo, value: 1))
    }

    func testAllEditableProduceFrames() {
        for f in ParamCatalog.editable {
            guard let r = f.range else { XCTFail(f.id); continue }
            let line = ParamWriteFrames.frame(f, value: r.lowerBound)
            XCTAssertNotNil(line, f.id)
            // hex opcode uppercase tanpa padding + ';' + nilai desimal + CRLF
            let hex = String(f.opcode!, radix: 16, uppercase: true)
            XCTAssertEqual(line, "\(hex);\(r.lowerBound)\r\n", f.id)
        }
    }

    // MARK: - Verifikasi pasca-tulis

    func testVerifierDiffOkAndMismatch() {
        let before: [String: Int] = [
            "ecu_pt.RpmLimit": 12000, "ecu_pt.RpmVVA": 7300, "ecu_pt.TpsLow": 300,
        ]
        let edits: [String: Int] = [
            "ecu_pt.RpmLimit": 13000, "ecu_pt.RpmVVA": 8000,
        ]
        // RpmLimit tersimpan di ECU; RpmVVA tidak (ECU mengembalikan 7300).
        let after: [String: Int] = [
            "ecu_pt.RpmLimit": 13000, "ecu_pt.RpmVVA": 7300, "ecu_pt.TpsLow": 300,
        ]
        let diffs = ParamVerifier.diff(before: before, edits: edits, after: after)
        XCTAssertEqual(diffs.count, 2)

        let ok = diffs.first { $0.id == "ecu_pt.RpmLimit" }!
        XCTAssertTrue(ok.isOk)
        XCTAssertEqual(ok.oldValue, 12000)
        XCTAssertEqual(ok.expected, 13000)
        XCTAssertEqual(ok.actual, 13000)

        let bad = diffs.first { $0.id == "ecu_pt.RpmVVA" }!
        XCTAssertFalse(bad.isOk)
        XCTAssertEqual(bad.actual, 7300)
    }

    func testVerifierSkipsUnknownIds() {
        let diffs = ParamVerifier.diff(
            before: [:],
            edits: ["ecu_tidak_ada.X": 1],
            after: ["ecu_tidak_ada.X": 1]
        )
        XCTAssertTrue(diffs.isEmpty)
    }

    // MARK: - Struct metadata

    func testStructSizesMatchDocs() {
        XCTAssertEqual(ParamStruct.ecuPt.size, 256)
        XCTAssertEqual(ParamStruct.applT.size, 64)
        XCTAssertEqual(ParamStruct.bikeFt.size, 29)
        XCTAssertEqual(ParamStruct.enginePt.size, 20)
        // rentang struct tidak tumpang tindih & berurutan di cal_t
        let sorted = ParamStruct.allCases.sorted { $0.base < $1.base }
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            XCTAssertLessThanOrEqual(a.base + a.size, b.base, "\(a) vs \(b)")
        }
    }

    func testUnitsAndLabelsNotEmpty() {
        for f in ParamCatalog.fields {
            XCTAssertFalse(f.label.isEmpty, f.id)
        }
        XCTAssertEqual(ParamCatalog.field(id: "ecu_pt.RpmLimit")?.unit, "rpm")
        XCTAssertEqual(ParamCatalog.field(id: "ecu_pt.FanTemp_Set")?.unit, "°C")
        XCTAssertEqual(ParamCatalog.field(id: "Bike_ft.Cylinder")?.unit, "")
    }
}
