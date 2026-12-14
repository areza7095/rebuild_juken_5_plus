#if os(macOS)
import SwiftUI
import JukenCore

/// Fase 4 — layar data logger: baca log (`1505` ukuran → `166F` payload
/// `#B3#` + kelipatan 28 + `*eE*`), tampilkan sampel `log_t` (tabel +
/// grafik AFR), export CSV, reset logger (`1632`), dan toggle baud cepat
/// 460800 (khusus USB Serial).
struct LoggerScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    @State private var confirmReset = false
    /// Tampilan nilai: terukur (asumsi skala A603) atau mentah ECU.
    @State private var showRaw = false

    private var dark: Bool { scheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            controlBar
            baudBar

            if vm.loggerState.isRunning { progressCard }
            if vm.loggerState.phase == .failed, let err = vm.loggerState.error { failedCard(err) }

            if !vm.loggerRecords.isEmpty {
                scaleCaveat
                summaryCards
                LoggerAfrChart(records: vm.loggerRecords)
                table
            } else if vm.loggerState.phase == .done {
                emptyCard
            } else if !vm.loggerState.isRunning && vm.loggerState.phase != .failed {
                idleCard
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppPalette.background(dark))
    }

    // MARK: - Bar kontrol

    private var controlBar: some View {
        HStack(spacing: 10) {
            Label(vm.loggerState.phaseLabel, systemImage: phaseIcon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(phaseTint)
                .lineLimit(1)

            if !vm.loggerRecords.isEmpty {
                Label("\(vm.loggerRecords.count) sampel", systemImage: "list.number")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppPalette.info(dark))
            }

            Spacer(minLength: 8)

            Button {
                vm.requestLoggerRead()
            } label: {
                Label(vm.loggerRecords.isEmpty ? "Baca Log" : "Baca Ulang",
                      systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(SandButtonStyle())
            .disabled(!vm.isConnected || vm.loggerState.isRunning)
            .help("Unduh data logger ECU: 1505 (ukuran) lalu 166F (#B3#, kelipatan 28 byte)")

            Button {
                confirmReset = true
            } label: {
                Label("Reset Logger", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .disabled(!vm.isConnected || vm.loggerState.isRunning)
            .help("Kirim 1632 RESET_LOGGER — menghapus data logger di ECU")
            .confirmationDialog(
                "Hapus data logger di ECU?",
                isPresented: $confirmReset
            ) {
                Button("Hapus (1632)", role: .destructive) { vm.resetLogger() }
                Button("Batal", role: .cancel) {}
            } message: {
                Text("Frame 1632 (RESET_LOGGER) menghapus sampel yang tersimpan di ECU secara permanen. Data yang sudah terbaca di aplikasi tidak ikut terhapus — export CSV dulu bila perlu.")
            }

            Button {
                vm.exportLoggerCSV()
            } label: {
                Label("Export CSV", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .disabled(vm.loggerRecords.isEmpty)
            .help("Simpan sampel terbaca sebagai CSV (kolom *_raw + nilai terukur)")
        }
    }

    private var phaseIcon: String {
        switch vm.loggerState.phase {
        case .idle: "waveform.path.ecg"
        case .askingSize, .reading: "arrow.triangle.2.circlepath"
        case .done: "checkmark.circle"
        case .failed: "xmark.circle"
        }
    }

    private var phaseTint: Color {
        switch vm.loggerState.phase {
        case .idle: AppPalette.onSurfaceMuted(dark)
        case .askingSize, .reading: AppPalette.info(dark)
        case .done: AppPalette.success(dark)
        case .failed: AppPalette.error(dark)
        }
    }

    // MARK: - Bar baud (serial-only)

    /// Mode 460800 hanya USB Serial; transport lain selalu menampilkan
    /// peringatan teks + ikon (bukan warna saja).
    private var baudBar: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: vm.transportKind == .serial ? "speedometer" : "exclamationmark.triangle.fill")
                .foregroundStyle(vm.transportKind == .serial ? AppPalette.info(dark) : AppPalette.warning(dark))
            if vm.transportKind == .serial {
                Toggle("Mode cepat 460800 (150d;1)", isOn: fastBaudBinding)
                    .toggleStyle(.switch)
                    .disabled(!vm.isConnected || vm.loggerState.isRunning)
                    .help("Kirim 150d;1 lalu pindah baud host via IOSSIOSPEED; kembali 150d;0 + 57600")
                Text("Khusus USB Serial — baca log tetap jalan normal di 57600 tanpa mode ini.")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            } else {
                Text("Mode 460800 hanya untuk USB Serial — \(vm.transportKind.label) tetap di 57600 (modul BT/WiFi di ECU tidak ikut pindah; memaksa 460800 akan memutus link).")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    (vm.transportKind == .serial ? AppPalette.info(dark) : AppPalette.warning(dark)).opacity(0.45),
                    lineWidth: 1
                )
        )
    }

    private var fastBaudBinding: Binding<Bool> {
        Binding(
            get: { vm.loggerFastBaud },
            set: { vm.setLoggerFastBaud($0) }
        )
    }

    // MARK: - Kartu progres / gagal / awal / kosong

    private var progressCard: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(vm.loggerState.phaseLabel)
                .font(.subheadline)
                .foregroundStyle(AppPalette.onSurface(dark))
            if vm.loggerState.expected > 0 {
                ProgressView(value: vm.loggerState.progress)
                    .frame(maxWidth: 180)
                Text("\(vm.loggerState.received)/\(vm.loggerState.expected) byte")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            } else if vm.loggerState.received > 0 {
                Text("\(vm.loggerState.received) byte terkumpul…")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppPalette.info(dark).opacity(0.45), lineWidth: 1)
        )
        .accessibilityLabel("Progres baca log: \(vm.loggerState.phaseLabel)")
    }

    private func failedCard(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(AppPalette.error(dark))
            VStack(alignment: .leading, spacing: 2) {
                Text("Baca log gagal")
                    .font(.headline)
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
            Spacer(minLength: 8)
            Button {
                vm.requestLoggerRead()
            } label: {
                Label("Coba Lagi", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.bordered)
            .disabled(!vm.isConnected || vm.loggerState.isRunning)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppPalette.error(dark).opacity(0.45), lineWidth: 1)
        )
    }

    private var idleCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Belum ada data log terbaca", systemImage: "waveform.path.ecg")
                .font(.headline)
                .foregroundStyle(AppPalette.onSurface(dark))
            Text("Tekan Baca Log: TX 1505 (ukuran, balasan 9505 — satuan belum terdokumentasi) lalu TX 166F → #B3# + payload kelipatan 28 byte + *eE*. CRC32 STM32 dihitung lokal (docs tanpa nilai acuan ECU).")
                .font(.subheadline)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            Text("Reset Logger (1632) menghapus data logger di ECU — konfirmasi selalu diminta. Mode cepat 460800 hanya untuk USB Serial; baca log tetap bisa di 57600 pada semua transport.")
                .font(.caption)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppPalette.outline(dark), lineWidth: 1)
        )
    }

    private var emptyCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.title2)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            VStack(alignment: .leading, spacing: 2) {
                Text("Logger ECU kosong")
                    .font(.headline)
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text("Payload diterima tapi 0 sampel — tidak ada data tersimpan di logger ECU. Catat dulu data saat riding/mesin jalan, lalu baca ulang.")
                    .font(.subheadline)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
            Spacer(minLength: 8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppPalette.outline(dark), lineWidth: 1)
        )
    }

    // MARK: - Caveat skala + ringkasan

    private var scaleCaveat: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppPalette.warning(dark))
            Text("Skala field log_t belum terdokumentasi — nilai terukur memakai asumsi setara A603 (EOT/MAP/IAT/AFR/TPS/VBat ÷10, PUMP/INJ/PW ÷1000, RPM mentah). Aktifkan \"Raw\" di tabel untuk nilai mentah ECU; CSV selalu menyertakan kolom *_raw.")
                .font(.caption)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.warning(dark).opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var summaryCards: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            MetricCard(title: "Sampel", value: String(vm.loggerRecords.count), unit: "log_t")
            MetricCard(title: "Payload", value: String(vm.loggerState.received), unit: "byte")
            MetricCard(
                title: "CRC lokal",
                value: vm.loggerState.crcLocal ?? "—",
                unit: vm.loggerState.crcLocal != nil ? "" : "belum dihitung",
                accent: AppPalette.info(dark)
            )
            MetricCard(
                title: "Balasan 9505",
                value: vm.loggerState.sizeReply.map { String($0) } ?? "—",
                unit: vm.loggerState.sizeReply != nil ? "satuan ?" : "tidak diterima",
                accent: AppPalette.onSurfaceMuted(dark)
            )
        }
    }

    // MARK: - Tabel sampel

    private var table: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label("Sampel log", systemImage: "tablecells")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text("urut seperti di payload ECU (#1 = pertama)")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                Spacer(minLength: 8)
                Toggle(isOn: $showRaw) {
                    Label("Raw", systemImage: "number")
                        .font(.caption.weight(.medium))
                }
                .toggleStyle(.checkbox)
                .help("tampilkan nilai mentah ECU (tanpa skala asumsi)")
            }

            // Catatan: TableColumnBuilder maksimum 10 kolom per Table —
            // 16 field log_t dipecah jadi 2 tabel yang berbagi toggle Raw.
            Text("Parameter utama")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))

            Table(vm.loggerRecords) {
                TableColumn("No") { r in cell(String(r.id + 1)) }
                TableColumn("AFR") { r in cell(fmt(r.afrValue, 1, raw: r.afr)) }
                TableColumn("EOT °C") { r in cell(fmt(r.eTempC, 1, raw: r.eTemp)) }
                TableColumn("IAT °C") { r in cell(fmt(r.aTempC, 1, raw: r.aTemp)) }
                TableColumn("MAP kPa") { r in cell(fmt(r.mapKPa, 1, raw: r.map)) }
                TableColumn("VBat V") { r in cell(fmt(r.vBatVolt, 2, raw: r.vBat)) }
                TableColumn("RPM") { r in cell(fmt(r.rpmValue, 0, raw: r.eRpm)) }
                TableColumn("TPS %") { r in cell(fmt(r.tpsPercent, 1, raw: r.tps)) }
                TableColumn("PW ms") { r in cell(fmt(r.pwMs, 3, raw: r.pw)) }
                TableColumn("Pump/Inj A") { r in cell(pumpInj(r)) }
            }
            .frame(minHeight: 160, maxHeight: 320)

            Text("Indeks & sensor tambahan")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                .padding(.top, 4)

            Table(vm.loggerRecords) {
                TableColumn("No") { r in cell(String(r.id + 1)) }
                TableColumn("TPS idx") { r in cell(String(r.tpsIdx)) }
                TableColumn("RPM idx") { r in cell(String(r.rpmIdx)) }
                TableColumn("IATx °C") { r in cell(fmt(r.aTempExC, 1, raw: r.aTempEx)) }
                TableColumn("Timer") { r in cell(String(r.timerSpeed)) }
                TableColumn("Speed") { r in cell(String(r.speed)) }
            }
            .frame(minHeight: 120, maxHeight: 240)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppPalette.outline(dark), lineWidth: 1)
        )
    }

    private func cell(_ text: String) -> Text {
        Text(text).font(.callout).monospacedDigit()
    }

    /// Nilai sel: terukur (digit sesuai presisi) atau mentah bila mode Raw.
    private func fmt(_ scaled: Double, _ digits: Int, raw: Int) -> String {
        showRaw ? String(raw) : String(format: "%.\(digits)f", scaled)
    }

    /// Gabungan Pump A / Inj A dalam satu kolom ("1.520 / 0.890").
    private func pumpInj(_ r: LogRecord) -> String {
        showRaw
            ? "\(r.iPull) / \(r.iInj)"
            : String(format: "%.3f / %.3f", r.pumpAmps, r.injAmps)
    }
}

