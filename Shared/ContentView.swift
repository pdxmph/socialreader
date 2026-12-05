import SwiftUI

/// The first screen, shared by every platform target. Replace it with the app.
struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "hammer")
                .font(.largeTitle)
                .foregroundStyle(.tint)
            Text("SocialReader")
                .font(.title)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
