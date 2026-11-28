// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import Foundation

/// Errors reported by the Bokeh portal or by the transport.
public enum BokehError: Error, Equatable, Sendable {
    /// The web session has expired or was never opened
    /// (`Autorisation non spécifiée` / `Jeton d'autorisation invalide`).
    case unauthorized
    /// Business error returned by the JSON API (`{"error", "message"}`).
    case api(code: String, message: String)
    /// Unexpected HTTP response (5xx, 404…).
    case http(status: Int)
    /// The content received no longer matches the expected format.
    case unexpectedFormat(String)
    /// The BunkerWeb anti-bot challenge in front of the portal couldn't be solved.
    case challengeFailed
    /// The portal is overloaded: its database turns connections away (`Too many connections`,
    /// sent with a 200 status) or the server answers 429/503. Worth retrying a little later.
    case serverBusy
}

/// Bokeh JSON error body.
struct BokehErrorBody: Decodable {
    let error: String
    let message: String?
}

extension BokehError {
    static let unauthorizedMessages: Set<String> = [
        "Autorisation non spécifiée",
        "Jeton d'autorisation invalide"
    ]

    /// Messages MySQL sends when it has no connection left, which the portal prints as the whole page.
    static let serverBusyMarkers = ["Too many connections", "max_user_connections"]

    /// Whether the response says the portal is overloaded rather than giving an answer.
    static func isServerBusy(status: Int, body data: Data) -> Bool {
        if status == 429 || status == 503 { return true }
        // A real page or JSON answer is longer: only look at short bodies, to avoid false positives.
        guard data.count < 1024 else { return false }
        let text = String(decoding: data, as: UTF8.self)
        return serverBusyMarkers.contains { text.contains($0) }
    }

    /// Detects a Bokeh error in a JSON body, `nil` if the body isn't one.
    static func from(json data: Data) -> BokehError? {
        guard let body = try? JSONDecoder().decode(BokehErrorBody.self, from: data) else { return nil }
        let message = body.message ?? body.error
        if unauthorizedMessages.contains(message) { return .unauthorized }
        return .api(code: body.error, message: message)
    }
}
