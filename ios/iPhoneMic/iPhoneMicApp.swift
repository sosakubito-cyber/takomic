import SwiftUI

@main
struct iPhoneMicApp: App {
    @StateObject private var streamer = MicStreamer()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(streamer)
        }
    }
}
