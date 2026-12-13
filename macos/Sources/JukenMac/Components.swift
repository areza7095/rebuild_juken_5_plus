#if os(macOS)
import SwiftUI
import Foundation
import JukenCore

// Komponen bersama macOS. Penerapan aturan NomadKit:
//  - setiap status SELALU punya teks + ikon (jangan andalkan warna saja)
//  - skeleton state untuk masa tunggu (offline-first)

// MARK: - Tombol aksi utama (Sand)

/// Tombol prominent rasa NomadKit: latar Sand, teks kontras onSand
/// (tint .borderedProminent bawaan memakai teks putih — kontras jelek di Sand).
struct SandButtonStyle: ButtonStyle {
    var danger = false
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        let bg = danger ? AppPalette.error(dark) : Color.sand
        let fg = danger ? Color.white : Color.onSand
        configuration.label
            .font(.body.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(bg.opacity(configuration.isPressed ? 0.8 : 1))
            .foregroundStyle(fg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.black.opacity(dark ? 0.35 : 0.08), lineWidth: 1)
            )
    }
}

// MARK: - Header seksi

struct SectionHeader: View {
    let title: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppPalette.onSurfaceMuted(scheme == .dark))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

// MARK: - Status koneksi (ikon + teks — tidak pernah warna saja)

struct StatusCard: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    private var icon: String {
        switch vm.status {
        case .disconnected: "wifi.slash"
        case .connecting, .handshaking: "arrow.triangle.2.circlepath"
        case .liveRequested: "hourglass"
        case .streaming: "checkmark.circle.fill"
        case .reconnecting: "arrow.clockwise"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    private var title: String {
        switch vm.status {
        case .disconnected: "Terputus"
        case .connecting: "Menghubungkan…"
        case .handshaking: "Handshake (kirim 1B00)…"
        case .liveRequested: "Meminta mode live (160A)…"
        case .streaming: "Live streaming"
        case .reconnecting: "Reconnecting…"
        case .error: "Error"
        }
    }

    private var tint: Color {
        switch vm.status {
        case .disconnected: AppPalette.onSurfaceMuted(dark)
        case .connecting, .handshaking: AppPalette.info(dark)
        case .liveRequested, .reconnecting: AppPalette.warning(dark)
        case .streaming: AppPalette.success(dark)
        case .error: AppPalette.error(dark)
        }
    }

    private var sub: String {
        if let e = vm.errorMessage { return e }
        if !vm.endpointLabel.isEmpty { return vm.endpointLabel }
        return "Belum ada endpoint dipilih"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("Status")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text(sub)
                    .font(.subheadline)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(tint.opacity(0.45), lineWidth: 1)
        )
        .accessibilityLabel("Status koneksi")
    }
}

/// Pill status ringkas untuk toolbar (ikon + teks).
struct StatusPill: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    private var tint: Color {
        switch vm.status {
        case .disconnected: AppPalette.onSurfaceMuted(dark)
        case .connecting, .handshaking: AppPalette.info(dark)
        case .liveRequested, .reconnecting: AppPalette.warning(dark)
        case .streaming: AppPalette.success(dark)
        case .error: AppPalette.error(dark)
        }
    }

    private var text: String {
        switch vm.status {
        case .disconnected: "Terputus"
        case .connecting: "Menghubungkan…"
        case .handshaking: "Handshake…"
        case .liveRequested: "Live menyala…"
        case .streaming: "Streaming"
        case .reconnecting: "Reconnect…"
        case .error: "Error"
        }
    }

    private var icon: String {
        switch vm.status {
        case .disconnected: "wifi.slash"
        case .connecting, .handshaking: "arrow.triangle.2.circlepath"
        case .liveRequested: "hourglass"
        case .streaming: "checkmark.circle.fill"
        case .reconnecting: "arrow.clockwise"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .imageScale(.small)
            Text(text)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .foregroundStyle(tint)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.35), lineWidth: 1))
        .accessibilityLabel("Status: \(text)")
    }
}

// MARK: - Skeleton (offline-first)

struct SkeletonBox: View {
    var height: CGFloat = 76
    @State private var on = false

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color.gray.opacity(on ? 0.45 : 0.18))
            .frame(height: height)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                    on = true
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Kartu metrik

struct MetricCard: View {
    let title: String
    let value: String
    let unit: String
    var accent: Color?
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(accent ?? AppPalette.onSurface(dark))
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppPalette.outline(dark), lineWidth: 1)
        )
    }
}

// MARK: - Gauge dial (hero RPM)

/// Dial gauge kustom: busur 270°, tick, jarum, nilai di tengah.
/// Dipakai utk RPM di layar Live (tampilan berbeda dari app Windows/Android).
struct DialGauge: View {
    let title: String
    let value: Double
    let unit: String
    let maxValue: Double
    var accent: Color = .sand
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    private var fraction: Double {
        guard maxValue > 0 else { return 0 }
        return min(max(value / maxValue, 0), 1)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10)
                    let center = CGPoint(x: rect.midX, y: rect.midY)
                    let radius = min(rect.width, rect.height) / 2
                    let start = Angle.degrees(135)
                    let end = Angle.degrees(405)

