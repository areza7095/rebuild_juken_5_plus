#if os(macOS)
import SwiftUI
import JukenTransport

/// Tab Connect — pilih transport (Bluetooth SPP / WiFi TCP / USB Serial), lalu Connect.
struct ConnectScreen: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }
    private var connected: Bool {
        vm.status != .disconnected && vm.status != .error
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StatusCard(vm: vm)

                if vm.status == .connecting || vm.status == .handshaking {
                    SkeletonBox(height: 60)
                }

                // ---- transport ----
                SectionHeader(title: "Transport")
                Picker("Transport", selection: $vm.transportKind) {
                    ForEach(TransportKind.allCases) { k in
                        Label(k.label, systemImage: k.icon).tag(k)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                transportConfig

                // ---- aksi ----
                HStack(spacing: 10) {
                    if connected {
                        Button {
                            vm.disconnect()
                        } label: {
                            Label("Disconnect", systemImage: "xmark.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SandButtonStyle(danger: true))
                    } else {
                        Button {
                            vm.connect()
                        } label: {
                            Label("Connect", systemImage: "link")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SandButtonStyle())
                        .disabled(vm.status == .connecting)
                    }
                }
                .padding(.top, 4)

                Text("Konvensi: handshake otomatis 1B00 → 1B01, lalu live mode menyala sendiri (1617 → 160A).")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
            }
            .padding(18)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(AppPalette.background(dark))
    }

    // ------------------------------------------------------------- per jenis

    @ViewBuilder
    private var transportConfig: some View {
        switch vm.transportKind {
        case .bluetooth:
            bluetoothConfig
        case .wifi:
            wifiConfig
        case .serial:
            serialConfig
        }
    }

    private var bluetoothConfig: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Bluetooth SPP (modul ECU)")

            HStack(spacing: 8) {
                Picker("Perangkat", selection: $vm.selectedBTAddress) {
                    Text(vm.btDevices.isEmpty ? "— tidak ada perangkat pair —" : "Pilih perangkat…")
                        .tag("")
                    ForEach(vm.btDevices) { d in
                        Text("\(d.name)  ·  \(d.address)").tag(d.address)
                    }
                }
                .labelsHidden()

                Button {
                    vm.refreshDevices()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Pindai ulang perangkat pair")
            }

            if vm.btDevices.isEmpty {
                Label(
                    "Belum ada perangkat pair. Buka System Settings → Bluetooth, pair modul BT ECU (PIN umum: 1234 / 0000), lalu Refresh.",
                    systemImage: "exclamationmark.circle"
                )
                .font(.caption)
                .foregroundStyle(AppPalette.warning(dark))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("UUID: SPP standar 00001101… → fallback custom \(BluetoothTransport.brtCustomUUID.prefix(8))… (bukti ApplicationUpdater).")
                    .font(.caption)
                    .foregroundStyle(AppPalette.onSurfaceMuted(dark))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var wifiConfig: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Endpoint ECU (TCP)")
            HStack(spacing: 8) {
                TextField("IP", text: $vm.host)
                    .textFieldStyle(.roundedBorder)
                TextField("Port", text: $vm.portText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
            }
            Text("Default ECU: 192.168.2.6:80 — join dulu AP WiFi ECU (probe 0x00 dikirim otomatis).")
                .font(.caption)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
        }
    }

    private var serialConfig: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Port Serial USB (CH340 / PL2303)")
            HStack(spacing: 8) {
                Picker("Port", selection: $vm.selectedSerialPath) {
                    Text(vm.serialPorts.isEmpty ? "— tidak ada port —" : "Pilih port…")
                        .tag("")
                    ForEach(vm.serialPorts) { p in
                        Text(p.name).tag(p.path)
                    }
                }
                .labelsHidden()

                Button {
                    vm.refreshDevices()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Pindai ulang port serial")
            }
            Text("57600 8N1 + DTR (sama dgn app Windows). Varian cu.* diprioritaskan — tidak menunggu DCD.")
                .font(.caption)
                .foregroundStyle(AppPalette.onSurfaceMuted(dark))
        }
    }
}
#endif
