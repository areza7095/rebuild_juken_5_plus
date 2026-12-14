import XCTest
@testable import JukenCore

/// Unit test bulk transfer + antrian perintah (spec bagian 5.1, 6.4, 7).
final class BulkTests: XCTestCase {

    // MARK: - Ukuran payload (GetCalSize/GetMapSize/GetLogSize)

    func testUkuranPayloadBulkSesuaiSpesifikasi() {
        XCTAssertEqual(BulkSizes.cal, 1012)
        XCTAssertEqual(BulkSizes.map, 10248)
        XCTAssertEqual(BulkSizes.log, 28)
    }

    // MARK: - Parse balasan CRC 9500

    func testParseCrcReplyTigaToken() {
        let r = try? XCTUnwrap(BulkParser.parseCrcReply("9500;5A3F;9BC1"))
        XCTAssertEqual(r?.calCRC, 0x5A3F)
        XCTAssertEqual(r?.mapCRC, 0x9BC1)
    }

    func testParseCrcReplyHurufKecilTetapValid() {
        let r = BulkParser.parseCrcReply("9500;5a3f;9bc1")
        XCTAssertEqual(r?.calCRC, 0x5A3F)
    }

    func testParseCrcReplyDuaTokenLogPathMengembalikanNil() {
        // 2 token = jalur CRC log (SetText IL_00C2-IL_03F8) — bukan pasangan cal/map.
        XCTAssertNil(BulkParser.parseCrcReply("9500;5A3F"))
    }

    func testParseCrcReplyBukanFrame9500MengembalikanNil() {
        XCTAssertNil(BulkParser.parseCrcReply("1B01"))
    }

    // MARK: - Verifikasi CRC

    func testVerifyCocokDenganHitunganLokal() {
        let payload = Array("JUKEN5P-map-bytes".utf8)
        let expected = UInt32(bitPattern: Crc32Stm32.compute(payload))
        XCTAssertTrue(BulkParser.verify(payload: payload, expected: expected))
        XCTAssertFalse(BulkParser.verify(payload: payload, expected: expected &+ 1))
    }

    // MARK: - BulkAssembler

    private func calPayload(_ n: Int = 16) -> [UInt8] {
        (0..<n).map { UInt8($0 & 0xFF) }
    }

    func testAssemblerSatuFeedLengkap() {
        let a = BulkAssembler()
        var bytes = Array("#B1#".utf8) + calPayload() + Array("*eE*".utf8)
        let out = a.feed(bytes)
        XCTAssertEqual(out.count, 1)
        guard case .complete(let kind, let payload)? = out.first else { return XCTFail("bukan complete") }
        XCTAssertEqual(kind, .cal)
        XCTAssertEqual(payload, calPayload())
        bytes.removeAll()
        XCTAssertFalse(a.isCollecting)
    }

    func testAssemblerMarkerBeginTerpotongAntarFeed() {
        let a = BulkAssembler()
        XCTAssertEqual(a.feed(Array("#B".utf8)), [])
        XCTAssertTrue(a.isCollecting == false) // belum cocok penuh
        let out = a.feed(Array("2#".utf8) + calPayload(4) + Array("*eE*".utf8))
        XCTAssertEqual(out.count, 1)
        guard case .complete(let kind, let payload)? = out.first else { return XCTFail("bukan complete") }
        XCTAssertEqual(kind, .map)
        XCTAssertEqual(payload, calPayload(4))
    }

    func testAssemblerMarkerEndTerpotongAntarFeed() {
        let a = BulkAssembler()
        // payload log harus kelipatan 28 (aturan alignment end marker)
        let logPayload = [UInt8](repeating: 0x4C, count: 28)  // 'L'
        _ = a.feed(Array("#B3#".utf8) + logPayload + Array("*e".utf8))
        XCTAssertTrue(a.isCollecting)
        let out = a.feed(Array("E*".utf8))
        XCTAssertEqual(out.count, 1)
        guard case .complete(let kind, let payload)? = out.first else { return XCTFail("bukan complete") }
        XCTAssertEqual(kind, .log)
        XCTAssertEqual(payload, logPayload)
    }

