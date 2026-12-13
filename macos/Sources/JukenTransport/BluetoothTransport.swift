#if canImport(IOBluetooth)
import Foundation
import IOBluetooth
import JukenCore

/// Deskriptor perangkat Bluetooth untuk UI Connect.
public struct BTDeviceDescriptor: Identifiable, Equatable, Sendable {
    public var id: String { address }
    public let address: String
    public let name: String
    public let connected: Bool

    public init(address: String, name: String, connected: Bool) {
        self.address = address
        self.name = name
        self.connected = connected
    }
}

/// Transport Bluetooth SPP (RFCOMM) ke modul BT ECU — spec bagian 8.3.
///
/// Fakta dari reverse-engineer:
///  - modul BT ECU = SPP classic (muncul sebagai virtual COM di Windows);
///  - UUID SPP standar `00001101-0000-1000-8000-00805F9B34FB` (service record 0x1101);
///  - UUID custom BRT `2DA0CC0E-1927-4CE8-A6BF-1B7DAF4BB9D4` (bukti ApplicationUpdater)
///    TIDAK dipakai utk lookup — IOBluetoothSDPUUID hanya punya init 16/32-bit;
///    gantinya scan channel RFCOMM 1...9 (modul SPP selalu channel kecil).
///
/// macOS: CoreBluetooth = BLE saja -> memakai framework **IOBluetooth RFCOMMChannel**.
/// Perangkat harus sudah di-pair di System Settings -> Bluetooth (atau pairing dipicu
/// oleh sistem saat koneksi dibuka).
public final class BluetoothTransport: NSObject, BytePipe {
    /// UUID SPP standar (16-bit 0x1101).
    public static let sppUUID16: UInt16 = 0x1101
    /// UUID custom BRT (bukti: ApplicationUpdater.SerialCommunication..ctor IL_000C-IL_0016).
    public static let brtCustomUUID = "2DA0CC0E-1927-4CE8-A6BF-1B7DAF4BB9D4"

    public let address: String
    public var endpointLabel: String { "BT \(address)" }
    public var onBytes: (([UInt8]) -> Void)?
    public var onClosed: ((String) -> Void)?

    private let stateBox = LockedState()
    public var state: PipeState { stateBox.get }

    private var channel: IOBluetoothRFCOMMChannel?
    private let lock = NSLock()

    public init(address: String) {
        self.address = address
        super.init()
    }

    // ------------------------------------------------------------ discovery

    /// Perangkat yang sudah di-pair (System Settings -> Bluetooth).
    public static func pairedDevices() -> [BTDeviceDescriptor] {
        guard let raw = IOBluetoothDevice.pairedDevices() else { return [] }
        var out: [BTDeviceDescriptor] = []
        for case let d as IOBluetoothDevice in raw {
            guard let addr = d.addressString else { continue }
            out.append(BTDeviceDescriptor(
                address: addr.uppercased(),
                name: d.name ?? addr.uppercased(),
                connected: d.isConnected()
            ))
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // -------------------------------------------------------------- connect

    public func connect(completion: @escaping (Bool) -> Void) {
        stateBox.set(.connecting)
        guard let device = IOBluetoothDevice(addressString: address) else {
            stateBox.set(.closed("Perangkat BT tidak ditemukan"))
            completion(false)
            return
        }

        // 1) cari RFCOMM channel dari service record SPP (0x1101).
        //    getServiceRecordForUUID HANYA membaca cache SDP yang sudah di-query —
        //    bila kosong, lanjut ke langkah 2 (scan channel).
        var candidates: [UInt8] = []
        if let id = Self.rfcommChannel(in: device, uuid16: Self.sppUUID16) {
            candidates.append(id)
        }
        // 2) fallback: scan channel 1...9 (modul SPP biasanya channel kecil).
        candidates.append(contentsOf: (1...9).filter { !candidates.contains($0) })

        for id in candidates {
            var ch: IOBluetoothRFCOMMChannel?
            // Signature asli (IOBluetoothDevice.h):
            //   - (IOReturn)openRFCOMMChannelSync:(IOBluetoothRFCOMMChannel **)
            //       rfcommChannel withChannelID:(BluetoothRFCOMMChannelID)channelID
            //       delegate:(id)channelDelegate;
            let status = device.openRFCOMMChannelSync(&ch, withChannelID: id, delegate: self)
            if status == kIOReturnSuccess, let ch {
                lock.lock(); channel = ch; lock.unlock()
                stateBox.set(.connected)
                completion(true)
                return
            }
        }
        stateBox.set(.closed("Gagal buka RFCOMM (belum pair? atau bukan modul SPP)"))
        completion(false)
    }

    public func send(_ data: Data) {
        lock.lock(); let ch = channel; lock.unlock()
        guard let ch, stateBox.get == .connected, !data.isEmpty else { return }
        // writeSync:length: membatasi per-pesan sebesar MTU -> pecah per chunk.
        // (Tidak ada writeData di IOBluetoothRFCOMMChannel.)
        var bytes = [UInt8](data)
        let mtu = max(1, Int(ch.getMTU()))
        var offset = 0
        while offset < bytes.count {
            let chunk = min(mtu, bytes.count - offset)
            let status: IOReturn = bytes.withUnsafeMutableBytes { buf in
                guard let base = buf.baseAddress else { return kIOReturnNoMemory }
                return ch.writeSync(base.advanced(by: offset), length: UInt16(chunk))
            }
            guard status == kIOReturnSuccess else { return }
            offset += chunk
        }
    }

    public func disconnect(notify: Bool) {
        lock.lock(); let ch = channel; channel = nil; lock.unlock()
        _ = ch?.closeChannel()
        stateBox.set(.idle)
        if notify { onClosed?("Terputus manual") }
    }

    // -------------------------------------------------------------- intern

    /// Cari RFCOMM channel ID dari service record SPP (cache SDP perangkat).
    /// Signature asli (IOBluetoothDevice.h / IOBluetoothSDPServiceRecord.h):
    ///   - (IOBluetoothSDPServiceRecord *)getServiceRecordForUUID:(IOBluetoothSDPUUID *);
    ///   - (IOReturn)getRFCOMMChannelID:(BluetoothRFCOMMChannelID *)rfcommChannelID;
    private static func rfcommChannel(in device: IOBluetoothDevice, uuid16: UInt16) -> UInt8? {
        let uuid = IOBluetoothSDPUUID(uuid16: uuid16)
        guard let record = device.getServiceRecordForUUID(uuid) else { return nil }
        var channelID: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess else { return nil }
        return channelID
    }

    private func close(reason: String, notify: Bool) {
        lock.lock(); let ch = channel; channel = nil; lock.unlock()
        _ = ch?.closeChannel()
        stateBox.set(.closed(reason))
        if notify { onClosed?(reason) }
    }
}

// MARK: - IOBluetoothRFCOMMChannelDelegate

extension BluetoothTransport: IOBluetoothRFCOMMChannelDelegate {
    @objc public func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        data: UnsafeMutableRawPointer!,
        length: Int
    ) {
        guard let data, length > 0 else { return }
        let buf = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: length)
        onBytes?(Array(buf))
    }

    @objc public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        close(reason: "Bluetooth channel tertutup", notify: true)
    }
}
#endif
