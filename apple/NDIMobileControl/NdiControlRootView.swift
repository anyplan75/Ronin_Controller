import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// DJI Mimo 감각: 소스 목록·선택·미리보기(비율)·연결 상태. 과한 대시보드 없음.
/// Mac·iPad: 세로 3등분. iPhone: 한 칸 + 탭.
struct NdiControlRootView: View {
    @StateObject private var slots = NdiControlSlotStore()
    @StateObject private var ndiSources = PhoneCamNdiSourceBrowser()
    @State private var phoneSlot = 0
    @State private var showOsmo = false

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.06, green: 0.07, blue: 0.08)

    var body: some View {
        ZStack {
            panel.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                sourceStrip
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
        .sheet(isPresented: $showOsmo) { osmoSheet }
        .onAppear {
            ndiSources.start()
            #if os(iOS)
            PhoneCamOrientationLock.shared.applyDefaultLandscapeIfPhone()
            #endif
        }
        .onDisappear { ndiSources.stop() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("NDI Mobile Control")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Text("수신·목록·프리뷰 · 제어 TCP 9091")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            #if os(iOS)
            PhoneCamOrientationToggleButton()
            #endif
            Button("오즈모") { showOsmo = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("다시") { ndiSources.start() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.4))
    }

    /// Mimo식 기기 칩 목록 — 탭하면 현재 칸 수신.
    private var sourceStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            if ndiSources.items.isEmpty {
                Text(ndiSources.scanning ? "NDI 찾는 중…" : "소스 없음 · 같은 Wi‑Fi · Camera 송출 ON")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ndiSources.items) { item in
                            let active = slots.slot(phoneSlot).session.ndiName == item.name
                            Button {
                                let s = slots.slot(phoneSlot).session
                                s.ndiName = item.name
                                s.ndi.startReceiving(nameHint: item.name)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(ink)
                                        .lineLimit(1)
                                    Text(item.status)
                                        .font(.system(size: 9))
                                        .foregroundStyle(active
                                            ? Color(red: 0.35, green: 0.85, blue: 0.45)
                                            : Color.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(active ? Color.white.opacity(0.18) : Color.white.opacity(0.07))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(active ? Color.red.opacity(0.7) : Color.clear, lineWidth: 1.5)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            Text(ndiSources.multicastLimitLine)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 12)
        }
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.28))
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
            .padding(.vertical, 6)
            NdiControlSlotView(slot: slots.slot(phoneSlot), index: phoneSlot)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var osmoSheet: some View {
        // 현재 Cam 칸 세션의 BLE — 패드와 같은 연결을 씀.
        let session = slots.slot(phoneSlot).session
        let ble = session.ble
        return NavigationStack {
            List {
                Section("현재 Cam \(phoneSlot + 1)") {
                    Text(ble.isDriveReady
                         ? "연결됨 · \(ble.linkedName.isEmpty ? ble.linkedKind.title : ble.linkedName)"
                         : "미연결 · DJI Mimo 앱 끊고 스캔")
                        .font(.caption)
                    Text(ble.note).font(.caption2).foregroundStyle(.secondary)
                }
                Section("스캔·페어") {
                    Button(ble.phase == .scanning ? "스캔 중…" : "OM 스캔") {
                        ble.showAllNearby = false
                        ble.startScan()
                    }
                    Button("근처 전부") {
                        ble.showAllNearby = true
                        ble.startScan()
                    }
                    Button("끊기") {
                        ble.disconnect()
                        session.gimbalName = ""
                        session.bleStatus = "idle"
                    }
                }
                Section("목록") {
                    let list = ble.showAllNearby ? ble.rawNearby : ble.seen
                    if list.isEmpty {
                        Text("없음 · 블루투스 권한 · 짐벌 전원 · Mimo 앱 종료")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(list) { item in
                        Button("\(item.kind.title) \(item.name) · \(item.rssi)dBm") {
                            ble.connect(item)
                            session.gimbalName = item.name
                            session.bleStatus = "linking"
                        }
                    }
                }
                Section {
                    Text("조작: 패드 팬/틸트·요·홈·Lock/Follow/FPV·느림/보통/빠름. ActiveTrack·녹화≠BLE.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("오즈모 BLE")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showOsmo = false }
                }
            }
            .onReceive(ble.$phase) { phase in
                if phase == .ready || phase == .writing {
                    session.bleStatus = ble.bleStatusText
                    if !ble.linkedName.isEmpty { session.gimbalName = ble.linkedName }
                }
            }
        }
    }
}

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
