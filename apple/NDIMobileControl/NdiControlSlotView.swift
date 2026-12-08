import SwiftUI

/// 한 칸: 모든 NDI 미리보기 · 앱 전용 프리셋 · 조종(Osmo/TCP/PTZ) · LAN claim.
struct NdiControlSlotView: View {
    @ObservedObject var slot: NdiControlSlotModel
    let index: Int
    @ObservedObject var ndiSources: PhoneCamNdiSourceBrowser
    @ObservedObject var claims: NdiClaimBus
    var onRequestNdi: (String) -> Void
    @State private var showTcpAdvanced = false

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let board = Color(red: 0.12, green: 0.13, blue: 0.15)

    var body: some View {
        VStack(spacing: 0) {
            camPickBar
            ndiPreview
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 220)
                .background(Color.black)
            Divider().overlay(Color.white.opacity(0.12))
            driveBar
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            Divider().overlay(Color.white.opacity(0.12))
            presetsBlock
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            Divider().overlay(Color.white.opacity(0.12))
            NdiControlPad(slot: slot)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 300)
                .layoutPriority(2)
            if showTcpAdvanced || slot.driveKind == .cameraTcp {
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
        .onAppear {
            scrubJunkHostFields()
            slot.ensurePresetCount(8)
        }
    }

    /// TCP/스모크 잔여 IP만 지움. NDI 소스 이름은 건드리지 않음.
    private func scrubJunkHostFields() {
        if isLoopbackHost(slot.session.ipDraft) { slot.session.ipDraft = "" }
        if isLoopbackHost(slot.session.deviceName) { slot.session.deviceName = "" }
        let det = slot.session.detail.lowercased()
        if det.contains("127.0.0.1") || det.contains("localhost") {
            slot.session.detail = ""
        }
    }

    private var camPickBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Cam \(index + 1)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink)
                Circle()
                    .fill(linkColor)
                    .frame(width: 8, height: 8)
                Spacer(minLength: 0)
                Menu {
                    if visibleSources.isEmpty {
                        Text("소스 없음 · 헤더 NDI 다시")
                    }
                    ForEach(visibleSources) { item in
                        let held = claims.labelIfHeld(kind: "ndi", key: item.name)
                        Button(held == nil ? item.name : "\(item.name) · \(held!)") {
                            onRequestNdi(item.name)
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
                    Text(slot.session.ndiName.isEmpty ? "NDI 고르기" : "NDI 변경")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(ink)
                }
            }
            if visibleSources.isEmpty {
                Text(ndiSources.note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(visibleSources) { item in
                            let on = slot.session.ndiName == item.name
                            let held = claims.labelIfHeld(kind: "ndi", key: item.name)
                            Button {
                                onRequestNdi(item.name)
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(shortName(item.name))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(ink)
                                        .lineLimit(1)
                                    if let held {
                                        Text(held)
                                            .font(.system(size: 8, weight: .medium))
                                            .foregroundStyle(.orange)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(on ? Color.white.opacity(0.22) : Color.white.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(
                                            on ? Color.red.opacity(0.75)
                                                : (held != nil ? Color.orange.opacity(0.7) : Color.clear),
                                            lineWidth: 1.2
                                        )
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

    private var visibleSources: [PhoneCamNdiSourceBrowser.Item] {
        // 목록은 거의 그대로. localhost/127만 숨김(이전 contains 필터가 소스까지 지웠음).
        ndiSources.items.filter { !isLoopbackHost($0.name) }
    }

    private func shortName(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isLoopbackHost(t) { return "" }
        return String(t.prefix(22))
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

    private func selectHost(_ item: PhoneCamDiscovery.Found) {
        guard !isLoopbackHost(item.host) else { return }
        if let held = claims.labelIfHeld(kind: "tcp", key: item.host) {
            slot.driveNote = "TCP 점유 · \(held)"
        }
        slot.session.connectFound(item)
        slot.onAppSettingsChanged?()
    }

    /// 가로 16:9 틀. 세로 송출은 letterbox. 높이 상한으로 아래 패드 공간 확보.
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

    /// NDI 미리보기와 별개로 조종 백엔드 선택. Osmo는 그중 하나.
    private var driveBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("조종")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(NdiControlSlotModel.DriveKind.allCases) { kind in
                        let on = slot.driveKind == kind
                        Button {
                            slot.setDriveKind(kind)
                            if kind == .cameraTcp {
                                showTcpAdvanced = true
                                slot.session.startDiscover()
                            }
                        } label: {
                            Text(kind.shortTitle)
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 10)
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
                }
            }
        }
    }

    private var ptzHostBar: some View {
        HStack(spacing: 6) {
            if let held = claims.labelIfHeld(kind: "ptz", key: slot.ptzHostDraft) {
                Text(held)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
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
            TextField("Visca", text: Binding(
                get: { String(slot.ptzViscaPort) },
                set: {
                    if let v = Int($0), v > 0 { slot.ptzViscaPort = v; slot.saveDrive() }
                }
            ))
            .frame(width: 64)
            .textFieldStyle(.roundedBorder)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            Text("ONVIF는 Studio·자리")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    /// 넓은 칸 + 이름 + 저장/호출. Control 앱에만 저장(기기 프리셋 덮어쓰기 금지).
    private var presetsBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("앱 프리셋 · 이름·저장·호출(기기 PTZ/Osmo 프리셋 안 건드림)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            let cols = Array(repeating: GridItem(.flexible(minimum: 72), spacing: 6), count: 4)
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(slot.presets) { preset in
                    presetCell(preset)
                }
            }
        }
    }

    private func presetCell(_ preset: NdiControlSlotModel.PosePreset) -> some View {
        VStack(spacing: 4) {
            TextField(
                "이름",
                text: Binding(
                    get: { preset.title },
                    set: { slot.renamePreset(preset.id, title: $0) }
                )
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(slot.selectedPresetId == preset.id
                          ? Color.white.opacity(0.2)
                          : Color.white.opacity(0.08))
            )
            HStack(spacing: 4) {
                Button("호출") { slot.recallPreset(preset.id) }
                    .font(.caption2.weight(.bold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("저장") { slot.capturePreset(preset.id) }
                    .font(.caption2.weight(.bold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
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
