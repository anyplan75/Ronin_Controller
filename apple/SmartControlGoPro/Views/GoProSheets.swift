import SwiftUI

/// 카메라 한 대의 묶음·LED·설정. 보드가 카메라 값을 읽어 주지 않아, 이 앱이 보내 받아들여진 값만 보여 줍니다.
struct GoProCameraSheet: View {
    @ObservedObject var desk: GoProDesk
    let id: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if let camera = desk.hub.camera(id) {
                    VStack(alignment: .leading, spacing: 10) {
                        status(camera)
                        if camera.controllable {
                            groups(camera)
                            if camera.isAction { modes(camera) } else {
                                led(camera)
                                settings(camera)
                            }
                        }
                        if !camera.listed && !camera.busy { remove(camera) }
                    }
                    .padding(12)
                }
            }
            .background(GoProTheme.panel.ignoresSafeArea())
            .navigationTitle(desk.hub.camera(id)?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .tint(GoProTheme.accent)
    }

    private func status(_ camera: HubState.Camera) -> some View {
        let link = GoProLabel.link(desk.hub.link(camera))
        return GoProSection("상태", note: camera.controllable ? "보드를 거친 녹화만 압니다. 카메라 버튼으로 바꾼 것은 여기에 나오지 않습니다." : nil) {
            HStack(spacing: 7) {
                Circle().fill(link.color).frame(width: 9, height: 9)
                Text(link.text).font(.subheadline)
                Spacer(minLength: 4)
                if camera.busy { ProgressView() }
                if camera.controllable { GoProRecordBadge(record: camera.record) }
            }
            if !camera.error.isEmpty {
                Text(camera.error).font(.footnote).foregroundStyle(GoProTheme.waiting)
            }
        }
    }

    private func groups(_ camera: HubState.Camera) -> some View {
        GoProSection("묶음", note: "여러 묶음에 함께 넣을 수 있습니다.") {
            HStack(spacing: 6) {
                ForEach(GoProDesk.groupNames, id: \.self) { name in
                    let inside = desk.groups[name]?.contains(camera.id) == true
                    choice(name, selected: inside) { desk.toggle(camera.id, in: name) }
                }
            }
        }
    }

    private func led(_ camera: HubState.Camera) -> some View {
        GoProSection("LED 탈리", note: "녹화를 누르면 켜기가 함께 나가고, 정지가 확인되면 끄기가 나갑니다. 여기서 켜 둔 것도 정지하면 끕니다.") {
            HStack(spacing: 6) {
                choice("켜기", selected: camera.tally == true) { desk.setTally(camera.id, on: true) }
                choice("끄기", selected: camera.tally == false) { desk.setTally(camera.id, on: false) }
            }
            .disabled(!desk.hub.canSend(camera.id, .tally))
            .opacity(desk.hub.canSend(camera.id, .tally) ? 1 : 0.4)
        }
    }

    private func modes(_ camera: HubState.Camera) -> some View {
        let ready = desk.hub.canSend(camera.id, .setting)
        return GoProSection("촬영 모드", note: "파란 칸은 이 앱이 보내 카메라가 받은 값입니다.") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(OsmoCatalog.actionModes, id: \.0) { mode in
                    choice(mode.1, selected: camera.settings[0] == mode.0) {
                        desk.setSetting(camera.id, setting: 0, value: mode.0)
                    }
                }
            }
            .disabled(!ready)
            .opacity(ready ? 1 : 0.4)
        }
    }

    private func settings(_ camera: HubState.Camera) -> some View {
        let ready = desk.hub.canSend(camera.id, .setting)
        return GoProSection("촬영 설정", note: "지금 값은 읽어 올 수 없어, 이 앱이 보내 받아들여진 값만 보입니다. 기종과 모드에 따라 거절될 수 있습니다.") {
            ForEach(GoProCatalog.settings) { spec in
                let sent = spec.options.first { $0.value == camera.settings[spec.id] }
                Menu {
                    ForEach(spec.options) { option in
                        Button { desk.setSetting(camera.id, setting: spec.id, value: option.value) } label: {
                            if option == sent { Label(option.label, systemImage: "checkmark") } else { Text(option.label) }
                        }
                    }
                } label: {
                    HStack {
                        Text(spec.title).foregroundStyle(GoProTheme.ink)
                        Spacer(minLength: 8)
                        if camera.pending(.setting)?.setting == spec.id {
                            ProgressView()
                        } else {
                            Text(sent?.label ?? "고르기").foregroundStyle(sent == nil ? Color.secondary : GoProTheme.accent)
                        }
                        Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .modifier(GoProBox())
                }
            }
            .disabled(!ready)
            .opacity(ready ? 1 : 0.6)
        }
    }

    private func remove(_ camera: HubState.Camera) -> some View {
        Button(role: .destructive) {
            dismiss()
            desk.forget(camera.id)
        } label: {
            Text("이 카메라를 목록에서 지우기").font(.subheadline).frame(maxWidth: .infinity).frame(height: 44)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(selected ? Color.white : GoProTheme.ink.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .modifier(GoProBox(selected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 보드 주소와 기록. 와이파이 첫 설정과 펌웨어 올리기는 RoninControl 에 둡니다.
struct GoProSettingsSheet: View {
    @ObservedObject var desk: GoProDesk
    @Environment(\.dismiss) private var dismiss
    @State private var lane = BoardLane.lan
    @State private var host = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    link
                    GoProSection("보드 정보") {
                        ForEach(desk.boardInfo, id: \.title) { row in
                            HStack {
                                Text(row.title).foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                Text(row.value).monospacedDigit().textSelection(.enabled)
                            }
                            .font(.footnote)
                        }
                    }
                    GoProSection("기록") {
                        if desk.log.isEmpty { Text("아직 없습니다.").font(.footnote).foregroundStyle(.secondary) }
                        ForEach(Array(desk.log.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
            }
            .background(GoProTheme.panel.ignoresSafeArea())
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .tint(GoProTheme.accent)
        .onAppear {
            lane = desk.lane
            host = desk.lanHost
        }
    }

    private var link: some View {
        let usable = GoProDesk.usableHost(host)
        return GoProSection("보드 연결", note: "보드 와이파이 첫 설정과 펌웨어 올리기는 RoninControl 앱에서 합니다.") {
            Picker("연결 방식", selection: $lane) {
                ForEach(GoProDesk.lanes) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if lane == .lan {
                TextField(BoardLane.lan.host, text: $host)
                    .keyboardType(.decimalPad)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .modifier(GoProBox())
                    .accessibilityLabel("보드 주소")
                Text(usable ? "비워 두면 \(BoardLane.lan.host) 입니다." : "192.168.10.1 부터 192.168.10.254 까지만 쓸 수 있습니다.")
                    .font(.footnote)
                    .foregroundStyle(usable ? Color.secondary : GoProTheme.waiting)
            } else {
                Text(lane.detail).font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                desk.setLink(lane, host: host)
                dismiss()
            } label: {
                Text("저장하고 연결")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .modifier(GoProBox(selected: true))
            }
            .buttonStyle(.plain)
            .disabled(!usable)
            .opacity(usable ? 1 : 0.4)
        }
    }
}

struct GoProSection<Content: View>: View {
    let title: String
    let note: String?
    let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(GoProTheme.ink)
            content
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(GoProTheme.card, in: RoundedRectangle(cornerRadius: 8))
    }
}
