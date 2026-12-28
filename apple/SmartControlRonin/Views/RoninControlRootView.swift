import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// NDI Mobile Control 과 같은 색입니다.
enum RoninTheme {
    static let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    static let panel = Color(red: 0.06, green: 0.07, blue: 0.08)
    static let card = Color(red: 0.12, green: 0.13, blue: 0.15)
    static let accent = Color(red: 0.22, green: 0.48, blue: 0.95)
    static let stop = Color(red: 0.78, green: 0.22, blue: 0.22)
    static let online = Color(red: 0.35, green: 0.82, blue: 0.45)
    static let waiting = Color(red: 0.95, green: 0.78, blue: 0.28)

    /// 아이폰은 한 칸 세로 화면, 맥·아이패드는 나란히 세 칸입니다.
    static var isPhone: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .phone
        #else
        return false
        #endif
    }
}

struct RoninControlRootView: View {
    private enum Layout: String, CaseIterable, Identifiable {
        case rs2, sc, third, both
        var id: String { rawValue }
        /// 크게 볼 칸. 나란히면 nil 입니다.
        var bay: RoninBay? {
            switch self {
            case .rs2: return .first
            case .sc: return .second
            case .third: return .third
            case .both: return nil
            }
        }
        var title: String { bay?.shortTitle ?? "나란히" }
    }

    @ObservedObject var desk: RoninDesk
    @ObservedObject private var places: RoninPlaceStore
    @ObservedObject private var link: RoninLinkStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("[스마트로닌]_보기") private var layoutRaw = Layout.both.rawValue
    @AppStorage("[스마트로닌]_아이폰칸") private var phoneBayRaw = RoninBay.first.rawValue
    @State private var showSettings = false
    @State private var showAdd = false
    @State private var showNewPlace = false
    @State private var showRenamePlace = false
    @State private var showDeletePlace = false
    @State private var placeName = ""

    private let ink = RoninTheme.ink

    init(desk: RoninDesk) {
        self.desk = desk
        places = desk.places
        link = desk.link
    }

    var body: some View {
        ZStack {
            RoninTheme.panel.ignoresSafeArea()
            GeometryReader { geo in
                VStack(spacing: 0) {
                    if RoninTheme.isPhone {
                        phoneHeader
                        phoneLayout
                    } else {
                        desktopHeader
                        desktopLayout
                    }
                }
                .padding(.top, statusBarGap(geo.safeAreaInsets.top))
            }
        }
        .preferredColorScheme(.dark)
        .tint(RoninTheme.accent)
        .sheet(isPresented: $showSettings) { RoninSettingsSheet(desk: desk) }
        .sheet(isPresented: $showAdd) { RoninAddSheet(desk: desk) }
        .alert("새 장소로 저장", isPresented: $showNewPlace) {
            TextField("장소 이름(예: 본당)", text: $placeName)
            Button("취소", role: .cancel) {}
            Button("저장") { places.saveAsNew(placeName) }
        } message: {
            Text("지금 등록된 모든 로닌의 주소·속도·한계·고정 프리셋을 새 장소로 복사합니다.")
        }
        .alert("장소 이름 바꾸기", isPresented: $showRenamePlace) {
            TextField("장소 이름", text: $placeName)
            Button("취소", role: .cancel) {}
            Button("바꾸기") { places.renameCurrent(placeName) }
        }
        .alert("「\(places.current.name)」 지우기", isPresented: $showDeletePlace) {
            Button("취소", role: .cancel) {}
            Button("지우기", role: .destructive) { Task { await desk.deletePlace() } }
        } message: {
            Text("이 장소의 고정 프리셋과 한계도 함께 지워집니다.")
        }
        .onAppear { follow(scenePhase) }
        .onChange(of: scenePhase) { follow($0) }
    }

    /// 새 iPadOS 는 창 모드 때문에 위 여백을 작게 줘서 시계·배터리가 헤더와 겹칩니다. 모자란 만큼만 내립니다.
    private func statusBarGap(_ inset: CGFloat) -> CGFloat {
        #if os(iOS)
        return RoninTheme.isPhone ? 0 : max(0, 28 - inset)
        #else
        return 0
        #endif
    }

    private func follow(_ phase: ScenePhase) {
        #if os(iOS)
        desk.setActive(phase == .active)
        UIApplication.shared.isIdleTimerDisabled = phase == .active
        #else
        // 맥은 다른 창을 눌러도 조종 화면이 그대로 보이므로 연결을 유지합니다.
        desk.setActive(phase != .background)
        #endif
    }

    // MARK: - 맥 · 아이패드

