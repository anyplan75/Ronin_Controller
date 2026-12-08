import SwiftUI

/// 한 칸: 캠이름+BLE/WiFi · 16:9 미리보기 · P1–P8 · 모드·패드(아래 카드).
struct NdiControlSlotView: View {
    @ObservedObject var slot: NdiControlSlotModel
    @ObservedObject private var ble: PhoneCamBleGimbal
    let index: Int
    @ObservedObject var ndiSources: PhoneCamNdiSourceBrowser
    @ObservedObject var claims: NdiClaimBus
    var presetMode: NdiPresetChromeMode
    var previewOn: Bool
    var uiLocked: Bool
    var onRequestNdi: (String) -> Void
    @State private var showNdiSheet = false
    @State private var showTcpAdvanced = false
    @State private var showPtzSheet = false
    @State private var showDriveMenu = false
    @State private var presetLongId: String?
    @State private var showPresetSave = false
    @State private var presetNameDraft = ""

    private let ink = NdiControlTheme.ink
    private let board = NdiControlTheme.panel
    private let accent = NdiControlTheme.accent

    init(
        slot: NdiControlSlotModel,
        index: Int,
        ndiSources: PhoneCamNdiSourceBrowser,
        claims: NdiClaimBus,
        presetMode: NdiPresetChromeMode,
        previewOn: Bool,
        uiLocked: Bool,
        onRequestNdi: @escaping (String) -> Void
    ) {
        self.slot = slot
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
        self.index = index
        self.ndiSources = ndiSources
        self.claims = claims
        self.presetMode = presetMode
        self.previewOn = previewOn
        self.uiLocked = uiLocked
        self.onRequestNdi = onRequestNdi
    }

