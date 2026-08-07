//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI

class MacAppDelegate: NSObject, NSApplicationDelegate {
    
    // Sparkle may show its update-permission prompt before the main window
    // appears. If that prompt is the only open window, closing it would
    // otherwise terminate the app before it has even started.
    static var shouldTerminateAppAfterLastWindowClosed = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Self.shouldTerminateAppAfterLastWindowClosed
    }

    // Typing in the inspector persists via `PlanStore.saveSoon()`, which defers the flush by a
    // fraction of a second. Force it out on the way down (and whenever the app loses focus) so a
    // quit right after the last keystroke can't drop it.
    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        AppEnvironment.default.planStore.save()
    }

    @MainActor
    func applicationWillResignActive(_ notification: Notification) {
        AppEnvironment.default.planStore.save()
    }
}

// MARK: - Terminates App When Closed Modifier

extension View {

    /// Marks this view as the main window for the purposes of
    /// `applicationShouldTerminateAfterLastWindowClosed`. Once the view has
    /// appeared at least once, the app is allowed to terminate when the last
    /// window closes.
    func terminatesAppWhenClosed() -> some View {
        onAppear {
            MacAppDelegate.shouldTerminateAppAfterLastWindowClosed = true
        }
    }
}
