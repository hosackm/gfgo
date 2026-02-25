import Foundation
import CoreBluetooth
import Network

let GF_SERVICE_UUID = CBUUID(string: "0000CDD0-0000-1000-8000-00805F9B34FB")
let GF_READ_UUID    = CBUUID(string: "0003CDD1-0000-1000-8000-00805F9B0131")
let GF_WRITE_UUID   = CBUUID(string: "0003CDD2-0000-1000-8000-00805F9B0131")

let GF_FRAME_LEN = 19

// MARK: - BLE Manager

class BLEManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {

    static let shared = BLEManager()

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var selectedPeripheral: CBPeripheral?

    private var readCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?

    /// Raw notification bytes from Grainfather -> send straight to TCP
    var onNotifyData: ((Data) -> Void)?

    /// Optional: state/log events (kept separate from raw byte stream)
    var onLog: ((String) -> Void)?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func startScan() {
        guard central.state == .poweredOn else {
            onLog?("Bluetooth not powered on")
            return
        }

        peripherals.removeAll()
        central.scanForPeripherals(withServices: [GF_SERVICE_UUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func stopScan() {
        guard central.isScanning else { return }
        central.stopScan()
    }

    func listDevices() -> [[String: String]] {
        peripherals.map { (uuid, p) in ["id": uuid.uuidString, "name": p.name ?? "Unknown"] }
    }

    func connect(to id: String) {
        guard let uuid = UUID(uuidString: id),
              let p = peripherals[uuid] else {
            onLog?("Unknown device id \(id)")
            return
        }
        selectedPeripheral = p
        central.connect(p, options: nil)
        onLog?("Connecting to \(id)…")
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        onLog?("Bluetooth state: \(central.state.rawValue)")
        if central.state == .poweredOn {
            startScan()
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String : Any],
        rssi RSSI: NSNumber
    ) {
        peripherals[peripheral.identifier] = peripheral
        onLog?("Found: \(peripheral.name ?? "Unknown") \(peripheral.identifier.uuidString)")

        if selectedPeripheral == nil {
            selectedPeripheral = peripheral
            central.stopScan()
            central.connect(peripheral, options: nil)
            onLog?("Auto-connecting to \(peripheral.identifier)")
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didConnect peripheral: CBPeripheral
    ) {
        peripheral.delegate = self
        peripheral.discoverServices([GF_SERVICE_UUID])
        onLog?("Connected; discovering services…")
    }

    // MARK: CBPeripheralDelegate

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverServices error: Error?
    ) {
        guard error == nil else {
            onLog?("Discover services error: \(error!)")
            return
        }
        guard let services = peripheral.services else { return }
        for s in services where s.uuid == GF_SERVICE_UUID {
            peripheral.discoverCharacteristics([GF_READ_UUID, GF_WRITE_UUID], for: s)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard error == nil else {
            onLog?("Discover chars error: \(error!)")
            return
        }
        guard let chars = service.characteristics else { return }
        for c in chars {
            if c.uuid == GF_READ_UUID {
                readCharacteristic = c
                peripheral.setNotifyValue(true, for: c)
                onLog?("Subscribed to notify characteristic")
            } else if c.uuid == GF_WRITE_UUID {
                writeCharacteristic = c
                onLog?("Write characteristic ready")
            }
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil else {
            onLog?("Notify error: \(error!)")
            return
        }
        guard let data = characteristic.value, !data.isEmpty else { return }

        // Forward raw bytes exactly as received.
        onNotifyData?(data)
    }

    /// Write one GF frame (exactly 19 bytes) to the BLE write characteristic.
    func writeFrame19(_ frame: Data) {
        guard frame.count == GF_FRAME_LEN else {
            onLog?("writeFrame19 called with \(frame.count) bytes (expected 19)")
            return
        }
        guard let p = selectedPeripheral, let wc = writeCharacteristic else {
            onLog?("Not connected / write char not ready")
            return
        }

        let writeType: CBCharacteristicWriteType = wc.properties.contains(.write)
            ? .withResponse
            : .withoutResponse

        p.writeValue(frame, for: wc, type: writeType)
    }
}

// MARK: - TCP “Serial” Bridge Server

class SerialBridgeServer {
    private let listener: NWListener
    private var connection: NWConnection?

    /// Buffer for inbound TCP bytes to be framed into 19-byte chunks.
    private var inbound = Data()

    init(port: UInt16) throws {
        listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)

        listener.newConnectionHandler = { [weak self] conn in
            guard let self = self else { return }

            // Only keep one client; replace existing if a new one connects.
            self.connection?.cancel()
            self.connection = conn
            self.setup(conn)
            conn.start(queue: .main)
        }

        listener.start(queue: .main)
    }

    private func setup(_ conn: NWConnection) {
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                print("TCP client connected")
            case .failed(let err):
                print("TCP failed:", err)
            case .cancelled:
                print("TCP cancelled")
            default:
                break
            }
        }
        receiveLoop(on: conn)
    }

    /// BLE -> TCP (raw)
    func sendRaw(_ data: Data) {
        guard let conn = connection else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    /// TCP -> BLE (buffer and frame into 19-byte writes)
    private func receiveLoop(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }

            if let data = data, !data.isEmpty {
                self.inbound.append(data)
                self.drainFramesToBLE()
            }

            if isComplete {
                print("TCP peer closed connection")
                conn.cancel()
                self.connection = nil
                self.inbound.removeAll(keepingCapacity: true)
                return
            }

            if let error = error {
                print("TCP receive error:", error)
                conn.cancel()
                self.connection = nil
                self.inbound.removeAll(keepingCapacity: true)
                return
            }

            self.receiveLoop(on: conn)
        }
    }

    private func drainFramesToBLE() {
        while inbound.count >= GF_FRAME_LEN {
            let frame = inbound.prefix(GF_FRAME_LEN)
            inbound.removeFirst(GF_FRAME_LEN)

            // Write to Grainfather exactly 19 bytes; your upstream can pad with 'Z' if desired.
            BLEManager.shared.writeFrame19(frame)
        }
    }
}

class BridgeUnix {

