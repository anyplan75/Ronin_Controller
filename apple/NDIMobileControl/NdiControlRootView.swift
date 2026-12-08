import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Mac·iPad: 세로 3등분(최대 3대). iPhone: 한 칸 + 탭으로 선택.
struct NdiControlRootView: View {
    @StateObject private var slots = NdiControlSlotStore()
    @StateObject private var ndiSources = PhoneCamNdiSourceBrowser()
    @State private var phoneSlot = 0

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.08, green: 0.09, blue: 0.11)

    var body: some View {
        ZStack {
            panel.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                ndiListBar
                osmoBar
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
        .onAppear { ndiSources.start() }
        .onDisappear { ndiSources.stop() }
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

    /// 발견 NDI 소스 리스트(이름·상태). Multicast 미승인이면 Bonjour 위주.
    private var ndiListBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("NDI 기기")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink)
                if ndiSources.scanning {
                    Text("갱신 중")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("다시") { ndiSources.start() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if ndiSources.items.isEmpty {
                Text("목록 비어 있음")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ndiSources.items) { item in
                            Button {
                                // 현재 칸에 NDI 수신 미리보기(소스 비율). Multicast 한계 가능.
                                let s = slots.slot(phoneSlot).session
                                s.ndiName = item.name
                                s.ndi.startReceiving(nameHint: item.name)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(ink)
                                        .lineLimit(1)
                                    Text("\(item.status) · \(item.via.rawValue)")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Text(ndiSources.note)
                .font(.system(size: 10))
                .foregroundStyle(Color(red: 0.95, green: 0.75, blue: 0.35))
                .lineLimit(2)
            Text(ndiSources.multicastLimitLine)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.25))
    }

    /// 이 기기에서 OM BLE 스캔(짐벌이 이 기기 옆일 때). 카메라 폰 경로와 병행.
    private var osmoBar: some View {
        let ble = slots.slot(0).session.ble
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("오즈모 BLE(이 기기)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink)
                Button(ble.phase == .scanning ? "스캔중" : "스캔") {
                    ble.showAllNearby = false
                    ble.startScan()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button("전부") {
                    ble.showAllNearby = true
                    ble.startScan()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("끊기") { ble.disconnect() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer(minLength: 0)
            }
            let list = ble.showAllNearby ? ble.rawNearby : ble.seen
            if !list.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(list) { item in
                            Button("\(item.kind.title) \(item.name)") {
                                ble.connect(item)
                            }
                            .font(.caption2)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            Text(ble.note.isEmpty ? "짐벌이 카메라 폰에 있으면 그 폰 Camera 앱에서 스캔" : ble.note)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05))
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
