#if os(macOS)
import Foundation
import JukenCore

/// Deskriptor port serial USB untuk UI Connect.
public struct SerialPortDescriptor: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String   // /dev/cu.usbserial-XXXX
    public let name: String   // tampilan: "usbserial-XXXX"
    /// true untuk varian callout (cu.*) — tidak menunggu DCD, direkomendasikan di macOS.
    public let isCallout: Bool

    public init(path: String, name: String, isCallout: Bool) {
        self.path = path
        self.name = name
        self.isCallout = isCallout
    }
}

/// Transport USB serial (POSIX termios) — setara ReliableSerialPort app Windows
/// (8N1, DTR on, spec bagian 8.1). Driver CH340/PL2303 bawaan macOS modern.
///
/// Default baud 57600 (baud normal ECU); mode logger cepat 460800 lewat frame
/// `150d;1` + `setBaud(460800)` (ioctl `IOSSIOSPEED` — Darwin tidak punya
/// `B460800`), kembali dengan `150d;0` + `setBaud(57600)` (spec bagian 8.1).
public final class SerialTransport: BytePipe, @unchecked Sendable {
    public let path: String
    /// Baud saat ini (berubah lewat `setBaud` — mode logger cepat).
    public var baud: UInt32 {
        lock.lock(); defer { lock.unlock() }
        return currentBaud
    }

    public var endpointLabel: String { path.replacingOccurrences(of: "/dev/", with: "") }
    public var onBytes: (([UInt8]) -> Void)?
    public var onClosed: ((String) -> Void)?

    private let stateBox = LockedState()
    public var state: PipeState { stateBox.get }

    private let lock = NSLock()
    private var fd: Int32 = -1
    private var running = false
    private var readThread: Thread?
    private var currentBaud: UInt32

    public init(path: String, baud: UInt32 = 57600) {
        self.path = path
        self.currentBaud = baud
    }

    /// `_IOW('T', 2, speed_t)` — Darwin `IOSSIOSPEED`, memaksa baud arbitrer
    /// (mis. 460800) lewat ioctl. Macro ini tidak ter-import ke Swift,
    /// jadi dikonstantakan: IOC_IN(0x80000000) | 'T'(0x54)<<8 | 2 |
    /// sizeof(speed_t)=8 << 16. `speed_t` Darwin = `unsigned long` (8 byte).
    private static let iossiospeed: UInt = 0x8008_5402

    /// Ganti baud port yang sedang terbuka tanpa membuka ulang.
    ///
    /// 460800 (mode logger) via ioctl `IOSSIOSPEED`; baud standar via termios
    /// (`cfsetispeed/cfsetospeed` + `tcsetattr`) yang menimpa setting sebelumnya.
    /// - Returns: false bila port belum terhubung / ioctl termios gagal.
    public func setBaud(_ rate: UInt32) -> Bool {
        lock.lock()
        let handle = fd
        lock.unlock()
        guard handle >= 0, stateBox.get == .connected else { return false }

        if rate == 460800 {
            var speed = UInt(rate)   // speed_t = unsigned long (8 byte di Darwin)
            guard ioctl(handle, Self.iossiospeed, &speed) == 0 else { return false }
        } else {
            var tio = termios()
            guard tcgetattr(handle, &tio) == 0 else { return false }
            let s = Self.speedConstant(for: rate)
            cfsetispeed(&tio, s)
            cfsetospeed(&tio, s)
            guard tcsetattr(handle, TCSANOW, &tio) == 0 else { return false }
        }

        lock.lock()
        currentBaud = rate
        lock.unlock()
        return true
    }

    // -------------------------------------------------------------- discovery

