#if os(macOS)
import SwiftUI
import JukenCore

/// Fase 2 — layar peta: baca bulk (1500/1501/1502 + CRC), identitas ECU,
/// dan editor grid 21 baris TPS × 61 kolom RPM dengan heatmap.
/// Tampilan khas macOS (segmented picker, help per sel, confirmation dialog).
struct MapScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    @State private var confirmWrite = false
    @State private var editBuffer = ""

    private var dark: Bool { scheme == .dark }

    // dimensi sel grid
    private let cellW: CGFloat = 34
    private let cellH: CGFloat = 17
    private let rowLabelW: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            controlBar

            if vm.mapState.isRunning { progressCard }
            if vm.mapState.phase == .failed, let err = vm.mapState.error { failedCard(err) }
            if let cal = vm.mapState.cal { identityRow(cal) }
            if vm.mapState.calCrc != nil || vm.mapState.phase == .done { crcRow }

            if vm.editedMap != nil {
                tablePicker
                grid
                cellEditor
            } else if !vm.mapState.isRunning {
                idleCard
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppPalette.background(dark))
        .onAppear { syncEditBuffer() }
        .onChange(of: vm.selectedCell) { syncEditBuffer() }
        .onChange(of: vm.selectedTable) {
            vm.selectedCell = nil
            syncEditBuffer()
        }
        .onChange(of: vm.mapState.readAtMs) { syncEditBuffer() }
    }

    // MARK: - Bar kontrol

    private var controlBar: some View {
        HStack(spacing: 10) {
            Label(phaseText, systemImage: phaseIcon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(phaseTint)
                .lineLimit(1)

            if vm.mapDirtyRowCount > 0 {
                Label("\(vm.mapDirtyRowCount) baris berubah", systemImage: "pencil.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppPalette.warning(dark))
            }

            Spacer(minLength: 8)

            Button {
                vm.requestMapRead()
            } label: {
                Label("Baca Peta", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(SandButtonStyle())
            .disabled(!vm.isConnected || vm.mapState.isRunning)
            .help("Unduh peta ECU: 1500 (CRC) → 1501 (cal) → 1502 (map)")

            if vm.mapDirtyRowCount > 0 {
                Button {
                    vm.discardMapEdits()
                } label: {
                    Label("Buang Edit", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .help("Kembalikan grid ke kondisi hasil baca")
            }

            Button {
                confirmWrite = true
            } label: {
                Label("Tulis ke ECU", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(SandButtonStyle(danger: true))
            .disabled(!vm.isConnected || vm.mapDirtyRowCount == 0 || vm.mapState.isRunning)
            .help("Kirim baris yang berubah (2601/2602/2603/2605) lalu verifikasi CRC")
            .confirmationDialog(
                "Tulis \(vm.mapDirtyRowCount) baris ke ECU?",
                isPresented: $confirmWrite
            ) {
                Button("Tulis ke ECU", role: .destructive) { vm.writeMapToEcu() }
                Button("Batal", role: .cancel) {}
            } message: {
                Text("Baris yang berubah dikirim per tabel, lalu peta dibaca ulang untuk verifikasi. Pastikan nilai aman untuk mesin.")
            }
        }
    }

    // MARK: - Progres pembacaan

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ProgressView(value: vm.mapState.progress)
                    .progressViewStyle(.linear)
                Text("\(vm.mapState.received)/\(vm.mapState.expected) byte")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                    .frame(width: 110, alignment: .trailing)
            }
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(vm.mapState.phaseLabel)
                    .font(.subheadline)
                    .foregroundStyle(AppPalette.onSurface(dark))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.info(dark).opacity(0.45), lineWidth: 1))
        .accessibilityLabel("Progres baca peta: \(vm.mapState.phaseLabel)")
    }

    // MARK: - Kartu gagal

    private func failedCard(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(AppPalette.error(dark))
            VStack(alignment: .leading, spacing: 2) {
                Text("Baca peta gagal")
                    .font(.headline)
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
            Spacer(minLength: 8)
            Button {
                vm.requestMapRead()
            } label: {
                Label("Coba Lagi", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SandButtonStyle())
            .disabled(!vm.isConnected)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.error(dark).opacity(0.45), lineWidth: 1))
    }

    // MARK: - Idle (belum ada data)

    private var idleCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "map")
                .font(.system(size: 34))
                .foregroundStyle(Color.sand)
            Text(vm.isConnected ? "Peta belum terbaca" : "Belum tersambung ke ECU")
                .font(.headline)
                .foregroundStyle(AppPalette.onSurface(dark))
            Text(
                vm.isConnected
                    ? "Tekan “Baca Peta” untuk mengunduh cal_t (1012 byte) dan coreJ6_t (10248 byte) beserta CRC-nya."
                    : "Sambungkan ECU dulu lewat tab Connect, lalu baca peta dari sini."
            )
            .font(.subheadline)
            .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 460)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    // MARK: - Identitas ECU (hasil cal_t)

    private func identityRow(_ cal: EcuCal) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            MetricCard(title: "ECU", value: cal.ecuName.isEmpty ? "—" : cal.ecuName, unit: "")
            MetricCard(title: "Tipe", value: cal.ecuType.isEmpty ? "—" : cal.ecuType, unit: "")
            MetricCard(title: "Firmware", value: cal.softVer.isEmpty ? "—" : cal.softVer, unit: "")
            MetricCard(
                title: "Limiter",
                value: cal.rpmLimitValid ? String(cal.rpmLimit) : "—",
                unit: cal.rpmLimitValid ? "rpm" : "belum terisi"
            )
            MetricCard(title: "RPM VVA", value: cal.rpmVva > 0 ? String(cal.rpmVva) : "—", unit: "rpm")
            MetricCard(title: "Map No", value: String(cal.mapNo), unit: "")
        }
    }

    // MARK: - Kartu CRC (verifikasi STM32 vs ECU)

    private var crcRow: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
            CrcCard(title: "CRC cal (1012 B)", hex: vm.mapState.calCrc, ok: vm.mapState.calCrcOk, dark: dark)
            CrcCard(title: "CRC map (10248 B)", hex: vm.mapState.mapCrc, ok: vm.mapState.mapCrcOk, dark: dark)
        }
    }

    // MARK: - Picker tabel

    private var tablePicker: some View {
        Picker("Tabel", selection: $vm.selectedTable) {
            ForEach(MapTableId.allCases, id: \.self) { id in
                Text(id.title).tag(id)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 640)
        .help("Pilih tabel peta yang diedit")
    }

    // MARK: - Grid 21 × 61

    private var grid: some View {
        let table = vm.editedMap?.table(vm.selectedTable)
        let orig = vm.mapState.map?.table(vm.selectedTable)
        let columns: [GridItem] = [GridItem(.fixed(rowLabelW), spacing: 0)]
            + Array(repeating: GridItem(.fixed(cellW), spacing: 0), count: MapTable.cols)

        return ScrollView([.horizontal, .vertical]) {
            LazyVGrid(columns: columns, spacing: 0) {
                // header baris: sumbu
                VStack(spacing: 0) {
                    Text("TPS")
                        .font(.system(size: 7, weight: .semibold))
                    Text("RPM →")
                        .font(.system(size: 7))
                }
                .frame(width: rowLabelW, height: 26)
                .background(headerBg)

                // header kolom: nilai RPM
                ForEach(0..<MapTable.cols, id: \.self) { c in
                    Text(String(MapTable.rpmAt(c)))
                        .font(.system(size: 8, weight: .medium, design: .monospaced))
                        .frame(width: cellW, height: 26)
                        .background(headerBg)
                        .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                }

                // baris data
                ForEach(0..<MapTable.rows, id: \.self) { r in
                    Text("\(MapTable.tpsAt(r))%")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .frame(width: rowLabelW, height: cellH)
                        .background(headerBg)
                        .foregroundStyle(AppPalette.onSurfaceMuted(dark))

                    ForEach(0..<MapTable.cols, id: \.self) { c in
                        if let table {
                            cellView(r, c, table: table, original: orig)
                        } else {
                            Color.clear.frame(width: cellW, height: cellH)
                        }
                    }
                }
            }
            .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.outline(dark), lineWidth: 1))
    }

    private var headerBg: Color {
        dark ? Color.darkSurface.opacity(0.6) : Color.nomadBackground
    }

    private func cellView(_ r: Int, _ c: Int, table: MapTable, original: MapTable?) -> some View {
        let value = table.at(r, c)
        let norm = table.normalized(value)
        let selected = vm.selectedCell == MapCellSel(row: r, col: c)
        let dirty = original.map { $0.at(r, c) != value } ?? false
        let unit = table.id.unit.isEmpty ? "" : " \(table.id.unit)"

        return Text(table.format(value))
            .font(.system(size: 9, weight: selected ? .semibold : .regular, design: .monospaced))
            .frame(width: cellW, height: cellH)
            .background(HeatMap.color(norm))
            .foregroundStyle(Color(hex: 0x1C1917))
            .contentShape(Rectangle())
            .overlay {
                if selected {
                    Rectangle().stroke(Color.ocean, lineWidth: 2)
                } else {
                    Rectangle().stroke(Color.black.opacity(0.07), lineWidth: 0.5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if dirty {
                    Circle()
                        .fill(Color.errorRed)
                        .frame(width: 4, height: 4)
                        .padding(1)
                }
            }
            .onTapGesture {
                vm.selectedCell = MapCellSel(row: r, col: c)
            }
            .help("TPS \(MapTable.tpsAt(r))% × RPM \(MapTable.rpmAt(c)) = \(table.format(value))\(unit)")
    }

    // MARK: - Editor sel terpilih

    private var cellEditor: some View {
        HStack(spacing: 10) {
            if let sel = vm.selectedCell,
               let table = vm.editedMap?.table(vm.selectedTable)
            {
                Label(
                    "TPS \(MapTable.tpsAt(sel.row))% × RPM \(MapTable.rpmAt(sel.col))",
                    systemImage: "number.circle"
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppPalette.onSurface(dark))

                TextField("Nilai", text: $editBuffer)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    .onSubmit(applyEdit)

                Button("Terapkan", action: applyEdit)
                    .buttonStyle(.borderedProminent)
                    .disabled(Int(editBuffer.trimmingCharacters(in: .whitespaces)) == nil)

                Text(previewText(table))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))

                Spacer(minLength: 8)

                Text("Rentang \(table.id.valueRange.lowerBound)…\(table.id.valueRange.upperBound)")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            } else {
                Label("Klik salah satu sel untuk mengedit nilainya", systemImage: "hand.tap")
                    .font(.subheadline)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                Spacer(minLength: 8)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.outline(dark), lineWidth: 1))
    }

    private func previewText(_ table: MapTable) -> String {
        guard let v = Int(editBuffer.trimmingCharacters(in: .whitespaces)) else { return "—" }
        let clamped = min(max(v, table.id.valueRange.lowerBound), table.id.valueRange.upperBound)
        return "= \(table.format(clamped))\(table.id.unit.isEmpty ? "" : " \(table.id.unit)")"
    }

    private func applyEdit() {
        guard let sel = vm.selectedCell else { return }
        guard let raw = Int(editBuffer.trimmingCharacters(in: .whitespaces)) else { return }
        if let clamped = vm.setMapCell(sel, value: raw) {
            editBuffer = String(clamped)
        }
    }

    private func syncEditBuffer() {
        if let sel = vm.selectedCell,
           let v = vm.editedMap?.table(vm.selectedTable).map({ $0.at(sel.row, sel.col) })
        {
            editBuffer = String(v)
        } else {
            editBuffer = ""
        }
    }

    // MARK: - Fase status

    private var phaseText: String {
        if !vm.isConnected { return "Terputus" }
        return vm.mapState.phaseLabel
    }

    private var phaseIcon: String {
        if !vm.isConnected { return "wifi.slash" }
        return switch vm.mapState.phase {
        case .idle: "doc.text.magnifyingglass"
        case .requesting, .readingCal, .readingMap: "arrow.triangle.2.circlepath"
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var phaseTint: Color {
        if !vm.isConnected { return AppPalette.onSurfaceMuted(dark) }
        return switch vm.mapState.phase {
        case .idle: AppPalette.onSurfaceMuted(dark)
        case .requesting, .readingCal, .readingMap: AppPalette.info(dark)
        case .done: AppPalette.success(dark)
        case .failed: AppPalette.error(dark)
        }
    }
}

// MARK: - Kartu CRC (ikon + teks — tidak warna saja)

private struct CrcCard: View {
    let title: String
    let hex: String?
    let ok: Bool?
    let dark: Bool

    private var statusIcon: String {
        switch ok {
        case .some(true): "checkmark.circle.fill"
        case .some(false): "xmark.circle.fill"
        case .none: "questionmark.circle"
        }
    }

    private var statusText: String {
        switch ok {
        case .some(true): "Cocok — CRC STM32 lokal = ECU"
        case .some(false): "TIDAK cocok — data mungkin korup"
        case .none: "Belum diverifikasi"
        }
    }

    private var tint: Color {
        switch ok {
        case .some(true): AppPalette.success(dark)
        case .some(false): AppPalette.error(dark)
        case .none: AppPalette.onSurfaceMuted(dark)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            Text(hex ?? "—")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AppPalette.onSurface(dark))
            HStack(spacing: 4) {
                Image(systemName: statusIcon)
                    .imageScale(.small)
                Text(statusText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.caption)
            .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(tint.opacity(0.4), lineWidth: 1))
        .accessibilityLabel("\(title): \(hex ?? "kosong"), \(statusText)")
    }
}

// MARK: - Heatmap Ocean → Sand

enum HeatMap {
    /// Interpolasi RGB linear: 0 = Ocean `#0891B2` (rendah) → 1 = Sand `#D4A373` (tinggi).
    static func color(_ t: Double) -> Color {
        let k = min(max(t, 0), 1)
        let r = Double(0x08) + (Double(0xD4) - Double(0x08)) * k
        let g = Double(0x91) + (Double(0xA3) - Double(0x91)) * k
        let b = Double(0xB2) + (Double(0x73) - Double(0xB2)) * k
        return Color(red: r / 255, green: g / 255, blue: b / 255)
    }
}
#endif
