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
            // koordinat sel (TPS × RPM) berlaku sama di semua tabel — selection
            // dibiarkan, cukup muat ulang nilai editor (hemat 1× render ulang)
            syncEditBuffer()
        }
        .onChange(of: vm.mapState.readAtMs) { syncEditBuffer() }
    }

    // MARK: - Bar kontrol

    private var controlBar: some View {
        // dihitung SEKALI per render — sebelumnya `vm.mapDirtyRowCount` dipanggil
        // 5× di body dan tiap panggilan me-run diff seluruh 5 tabel (6400 sel).
        let dirty = vm.mapDirtyRowCount
        return HStack(spacing: 10) {
            Label(phaseText, systemImage: phaseIcon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(phaseTint)
                .lineLimit(1)

            if dirty > 0 {
                Label("\(dirty) baris berubah", systemImage: "pencil.circle.fill")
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

            if dirty > 0 {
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
            .disabled(!vm.isConnected || dirty == 0 || vm.mapState.isRunning)
            .help("Kirim baris yang berubah (2601/2602/2603/2605) lalu verifikasi CRC")
            .confirmationDialog(
                "Tulis \(dirty) baris ke ECU?",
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

    /// Grid dipisah jadi view sendiri + `EquatableView`: telemetri/log masuk tiap
    /// 500 ms saat streaming tidak ikut me-render ulang 1363 sel — SwiftUI
    /// melewati `body` selama tabel, hasil baca, dan sel terpilih tidak berubah.
    private var grid: some View {
        MapGridView(
            dark: dark,
            table: vm.editedMap?.table(vm.selectedTable),
            original: vm.mapState.map?.table(vm.selectedTable),
            selected: vm.selectedCell,
            onSelect: { vm.selectedCell = $0 }
        )
        .equatable()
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
        let fresh: String
        if let sel = vm.selectedCell,
           let v = vm.editedMap?.table(vm.selectedTable).map({ $0.at(sel.row, sel.col) })
        {
            fresh = String(v)
        } else {
            fresh = ""
        }
        // hanya tulis bila berubah — State yang ditulis ulang dengan nilai sama
        // tetap memicu render pass tambahan
        if editBuffer != fresh { editBuffer = fresh }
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

// MARK: - Grid 21 × 61 (view terpisah, Equatable)

/// Grid heatmap peta. Dipisah dari `MapScreen` dan dibuat `Equatable` supaya
/// update telemetri/log (tiap 500 ms saat streaming) tidak memaksa render ulang
/// seluruh sel — SwiftUI melewati `body` selama input tidak berubah.
struct MapGridView: View, Equatable {
    let dark: Bool
    /// Tabel hasil edit (nil = peta belum terbaca).
    let table: MapTable?
    /// Kondisi awal hasil baca — sumber penanda sel yang diedit.
    let original: MapTable?
    let selected: MapCellSel?
    let onSelect: (MapCellSel) -> Void

    /// `onSelect` sengaja tidak dibandingkan: closure-nya selalu menunjuk
    /// `AppViewModel` yang sama, jadi nilainya tidak pernah basi.
    ///
    /// `nonisolated` wajib — `View` diisolasi `@MainActor` di Swift 6 sehingga
    /// `==` ikut MainActor dan gagal memenuhi syarat `Equatable` yang nonisolated.
    /// Aman: yang dibaca cuma properti `let` bertipe Sendable (Bool, MapTable,
    /// MapCellSel) — aturan SE-0306 mengizinkan akses begini dari konteks nonisolated.
    nonisolated static func == (lhs: MapGridView, rhs: MapGridView) -> Bool {
        lhs.dark == rhs.dark
            && lhs.table == rhs.table
            && lhs.original == rhs.original
            && lhs.selected == rhs.selected
    }

    // dimensi sel (tetap — tidak ada layout change saat klik)
    private let cellW: CGFloat = 34
    private let cellH: CGFloat = 17
    private let rowLabelW: CGFloat = 36
    private let headH: CGFloat = 26

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            gridContent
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

    private var gridContent: some View {
        // rentang nilai dihitung SEKALI per render — versi lama memanggil
        // table.normalized() per sel, dan tiap panggilan memindai min+max
        // seluruh 1281 elemen (total ~3,3 juta operasi tiap render).
        let lo = table?.min ?? 0
        let hi = table?.max ?? 0
        let columns: [GridItem] = [GridItem(.fixed(rowLabelW), spacing: 0)]
            + Array(repeating: GridItem(.fixed(cellW), spacing: 0), count: MapTable.cols)

        return LazyVGrid(columns: columns, spacing: 0) {
            // pojok kiri atas: label sumbu
            VStack(spacing: 0) {
                Text("TPS").font(.system(size: 7, weight: .semibold))
                Text("RPM →").font(.system(size: 7))
            }
            .frame(width: rowLabelW, height: headH)
            .background(headerBg)
            .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            .help("Baris = TPS (%), kolom = RPM")

            // header kolom: nilai RPM
            ForEach(0..<MapTable.cols, id: \.self) { c in
                Text(String(MapTable.rpmAt(c)))
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .frame(width: cellW, height: headH)
                    .background(headerBg)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                    .help("RPM \(MapTable.rpmAt(c))")
            }

            // baris data
            ForEach(0..<MapTable.rows, id: \.self) { r in
                Text("\(MapTable.tpsAt(r))%")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .frame(width: rowLabelW, height: cellH)
                    .background(headerBg)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                    .help("TPS \(MapTable.tpsAt(r))%")

                ForEach(0..<MapTable.cols, id: \.self) { c in
                    cell(r, c, lo: lo, hi: hi)
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ r: Int, _ c: Int, lo: Int, hi: Int) -> some View {
        if let table {
            cellBody(r, c, table: table, lo: lo, hi: hi)
        } else {
            Color.clear.frame(width: cellW, height: cellH)
        }
    }

    private func cellBody(_ r: Int, _ c: Int, table: MapTable, lo: Int, hi: Int) -> some View {
        let value = table.at(r, c)
        let span = hi - lo
        let norm = span == 0 ? 0.5 : Double(value - lo) / Double(span)
        let isSelected = selected == MapCellSel(row: r, col: c)
        let dirty = original.map { $0.at(r, c) != value } ?? false

        // Catatan: `.help()` per sel dibuang sengaja — 1363 tooltip/tracking area
        // di macOS itu mahal dan jadi biaya utama lag saat render. Info sel
        // terpilih tetap tampil di panel editor di bawah grid.
        return Text(table.format(value))
            .font(.system(size: 9, weight: isSelected ? .semibold : .regular, design: .monospaced))
            .frame(width: cellW, height: cellH)
            .background(HeatMap.color(norm))
            .foregroundStyle(Color(hex: 0x1C1917))
            .contentShape(Rectangle())
            // satu overlay utk garis sel + titik "diubah" (dulu 2 modifier terpisah)
            .overlay {
                ZStack(alignment: .topTrailing) {
                    Rectangle().stroke(
                        isSelected ? Color.ocean : Color.black.opacity(0.07),
                        lineWidth: isSelected ? 2 : 0.5
                    )
                    if dirty {
                        Circle()
                            .fill(Color.errorRed)
                            .frame(width: 4, height: 4)
                            .padding(1)
                    }
                }
            }
            .onTapGesture { onSelect(MapCellSel(row: r, col: c)) }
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
