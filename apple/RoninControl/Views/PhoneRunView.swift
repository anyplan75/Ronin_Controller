import SwiftUI
import UniformTypeIdentifiers

/// 예전 아이폰 단순 화면(레거시). 실제 진입은 `StudioControlScreen` 프로 UI.
struct PhoneRunView: View {
    @EnvironmentObject private var studio: Studio
    @State private var importProfile = false
    @State private var profileFile: ExportFile?
    @State private var showProfile = false

    var body: some View {
        CompatibleNavigation {
            List {
                Section("안내") {
                    Text("아이폰 조작은 로닌 컨트롤 프로 화면을 씁니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("프리셋") {
                    ForEach(studio.profile.presets) { preset in
                        Button(preset.name) { Task { await studio.apply(preset) } }
                    }
                }
                Section("기록") { LogList() }
            }
            .navigationTitle("촬영")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("상태") { Task { await studio.refresh() } }
                }
                ToolbarItem(placement: .automatic) {
                    Menu("파일") {
                        Button("프로필 가져오기") { importProfile = true }
                        Button("프로필 보내기") { exportProfile() }
                    }
                }
            }
            .fileImporter(isPresented: $importProfile, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result, let data = readSecurityScoped(url) {
                    studio.importProfile(data)
                }
            }
            .fileExporter(isPresented: $showProfile, document: profileFile, contentType: .json, defaultFilename: "로닌컨트롤-프로필") { result in
                if case .failure = result { studio.note("프로필 파일을 저장하지 못했습니다.") }
            }
        }
    }

    private func exportProfile() {
        do {
            profileFile = ExportFile(data: try studio.exportProfile())
            showProfile = true
        } catch {
            studio.note("프로필을 만들지 못했습니다.")
        }
    }
}
