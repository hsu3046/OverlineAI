import SwiftUI

struct AppleAISettingsSection: View {
    @Bindable var settings: LLMSettingsStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = ""

    var body: some View {
        Section {
            Picker("태그·짧은 요약", selection: $settings.appleAIMode) {
                Text("기존 외부 AI 사용").tag(AppleAIMode.external)
                Text("Apple 기기 내 AI").tag(AppleAIMode.onDevice)
                Text("Apple PCC").tag(AppleAIMode.privateCloud)
                    .disabled(!AppleAIPolicy.pccEnabledInBuild)
            }
            .pickerStyle(.navigationLink)
            Text(status).font(.footnote).foregroundStyle(.secondary)
            Button("사용 가능 상태 새로고침") { refresh() }
            if !AppleAIPolicy.pccEnabledInBuild {
                Text("PCC 승인 및 앱 업데이트를 기다리고 있습니다.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Apple AI")
        } footer: {
            Text("기기 내 AI는 글을 서버로 보내지 않습니다. PCC를 선택하면 태그에는 글조각과 메모, 요약에는 선택한 글조각을 Apple 서버로 보냅니다. 실패해도 다른 AI로 자동 전환하지 않습니다. 다른 인사이트와 독서 초안은 기존 외부 AI 설정을 사용합니다.")
        }
        .onAppear { refresh() }
        .onChange(of: settings.appleAIMode) { _, _ in refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
        .onChange(of: AppLocale.languageCode) { _, _ in refresh() }
    }

    private func refresh() {
        let mode = settings.appleAIMode == .external ? AppleAIMode.onDevice : settings.appleAIMode
        if let error = AppleAITaskClient.availabilityError(mode: mode, language: AppLocale.languageCode) {
            status = error.localizedDescription
        } else if mode == .privateCloud, AppleAITaskClient.isApproachingCloudLimit() {
            status = String(localized: LocalizedStringResource("PCC 사용 한도에 가까워지고 있습니다.", locale: AppLocale.uiLocale))
        } else {
            status = String(localized: LocalizedStringResource("Apple AI 사용 가능", locale: AppLocale.uiLocale))
        }
    }
}
