// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import SwiftUI
import UIKit

extension EnvironmentValues {
    /// Session the remote images load through: the app sets one that sends Safari's `User-Agent`.
    @Entry public var remoteImageSession: URLSession = .shared
}

/// Like `AsyncImage(url:)`, but through `remoteImageSession`: before iOS 27, `AsyncImage` can only
/// use `URLSession.shared`, whose `User-Agent` can't be changed. `content` gets `nil` until the image
/// is there, and if it can't be loaded.
public struct RemoteImage<Content: View>: View {
    private let url: URL?
    private let content: (Image?) -> Content
    @Environment(\.remoteImageSession) private var session
    @State private var image: Image?

    public init(url: URL?, @ViewBuilder content: @escaping (Image?) -> Content) {
        self.url = url
        self.content = content
    }

    public var body: some View {
        content(image)
            .task(id: url) { await load() }
    }

    private func load() async {
        image = nil
        guard let url,
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
        else { return }
        // Decoded off the main thread: a page of results loads a dozen covers while scrolling.
        let decoded = await Task.detached(priority: .userInitiated) { UIImage(data: data)?.preparingForDisplay() }.value
        guard !Task.isCancelled, let decoded else { return }
        image = Image(uiImage: decoded)
    }
}