    /// Pindai /dev untuk adaptor serial USB. Varian `cu.*` didahulukan (macOS:
    /// `tty.*` menunggu DCD saat open, bisa menyangkut).
    public static func listPorts() -> [SerialPortDescriptor] {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: "/dev") else { return [] }
        let markers = ["usbserial", "usbmodem", "wchusbserial", "SLAB_USBtoUART", "usbtool", "Repleo"]
        var callout: [SerialPortDescriptor] = []
        var dialin: [SerialPortDescriptor] = []
        for e in entries where e.hasPrefix("cu.") || e.hasPrefix("tty.") {
            let lower = e.lowercased()
            guard markers.contains(where: { lower.contains($0.lowercased()) }) else { continue }
            let isCallout = e.hasPrefix("cu.")
            let desc = SerialPortDescriptor(path: "/dev/\(e)", name: String(e.dropFirst(3)), isCallout: isCallout)
            if isCallout { callout.append(desc) } else { dialin.append(desc) }
        }
        return callout + dialin
    }

    // --------------------------------------------------------------- connect

    public func connect(completion: @escaping @Sendable (Bool) -> Void) {
        stateBox.set(.connecting)

        let handle = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard handle >= 0 else {
            stateBox.set(.closed("Tidak bisa membuka \(path) (errno \(errno))"))
            completion(false)
            return
        }
        // lepas O_NONBLOCK utk jalur baca terblokir-poll
        let flags = fcntl(handle, F_GETFL, 0)
        _ = fcntl(handle, F_SETFL, flags & ~O_NONBLOCK)

        guard configure(handle) else {
            close(handle)
            stateBox.set(.closed("Gagal konfigurasi termios \(path)"))
            completion(false)
            return
        }

        lock.lock()
        fd = handle
        running = true
        lock.unlock()
        stateBox.set(.connected)

        let thread = Thread { [weak self] in self?.readLoop() }
        thread.name = "juken.serial.read"
        thread.qualityOfService = .userInitiated
        readThread = thread
        thread.start()

        completion(true)
    }

    public func send(_ data: Data) {
        lock.lock(); let handle = fd; lock.unlock()
        guard handle >= 0, stateBox.get == .connected else { return }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard var ptr = raw.baseAddress else { return }
            var remaining = raw.count
            while remaining > 0 {
                let n = write(handle, ptr, remaining)
                if n > 0 {
                    ptr = ptr.advanced(by: n)
                    remaining -= n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return
                }
            }
        }
    }

    public func disconnect(notify: Bool) {
        lock.lock()
        let handle = fd
        fd = -1
        let wasRunning = running
        running = false
        lock.unlock()
        if handle >= 0 { close(handle) }
        stateBox.set(.idle)
        // readLoop akan berhenti sendiri (poll timeout + flag running)
        _ = wasRunning
        if notify { onClosed?("Terputus manual") }
    }

    // --------------------------------------------------------------- intern

    private func configure(_ handle: Int32) -> Bool {
        var tio = termios()
        guard tcgetattr(handle, &tio) == 0 else { return false }
        cfmakeraw(&tio)
        // 8N1 + receiver enable + ignore modem control lines (CREAD | CLOCAL)
        // tcflag_t = UInt di Darwin, UInt32 di Linux -> konversi eksplisit.
        tio.c_cflag |= tcflag_t(CS8 | CREAD | CLOCAL)
        let speed = Self.speedConstant(for: baud)
        cfsetispeed(&tio, speed)
        cfsetospeed(&tio, speed)
        // c_cc adalah tuple tetap di Darwin (bukan array) -> tulis lewat raw bytes.
        withUnsafeMutableBytes(of: &tio.c_cc) { cc in
            cc[Int(VMIN)] = 0
            cc[Int(VTIME)] = 0
        }
        guard tcsetattr(handle, TCSANOW, &tio) == 0 else { return false }
        // DTR + RTS menyala (app Windows: DTR = enabled, ReliableSerialPort IL_002C-IL_0057)
        var bits: Int32 = 0
        if ioctl(handle, UInt(TIOCMGET), &bits) == 0 {
            bits |= Int32(TIOCM_DTR | TIOCM_RTS)
            _ = ioctl(handle, UInt(TIOCMSET), &bits)
        }
        return true
    }

    private static func speedConstant(for baud: UInt32) -> speed_t {
        switch baud {
        case 9600: return speed_t(B9600)
        case 19200: return speed_t(B19200)
        case 38400: return speed_t(B38400)
        case 57600: return speed_t(B57600)
        case 115200: return speed_t(B115200)
        case 230400: return speed_t(B230400)
        // Darwin tidak mendefinisikan B460800 — mode logger 460800 (Fase 4)
        // akan pakai ioctl IOSSIOSPEED khusus, bukan termios biasa.
        default: return speed_t(B57600)
        }
    }

    private func readLoop() {
        while true {
            lock.lock()
            let handle = fd
            let active = running
            lock.unlock()
            guard active, handle >= 0 else { return }

            var pfd = pollfd(fd: handle, events: Int16(POLLIN), revents: 0)
            let n = poll(&pfd, 1, 200)  // 200 ms supaya disconnect bisa memutus loop
            if n < 0 {
                if errno == EINTR { continue }
                closeWithReason("poll gagal (errno \(errno))")
                return
            }
            if n == 0 { continue }
            if pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 {
                closeWithReason("Perangkat serial hilang (POLLHUP)")
                return
            }
            if pfd.revents & Int16(POLLIN) != 0 {
                var buf = [UInt8](repeating: 0, count: 4096)
                let r = read(handle, &buf, buf.count)
                if r > 0 {
                    onBytes?(Array(buf[0..<r]))
                } else if r == 0 {
                    closeWithReason("EOF dari serial")
                    return
                } else if errno != EINTR {
                    closeWithReason("read gagal (errno \(errno))")
                    return
                }
            }
        }
    }

    private func closeWithReason(_ reason: String) {
        lock.lock()
        let handle = fd
        fd = -1
        running = false
        lock.unlock()
        if handle >= 0 { close(handle) }
        stateBox.set(.closed(reason))
        onClosed?(reason)
    }
}
#endif