    var tabTitle: String {
        let raw = slot.session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return "CAM \(index + 1) · 대기 중" }
        return "CAM \(index + 1) · \(displayCamName(raw))"
    }

    private let camBarH: CGFloat = 44
    private let presetsH: CGFloat = 88 // 2행 × 40pt + 간격

    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.height < 520
            // 컨트롤 카드(모드+원형패드+줌+하단) 최소 높이. 미리보기를 삼키지 않음.
            let minPad: CGFloat = tight ? 168 : 210
            let fixed = camBarH + presetsH + 12
            let idealPreview = geo.size.width * 9.0 / 16.0
            let maxPreview = max(64, geo.size.height - fixed - minPad)
            let previewH = min(idealPreview, maxPreview)
            let padH = max(minPad, geo.size.height - fixed - previewH)

            VStack(spacing: 0) {
                // 상단 모니터 카드
                VStack(spacing: 0) {
                    camBar
                        .frame(height: camBarH)
                    ndiPreview
                        .frame(width: geo.size.width - 8, height: previewH)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(.horizontal, 4)
                    presetsBlock
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .frame(height: presetsH)
                }
                .background(
                    RoundedRectangle(cornerRadius: NdiControlTheme.radiusCard)
                        .fill(board)
                )
                .padding(.bottom, 4)

                // 하단 컨트롤 카드
                NdiControlPad(slot: slot, uiLocked: uiLocked)
                    .frame(width: geo.size.width, height: padH)
                    .background(
                        RoundedRectangle(cornerRadius: NdiControlTheme.radiusCard)
                            .fill(board)
                    )
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .padding(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NdiControlTheme.canvas)
        .sheet(isPresented: $showNdiSheet) { ndiPickSheet }
        .sheet(isPresented: $showDriveMenu) { drivePickSheet }
        .sheet(isPresented: $showTcpAdvanced) { tcpSheet }
        .sheet(isPresented: $showPtzSheet) { ptzSheet }
        .alert("이름 입력 후 저장", isPresented: $showPresetSave) {
            TextField("프리셋 이름", text: $presetNameDraft)
            Button("저장") {
                let name = presetNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let id = presetLongId, !name.isEmpty else {
                    presetLongId = nil
                    return
                }
                slot.capturePreset(id, titleOverride: name)
                presetLongId = nil
            }
            Button("취소", role: .cancel) { presetLongId = nil }
        } message: {
            Text("이름을 넣고 저장. 기기 본체 프리셋은 안 건드림.")
        }
        .onAppear {
            scrubJunkHostFields()
            slot.ensurePresetCount(8)
            slot.syncDriveToConnectedCam()
        }
        .onChange(of: slot.session.ndiName) { _ in
            slot.syncDriveToConnectedCam()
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
            Button {
                guard !uiLocked else { return }
                showNdiSheet = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(linkColor)
                        .frame(width: 8, height: 8)
                    Text(tabTitle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(NdiControlTheme.inkDim)
                }
            }
            .buttonStyle(.plain)
            .disabled(uiLocked)
            .onLongPressGesture(minimumDuration: 0.5) {
                // 목업엔 없음 · 확실 PTZ만 IP 시트(길게).
                guard !uiLocked, slot.isCertainPtzConnected || slot.driveKind == .viscaPtz else { return }
                slot.setDriveKind(.viscaPtz)
                showPtzSheet = true
            }

            Spacer(minLength: 0)

            if let held = heldLabel {
                Text(held)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }

            // 목업: BLE / WiFi만. PTZ는 설정·자동판별 경로.
            osmoLinkChip(.osmoBle, "BLE")
            osmoLinkChip(.cameraTcp, "WiFi")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private var heldLabel: String? {
        let name = slot.session.ndiName
        guard !name.isEmpty else { return nil }
        return claims.labelIfHeld(kind: "ndi", key: name)
    }

    /// 할당된 16:9 틀 안 aspect-fit + 3×3 격자 + LIVE/무신호.
    private var ndiPreview: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if previewOn, let img = slot.session.ndi.previewImage {
                    let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
                    let fitByW = geo.size.width / max(aspect, 0.01)
                    let drawH = fitByW <= geo.size.height ? fitByW : geo.size.height
                    let drawW = drawH * aspect
                    Image(decorative: img, scale: 1.0)
                        .resizable()
                        .interpolation(.low)
                        .frame(width: drawW, height: drawH)
                } else if !hasNdiSignal {
                    VStack(spacing: 6) {
                        Text("신호 대기 중")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(NdiControlTheme.inkDim)
                        Label("NO SIGNAL", systemImage: "video.slash")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(NdiControlTheme.inkDim)
                    }
                } else if !previewOn {
                    Text("미리보기 끔")
                        .font(.caption)
                        .foregroundStyle(NdiControlTheme.inkDim)
                }

                // 3×3 격자(플랫 1px)
                Path { p in
                    let w = geo.size.width
                    let h = geo.size.height
                    for i in 1...2 {
                        let x = w * CGFloat(i) / 3
                        p.move(to: CGPoint(x: x, y: 0))
                        p.addLine(to: CGPoint(x: x, y: h))
                        let y = h * CGFloat(i) / 3
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: w, y: y))
                    }
                }
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                .allowsHitTesting(false)

                VStack {
                    HStack {
                        Text(hasNdiSignal ? "1080p60 · NDI" : "NDI")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(NdiControlTheme.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(NdiControlTheme.canvas.opacity(0.85)))
                        Spacer()
                        if hasNdiSignal && previewOn {
                            Text("● LIVE")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(NdiControlTheme.live)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 4).fill(NdiControlTheme.canvas.opacity(0.85)))
                        }
                    }
                    .padding(6)
                    Spacer()
                    if slot.session.subjectTracking {
                        // 목업: 중앙 초록 타겟 박스 + 「● 추적 중」
                        ZStack {
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(NdiControlTheme.live, lineWidth: 2)
                                .frame(width: min(geo.size.width * 0.34, 140), height: min(geo.size.height * 0.42, 120))
                            Text("● 추적 중")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(NdiControlTheme.live)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 4).fill(NdiControlTheme.canvas.opacity(0.8)))
                        }
                        .padding(.bottom, geo.size.height * 0.18)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var hasNdiSignal: Bool {
        slot.session.ndi.previewImage != nil
            && !slot.session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var presetsBlock: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 36), spacing: 4), count: 4),
            spacing: 4
        ) {
            ForEach(slot.presets) { preset in
                NdiPresetCell(
                    title: preset.title,
                    selected: slot.selectedPresetId == preset.id,
                    saved: slot.isPresetSaved(preset.id),
                    ink: ink,
                    accent: accent,
                    onTap: { handlePresetTap(preset) }
                )
            }
        }
    }

    private func handlePresetTap(_ preset: NdiControlSlotModel.PosePreset) {
        switch presetMode {
        case .recall:
            slot.recallPreset(preset.id)
        case .save:
            guard !uiLocked else { return }
            presetLongId = preset.id
            presetNameDraft = slot.isPresetSaved(preset.id)
                ? (slot.presets.first(where: { $0.id == preset.id })?.title ?? preset.title)
                : preset.title
            showPresetSave = true
        case .delete:
            guard !uiLocked else { return }
            slot.clearPreset(preset.id)
        }
    }

    private func osmoLinkChip(_ kind: NdiControlSlotModel.DriveKind, _ title: String) -> some View {
        chipButton(title: title, on: slot.driveKind == kind) {
            guard !uiLocked else { return }
            slot.setOsmoLink(kind)
            switch kind {
            case .osmoBle:
                showDriveMenu = true
            case .cameraTcp:
                showTcpAdvanced = true
                slot.session.startDiscover()
                slot.session.ensurePhoneCamTcpLink()
            default:
                break
            }
        }
    }

    private func chipButton(title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(ink)
                .frame(height: NdiControlTheme.chipH)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: NdiControlTheme.radiusControl)
                        .fill(on ? accent : NdiControlTheme.chip)
                )
        }
        .buttonStyle(.plain)
        .disabled(uiLocked)
    }

    private var ndiPickSheet: some View {
        NavigationStack {
            List {
                Section {
                    if visibleSources.isEmpty {
                        Text(ndiSources.note.isEmpty ? "소스 없음 · 설정에서 NDI 갱신" : ndiSources.note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(visibleSources) { item in
                        let held = claims.labelIfHeld(kind: "ndi", key: item.name)
                        Button {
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
                }
                Section {
                    Button("해제", role: .destructive) {
                        slot.session.ndi.stop()
                        slot.session.ndiName = ""
                        slot.session.disconnect()
                        slot.syncDriveToConnectedCam()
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
                    Button("갱신") { ndiSources.start() }
                }
            }
            .onAppear { ndiSources.start() }
        }
    }

    private var visibleSources: [PhoneCamNdiSourceBrowser.Item] {
        ndiSources.items.filter { !isLoopbackHost($0.name) }
    }

    private var drivePickSheet: some View {
        let list = ble.seen
        return NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(osmoDotColor)
                        .frame(width: 10, height: 10)
                    Text(slot.osmoPairLine)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.35))

                List {
                    Section {
                        Button {
                            slot.setDriveKind(.osmoBle)
                            ble.showAllNearby = false
                            ble.startScan()
                        } label: {
                            Text(ble.phase == .scanning ? "스캔 중…" : "스캔")
                                .font(.body.weight(.semibold))
                        }
                        if ble.isDriveReady || ble.phase == .connecting {
                            Button("끊기", role: .destructive) {
                                ble.disconnect()
                                slot.session.gimbalName = ""
                            }
                        }
                    } footer: {
                        Text("직접 BLE · 스캔 → 목록 탭 → 연결됨 · 근거리. 멀면 WiFi(폰경유).")
                            .font(.caption2)
                    }

                    Section("목록") {
                        if list.isEmpty {
                            Text(ble.phase == .scanning ? "찾는 중…" : "스캔을 누르세요")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(list) { item in
                            Button {
                                slot.setDriveKind(.osmoBle)
                                ble.connect(item)
                                slot.session.gimbalName = item.name
                            } label: {
                                HStack {
                                    Text(item.name.isEmpty ? item.kind.title : item.name)
                                    Spacer()
                                    if ble.linkedName == item.name, ble.isDriveReady {
                                        Text("연결됨")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                        }
                    }
                }
                #if os(iOS)
                .listStyle(.insetGrouped)
                #endif
            }
            .navigationTitle("Osmo 페어")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showDriveMenu = false }
                }
            }
            .onAppear {
                slot.setDriveKind(.osmoBle)
                if !ble.isDriveReady, ble.phase != .scanning, ble.phase != .connecting {
                    ble.showAllNearby = false
                    ble.startScan()
                }
            }
            .onChange(of: ble.phase) { phase in
                if phase == .ready {
                    showDriveMenu = false
                }
            }
        }
    }

    private var osmoDotColor: Color {
        switch slot.osmoPairLine {
        case let s where s.hasPrefix("연결됨"):
            return Color(red: 0.35, green: 0.82, blue: 0.45)
        case let s where s.hasPrefix("실패") || s == "끊김":
            return Color.gray.opacity(0.55)
        case "스캔 중", "목록 탭", "연결 중":
            return Color(red: 0.95, green: 0.78, blue: 0.28)
        default:
            return Color.gray.opacity(0.55)
        }
    }

    private var ptzSheet: some View {
        NavigationStack {
            Form {
                TextField("PTZ IP", text: Binding(
                    get: { slot.ptzHostDraft },
                    set: {
                        slot.ptzHostDraft = $0
                        slot.saveDrive()
                        slot.onAppSettingsChanged?()
                    }
                ))
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                #endif
                TextField("Visca 포트", text: Binding(
                    get: { String(slot.ptzViscaPort) },
                    set: {
                        if let v = Int($0), v > 0 {
                            slot.ptzViscaPort = v
                            slot.saveDrive()
                        }
                    }
                ))
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            }
            .navigationTitle("PTZ")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showPtzSheet = false }
                }
            }
        }
    }

    private var tcpSheet: some View {
        NavigationStack {
            List {
                Section("폰 경유 TCP") {
                    TextField("카메라 IP", text: Binding(
                        get: { slot.session.ipDraft },
                        set: { slot.session.ipDraft = $0 }
                    ))
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    #endif
                    Button("연결") {
                        slot.session.connectFromDraft()
                        showTcpAdvanced = false
                    }
                    Button("찾기") { slot.session.startDiscover() }
                }
                Section("목록") {
                    let found = slot.session.discovery.found.filter { !isLoopbackHost($0.host) }
                    if found.isEmpty {
                        Text("없음 · 찾기 또는 IP 입력")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(found) { item in
                        Button("\(displayCamName(item.name)) · \(item.host)") {
                            slot.session.connectFound(item)
                            slot.onAppSettingsChanged?()
                            showTcpAdvanced = false
                        }
                    }
                }
            }
            .navigationTitle("폰 경유")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { showTcpAdvanced = false }
                }
            }
            .onAppear { slot.session.startDiscover() }
        }
    }

    private func displayCamName(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isLoopbackHost(t) { return "대기 중" }
        if let open = t.lastIndex(of: "("), let close = t.lastIndex(of: ")"), open < close {
            let inner = t[t.index(after: open)..<close]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !inner.isEmpty { return String(inner.prefix(18)) }
        }
        return String(t.prefix(18))
    }

    private func isLoopbackHost(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.isEmpty { return true }
        if h == "localhost" || h.hasPrefix("localhost:") { return true }
        if h.contains("127.0.0.1") { return true }
        if h.range(of: #"^\d{1,3}(\.\d{1,3}){3}(:\d+)?$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private var linkColor: Color {
        switch slot.session.linkState {
        case .online: return NdiControlTheme.live
        case .connecting, .reconnecting, .discovering: return Color(red: 0.95, green: 0.78, blue: 0.28)
        case .offline:
            return hasNdiSignal ? NdiControlTheme.live : NdiControlTheme.inkDim
        }
    }
}

private struct NdiPresetCell: View {
    let title: String
    let selected: Bool
    let saved: Bool
    let ink: Color
    let accent: Color
    let onTap: () -> Void

    private var fill: Color {
        if selected { return accent }
        if saved { return NdiControlTheme.chip }
        return NdiControlTheme.chip.opacity(0.7)
    }

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: NdiControlTheme.chipH)
            .background(RoundedRectangle(cornerRadius: NdiControlTheme.radiusControl).fill(fill))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
    }
}
