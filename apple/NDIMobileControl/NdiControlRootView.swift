import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 슬롯별 NDI 미리보기 · 조종 · 헤더 장소 · LAN claim(조용히).
struct NdiControlRootView: View {
    @StateObject private var slots = NdiControlSlotStore()
    @StateObject private var ndiSources = PhoneCamNdiSourceBrowser()
    @StateObject private var places = NdiPlaceStore()
    @StateObject private var claims = NdiClaimBus()
    @StateObject private var wifiSsid = ControlWifiSsid()
    @State private var phoneSlot = 0
    @State private var showPlacePick = false
    @State private var placeNameDraft = ""
    @State private var pendingNdi: (slot: Int, name: String, holder: String)?
    @State private var showClaimAlert = false
    @State private var tabEpoch = 0
    @State private var showSettings = false
    @AppStorage(PhoneCamProto.shutterSoundKey) private var shutterSound = true

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.06, green: 0.07, blue: 0.08)

    var body: some View {
        ZStack {
            panel.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                // iPhone=항상 1칸+탭. iPad(가로)=3열. VStack로 칸을 쌓지 않음.
                GeometryReader { geo in
                    Group {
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
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) { settingsSheet }
        .confirmationDialog("장소", isPresented: $showPlacePick, titleVisibility: .visible) {
            ForEach(places.places) { place in
                Button(place.name) {
                    places.selectPlace(place.id, applyTo: slots.all)
                    placeNameDraft = place.name
                    claims.setPlace(id: place.id, name: place.name)
                    if !place.controlLabel.isEmpty {
                        claims.setDisplayName(place.controlLabel)
                    }
                    claims.publishClaims(from: slots.all, forceTake: false)
                }
            }
            Button("취소", role: .cancel) {}
        }
        .alert("다른 Control 사용 중", isPresented: $showClaimAlert) {
            Button("취소", role: .cancel) { pendingNdi = nil }
            Button("인계") {
                if let p = pendingNdi {
                    applyNdi(slotIndex: p.slot, name: p.name, forceTake: true)
                }
                pendingNdi = nil
            }
        } message: {
            if let p = pendingNdi {
                Text("\(p.holder) · \(shortCam(p.name))")
            }
        }
        .onAppear {
            #if canImport(UIKit) && !os(macOS)
            UIApplication.shared.isIdleTimerDisabled = true
            PhoneCamMediaPermissions.requestEarlyIfNeeded()
            #endif
            wireSlots()
            places.applyCurrent(to: slots.all)
            claims.start()
            wifiSsid.start()
            if let place = places.currentPlace {
                claims.setPlace(id: place.id, name: place.name)
                if !place.controlLabel.isEmpty {
                    claims.setDisplayName(place.controlLabel)
                }
            }
            claims.publishClaims(from: slots.all)
            ndiSources.start()
            placeNameDraft = places.currentName
        }
        .onDisappear {
            #if canImport(UIKit) && !os(macOS)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
            claims.stop()
            wifiSsid.stop()
        }
        .onChange(of: claims.note) { n in
            if n.contains("인계") {
                releaseStolenClaims()
            }
        }
    }

    private func wireSlots() {
        for slot in slots.all {
            slot.onAppSettingsChanged = { [weak places, weak claims, weak slots] in
                guard let places, let claims, let slots else { return }
                places.saveCurrent(from: slots.all)
                claims.publishClaims(from: slots.all)
            }
        }
    }

    private func releaseStolenClaims() {
        for peer in claims.peers {
            for claim in peer.claims {
                for slot in slots.all {
                    switch claim.kind {
                    case "ndi":
                        if slot.session.ndiName.caseInsensitiveCompare(claim.key) == .orderedSame {
                            slot.session.ndi.stop()
                            slot.session.ndiName = ""
                        }
                    case "ptz":
                        if slot.driveKind == .viscaPtz,
                           slot.ptzHostDraft.caseInsensitiveCompare(claim.key) == .orderedSame {
                            slot.setDriveKind(.previewOnly)
                        }
                    case "tcp":
                        if slot.driveKind == .cameraTcp,
                           slot.session.ipDraft.localizedCaseInsensitiveContains(claim.key) {
                            slot.session.disconnect()
                        }
                    default:
                        break
                    }
                }
            }
        }
        claims.publishClaims(from: slots.all)
        places.saveCurrent(from: slots.all)
    }

    /// 장소 저장·선택·지우기만 헤더. claim은 숫자만.
    private var header: some View {
        HStack(spacing: 6) {
            TextField("장소", text: $placeNameDraft)
                .textFieldStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .frame(maxWidth: 140)
                .onSubmit { savePlace() }

            Button("저장") { savePlace() }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("선택") { showPlacePick = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("지우기", role: .destructive) {
                let id = places.currentPlaceId
                guard !id.isEmpty else { return }
                places.deletePlace(id, applyTo: slots.all)
                placeNameDraft = places.currentName
                claims.setPlace(id: places.currentPlaceId, name: places.currentName)
                claims.publishClaims(from: slots.all)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer(minLength: 0)

            // 현재 Wi‑Fi SSID(예: JMEDIA 5G) · 다른Control 대수와 별개.
            if !wifiSsid.ssid.isEmpty {
                Text(wifiSsid.ssid)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(ink.opacity(0.9))
                    .lineLimit(1)
                    .accessibilityLabel("Wi‑Fi \(wifiSsid.ssid)")
            }
            if claims.peers.count > 0 {
                Text("다른Control \(claims.peers.count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("같은 Wi‑Fi의 다른 Control \(claims.peers.count)대")
            }
            // 스캔 중에도 「NDI」유지(…로 바뀌면 메뉴처럼 보여 안 눌리는 착각).
            Button(ndiSources.scanning ? "NDI…" : "NDI") { ndiSources.start() }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .frame(minWidth: 56, minHeight: 36)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .frame(minWidth: 40, minHeight: 36)
            .accessibilityLabel("설정")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    /// Control 설정. 셔터음 기본 ON · 저장(조용한 행사 OFF).
    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("셔터음", isOn: $shutterSound)
                    Text("끄면 스틸 촬영 시 카메라 폰도 조용합니다. 조용한 행사에 사용.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("소리")
                }
                Section {
                    let targets = calibrationTargets
                    if targets.isEmpty {
                        Text("Osmo가 붙은 Camera에 연결된 칸이 없습니다. 칸에서 Camera를 고른 뒤 다시 여세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(targets, id: \.self) { i in
                        OsmoCalibrationRow(slot: slots.slot(i), title: slotTabTitle(i))
                    }
                } header: {
                    Text("Osmo 캘리브레이션")
                } footer: {
                    Text("자동 캘리브레이션은 Osmo를 평평한 곳에 내려놓고, 끝날 때까지 손대지 마세요.")
                }
            }
            .navigationTitle("설정")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showSettings = false }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    /// iPhone은 지금 탭 칸만, iPad는 경유가 붙은 칸 모두.
    private var calibrationTargets: [Int] {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            return slots.slot(phoneSlot).canCalibrateOsmo ? [phoneSlot] : []
        }
        #endif
        return (0..<3).filter { slots.slot($0).canCalibrateOsmo }
    }

    private func savePlace() {
        let name = placeNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if places.places.contains(where: { $0.id == places.currentPlaceId }) {
            places.saveCurrent(from: slots.all, nameOverride: name.isEmpty ? places.currentName : name)
            places.renameCurrent(name.isEmpty ? places.currentName : name)
        } else {
            places.saveAsNew(name: name.isEmpty ? "장소" : name, from: slots.all)
        }
        placeNameDraft = places.currentName
        claims.setPlace(id: places.currentPlaceId, name: places.currentName)
        claims.publishClaims(from: slots.all)
    }

    private var threeColumnLayout: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                NdiControlSlotView(
                    slot: slots.slot(index),
                    index: index,
                    ndiSources: ndiSources,
                    claims: claims,
                    onRequestNdi: { name in requestNdi(slotIndex: index, name: name) }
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
                    Text(slotTabTitle(i)).tag(i)
                }
            }
            .id(tabEpoch)
            .pickerStyle(.segmented)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            NdiControlSlotView(
                slot: slots.slot(phoneSlot),
                index: phoneSlot,
                ndiSources: ndiSources,
                claims: claims,
                onRequestNdi: { name in requestNdi(slotIndex: phoneSlot, name: name) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 「Cam1」 금지. 선택 후 카메라 이름만, 미선택 「카메라」.
    private func slotTabTitle(_ index: Int) -> String {
        let raw = slots.slot(index).session.ndiName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return "카메라" }
        return shortCam(raw)
    }

    /// 탭: 저장 이름만. 짧게 `이름 (Local)`.
    private func shortCam(_ raw: String) -> String {
        let name = PhoneCamNdiBridge.displayLabel(fromNdiName: raw, limit: 10)
        if name.isEmpty || name == "카메라" { return "카메라" }
        if name.hasSuffix("(Local)") { return name }
        return "\(name) (Local)"
    }

    private func requestNdi(slotIndex: Int, name: String) {
        if let holder = claims.holder(kind: "ndi", key: name) {
            pendingNdi = (slotIndex, name, holder.displayName)
            showClaimAlert = true
            return
        }
        applyNdi(slotIndex: slotIndex, name: name, forceTake: false)
    }

    private func applyNdi(slotIndex: Int, name: String, forceTake: Bool) {
        let slot = slots.slot(slotIndex)
        slot.session.ndiName = name
        slot.session.ndi.startReceiving(nameHint: name)
        // 폰캠→Osmo · 확실 PTZ만 Visca · 그 외 미리보기.
        slot.syncDriveToConnectedCam()
        claims.publishClaims(from: slots.all, forceTake: forceTake)
        places.saveCurrent(from: slots.all)
        tabEpoch &+= 1
    }
}

/// 설정 › Osmo 캘리브레이션 한 칸(Camera 경유).
private struct OsmoCalibrationRow: View {
    @ObservedObject var slot: NdiControlSlotModel
    let title: String
    @State private var confirm = false
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            HStack {
                Button("◀ 수평") { report(slot.adjustOsmoRoll(step: -1), "수평 조정 ◀") }
                    .frame(maxWidth: .infinity)
                Button("수평 ▶") { report(slot.adjustOsmoRoll(step: 1), "수평 조정 ▶") }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button("자동 캘리브레이션") { confirm = true }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
            Text(note.isEmpty ? "수평 조정은 누를 때마다 한 칸" : note)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .alert("자동 캘리브레이션", isPresented: $confirm) {
            Button("시작") { report(slot.autoCalibrateOsmo(), "자동 캘리브레이션") }
            Button("취소", role: .cancel) {}
        } message: {
            Text("Osmo를 평평한 곳에 내려놓았나요? 끝날 때까지 손대지 마세요.")
        }
    }

    private func report(_ ok: Bool, _ what: String) {
        note = ok ? "\(what) 보냄" : "Camera 연결이 끊겨 못 보냄"
    }
}

@MainActor
final class NdiControlSlotStore: ObservableObject {
    private let slots: [NdiControlSlotModel]

    var all: [NdiControlSlotModel] { slots }

    init() {
        slots = (0..<3).map { NdiControlSlotModel(index: $0) }
    }

    func slot(_ index: Int) -> NdiControlSlotModel {
        slots[max(0, min(2, index))]
    }
}
