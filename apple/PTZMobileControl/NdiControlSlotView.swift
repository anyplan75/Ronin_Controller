import SwiftUI

/// 한 칸: 큰 16:9 미리보기 · 시트에서만 NDI 선택 · 앱 프리셋 · Osmo/Visca 조종.
struct NdiControlSlotView: View {
    @ObservedObject var slot: NdiControlSlotModel
    /// Osmo BLE를 직접 관찰 → 연결됨 즉시 상태·패드 활성(재진입 없이).
    @ObservedObject private var ble: PhoneCamBleGimbal
    let index: Int
    @ObservedObject var ndiSources: PhoneCamNdiSourceBrowser
    @ObservedObject var claims: NdiClaimBus
    /// 아이폰: 탭 재탭 토큰이 바뀌면 NDI 시트를 연다. 맥·iPad는 0 유지.
    var openNdiToken: Int = 0
    var onRequestNdi: (String) -> Void
    @Environment(\.ndiControlLayoutChrome) private var chrome
    @State private var showNdiSheet = false
    @State private var showTcpAdvanced = false
    @State private var showDriveMenu = false
    @State private var openedReady = false
    @State private var confirmCalibrate = false
    @State private var calibNote = ""
    @State private var presetsExpanded = true

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let board = Color(red: 0.12, green: 0.13, blue: 0.15)
    private var isPhone: Bool { chrome.isPhonePortrait }

    init(
        slot: NdiControlSlotModel,
        index: Int,
        ndiSources: PhoneCamNdiSourceBrowser,
        claims: NdiClaimBus,
        openNdiToken: Int = 0,
        onRequestNdi: @escaping (String) -> Void
    ) {
        self.slot = slot
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
        self.index = index
        self.ndiSources = ndiSources
        self.claims = claims
        self.openNdiToken = openNdiToken
        self.onRequestNdi = onRequestNdi
    }

