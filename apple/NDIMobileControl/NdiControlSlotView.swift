import SwiftUI

/// 한 칸: NDI 선택 · 미리보기 · 패드. IP는 고급(TCP 수동)만.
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
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .layoutPriority(5)
            Divider().overlay(Color.white.opacity(0.12))
            presetsRow
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .fixedSize(horizontal: false, vertical: true)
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
        }
        .background(board)
        .overlay(
            Rectangle()
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .onAppear { scrubLoopbackDraft() }
    }

    /// 스모크/루프백으로 남은 127.0.0.1·localhost 표시 제거.
    private func scrubLoopbackDraft() {
        let d = slot.session.ipDraft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if d.contains("127.0.0.1") || d.contains("localhost") {
            slot.session.ipDraft = ""
        }
        if slot.session.lastCommandNote.lowercased().contains("127.0.0.1")
            || slot.session.lastCommandNote.lowercased().contains("localhost") {
            slot.session.lastCommandNote = ""
        }
        let det = slot.session.detail.lowercased()
        if det.contains("127.0.0.1") || det.contains("localhost") {
            slot.session.detail = ""
        }
    }

    private var camPickBar: some View {
        HStack(spacing: 6) {
            Text("Cam \(index + 1)")
                .font(.caption.weight(.bold))
                .foregroundStyle(ink)
            if !selectedLabel.isEmpty {
                Text(selectedLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if !ndiSources.items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ndiSources.items) { item in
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
                    if ndiSources.items.isEmpty { Text("소스 없음") }
                    ForEach(ndiSources.items) { item in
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
                Text("선택")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.35))
    }

    private var selectedLabel: String {
        let n = slot.session.ndiName
        if !n.isEmpty { return shortName(n) }
        let d = slot.session.deviceName
        if !d.isEmpty && !isLoopback(d) { return shortName(d) }
        return ""
    }

    private func shortName(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isLoopback(t) { return "" }
        return String(t.prefix(18))
    }

    private func isLoopback(_ host: String) -> Bool {
        let h = host.lowercased()
        return h.contains("127.0.0.1") || h == "localhost" || h.hasPrefix("localhost:")
    }

    /// NDI만. TCP/IP는 고급 경로에서만.
    private func selectNdi(_ name: String) {
        slot.session.ndiName = name
        slot.session.ndi.startReceiving(nameHint: name)
    }

    private func selectHost(_ item: PhoneCamDiscovery.Found) {
        guard !isLoopback(item.host) else { return }
        slot.session.connectFound(item)
        slot.session.ndiName = item.name
        slot.session.ndi.startReceiving(nameHint: item.name)
    }

    private var ndiPreview: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black
                if let img = slot.session.ndi.previewImage {
                    let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
                    let drawH: CGFloat = {
                        let byWidth = geo.size.width / max(aspect, 0.01)
                        return byWidth <= geo.size.height ? byWidth : geo.size.height
                    }()
                    let drawW = drawH * aspect
                    Image(decorative: img, scale: 1.0)
                        .resizable()
                        .interpolation(.low)
                        .frame(width: drawW, height: drawH)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    if !selectedLabel.isEmpty {
                        Text(selectedLabel)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(Color.black.opacity(0.45))
                    }
                } else {
                    Text(selectedLabel.isEmpty ? "카메라 선택" : selectedLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink.opacity(0.7))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }
        }
    }

    private var presetsRow: some View {
        HStack(spacing: 4) {
            ForEach(slot.presets) { preset in
                Button {
                    slot.recallPreset(preset.id)
                } label: {
                    Text(preset.title)
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            slot.selectedPresetId == preset.id
                                ? Color.white.opacity(0.22)
                                : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 6)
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
