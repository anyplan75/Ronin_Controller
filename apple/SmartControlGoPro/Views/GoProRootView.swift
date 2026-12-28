import SwiftUI

/// 세로 한 화면. 위는 상태, 가운데는 카메라, 엄지가 닿는 아래는 전체 녹화·정지입니다.
struct GoProRootView: View {
    private struct Picked: Identifiable { let id: String }

    @ObservedObject var desk: GoProDesk
    @State private var picked: Picked?
    @State private var showSettings = false

    var body: some View {
        ZStack {
            GoProTheme.panel.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                boardRow
                cameraList
                bottomBar
            }
        }
        .preferredColorScheme(.dark)
        .tint(GoProTheme.accent)
        .sheet(item: $picked) { GoProCameraSheet(desk: desk, id: $0.id) }
        .sheet(isPresented: $showSettings) { GoProSettingsSheet(desk: desk) }
    }

    // MARK: - 위

    private var header: some View {
        HStack(spacing: 6) {
            Text("Smart Control - GOPRO")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(GoProTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(GoProTheme.ink)
                    .frame(width: 44, height: 36)
                    .modifier(GoProBox())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("설정")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    private var boardRow: some View {
        let status = GoProLabel.board(desk.hub.board)
        return VStack(spacing: 8) {
            HStack(spacing: 7) {
                Circle().fill(status.color).frame(width: 9, height: 9)
                Text(status.text).font(.subheadline.weight(.bold)).foregroundStyle(GoProTheme.ink).lineLimit(1)
                Text(desk.address).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Button { desk.reopen() } label: {
                    Text("다시 연결")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(GoProTheme.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .modifier(GoProBox())
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                tally("녹화 중", .recording, GoProTheme.record)
                tally("정지", .stopped, GoProTheme.ink)
                tally("모름", .unknown, GoProTheme.waiting)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func tally(_ title: String, _ record: HubState.Record, _ color: Color) -> some View {
        let count = desk.hub.count(record)
        return HStack(spacing: 5) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text("\(count)").font(.headline.monospacedDigit().weight(.bold))
                .foregroundStyle(count > 0 ? color : GoProTheme.idle)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .modifier(GoProBox())
        .accessibilityElement(children: .combine)
    }

    // MARK: - 가운데

    private var cameraList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if desk.hub.cameras.isEmpty { emptyNote }
                ForEach(desk.hub.cameras) { camera in
                    GoProCameraCard(desk: desk, camera: camera) { picked = Picked(id: camera.id) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .frame(maxHeight: .infinity)
    }

    private var emptyNote: some View {
        Text(desk.hub.board == .online
             ? "보드가 아직 카메라를 찾지 못했습니다.\n카메라를 켜고 블루투스(무선 연결)가 켜져 있는지 확인하세요."
             : "보드에 붙으면 카메라가 여기에 나옵니다.\n폰이 보드와 같은 와이파이인지 확인하세요.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
    }

    // MARK: - 아래

    private var bottomBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(GoProDesk.targets, id: \.self) { item in
                    let selected = desk.target == item
                    Button { desk.target = item } label: {
                        Text(GoProLabel.target(item))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(selected ? Color.white : GoProTheme.ink.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .modifier(GoProBox(selected: selected))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item == "all" ? "모두" : "묶음 \(item)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text(targetNote).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 8) {
                shutter(true)
                shutter(false)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(Color.black.opacity(0.4).ignoresSafeArea(edges: .bottom))
    }

    private var targetNote: String {
        let name = desk.target == "all" ? "모두" : "묶음 \(desk.target)"
        let count = desk.targetIds(start: true).count
        if count > 0 { return "\(name) · 카메라 \(count)대에 보냅니다" }
        return desk.target == "all" ? "보낼 카메라가 없습니다" : "\(name)이 비어 있습니다. 카메라 이름을 눌러 넣으세요"
    }

    private func shutter(_ start: Bool) -> some View {
        let ids = desk.targetIds(start: start)
        return GoProShutter(
            start: start, height: 64,
            waiting: ids.contains { desk.hub.camera($0)?.pending(.record)?.start == start },
            enabled: ids.contains { desk.hub.canSend($0, .record, start: start) },
            label: "\(GoProLabel.target(desk.target)) \(start ? "녹화" : "정지")"
        ) { desk.recordTarget(start: start) }
    }
}

/// 카메라 한 대. 윗줄을 누르면 설정·묶음이 열립니다.
struct GoProCameraCard: View {
    @ObservedObject var desk: GoProDesk
    let camera: HubState.Camera
    let open: () -> Void

    var body: some View {
        let recording = camera.record == .recording
        VStack(alignment: .leading, spacing: 8) {
            Button(action: open) { summary }.buttonStyle(.plain)
            if camera.controllable {
                HStack(spacing: 8) {
                    shutter(true)
                    shutter(false)
                }
            }
        }
        .padding(10)
        .background(GoProTheme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(recording ? GoProTheme.record : Color.white.opacity(0.10), lineWidth: recording ? 2.5 : 1)
        )
    }

    private var summary: some View {
        let link = GoProLabel.link(desk.hub.link(camera))
        let groups = GoProDesk.groupNames.filter { desk.groups[$0]?.contains(camera.id) == true }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(camera.name).font(.headline).foregroundStyle(GoProTheme.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if camera.controllable { GoProRecordBadge(record: camera.record) }
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Circle().fill(link.color).frame(width: 8, height: 8)
                Text(link.text).foregroundStyle(GoProTheme.ink.opacity(0.85))
                Text("· \(GoProLabel.kind(camera))\(groups.isEmpty ? "" : " · 묶음 \(groups.joined(separator: " "))")")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)
            .lineLimit(1)
            if !camera.controllable {
                Text("이 보드로는 조작할 수 없습니다.").font(.footnote).foregroundStyle(.secondary)
            } else if !camera.error.isEmpty {
                Text(camera.error).font(.footnote).foregroundStyle(GoProTheme.waiting)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let last = GoProLabel.last(camera) {
                Text(last).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func shutter(_ start: Bool) -> some View {
        GoProShutter(
            start: start, height: 52,
            waiting: camera.pending(.record)?.start == start,
            enabled: desk.hub.canSend(camera.id, .record, start: start),
            label: "\(camera.name) \(start ? "녹화" : "정지")"
        ) { desk.record(camera.id, start: start) }
    }
}

struct GoProRecordBadge: View {
    let record: HubState.Record

    var body: some View {
        HStack(spacing: 5) {
            if record == .recording { Circle().fill(Color.white).frame(width: 7, height: 7) }
            Text(GoProLabel.record(record)).font(.footnote.weight(.bold)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(record == .unknown ? GoProTheme.waiting : Color.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(fill, in: Capsule())
        .overlay(Capsule().stroke(record == .unknown ? GoProTheme.waiting.opacity(0.6) : Color.clear, lineWidth: 1))
    }

    private var fill: Color {
        switch record {
        case .recording: return GoProTheme.record
        case .stopped: return Color.white.opacity(0.18)
        case .unknown: return .clear
        }
    }
}
