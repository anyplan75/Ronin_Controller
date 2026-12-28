import SwiftUI

/// 로닌 C3 soft/hard·속도 세팅. **접이식**(상시 자리 차지 안 함).
/// 명령을 보내는 쪽(`studio`)은 RoninControl 의 Studio 또는 Smart Control - RONIN 의 RoninLinkStore 입니다.
struct RoninDeviceSettingsPanel<Host: ObservableObject & RoninBoardCommanding>: View {
    @ObservedObject var studio: Host
    let board: C3BoardRecord
    /// 읽어 온 한계를 적어 둘 곳. RoninControl 은 한 벌을 같이 쓰고, Smart Control - RONIN 은 칸마다 따로입니다.
    var limits: StageAxisLimitsStore = .shared

    @State private var cfg = RoninRuntimeConfig()
    @State private var busy = false
    @State private var note = ""
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    expanded.toggle()
                }
                if expanded {
                    // 기본값으로 먼저 덮지 않음 — 불러오기 실패 시 「원래 값으로 돌아감」처럼 보임.
                    Task { await reload() }
                }
            } label: {
                HStack {
                    Text(expanded ? "한계·속도 접기" : "한계·속도 펼치기")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(Color.white.opacity(0.9))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "한계 속도 설정 접기" : "한계 속도 설정 펼치기")

            if expanded {
                settingsBody
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .onChange(of: cfg.softPan) { _ in cfg.clampToCeilings() }
        .onChange(of: cfg.softTilt) { _ in cfg.clampToCeilings() }
        .onChange(of: cfg.softRoll) { _ in cfg.clampToCeilings() }
    }

    private var settingsBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("한계·속도 실시간")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("불러오기") { Task { await reload() } }
                    .buttonStyle(DeskButtonStyle(expand: false))
                    .disabled(busy)
            }
            Text("soft/hard는 여유 기본. OTA 없이 즉시 적용. RS·SC 공통 감속. 무대맵 「시선세팅」권장.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            axisGroup(title: "팬", soft: $cfg.softPan, hard: $cfg.hardPan,
                      softMax: cfg.maxSoftPan, hardMax: cfg.maxHardPan)
            axisGroup(title: "틸트", soft: $cfg.softTilt, hard: $cfg.hardTilt,
                      softMax: cfg.maxSoftTilt, hardMax: cfg.maxHardTilt)
            axisGroup(title: "요", soft: $cfg.softRoll, hard: $cfg.hardRoll,
                      softMax: cfg.maxSoftRoll, hardMax: cfg.maxHardRoll)

            labeledSlider("속도 팬 °/s", value: $cfg.ratePan, range: 2...max(cfg.maxRatePan, 70), step: 1)
            labeledSlider("속도 틸트 °/s", value: $cfg.ratePitch, range: 2...max(cfg.maxRatePitch, 40), step: 1)
            labeledSlider("속도 요 °/s", value: $cfg.rateRoll, range: 2...max(cfg.maxRateRoll, 80), step: 1)
            labeledSlider("홀드 주기 ms", value: $cfg.holdGapMs,
                          range: cfg.minHoldGapMs...cfg.maxHoldGapMs, step: 10)

            HStack(spacing: 6) {
                Button("즉시적용") { Task { await apply(persist: false) } }
                    .buttonStyle(DeskButtonStyle(expand: true))
                    .disabled(busy)
                Button("저장·적용") { Task { await apply(persist: true) } }
                    .buttonStyle(DeskButtonStyle(selected: true, expand: true))
                    .disabled(busy)
            }
            if board.boardSlot != .rmsid {
                HStack(spacing: 6) {
                    Button("초단 팬+") { Task { await shortTest(axis: 0, dir: 1) } }
                        .buttonStyle(DeskButtonStyle(expand: true))
                        .disabled(busy)
                    Button("초단 팬−") { Task { await shortTest(axis: 0, dir: -1) } }
                        .buttonStyle(DeskButtonStyle(expand: true))
                        .disabled(busy)
                    Button("초단 틸트+") { Task { await shortTest(axis: 1, dir: 1) } }
                        .buttonStyle(DeskButtonStyle(expand: true))
                        .disabled(busy)
                }
            } else {
                Text("SC Force: 초단 rate 비활성(과회전). 한계·속도만 조정.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !note.isEmpty {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func axisGroup(title: String, soft: Binding<Double>, hard: Binding<Double>,
                           softMax: Double, hardMax: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title) soft ±\(Int((soft.wrappedValue / 10).rounded()))° · hard ±\(Int((hard.wrappedValue / 10).rounded()))°")
                .font(.caption2.weight(.semibold))
            Slider(value: soft, in: 50...softMax, step: 10)
            Slider(value: hard, in: 50...hardMax, step: 10)
        }
    }

    private func labeledSlider(_ title: String, value: Binding<Double>,
                               range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title) \(Int(value.wrappedValue.rounded()))")
                .font(.caption2)
            Slider(value: value, in: range, step: step)
        }
    }

    private func reload() async {
        busy = true
        defer { busy = false }
        if let next = await studio.fetchRoninRuntimeConfig(boardId: board.id) {
            cfg = next
            await MainActor.run {
                limits.apply(from: next)
            }
            note = "보드에서 불러옴 · 공통 soft/hard 반영"
        } else {
            note = "불러오기 실패(연결·펌웨어 확인) · 앱 저장값 유지"
        }
    }

    private func apply(persist: Bool) async {
        busy = true
        defer { busy = false }
        cfg.clampToCeilings()
        await MainActor.run {
            limits.apply(from: cfg)
        }
        let reason = await studio.applyRoninRuntimeConfig(cfg, boardId: board.id, persist: persist)
        // 보드가 실제로 받은 값으로 UI를 맞춤(천장 clamp·NVS 반영 확인).
        if let next = await studio.fetchRoninRuntimeConfig(boardId: board.id) {
            cfg = next
            await MainActor.run {
                limits.apply(from: next)
            }
            note = persist ? "저장·적용됨 · \(reason)" : "즉시적용됨 · \(reason)"
        } else {
            note = reason
        }
    }

    private func shortTest(axis: Int, dir: Int) async {
        busy = true
        defer { busy = false }
        note = await studio.testRoninShort(axis: axis, dir: dir, deg: 5, boardId: board.id)
    }
}
