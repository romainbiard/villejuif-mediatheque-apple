// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import Foundation
import Testing
@testable import BokehAPI

/// The strings Safari sent on iOS 27.2, read off the simulators: the app must send the same, byte for byte.
struct SafariUserAgentTests {
    static let iOS272 = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)

    @Test func iPhoneMatchesSafari() {
        #expect(SafariUserAgent.string(isPad: false, systemVersion: Self.iOS272)
            == "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2 Mobile/15E148 Safari/604.1")
    }

    @Test func iPadMatchesSafariDesktopClassBrowsing() {
        #expect(SafariUserAgent.string(isPad: true, systemVersion: Self.iOS272)
            == "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2 Safari/605.1.15")
    }

    @Test func versionFollowsTheSystem() {
        let userAgent = SafariUserAgent.string(isPad: false, systemVersion: .init(majorVersion: 27, minorVersion: 0, patchVersion: 1))
        #expect(userAgent.contains("Version/27.0.1 Mobile/15E148"))
    }

    @Test func thePortalClientSendsItByDefault() {
        #expect(HTTPClient.defaultUserAgent == SafariUserAgent.current)
        #expect(SafariUserAgent.current.hasPrefix("Mozilla/5.0 ("))
    }
}
