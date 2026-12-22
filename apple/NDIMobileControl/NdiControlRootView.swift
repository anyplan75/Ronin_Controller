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
    @StateObject private var intercom = PhoneCamIntercomSession()
    @State private var intercomDraft = PhoneCamIntercomStore.load()
    @State private var intercomPaste = ""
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
    /// 아이폰: 같은 탭 재탭 시 슬롯 NDI 시트를 연다(camBar 중복 제거).
    @State private var phoneOpenNdiToken = 0
    @AppStorage(PhoneCamProto.shutterSoundKey) private var shutterSound = true

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let panel = Color(red: 0.06, green: 0.07, blue: 0.08)
    private var chrome: NdiControlLayoutChrome { .current }

    var body: some View {
        ZStack {
            panel.ignoresSafeArea()
            VStack(spacing: 0) {
                // 아이폰=압축 1줄 헤더. 맥·iPad=기존 3대 헤더(풀폭).
                if chrome.isPhonePortrait {
                    phoneHeader
                } else {
                    desktopHeader
                }
                // iPhone=항상 1칸+탭. 맥·iPad=3열 풀폭. VStack로 칸을 쌓지 않음.
                GeometryReader { geo in
                    Group {
                        if chrome.isPhonePortrait {
                            phoneLayout
                        } else {
                            threeColumnLayout
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 아이폰: 홈 인디케이터·좌우 Safe Area 밖으로 버튼이 붙지 않게(배경만 풀블리드).
            .padding(.bottom, chrome.isPhonePortrait ? 2 : 0)
            // 맥·iPad: 지시·탈리 플로팅. 아이폰은 카메라 이름 탭 아래에 둔다.
            if !chrome.isPhonePortrait {
                PhoneCamIntercomOverlay(intercom: intercom, topPad: 56)
            }
        }
        .phoneCamIntercomTallyBorder(
            intercom.tally,
            enabled: intercom.settings.enabled && intercom.joined
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.ndiControlLayoutChrome, chrome)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings, onDismiss: {
            intercomDraft = intercom.settings
        }) { settingsSheet }
        .onChange(of: showSettings) { open in
            if open { intercomDraft = intercom.settings }
        }
        .onChange(of: intercom.settings.display) { display in
            intercomDraft.display = display
        }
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
            // 시뮬: 사진 권한 시트가 세로 UI 캡처를 가리지 않게. 실기기는 기존처럼 미리 요청.
            #if !targetEnvironment(simulator)
            PhoneCamMediaPermissions.requestEarlyIfNeeded()
            #endif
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
            intercom.surface = .control
            intercom.startIfNeeded()
        }
        .onDisappear {
            #if canImport(UIKit) && !os(macOS)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
            claims.stop()
            wifiSsid.stop()
            intercom.stop()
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

    /// 맥·iPad 3대 헤더. 가로 100%(고정 maxWidth 없음) · 좌우 14px.
    /// 한 줄: 제목·장소 | 전체 버튼(가운데보다 살짝 오른쪽) | Wi‑Fi·NDI·설정.
    private var desktopHeader: some View {
        HStack(spacing: 10) {
            desktopTitleText
            placeMenu
            Spacer(minLength: 8)
            statusAndTools
        }
        .overlay { allButtons.offset(x: 70) }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    /// 아이폰 전용 1줄 헤더: 좌 [NDI Control] · 우 [전체]+[NDI]+[설정]. 우측 잘림 금지.
    private var phoneHeader: some View {
        HStack(spacing: 4) {
            Text("NDI Control")
                .font(.caption.weight(.bold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(-1)
            Spacer(minLength: 2)
            phoneAllControlMenu
                .fixedSize(horizontal: true, vertical: false)
            // 스캔 중에도 「NDI」유지(…로 잘린 것처럼 보이지 않게).
            Button("NDI") { ndiSources.start() }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .fixedSize()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .fixedSize()
            .accessibilityLabel("설정")
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    /// 장소·전체녹화·전체사진·전체절전을 한 메뉴로(아이폰 헤더 압축).
    private var phoneAllControlMenu: some View {
        let live = livePhoneSessions
        let anyRec = live.contains { $0.remoteRecording }
        let allAsleep = !live.isEmpty && live.allSatisfy { $0.blackout }
        return Menu {
            Section("장소") {
                placeMenuContent
            }
            Section("전체 제어") {
                Button(anyRec ? "전체정지" : "전체녹화") { allRecToggle() }
                    .disabled(live.isEmpty)
                Button("전체사진") { allPhoto() }
                    .disabled(live.isEmpty)
                Button(allAsleep ? "절전해제" : "전체절전") { allSleepToggle() }
                    .disabled(live.isEmpty)
            }
        } label: {
            // 아이콘만 — 「전체」글자가 헤더 우측을 밀어 NDI·설정이 잘리지 않게.
            Image(systemName: "slider.horizontal.3")
                .font(.caption.weight(.bold))
                .foregroundStyle(ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .accessibilityLabel("전체 제어 메뉴")
    }

    @ViewBuilder
    private var placeMenuContent: some View {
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
        Divider()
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

    private var desktopTitleText: some View {
        Text("NDI Mobile Control")
            .font(.headline.weight(.bold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
    }

    /// 칸 위 카메라 이름 버튼과 같은 꼴: 이름 + ▾. 저장 직후 잠깐 결과 문구. (맥·iPad 헤더)
    private var placeMenu: some View {
        Menu {
            Section("장소 선택") { placeMenuContent }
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

    /// 전체녹화·전체사진·전체절전: 셋 다 같은 네모·같은 색, 크기는 옆 장소 버튼과 같게(준 2026-12-13).
    /// 상태는 글자로만(녹화 중 「전체정지」 · 전부 절전이면 「절전해제」).
    private var allButtons: some View {
        let live = livePhoneSessions
        let anyRec = live.contains { $0.remoteRecording }
        let allAsleep = !live.isEmpty && live.allSatisfy { $0.blackout }
        return HStack(spacing: 6) {
            headerBox(anyRec ? "전체정지" : "전체녹화") { allRecToggle() }
            headerBox("전체사진") { allPhoto() }
            headerBox(allAsleep ? "절전해제" : "전체절전") { allSleepToggle() }
        }
        .opacity(live.isEmpty ? 0.45 : 1)
        .disabled(live.isEmpty)
    }

    /// 장소 버튼과 같은 네모(글자·여백·테두리).
    private func headerBox(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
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
                Section {
                    Toggle("연동 켜기", isOn: $intercomDraft.enabled)
                    Text("각자 이름·전화번호·비밀번호로 로그인합니다. 처음이면 계정이 만들어집니다. 역할·채널은 선택.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("이름", text: $intercomDraft.nickname)
                    TextField("전화번호", text: $intercomDraft.phone)
                        #if os(iOS)
                        .keyboardType(.phonePad)
                        #endif
                    SecureField("비밀번호", text: $intercomDraft.password)
                    if !intercom.overlapRooms.isEmpty {
                        Picker("열린 방", selection: $intercomDraft.roomId) {
                            Text("고르세요").tag("")
                            ForEach(Array(intercom.overlapRooms.enumerated()), id: \.element) { index, room in
                                Text("방 \(index + 1)").tag(room)
                            }
                        }
                    }
                    Picker("역할 그룹", selection: $intercomDraft.role) {
                        ForEach(PhoneCamIntercomStore.roleChoices, id: \.id) { item in
                            Text(item.label).tag(item.id)
                        }
                    }
                    Picker("채널", selection: $intercomDraft.channel) {
                        ForEach(PhoneCamIntercomStore.channelChoices, id: \.id) { item in
                            Text(item.label).tag(item.id)
                        }
                    }
                    Picker("지시 표시", selection: $intercomDraft.display) {
                        ForEach(PhoneCamIntercomStore.displayChoices, id: \.id) { item in
                            Text(item.label).tag(item.id)
                        }
                    }
                    Text("컨트롤만: 카메라 화면에는 안 띄움. 카메라에도: 카메라에도 탈리와 지시가 같이 보임. 같은 인터컴 방이면 다른 앱 설정도 같이 바뀝니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("연결 링크 붙여넣기", text: $intercomPaste)
                    Button("연결 링크 적용") {
                        let parsed = PhoneCamIntercomInviteLink.parse(intercomPaste)
                        if let url = parsed.signalingURL, !url.isEmpty {
                            intercomDraft.signalingUrl = url
                            PhoneCamIntercomStore.persistSignalingURL(url)
                        }
                    }
                    if PhoneCamIntercomStore.defaultSignalingUrl().isEmpty
                        && intercomDraft.signalingUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("연결 설정이 없습니다. 앱을 다시 설치해 주세요.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if !intercom.status.isEmpty {
                        Text(intercom.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("저장·입장") {
                        intercom.surface = .control
                        intercom.applySettings(intercomDraft)
                    }
                    Button("연결 끊기") {
                        intercomDraft.enabled = false
                        intercom.applySettings(intercomDraft)
                    }
                } header: {
                    Text("스마트인터컴")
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
        .presentationDetents([.large])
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

    /// 맥·iPad: 3열 1:1:1 균등 · 창 가로 100% · 좌우 14px. 리사이즈·전체화면 반응.
    private var threeColumnLayout: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                NdiControlSlotView(
                    slot: slots.slot(index),
                    index: index,
                    ndiSources: ndiSources,
                    claims: claims,
                    onRequestNdi: { name in requestNdi(slotIndex: index, name: name) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }

    /// 아이폰: CAM 탭(이름+상태 점) + 1칸. 가로 Safe Area 100% · 좌우 12px.
    private var phoneLayout: some View {
        VStack(spacing: 0) {
            phoneCamTabs
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            // 이름 탭 아래. 오른쪽 카메라 이름과 패드·속도·REC는 가리지 않음.
            ZStack(alignment: .top) {
                NdiControlSlotView(
                    slot: slots.slot(phoneSlot),
                    index: phoneSlot,
                    ndiSources: ndiSources,
                    claims: claims,
                    openNdiToken: phoneOpenNdiToken,
                    onRequestNdi: { name in requestNdi(slotIndex: phoneSlot, name: name) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)
                PhoneCamIntercomOverlay(intercom: intercom, topPad: 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 아이폰 탭: 카메라 이름 + 링크 점. 같은 탭 재탭 → NDI 선택(중복 camBar 대체).
    private var phoneCamTabs: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { i in
                let selected = phoneSlot == i
                Button {
                    if phoneSlot == i {
                        phoneOpenNdiToken &+= 1
                    } else {
                        phoneSlot = i
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(phoneTabDot(i))
                            .frame(width: 7, height: 7)
                        Text(slotTabTitle(i))
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(selected ? Color.white.opacity(0.18) : Color.white.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(selected ? Color.cyan.opacity(0.55) : Color.white.opacity(0.10), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .id(tabEpoch)
    }

    private func phoneTabDot(_ index: Int) -> Color {
        switch slots.slot(index).session.linkState {
        case .online: return Color(red: 0.35, green: 0.82, blue: 0.45)
        case .connecting, .reconnecting, .discovering: return Color(red: 0.95, green: 0.78, blue: 0.28)
        case .offline: return Color.gray.opacity(0.55)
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
        // 새 기기만: 이전 추적/스틱·NDI/TCP/미리보기를 끊고 붙임.
        slot.session.ndi.clearReceivedPreview(note: "카메라 바꿈")
        slot.session.clearLocalTrackMirror()
        slot.session.disconnect(haltDrive: true)
        slot.session.ndi.stop()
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
