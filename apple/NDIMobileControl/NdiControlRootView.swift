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
    @State private var showNewPlace = false
    @State private var newPlaceName = ""
    @State private var showDeletePlace = false
    @State private var placeFlash = ""
    @State private var placeFlashGen = 0
    @State private var pendingNdi: (slot: Int, name: String, holder: String)?
    @State private var showClaimAlert = false
    @State private var tabEpoch = 0
    @State private var showSettings = false
    @AppStorage(PhoneCamProto.shutterSoundKey) private var shutterSound = true

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.06, green: 0.07, blue: 0.08)
    /// 칸 REC·STOP(NdiControlPad) · Sleep 켬(NdiControlSlotView)과 같은 색.
    private let accent = Color(red: 0.22, green: 0.48, blue: 0.95)
    private let recStopFill = Color(red: 0.78, green: 0.22, blue: 0.22)
    private let sleepOnFill = Color(red: 0.18, green: 0.5, blue: 0.93)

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
        .alert("새 장소로 저장", isPresented: $showNewPlace) {
            TextField("장소 이름(예: 사무실)", text: $newPlaceName)
            Button("취소", role: .cancel) {}
            Button("저장") { saveNewPlace() }
        } message: {
            Text("지금 세 칸의 카메라·조종 설정을 새 장소로 저장합니다.")
        }
        .alert("「\(places.currentName)」 지우기", isPresented: $showDeletePlace) {
            Button("취소", role: .cancel) {}
            Button("지우기") { deleteCurrentPlace() }
        } message: {
            Text("이 장소 저장분만 지웁니다. 지금 연결된 카메라는 그대로입니다.")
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
            // 앱 재시작: 장소 세팅은 읽되 지난 NDI/TCP/Osmo 잔존은 전부 비움(새 기기만 붙게).
            for slot in slots.all {
                slot.clearStaleConnection(reason: "앱 시작")
            }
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

    /// 제목 · 현재 장소(탭 → 목록·저장·새로 저장·지우기) · 전체녹화·전체사진·전체절전.
    /// 전체 버튼은 칸 아래 REC·PHOTO·Sleep과 같은 모양·색. 넓으면 한 줄, 좁으면(iPhone) 두 줄.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                titleText
                placeMenu
                allButtons
                Spacer(minLength: 8)
                statusAndTools
            }
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    titleText
                    Spacer(minLength: 4)
                    statusAndTools
                }
                HStack(spacing: 8) {
                    placeMenu
                    Spacer(minLength: 4)
                    allButtons
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    private var titleText: some View {
        Text("NDI Mobile Control")
            .font(.headline.weight(.bold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
    }

    /// 칸 위 카메라 이름 버튼과 같은 꼴: 이름 + ▾. 저장 직후 잠깐 결과 문구.
    private var placeMenu: some View {
        Menu {
            Section("장소 선택") {
                ForEach(places.places) { place in
                    Button {
                        choosePlace(place)
                    } label: {
                        if place.id == places.currentPlaceId {
                            Label(place.name, systemImage: "checkmark")
                        } else {
                            Text(place.name)
                        }
                    }
                }
            }
            Section {
                Button {
                    saveCurrentPlace()
                } label: {
                    Label("저장", systemImage: "square.and.arrow.down")
                }
                Button {
                    newPlaceName = ""
                    showNewPlace = true
                } label: {
                    Label("새로 저장", systemImage: "plus.square.on.square")
                }
                Button {
                    showDeletePlace = true
                } label: {
                    Label("지우기", systemImage: "trash")
                }
                .disabled(places.currentPlace == nil || places.places.count < 2)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink.opacity(0.8))
                Text(places.currentName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                if !placeFlash.isEmpty {
                    Text(placeFlash)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .accessibilityLabel("장소 \(places.currentName)")
    }

    /// 전체녹화 = 칸 REC(파랑 · 녹화 중 STOP 색), 전체사진 = 칸 PHOTO, 전체절전 = 칸 Sleep.
    private var allButtons: some View {
        let live = livePhoneSessions
        let anyRec = live.contains { $0.remoteRecording }
        let allAsleep = !live.isEmpty && live.allSatisfy { $0.blackout }
        return HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button { allRecToggle() } label: {
                    Text(anyRec ? "전체정지" : "전체녹화")
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 6).fill(anyRec ? recStopFill : accent))
                }
                .buttonStyle(.plain)
                Button { allPhoto() } label: {
                    Text("전체사진")
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
            }
            Button { allSleepToggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: allAsleep ? "moon.fill" : "moon")
                        .font(.caption.weight(.semibold))
                    Text("전체절전")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(allAsleep ? Color.white : ink)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(allAsleep ? sleepOnFill : Color.white.opacity(0.12), in: Capsule())
                .fixedSize()
            }
            .buttonStyle(.plain)
        }
        .opacity(live.isEmpty ? 0.45 : 1)
        .disabled(live.isEmpty)
    }

    private var statusAndTools: some View {
        HStack(spacing: 6) {
            // 현재 Wi‑Fi SSID(예: JMEDIA 5G) · 다른Control 대수와 별개.
            if !wifiSsid.ssid.isEmpty {
                Text(wifiSsid.ssid)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(ink.opacity(0.9))
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel("Wi‑Fi \(wifiSsid.ssid)")
            }
            if claims.peers.count > 0 {
                Text("다른Control \(claims.peers.count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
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
    }

    /// 온라인인 폰캠 칸만(TCP 붙은 PhoneCam NDI).
    private var livePhoneSessions: [PhoneCamSession] {
        slots.all.compactMap { slot in
            guard slot.isPhoneCamConnected, slot.session.linkState == .online else { return nil }
            return slot.session
        }
    }

    /// 하나라도 REC 중이면 전부 정지, 아니면 전부 시작.
    private func allRecToggle() {
        let live = livePhoneSessions
        guard !live.isEmpty else { return }
        let anyRec = live.contains { $0.remoteRecording }
        for s in live {
            if anyRec {
                if s.remoteRecording { s.toggleRemoteRecord() }
            } else if !s.remoteRecording {
                s.toggleRemoteRecord()
            }
        }
    }

    private func allPhoto() {
        for s in livePhoneSessions {
            s.captureStill()
        }
    }

    /// 하나라도 깨어 있으면 전부 절전, 전부 절전이면 전부 해제.
    private func allSleepToggle() {
        let live = livePhoneSessions
        guard !live.isEmpty else { return }
        let anyAwake = live.contains { !$0.blackout }
        for s in live {
            s.setBlackout(anyAwake)
        }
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
        .presentationDetents([.medium])
        #endif
    }

    private func choosePlace(_ place: NdiPlaceProfile) {
        guard place.id != places.currentPlaceId else { return }
        places.selectPlace(place.id, applyTo: slots.all)
        claims.setPlace(id: place.id, name: place.name)
        if !place.controlLabel.isEmpty {
            claims.setDisplayName(place.controlLabel)
        }
        claims.publishClaims(from: slots.all, forceTake: false)
    }

    /// 현재 장소에 덮어쓰기. 장소가 하나도 없으면 새로 저장 창.
    private func saveCurrentPlace() {
        guard places.currentPlace != nil else {
            newPlaceName = ""
            showNewPlace = true
            return
        }
        places.saveCurrent(from: slots.all)
        flashPlace("저장됨")
    }

    private func saveNewPlace() {
        let name = newPlaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        places.saveAsNew(name: String(name.prefix(32)), from: slots.all)
        claims.setPlace(id: places.currentPlaceId, name: places.currentName)
        claims.publishClaims(from: slots.all)
        flashPlace("새로 저장됨")
    }

    private func deleteCurrentPlace() {
        let id = places.currentPlaceId
        guard !id.isEmpty else { return }
        places.deletePlace(id, applyTo: slots.all)
        claims.setPlace(id: places.currentPlaceId, name: places.currentName)
        claims.publishClaims(from: slots.all)
        flashPlace("지움")
    }

    private func flashPlace(_ text: String) {
        placeFlashGen &+= 1
        let gen = placeFlashGen
        placeFlash = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if placeFlashGen == gen { placeFlash = "" }
        }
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
        _ = slot.takeLostNdiName()
        // 새 기기만: 이전 NDI/TCP/미리보기를 끊고 붙임.
        slot.session.ndi.stop()
        slot.session.ndi.clearReceivedPreview(note: "카메라 바꿈")
        slot.session.disconnect()
        slot.session.gimbalName = ""
        slot.session.ndiName = name
        slot.session.ndi.startReceiving(nameHint: name)
        // 폰캠→Osmo · 확실 PTZ만 Visca · 그 외 미리보기.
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
