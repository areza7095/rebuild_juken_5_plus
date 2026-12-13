import XCTest
@testable import JukenCore

/// Unit test Fase 2: parser peta `coreJ6_t`, parser `cal_t`, receiver bulk
/// berukuran tepat, dan frame tulis baris (docs bagian 4.3, 7.1, 10.2, 10.7).
final class MapTests: XCTestCase {

    // MARK: - Fixture coreJ6_t sintetis (10248 byte)

    /// Susun payload `coreJ6_t` dgn pola bernilai unik per tabel supaya
    /// offset/signedness salah langsung ketahuan.
    private func makeMapBytes() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: BulkSizes.map)
        for i in 0..<MapTable.cells {
            // FuelBase i16 @0 — sengaja pakai nilai negatif utk uji two's complement
            let fb = Int16(clamping: (i % 1400) - 700)
            d[EcuMap.offFuelBase + i * 2] = UInt8(bitPattern: Int8(truncatingIfNeeded: fb & 0xFF))
            d[EcuMap.offFuelBase + i * 2 + 1] = UInt8(UInt16(bitPattern: fb) >> 8)

            // InjTmg u16 @2562
            let ij = UInt16(60000 - i)
            d[EcuMap.offInjTmg + i * 2] = UInt8(ij & 0xFF)
            d[EcuMap.offInjTmg + i * 2 + 1] = UInt8(ij >> 8)

            // IgnTmg u16 @5124
            let ig = UInt16((i * 3) % 65536)
            d[EcuMap.offIgnTmg + i * 2] = UInt8(ig & 0xFF)
            d[EcuMap.offIgnTmg + i * 2 + 1] = UInt8(ig >> 8)

            // FuelCor1 i8 @7686 — rentang signed penuh
            d[EcuMap.offFuelCor1 + i] = UInt8(bitPattern: Int8(truncatingIfNeeded: (i % 251) - 125))

            // FuelCorTB1 i8 @8967
            d[EcuMap.offFuelCorTB1 + i] = UInt8(bitPattern: Int8(clamping: -(i % 100)))
        }
        return d
    }

    private func expectedTables() -> EcuMap {
        let fuelBase = (0..<MapTable.cells).map { Int16(clamping: ($0 % 1400) - 700) }.map(Int.init)
        let injTmg = (0..<MapTable.cells).map { 60000 - $0 }
        let ignTmg = (0..<MapTable.cells).map { ($0 * 3) % 65536 }
        let fuelCor1 = (0..<MapTable.cells).map { ($0 % 251) - 125 }
        let fuelCorTB1 = (0..<MapTable.cells).map { -($0 % 100) }
        return EcuMap(tables: [
            MapTable(id: .fuelBase, values: fuelBase),
            MapTable(id: .injTmg, values: injTmg),
            MapTable(id: .ignTmg, values: ignTmg),
            MapTable(id: .fuelCor1, values: fuelCor1),
            MapTable(id: .fuelCorTB1, values: fuelCorTB1),
        ])
    }

    // MARK: - Parse coreJ6_t

    func testParseMapSemuaTabelSesuaiLayout() throws {
        let map = try EcuMap.parse(makeMapBytes())
        let want = expectedTables()
        for id in MapTableId.allCases {
            XCTAssertEqual(map.table(id)?.values, want.table(id)?.values, "tabel \(id)")
        }
    }

    func testParseMapMenolakUkuranSalah() {
        XCTAssertThrowsError(try EcuMap.parse([UInt8](repeating: 0, count: 100))) { err in
            XCTAssertEqual(err as? MapError, .badSize(got: 100, expected: BulkSizes.map))
        }
    }

    func testSerializeRoundTripIdentikDenganPayloadAsli() throws {
        let bytes = makeMapBytes()
        let map = try EcuMap.parse(bytes)
        XCTAssertEqual(map.serialize(), bytes)
    }

    // MARK: - Sumbu RPM / TPS (bukti IL base_map_live)

    func testSumbuRPMDanTPS() {
        XCTAssertEqual(MapTable.rpmAt(0), 1000)
        XCTAssertEqual(MapTable.rpmAt(1), 1250)
        XCTAssertEqual(MapTable.rpmAt(60), 16000)
        XCTAssertEqual(MapTable.tpsAt(0), 0)
        XCTAssertEqual(MapTable.tpsAt(1), 5)
        XCTAssertEqual(MapTable.tpsAt(20), 100)
        XCTAssertEqual(MapTable.cells, 1281)
    }

    // MARK: - Format display (bukti IL GetMapNewPlus)

    func testFormatDisplayPerTabel() throws {
        let map = try EcuMap.parse(makeMapBytes())
        let fuelBase = try XCTUnwrap(map.table(.fuelBase))
        let ignTmg = try XCTUnwrap(map.table(.ignTmg))
        let fuelCor1 = try XCTUnwrap(map.table(.fuelCor1))

        XCTAssertEqual(fuelBase.format(1234), "1.23")   // /1000, 2 desimal, ms
        XCTAssertEqual(fuelBase.format(-500), "-0.50")
        XCTAssertEqual(ignTmg.format(155), "15.5")      // /10, 1 desimal
        XCTAssertEqual(fuelCor1.format(-12), "-12")     // mentah
        XCTAssertEqual(MapTableId.fuelBase.display, "Base Map (ms)")
        XCTAssertEqual(MapTableId.fuelCor1.display, "Fuel Correction")
    }

    func testNormalizedHeatmap() throws {
        let map = try EcuMap.parse(makeMapBytes())
        let t = try XCTUnwrap(map.table(.fuelCor1))
        XCTAssertEqual(t.normalized(t.min), 0, accuracy: 0.0001)
        XCTAssertEqual(t.normalized(t.max), 1, accuracy: 0.0001)

        let flat = MapTable(id: .fuelCor1, values: [Int](repeating: 7, count: MapTable.cells))
        XCTAssertEqual(flat.normalized(7), 0.5)  // min==max -> tengah
    }

    // MARK: - Diff baris (untuk tulis)

    func testChangedRowsHanyaBarisYangBerubah() throws {
        let orig = try EcuMap.parse(makeMapBytes())
        var edited = try EcuMap.parse(makeMapBytes())
        var fb = try XCTUnwrap(edited.table(.fuelBase))
        fb.set(0, 0, fb.at(0, 0) + 10)
        fb.set(20, 60, fb.at(20, 60) - 5)
        edited = EcuMap(tables: edited.tables.map { $0.id == .fuelBase ? fb : $0 })

        let rows = fb.changedRows(vs: try XCTUnwrap(orig.table(.fuelBase)))
        XCTAssertEqual(rows, [0, 20])

        let unchanged = try XCTUnwrap(orig.table(.ignTmg))
        XCTAssertEqual(unchanged.changedRows(vs: unchanged), [])
    }

    // MARK: - Parse cal_t (identitas ECU)

    private func makeCalBytes() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: CalParser.size)
        func putU16(_ off: Int, _ v: Int) {
            d[off] = UInt8(v & 0xFF)
            d[off + 1] = UInt8((v >> 8) & 0xFF)
        }
        func putAscii(_ off: Int, _ s: String) {
            for (i, b) in Array(s.utf8).enumerated() where i < CalParser.strLen {
                d[off + i] = b
            }
        }
        putU16(CalParser.offTpsLow, 100)
        putU16(CalParser.offTpsHigh, 4200)
        putU16(CalParser.offRpmLimit, 11000)
        putU16(CalParser.offRpmVva, 8500)
        putU16(CalParser.offMapNo, 2)
        putAscii(CalParser.offEcuName, "JUKEN5 PLUS")
        putAscii(CalParser.offEcuType, "PLUS-2024")
        putAscii(CalParser.offSoftVer, "1.0.13")
        return d
    }

    func testParseCalIdentitasDanLimiter() throws {
        let cal = try CalParser.parse(makeCalBytes())
        XCTAssertEqual(cal.ecuName, "JUKEN5 PLUS")
        XCTAssertEqual(cal.ecuType, "PLUS-2024")
        XCTAssertEqual(cal.softVer, "1.0.13")
        XCTAssertEqual(cal.rpmLimit, 11000)
        XCTAssertEqual(cal.rpmVva, 8500)
        XCTAssertEqual(cal.tpsLow, 100)
        XCTAssertEqual(cal.tpsHigh, 4200)
        XCTAssertEqual(cal.mapNo, 2)
        XCTAssertTrue(cal.rpmLimitValid)
    }

    func testParseCalMenolakUkuranSalah() {
        XCTAssertThrowsError(try CalParser.parse([UInt8](repeating: 0, count: 10))) { err in
            XCTAssertEqual(err as? MapError, .badSize(got: 10, expected: CalParser.size))
        }
    }

    func testAsciiBerhentiDiNULDanBuangNonCetak() {
        var d = [UInt8](repeating: 0, count: CalParser.size)
        let name: [UInt8] = Array("JUK".utf8) + [0x00, 0xFF, 0x01] + Array("EN5".utf8)
        for (i, b) in name.enumerated() { d[CalParser.offEcuName + i] = b }
        XCTAssertEqual(CalParser.ascii(d, CalParser.offEcuName), "JUK")  // berhenti di NUL
    }

    // MARK: - BulkReceiver (ukuran tepat)

    func testReceiverTungguMarkerLaluHitungTepatUkuran() {
        let rx = BulkReceiver()
        rx.begin(.cal)
        XCTAssertTrue(rx.active)

        // junk sebelum marker + marker terpotong antar chunk
        XCTAssertNil(rx.feed([0x01, 0x02, 0x23, 0x23]))          // "#"+'#' (2/4)
        XCTAssertEqual(rx.received, 0)                            // belum ketemu marker
        XCTAssertNil(rx.feed(Array("B1#".utf8)))                  // sisa marker -> ketemu

        let first = [UInt8](repeating: 0xAA, count: 500)
        XCTAssertNil(rx.feed(first))
        XCTAssertEqual(rx.received, 500)

        let rest = [UInt8](repeating: 0xBB, count: BulkSizes.cal - 500)
        let done = rx.feed(rest)
        XCTAssertEqual(done?.count, BulkSizes.cal)
        XCTAssertEqual(done?.first, 0xAA)
        XCTAssertEqual(done?.last, 0xBB)
        XCTAssertFalse(rx.active)
        XCTAssertNil(rx.feed([0xFF]))  // setelah selesai byte diabaikan (termasuk *eE*)
    }

    func testReceiverPayloadBermengandungPolaEndMarkerTetapUkurByte() {
        let rx = BulkReceiver()
        rx.begin(.map)
        _ = rx.feed(Array("#B2#".utf8))

        // Payload berisi pola "*eE*" di tengah — TIDAK boleh mengakhiri payload.
        var payload = [UInt8](repeating: 0x11, count: BulkSizes.map)
        let pat = Array("*eE*".utf8)
        for (i, b) in pat.enumerated() { payload[100 + i] = b }

        // chunk pertama memuat pola end-marker tapi masih kurang dari ukuran penuh
        XCTAssertNil(rx.feed(Array(payload.prefix(1000))))
        XCTAssertEqual(rx.received, 1000)
        // sisa byte -> selesai tepat di ukuran penuh, pola di tengah diabaikan
        let done = rx.feed(Array(payload.dropFirst(1000)))
        XCTAssertEqual(done?.count, BulkSizes.map)
        XCTAssertEqual(done.map { Array($0[100..<104]) }, pat)
    }

    func testReceiverBelumLengkapSaatKurangDariUkuran() {
        let rx = BulkReceiver()
        rx.begin(.map)
        _ = rx.feed(Array("#B2#".utf8))
        XCTAssertNil(rx.feed([UInt8](repeating: 0x11, count: BulkSizes.map - 1)))
        XCTAssertEqual(rx.received, BulkSizes.map - 1)
        let last = rx.feed([0x2A])  // byte terakhir kebetulan bagian dari "*eE*"
        XCTAssertEqual(last?.count, BulkSizes.map)
        XCTAssertFalse(rx.active)
    }

    func testReceiverCancelMembuangState() {
        let rx = BulkReceiver()
        rx.begin(.cal)
        _ = rx.feed(Array("#B1#".utf8))
        _ = rx.feed([UInt8](repeating: 1, count: 10))
        rx.cancel()
        XCTAssertFalse(rx.active)
        XCTAssertEqual(rx.expected, 0)
        XCTAssertNil(rx.feed([UInt8](repeating: 2, count: BulkSizes.cal)))
    }

    // MARK: - Frame tulis baris (WriteCommand)

    func testFrameTulisBarisFuelCor1PersisFormatBuktiIL() {
        let values = [Int](repeating: 7, count: MapTable.cols)
        let frame = MapRowFrames.writeRow(table: .fuelCor1, core: 3, row: 5, values: values)
        let expected = "2602;3;5;" + Array(repeating: "7", count: 61).joined(separator: ";") + "\r\n"
        XCTAssertEqual(frame, expected)
        XCTAssertEqual(frame?.split(separator: ";").count, 64)  // opcode + core + row + 61 nilai
    }

    func testFrameTulisBarisNegatifTanpaSpasi() {
        let values = [Int](repeating: -12, count: MapTable.cols)
        let frame = MapRowFrames.writeRow(table: .fuelCor1, core: 0, row: 20, values: values)
        XCTAssertEqual(frame?.hasPrefix("2602;0;20;-12;-12;"), true)
    }

    func testTabelTanpaOpcodeTulisMengembalikanNil() {
        let values = [Int](repeating: 1, count: MapTable.cols)
        XCTAssertNil(MapRowFrames.writeRow(table: .fuelCorTB1, core: 0, row: 0, values: values))
        // jumlah nilai salah -> nil
        XCTAssertNil(MapRowFrames.writeRow(table: .fuelBase, core: 0, row: 0, values: [1, 2, 3]))
    }

    func testOpcodePerTabelSesuaiEnumWrite() {
        XCTAssertEqual(MapTableId.fuelBase.saveOpcode, Opcodes.Write.SAVE_FUEL_BASE)   // 2601
        XCTAssertEqual(MapTableId.fuelCor1.saveOpcode, Opcodes.Write.SAVE_FUEL_COR1)   // 2602
        XCTAssertEqual(MapTableId.injTmg.saveOpcode, Opcodes.Write.SAVE_FUEL_INJT)     // 2603
        XCTAssertEqual(MapTableId.ignTmg.saveOpcode, Opcodes.Write.SAVE_IGN_ANGLE)     // 2605
        XCTAssertNil(MapTableId.fuelCorTB1.saveOpcode)
    }

    func testWriteDiffHanyaBarisBerubahDanTabelTertulis() throws {
        var original = try EcuMap.parse(makeMapBytes())
        var edited = try EcuMap.parse(makeMapBytes())

        // ubah 1 baris FuelBase + 1 baris FuelCor1 + 1 baris FuelCorTB1 (harus diabaikan)
        var fb = try XCTUnwrap(original.table(.fuelBase))
        fb.set(3, 10, fb.at(3, 10) + 100)
        original = EcuMap(tables: original.tables.map { $0.id == .fuelBase ? fb : $0 })
        edited = EcuMap(tables: edited.tables.map { $0.id == .fuelBase ? fb : $0 })
        var fc = try XCTUnwrap(edited.table(.fuelCor1))
        fc.set(7, 0, fc.at(7, 0) + 5)
        edited = EcuMap(tables: edited.tables.map { $0.id == .fuelCor1 ? fc : $0 })
        var tb = try XCTUnwrap(edited.table(.fuelCorTB1))
        tb.set(1, 1, 42)
        edited = EcuMap(tables: edited.tables.map { $0.id == .fuelCorTB1 ? tb : $0 })

        let diff = MapRowFrames.writeDiff(original: original, edited: edited, core: 2)
        XCTAssertEqual(diff.count, 1)
        XCTAssertEqual(diff[0].0, .fuelCor1)
        XCTAssertEqual(diff[0].1, 7)
        XCTAssertEqual(diff[0].2.hasPrefix("2602;2;7;"), true)
        // FuelBase: baris 3 berubah di KEDUA sisi (sama) -> tidak ikut
        XCTAssertEqual(diff.contains { $0.0 == .fuelBase }, false)
        // FuelCorTB1: berubah tapi tanpa opcode tulis -> diabaikan
        XCTAssertEqual(diff.contains { $0.0 == .fuelCorTB1 }, false)
        XCTAssertEqual(MapRowFrames.changedRowCount(original: original, edited: edited), 1)
    }

    // MARK: - Integrasi: payload cal + CRC ECU (alur 1500 -> 9500 -> verifikasi)

    func testAlurCrcCalDariPayloadSampaiVerifikasi() throws {
        let calBytes = makeCalBytes()
        let localCrc = UInt32(bitPattern: Crc32Stm32.compute(calBytes))
        let line = String(format: "9500;%08X;%08X", localCrc, 0xDEADBEEF)

        let reply = try XCTUnwrap(BulkParser.parseCrcReply(line))
        XCTAssertEqual(reply.calCRC, localCrc)
        XCTAssertTrue(BulkParser.verify(payload: calBytes, expected: reply.calCRC))
        XCTAssertFalse(BulkParser.verify(payload: makeMapBytes(), expected: reply.calCRC))
    }
}
