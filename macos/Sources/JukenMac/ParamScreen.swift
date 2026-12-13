#if os(macOS)
import SwiftUI
import JukenCore

/// Fase 3 — layar parameter: baca cal_t (`1501`), tampilkan 124 field di
/// 4 struct (ecu_pt/appl_t/Bike_ft/engine_pt) dengan pencarian + satuan,
/// edit 10 field ber-`opcode` SAVE_*, tulis `36xx;value` (BELUM terverifikasi),
/// lalu verifikasi diff hasil baca ulang cal_t.
struct ParamScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    @State private var searchText = ""
    @State private var groupFilter: ParamStruct?
    @State private var confirmWrite = false
    /// Buffer teks per field.id (termasuk ketikan yang belum valid).
    @State private var texts: [String: String] = [:]
    /// Pesan validasi per field.id (rentang/angka).
    @State private var fieldErrors: [String: String] = [:]

    private var dark: Bool { scheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            controlBar

            if vm.paramState.isRunning { progressCard }
            if vm.paramState.phase == .failed, let err = vm.paramState.error { failedCard(err) }
            if !vm.paramDiffs.isEmpty { diffCard }

            if vm.paramState.hasValues {
                if !vm.paramEdits.isEmpty { caveatBar }
                list
            } else if !vm.paramState.isRunning && vm.paramState.phase != .failed {
                idleCard
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppPalette.background(dark))
        .onChange(of: vm.paramState.readAtMs) { _, _ in
            // baca/verifikasi baru -> selaraskan buffer teks dgn nilai ECU terkini
            texts = vm.paramState.values.mapValues { String($0) }
            fieldErrors = [:]
        }
    }

    // MARK: - Bar kontrol

    private var controlBar: some View {
        let dirty = vm.paramEdits.count
        return HStack(spacing: 10) {
            Label(vm.paramState.phaseLabel, systemImage: phaseIcon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(phaseTint)
                .lineLimit(1)

            if dirty > 0 {
                Label("\(dirty) perubahan", systemImage: "pencil.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppPalette.warning(dark))
            }

            Spacer(minLength: 8)

            Picker("Struktur", selection: $groupFilter) {
                Text("Semua").tag(Optional<ParamStruct>.none)
                ForEach(ParamStruct.allCases, id: \.rawValue) { g in
                    Text(g.rawValue).tag(Optional(g))
                }
            }
            .pickerStyle(.menu)
            .frame(width: 138)
            .disabled(!vm.paramState.hasValues)

            TextField("Cari parameter…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 170)
                .disabled(!vm.paramState.hasValues)

            Button {
                vm.requestParamRead()
            } label: {
                Label(vm.paramState.hasValues ? "Baca Ulang" : "Baca Parameter",
                      systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(SandButtonStyle())
            .disabled(!vm.isConnected || vm.paramState.isRunning)
            .help("Unduh cal_t ECU (1501) — 1012 byte / 124 field")

            if dirty > 0 {
                Button {
                    vm.discardParamEdits()
                } label: {
                    Label("Buang Edit", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
            }

            Button {
                confirmWrite = true
            } label: {
                Label("Tulis ke ECU", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(SandButtonStyle(danger: true))
            .disabled(!vm.isConnected || dirty == 0 || vm.paramState.isRunning)
            .confirmationDialog(
                "Tulis \(dirty) parameter ke ECU?",
                isPresented: $confirmWrite
            ) {
                Button("Tulis ke ECU", role: .destructive) { vm.writeParamsToEcu() }
                Button("Batal", role: .cancel) {}
            } message: {
                Text("Frame 36xx;value belum terverifikasi di ECU asli. Setelah tulis, cal_t dibaca ulang untuk menampilkan diff verifikasi per field. Pastikan nilai aman untuk mesin.")
            }
        }
    }

    private var phaseIcon: String {
        switch vm.paramState.phase {
        case .idle: "slider.horizontal.3"
        case .reading: "arrow.triangle.2.circlepath"
        case .done: "checkmark.circle"
        case .failed: "xmark.circle"
        }
    }

    private var phaseTint: Color {
        switch vm.paramState.phase {
        case .idle: AppPalette.onSurfaceMuted(dark)
        case .reading: AppPalette.info(dark)
        case .done: AppPalette.success(dark)
        case .failed: AppPalette.error(dark)
        }
    }

    // MARK: - Kartu progres / gagal / awal

    private var progressCard: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(vm.paramState.phaseLabel)
                .font(.subheadline)
                .foregroundStyle(AppPalette.onSurface(dark))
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
        .accessibilityLabel("Progres baca parameter: \(vm.paramState.phaseLabel)")
    }

    private func failedCard(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(AppPalette.error(dark))
            VStack(alignment: .leading, spacing: 2) {
                Text("Baca parameter gagal")
                    .font(.headline)
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
            Spacer(minLength: 8)
            Button {
                vm.requestParamRead()
            } label: {
                Label("Coba Lagi", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.bordered)
            .disabled(!vm.isConnected || vm.paramState.isRunning)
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
            Label("Belum ada parameter terbaca", systemImage: "slider.horizontal.3")
                .font(.headline)
                .foregroundStyle(AppPalette.onSurface(dark))
            Text("Tekan Baca Parameter untuk mengunduh cal_t (1012 byte) — 124 field di 4 struct: ecu_pt, appl_t, Bike_ft, engine_pt.")
                .font(.subheadline)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            Text("Edit hanya 10 field ber-opcode SAVE_* (limiter, VVA, suhu kipas, idle, TPS, shift light, warm-up, fuel start, dwell). Setiap tulis diverifikasi dengan baca ulang cal_t.")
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

    // MARK: - Caveat tulis

    private var caveatBar: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppPalette.warning(dark))
            Text("Frame 36xx;value belum terverifikasi di ECU asli (hanya 360C;a;b;c yang terdokumentasi). Setiap tulis diverifikasi dengan baca ulang cal_t — lihat kartu Hasil Verifikasi.")
                .font(.caption)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.warning(dark).opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Kartu verifikasi (diff pasca-tulis)

    private var diffCard: some View {
        let diffs = vm.paramDiffs
        let okCount = diffs.filter(\.isOk).count
        let allOk = okCount == diffs.count
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: allOk ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .foregroundStyle(allOk ? AppPalette.success(dark) : AppPalette.error(dark))
                Text(allOk ? "Hasil verifikasi: semua cocok" : "Hasil verifikasi: ada yang tidak cocok")
                    .font(.headline)
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text("\(okCount)/\(diffs.count) field")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                Spacer(minLength: 8)
                Button {
                    vm.paramDiffs = []
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tutup hasil verifikasi")
            }

            ForEach(diffs) { d in diffRow(d) }

            if !allOk {
                Text("Nilai ECU tidak berubah — kemungkinan firmware tidak mengenali format frame ini (belum terverifikasi). Ulangi baca manual atau kembalikan nilai bila perlu.")
                    .font(.caption)
                    .foregroundStyle(AppPalette.warning(dark))
                    .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    (allOk ? AppPalette.success(dark) : AppPalette.error(dark)).opacity(0.45),
                    lineWidth: 1
                )
        )
    }

    private func diffRow(_ d: ParamDiff) -> some View {
        HStack(spacing: 8) {
            Image(systemName: d.isOk ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(d.isOk ? AppPalette.success(dark) : AppPalette.error(dark))
            Text(d.label)
                .font(.callout)
                .foregroundStyle(AppPalette.onSurface(dark))
            Spacer(minLength: 8)
            Text("\(d.oldValue) → \(d.expected)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            Text(d.isOk ? "cocok" : "ECU: \(d.actual) — tidak cocok")
                .font(.caption.weight(.medium))
                .foregroundStyle(d.isOk ? AppPalette.success(dark) : AppPalette.error(dark))
        }
    }

    // MARK: - Daftar field

    /// Hasil filter: per struct, sesuai pencarian + filter grup.
    private var filteredGroups: [ParamGroup] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        return ParamStruct.allCases.compactMap { g in
            guard groupFilter == nil || groupFilter == g else { return nil }
            let fs = ParamCatalog.fields(in: g).filter { f in
                q.isEmpty
                    || f.label.localizedCaseInsensitiveContains(q)
                    || f.name.localizedCaseInsensitiveContains(q)
                    || f.id.localizedCaseInsensitiveContains(q)
            }
            return fs.isEmpty ? nil : ParamGroup(group: g, fields: fs)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if filteredGroups.isEmpty {
                    Text("Tidak ada parameter cocok dengan \"\(searchText)\".")
                        .font(.subheadline)
                        .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                        .padding(14)
                }
                ForEach(filteredGroups) { g in
                    sectionHeader(g.group, count: g.fields.count)
                    ForEach(g.fields) { f in row(f) }
                }
            }
        }
        .background(AppPalette.surface(dark))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppPalette.outline(dark), lineWidth: 1)
        )
    }

    private func sectionHeader(_ g: ParamStruct, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(g.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppPalette.onSurface(dark))
            Text("\(count) field · base @\(g.base)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            Spacer(minLength: 0)
            if !vm.paramState.values.isEmpty {
                let readCount = vm.paramState.values.filter {
                    $0.key.hasPrefix(g.rawValue + ".")
                }.count
                Text("terbaca \(readCount)/\(count)")
                    .font(.caption2)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.background(dark))
    }

    private func row(_ f: ParamField) -> some View {
        let value = vm.paramState.values[f.id]
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(f.label)
                    .font(.callout)
                    .foregroundStyle(AppPalette.onSurface(dark))
                Text(f.name)
                    .font(.caption2.monospaced())
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
            .frame(maxWidth: 280, alignment: .leading)

            Spacer(minLength: 8)

            if f.isEditable {
                editableValue(f, value: value)
            } else {
                Text(value.map { String($0) } ?? "—")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(AppPalette.onSurface(dark))
                    .frame(minWidth: 56, alignment: .trailing)
                Text(f.unit.isEmpty ? " " : f.unit)
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                    .frame(width: 26, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.5)
        }
    }

    /// Nilai field editable: TextField + validasi rentang inline.
    /// `pencil` + teks "bisa diedit" — penanda jelas, bukan warna saja.
    private func editableValue(_ f: ParamField, value: Int?) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            HStack(spacing: 6) {
                TextField("nilai", text: textBinding(f))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 88)
                    .multilineTextAlignment(.trailing)
                Text(f.unit.isEmpty ? " " : f.unit)
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                    .frame(width: 26, alignment: .leading)
                Label("bisa diedit", systemImage: "pencil")
                    .font(.caption2)
                    .foregroundStyle(AppPalette.info(dark))
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
            }
            if let err = fieldErrors[f.id] {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(AppPalette.error(dark))
            } else if vm.paramEdits[f.id] != nil, let cur = value {
                Text("diubah dari \(cur)")
                    .font(.caption2)
                    .foregroundStyle(AppPalette.warning(dark))
            }
        }
    }

    // MARK: - Binding edit

    private func textBinding(_ f: ParamField) -> Binding<String> {
        Binding(
            get: { texts[f.id] ?? String(vm.paramState.values[f.id] ?? 0) },
            set: { commitText($0, for: f) }
        )
    }

    /// Parse + validasi ketikan; hanya angka valid dlm rentang yang jadi edit.
    private func commitText(_ raw: String, for f: ParamField) {
        texts[f.id] = raw
        let s = raw.trimmingCharacters(in: .whitespaces)
        let cur = vm.paramState.values[f.id] ?? 0
        guard let v = Int(s) else {
            fieldErrors[f.id] = s.isEmpty ? nil : "harus angka"
            vm.paramEdits[f.id] = nil
            return
        }
        if let r = f.range, !r.contains(v) {
            fieldErrors[f.id] = "harus \(r.lowerBound)…\(r.upperBound)"
            vm.paramEdits[f.id] = nil
            return
        }
        fieldErrors[f.id] = nil
        vm.paramEdits[f.id] = (v == cur) ? nil : v
    }
}

/// Grup hasil filter (tuple tidak bisa jadi keypath id ForEach).
private struct ParamGroup: Identifiable {
    let group: ParamStruct
    let fields: [ParamField]
    var id: String { group.rawValue }
}
#endif
