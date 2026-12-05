// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import BackgroundTasks
import DesignSystem
import MediathequeCore
import SwiftUI

/// Only there for the orientations: SwiftUI has no API to stop a screen from rotating.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationLock.supportedOrientations
    }
}

@main
struct MediathequeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session = SessionStore()
    @State private var showsSplash = true
    @Environment(\.scenePhase) private var scenePhase

    /// Matches `BGTaskSchedulerPermittedIdentifiers` in project.yml: the bundle identifier + ".refresh".
    nonisolated static let refreshTaskID = (Bundle.main.bundleIdentifier ?? "mediatheques-villejuif") + ".refresh"

    init() {
        #if DEBUG
        UITesting.configureIfNeeded()
        #endif
        // Covers and posters (`PortalNetwork.imageSession` shares this cache): the default cache,
        // a few MB, empties as soon as you scroll through a search. This way images persist from one launch to the next.
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .overlay {
                    if showsSplash { SplashOverlay(isPresented: $showsSplash) }
                }
                .environment(session)
                // Covers and posters go out with Safari's User-Agent, like the rest of the app's requests.
                .environment(\.remoteImageSession, PortalNetwork.imageSession)
                .task { await session.restore() }
        }
        .commands { AppCommands() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                Self.scheduleRefresh()
                session.didEnterBackground()
            case .active:
                Task { await session.didBecomeActive() }
            default:
                break
            }
        }
        // Background wake-up: snapshot for the widget, reminders, holds that have arrived.
        // `SessionManager` restores the session from the keychain when needed.
        .backgroundTask(.appRefresh(Self.refreshTaskID)) {
            Self.scheduleRefresh()
            _ = try? await AccountSync.run(settings: .current())
        }
    }

    /// One request roughly every 6 hours; iOS picks the actual time.
    nonisolated static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}