    private var serverFD: Int32 = -1
    private var clientFD: Int32 = -1
    private let socketPath: String
    private var inbound = Data()

    init(path: String) throws {
        self.socketPath = path

        unlink(path)

        serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard serverFD >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)

        try path.withCString { cstr in
            let length = strlen(cstr)
            let maxLen = MemoryLayout.size(ofValue: addr.sun_path)

            guard length < maxLen else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENAMETOOLONG))
            }

            memcpy(&addr.sun_path, cstr, length + 1)
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(serverFD, $0, addrLen)
            }
        }

        guard bindResult == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        guard listen(serverFD, 5) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        chmod(path, 0o600)

        DispatchQueue.global().async {
            self.acceptLoop()
        }
    }

    private func acceptLoop() {
        while true {
            let fd = accept(serverFD, nil, nil)
            if fd >= 0 {
                close(clientFD)
                clientFD = fd
                print("Unix client connected")
                receiveLoop()
            }
        }
    }

    private func receiveLoop() {
        var buffer = [UInt8](repeating: 0, count: 4096)

        while true {
            let count = read(clientFD, &buffer, buffer.count)
            if count > 0 {
                inbound.append(buffer, count: count)
                drainFramesToBLE()
            } else {
                close(clientFD)
                clientFD = -1
                inbound.removeAll(keepingCapacity: true)
                print("Unix client disconnected")
                return
            }
        }
    }

    func sendRaw(_ data: Data) {
        guard clientFD >= 0 else { return }
        data.withUnsafeBytes {
            _ = write(clientFD, $0.baseAddress!, data.count)
        }
    }

    private func drainFramesToBLE() {
        while inbound.count >= GF_FRAME_LEN {
            let frame = inbound.prefix(GF_FRAME_LEN)
            inbound.removeFirst(GF_FRAME_LEN)
            BLEManager.shared.writeFrame19(frame)
        }
    }

    deinit {
        if serverFD >= 0 { close(serverFD) }
        unlink(socketPath)
    }
}

@main
struct App {
    static func main() {
        do {
            // let server = try SerialBridgeServer(port: 9000)

            let path = "/tmp/grainfather.sock"
            let server = try BridgeUnix(path: path)

            // Register callbacks for ncoming bluetooth data and logging
            BLEManager.shared.onNotifyData = { data in server.sendRaw(data) }
            BLEManager.shared.onLog = { msg in print("[BLE]", msg) }
            BLEManager.shared.onLog?("Serial bridge listening on \(path)")
            RunLoop.main.run()
        } catch {
            fputs("Fatal: \(error)\n", stderr)
            exit(1)
        }
    }
}
