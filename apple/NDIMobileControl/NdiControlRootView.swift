import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Mac·iPad: 세로 3등분(최대 3대). iPhone: 한 칸 + 탭으로 선택.
struct NdiControlRootView: View {
    @StateObject private var slots = NdiControlSlotStore()
    @State private var phoneSlot = 0

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.08, green: 0.09, blue: 0.11)

    var body: some View {
        ZStack {
            panel.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                #if os(iOS)
                if UIDevice.current.userInterfaceIdiom == .phone {
                    phoneLayout
                } else {
                    threeColumnLayout
                }
                #else
                threeColumnLayout
                #endif
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("NDI Mobile Control")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
            Spacer(minLength: 0)
            Text("최대 3대 · NDI=구도만 · 제어=TCP 9091")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.35))
    }

    private var threeColumnLayout: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                NdiControlSlotView(slot: slots.slot(index), index: index)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(2)
    }

    private var phoneLayout: some View {
        VStack(spacing: 0) {
            Picker("카메라", selection: $phoneSlot) {
                ForEach(0..<3, id: \.self) { i in
                    Text("Cam \(i + 1)").tag(i)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            NdiControlSlotView(slot: slots.slot(phoneSlot), index: phoneSlot)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// 슬롯 3개의 세션을 앱 수명 동안 유지(전환해도 끊기지 않게).
@MainActor
final class NdiControlSlotStore: ObservableObject {
    private let slots: [NdiControlSlotModel]

    init() {
        slots = (0..<3).map { NdiControlSlotModel(index: $0) }
    }

    func slot(_ index: Int) -> NdiControlSlotModel {
        slots[max(0, min(2, index))]
    }
}
