import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 프리셋 헤더 모드: 탭 시 호출·저장·삭제.
enum NdiPresetChromeMode: String {
    case recall = "호출"
    case save = "저장"
    case delete = "삭제"
}

/// 슬롯별 NDI 미리보기 · 조종 · 헤더 장소 · LAN claim(조용히).
struct NdiControlRootView: View {
    @StateObject private var slots = NdiControlSlotStore()
    @StateObject private var ndiSources = PhoneCamNdiSourceBrowser()
    @StateObject private var places = NdiPlaceStore()
    @StateObject private var claims = NdiClaimBus()
    @State private var phoneSlot = 0
    @State private var showPlacePick = false
    @State private var showSettings = false
    @State private var placeNameDraft = ""
    @State private var pendingNdi: (slot: Int, name: String, holder: String)?
    @State private var showClaimAlert = false
    @State private var tabEpoch = 0
    @State private var presetMode: NdiPresetChromeMode = .recall
    @State private var previewOn = true
    @State private var uiLocked = false

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.06, green: 0.07, blue: 0.08)
    private let accent = Color(red: 0.22, green: 0.48, blue: 0.95)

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
        .confirmationDialog("장소 호출", isPresented: $showPlacePick, titleVisibility: .visible) {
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
                .disabled(uiLocked)
            }
            Button("취소", role: .cancel) {}
        }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .alert("다른 Control 사용 중", isPresented: $showClaimAlert) {
            Button("취소", role: .cancel) { pendingNdi = nil }
            Button("인계") {
                if let p = pendingNdi {
                    applyNdi(slotIndex: p.slot, name: p.name, forceTake: true)
                }
                pendingNdi = nil
            }
            .disabled(uiLocked)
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

    /// 스크린샷 헤더: 제목 · 호출/저장/삭제 · 전체원점/정지 · 미리보기 · 설정 · 잠금.
    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ink)
                Text("NDI · 오즈모 컨트롤")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
            }

            presetModeGroup

            headerAction(
                title: "전체 원점",
                system: "arrow.counterclockwise",
                fill: Color.white.opacity(0.08),
                inkColor: ink
            ) {
                for s in slots.all { s.recenter() }
            }

            headerAction(
                title: "전체 정지",
                system: "stop.circle.fill",
                fill: Color(red: 0.78, green: 0.22, blue: 0.22),
                inkColor: .white
            ) {
                for s in slots.all { s.panicStop() }
            }

            Spacer(minLength: 4)

            Text("미리보기")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(ink)
            Toggle("", isOn: $previewOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .frame(width: 48)
                .accessibilityLabel("미리보기")

            Button {
                guard !uiLocked else { return }
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ink.opacity(uiLocked ? 0.35 : 1))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(uiLocked)

            Text("잠금")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(ink)
            Toggle("", isOn: $uiLocked)
                .labelsHidden()
                .toggleStyle(.switch)
                .frame(width: 48)
                .accessibilityLabel("잠금")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(height: 36)
        .background(Color.black.opacity(0.55))
    }

    private var presetModeGroup: some View {
        HStack(spacing: 0) {
            ForEach([NdiPresetChromeMode.recall, .save, .delete], id: \.rawValue) { mode in
                Button(mode.rawValue) {
                    guard !uiLocked || mode == .recall else { return }
                    presetMode = mode
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(presetMode == mode ? Color.white : ink.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(presetMode == mode ? accent : Color.white.opacity(0.08))
                .disabled(uiLocked && mode != .recall)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    private func headerAction(
        title: String,
        system: String,
        fill: Color,
        inkColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: system)
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(inkColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("장소") {
                    TextField("장소 이름", text: $placeNameDraft)
                    Button("이 이름으로 저장") { savePlace() }
                        .disabled(uiLocked)
                    Button("장소 목록에서 호출") { showPlacePick = true }
                    Button("현재 장소 지우기", role: .destructive) {
                        guard !uiLocked else { return }
                        let id = places.currentPlaceId
                        guard !id.isEmpty else { return }
                        places.deletePlace(id, applyTo: slots.all)
                        placeNameDraft = places.currentName
                        claims.setPlace(id: places.currentPlaceId, name: places.currentName)
                        claims.publishClaims(from: slots.all)
                    }
                    .disabled(uiLocked)
                }
                Section("NDI") {
                    Button(ndiSources.scanning ? "스캔 중…" : "소스 갱신") { ndiSources.start() }
                    if claims.peers.count > 0 {
                        Text("LAN Control \(claims.peers.count)대")
                            .foregroundStyle(.secondary)
                    }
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
    }

    private func savePlace() {
        guard !uiLocked else { return }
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
        GeometryReader { geo in
            let gap: CGFloat = 4
            let w = max(0, (geo.size.width - gap * 2) / 3)
            HStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { index in
                    NdiControlSlotView(
                        slot: slots.slot(index),
                        index: index,
                        ndiSources: ndiSources,
                        claims: claims,
                        presetMode: presetMode,
                        previewOn: previewOn,
                        uiLocked: uiLocked,
                        onRequestNdi: { name in requestNdi(slotIndex: index, name: name) }
                    )
                    .frame(width: w, height: geo.size.height)
                }
            }
        }
        .padding(4)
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
                presetMode: presetMode,
                previewOn: previewOn,
                uiLocked: uiLocked,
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
        guard !uiLocked else { return }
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
