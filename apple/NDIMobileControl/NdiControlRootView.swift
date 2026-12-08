import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 슬롯별 카메라 선택 · 미리보기 · 패드. 전역 리스트만으로 다른 칸에 넣지 않음.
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
        // 시트 열릴 때 stop 하면 목록이 비므로 유지. 갱신은 「NDI 다시」.
        .onAppear { ndiSources.start() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("NDI Mobile Control")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Text(ndiSources.items.isEmpty
                     ? ndiSources.note
                     : "NDI \(ndiSources.items.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("오즈모") { showOsmo = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button(ndiSources.scanning ? "갱신…" : "NDI 다시") { ndiSources.start() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.4))
    }

    private var threeColumnLayout: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                NdiControlSlotView(
                    slot: slots.slot(index),
                    index: index,
                    ndiSources: ndiSources
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(2)
    }

    private var phoneLayout: some View {
        VStack(spacing: 0) {
            Picker("칸", selection: $phoneSlot) {
                ForEach(0..<3, id: \.self) { i in
                    Text("Cam \(i + 1)").tag(i)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            NdiControlSlotView(
                slot: slots.slot(phoneSlot),
                index: phoneSlot,
                ndiSources: ndiSources
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var osmoSheet: some View {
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
