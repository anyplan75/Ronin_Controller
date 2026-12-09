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

    var body: some View {
        VStack(spacing: 0) {
            camBar
            // 미리보기·프리셋 등 먼저. 패드는 남은 사각만.
            ndiPreview
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color.black)
            Divider().overlay(Color.white.opacity(0.12))
            driveBar
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            Divider().overlay(Color.white.opacity(0.12))
            // 프리셋은 내용 높이만 · 패드를 밀어내지 않음(가로 3칸 비율 유지).
            presetsBlock
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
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
        .background(board)
        .overlay(
            Rectangle()
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .sheet(isPresented: $showNdiSheet) { ndiPickSheet }
        .sheet(isPresented: $showDriveMenu) { drivePickSheet }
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
            slot.ensurePresetCount(9)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
        // NDI 전체 이름 `LOCALHOST (RoninPhoneCam-…)` 는 아이폰 기본 호스트 — 목록 유지.
        ndiSources.items.filter { !isPureLoopbackSourceName($0.name) }
    }

    /// 가로 16:9 틀 고정. 영상 비율에 맞춰 잘림·레터박스 없이 채움(틀=16:9).
    private var ndiPreview: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let img = slot.session.ndi.previewImage {
                    Image(decorative: img, scale: 1.0)
                        .resizable()
                        .interpolation(.low)
                        .frame(
                            width: previewDrawSize(img: img, box: geo.size).width,
                            height: previewDrawSize(img: img, box: geo.size).height
                        )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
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

    /// Osmo · PTZ · … · 상태 — 한 줄. 상태 칸이 남는 가로를 채움(높이 고정).
    private var driveBar: some View {
        HStack(spacing: 6) {
            driveChip(.osmoBle, "Osmo")
            driveChip(.viscaPtz, "PTZ")
            Menu {
                Button(slot.driveKind == .previewOnly ? "✓ 미리보기만" : "미리보기만") {
                    slot.setDriveKind(.previewOnly)
                }
                Button(showTcpAdvanced ? "TCP 숨기기" : "TCP 고급…" ) {
                    showTcpAdvanced.toggle()
                    if showTcpAdvanced {
                        slot.setDriveKind(.cameraTcp)
                        slot.session.startDiscover()
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            // 남는 가로를 상태 칩이 사용. 줄 높이 안 늘림.
            osmoStatusChip
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(slot.driveKind == .osmoBle || slot.driveKind == .cameraTcp ? 1 : 0)
                .allowsHitTesting(slot.driveKind == .osmoBle || slot.driveKind == .cameraTcp)
        }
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
        let s = slot.osmoPairLine
        if s.hasPrefix("연결됨") { return Color(red: 0.35, green: 0.82, blue: 0.45) }
        if s.hasPrefix("경유 ·"), !s.contains("끊김"), !s.contains("대기"), !s.contains("TCP") {
            return Color(red: 0.35, green: 0.82, blue: 0.45)
        }
        if s.hasPrefix("실패") || s == "끊김" || s.contains("끊김") {
            return Color.gray.opacity(0.55)
        }
        if s == "스캔 중" || s == "목록 탭" || s == "연결 중"
            || s.contains("TCP…") || s.contains("연결 중") || s.contains("대기") {
            return Color(red: 0.95, green: 0.78, blue: 0.28)
        }
        return Color.gray.opacity(0.55)
    }

    private func driveChip(_ kind: NdiControlSlotModel.DriveKind, _ title: String) -> some View {
        let on = slot.driveKind == kind
        return Button {
            slot.setDriveKind(kind)
            if kind == .osmoBle { showDriveMenu = true }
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
                    if slot.isPhoneCamConnected {
                        Section {
                            Button {
                                slot.session.bindPhoneCamControl(force: true)
                            } label: {
                                Text(slot.session.linkState == .online
                                     ? "경유 TCP 유지 · Osmo 확인"
                                     : "경유 TCP 다시 연결")
                                    .font(.body.weight(.semibold))
                            }
                            if slot.isRelayDriveReady {
                                Text("Camera Osmo 이미 연결 · 패드로 즉시 조종")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                        } footer: {
                            Text("폰캠은 Camera BLE를 경유합니다. 이 기기 스캔은 선택.")
                                .font(.caption2)
                        }
                    }

                    Section {
                        Button {
                            slot.setDriveKind(.osmoBle)
                            ble.startSmartConnect()
                        } label: {
                            Text(ble.isDriveReady
                                 ? "이미 연결됨"
                                 : (ble.phase == .scanning || ble.phase == .connecting
                                    ? "연결 중…"
                                    : (ble.hasSavedDevice ? "이전 기기 연결" : "Osmo만 스캔")))
                                .font(.body.weight(.semibold))
                        }
                        if ble.isDriveReady || ble.phase == .connecting {
                            Button("끊기", role: .destructive) {
                                ble.disconnect()
                                slot.session.gimbalName = ""
                            }
                        }
                    } footer: {
                        Text(slot.isPhoneCamConnected
                             ? "이 기기에서 Osmo 직접(선택)"
                             : "스캔 → 목록 탭 → 연결됨")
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
                // 폰캠: 경유 TCP만. 이미 연결이면 재스캔 금지 · 즉시 사용.
                if slot.isPhoneCamConnected {
                    slot.session.bindPhoneCamControl()
                    if slot.isRelayDriveReady {
                        showDriveMenu = false
                    }
                    return
                }
                if ble.isDriveReady {
                    showDriveMenu = false
                    return
                }
                if ble.phase != .scanning, ble.phase != .connecting {
                    ble.startSmartConnect()
                }
            }
            .onChange(of: ble.phase) { phase in
                if phase == .ready || phase == .writing {
                    showDriveMenu = false
                }
            }
            .onChange(of: slot.session.linkState) { st in
                if slot.isPhoneCamConnected, st == .online, slot.isRelayDriveReady {
                    showDriveMenu = false
                }
            }
            .onChange(of: slot.session.bleStatus) { _ in
                if slot.isPhoneCamConnected, slot.isRelayDriveReady {
                    showDriveMenu = false
                }
            }
        }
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

    /// Control25 비율 유지 · 공간 좁아 **3×3=9**. 탭=실행·길게=저장.
    private var presetsBlock: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 40), spacing: 4), count: 3),
            spacing: 4
        ) {
            ForEach(slot.presets.prefix(9)) { preset in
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
            .padding(.vertical, 8) // Control25 비율 · 3×3=9
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(stroke, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .onLongPressGesture(minimumDuration: 0.45, perform: onLong)
    }
}
