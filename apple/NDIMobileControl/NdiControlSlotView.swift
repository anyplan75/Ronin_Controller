import SwiftUI

/// 한 칸: 큰 16:9 미리보기 · 시트에서만 NDI 선택 · 앱 프리셋 · Osmo/Visca 조종.
struct NdiControlSlotView: View {
    @ObservedObject var slot: NdiControlSlotModel
    let index: Int
    @ObservedObject var ndiSources: PhoneCamNdiSourceBrowser
    @ObservedObject var claims: NdiClaimBus
    var onRequestNdi: (String) -> Void
    @State private var showNdiSheet = false
    @State private var showTcpAdvanced = false
    @State private var showDriveMenu = false

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let board = Color(red: 0.12, green: 0.13, blue: 0.15)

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
            presetsBlock
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .fixedSize(horizontal: false, vertical: true)
            Divider().overlay(Color.white.opacity(0.12))
            NdiControlPad(slot: slot)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .onAppear {
            scrubJunkHostFields()
            slot.ensurePresetCount(8)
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

    /// 가로 16:9 틀 고정. 세로는 letterbox.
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

    /// 기본: Osmo · PTZ. TCP는 고급만.
    private var driveBar: some View {
        HStack(spacing: 6) {
            driveChip(.osmoBle, "Osmo")
            driveChip(.viscaPtz, "PTZ")
            Spacer(minLength: 0)
            Menu {
                Button(slot.driveKind == .previewOnly ? "✓ 미리보기만" : "미리보기만") {
                    slot.setDriveKind(.previewOnly)
                }
                Button(showTcpAdvanced ? "TCP 숨기기" : "TCP 고급…") {
                    showTcpAdvanced.toggle()
                    if showTcpAdvanced {
                        slot.setDriveKind(.cameraTcp)
                        slot.session.startDiscover()
                    }
                }
                if slot.driveKind == .osmoBle {
                    Button("Osmo 스캔…") { showDriveMenu = true }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        }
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

    private var drivePickSheet: some View {
        let ble = slot.session.ble
        return NavigationStack {
            List {
                Section {
                    Text(ble.isDriveReady
                         ? (ble.linkedName.isEmpty ? ble.linkedKind.title : ble.linkedName)
                         : "미연결")
                        .font(.subheadline)
                    Button(ble.phase == .scanning ? "스캔 중…" : "스캔") {
                        slot.setDriveKind(.osmoBle)
                        ble.showAllNearby = false
                        ble.startScan()
                    }
                    Button("끊기", role: .destructive) {
                        ble.disconnect()
                        slot.session.gimbalName = ""
                    }
                }
                Section("근처") {
                    let list = ble.showAllNearby ? ble.rawNearby : ble.seen
                    ForEach(list) { item in
                        Button("\(item.kind.title) \(item.name)") {
                            slot.setDriveKind(.osmoBle)
                            ble.connect(item)
                            slot.session.gimbalName = item.name
                            showDriveMenu = false
                        }
                    }
                }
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

    /// 칸+이름+저장 한 곳. 탭=호출. 기기 본체 프리셋 미터치.
    private var presetsBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("프리셋")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("저장") {
                    if let id = slot.selectedPresetId {
                        slot.capturePreset(id)
                    } else if let first = slot.presets.first {
                        slot.capturePreset(first.id)
                    }
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            let cols = Array(repeating: GridItem(.flexible(minimum: 56), spacing: 4), count: 4)
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(slot.presets) { preset in
                    presetCell(preset)
                }
            }
        }
    }

    private func presetCell(_ preset: NdiControlSlotModel.PosePreset) -> some View {
        let on = slot.selectedPresetId == preset.id
        return VStack(spacing: 2) {
            TextField(
                "이름",
                text: Binding(
                    get: { preset.title },
                    set: { slot.renamePreset(preset.id, title: $0) }
                )
            )
            .font(.caption.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(on ? Color.white.opacity(0.22) : Color.white.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(on ? Color.cyan.opacity(0.7) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture { slot.recallPreset(preset.id) }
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
                            Button("\(displayCamName(item.name)) \(item.host)") {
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
