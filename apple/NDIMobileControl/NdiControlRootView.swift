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
    @State private var phoneSlot = 0
    @State private var showPlacePick = false
    @State private var placeNameDraft = ""
    @State private var pendingNdi: (slot: Int, name: String, holder: String)?
    @State private var showClaimAlert = false
    @State private var tabEpoch = 0

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.06, green: 0.07, blue: 0.08)

    var body: some View {
        // 상단 safe area·헤더가 칸 내용을 가리지 않게: 인셋은 직접 짧게, 헤더는 얇게.
        GeometryReader { geo in
            let topPad = min(max(geo.safeAreaInsets.top, 0), 6)
            let bottomPad = min(max(geo.safeAreaInsets.bottom, 0), 4)
            VStack(spacing: 0) {
                header
                    .padding(.top, topPad)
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
            .padding(.bottom, bottomPad)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .background(panel.ignoresSafeArea())
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        #if os(iOS)
        .statusBarHidden(true)
        #endif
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
            wireSlots()
            places.applyCurrent(to: slots.all)
            claims.start()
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
            claims.stop()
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

    /// 장소 저장·선택·지우기만. 높이 최소화(아래 칸 가림 금지).
    private var header: some View {
        HStack(spacing: 4) {
            TextField("장소", text: $placeNameDraft)
                .textFieldStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .frame(maxWidth: 120)
                .frame(height: 24)
                .onSubmit { savePlace() }

            Button("저장") { savePlace() }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            Button("선택") { showPlacePick = true }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            Button("지우기", role: .destructive) {
                let id = places.currentPlaceId
                guard !id.isEmpty else { return }
                places.deletePlace(id, applyTo: slots.all)
                placeNameDraft = places.currentName
                claims.setPlace(id: places.currentPlaceId, name: places.currentName)
                claims.publishClaims(from: slots.all)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Spacer(minLength: 0)

            if claims.peers.count > 0 {
                Text("LAN \(claims.peers.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Button(ndiSources.scanning ? "…" : "NDI") { ndiSources.start() }
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .frame(height: 30)
        .background(Color.black.opacity(0.45))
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
        // 세 칸 동일 폭·높이. 화면만 스케일, 칸끼리 레이아웃 차이 없음.
        GeometryReader { geo in
            let gap: CGFloat = 2
            let w = max(0, (geo.size.width - gap * 2) / 3)
            HStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { index in
                    NdiControlSlotView(
                        slot: slots.slot(index),
                        index: index,
                        ndiSources: ndiSources,
                        claims: claims,
                        onRequestNdi: { name in requestNdi(slotIndex: index, name: name) }
                    )
                    .frame(width: w, height: geo.size.height)
                }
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
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(height: 28)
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

    private func shortCam(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = t.lastIndex(of: "("), let close = t.lastIndex(of: ")"), open < close {
            let inner = t[t.index(after: open)..<close]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !inner.isEmpty { return String(inner.prefix(12)) }
        }
        return String(t.prefix(12))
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
        // 폰→Osmo · PTZ→Visca 자동. Osmo/PTZ 수동 선택 없음.
        slot.syncDriveToConnectedCam()
        claims.publishClaims(from: slots.all, forceTake: forceTake)
        places.saveCurrent(from: slots.all)
        tabEpoch &+= 1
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
