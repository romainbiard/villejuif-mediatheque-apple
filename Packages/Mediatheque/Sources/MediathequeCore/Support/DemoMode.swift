// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import Foundation
import Synchronization

/// Demo account, for App Review and TestFlight testers without a library card: signing in with
/// `DEMO` / `demo` opens the fictional account of the previews (Camille Martin) instead of the portal.
///
/// - Account actions (renew, hold, selections, reviews…) answer like the previews: nothing reaches the
///   portal, and no real account is touched.
/// - The catalog, the agenda and the opening hours stay live: they are public.
/// - Nothing is saved in the keychain: the demo ends with sign-out or when the app quits.
public enum DemoMode {
    public static let cardNumber = "DEMO"
    public static let password = "demo"

    private static let state = Mutex(false)

    public static var isActive: Bool {
        state.withLock { $0 }
    }

    static func setActive(_ isActive: Bool) {
        state.withLock { $0 = isActive }
    }

    /// The card number ignores case and surrounding spaces, as typed on a phone; the password is exact.
    public static func matches(_ credentials: Credentials) -> Bool {
        credentials.cardNumber.trimmingCharacters(in: .whitespaces).uppercased() == cardNumber
            && credentials.password == password
    }

    /// The demo implementation while the demo is on, the real one otherwise. Read at each call:
    /// the demo starts and ends while the app runs.
    static func pick<Client>(live: Client, demo: Client) -> Client {
        isActive ? demo : live
    }
}

/// The preview account, with its dates moved to today: the sample data was written for
/// 1 November 2026, and the same loans seen months later would all be long overdue.
enum DemoData {
    static let referenceDay = SampleData.day(2026, 11, 1)

    static func patron(now: Date = .now) -> Patron {
        let sample = SampleData.patron
        let expiry = sample.cardExpiry.map { shifted($0, now: now) }
        let daysLeft = expiry.map { calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: $0).day ?? 0 }
        return Patron(
            cardNumber: sample.cardNumber, firstName: sample.firstName, lastName: sample.lastName,
            email: sample.email, phone: sample.phone, homeLibrary: sample.homeLibrary,
            cardExpiry: expiry, cardExpired: false, cardAboutToExpire: false,
            cardExpiresInDays: daysLeft ?? sample.cardExpiresInDays,
            permissions: sample.permissions, counters: sample.counters,
            message: sample.message, hasUnreadMessage: sample.hasUnreadMessage
        )
    }

    static func loans(now: Date = .now) -> [Loan] {
        SampleData.loans.map { loan in
            Loan(
                id: loan.id, title: loan.title, author: loan.author, dueDate: shifted(loan.dueDate, now: now),
                library: loan.library, libraryName: loan.libraryName, recordID: loan.recordID, coverURL: loan.coverURL
            )
        }
    }

    static func holds(now: Date = .now) -> [Hold] {
        SampleData.holds.map { hold in
            Hold(
                id: hold.id, title: hold.title, statusText: shiftedDates(in: hold.statusText, now: now),
                pickupLibrary: hold.pickupLibrary, pickupLibraryName: hold.pickupLibraryName,
                recordID: hold.recordID, coverURL: hold.coverURL, rank: hold.rank
            )
        }
    }

    // MARK: Dates

    private static let calendar = BokehDates.parisCalendar

    private static func shifted(_ date: Date, now: Date) -> Date {
        let days = calendar.dateComponents([.day], from: referenceDay, to: calendar.startOfDay(for: now)).day ?? 0
        return calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    /// Moves the `dd/MM/yyyy` dates of a status written by the site ("Disponible jusqu'au 06/11/2026").
    private static func shiftedDates(in text: String, now: Date) -> String {
        text.replacing(/(\d{2})\/(\d{2})\/(\d{4})/) { match in
            guard let day = Int(match.1), let month = Int(match.2), let year = Int(match.3),
                  let date = calendar.date(from: DateComponents(year: year, month: month, day: day))
            else { return String(match.0) }
            let moved = calendar.dateComponents([.year, .month, .day], from: shifted(date, now: now))
            return String(format: "%02d/%02d/%04d", moved.day ?? day, moved.month ?? month, moved.year ?? year)
        }
    }
}
