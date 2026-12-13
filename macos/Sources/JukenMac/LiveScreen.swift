#if os(macOS)
import SwiftUI
import Foundation
import JukenCore

/// Tab Live — gauge RPM (dial) + kartu metrik sesuai frame A603 (spec bagian 9).
/// Tampilan berbeda dari app Windows: dial kustom + grid kartu, bukan panel Nevron.
struct LiveScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header

                if vm.telemetry == nil {
                    // offline-first: skeleton saat menunggu frame pertama
                    HStack(spacing: 14) {
                        SkeletonBox(height: 260)
                            .frame(width: 300)
                        VStack(spacing: 10) {
                            ForEach(0..<2, id: \.self) { _ in
                                HStack(spacing: 10) {
                                    SkeletonBox(height: 64)
                                    SkeletonBox(height: 64)
                                    SkeletonBox(height: 64)
                                    SkeletonBox(height: 64)
                                }
                            }
                            SkeletonBox(height: 64)
                        }
                    }
                    Text(hintText)
                        .font(.subheadline)
                        .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                } else if let t = vm.telemetry {
                    HStack(alignment: .top, spacing: 14) {
                        DialGauge(
                            title: "RPM",
                            value: t.rpm,
                            unit: "rpm",
                            maxValue: 16000,
                            accent: .sand
                        )
                        .frame(width: 300)

                        VStack(spacing: 10) {
                            HStack(spacing: 10) {
                                metric("TPS", t.tpsPercent, "%.0f", "%")
                                afrCard(t)
                                metric("EOT", t.eotCelsius, "%.1f", "°C")
                                metric("IAT", t.iatCelsius, "%.1f", "°C")
                            }
                            HStack(spacing: 10) {
                                metric("MAP", t.mapValue, "%.1f", "kPa")
                                metric("BATT", t.batteryVolt, "%.2f", "V")
                                metric("PUMP", t.pumpAmps, "%.3f", "A")
                                metric("INJ", t.injAmps, "%.3f", "A")
                            }
                            statusStrip(t)
                        }
                    }

                    AfrHistoryChart(history: vm.afrHistory)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(AppPalette.background(dark))
    }

    // -------------------------------------------------------------- header

    private var header: some View {
        HStack(spacing: 10) {
            StatusPill(vm: vm)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let age = vm.telemetryAgeSec(nowMs: Int64(context.date.timeIntervalSince1970 * 1000)) {
                    Text(age == 0 ? "data baru saja" : "data \(age) dtk lalu")
                        .font(.caption)
                        .foregroundStyle(age <= 3 ? AppPalette.onSurfaceMuted(dark) : AppPalette.warning(dark))
                } else {
                    Text("menunggu data…")
                        .font(.caption)
                        .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                }
            }

            Spacer()

            if vm.status == .streaming || vm.status == .liveRequested {
                Button {
                    vm.stopLive()
                } label: {
                    Label("Stop Live", systemImage: "stop.circle")
                }
                .buttonStyle(SandButtonStyle(danger: true))
            } else {
                Button {
                    vm.startLive()
                } label: {
                    Label("Start Live", systemImage: "play.circle")
                }
                .buttonStyle(SandButtonStyle())
                .disabled(!vm.isConnected)
            }
        }
    }

    private var hintText: String {
        if !vm.isConnected {
            return "Belum tersambung — buka tab Connect, pilih transport, lalu Connect. Live menyala otomatis setelah handshake."
        }
        return "Menunggu frame A603 pertama… (1617 → 160A sedang dikirim)"
    }

    // --------------------------------------------------------------- kartu

    private func metric(_ title: String, _ value: Double, _ format: String, _ unit: String) -> some View {
        MetricCard(title: title, value: String(format: format, value), unit: unit)
    }

    private func afrCard(_ t: TelemetrySample) -> some View {
        let band = t.afrBandIndex
        return MetricCard(
            title: "AFR",
            value: String(format: "%.2f", t.afrRaw),
            unit: "",
            accent: AfrBand.color(band, dark: dark)
        )
        .overlay(alignment: .bottomTrailing) {
            // band AFR: teks + warna (tampil selalu, bukan warna saja)
            Text(AfrBand.label(band))
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(AfrBand.color(band, dark: dark).opacity(0.15), in: Capsule())
                .foregroundStyle(AfrBand.color(band, dark: dark))
                .padding(6)
        }
    }

    /// Strip ringkas core id + angka pendukung (depan panel app Windows).
    private func statusStrip(_ t: TelemetrySample) -> some View {
        HStack(spacing: 14) {
            Label("Core \(t.coreId)", systemImage: "cpu")
            Spacer()
            Text(String(format: "TPS %.0f%% · AFR %.2f · EOT %.1f°C", t.tpsPercent, t.afrRaw, t.eotCelsius))
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(AppPalette.onSurfaceMuted(dark))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppPalette.outline(dark), lineWidth: 1))
    }
}
#endif
