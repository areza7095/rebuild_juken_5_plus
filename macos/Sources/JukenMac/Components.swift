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
#endif
