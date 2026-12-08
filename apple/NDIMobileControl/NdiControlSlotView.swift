import SwiftUI

/// 한 칸: 큰 16:9 미리보기 · 시트에서만 NDI 선택 · 앱 프리셋 · Osmo/Visca 조종.
struct NdiControlSlotView: View {
    @ObservedObject var slot: NdiControlSlotModel
    /// Osmo BLE를 직접 관찰 → 연결됨 즉시 상태·패드 활성(재진입 없이).
    @ObservedObject private var ble: PhoneCamBleGimbal
    let index: Int
    @ObservedObject var ndiSources: PhoneCamNdiSourceBrowser
    @ObservedObject var claims: NdiClaimBus
    var onRequestNdi: (String) -> Void
    @State private var showNdiSheet = false
    @State private var showTcpAdvanced = false
    @State private var showPtzSheet = false
    @State private var showDriveMenu = false
    @State private var presetLongId: String?
    @State private var showPresetSave = false
    @State private var showPresetSavedMenu = false
    @State private var presetNameDraft = ""

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let board = Color(red: 0.12, green: 0.13, blue: 0.15)

    init(
        slot: NdiControlSlotModel,
        index: Int,
        ndiSources: PhoneCamNdiSourceBrowser,
        claims: NdiClaimBus,
        onRequestNdi: @escaping (String) -> Void
    ) {
        self.slot = slot
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
        self.index = index
        self.ndiSources = ndiSources
        self.claims = claims
        self.onRequestNdi = onRequestNdi
    }