// MARK: - Grafik AFR per sampel

/// Grafik AFR seluruh sampel log — Canvas kustom (pola `AfrHistoryChart`):
/// zona band Rich/Ideal/Lean/Too lean, garis Ocean, downsample seragam
/// maksimal 800 titik, legenda teks (bukan warna saja).
private struct LoggerAfrChart: View {
    let records: [LogRecord]
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    /// Rentang Y tetap 9…15 — sejajar band app resmi (AFR asumsi ÷10).
    private let yMin = 9.0
    private let yMax = 15.0
    private let labelW: CGFloat = 30
    private let maxPoints = 800

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label("AFR per sampel", systemImage: "chart.xyaxis.line")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text(headerNote)
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                Spacer(minLength: 8)
                legend
            }

            Canvas { context, size in
                draw(in: &context, size: size)
            }
            .frame(height: 130)

            HStack {
                Text("sampel #1")
                Spacer()
                Text("sampel #\(records.count)")
            }
            .font(.caption2)
            .foregroundStyle(AppPalette.onSurfaceMuted(dark))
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
        .accessibilityLabel("Grafik AFR per sampel log")
        .accessibilityValue(accessibilityText)
    }

    // -------------------------------------------------------------- ringkas

    private var afrRange: (min: Double, max: Double)? {
        guard !records.isEmpty else { return nil }
        let vals = records.map(\.afrValue)
        return (vals.min() ?? 0, vals.max() ?? 0)
    }

    private var headerNote: String {
        var note = "\(records.count) sampel"
        if records.count > maxPoints { note += " · diundur ke \(maxPoints) titik" }
        if let r = afrRange {
            note += String(format: " · min %.1f · max %.1f", r.min, r.max)
        }
        return note
    }

    private var accessibilityText: String {
        guard let r = afrRange else { return "belum ada data" }
        return String(format: "AFR min %.1f, maks %.1f", r.min, r.max)
    }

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

    // --------------------------------------------------------------- gambar

    private var zones: [(Double, Double, Color)] {
        [
            (9, 12, AfrBand.color(0, dark: dark)),
            (12, 13, AfrBand.color(3, dark: dark)),
            (13, 14, AfrBand.color(4, dark: dark)),
            (14, 15, AfrBand.color(5, dark: dark)),
        ]
    }

    private func y(_ value: Double, _ plot: CGRect) -> CGFloat {
        let v = min(max(value, yMin), yMax)
        let ratio = (v - yMin) / (yMax - yMin)
        return plot.maxY - CGFloat(ratio) * plot.height
    }

    /// Index sampel yang digambar (downsample seragam, selalu termasuk terakhir).
    private var plottedIndices: [Int] {
        let n = records.count
        guard n > maxPoints else { return Array(0..<n) }
        let step = n / maxPoints
        var idx = Array(stride(from: 0, to: n, by: step))
        if idx.last != n - 1 { idx.append(n - 1) }
        return idx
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

        // (2) garis pemisah zona + label sumbu-Y
        for v in [12.0, 13.0, 14.0] {
            let yy = y(v, plot)
            var sep = Path()
            sep.move(to: CGPoint(x: plot.minX, y: yy))
            sep.addLine(to: CGPoint(x: plot.maxX, y: yy))
            context.stroke(sep, with: .color(AppPalette.outline(dark).opacity(0.5)), lineWidth: 0.5)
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

        // (3) garis AFR (index → x seragam)
        let idx = plottedIndices
        guard let first = idx.first, let last = idx.last else { return }
        let span = Double(max(1, last - first))
        func xOf(_ i: Int) -> CGFloat {
            let ratio = Double(i - first) / span
            return plot.minX + CGFloat(ratio) * plot.width
        }

        var line = Path()
        var area = Path()
        var started = false
        for i in idx {
            let pt = CGPoint(x: xOf(i), y: y(records[i].afrValue, plot))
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
        if let i = idx.last {
            area.addLine(to: CGPoint(x: xOf(i), y: plot.maxY))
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

            // (4) titik terakhir
            let lp = CGPoint(x: xOf(i), y: y(records[i].afrValue, plot))
            let dot = Path(ellipseIn: CGRect(x: lp.x - 4, y: lp.y - 4, width: 8, height: 8))
            context.fill(dot, with: .color(lineColor))
            context.stroke(dot, with: .color(AppPalette.surface(dark)), lineWidth: 1.5)
        }
    }
}
#endif
