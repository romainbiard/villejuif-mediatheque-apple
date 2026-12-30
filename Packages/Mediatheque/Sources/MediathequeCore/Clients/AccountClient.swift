// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import BokehAPI
import Dependencies
import DependenciesMacros
import Foundation

/// Hold request: the pickup form to submit and the locations offered.
public struct HoldRequest: Hashable, Sendable {
    public let pickupPath: String
    public let pickupLibraries: [Library]
    public let defaultPickup: Library?

    public init(pickupPath: String, pickupLibraries: [Library], defaultPickup: Library?) {
        self.pickupPath = pickupPath
        self.pickupLibraries = pickupLibraries
        self.defaultPickup = defaultPickup
    }
}

public enum HoldError: Error, Equatable, Sendable {
    case notHoldable
    case refused(message: String)
}

/// Patron account. Every call goes through `SessionManager.perform`,
/// which reopens the session if it has expired.
@DependencyClient
public struct AccountClient: Sendable {
    public var patron: @Sendable () async throws -> Patron
    public var loans: @Sendable () async throws -> [Loan]
    public var holds: @Sendable () async throws -> [Hold]
    /// The site doesn't say whether a loan can be renewed: we try, then compare the dates.
    public var renew: @Sendable (_ loanIDs: [Loan.ID]) async throws -> [RenewalResult]
    public var cancelHold: @Sendable (_ holdID: Hold.ID) async throws -> Void
    public var prepareHold: @Sendable (_ recordID: Int) async throws -> HoldRequest
    /// Returns the site's confirmation message.
    public var placeHold: @Sendable (_ request: HoldRequest, _ pickup: Library) async throws -> String
}

extension AccountClient: DependencyKey {
    /// The portal, unless the demo account is on (`DemoMode`): the preview account, dated today.
    public static var liveValue: AccountClient {
        let portal = portalValue
        let demo = demoValue
        return AccountClient(
            patron: { try await DemoMode.pick(live: portal, demo: demo).patron() },
            loans: { try await DemoMode.pick(live: portal, demo: demo).loans() },
            holds: { try await DemoMode.pick(live: portal, demo: demo).holds() },
            renew: { ids in try await DemoMode.pick(live: portal, demo: demo).renew(ids) },
            cancelHold: { id in try await DemoMode.pick(live: portal, demo: demo).cancelHold(id) },
            prepareHold: { recordID in try await DemoMode.pick(live: portal, demo: demo).prepareHold(recordID) },
            placeHold: { request, pickup in try await DemoMode.pick(live: portal, demo: demo).placeHold(request, pickup) }
        )
    }

    static var portalValue: AccountClient {
        @Dependency(\.httpClient) var http
        @Dependency(\.sessionManager) var session

        // The account home, its sync and the iPad columns can ask for the same list at the same
        // moment: they share one request to the portal.
        let sharedLoans = SharedRequest<[Loan]>()
        let sharedHolds = SharedRequest<[Hold]>()

        @Sendable func fetchLoansNow() async throws -> [Loan] {
            try await session.perform {
                try await http.decode(LoansResponseDTO.self, from: .loans).loans.compactMap(Loan.init(dto:))
            }
        }

        @Sendable func fetchLoans() async throws -> [Loan] {
            try await sharedLoans.value(fetchLoansNow)
        }

        return AccountClient(
            patron: {
                try await session.perform {
                    try await Patron(dto: http.decode(AccountResponseDTO.self, from: .account).account)
                }
            },
            loans: fetchLoans,
            holds: {
                try await sharedHolds.value {
                    try await session.perform {
                        let dtos = try await http.decode(HoldsResponseDTO.self, from: .holds).holds
                        guard let patronID = dtos.first?.id.split(separator: "_").first else { return [] }
                        // The rank only exists in the HTML; we do without it if it can't be read.
                        let ranks = await (try? HTMLParsers.holdRanks(in: http.string(for: .holdsPage(patronID: String(patronID))))) ?? []
                        return dtos.enumerated().map { index, dto in
                            Hold(dto: dto, rank: ranks.indices.contains(index) ? ranks[index] : nil)
                        }
                    }
                }
            },
            renew: { loanIDs in
                guard let patronID = loanIDs.first?.split(separator: "_").first else { return [] }
                let before = try await Dictionary(uniqueKeysWithValues: fetchLoans().map { ($0.id, $0.dueDate) })
                _ = try await session.perform {
                    try await http.data(for: .renewLoans(patronID: String(patronID), loanIDs: loanIDs))
                }
                // Not shared: a request started before the renewal would still show the old due dates.
                let after = try await Dictionary(uniqueKeysWithValues: fetchLoansNow().map { ($0.id, $0.dueDate) })
                return loanIDs.map { id in
                    if let newDue = after[id], let oldDue = before[id], newDue > oldDue {
                        return .renewed(loanID: id, newDueDate: newDue)
                    }
                    return .refused(loanID: id)
                }
            },
            cancelHold: { holdID in
                _ = try await session.perform { try await http.data(for: .cancelHold(holdID: holdID)) }
            },
            prepareHold: { recordID in
                try await session.perform {
                    let options = try await http.decode(PopupDTO.self, from: .holdOptions(recordID: recordID))
                    let paths = try HTMLParsers.holdPickupPaths(in: options.content)
                    // The "on_record" link places a hold on the record (first copy to come back).
                    guard let path = paths.first(where: { $0.contains("on_record") }) ?? paths.first else {
                        throw HoldError.notHoldable
                    }
                    let form = try await http.decode(PopupDTO.self, from: .pickupForm(path: path))
                    let pickups = try HTMLParsers.pickupOptions(in: form.content)
                    return HoldRequest(
                        pickupPath: path,
                        pickupLibraries: pickups.compactMap { Library(rawValue: $0.code) },
                        defaultPickup: pickups.first(where: \.isSelected).flatMap { Library(rawValue: $0.code) }
                    )
                }
            },
            placeHold: { request, pickup in
                try await session.perform {
                    let popup = try await http.decode(
                        PopupDTO.self,
                        from: .submitPickup(path: request.pickupPath, pickupLibraryCode: pickup.code)
                    )
                    let message = popup.content
                        .replacingOccurrences(of: "<br>", with: "\n")
                        .replacing(/<[^>]+>/, with: "")
                    guard message.localizedCaseInsensitiveContains("enregistrée") else {
                        throw HoldError.refused(message: message)
                    }
                    return message
                }
            }
        )
    }

    public static let previewValue = AccountClient(
        patron: { SampleData.patron },
        loans: { SampleData.loans },
        holds: { SampleData.holds },
        renew: { ids in ids.map { .renewed(loanID: $0, newDueDate: Date().addingTimeInterval(21 * 86_400)) } },
        cancelHold: { _ in },
        prepareHold: { _ in
            HoldRequest(pickupPath: "preview", pickupLibraries: Library.allCases, defaultPickup: .pulpNord)
        },
        placeHold: { _, pickup in "Votre réservation est enregistrée.\nRetrait à \(pickup.shortName)." }
    )

    /// The demo account: the preview one, with its dates moved to today.
    static var demoValue: AccountClient {
        var demo = previewValue
        demo.patron = { DemoData.patron() }
        demo.loans = { DemoData.loans() }
        demo.holds = { DemoData.holds() }
        return demo
    }

    public static let testValue = AccountClient()
}

extension DependencyValues {
    public var accountClient: AccountClient {
        get { self[AccountClient.self] }
        set { self[AccountClient.self] = newValue }
    }
}
