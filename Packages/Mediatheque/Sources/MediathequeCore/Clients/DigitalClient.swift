// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import BokehAPI
import Dependencies
import DependenciesMacros
import Foundation

/// Digital services: each `/modules/{slug}` returns the provider's SSO URL.
public enum DigitalService: String, CaseIterable, Sendable, Identifiable {
    case arteVod = "arte-vod"
    case cafeyn
    case izneo = "cvs2"
    case numilog
    case toutApprendre = "tout-apprendre"
    case eureka = "bibliondemand"

    public var id: String { rawValue }
}

@DependencyClient
public struct DigitalClient: Sendable {
    /// SSO URL, single-use and short-lived: resolve it at tap time, never in advance.
    /// ⚠️ It may contain personal data (Arte): never log it.
    public var target: @Sendable (_ service: DigitalService) async throws -> URL
    /// Web session cookies, to inject into a `WKWebView`.
    public var sessionCookies: @Sendable () async -> [HTTPCookie] = { [] }
}

extension DigitalClient: DependencyKey {
    /// The portal, unless the demo account is on (`DemoMode`): no portal session to hand over.
    public static var liveValue: DigitalClient {
        let portal = portalValue
        let demo = previewValue
        return DigitalClient(
            target: { service in try await DemoMode.pick(live: portal, demo: demo).target(service) },
            sessionCookies: { await DemoMode.pick(live: portal, demo: demo).sessionCookies() }
        )
    }

    static var portalValue: DigitalClient {
        @Dependency(\.httpClient) var http
        @Dependency(\.sessionManager) var session
        return DigitalClient(
            target: { service in
                try await session.perform {
                    let page = try await http.string(for: .digitalModule(service.rawValue))
                    guard let url = HTMLParsers.ssoTarget(in: page) else {
                        throw BokehError.unexpectedFormat("URL SSO introuvable pour \(service.rawValue)")
                    }
                    return url
                }
            },
            sessionCookies: { await http.sessionCookies() }
        )
    }

    public static let previewValue = DigitalClient(
        target: { _ in URL(string: "https://vod.mediatheque-numerique.com/")! },
        sessionCookies: { [] }
    )

    public static let testValue = DigitalClient()
}

extension DependencyValues {
    public var digitalClient: DigitalClient {
        get { self[DigitalClient.self] }
        set { self[DigitalClient.self] = newValue }
    }
}
