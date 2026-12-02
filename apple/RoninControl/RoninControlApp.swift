import SwiftUI

@main
struct RoninControlApp: App {
    @StateObject private var studio = Studio()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(studio)
                .environmentObject(studio.boardSocket)
                .environmentObject(studio.c3Socket)
        }
        #if os(macOS)
        .defaultSize(width: 1180, height: 800)
        #endif
    }
}

struct RootView: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        StudioControlScreen()
            .task {
                studio.note(DeviceBootLog.line)
                await studio.refresh()
            }
    }
}
