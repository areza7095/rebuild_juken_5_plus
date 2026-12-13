import Foundation

// MARK: - Fase 3+ — riwayat AFR utk grafik Live

/// Satu titik riwayat AFR: waktu (ms epoch) + nilai mentah dari frame A603.
public struct AfrPoint: Equatable, Sendable {
    /// Waktu terima sample (ms sejak epoch) — sumbu X absolut.
    public let timeMs: Int64
    /// Nilai AFR mentah (`TelemetrySample.afrRaw`).
    public let value: Double

    public init(timeMs: Int64, value: Double) {
        self.timeMs = timeMs
        self.value = value
    }
}

/// Ring buffer riwayat AFR — kapasitas terbatas supaya chart stabil & murah.
/// Default 240 titik = 60 detik pada tick live 250 ms (4 Hz).
public struct AfrHistory: Equatable, Sendable {
    /// Maksimum titik yang disimpan.
    public let cap: Int
    /// Titik tersimpan, terlama di depan.
    public private(set) var points: [AfrPoint]

    public init(cap: Int = 240) {
        self.cap = max(1, cap)
        self.points = []
    }

    /// Tambah satu titik; buang titik terlama bila melewati kapasitas.
    public mutating func append(_ p: AfrPoint) {
        points.append(p)
        if points.count > cap {
            points.removeFirst(points.count - cap)
        }
    }

    /// Kosongkan riwayat (mis. saat connect baru).
    public mutating func removeAll() {
        points.removeAll(keepingCapacity: true)
    }

    /// Titik terakhir (nilai AFR terkini) — nil bila kosong.
    public var last: AfrPoint? { points.last }
}
