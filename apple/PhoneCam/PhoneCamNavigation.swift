import SwiftUI

/// iOS 15에서도 Navigation을 열 수 있게 맞춥니다. iOS 16+ 는 NavigationStack.
struct CompatibleNavigation<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(iOS 16.0, macOS 13.0, *) {
            NavigationStack { content() }
        } else {
            NavigationView { content() }
            #if os(iOS)
                .navigationViewStyle(.stack)
            #endif
        }
    }
}