    func testAssemblerAbaikanByteDiLuarSesiBulk() {
        let a = BulkAssembler()
        let out = a.feed(Array("1B01\r\nA603;1;2\r\n".utf8))
        XCTAssertTrue(out.isEmpty)
        XCTAssertFalse(a.isCollecting)
    }

    func testAssemblerDuaPayloadBackToBack() {
        let a = BulkAssembler()
        let bytes = Array("#B1#".utf8) + calPayload(2) + Array("*eE*".utf8)
            + Array("#B2#".utf8) + calPayload(3) + Array("*eE*".utf8)
        let out = a.feed(bytes)
        XCTAssertEqual(out.count, 2)
        guard case .complete(let k1, let p1)? = out.first else { return XCTFail() }
        guard case .complete(let k2, let p2)? = out.last else { return XCTFail() }
        XCTAssertEqual(k1, .cal)
        XCTAssertEqual(k2, .map)
        XCTAssertEqual(p1.count, 2)
        XCTAssertEqual(p2.count, 3)
    }

    func testAssemblerReset() {
        let a = BulkAssembler()
        _ = a.feed(Array("#B1#".utf8) + calPayload(4))
        XCTAssertTrue(a.isCollecting)
        a.reset()
        XCTAssertFalse(a.isCollecting)
        XCTAssertEqual(a.received, 0)
    }

    // MARK: - CommandQueue (korelasi + retry)

    func testQueueKirimDanCocokBalasan() {
        let q = CommandQueue()
        q.enqueue(command: 0x1601)
        guard let e = q.nextToSend() else { return XCTFail("harus ada perintah") }
        XCTAssertEqual(e.command, 0x1601)
        XCTAssertEqual(q.commandOut, 0x1601)

        XCTAssertFalse(q.onReply(0x9602)) // balasan salah -> belum selesai
        XCTAssertEqual(q.commandOut, 0x1601)
        XCTAssertTrue(q.onReply(0x9601))  // 1601 -> 9601
        XCTAssertEqual(q.commandOut, 0)
        XCTAssertTrue(q.isEmpty)
    }

    func testQueueTanpaKorelasiTidakDicocokkan() {
        let q = CommandQueue()
        q.enqueue(command: 0x1B00) // ping tidak punya pasangan di tabel
        _ = q.nextToSend()
        XCTAssertFalse(q.onReply(0x1B01))
        // current masih terkunci (belum ada balasan cocok) -> tidak ada perintah baru
        XCTAssertNil(q.nextToSend())
    }

    func testQueueRetrySampaiHabisLaluDrop() {
        let q = CommandQueue(maxRetry: 3)
        q.enqueue(command: 0x1602, param: "0;5")
        _ = q.nextToSend()

        XCTAssertEqual(q.onPollTimeout(), .retry(CommandQueue.Entry(command: 0x1602, param: "0;5"), remaining: 2))
        XCTAssertEqual(q.onPollTimeout(), .retry(CommandQueue.Entry(command: 0x1602, param: "0;5"), remaining: 1))
        let last = q.onPollTimeout()
        guard case .dropped(let e, let reason)? = Optional(last) else { return XCTFail("harus dropped") }
        XCTAssertEqual(e.command, 0x1602)
        XCTAssertTrue(reason.contains("BulkCommandTimeout"))
        XCTAssertEqual(q.commandOut, 0)
        XCTAssertTrue(q.isEmpty)
    }

    func testQueueAntrianBerprioritasFIFO() {
        let q = CommandQueue()
        q.enqueue(command: 0x1601)
        q.enqueue(command: 0x1605)
        XCTAssertEqual(q.pendingCount, 2)
        XCTAssertEqual(q.nextToSend()?.command, 0x1601)
        _ = q.onReply(0x9601)
        XCTAssertEqual(q.nextToSend()?.command, 0x1605)
    }

    func testQueueResetMengosongkanSemua() {
        let q = CommandQueue()
        q.enqueue(command: 0x1601)
        _ = q.nextToSend()
        q.reset()
        XCTAssertTrue(q.isEmpty)
        XCTAssertEqual(q.commandOut, 0)
        XCTAssertNil(q.nextToSend())
    }
}
