#if os(macOS)
import SwiftUI

/// Shell aplikasi: NavigationSplitView ala Finder/Xcode (sidebar + detail),
/// toolbar berisi pill status koneksi. Tampilan native macOS — bukan tab WinForms.
struct ContentView: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    var body: some View {
        // init(sidebar:detail:) — selection cukup di List (navigationSplitView
        // selection binding tidak wajib untuk 2 kolom driven by state).
        NavigationSplitView {
            List(SidebarRoute.allCases, selection: $vm.route.optionalSelection) { route in
                SidebarRow(route: route)
                    .tag(route)
                    .disabled(!route.available)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 208)
            .background(AppPalette.background(dark))
        } detail: {
            detail
                .background(AppPalette.background(dark))
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                StatusPill(vm: vm)
                if vm.isConnected {
                    if vm.status == .streaming || vm.status == .liveRequested {
                        Button {
                            vm.stopLive()
                        } label: {
                            Label("Stop Live", systemImage: "stop.fill")
                        }
                        .help("Stop live mode (160B)")
                    } else {
                        Button {
                            vm.startLive()
                        } label: {
                            Label("Start Live", systemImage: "play.fill")
                        }
                        .help("Start live mode (1617 → 160A)")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch vm.route {
        case .connect: ConnectScreen(vm: vm)
        case .live: LiveScreen(vm: vm)
        case .console: ConsoleScreen(vm: vm)
        case .map, .params, .logger: ComingSoon(route: vm.route)
        }
    }
}

// MARK: - Bridge selection opsional

extension Binding where Value: Hashable {
    /// API selection SwiftUI (`NavigationSplitView`/`List`) menerima `Binding<T?>`;
    /// bridge dari binding non-optional tanpa mengubah state di ViewModel.
    var optionalSelection: Binding<Value?> {
        Binding<Value?>(
            get: { self.wrappedValue },
            set: { if let v = $0 { self.wrappedValue = v } }
        )
    }
}

// MARK: - Sidebar

private struct SidebarRow: View {
    let route: SidebarRoute
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    var body: some View {
        HStack(spacing: 8) {
            Label(route.label, systemImage: route.icon)
                .labelStyle(.titleAndIcon)
            Spacer(minLength: 6)
            if !route.available {
                Text("Segera")
                    .font(.caption2)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                Image(systemName: "clock")
                    .imageScale(.small)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
        }
    }
}

// MARK: - Placeholder fase berikutnya

private struct ComingSoon: View {
    let route: SidebarRoute
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: route.icon)
                .font(.system(size: 44))
                .foregroundStyle(Color.sand)
            Text("\(route.label) — Fase berikutnya")
                .font(.title2.weight(.semibold))
                .foregroundStyle(AppPalette.onSurface(dark))
            Text(phaseNote)
                .font(.subheadline)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppPalette.background(dark))
    }

    private var phaseNote: String {
        switch route {
        case .map:
            "Baca/tulis map ECU (bulk #B1#/#B2# + CRC32 STM32) dan editor grid 21 TPS × 61 RPM."
        case .params:
            "Editor parameter ECU (ecu_pt/appl_t/Bike_ft/engine_pt) — simpan via opcode 0x36xx."
        case .logger:
            "Baca data logger (#B3#, record 28 byte), viewer tabel/chart, export CSV."
        default:
            "Segera."
        }
    }
}
#endif
