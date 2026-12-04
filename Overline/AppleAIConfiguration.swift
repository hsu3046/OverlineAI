import Foundation

nonisolated enum AppleAIMode: String, CaseIterable, Identifiable {
    case external, onDevice, privateCloud
    var id: String { rawValue }
}

/// No runtime toggle can enable PCC in a build without the signing rollout flag.
nonisolated enum AppleAIPolicy {
    static var pccEnabledInBuild: Bool {
        Bundle.main.object(forInfoDictionaryKey: "BZOGAKPCCEnabled") as? Bool == true
    }

    static func validateInput(_ text: String, cloud: Bool) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppleAIError.emptyInput
        }
        guard text.utf8.count <= (cloud ? 24_000 : 4_000) else {
            throw AppleAIError.inputTooLong
        }
    }

    static func normalizedTags(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return Array(values.compactMap { value -> String? in
            guard !value.contains(where: { $0.isNewline }) else { return nil }
            // Saved tags are re-split on whitespace and commas (CapturedHighlightMetadata.normalizedTags),
            // so a multiword topic must become one token here, as the external-AI normalizer does.
            let tag = value.replacingOccurrences(of: #"[\s,]+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            guard !tag.isEmpty, tag.count <= 30,
                  seen.insert(tag.lowercased()).inserted else { return nil }
            return tag
        }.prefix(5))
    }
}

nonisolated enum AppleAIError: Error, LocalizedError {
    case unavailable, disabled, notReady, unsupportedLanguage, requiresOS
    case pccPending, quotaReached, network, inputTooLong, emptyInput, generationFailed

    var errorDescription: String? {
        // Localized at presentation, so an app-language change is reflected immediately.
        let key: String.LocalizationValue
        switch self {
        case .unavailable: key = "이 기기에서는 Apple AI를 사용할 수 없습니다."
        case .disabled: key = "설정에서 Apple Intelligence를 켜 주세요."
        case .notReady: key = "Apple AI 모델을 준비 중입니다. 잠시 후 다시 시도해 주세요."
        case .unsupportedLanguage: key = "Apple AI가 선택한 언어를 지원하지 않습니다."
        case .requiresOS: key = "기기 내 AI는 iOS 26 이상, PCC는 iOS 27 이상이 필요합니다."
        case .pccPending: key = "PCC 승인 및 앱 업데이트를 기다리고 있습니다."
        case .quotaReached: key = "PCC 사용 한도에 도달했습니다. 나중에 다시 시도하거나 기기 내 AI를 선택해 주세요."
        case .network: key = "PCC에 연결할 수 없습니다. 연결 상태를 확인해 주세요."
        case .inputTooLong: key = "Apple AI로 처리하기에는 글이 깁니다. 글조각을 적게 선택해 주세요."
        case .emptyInput: key = "처리할 글이 없습니다."
        case .generationFailed: key = "Apple AI가 결과를 만들지 못했습니다. 원문은 유지됩니다."
        }
        return String(localized: LocalizedStringResource(key, locale: AppLocale.uiLocale))
    }
}

enum AITagConfiguration {
    case external(LLMTagProviderConfiguration)
    case apple(AppleAIMode, language: String)

    var providerID: String {
        switch self {
        case .external(let config): config.provider.rawValue
        case .apple(let mode, _): mode.rawValue
        }
    }
    var modelID: String {
        switch self {
        case .external(let config): config.modelID
        case .apple(let mode, _): mode.rawValue
        }
    }
}

