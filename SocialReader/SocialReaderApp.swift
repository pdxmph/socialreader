import FactoryUpdates
import SwiftUI

@main
struct SocialReaderApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                // Offers a newer ad hoc build from dist when the app comes to the foreground.
                // A no-op in the simulator, from Xcode, in TestFlight and in the App Store.
                .adHocUpdates(slug: "socialreader")
        }
    }
}
