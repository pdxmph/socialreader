import FactoryUpdates
import SwiftUI

@main
struct SocialReaderApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                // Offers a newer ad hoc build from dist when the app comes to the foreground.
                // A no-op in the simulator, from Xcode, in TestFlight and in the App Store.
                .adHocUpdates(slug: "socialreader")
        }
    }
}

/// Onboarding until there is someone to read, then the three tabs.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// The first `.active` is the launch, which `.task` covers.
    @State private var sawLaunchActive = false

    var body: some View {
        Group {
            if model.follows.people.isEmpty {
                OnboardingView()
            } else {
                TabView {
                    Tab("People", systemImage: "person.2") { PeopleView() }
                    Tab("Latest", systemImage: "clock") { LatestView() }
                    Tab("Settings", systemImage: "gearshape") { SettingsView() }
                }
                .themedTint()
            }
        }
        .environment(\.themeStyle, ThemeStyle(theme: model.themes.current))
        .task {
            model.resume()
            await model.refreshAll(force: false)
        }
        // Coming back to the foreground; the first launch is covered by `.task`.
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            guard sawLaunchActive else { sawLaunchActive = true; return }
            Task {
                model.resume()
                await model.refreshAll(force: false)
            }
        }
    }
}
