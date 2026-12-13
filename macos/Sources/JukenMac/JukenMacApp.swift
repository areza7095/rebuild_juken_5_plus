#if os(macOS)
import SwiftUI

/// Entry point app macOS — Juken 5 Plus (rebuild, full remap tool).
///
/// Build:
///  - pengembangan cepat di Mac: `swift run JukenMac`
///  - bundel .app + signing: xtool 2.0 (lihat README.md) atau Xcode
@main
struct JukenMacApp: App {
    @StateObject private var vm = AppViewModel()

    var body: some Scene {
        WindowGroup("Juken 5 Plus — ECU Remap") {
            ContentView(vm: vm)
                .frame(minWidth: 980, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandMenu("Connection") {
                Button(vm.isConnected ? "Disconnect" : "Connect") {
                    vm.isConnected ? vm.disconnect() : vm.connect()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Divider()

                Button("Start Live") { vm.startLive() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(!vm.isConnected)

                Button("Stop Live") { vm.stopLive() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(!vm.isConnected)
            }
        }
    }
}
#else
/// Stub agar target tetap compile di host Linux (untuk `swift build` penuh);
/// aplikasi hanya berjalan di macOS.
@main
struct JukenMacFallback {
    static func main() {
        print("JukenMac adalah aplikasi macOS — build di macOS (swift run) atau via xtool.")
    }
}
#endif