                    // track
                    var track = Path()
                    track.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
                    context.stroke(
                        track,
                        with: .color(AppPalette.outline(dark)),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )

                    // nilai
                    if fraction > 0 {
                        var fill = Path()
                        fill.addArc(
                            center: center,
                            radius: radius,
                            startAngle: start,
                            endAngle: .degrees(135 + 270 * fraction),
                            clockwise: false
                        )
                        context.stroke(
                            fill,
                            with: .color(accent),
                            style: StrokeStyle(lineWidth: 12, lineCap: .round)
                        )
                    }

                    // tick (11 titik, tiap 10%)
                    for i in 0...10 {
                        let a = Angle.degrees(135 + 27 * Double(i)).radians
                        let major = i % 5 == 0
                        let r1 = radius - (major ? 20 : 16)
                        let r2 = radius - 10
                        let p1 = CGPoint(x: center.x + cos(a) * r1, y: center.y + sin(a) * r1)
                        let p2 = CGPoint(x: center.x + cos(a) * r2, y: center.y + sin(a) * r2)
                        var tick = Path()
                        tick.move(to: p1)
                        tick.addLine(to: p2)
                        context.stroke(
                            tick,
                            with: .color(AppPalette.onSurfaceMuted(dark).opacity(major ? 0.9 : 0.45)),
                            style: StrokeStyle(lineWidth: major ? 2 : 1)
                        )
                    }

                    // jarum
                    let na = Angle.degrees(135 + 270 * fraction).radians
                    let tipRadius = radius - 24
                    let tip = CGPoint(x: center.x + cos(na) * tipRadius, y: center.y + sin(na) * tipRadius)
                    var needle = Path()
                    needle.move(to: center)
                    needle.addLine(to: tip)
                    context.stroke(
                        needle,
                        with: .color(AppPalette.onSurface(dark)),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round)
                    )
                    let hub = CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)
                    context.fill(Path(ellipseIn: hub), with: .color(accent))

                    // skala angka (0 / max)
                    let minAttr = Text("0").font(.caption2).foregroundColor(AppPalette.onSurfaceMuted(dark))
                    let maxAttr = Text(Int(maxValue), format: .number).font(.caption2)
                        .foregroundColor(AppPalette.onSurfaceMuted(dark))
                    context.draw(minAttr, at: CGPoint(x: center.x - radius + 6, y: center.y + radius - 18))
                    context.draw(maxAttr, at: CGPoint(x: center.x + radius - 6, y: center.y + radius - 18))
                }
                .frame(height: 220)

                VStack(spacing: 0) {
                    Text(Int(value), format: .number)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppPalette.onSurface(dark))
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                }
                .offset(y: 18)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppPalette.outline(dark), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(Int(value)) \(unit)")
    }
}

// MARK: - Warna band AFR (selalu + teks, tidak warna saja)

enum AfrBand {
    /// Port Form1: band = (int)AFR - 9 → ≤2 biru, 3 hijau, 4 kuning, >4 merah.
    static func color(_ index: Int, dark: Bool) -> Color {
        switch index {
        case ..<3: dark ? .oceanLight : .ocean
        case 3: dark ? .forestLight : .forest
        case 4: dark ? .warningAmberLight : .warningAmber
        default: dark ? .errorRedLight : .errorRed
        }
    }

    static func label(_ index: Int) -> String {
        switch index {
        case ..<3: "Rich"
        case 3: "Ideal"
        case 4: "Lean"
        default: "Too lean"
        }
    }
}

// MARK: - Grafik riwayat AFR (Live)

