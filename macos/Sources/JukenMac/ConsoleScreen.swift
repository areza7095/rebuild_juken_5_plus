#if os(macOS)
import SwiftUI
import Foundation

/// Tab Console — log TX/RX mentah + pengirim frame manual
/// (alat validasi protokol against ECU, sama dgn tab Console Android/iOS).
struct ConsoleScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    @State private var input: String = ""
    @State private var autoScroll: Bool = true

    private var dark: Bool { scheme == .dark }

    private static let bottomID = "console-bottom"

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            logList
            Divider()
            inputBar
        }
        .background(AppPalette.background(dark))
    }

    // -------------------------------------------------------------- toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text("Console")
                .font(.headline)
                .foregroundStyle(AppPalette.onSurface(dark))

            Spacer()

            // frame cepat (handshake + status + live)
            ForEach(["1B00", "4605", "160A", "160B"], id: \.self) { f in
                Button {
                    vm.sendRaw(f)
                } label: {
                    Text(f)
                        .font(.caption.monospaced())
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Kirim frame \(f)")
            }

            Toggle(isOn: $autoScroll) {
                Label("Auto-scroll", systemImage: "arrow.down.to.line")
                    .labelStyle(.iconOnly)
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Auto-scroll ke bawah")

            Button {
                vm.clearLog()
            } label: {
                Label("Bersihkan", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Bersihkan log (⌘K)")
            .keyboardShortcut("k", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AppPalette.surface(dark))
    }

    // ---------------------------------------------------------------- log

    private var logList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if vm.log.isEmpty {
                        Text("Belum ada lalu lintas frame. Hubungkan ECU lalu teks TX/RX akan muncul di sini.")
                            .font(.subheadline)
                            .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                            .padding(20)
                    }
                    ForEach(vm.log) { line in
                        LogRow(line: line, dark: dark)
                            .id(line.id)
                    }
                    Color.clear.frame(height: 1).id(Self.bottomID)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: vm.log.count) {
                guard autoScroll else { return }
                if let last = vm.log.last {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------- input

    private var inputBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right.circle")
                .foregroundStyle(Color.sand)
            TextField("Frame mentah — mis. 1602;0;5", text: $input)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .onSubmit(send)
            Button("Kirim", action: send)
                .buttonStyle(SandButtonStyle())
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppPalette.surface(dark))
    }

    private func send() {
        vm.sendRaw(input)
        input = ""
    }
}

// MARK: - Baris log

private struct LogRow: View {
    let line: LogLine
    let dark: Bool

    private var time: String {
        let d = Date(timeIntervalSince1970: Double(line.timeMs) / 1000)
        return Self.formatter.string(from: d)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private var icon: String {
        switch line.dir {
        case .tx: "arrow.up.circle"
        case .rx: "arrow.down.circle"
        case .info: "info.circle"
        }
    }

    private var tint: Color {
        switch line.dir {
        case .tx: .sand
        case .rx: AppPalette.info(dark)
        case .info: AppPalette.onSurfaceMuted(dark)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(time)
                .font(.caption2.monospaced())
                .foregroundStyle(AppPalette.onSurfaceMuted(dark).opacity(0.8))
                .frame(width: 84, alignment: .leading)

            Image(systemName: icon)
                .imageScale(.small)
                .foregroundStyle(tint)
                .frame(width: 16)

            Text(line.text)
                .font(.callout.monospaced())
                .foregroundStyle(line.dir == .info ? AppPalette.onSurfaceMuted(dark) : AppPalette.onSurface(dark))
                .textSelection(.enabled)

            Spacer(minLength: 0)
        }
    }
}
#endif
