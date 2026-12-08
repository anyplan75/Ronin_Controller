import SwiftUI

/// 한 칸: 이 칸에서 카메라 직접 선택 · 미리보기 · 패드.
struct NdiControlSlotView: View {
    @ObservedObject var slot: NdiControlSlotModel
    let index: Int
    @ObservedObject var ndiSources: PhoneCamNdiSourceBrowser

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let board = Color(red: 0.12, green: 0.13, blue: 0.15)

    var body: some View {
        VStack(spacing: 0) {
            camPickBar
            // 구도 미리보기 크게. 화질·fps는 수신 lowest(송출과 분리).
            ndiPreview
                .frame(maxWidth: .infinity)
                .frame(minHeight: 180)
                .layoutPriority(5)
            Divider().overlay(Color.white.opacity(0.12))
            presetsRow
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            Divider().overlay(Color.white.opacity(0.12))
            NdiControlPad(session: slot.session)
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 200)
                .layoutPriority(1)
            connectBar
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
        .background(board)
        .overlay(
            Rectangle()
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .onAppear {
            slot.session.startDiscover()
        }
    }

    /// 이 Cam 칸 전용 카메라 선택(전역 리스트로 다른 칸에 넣지 않음).
    private var camPickBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Cam \(index + 1)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink)
                Text(selectedLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Menu {
                    Section("NDI 소스") {
                        if ndiSources.items.isEmpty {
                            Text("소스 없음 · 헤더「다시」")
                        }
                        ForEach(ndiSources.items) { item in
                            Button {
                                selectNdi(item.name)
                            } label: {
                                Label(
                                    item.name,
                                    systemImage: slot.session.ndiName == item.name ? "checkmark" : "video"
                                )
                            }
                        }
                    }
                    Section("카메라 폰(TCP)") {
                        let found = slot.session.discovery.found
                        if found.isEmpty {
                            Text("찾기 중… · IP 직접도 가능")
                        }
                        ForEach(found) { item in
                            Button {
                                selectHost(item)
                            } label: {
                                Text("\(item.name) · \(item.host)")
                            }
                        }
                    }
                    Button("선택 해제", role: .destructive) {
                        slot.session.ndi.stop()
                        slot.session.ndiName = ""
                        slot.session.disconnect()
                        slot.session.lastCommandNote = "Cam \(index + 1) 선택 해제"
                    }
                } label: {
                    Text("카메라 선택")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            if !ndiSources.items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ndiSources.items) { item in
                            let on = slot.session.ndiName == item.name
                            Button {
                                selectNdi(item.name)
                            } label: {
                                Text(item.name)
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
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.35))
    }

    private var selectedLabel: String {
        if !slot.session.ndiName.isEmpty { return slot.session.ndiName }
        if !slot.session.deviceName.isEmpty { return slot.session.deviceName }
        return "미선택"
    }

    private func selectNdi(_ name: String) {
        slot.session.ndiName = name
        slot.session.ndi.startReceiving(nameHint: name)
        // 같은 이름 호스트가 보이면 TCP도 이 칸에 연결.
        if let hit = slot.session.discovery.found.first(where: {
            $0.name.localizedCaseInsensitiveContains(name)
                || name.localizedCaseInsensitiveContains($0.name)
        }) {
            slot.session.connectFound(hit)
        }
        slot.session.lastCommandNote = "Cam \(index + 1) ← \(name)"
    }

    private func selectHost(_ item: PhoneCamDiscovery.Found) {
        slot.session.connectFound(item)
        slot.session.ndiName = item.name
        slot.session.ndi.startReceiving(nameHint: item.name)
        slot.session.lastCommandNote = "Cam \(index + 1) ← \(item.name) \(item.host)"
    }

    private var ndiPreview: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            if let img = slot.session.ndi.previewImage {
                let aspect = CGFloat(img.width) / max(CGFloat(img.height), 1)
                Image(decorative: img, scale: 1.0)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 6) {
                    Text(slot.session.ndiName.isEmpty ? "이 칸에서 카메라 선택" : slot.session.ndiName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    Text(slot.session.ndi.resolutionText.map { "\($0)" } ?? "수신 대기")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(osmoLine)
                        .font(.caption2)
                        .foregroundStyle(osmoColor)
                        .lineLimit(1)
                    linkDot
                }
                .padding(8)
                .frame(maxWidth: .infinity)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
            }
            if slot.session.ndi.previewImage != nil {
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.session.ndiName.isEmpty ? "Cam \(index + 1)" : slot.session.ndiName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                    Text(osmoLine)
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                    linkDot
                }
                .padding(6)
                .background(Color.black.opacity(0.45))
            }
        }
    }

    private var osmoLine: String {
        let g = slot.session.gimbalName
        let b = slot.session.bleStatus
        if g.isEmpty && b.isEmpty { return "오즈모: 헤더「오즈모」또는 카메라 폰" }
        if g.isEmpty { return "오즈모 BLE \(b)" }
        if b.isEmpty { return "오즈모 \(g)" }
        return "오즈모 \(g) · BLE \(b)"
    }

    private var osmoColor: Color {
        let b = slot.session.bleStatus.lowercased()
        if b.contains("online") || b.contains("ready") || b.contains("writing") {
            return Color(red: 0.35, green: 0.82, blue: 0.45)
        }
        if b.isEmpty && slot.session.gimbalName.isEmpty { return Color.secondary }
        return Color(red: 0.95, green: 0.78, blue: 0.28)
    }

    private var linkDot: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(linkColor)
                .frame(width: 8, height: 8)
            Text(slot.session.linkState.title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(ink.opacity(0.85))
            if let rtt = slot.session.rttMs {
                Text("\(rtt)ms")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var presetsRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("저장 프리셋")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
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
                        Button("이 칸 상태로 저장") { slot.capturePreset(preset.id) }
                    }
                }
            }
        }
    }

    private var connectBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField("IP 또는 host:port", text: Binding(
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
            if !slot.session.lastCommandNote.isEmpty {
                Text(slot.session.lastCommandNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
