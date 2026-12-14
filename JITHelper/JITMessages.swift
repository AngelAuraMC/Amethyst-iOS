// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Codable messages shared by Amethyst and its JIT helper extension. Compiled into
/// both targets. Each travels as JSON in an extension request's item
/// (userInfo[itemKey]), to the helper and back.
struct AmethystJITRequest: Codable, Sendable {
    static let itemKey = "amethyst-jit-request"

    enum Operation: String, Codable, Sendable {
        /// Check LocalDevVPN and download, mount and verify the Developer Disk Image.
        case prepare
        /// Attach to `targetPID` and run the JIT script until it detaches.
        case enable
        case resetDDI
    }

    let operation: Operation
    let targetPID: Int32?
    let pairingData: Data?
    let scriptBase64: String?
    /// Run the script even when TXM is absent. nil means true.
    let forceScript: Bool?
    /// The port the device is currently advertising for RemotePairing. iOS picks
    /// a new one when it boots; nil means StikJIT's default.
    let rsdPort: UInt16?

    static func prepare(pairingData: Data, rsdPort: UInt16? = nil) -> AmethystJITRequest {
        AmethystJITRequest(operation: .prepare, targetPID: nil,
                       pairingData: pairingData, scriptBase64: nil, forceScript: nil, rsdPort: rsdPort)
    }

    static func enable(targetPID: Int32, pairingData: Data,
                       scriptBase64: String, forceScript: Bool? = nil, rsdPort: UInt16? = nil) -> AmethystJITRequest {
        AmethystJITRequest(operation: .enable, targetPID: targetPID,
                       pairingData: pairingData, scriptBase64: scriptBase64, forceScript: forceScript, rsdPort: rsdPort)
    }

    static var resetDDI: AmethystJITRequest {
        AmethystJITRequest(operation: .resetDDI, targetPID: nil,
                       pairingData: nil, scriptBase64: nil, forceScript: nil, rsdPort: nil)
    }

    struct Response: Codable, Sendable {
        static let itemKey = "amethyst-jit-response"
        let success: Bool
        let message: String
        let txmPresent: Bool?
    }
}
