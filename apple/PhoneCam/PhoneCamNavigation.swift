import SwiftUI

#if false
/// 예전 공유 자리. CompatibleNavigation 은 RoninControl/Support/DeviceCompat.swift
/// 와 NDI 앱에서도 동일 심볼이 필요하면 DeviceCompat 쪽을 쓰거나 여기 복제합니다.
#endif

/// NDI Mobile Camera / Control 타깃용 Navigation 래퍼(RoninControl DeviceCompat와 동일).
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
