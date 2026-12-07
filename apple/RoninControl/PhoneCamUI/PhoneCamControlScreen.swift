import SwiftUI

/// 서류철 Osmo 탭·시트 공용 본체. 연결색·재연결·로닌식 사다리꼴·피사체추적.
struct PhoneCamDeskPane: View {
    @StateObject private var session = PhoneCamSession()
    @ObservedObject private var axisLimits = StageAxisLimitsStore.shared
    @State private var osmoSpeedTier = SpeedTier.normal.rawValue
    @State private var osmoMoving = false
    /// 홈(recenter)=0 기준 절대각. RS·SC와 같은 soft 감속 규칙.
    @State private var osmoYaw = 0.0
    @State private var osmoPitch = 0.0
    @State private var osmoRoll = 0.0
    @State private var osmoLastSent = Date.distantPast
    /// 시트일 때만 닫기 콜백. 탭 임베드면 nil.
    var onClose: (() -> Void)? = nil

    private let panel = Color(red: 0.10, green: 0.11, blue: 0.13)
    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)

    var body: some View {
        GeometryReader { geo in
            ZStack {
                panel
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        leftColumn
                            .frame(width: min(300, max(200, geo.size.width * 0.34)))
                        osmoFanPad
                            .frame(width: min(420, max(260, geo.size.width * 0.48)))
                            .frame(minHeight: min(280, max(200, geo.size.height - 16)))
                        if session.hostMode {
                            hostColumn
                                .frame(width: min(240, max(180, geo.size.width * 0.28)))
                        }
                    }
                    .padding(8)
                    .frame(minHeight: geo.size.height)
                }
                if session.wake.blackout {
                    Color.black
                        .overlay(Text("블랙아웃 · 길게 눌러 해제").foregroundStyle(.white.opacity(0.5)))
                        .onLongPressGesture { session.setBlackout(false); session.wake.setBlackout(false) }
                }
            }
        }
        .onAppear { session.tryAutoReconnectLast() }
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(linkColor)
                    .frame(width: 12, height: 12)
                Text(session.linkState.title)
                    .font(.headline)
                    .foregroundStyle(ink)
                Text(session.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 12) {
                metric("배터리", session.battery.map { "\($0)%" } ?? "—")
                metric("온도", session.tempC.map { String(format: "%.1f℃", $0) } ?? "—")
                metric("지연", session.rttMs.map { "\($0)ms" } ?? "—")
                metric("재연결", "\(session.reconnectCount)")
            }
            if !session.linkWarn.isEmpty {
                Text(session.linkWarn)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0.95, green: 0.55, blue: 0.28))
                    .lineLimit(1)
            }
            if !session.ndiName.isEmpty {
                Text("NDI \(session.ndiName) · 제어와 분리")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ndiPreviewBox
            HStack {
                Button(session.ndi.receiving ? "수신 중…" : "NDI 수신") {
                    session.ndi.startReceiving(nameHint: session.ndiName.isEmpty ? nil : session.ndiName)
                }
                .disabled(session.ndi.receiving)
                Button("NDI 중지") { session.ndi.stop() }
            }
            .buttonStyle(DeskButtonStyle())
            TextField("IP 직접 (host 또는 host:port)", text: $session.ipDraft)
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                #endif
            HStack {
                Text("마지막IP \(session.lastHostLabel)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Toggle("자동재접속", isOn: $session.autoReconnectEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                Text("자동재접속")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("찾기") { session.startDiscover() }
                Button("접속") { session.connectFromDraft() }
                Button("마지막IP") { session.reconnectLast() }
                Button("끊기") { session.disconnect() }
            }
            .buttonStyle(DeskButtonStyle())
            if !session.discovery.found.isEmpty {
                ForEach(session.discovery.found) { item in
                    Button("\(item.name) · \(item.host):\(item.port)") {
                        session.connectFound(item)
                    }
                    .buttonStyle(DeskButtonStyle())
                }
            } else {
                Text(session.discovery.phase)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("제자리") { session.recenter() }
                Button("Lock") { session.setMode(0) }
                    .buttonStyle(DeskButtonStyle(selected: session.selectedMode == 0 && !session.subjectTracking))
                Button("Follow") { session.setMode(1) }
                    .buttonStyle(DeskButtonStyle(selected: session.selectedMode == 1 && !session.subjectTracking))
                Button("FPV") { session.setMode(2) }
                    .buttonStyle(DeskButtonStyle(selected: session.selectedMode == 2 && !session.subjectTracking))
            }
            .buttonStyle(DeskButtonStyle())
            Button(session.subjectTracking ? "피사체추적 ON" : "피사체추적") {
                session.toggleSubjectTracking()
            }
            .buttonStyle(DeskButtonStyle(selected: session.subjectTracking))
            .accessibilityLabel("피사체추적. 가운데 기준으로 움직이는 물체에 집중.")
            Button("긴급정지") {
                session.deadman()
                session.panicStop()
            }
            .buttonStyle(DeskButtonStyle(tone: .stop))
            .frame(maxWidth: .infinity)
            HStack {
                Button(session.blackout || session.wake.blackout ? "블랙아웃 해제" : "블랙아웃/딤") {
                    let next = !(session.blackout || session.wake.blackout)
                    session.setBlackout(next)
                }
            }
            .buttonStyle(DeskButtonStyle())
            if !session.lastCommandNote.isEmpty {
                Text(session.lastCommandNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Toggle("이 기기가 카메라 폰(호스트)", isOn: Binding(
                get: { session.hostMode },
                set: { on in
                    if on { session.startHostMode() } else { session.stopHostMode() }
                }
            ))
            .toggleStyle(.switch)
            HStack {
                Button(session.smokeRunning ? "스모크…" : "Heartbeat 스모크") {
                    session.startHeartbeatSmoke()
                }
                .disabled(session.smokeRunning)
                Button("Stick경로 스모크") {
                    session.startStickPathSmoke()
                }
                .disabled(session.smokeRunning)
                Button("명령경로 스모크") {
                    session.startCommandPathSmoke()
                }
                .disabled(session.smokeRunning)
                Button("스모크 중지") { session.stopHeartbeatSmoke() }
            }
            .buttonStyle(DeskButtonStyle())
            if session.ble.loopbackEnabled {
                Text("DUML tilt/roll/pan \(session.ble.lastTiltAxis)/\(session.ble.lastRollAxis)/\(session.ble.lastPanAxis)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if session.ble.lastWasRecenter {
                    Text("마지막 DUML · recenter")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let m = session.ble.lastModeValue {
                    Text("마지막 DUML · mode \(m)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if !session.smokeNote.isEmpty {
                Text(session.smokeNote)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(
                        session.smokeNote.contains("OK")
                            ? Color(red: 0.45, green: 0.85, blue: 0.55)
                            : (session.smokeNote.contains("실패")
                                ? Color(red: 0.95, green: 0.45, blue: 0.30)
                                : .secondary)
                    )
                    .lineLimit(2)
            }
            if !session.logLine.isEmpty {
                Text(session.logLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    private var hostColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("호스트 · 클라이언트 \(session.hostClients)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            VStack(alignment: .leading, spacing: 2) {
                Text("카메라 오버레이")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(ink.opacity(0.85))
                Text("모델 \(session.ble.linkedKind.title)\(session.ble.linkedName.isEmpty ? "" : " · \(session.ble.linkedName)")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("RSSI \(session.ble.linkedRssi.map { "\($0)dBm" } ?? "—")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("NDI \(session.ndi.resolutionText ?? "—") · \(session.ndi.fpsText ?? "—") fps\(session.ndi.sdkLinked ? "" : " · SDK미링크")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("제어 RTT \(session.rttMs.map { "\($0)ms" } ?? "—")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if session.ble.handshakeDone {
                    Text("핸드셰이크 OK · BLE Write 40ms")
                        .font(.caption2)
                        .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 0.55))
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.35))
            Text(session.ble.note)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(session.wake.note)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(session.ndi.note)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Button(session.ble.phase == .scanning ? "스캔 중…" : "OM 스캔") {
                session.ble.startScan()
            }
            .buttonStyle(DeskButtonStyle())
            ForEach(session.ble.seen) { item in
                Button("\(item.kind.title) \(item.name) · \(item.rssi)dBm") {
                    session.ble.connect(item)
                }
                .buttonStyle(DeskButtonStyle(selected: session.ble.linkedName == item.name))
            }
            if !session.ble.linkedName.isEmpty {
                Text("붙음 \(session.ble.linkedKind.title) · \(session.ble.linkedName)")
                    .font(.caption)
                    .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 0.55))
            }
            Spacer(minLength: 0)
        }
    }

    /// 로닌과 같은 사다리꼴 + soft 절대각 감속(RS·SC와 동일 규칙).
    private var osmoFanPad: some View {
        let tier = SpeedTier(rawValue: osmoSpeedTier) ?? .normal
        let status: (String, PadStatusKind) = {
            if osmoMoving { return ("이동 중", .moving) }
            switch session.linkState {
            case .online: return ("연결됨", .connected)
            case .connecting, .reconnecting, .discovering: return (session.linkState.title, .idle)
            case .offline: return ("오프라인", .idle)
            }
        }()
        return VStack(alignment: .leading, spacing: 4) {
            Text("soft ±\(Int(axisLimits.softPanHalf))° · hard ±\(Int(axisLimits.hardPanHalf))° · 공통 감속")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            StageFanControl(
                title: "Osmo · 무대",
                speedTier: $osmoSpeedTier,
                statusText: status.0,
                statusKind: status.1,
                softPanHalfDegrees: axisLimits.softPanHalf,
                softTiltUpDegrees: axisLimits.softTiltUp,
                softTiltDownDegrees: axisLimits.softTiltDown,
                showZoom: false,
                showFocus: false,
                showIris: false,
                volunteerLock: false,
                onNudge: { pan, tilt, _ in
                    driveOsmoAbsolute(
                        panNorm: pan, tiltNorm: tilt, rollNorm: 0,
                        panActive: true, tiltActive: true, rollActive: false,
                        tier: tier
                    )
                },
                onAxes: { pan, tilt, roll, _, panActive, tiltActive, rollActive in
                    driveOsmoAbsolute(
                        panNorm: pan, tiltNorm: tilt, rollNorm: roll,
                        panActive: panActive, tiltActive: tiltActive, rollActive: rollActive,
                        tier: tier
                    )
                },
                onYawHold: { sign in
                    driveOsmoAbsolute(
                        panNorm: 0, tiltNorm: 0, rollNorm: sign,
                        panActive: false, tiltActive: false, rollActive: true,
                        tier: tier
                    )
                },
                onStop: {
                    osmoMoving = false
                    session.deadman()
                },
                onHome: {
                    osmoYaw = 0
                    osmoPitch = 0
                    osmoRoll = 0
                    session.recenter()
                }
            )
        }
    }

    /// Osmo도 홈 기준 절대각 추정 + soft 감속. 스틱은 슬루 속도 비율로 보냄.
    private func driveOsmoAbsolute(
        panNorm: Double,
        tiltNorm: Double,
        rollNorm: Double,
        panActive: Bool,
        tiltActive: Bool,
        rollActive: Bool,
        tier: SpeedTier
    ) {
        osmoMoving = true
        let now = Date()
        let dt: TimeInterval
        if osmoLastSent == .distantPast {
            dt = 0.04
        } else {
            dt = min(0.08, max(0.04, now.timeIntervalSince(osmoLastSent)))
        }
        osmoLastSent = now
        let before = RoninSoftAbsolute.Pose(yaw: osmoYaw, pitch: osmoPitch, roll: osmoRoll)
        let next = RoninSoftAbsolute.step(
            current: before,
            panNorm: panNorm,
            tiltNorm: tiltNorm,
            rollNorm: rollNorm,
            panActive: panActive,
            tiltActive: tiltActive,
            rollActive: rollActive,
            panDps: tier.panDpsAtFull,
            tiltDps: tier.tiltDpsAtFull,
            yawDps: tier.yawDpsAtFull,
            dt: dt
        )
        osmoYaw = next.yaw
        osmoPitch = next.pitch
        osmoRoll = next.roll
        // 절대 슬루 Δ → 정규화 스틱(±1). soft 감속이 이미 반영됨.
        func stick(_ delta: Double, _ dps: Double) -> Float {
            let denom = max(0.001, abs(dps) * dt)
            return Float(max(-1, min(1, delta / denom)))
        }
        session.setStick(
            pan: stick(next.yaw - before.yaw, tier.panDpsAtFull),
            tilt: stick(next.pitch - before.pitch, tier.tiltDpsAtFull),
            roll: stick(next.roll - before.roll, tier.yawDpsAtFull)
        )
    }

    private var ndiPreviewBox: some View {
        ZStack {
            Color.black.opacity(0.55)
            if let img = session.ndi.previewImage {
                Image(decorative: img, scale: 1.0)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(session.ndi.note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(6)
            }
        }
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .topLeading) {
            Text("NDI 미리보기 · 제어분리")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(6)
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.body.weight(.semibold)).foregroundStyle(ink)
        }
    }

    private var linkColor: Color {
        switch session.linkState {
        case .online:
            if let rtt = session.rttMs, rtt >= PhoneCamProto.rttBadMs {
                return Color(red: 0.95, green: 0.45, blue: 0.30)
            }
            if let rtt = session.rttMs, rtt >= PhoneCamProto.rttWarnMs {
                return Color(red: 0.95, green: 0.72, blue: 0.28)
            }
            return Color(red: 0.35, green: 0.82, blue: 0.45)
        case .connecting, .reconnecting, .discovering:
            return Color(red: 0.95, green: 0.78, blue: 0.28)
        case .offline:
            return Color.gray.opacity(0.6)
        }
    }
}


/// 호환용 시트 래퍼. 본문은 `PhoneCamDeskPane`.
struct PhoneCamControlScreen: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CompatibleNavigation {
            PhoneCamDeskPane(onClose: { dismiss() })
                .navigationTitle("Osmo Mobile · 폰캠")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("닫기") { dismiss() }
                    }
                }
        }
    }
}
