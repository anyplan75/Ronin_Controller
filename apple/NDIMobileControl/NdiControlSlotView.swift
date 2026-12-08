import SwiftUI

/// 한 칸: NDI 선택 · 가로 미리보기(letterbox) · 프리셋 · 패드. IP는 고급만.
struct NdiControlSlotView: View {
    @ObservedObject var slot: NdiControlSlotModel
    let index: Int
    @ObservedObject var ndiSources: PhoneCamNdiSourceBrowser
    @State private var showTcpAdvanced = false

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let board = Color(red: 0.12, green: 0.13, blue: 0.15)

    var body: some View {
        VStack(spacing: 0) {
            camPickBar
            ndiPreview
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Color.black)
            Divider().overlay(Color.white.opacity(0.12))
            presetsRow
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            Divider().overlay(Color.white.opacity(0.12))
            NdiControlPad(session: slot.session)
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 168)
                .layoutPriority(1)
            if showTcpAdvanced {
                tcpAdvancedBar
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            Spacer(minLength: 0)
        }
        .background(board)
        .overlay(
            Rectangle()
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .onAppear {
            scrubJunkLabels()
            slot.ensurePresetCount(12)
        }
    }

    /// localhost·IP·스모크 잔여 표시를 칸에서 지움.
    private func scrubJunkLabels() {
        if isJunkLabel(slot.session.ipDraft) { slot.session.ipDraft = "" }
        if isJunkLabel(slot.session.deviceName) { slot.session.deviceName = "" }
        if isJunkLabel(slot.session.ndiName) { slot.session.ndiName = "" }
        if isJunkLabel(slot.session.detail) || slot.session.detail.lowercased().contains("127.0.0.1") {
            slot.session.detail = ""
        }
        if isJunkLabel(slot.session.lastCommandNote)
            || slot.session.lastCommandNote.lowercased().contains("127.0.0.1") {
            slot.session.lastCommandNote = ""
        }
    }

    private var camPickBar: some View {
        HStack(spacing: 6) {
            Text("Cam \(index + 1)")
                .font(.caption.weight(.bold))
                .foregroundStyle(ink)
            Spacer(minLength: 0)
            if !visibleSources.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(visibleSources) { item in
                            let on = slot.session.ndiName == item.name
                            Button {
                                selectNdi(item.name)
                            } label: {
                                Text(shortName(item.name))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(ink)
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(on ? Color.white.opacity(0.2) : Color.white.opacity(0.07))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(on ? Color.red.opacity(0.75) : Color.clear, lineWidth: 1.2)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Circle()
                .fill(linkColor)
                .frame(width: 8, height: 8)
            Menu {
                Section("NDI") {
                    if visibleSources.isEmpty { Text("소스 없음") }
                    ForEach(visibleSources) { item in
                        Button(item.name) { selectNdi(item.name) }
                    }
                }
                Button("해제", role: .destructive) {
                    slot.session.ndi.stop()
                    slot.session.ndiName = ""
                    slot.session.disconnect()
                }
                Button(showTcpAdvanced ? "TCP 숨기기" : "TCP 고급…") {
                    showTcpAdvanced.toggle()
                    if showTcpAdvanced { slot.session.startDiscover() }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.35))
    }

    private var visibleSources: [PhoneCamNdiSourceBrowser.Item] {
        ndiSources.items.filter { !isJunkLabel($0.name) }
    }

    private func shortName(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isJunkLabel(t) { return "" }
        return String(t.prefix(18))
    }

    private func isJunkLabel(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.isEmpty { return true }
        if h.contains("127.0.0.1") { return true }
        if h == "localhost" || h.hasPrefix("localhost.") || h.hasPrefix("localhost:") { return true }
        if h.contains("localhost") { return true }
        // IPv4 단독·포트 붙은 IP는 칸 라벨로 쓰지 않음
        if h.range(of: #"^\d{1,3}(\.\d{1,3}){3}(:\d+)?$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private func isLoopback(_ host: String) -> Bool { isJunkLabel(host) }

    /// NDI만. TCP/IP는 고급 경로에서만.
    private func selectNdi(_ name: String) {
        guard !isJunkLabel(name) else { return }
        slot.session.ndiName = name
        slot.session.ndi.startReceiving(nameHint: name)
    }

    private func selectHost(_ item: PhoneCamDiscovery.Found) {
        guard !isLoopback(item.host) else { return }
        slot.session.connectFound(item)
        if !isJunkLabel(item.name) {
            slot.session.ndiName = item.name
            slot.session.ndi.startReceiving(nameHint: item.name)
        }
    }

    /// 가로 16:9 틀 고정. 세로 송출이면 틀 안 letterbox.
    private var ndiPreview: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let img = slot.session.ndi.previewImage {
                    let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
                    let boxW = geo.size.width
                    let boxH = geo.size.height
                    let fitByW = boxW / max(aspect, 0.01)
                    let drawH = fitByW <= boxH ? fitByW : boxH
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

    private var presetsRow: some View {
        let cols = Array(repeating: GridItem(.flexible(minimum: 36), spacing: 4), count: 6)
        return LazyVGrid(columns: cols, spacing: 4) {
            ForEach(slot.presets) { preset in
                Button {
                    slot.recallPreset(preset.id)
                } label: {
                    Text(preset.title)
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            slot.selectedPresetId == preset.id
                                ? Color.white.opacity(0.22)
                                : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                }
                .buttonStyle(.plain)
                .foregroundStyle(ink)
                .contextMenu {
                    Button("저장") { slot.capturePreset(preset.id) }
                }
            }
        }
    }

    /// NDI 기본 경로에는 안 보임. TCP 수동만.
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
            let found = slot.session.discovery.found.filter { !isLoopback($0.host) }
            if !found.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(found) { item in
                            Button("\(shortName(item.name)) \(item.host)") { selectHost(item) }
                                .font(.caption2)
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private var linkColor: Color {
        switch slot.session.linkState {
        case .online: return Color(red: 0.35, green: 0.82, blue: 0.45)
        case .connecting, .reconnecting, .discovering: return Color(red: 0.95, green: 0.78, blue: 0.28)
        case .offline: return Color.gray.opacity(0.55)
        }
    }
}
