// swift-tools-version:6.0
// Juken 5 Plus — macOS (full remap tool, SwiftUI native).
//
// Sumber kebenaran protokol: ../docs/opcodes.json + ../docs/en/juken5-protocol-spec.md.
// Konvensi monorepo: docs/ = source of truth; transport dipisah dari protokol.
//
// - `swift test` (Linux/WSL) hanya membutuhkan JukenCore (murni, tanpa API Apple).
// - Target Apple (JukenTransport/JukenMac) di-guard #if os(macOS) / #if canImport(...)
//   agar package tetap compile di host Linux untuk unit test.
import PackageDescription

let package = Package(
    name: "JukenMac",
    platforms: [
        .macOS(.v14),
    ],
    targets: [
        // Protokol ECU murni: frame, dispatch, CRC, sesi live, bulk — tanpa UI/transport.
        .target(
            name: "JukenCore",
            path: "Sources/JukenCore"
        ),
        // Transport macOS: Bluetooth SPP (IOBluetooth RFCOMM), WiFi TCP (Network),
        // USB serial (POSIX termios).
        .target(
            name: "JukenTransport",
            dependencies: ["JukenCore"],
            path: "Sources/JukenTransport"
        ),
        // Aplikasi SwiftUI.
        .executableTarget(
            name: "JukenMac",
            dependencies: ["JukenCore", "JukenTransport"],
            path: "Sources/JukenMac"
        ),
        // Unit test protokol — golden vectors dari spesifikasi (jalur Linux/WSL).
        .testTarget(
            name: "JukenCoreTests",
            dependencies: ["JukenCore"],
            path: "Tests/JukenCoreTests"
        ),
    ]
)