    private var desktopHeader: some View {
        HStack(spacing: 10) {
            Text("Smart Control - RONIN")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
            Menu {
                Section("장소 선택") { placeMenuItems }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(ink.opacity(0.8))
                    Text(places.current.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .frame(maxWidth: 160)
                        .fixedSize()
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .modifier(HeaderBox())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("장소 \(places.current.name)")
            Spacer(minLength: 8)
            layoutPicker
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ink)
                    .modifier(HeaderBox())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("설정")
        }
        .overlay {
            HStack(spacing: 6) {
                headerButton("전체 정지") { desk.stopAll() }
                headerButton("전체 홈") { desk.homeAll() }
            }
            .offset(x: 70)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    private func headerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
                .fixedSize()
                .modifier(HeaderBox())
        }
        .buttonStyle(.plain)
    }

    private var layoutPicker: some View {
        HStack(spacing: 0) {
            ForEach(Layout.allCases.filter { $0.bay == nil || desk.model($0.bay!) != nil }) { item in
                let selected = layout == item
                Button { layoutRaw = item.rawValue } label: {
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(selected ? Color.white : ink.opacity(0.85))
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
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

    /// 크게 보던 셋째 로닌이 이 장소에 없으면 나란히로 봅니다.
    private var layout: Layout {
        let saved = Layout(rawValue: layoutRaw) ?? .both
        if let bay = saved.bay, desk.model(bay) == nil { return .both }
        return saved
    }

    private var desktopLayout: some View {
        HStack(spacing: 4) {
            if let bay = layout.bay {
                slotView(bay, wide: true)
            } else {
                ForEach(RoninBay.allCases) { slotView($0, wide: false) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func slotView(_ bay: RoninBay, wide: Bool) -> some View {
        if let model = desk.model(bay) {
            RoninSlotView(model: model, link: link, wide: wide)
                .id(ObjectIdentifier(model))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            addSlot
        }
    }

    /// 셋째 로닌이 없을 때의 자리입니다. 상태나 조종판을 그리지 않아 기기가 있는 것처럼 보이지 않습니다.
    private var addSlot: some View {
        Button { showAdd = true } label: {
            VStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 34, weight: .bold))
                Text("로닌 추가").font(.title3.weight(.bold))
            }
            .foregroundStyle(ink.opacity(0.75))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 아이폰

    private var phoneHeader: some View {
        HStack(spacing: 6) {
            Text("Smart Control - RONIN")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Menu {
                Section("장소 · \(places.current.name)") { placeMenuItems }
                Section("전체 제어") {
                    Button("전체 정지") { desk.stopAll() }
                    Button("전체 홈") { desk.homeAll() }
                }
            } label: {
                phoneIcon("slider.horizontal.3")
            }
            .accessibilityLabel("장소와 전체 제어")
            Button { showSettings = true } label: { phoneIcon("gearshape.fill") }
                .buttonStyle(.plain)
                .accessibilityLabel("설정")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.4))
    }

    private func phoneIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(ink)
            .frame(width: 24, height: 20)
            .modifier(HeaderBox())
    }

    private var phoneLayout: some View {
        let bay = RoninBay(rawValue: phoneBayRaw) ?? .first
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(RoninBay.allCases) { item in
                    if let model = desk.model(item) {
                        RoninPhoneTab(model: model, link: link, selected: item == bay) { phoneBayRaw = item.rawValue }
                    } else {
                        phoneAddTab(selected: item == bay) { phoneBayRaw = item.rawValue }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            slotView(bay, wide: false)
                .padding(.horizontal, 12)
        }
    }

    private func phoneAddTab(selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("추가", systemImage: "plus")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink.opacity(0.7))
                .modifier(PhoneTabBox(selected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("로닌 추가")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 장소 메뉴

    @ViewBuilder
    private var placeMenuItems: some View {
        ForEach(places.places) { place in
            Button { Task { await desk.choosePlace(place.id) } } label: {
                if place.id == places.currentId {
                    Label(place.name, systemImage: "checkmark")
                } else {
                    Text(place.name)
                }
            }
        }
        Divider()
        Button {
            placeName = ""
            showNewPlace = true
        } label: { Label("새로 저장", systemImage: "plus.square.on.square") }
        Button {
            placeName = places.current.name
            showRenamePlace = true
        } label: { Label("이름 바꾸기", systemImage: "pencil") }
        Button(role: .destructive) { showDeletePlace = true } label: { Label("지우기", systemImage: "trash") }
            .disabled(places.places.count < 2)
    }
}

/// 헤더의 네모 버튼 모양(글자·여백·테두리)입니다.
private struct HeaderBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
    }
}

private struct PhoneTabBox: ViewModifier {
    let selected: Bool

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(selected ? 0.18 : 0.06)))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(selected ? Color.cyan.opacity(0.55) : Color.white.opacity(0.10), lineWidth: 1)
            )
            .contentShape(Rectangle())
    }
}

/// 아이폰의 로닌 탭. 상태 점은 숨은 쪽 짐벌도 보여 줍니다.
private struct RoninPhoneTab: View {
    @ObservedObject var model: RoninMotionModel
    @ObservedObject var link: RoninLinkStore
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let status = RoninLinkStatus(flags: link.linkFlags(model.bay), model: model)
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(status.color).frame(width: 7, height: 7)
                Text(model.bay.tabTitle)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(RoninTheme.ink)
            .modifier(PhoneTabBox(selected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.title), \(status.text)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
