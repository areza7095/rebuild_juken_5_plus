import Foundation

/// Pengumpul payload bulk RX dengan penghitungan byte TEPAT.
///
/// Aturan (spec bagian 7.1; bukti IL `CommManagement.ProcessBulkReceiveMessage`):
///  - cari begin marker (`#B1#` cal / `#B2#` map) di aliran byte;
///  - setelah marker, ambil TEPAT `Target.size` byte (cal = 1012, map = 10248);
///  - payload BINARY: TIDAK boleh mencari `*eE*` di dalamnya karena byte payload
///    bisa saja menyimpan pola 0x2A 0x65 0x45 0x2A secara kebetulan.
///    End marker `*eE*` yang mengikuti payload dibuang begitu jumlah tercapai.
///
/// Pencarian marker dibuat streaming (aman terhadap marker yang terpotong antar chunk):
/// bila marker belum ketemu, disimpan maksimal (panjang marker - 1) byte terakhir.
///
/// Berbeda dengan `BulkAssembler` (berbasis end-marker, dipakai utk log kelipatan 28),
/// receiver ini dipakai utk cal/map yang ukurannya pasti.
public final class BulkReceiver {

    /// Target pembacaan bulk beserta marker + ukuran payload persis.
    public enum Target: Sendable {
        case cal
        case map

        public var marker: [UInt8] {
            switch self {
            case .cal: Array(BulkAssembler.Kind.cal.rawValue.utf8)
            case .map: Array(BulkAssembler.Kind.map.rawValue.utf8)
            }
        }

        public var size: Int {
            switch self {
            case .cal: BulkSizes.cal
            case .map: BulkSizes.map
            }
        }
    }

    private var target: Target?
    private var markerBytes: [UInt8] = []
    private var markerFound = false
    private var buf: [UInt8] = []
    private var payload: [UInt8]?

    public init() {}

    /// Sedang mengumpulkan (belum lengkap).
    public var active: Bool { target != nil && payload == nil }

    /// Payload lengkap sudah dihasilkan.
    public var isComplete: Bool { payload != nil }

    /// Jarak tempuh payload (setelah marker) — dipakai untuk progres UI.
    public var received: Int { markerFound ? buf.count : 0 }

    /// Ukuran target aktif (0 bila tidak ada).
    public var expected: Int { target?.size ?? 0 }

    /// Siapkan pengumpulan untuk `t`. State sebelumnya dibuang.
    public func begin(_ t: Target) {
        target = t
        markerBytes = t.marker
        markerFound = false
        buf.removeAll(keepingCapacity: true)
        payload = nil
    }

    /// Batalkan pengumpulan (timeout / disconnect).
    public func cancel() {
        target = nil
        markerBytes = []
        markerFound = false
        buf.removeAll(keepingCapacity: false)
        payload = nil
    }

    /// Salurkan satu chunk byte RX.
    /// - Returns: payload tepat `Target.size` byte bila lengkap pada chunk ini,
    ///   selain itu nil. Sisa byte setelah payload (end marker `*eE*`) sengaja dibuang.
    public func feed(_ data: [UInt8]) -> [UInt8]? {
        guard let t = target, payload == nil else { return nil }
        buf.append(contentsOf: data)

        if !markerFound {
            guard let idx = indexOf(buf, markerBytes) else {
                // Marker belum lengkap: sisakan (panjang marker - 1) byte terakhir
                // supaya marker yang terpotong antar chunk tetap terdeteksi.
                let keep = min(buf.count, markerBytes.count - 1)
                if keep < buf.count { buf.removeFirst(buf.count - keep) }
                return nil
            }
            markerFound = true
            buf.removeFirst(idx + markerBytes.count)
        }

        if buf.count >= t.size {
            let out = Array(buf.prefix(t.size))
            payload = out
            buf.removeAll(keepingCapacity: true)
            return out
        }
        return nil
    }

    private func indexOf(_ hay: [UInt8], _ needle: [UInt8]) -> Int? {
        guard !needle.isEmpty, hay.count >= needle.count else { return nil }
        let last = hay.count - needle.count
        outer: for i in 0...last {
            for j in needle.indices where hay[i + j] != needle[j] {
                continue outer
            }
            return i
        }
        return nil
    }
}