/// Grafik riwayat AFR 60 detik terakhir — Canvas kustom:
/// zona band (Rich/Ideal/Lean/Too lean) sebagai latar, garis nilai Ocean,
/// titik terakhir, label sumbu, dan legenda teks (bukan warna saja).
struct AfrHistoryChart: View {
    let history: AfrHistory
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    /// Window tampilan: 60 detik terakhir (sumbu X relatif titik terakhir).
    private let windowMs: Double = 60_000
    /// Rentang Y tetap 9…15 — sejajar band app resmi, stabil antar waktu.
    private let yMin = 9.0
    private let yMax = 15.0
    /// Lebar kolom label sumbu-Y di kiri area plot.
    private let labelW: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label("Riwayat AFR", systemImage: "chart.xyaxis.line")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text("60 dtk terakhir · sampel ±250 ms")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                Spacer(minLength: 8)
                legend
            }

            if history.points.isEmpty {
                Text("Menunggu data AFR… (grafik terisi saat streaming)")
                    .font(.subheadline)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
            } else {
                Canvas { context, size in
                    draw(in: &context, size: size)
                }
                .frame(height: 96)
                HStack {
                    Text("−60 dtk")
                    Spacer()
                    Text("sekarang")
                }
                .font(.caption2)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppPalette.outline(dark), lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Grafik riwayat AFR 60 detik terakhir")
        .accessibilityValue(accessibilityText)
    }

    // -------------------------------------------------------------- legenda

    private var legend: some View {
        HStack(spacing: 8) {
            legendItem(AfrBand.color(0, dark: dark), "Rich <12")
            legendItem(AfrBand.color(3, dark: dark), "Ideal 12–13")
            legendItem(AfrBand.color(4, dark: dark), "Lean 13–14")
            legendItem(AfrBand.color(5, dark: dark), "Too lean ≥14")
        }
    }

    private func legendItem(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
        }
    }

    private var accessibilityText: String {
        guard let last = history.last else { return "belum ada data" }
        let band = Int(last.value) - 9
        return String(format: "AFR terkini %.2f, band %@",
                      last.value, AfrBand.label(band))
    }

    // --------------------------------------------------------------- gambar

    /// Zona band: [9,12) biru Rich, [12,13) hijau Ideal,
    /// [13,14) kuning Lean, [14,15] merah Too lean (sesuai (int)AFR−9).
    private var zones: [(Double, Double, Color)] {
        [
            (9, 12, AfrBand.color(0, dark: dark)),
            (12, 13, AfrBand.color(3, dark: dark)),
            (13, 14, AfrBand.color(4, dark: dark)),
            (14, 15, AfrBand.color(5, dark: dark)),
        ]
    }

    /// Nilai → koordinat Y (di-clamp ke rentang tampilan).
    private func y(_ value: Double, _ plot: CGRect) -> CGFloat {
        let v = min(max(value, yMin), yMax)
        let ratio = (v - yMin) / (yMax - yMin)
        return plot.maxY - CGFloat(ratio) * plot.height
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let plot = CGRect(
            x: labelW, y: 0,
            width: max(1, size.width - labelW), height: size.height
        )

        // (1) latar zona band
        for (lo, hi, color) in zones {
            let top = y(hi, plot)
            let bottom = y(lo, plot)
            context.fill(
                Path(CGRect(x: plot.minX, y: top, width: plot.width, height: bottom - top)),
                with: .color(color.opacity(dark ? 0.20 : 0.10))
            )
        }

        // (2) garis pemisah zona + label sumbu-Y (kolom kiri, di luar zona)
        for v in [12.0, 13.0, 14.0] {
            let yy = y(v, plot)
            var sep = Path()
            sep.move(to: CGPoint(x: plot.minX, y: yy))
            sep.addLine(to: CGPoint(x: plot.maxX, y: yy))
            context.stroke(sep, with: .color(AppPalette.outline(dark).opacity(0.5)),
                           lineWidth: 0.5)
        }
        for v in [15.0, 13.0, 11.0, 9.0] {
            context.draw(
                Text(String(format: "%.0f", v))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark)),
                at: CGPoint(x: labelW - 6, y: y(v, plot)),
                anchor: .trailing
            )
        }

        // (3) garis + area riwayat
        guard let last = history.points.last else { return }
        let t1 = Double(last.timeMs)
        let t0 = t1 - windowMs
        func xOf(_ p: AfrPoint) -> CGFloat {
            let ratio = (Double(p.timeMs) - t0) / windowMs
            return plot.minX + CGFloat(min(max(ratio, 0), 1)) * plot.width
        }

        var line = Path()
        var area = Path()
        var started = false
        for p in history.points {
            let pt = CGPoint(x: xOf(p), y: y(p.value, plot))
            if !started {
                line.move(to: pt)
                area.move(to: CGPoint(x: pt.x, y: plot.maxY))
                area.addLine(to: pt)
                started = true
            } else {
                line.addLine(to: pt)
                area.addLine(to: pt)
            }
        }
        area.addLine(to: CGPoint(x: xOf(last), y: plot.maxY))
        area.closeSubpath()

        let lineColor = AppPalette.info(dark)
        context.fill(
            area,
            with: .linearGradient(
                Gradient(colors: [lineColor.opacity(0.28), lineColor.opacity(0.02)]),
                startPoint: CGPoint(x: 0, y: plot.minY),
                endPoint: CGPoint(x: 0, y: plot.maxY)
            )
        )
        context.stroke(
            line,
            with: .color(lineColor),
            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        )

        // (4) titik terakhir (isi solid + ring kontras)
        let lp = CGPoint(x: xOf(last), y: y(last.value, plot))
        let dot = Path(ellipseIn: CGRect(x: lp.x - 4, y: lp.y - 4, width: 8, height: 8))
        context.fill(dot, with: .color(lineColor))
        context.stroke(dot, with: .color(AppPalette.surface(dark)), lineWidth: 1.5)
    }
}
#endif
