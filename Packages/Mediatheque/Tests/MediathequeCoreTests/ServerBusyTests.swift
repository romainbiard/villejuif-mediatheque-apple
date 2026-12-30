// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import Foundation
import Synchronization
import Testing
import TestSupport
@testable import BokehAPI
@testable import MediathequeCore

/// The portal's database runs short of connections under load and prints MySQL's message as the
/// whole page, with a 200 status.
struct ServerBusyTests {
    static let tooManyConnections = PortalStub.Response.html(literal: "Too many connections")

    @Test func anOverloadedPortalIsRetriedOnceThenReported() async {
        let portal = PortalStub { _ in Self.tooManyConnections }
        let http = portal.makeHTTPClient()

        await #expect(throws: BokehError.serverBusy) { try await http.data(for: .account) }
        #expect(portal.count("/api/user/account") == 2)
    }

    @Test func theRetryGetsTheAnswerOnceTheSpikeIsOver() async throws {
        let portal = PortalStub { request in
            request.earlier.isEmpty ? Self.tooManyConnections : .json(literal: #"{"account":{}}"#)
        }

        let data = try await portal.makeHTTPClient().data(for: .account)

        #expect(String(decoding: data, as: UTF8.self) == #"{"account":{}}"#)
    }

    /// A POST may have been carried out before the portal failed: it's never sent twice.
    @Test func aPostIsNotRetried() async {
        let portal = PortalStub { _ in Self.tooManyConnections }

        await #expect(throws: BokehError.serverBusy) {
            try await portal.makeHTTPClient().data(for: .login(cardNumber: "0012345", password: "secret", csrfToken: "tok"))
        }
        #expect(portal.requests.count == 1)
    }

    @Test func throttlingStatusesCountAsOverloaded() async {
        let portal = PortalStub { _ in PortalStub.Response(status: 503, body: Data(), contentType: "text/html") }

        await #expect(throws: BokehError.serverBusy) { try await portal.makeHTTPClient().data(for: .account) }
    }

    /// A real page that merely mentions the words is not an overloaded answer.
    @Test func aLongPageMentioningTheMessageIsNotOverloaded() {
        let page = Data(("<html>" + String(repeating: "x", count: 2000) + "Too many connections</html>").utf8)
        #expect(!BokehError.isServerBusy(status: 200, body: page))
        #expect(BokehError.isServerBusy(status: 200, body: Data("SQLSTATE[HY000] [1040] Too many connections".utf8)))
    }

    @Test func theScreenSaysTheSiteIsOverloaded() {
        #expect(LoadError(BokehError.serverBusy) == .serverBusy)
        #expect(LoadError.serverBusy.title != LoadError.siteUnavailable.title)
        #expect(LoadError.serverBusy.title != LoadError.unreadableAnswer.title)
    }
}

struct RequestThrottlingTests {
    @Test func theLimiterRunsAtMostTwoAtATime() async throws {
        let limiter = ConcurrencyLimiter(limit: 2)
        // A shared reference: a local Mutex sent into each child task fails to build with Swift 6.2 (Xcode 26).
        let counts = Locked((running: 0, peak: 0))

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask {
                    try await limiter.run {
                        counts.withLock { $0.running += 1; $0.peak = max($0.peak, $0.running) }
                        try await Task.sleep(for: .milliseconds(20))
                        counts.withLock { $0.running -= 1 }
                    }
                }
            }
            try await group.waitForAll()
        }

        #expect(counts.withLock { $0.peak } == 2)
        #expect(counts.withLock { $0.running } == 0)
    }

    @Test func simultaneousCallersShareOneRequest() async throws {
        let shared = SharedRequest<Int>()
        let calls = Locked(0)
        let operation: @Sendable () async throws -> Int = {
            calls.withLock { $0 += 1 }
            try await Task.sleep(for: .milliseconds(50))
            return 42
        }

        async let first = shared.value(operation)
        async let second = shared.value(operation)
        let results = try await [first, second]

        #expect(results == [42, 42])
        #expect(calls.withLock { $0 } == 1)
        // Nothing is kept: a later call asks the portal again.
        _ = try await shared.value(operation)
        #expect(calls.withLock { $0 } == 2)
    }
}

/// A value shared between concurrent tasks.
private final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) {
        mutex = Mutex(value)
    }

    func withLock<Result: Sendable>(_ body: (inout sending Value) -> sending Result) -> sending Result {
        mutex.withLock(body)
    }
}

struct AccountRestrictionsTests {
    @Test func overdueItemsSuspendLoansAndHolds() {
        let patron = SampleData.patron.with(
            permissions: .init(loanForbidden: true, holdForbidden: true, digitalResourcesForbidden: false)
        )
        #expect(patron.restrictions == [.loans, .holds])
        #expect(SampleData.patron.restrictions.isEmpty)
    }

    @Test func aBlockedAccountSaysOnlyThat() {
        let patron = SampleData.patron.with(
            permissions: .init(blocked: true, loanForbidden: true, holdForbidden: true, digitalResourcesForbidden: true)
        )
        #expect(patron.restrictions == [.blocked])
    }

    @Test func thePortalFlagsAndFeesAreRead() throws {
        var json = try String(decoding: Fixture.data("account.json"), as: UTF8.self)
        json = json
            .replacingOccurrences(of: #""loan_forbidden":false"#, with: #""loan_forbidden":true"#)
            .replacingOccurrences(of: #""debts":0"#, with: #""debts":"2""#)
        let dto = try JSONDecoder().decode(AccountResponseDTO.self, from: Data(json.utf8)).account

        let patron = Patron(dto: dto)

        #expect(patron.permissions.loanForbidden)
        #expect(!patron.permissions.blocked)
        #expect(patron.counters.debts == 2)
    }

    /// The patron saved in the keychain by the previous version has none of the new fields:
    /// losing it would sign the patron out.
    @Test func aPatronSavedByThePreviousVersionStillLoads() throws {
        let data = try JSONEncoder().encode(SampleData.patron)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var permissions = try #require(object["permissions"] as? [String: Any])
        permissions.removeValue(forKey: "blocked")
        permissions.removeValue(forKey: "loanForbidden")
        object["permissions"] = permissions
        var counters = try #require(object["counters"] as? [String: Any])
        counters.removeValue(forKey: "debts")
        object["counters"] = counters

        let patron = try JSONDecoder().decode(Patron.self, from: JSONSerialization.data(withJSONObject: object))

        #expect(patron.restrictions.isEmpty)
        #expect(patron.counters.debts == 0)
    }
}

private extension Patron {
    func with(permissions: Permissions) -> Patron {
        Patron(
            cardNumber: cardNumber, firstName: firstName, lastName: lastName, email: email, phone: phone,
            homeLibrary: homeLibrary, cardExpiry: cardExpiry, cardExpired: cardExpired,
            cardAboutToExpire: cardAboutToExpire, cardExpiresInDays: cardExpiresInDays,
            permissions: permissions, counters: counters, message: message, hasUnreadMessage: hasUnreadMessage
        )
    }
}

/// Images from the portal need the same cookies as its pages: BunkerWeb redirects a request without
/// its cookie to `/challenge`.
struct PortalImageCookiesTests {
    @Test func imagesShareThePortalClientCookies() {
        #expect(PortalNetwork.imageSession.configuration.httpCookieStorage === HTTPClient.liveValue.cookieStorage)
        #expect(PortalNetwork.imageSession.configuration.httpAdditionalHeaders?["User-Agent"] as? String == PortalNetwork.userAgent)
    }
}
