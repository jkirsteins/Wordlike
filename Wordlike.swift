import SwiftUI

@main
struct Wordlike: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        DatadogSetup.initialize()
        DailyReminder.installForegroundPresentation()
    }

    @SceneBuilder var body: some Scene {
        WindowGroup {
            AppView()
        }
        .onChange(of: scenePhase) { phase in
            // Fires on every launch too, whatever screen (e.g. the first-launch picker) is showing.
            if phase == .active { SeasonalIcon.apply() }
        }
        .commands {
            SidebarCommands()
        }
    }
}
