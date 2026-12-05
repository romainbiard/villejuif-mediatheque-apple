// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import Foundation

/// The `User-Agent` Safari sends on this device, byte for byte: the portal tunes its pages to it.
///
/// Measured in Safari on iOS 27.2 (iPhone and iPad simulators):
/// - iPhone: `Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2 Mobile/15E148 Safari/604.1`
/// - iPad (desktop-class browsing, the default): `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2
/// Safari/605.1.15`
///
/// Only `Version/` follows the system. The OS versions are frozen by Safari (`18_7`, `10_15_7`),
/// as are the WebKit and `Mobile/` tokens: re-measure them if a new iOS changes the format.
public enum SafariUserAgent {
    public static let current = string(isPad: isPad, systemVersion: ProcessInfo.processInfo.operatingSystemVersion)

    public static func string(isPad: Bool, systemVersion: OperatingSystemVersion) -> String {
        var version = "\(systemVersion.majorVersion).\(systemVersion.minorVersion)"
        if systemVersion.patchVersion > 0 { version += ".\(systemVersion.patchVersion)" }
        return isPad
            ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"
            : "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Mobile/15E148 Safari/604.1"
    }

    /// From the hardware model, readable off the main actor (unlike `UIDevice`).
    private static var isPad: Bool {
        #if targetEnvironment(simulator)
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        #else
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        let model = String(decoding: machine.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #endif
        return model.hasPrefix("iPad")
    }
}