    /// 탭/칸 라벨: 선택 후 카메라 이름만. 미선택이면 「카메라」.
    var tabTitle: String {
        let raw = slot.session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return "카메라" }
        return displayCamName(raw)
    }

    /// 세 칸 동일 구조. 고정 크롬 + 16:9 미리보기(가능하면 풀) + 남은 높이=패드.
    private let camBarH: CGFloat = 28
    private let driveBarH: CGFloat = 48
    private let dividerH: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            // 좁은 세로(아이폰 가로)만 프리셋·최소 패드 축소. iPad 3칸은 풀 예산.
            let tight = geo.size.height < 520
            let presetsH: CGFloat = tight ? 100 : 132 // 8·2열 유지, 칸 높이만↓
            let minPadTotal: CGFloat = tight ? 88 : 124 // 패드크롬+원 최소
            let fixed = camBarH + driveBarH + presetsH + dividerH * 3
            let idealPreview = geo.size.width * 9.0 / 16.0
            let maxPreview = max(72, geo.size.height - fixed - minPadTotal)
            let previewH = min(idealPreview, maxPreview)
            let padH = max(minPadTotal, geo.size.height - fixed - previewH)

            VStack(spacing: 0) {
                camBar
                    .frame(height: camBarH)
                ndiPreview
                    .frame(width: geo.size.width, height: previewH)
                    .clipped()
                    .background(Color.black)
                Divider().overlay(Color.white.opacity(0.12))
                    .frame(height: dividerH)
                driveBar
                    .padding(.horizontal, 6)
                    .frame(height: driveBarH)
                Divider().overlay(Color.white.opacity(0.12))
                    .frame(height: dividerH)
                presetsBlock
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .frame(height: presetsH)
                Divider().overlay(Color.white.opacity(0.12))
                    .frame(height: dividerH)
                NdiControlPad(slot: slot)
                    .frame(width: geo.size.width, height: padH)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(board)
        .overlay(
            Rectangle()
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .sheet(isPresented: $showNdiSheet) { ndiPickSheet }
        .sheet(isPresented: $showDriveMenu) { drivePickSheet }
        .sheet(isPresented: $showTcpAdvanced) { tcpSheet }
        .sheet(isPresented: $showPtzSheet) { ptzSheet }
        // 길게→저장: 반드시 이름 입력 후 저장(앱 로컬만).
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
        .confirmationDialog("프리셋", isPresented: $showPresetSavedMenu, titleVisibility: .visible) {
            Button("저장(이름 입력)") {
                if let id = presetLongId {
                    presetNameDraft = slot.presets.first(where: { $0.id == id })?.title ?? ""
                    // 다음 런루프에 alert — dialog 닫힌 뒤
                    DispatchQueue.main.async { showPresetSave = true }
                }
            }
            Button("삭제", role: .destructive) {
                if let id = presetLongId { slot.clearPreset(id) }
                presetLongId = nil
            }
            Button("취소", role: .cancel) { presetLongId = nil }
        } message: {
            if let id = presetLongId, let t = slot.presets.first(where: { $0.id == id })?.title {
                Text(t)
            }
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
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.35))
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
                    if visibleSources.isEmpty {
                        Text(ndiSources.note.isEmpty ? "소스 없음 · 헤더에서 NDI 갱신" : ndiSources.note)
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

    /// 할당된 16:9(또는 축소) 틀 안에 aspect-fit. 스트레치 금지.
    private var ndiPreview: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let img = slot.session.ndi.previewImage {
                    let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
                    let fitByW = geo.size.width / max(aspect, 0.01)
                    let drawH = fitByW <= geo.size.height ? fitByW : geo.size.height
                    let drawW = drawH * aspect
                    Image(decorative: img, scale: 1.0)
                        .resizable()
                        .interpolation(.low)
                        .frame(width: drawW, height: drawH)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// Osmo는 NDI와 무관 · 칸마다 BLE/WiFi **명시 선택**. 연결되면 상태 즉시.
    private var driveBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                osmoLinkChip(.osmoBle, "BLE")
                osmoLinkChip(.cameraTcp, "WiFi")
                if slot.isCertainPtzConnected || slot.driveKind == .viscaPtz {
                    Text("PTZ")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(slot.driveKind == .viscaPtz
                                      ? Color.white.opacity(0.22)
                                      : Color.white.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(slot.driveKind == .viscaPtz
                                        ? Color.cyan.opacity(0.7) : Color.clear, lineWidth: 1)
                        )
                        .foregroundStyle(ink)
                        .onTapGesture {
                            slot.setDriveKind(.viscaPtz)
                            showPtzSheet = true
                        }
                }
                Spacer(minLength: 0)
            }
            // 상태 한 줄 — 탭하면 페어/TCP/IP 시트.
            Button {
                switch slot.driveKind {
                case .osmoBle: showDriveMenu = true
                case .cameraTcp:
                    showTcpAdvanced = true
                    slot.session.startDiscover()
                case .viscaPtz: showPtzSheet = true
                case .previewOnly:
                    // 미선택이면 WiFi 시트로 유도(폰경유 오즈모).
                    slot.setOsmoLink(.cameraTcp)
                    showTcpAdvanced = true
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(pathDotColor)
                        .frame(width: 8, height: 8)
                    Text(pathStatusLine)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(pathActionLabel)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
    }

    private var pathStatusLine: String {
        switch slot.driveKind {
        case .osmoBle: return slot.osmoPairLine
        case .cameraTcp: return slot.session.wifiOsmoLine
        case .viscaPtz:
            let h = slot.ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            return h.isEmpty ? "PTZ · IP 없음" : "PTZ · \(h)"
        case .previewOnly:
            return "Osmo: BLE 또는 WiFi 선택"
        }
    }

    private var pathActionLabel: String {
        switch slot.driveKind {
        case .osmoBle: return "페어"
        case .cameraTcp: return "연결"
        case .viscaPtz: return "IP"
        case .previewOnly: return "선택"
        }
    }

    private var pathDotColor: Color {
        switch slot.driveKind {
        case .osmoBle: return osmoDotColor
        case .cameraTcp: return wifiOsmoDotColor
        case .viscaPtz:
            return slot.ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? Color.gray.opacity(0.55)
                : Color(red: 0.35, green: 0.82, blue: 0.45)
        case .previewOnly:
            return Color.gray.opacity(0.4)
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

    private var wifiOsmoDotColor: Color {
        let line = slot.session.wifiOsmoLine
        if line.contains("연결됨") {
            return Color(red: 0.35, green: 0.82, blue: 0.45)
        }
        if line.contains("연결 중") || line.contains("찾는") {
            return Color(red: 0.95, green: 0.78, blue: 0.28)
        }
        return Color.gray.opacity(0.55)
    }

    /// 직접 BLE / 폰경유 WiFi — 항상 표시(NDI 없어도 활성화).
    private func osmoLinkChip(_ kind: NdiControlSlotModel.DriveKind, _ title: String) -> some View {
        let on = slot.driveKind == kind
        return Button {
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
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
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

    /// 스캔 → 목록 탭 → 연결됨. 상태 문구 고정. 애매한 단계·진단 문구 없음.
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
                        Text("직접 BLE · 스캔 → 목록 탭 → 연결됨 · 근거리. 멀면 「폰경유」.")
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
                .listStyle(.insetGrouped)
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
                // writing 무시. ready일 때만 시트 닫아 패드 드래그와 충돌 없게.
                if phase == .ready {
                    showDriveMenu = false
                }
            }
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

    /// 한 줄 2칸·줄↑. 탭=실행. 길게→이름 입력 후 저장(빈칸) / 저장·삭제(이미 저장).
    private var presetsBlock: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(minimum: 72), spacing: 6),
                GridItem(.flexible(minimum: 72), spacing: 6)
            ],
            spacing: 6
        ) {
            ForEach(slot.presets) { preset in
                NdiPresetCell(
                    title: preset.title,
                    selected: slot.selectedPresetId == preset.id,
                    saved: slot.isPresetSaved(preset.id),
                    ink: ink,
                    onTap: { slot.recallPreset(preset.id) },
                    onLong: { beginPresetLongPress(preset) }
                )
            }
        }
    }

    private func beginPresetLongPress(_ preset: NdiControlSlotModel.PosePreset) {
        presetLongId = preset.id
        if slot.isPresetSaved(preset.id) {
            showPresetSavedMenu = true
        } else {
            presetNameDraft = preset.title
            showPresetSave = true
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
        if isLoopbackHost(t) { return "카메라" }
        // NDI "HOST (source)" → source 쪽만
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
        case .online: return Color(red: 0.35, green: 0.82, blue: 0.45)
        case .connecting, .reconnecting, .discovering: return Color(red: 0.95, green: 0.78, blue: 0.28)
        case .offline: return Color.gray.opacity(0.55)
        }
    }
}

/// 프리셋 칸 UI 분리(컴파일 부담↓). 탭=실행 · 길게=저장 UI.
private struct NdiPresetCell: View {
    let title: String
    let selected: Bool
    let saved: Bool
    let ink: Color
    let onTap: () -> Void
    let onLong: () -> Void

    private var fill: Color {
        if selected { return Color.white.opacity(0.22) }
        if saved { return Color.white.opacity(0.12) }
        return Color.white.opacity(0.06)
    }

    private var stroke: Color {
        if selected { return Color.cyan.opacity(0.75) }
        if saved { return Color.white.opacity(0.25) }
        return Color.clear
    }

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(stroke, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .onLongPressGesture(minimumDuration: 0.45, perform: onLong)
    }
}