    /// 탭/칸 라벨: 선택 후 카메라 이름만. 미선택이면 「카메라」.
    var tabTitle: String {
        let onvif = slot.session.onvifPreview.activeHost
        if !onvif.isEmpty { return onvif }
        let raw = slot.session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return "카메라" }
        return displayCamName(raw)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 아이폰: 탭에 이름·점 있음 → 중복「카메라 ∨」바 제거. 송출/절전만 얇은 줄.
            if isPhone {
                phoneUtilityBar
            } else {
                camBar
            }
            // 미리보기 16:9 · 열/화면 가로 100%.
            ndiPreview
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color.black)
            Divider().overlay(Color.white.opacity(0.12))
            driveBar
                .padding(.horizontal, isPhone ? 0 : 6)
                .padding(.vertical, isPhone ? 2 : 4)
                .frame(minHeight: isPhone ? 34 : nil)
                .frame(maxWidth: .infinity)
            Divider().overlay(Color.white.opacity(0.12))
            // 프리셋: 아이폰은 높이·글자 축소·접기. 맥 3열은 기존.
            presetsSection
                .padding(.horizontal, isPhone ? 0 : 6)
                .padding(.vertical, isPhone ? 2 : 2)
                .frame(maxWidth: .infinity)
                .layoutPriority(-1)
            Divider().overlay(Color.white.opacity(0.12))
            // 남는 사각 = 패드(미리보기 위·조종 아래 구조 유지).
            NdiControlPad(slot: slot)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            if showTcpAdvanced {
                tcpAdvancedBar
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            if slot.driveKind == .viscaPtz {
                ptzHostBar
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(board)
        .overlay(
            Rectangle()
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .sheet(isPresented: $showNdiSheet) { ndiPickSheet }
        .sheet(isPresented: $showDriveMenu) { drivePickSheet }
        .onAppear {
            scrubJunkHostFields()
            if isPhone { presetsExpanded = false }
        }
        .onChange(of: openNdiToken) { _ in
            guard isPhone, openNdiToken > 0 else { return }
            showNdiSheet = true
        }
    }

    /// 아이폰: 탭 아래 중복 카메라 바 대신 송출·절전만.
    @ViewBuilder
    private var phoneUtilityBar: some View {
        if slot.isPhoneCamConnected {
            HStack(spacing: 6) {
                if let held = heldLabel {
                    Text(held)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                camBarToggle(
                    title: remotePortrait ? "세로" : "가로",
                    systemImage: remotePortrait ? "iphone" : "iphone.landscape",
                    on: true
                ) { slot.session.setRemoteSendPortrait(!remotePortrait) }
                camBarToggle(
                    title: "절전",
                    systemImage: slot.session.blackout ? "moon.fill" : "moon",
                    on: slot.session.blackout
                ) { slot.session.setBlackout(!slot.session.blackout) }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var presetsSection: some View {
        if isPhone {
            VStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        presetsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("프리셋")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(ink.opacity(0.75))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: presetsExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if presetsExpanded {
                    presetsBlock(compact: true)
                }
            }
        } else {
            presetsBlock(compact: false)
        }
    }

    private func scrubJunkHostFields() {
        if isLoopbackHost(slot.session.ipDraft) { slot.session.ipDraft = "" }
        if isLoopbackHost(slot.session.deviceName) { slot.session.deviceName = "" }
        let det = slot.session.detail.lowercased()
        if det.contains("127.0.0.1") || det.contains("localhost") {
            slot.session.detail = ""
        }
    }

    private var camBar: some View {
        HStack(spacing: 6) {
            Button { showNdiSheet = true } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(linkColor)
                        .frame(width: 8, height: 8)
                    Text(tabTitle)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            if let held = heldLabel {
                Text(held)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
            if slot.isPhoneCamConnected {
                camBarToggle(
                    title: remotePortrait ? "세로" : "가로",
                    systemImage: remotePortrait ? "iphone" : "iphone.landscape",
                    on: true
                ) { slot.session.setRemoteSendPortrait(!remotePortrait) }
                camBarToggle(
                    title: "절전",
                    systemImage: slot.session.blackout ? "moon.fill" : "moon",
                    on: slot.session.blackout
                ) { slot.session.setBlackout(!slot.session.blackout) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.35))
    }

    /// Camera가 알려준 송출 방향. 구버전 Camera면 받은 영상 비율로.
    private var remotePortrait: Bool {
        if let p = slot.session.remoteSendPortrait { return p }
        if let img = slot.session.ndi.previewImage { return img.height > img.width }
        return false
    }

    private func camBarToggle(
        title: String,
        systemImage: String,
        on: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(on ? Color.white : ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                on ? Color(red: 0.18, green: 0.5, blue: 0.93) : Color.white.opacity(0.12),
                in: Capsule()
            )
            .fixedSize()
        }
        .buttonStyle(.plain)
    }

    private var heldLabel: String? {
        let name = slot.session.ndiName
        guard !name.isEmpty else { return nil }
        return claims.labelIfHeld(kind: "ndi", key: name)
    }

    private var ndiPickSheet: some View {
        NavigationStack {
            List {
                Section {
                    if slot.onvifSearching {
                        Text("ONVIF 찾는 중…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if slot.onvifHosts.isEmpty {
                        Text("같은 망 PTZ 없음 · 갱신 또는 고급에서 IP")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(slot.onvifHosts) { item in
                        Button {
                            slot.selectOnvifHost(item.host, endpoint: item.endpoint)
                            showNdiSheet = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.host)
                                    Text("ONVIF · Visca")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if slot.session.onvifPreview.activeHost == item.host {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } header: {
                    Text("PTZ (ONVIF)")
                }
                Section {
                    if visibleSources.isEmpty {
                        Text(ndiSources.note.isEmpty ? "소스 없음 · NDI 갱신" : ndiSources.note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(visibleSources) { item in
                        let held = claims.labelIfHeld(kind: "ndi", key: item.name)
                        Button {
                            slot.session.onvifPreview.stop()
                            onRequestNdi(item.name)
                            showNdiSheet = false
                        } label: {
                            HStack {
                                Text(displayCamName(item.name))
                                Spacer()
                                if slot.session.ndiName == item.name {
                                    Image(systemName: "checkmark")
                                }
                                if let held {
                                    Text(held).font(.caption2).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                } header: {
                    Text("NDI")
                }
                Section {
                    DisclosureGroup("고급") {
                        TextField("PTZ IP", text: $slot.ptzHostDraft)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                        TextField("ONVIF 사용자", text: $slot.ptzUserDraft)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                        SecureField("ONVIF 비밀번호", text: $slot.ptzPasswordDraft)
                        Button("이 IP로 ONVIF 연결") {
                            slot.savePtzCredentials()
                            slot.selectOnvifHost(slot.ptzHostDraft)
                            showNdiSheet = false
                        }
                        if let rtsp = slot.session.onvifPreview.rtspURL {
                            Text("RTSP \(rtsp.absoluteString)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                Section {
                    Button("해제", role: .destructive) {
                        slot.clearStaleConnection(reason: "해제")
                        showNdiSheet = false
                    }
                }
            }
            .navigationTitle("카메라")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showNdiSheet = false }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("갱신") {
                        ndiSources.start()
                        slot.refreshOnvifHosts()
                    }
                }
            }
            .onAppear {
                ndiSources.start()
                slot.refreshOnvifHosts()
            }
        }
    }

    private var visibleSources: [PhoneCamNdiSourceBrowser.Item] {
        // NDI 전체 이름 `LOCALHOST (RoninPhoneCam-…)` 는 아이폰 기본 호스트 — 목록 유지.
        ndiSources.items.filter { !isPureLoopbackSourceName($0.name) }
    }

    /// 가로 16:9 틀 고정. 영상 비율에 맞춰 잘림·레터박스 없이 채움(틀=16:9).
    /// 추적 ON이면 Camera와 같은 박스·탭·구역(오버레이, 틀 밖 레이아웃 안 침범).
    private var previewCGImage: CGImage? {
        slot.session.onvifPreview.previewImage ?? slot.session.ndi.previewImage
    }

    private var ndiPreview: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let img = previewCGImage {
                    Image(decorative: img, scale: 1.0)
                        .resizable()
                        .interpolation(.low)
                        .frame(
                            width: previewDrawSize(img: img, box: geo.size).width,
                            height: previewDrawSize(img: img, box: geo.size).height
                        )
                } else if slot.session.onvifPreview.isRunning {
                    VStack(spacing: 4) {
                        ProgressView()
                        Text(slot.session.onvifPreview.statusNote.isEmpty
                              ? "ONVIF 연결 중"
                              : slot.session.onvifPreview.statusNote)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                    .foregroundColor(Color.white.opacity(0.7))
                } else if !slot.session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(spacing: 4) {
                        Image(systemName: "video.slash")
                            .font(.title3)
                        Text("오프라인 · 카메라 신호 없음")
                            .font(.caption)
                    }
                    .foregroundColor(Color.white.opacity(0.55))
                }
                if slot.session.subjectTracking {
                    ControlSubjectTrackOverlay(
                        phase: slot.session.remoteTrackPhase,
                        target: slot.session.remoteTrackTarget,
                        imageSize: previewCGImage.map {
                            CGSize(width: $0.width, height: $0.height)
                        }
                    )
                    .allowsHitTesting(false)
                    Color.clear
                        .contentShape(Rectangle())
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 0)
                                .onEnded { value in
                                    let img = previewCGImage
                                    let box = controlImageDrawRect(
                                        imageSize: img.map { CGSize(width: $0.width, height: $0.height) },
                                        in: geo.size
                                    )
                                    let p = CGPoint(
                                        x: min(1, max(0, (value.location.x - box.minX) / max(box.width, 1))),
                                        y: min(1, max(0, (value.location.y - box.minY) / max(box.height, 1)))
                                    )
                                    slot.session.subjectTrackTap(at: p)
                                }
                        )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(alignment: .bottom) {
                if slot.session.subjectTracking {
                    HStack(spacing: 4) {
                        ForEach(SubjectTrackRegion.allCases, id: \.self) { region in
                            Button {
                                slot.session.setSubjectTrackRegion(region)
                            } label: {
                                Text(region.titleKo)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(
                                        slot.session.remoteTrackRegion == region
                                        ? Color.white : ink.opacity(0.85)
                                    )
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(slot.session.remoteTrackRegion == region
                                                  ? Color(red: 0.18, green: 0.62, blue: 0.38)
                                                  : Color.black.opacity(0.55))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 6)
                }
            }
        }
    }

    private func previewDrawSize(img: CGImage, box: CGSize) -> CGSize {
        let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
        let boxAspect = box.width / max(box.height, 1)
        if abs(aspect - boxAspect) < 0.02 {
            return box
        }
        if aspect > boxAspect {
            return CGSize(width: box.width, height: box.width / aspect)
        }
        return CGSize(width: box.height * aspect, height: box.height)
    }

    /// PTZ 전용 · 상태 — 한 줄. 아이폰은 높이 32~36 · 가로 넘침 금지.
    private var driveBar: some View {
        let chipPadV: CGFloat = isPhone ? 4 : 6
        let chipPadH: CGFloat = isPhone ? 6 : 12
        return HStack(spacing: isPhone ? 4 : 6) {
            driveChip(.viscaPtz, "PTZ", padH: chipPadH, padV: chipPadV)
            Button {
                slot.setDriveKind(slot.driveKind == .previewOnly ? .viscaPtz : .previewOnly)
            } label: {
                Text(slot.driveKind == .previewOnly ? "미리보기" : "Visca")
                    .font((isPhone ? Font.caption2 : Font.caption).weight(.bold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, isPhone ? 6 : 10)
                    .padding(.vertical, isPhone ? 4 : 8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .fixedSize()
            Text(slot.driveNote.isEmpty ? slot.driveStatusTitle : slot.driveNote)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(ink.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
        }
        .frame(maxWidth: .infinity)
    }

    /// 끊김/페어·경유 상태. 한 줄·말줄임 · 남는 폭 채움.
    private var osmoStatusChip: some View {
        Button { showDriveMenu = true } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(osmoDotColor)
                    .frame(width: 8, height: 8)
                Text(slot.osmoPairLine)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("페어")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white.opacity(0.08))
            )
        }
        .buttonStyle(.plain)
    }

    private var osmoDotColor: Color {
        if slot.isRelayDriveReady {
            return Color(red: 0.35, green: 0.82, blue: 0.45)
        }
        let s = slot.osmoPairLine
        if s.contains("연결 중") {
            return Color(red: 0.95, green: 0.78, blue: 0.28)
        }
        return Color.gray.opacity(0.55)
    }

    private func driveChip(
        _ kind: NdiControlSlotModel.DriveKind,
        _ title: String,
        padH: CGFloat = 12,
        padV: CGFloat = 6
    ) -> some View {
        let on = slot.driveKind == kind
        return Button {
            slot.setDriveKind(kind)
            if kind == .osmoBle { showDriveMenu = true }
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .padding(.horizontal, padH)
                .padding(.vertical, padV)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(on ? Color.white.opacity(0.22) : Color.white.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(on ? Color.cyan.opacity(0.7) : Color.clear, lineWidth: 1)
                )
                .foregroundStyle(ink)
        }
        .buttonStyle(.plain)
    }

    /// 연결되면 기종명만. Control→WiFi→폰→BLE.
    private var drivePickSheet: some View {
        NavigationStack {
            List {
                Section {
                    Text(slot.osmoPairLine)
                        .font(.headline.weight(.bold))
                    if slot.isRelayDriveReady {
                        Text("연결됨")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if slot.isPhoneCamConnected {
                        Text("Camera에서 Osmo 목록 선택·점유 후 여기에 기종 표시")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("다시 확인") {
                            slot.setDriveKind(.osmoBle)
                            slot.session.bindPhoneCamControl(force: true)
                        }
                        .font(.body.weight(.semibold))
                    } else {
                        Text("폰캠을 먼저 고르세요.")
                            .foregroundStyle(.secondary)
                    }
                }
                if slot.isRelayDriveReady {
                    Section {
                        HStack {
                            Button("◀ 수평") { calibSent(slot.adjustOsmoRoll(step: -1), "수평 조정 ◀") }
                                .frame(maxWidth: .infinity)
                            Divider()
                            Button("수평 ▶") { calibSent(slot.adjustOsmoRoll(step: 1), "수평 조정 ▶") }
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderless)
                        Button("자동 캘리브레이션") { confirmCalibrate = true }
                            .disabled(slot.session.remoteCalibration?.running == true)
                        if let c = slot.session.remoteCalibration {
                            Text(c.text)
                                .font(.body.weight(.semibold).monospacedDigit())
                                .foregroundStyle(c.state == 0 ? .green : (c.running ? .cyan : .orange))
                        } else {
                            Text(calibNote.isEmpty ? "수평 조정은 누를 때마다 한 칸" : calibNote)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("캘리브레이션")
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .alert("자동 캘리브레이션", isPresented: $confirmCalibrate) {
                Button("시작") { calibSent(slot.autoCalibrateOsmo(), "자동 캘리브레이션") }
                Button("취소", role: .cancel) {}
            } message: {
                Text("Osmo를 평평한 곳에 내려놓았나요? 끝날 때까지 손대지 마세요.")
            }
            .navigationTitle("Osmo")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showDriveMenu = false }
                }
            }
            .onAppear {
                calibNote = ""
                // 이미 연결된 채로 열면 캘리브레이션 쓰려고 연 것 → 자동으로 닫지 않음.
                openedReady = slot.isPhoneCamConnected && slot.isRelayDriveReady
                slot.session.ble.disconnect()
                slot.setDriveKind(.osmoBle)
                guard slot.isPhoneCamConnected else { return }
                slot.session.bindPhoneCamControl()
            }
            .onChange(of: slot.session.linkState) { st in
                if !openedReady, slot.isPhoneCamConnected, st == .online, slot.isRelayDriveReady {
                    showDriveMenu = false
                }
            }
            .onChange(of: slot.session.bleStatus) { _ in
                if !openedReady, slot.isPhoneCamConnected, slot.isRelayDriveReady {
                    showDriveMenu = false
                }
            }
        }
    }

    private func calibSent(_ ok: Bool, _ what: String) {
        calibNote = ok ? "\(what) 보냄" : "Camera 연결이 끊겨 못 보냄"
    }

    private var ptzHostBar: some View {
        HStack(spacing: 6) {
            TextField("PTZ IP", text: Binding(
                get: { slot.ptzHostDraft },
                set: {
                    slot.ptzHostDraft = $0
                    slot.saveDrive()
                    slot.onAppSettingsChanged?()
                }
            ))
            .textFieldStyle(.roundedBorder)
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            .textInputAutocapitalization(.never)
            #endif
            TextField("포트", text: Binding(
                get: { String(slot.ptzViscaPort) },
                set: {
                    if let v = Int($0), v > 0 {
                        slot.ptzViscaPort = v
                        slot.saveDrive()
                    }
                }
            ))
            .frame(width: 56)
            .textFieldStyle(.roundedBorder)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
        }
        .font(.caption)
    }

    /// 뮤뱅 프리셋 3×3. 탭 한 번 = 칸 강조만 · 같은 칸 다시 탭(3초 안) = 실행.
    /// compact(아이폰): 칸 높이 ~34 · 글자 축소.
    private func presetsBlock(compact: Bool) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: compact ? 28 : 40), spacing: compact ? 3 : 4), count: 3),
            spacing: compact ? 3 : 4
        ) {
            ForEach(MusicBankCombo.all) { combo in
                NdiPresetCell(
                    title: combo.title,
                    armed: slot.armedComboId == combo.id,
                    running: slot.runningComboId == combo.id,
                    ink: ink,
                    compact: compact,
                    onTap: { slot.tapCombo(combo.id) }
                )
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var tcpAdvancedBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField("TCP IP", text: Binding(
                    get: { slot.session.ipDraft },
                    set: { slot.session.ipDraft = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                #endif
                Button("연결") { slot.session.connectFromDraft() }
                    .buttonStyle(.borderedProminent)
                Button("찾기") { slot.session.startDiscover() }
                    .buttonStyle(.bordered)
            }
            .font(.caption)
            let found = slot.session.discovery.found.filter { !isLoopbackHost($0.host) }
            if !found.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(found) { item in
                            Button(displayCamName(item.name)) {
                                slot.session.connectFound(item)
                                slot.onAppSettingsChanged?()
                            }
                            .font(.caption2)
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    /// 표시: 저장 이름만. 짧게 `이름 (Local)`.
    private func displayCamName(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "카메라" }
        let name = PhoneCamNdiBridge.displayLabel(fromNdiName: t, limit: 16)
        if name.isEmpty || name == "카메라" { return "카메라" }
        if name.hasSuffix("(Local)") { return name }
        return "\(name) (Local)"
    }

    /// TCP 호스트·IP 초안용. LOCALHOST 단독은 버림.
    private func isLoopbackHost(_ host: String) -> Bool {
        PhoneCamNdiBridge.isJunkHostLabel(host)
    }

    /// NDI 목록용. `LOCALHOST (스트림)` 형태는 남겨 둔다.
    private func isPureLoopbackSourceName(_ name: String) -> Bool {
        let h = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.isEmpty { return true }
        if h == "localhost" || h == "127.0.0.1" || h == "::1" { return true }
        if h.hasPrefix("localhost:") || h.hasPrefix("127.0.0.1:") { return true }
        return false
    }

    private var linkColor: Color {
        switch slot.session.linkState {
        case .online: return Color(red: 0.35, green: 0.82, blue: 0.45)
        case .connecting, .reconnecting, .discovering: return Color(red: 0.95, green: 0.78, blue: 0.28)
        case .offline: return Color.gray.opacity(0.55)
        }
    }
}

/// Control NDI 미리보기용 추적 박스(Camera SubjectTrackOverlay와 동일 색).
private struct ControlSubjectTrackOverlay: View {
    let phase: SubjectTrackPhase
    let target: SubjectTrackTarget?
    /// 받은 영상 크기. 세로 영상은 16:9 틀 안에 레터박스되므로 박스도 그 영상 칸에 맞춤.
    var imageSize: CGSize? = nil

    var body: some View {
        GeometryReader { geo in
            if let t = target, phase != .idle {
                let box = imageDrawRect(imageSize: imageSize, in: geo.size)
                let r = CGRect(
                    x: box.minX + t.rect.origin.x * box.width,
                    y: box.minY + t.rect.origin.y * box.height,
                    width: t.rect.width * box.width,
                    height: t.rect.height * box.height
                )
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(t.locked ? Color(red: 0.13, green: 0.77, blue: 0.37) : Color.orange, lineWidth: 2)
                    .frame(width: max(8, r.width), height: max(8, r.height))
                    .position(x: r.midX, y: r.midY)
            }
        }
    }

    /// 미리보기와 같이 영상 비율로 맞춘 칸. 모르면 틀 전체.
    private func imageDrawRect(imageSize: CGSize?, in box: CGSize) -> CGRect {
        controlImageDrawRect(imageSize: imageSize, in: box)
    }
}

/// Control 미리보기 틀 안에서 영상이 그려지는 칸. 박스·탭이 같이 씀.
private func controlImageDrawRect(imageSize: CGSize?, in box: CGSize) -> CGRect {
        guard let imageSize, imageSize.width > 1, imageSize.height > 1 else {
            return CGRect(origin: .zero, size: box)
        }
        let aspect = imageSize.width / imageSize.height
        let boxAspect = box.width / max(box.height, 1)
        let draw: CGSize
        if abs(aspect - boxAspect) < 0.02 {
            draw = box
        } else if aspect > boxAspect {
            draw = CGSize(width: box.width, height: box.width / aspect)
        } else {
            draw = CGSize(width: box.height * aspect, height: box.height)
        }
        return CGRect(
            x: (box.width - draw.width) * 0.5,
            y: (box.height - draw.height) * 0.5,
            width: draw.width,
            height: draw.height
        )
    }

/// 프리셋 칸 UI 분리(컴파일 부담↓). 강조(armed) = 한 번 더 누르면 실행.
private struct NdiPresetCell: View {
    let title: String
    let armed: Bool
    let running: Bool
    let ink: Color
    var compact: Bool = false
    let onTap: () -> Void

    private var fill: Color {
        if armed { return Color.white.opacity(0.30) }
        if running { return Color.white.opacity(0.18) }
        return Color.white.opacity(0.10)
    }

    private var stroke: Color {
        if armed { return Color.cyan.opacity(0.9) }
        if running { return Color.cyan.opacity(0.45) }
        return Color.white.opacity(0.18)
    }

    var body: some View {
        Text(title)
            .font(compact ? .system(size: 10, weight: .semibold) : .caption.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, compact ? 2 : 4)
            .padding(.vertical, compact ? 0 : 8)
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 34 : nil)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(stroke, lineWidth: armed ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
    }
}
