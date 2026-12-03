#!/usr/bin/env swift

import CoreBluetooth
import Foundation

/// Watches the Proximity BLE advertisement and prints a line when its
/// challenge token changes. Works with the v2 and v3 manufacturer payloads.
final class BroadcastWatcher: NSObject, CBCentralManagerDelegate {
    private var central: CBCentralManager!
    private var lastToken: String?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            central.scanForPeripherals(withServices: nil, options: [
                CBCentralManagerScanOptionAllowDuplicatesKey: true
            ])
        case .poweredOff:
            break
        case .unauthorized:
            break
        case .unsupported:
            break
        case .resetting, .unknown:
            break
        @unknown default:
            break
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi: NSNumber
    ) {
        let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let decoded = manufacturerData.flatMap(decode)
        guard let decoded else { return }

        guard decoded.token != lastToken else { return }
        lastToken = decoded.token
        print("IP: \(decoded.ip)  Port: \(decoded.port)  BLE token: \(decoded.token)")
        fflush(stdout)
    }

    private func decode(_ data: Data) -> (token: String, ip: String, port: Int)? {
        var bytes = [UInt8](data)

        // CoreBluetooth commonly returns the manufacturer payload without
        // the company ID; tolerate captures that include FFFF as well.
        if bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFF {
            bytes.removeFirst(2)
        }

        guard bytes.count >= 18,
              bytes[0] == 0x50, bytes[1] == 0x58, // "PX"
              bytes[2] == 0x02 || bytes[2] == 0x03,
              bytes[3] == 0x01 else { return nil } // challenge packet

        let expectedLength = bytes[2] == 0x03 ? 19 : 18
        guard bytes.count == expectedLength else { return nil }
        if bytes[2] == 0x03 && (bytes[18] & 0xFC) != 0 { return nil }

        let token = bytes[4..<12].map { String(format: "%02X", $0) }.joined()
        let ip = "\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])"
        let port = (Int(bytes[16]) << 8) | Int(bytes[17])
        guard port > 0 else { return nil }
        return (token, ip, port)
    }
}

// Keep the delegate alive for the lifetime of the run loop. CoreBluetooth's
// delegate reference is weak; without this, the watcher can be released
// immediately and no state/discovery callbacks are delivered.
let watcher = BroadcastWatcher()
withExtendedLifetime(watcher) {
    RunLoop.main.run()
}
