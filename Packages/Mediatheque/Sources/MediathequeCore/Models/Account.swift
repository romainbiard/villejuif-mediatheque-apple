// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import Foundation

public struct Patron: Hashable, Sendable, Codable {
    public struct Permissions: Hashable, Sendable, Codable {
        /// The whole account is suspended.
        public let blocked: Bool
        public let loanForbidden: Bool
        public let holdForbidden: Bool
        public let digitalResourcesForbidden: Bool

        public init(blocked: Bool = false, loanForbidden: Bool = false, holdForbidden: Bool, digitalResourcesForbidden: Bool) {
            self.blocked = blocked
            self.loanForbidden = loanForbidden
            self.holdForbidden = holdForbidden
            self.digitalResourcesForbidden = digitalResourcesForbidden
        }

        /// The patron saved in the keychain by an earlier version has no `blocked` nor `loanForbidden`:
        /// read without them rather than losing the signed-in patron.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            blocked = try container.decodeIfPresent(Bool.self, forKey: .blocked) ?? false
            loanForbidden = try container.decodeIfPresent(Bool.self, forKey: .loanForbidden) ?? false
            holdForbidden = try container.decode(Bool.self, forKey: .holdForbidden)
            digitalResourcesForbidden = try container.decode(Bool.self, forKey: .digitalResourcesForbidden)
        }
    }

    public struct Counters: Hashable, Sendable, Codable {
        public let loans: Int
        public let lateLoans: Int
        /// Holds that are ready for pickup.
        public let waitingToBePulled: Int
        /// Unpaid fees.
        public let debts: Int

        public init(loans: Int, lateLoans: Int, waitingToBePulled: Int, debts: Int = 0) {
            self.loans = loans
            self.lateLoans = lateLoans
            self.waitingToBePulled = waitingToBePulled
            self.debts = debts
        }

        /// Same as `Permissions`: `debts` is missing from a patron saved by an earlier version.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            loans = try container.decode(Int.self, forKey: .loans)
            lateLoans = try container.decode(Int.self, forKey: .lateLoans)
            waitingToBePulled = try container.decode(Int.self, forKey: .waitingToBePulled)
            debts = try container.decodeIfPresent(Int.self, forKey: .debts) ?? 0
        }
    }

    /// What the account can't do right now, worst first; empty when nothing is restricted.
    public var restrictions: [Restriction] {
        if permissions.blocked { return [.blocked] }
        var restrictions: [Restriction] = []
        if permissions.loanForbidden { restrictions.append(.loans) }
        if permissions.holdForbidden { restrictions.append(.holds) }
        if permissions.digitalResourcesForbidden { restrictions.append(.digital) }
        return restrictions
    }

    public enum Restriction: Hashable, Sendable {
        case blocked, loans, holds, digital
    }

    public let cardNumber: String
    public let firstName: String
    public let lastName: String
    public let email: String?
    public let phone: String?
    public let homeLibrary: Library?
    public let cardExpiry: Date?
    public let cardExpired: Bool
    public let cardAboutToExpire: Bool
    public let cardExpiresInDays: Int
    public let permissions: Permissions
    public let counters: Counters
    /// Message from the library, if there is one.
    public let message: String?
    public let hasUnreadMessage: Bool
    public var nickname: String?
    /// Postal address on one line. It can only be changed at the front desk.
    public var postalAddress: String?
    public var newsletterSubscribed = false

    public var displayName: String { "\(firstName) \(lastName.capitalized)" }
}

public struct Loan: Identifiable, Hashable, Sendable, Codable {
    /// `{idAbonné}_{idPrêt}`.
    public let id: String
    public let title: String
    public let author: String
    public let dueDate: Date
    public let library: Library?
    public let libraryName: String
    public let recordID: Int?
    public let coverURL: URL?

    public init(
        id: String, title: String, author: String, dueDate: Date, library: Library?,
        libraryName: String, recordID: Int?, coverURL: URL?
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.dueDate = dueDate
        self.library = library
        self.libraryName = libraryName
        self.recordID = recordID
        self.coverURL = coverURL
    }

    /// Patron identifier, prefix of the loan identifier (useful for the HTML routes).
    public var patronID: String { String(id.split(separator: "_").first ?? "") }

    public enum DueState: Hashable, Sendable {
        case late(days: Int)
        case dueSoon(days: Int)
        case onTime(days: Int)
    }

    /// Status relative to `now`, with "bientôt" at 7 days or less.
    public func dueState(now: Date, calendar: Calendar) -> DueState {
        let today = calendar.startOfDay(for: now)
        let due = calendar.startOfDay(for: dueDate)
        let days = calendar.dateComponents([.day], from: today, to: due).day ?? 0
        if days < 0 { return .late(days: -days) }
        if days <= 7 { return .dueSoon(days: days) }
        return .onTime(days: days)
    }
}

public struct Hold: Identifiable, Hashable, Sendable, Codable {
    public let id: String
    public let title: String
    /// Text from the site, e.g. "Pas disponible avant le 14/11/2026".
    public let statusText: String
    public let pickupLibrary: Library?
    public let pickupLibraryName: String
    public let recordID: Int?
    public let coverURL: URL?
    /// Position in the queue, read from the account HTML (missing from the API).
    public var rank: Int?

    /// Date read from the "Pas disponible avant le …" status.
    public var expectedDate: Date? { BokehDates.firstDate(in: statusText) }

    /// True when the document is waiting for the patron.
    public var isReadyForPickup: Bool {
        let status = statusText.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return status.contains("disponible") && !status.contains("pas disponible")
            || status.contains("a retirer") || status.contains("en attente de retrait")
    }
}

public enum RenewalResult: Hashable, Sendable {
    case renewed(loanID: Loan.ID, newDueDate: Date)
    case refused(loanID: Loan.ID)
}
