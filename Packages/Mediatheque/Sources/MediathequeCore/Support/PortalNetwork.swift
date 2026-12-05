// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import BokehAPI
import Foundation

/// What every request to the portal shares, whichever part of the app sends it.
public enum PortalNetwork {
    /// Safari's `User-Agent`, also used by the web views and the images.
    public static let userAgent = HTTPClient.defaultUserAgent

    /// For covers and posters. `URLSession.shared` can't be given a `User-Agent`; this one can,
    /// and it keeps the large shared image cache set up at launch.
    public static let imageSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = .shared
        configuration.httpAdditionalHeaders = [
            "User-Agent": userAgent,
            "Accept-Language": "fr-FR,fr;q=0.9"
        ]
        return URLSession(configuration: configuration)
    }()
}
