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
    @State private var showAdvanced = false
    /// 시트일 때만 닫기 콜백. 탭 임베드면 nil.
    var onClose: (() -> Void)? = nil

    private let panel = Color(red: 0.10, green: 0.11, blue: 0.13)
    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private var embedded: Bool { onClose == nil }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                panel
                if embedded {
                    embeddedLayout(height: geo.size.height)
                } else {
                    sheetLayout(width: geo.size.width, height: geo.size.height)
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

    /// 서류철 Osmo 탭: 로닌 판과 같이 세로. 가로 스크롤·스모크 난립 제거.
    private func embeddedLayout(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            compactHeader
            modeRow
            osmoFanPad
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { showAdvanced.toggle() }
            } label: {
                HStack {
                    Text(showAdvanced ? "연결·고급 접기" : "연결·고급 펼치기")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: showAdvanced ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(ink.opacity(0.9))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            if showAdvanced {
                advancedBlock
                    .frame(maxHeight: max(120, height * 0.32))
            }
        }
        .padding(8)
    }

    private func sheetLayout(width: CGFloat, height: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    compactHeader
                    modeRow
                    advancedBlock
                }
                .frame(width: min(300, max(200, width * 0.34)))
                osmoFanPad
                    .frame(width: min(420, max(260, width * 0.48)))
                    .frame(minHeight: min(280, max(200, height - 16)))
                if session.hostMode {
                    hostColumn
                        .frame(width: min(240, max(180, width * 0.28)))
                }
            }
            .padding(8)
            .frame(minHeight: height)
        }
    }

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(linkColor)
                    .frame(width: 10, height: 10)
                Text(session.linkState.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Text(session.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let rtt = session.rttMs {
                    Text("\(rtt)ms")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if !session.linkWarn.isEmpty {
                Text(session.linkWarn)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(red: 0.95, green: 0.55, blue: 0.28))
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Button("찾기") { session.startDiscover() }
                Button("접속") { session.connectFromDraft() }
                Button("마지막") { session.reconnectLast() }
                Button("끊기") { session.disconnect() }
                Spacer(minLength: 0)
                Button("긴급정지") {
                    session.deadman()
                    session.panicStop()
                }
                .buttonStyle(DeskButtonStyle(tone: .stop, expand: false))
            }
            .buttonStyle(DeskButtonStyle(expand: false))
        }
    }

    private var modeRow: some View {
        HStack(spacing: 6) {
            Button("제자리") { session.recenter() }
            Button("Lock") { session.setMode(0) }
                .buttonStyle(DeskButtonStyle(selected: session.selectedMode == 0 && !session.subjectTracking, expand: false))
            Button("Follow") { session.setMode(1) }
                .buttonStyle(DeskButtonStyle(selected: session.selectedMode == 1 && !session.subjectTracking, expand: false))
            Button("FPV") { session.setMode(2) }
                .buttonStyle(DeskButtonStyle(selected: session.selectedMode == 2 && !session.subjectTracking, expand: false))
            Button(session.subjectTracking ? "추적 ON" : "피사체추적") {
                session.toggleSubjectTracking()
            }
            .buttonStyle(DeskButtonStyle(selected: session.subjectTracking, expand: false))
            Spacer(minLength: 0)
        }
        .buttonStyle(DeskButtonStyle(expand: false))
    }

    private var advancedBlock: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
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
                if session.hostMode {
                    hostColumn
                }
                if !embedded {
                    smokeRow
                }
                if !session.logLine.isEmpty {
                    Text(session.logLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
    }

    private var smokeRow: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                Text("NDI \(session.ndi.resolutionText ?? "—") · \(session.ndi.fpsText ?? "—") fps · SDK 자리")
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
