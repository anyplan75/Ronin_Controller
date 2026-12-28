import SwiftUI

/// 칸 너비에 맞춘 글자 크기입니다. 좁은 칸은 세 대를 나란히 볼 때의 아이패드입니다.
enum RoninCellSize {
    case narrow, medium, large

    init(width: CGFloat) {
        self = width < 420 ? .narrow : (width < 620 ? .medium : .large)
    }
}

/// 미리보기가 있던 자리의 큰 프리셋 판입니다. 고정 9 · 이동 9 · 뮤뱅.
struct RoninPresetBoard: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case fixed, move, skill
        var id: String { rawValue }
        var title: String {
            switch self {
            case .fixed: return "고정"
            case .move: return "이동"
            case .skill: return "뮤뱅"
            }
        }
    }

    @ObservedObject var model: RoninMotionModel
    let cell: RoninCellSize
    @AppStorage private var tabRaw: String
    @State private var renaming: Int?
    @State private var renameText = ""
    @State private var clearing: Int?

    private let gap: CGFloat = 6
    private var isPhone: Bool { RoninTheme.isPhone }
    private var tight: Bool { isPhone || cell == .narrow }
    private func size(_ narrow: CGFloat, _ medium: CGFloat, _ large: CGFloat) -> CGFloat {
        switch cell {
        case .narrow: return narrow
        case .medium: return medium
        case .large: return large
        }
    }
    private var tab: Tab { Tab(rawValue: tabRaw) ?? .fixed }

    init(model: RoninMotionModel, cell: RoninCellSize) {
        self.model = model
        self.cell = cell
        _tabRaw = AppStorage(wrappedValue: Tab.fixed.rawValue, "[스마트로닌]_프리셋탭_\(model.bay.rawValue)")
    }

    var body: some View {
        VStack(spacing: gap) {
            HStack(spacing: gap) {
                tabs
                if tab == .fixed { saveButton }
            }
            switch tab {
            case .fixed:
                grid(model.presets) { fixedCell($0) }
            case .move:
                grid(StageMovePreset.allCases) { moveCell($0) }
            case .skill:
                skillGrid
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("이름 바꾸기", isPresented: present($renaming), presenting: renaming) { number in
            TextField("이름", text: $renameText)
            Button("취소", role: .cancel) {}
            Button("저장") { model.renamePreset(number, to: renameText) }
        }
        .alert("프리셋 지우기", isPresented: present($clearing), presenting: clearing) { number in
            Button("취소", role: .cancel) {}
            Button("지우기", role: .destructive) { model.clearPreset(number) }
        } message: { number in
            Text("「\(model.preset(number).name)」 에 저장한 각도를 지웁니다.")
        }
    }

    private func present(_ item: Binding<Int?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases) { item in
                let selected = tab == item
                Button { tabRaw = item.rawValue } label: {
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(selected ? Color.white : RoninTheme.ink.opacity(0.85))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, isPhone ? 8 : 10)
                        .background(selected ? RoninTheme.accent : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    private var saveButton: some View {
        Button { model.savePoseToSuggestedCell() } label: {
            Text("지금 각 저장")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(RoninTheme.ink)
                .fixedSize()
                .padding(.horizontal, tight ? 8 : 12)
                .padding(.vertical, isPhone ? 8 : 10)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("고른 칸, 없으면 첫 빈 칸에 저장합니다.")
    }

    /// 3×3. 남는 자리를 꽉 채웁니다.
    private func grid<Item: Identifiable, Cell: View>(
        _ items: [Item], @ViewBuilder cell: @escaping (Item) -> Cell
    ) -> some View {
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(items.dropFirst(row * 3).prefix(3)) { cell($0) }
                }
            }
        }
    }

    // MARK: - 칸

    private func fixedCell(_ preset: RoninFixedPreset) -> some View {
        let ref = RoninPresetRef.fixed(preset.number)
        let armed = model.armed == ref
        return cellButton(ref, lit: model.currentFixed == preset.number) {
            // 칸이 낮으면 이름이 아니라 번호부터 작아집니다.
            VStack(alignment: .leading, spacing: tight ? 1 : 2) {
                Text("\(preset.number)")
                    .font(.system(size: size(22, 30, 44), weight: .heavy))
                    .foregroundStyle(RoninTheme.ink.opacity(preset.saved ? 1 : 0.35))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if preset.saved {
                    Text(preset.name)
                        .font(.system(size: size(14, 18, 24), weight: .bold))
                        .foregroundStyle(RoninTheme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .layoutPriority(1)
                }
                Text(caption(preset, armed: armed))
                    .font(.system(size: size(11, 13, 16), weight: .semibold))
                    .foregroundStyle(armed ? Color.white : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .contextMenu {
            Button { model.savePose(to: preset.number) } label: {
                Label(preset.saved ? "지금 각으로 덮어쓰기" : "지금 각 저장", systemImage: "square.and.arrow.down")
            }
            if preset.saved {
                Button {
                    renameText = preset.name
                    renaming = preset.number
                } label: { Label("이름 바꾸기", systemImage: "pencil") }
                Button(role: .destructive) { clearing = preset.number } label: {
                    Label("지우기", systemImage: "trash")
                }
            }
        }
        .accessibilityLabel("고정 프리셋 \(preset.number), \(preset.saved ? preset.name : "비어 있음")")
    }

    private func caption(_ preset: RoninFixedPreset, armed: Bool) -> String {
        if armed { return preset.saved ? "다시 눌러 실행" : "다시 눌러 저장" }
        guard preset.saved else { return "비어 있음" }
        let pan = Int(preset.pan.rounded()), tilt = Int(preset.tilt.rounded())
        return tight ? "팬 \(pan) 틸트 \(tilt)" : "팬 \(pan)° · 틸트 \(tilt)°"
    }

    private func moveCell(_ move: StageMovePreset) -> some View {
        titleCell(.move(move), title: move.title, symbol: Self.symbol(pan: move.pan, tilt: move.tilt, arc: move.isArc))
    }

    private var skillGrid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: 3), spacing: gap) {
                ForEach(RoninWalkSkill.allCases) { skill in
                    titleCell(.skill(skill), title: skill.title, symbol: nil)
                        .frame(height: size(54, 64, 78))
                }
            }
        }
    }

    private func titleCell(_ ref: RoninPresetRef, title: String, symbol: String?) -> some View {
        let running = model.running == ref
        let armed = model.armed == ref
        return cellButton(ref, lit: running) {
            VStack(spacing: tight ? 3 : 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: size(20, 28, 40), weight: .bold))
                        .foregroundStyle(RoninTheme.ink.opacity(0.85))
                }
                Text(title)
                    .font(.system(size: size(13, 16, 19), weight: .bold))
                    .foregroundStyle(RoninTheme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(armed || running ? 1 : 2)
                    .minimumScaleFactor(0.7)
                if armed || running {
                    Text(running ? "눌러 정지" : "다시 눌러 실행")
                        .font(.system(size: size(11, 13, 16), weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cellButton<Label: View>(
        _ ref: RoninPresetRef, lit: Bool, @ViewBuilder label: () -> Label
    ) -> some View {
        let armed = model.armed == ref
        let usable = model.isAvailable(ref)
        return Button { model.tap(ref) } label: {
            label()
                .padding(.horizontal, tight ? 7 : 10)
                .padding(.vertical, tight ? 5 : 8)
                .background(
                    armed ? RoninTheme.accent.opacity(0.55) : Color.white.opacity(lit ? 0.16 : 0.07),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(lit ? Color.cyan : Color.white.opacity(0.12), lineWidth: lit ? 2 : 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(usable ? 1 : 0.35)
    }

    private static func symbol(pan: Double, tilt: Double, arc: Bool) -> String {
        if arc { return "point.topleft.down.curvedto.point.bottomright.up" }
        switch (pan > 0, pan < 0, tilt > 0, tilt < 0) {
        case (true, _, true, _): return "arrow.up.right"
        case (_, true, true, _): return "arrow.up.left"
        case (true, _, _, _): return "arrow.right"
        case (_, true, _, _): return "arrow.left"
        case (_, _, true, _): return "arrow.up"
        default: return "arrow.down"
        }
    }
}
