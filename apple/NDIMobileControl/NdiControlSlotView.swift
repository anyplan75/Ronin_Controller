import SwiftUI

/// 한 칸: 위 NDI 구도 미리보기 → 프리셋 → 아래 패드.
struct NdiControlSlotView: View {
    @ObservedObject var slot: NdiControlSlotModel
    let index: Int

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let board = Color(red: 0.12, green: 0.13, blue: 0.15)

    var body: some View {
        VStack(spacing: 0) {
            ndiPreview
                .frame(maxWidth: .infinity)
                .frame(minHeight: 80)
                .layoutPriority(2)
            Divider().overlay(Color.white.opacity(0.12))
            presetsRow
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            Divider().overlay(Color.white.opacity(0.12))
            NdiControlPad(session: slot.session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(3)
            connectBar
                .padding(8)
        }
        .background(board)
        .overlay(
            Rectangle()
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .onAppear { slot.session.tryAutoReconnectLast() }
    }

    /// NDI 수신 픽셀은 SDK 연동 자리. 지금은 구도 프레임·이름만.
    private var ndiPreview: some View {
        ZStack {
            Color.black
            VStack(spacing: 6) {
                Text("Cam \(index + 1)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink.opacity(0.7))
                Text(slot.session.ndiName.isEmpty ? "NDI 미리보기(구도)" : slot.session.ndiName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                Text(slot.session.ndi.resolutionText.map { "\($0) · 구도만" } ?? "수신 SDK 자리 · 제어와 분리")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(osmoLine)
                    .font(.caption2)
                    .foregroundStyle(osmoColor)
                    .lineLimit(1)
                linkDot
            }
            .padding(8)
        }
    }

    /// 카메라 폰 helloOk/status의 gimbal·ble. Control은 BLE 스캔 안 함.
    private var osmoLine: String {
        let g = slot.session.gimbalName
        let b = slot.session.bleStatus
        if g.isEmpty && b.isEmpty {
            return "오즈모: 카메라 폰에서 OM 스캔·연결 후 여기 표시"
        }
        if g.isEmpty { return "오즈모 BLE \(b)" }
        if b.isEmpty { return "오즈모 \(g)" }
        return "오즈모 \(g) · BLE \(b)"
    }

    private var osmoColor: Color {
        let b = slot.session.bleStatus.lowercased()
        if b.contains("online") || b.contains("ready") || b.contains("writing") {
            return Color(red: 0.35, green: 0.82, blue: 0.45)
        }
        if b.isEmpty && slot.session.gimbalName.isEmpty {
            return Color.secondary
        }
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
            Text("길게 눌러 저장 · 탭=호출(제자리 자리)")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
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
            if !slot.session.discovery.found.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(slot.session.discovery.found) { item in
                            Button("\(item.name) \(item.host)") {
                                slot.session.connectFound(item)
                            }
                            .font(.caption2)
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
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
