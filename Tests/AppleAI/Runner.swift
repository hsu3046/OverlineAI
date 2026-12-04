import Foundation

nonisolated enum AppLocale {
    static var uiLocale: Locale { Locale(identifier: "ko") }
}
extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
enum LLMProvider: String { case openai }
enum LLMAuthCredential { case apiKey(String) }
struct LLMTagProviderConfiguration {
    let provider: LLMProvider
    let modelID: String
    let credential: LLMAuthCredential
}
enum LLMTagGenerationMode { case automaticAppend, manualRegeneration }
struct LLMTagRequest {
    let provider: LLMProvider
    let modelID: String
    let credential: LLMAuthCredential
    let bookTitle: String
    let bookAuthor: String
    let bookSummary: String
    let text: String
    let memo: String
    let existingTags: [String]
    let mode: LLMTagGenerationMode
}
@MainActor
struct LLMInsightClient {
    static var calls = 0
    func generateTags(_ request: LLMTagRequest) async throws -> [String] {
        Self.calls += 1
        precondition(request.text == "external source")
        return ["external"]
    }
}

@main
@MainActor
struct Runner {
    static func main() async throws {
        precondition(!AppleAIPolicy.pccEnabledInBuild)
        precondition(AppleAIPolicy.normalizedTags(["#本", "本", "BOOK", "book", "", "bad\ntag"]) == ["本", "BOOK"])
        // Multiword topics stay one tag after the whitespace/comma re-split used when saving.
        let multiword = AppleAIPolicy.normalizedTags(["artificial intelligence", "人工 知能", "a, b"])
        precondition(multiword == ["artificialintelligence", "人工知能", "ab"])
        // Same separators CapturedHighlightMetadata.normalizedTags(from:) splits on.
        precondition(multiword.joined(separator: " ").split(whereSeparator: { $0.isWhitespace || $0 == "," }).count == 3)
        try AppleAIPolicy.validateInput(String(repeating: "あ", count: 1_333), cloud: false)
        do {
            try AppleAIPolicy.validateInput(String(repeating: "あ", count: 1_334), cloud: false)
            fatalError("Oversized input accepted")
        } catch AppleAIError.inputTooLong { }
        do {
            try AppleAIPolicy.validateInput(" \n ", cloud: true)
            fatalError("Empty input accepted")
        } catch AppleAIError.emptyInput { }
        let external = LLMTagProviderConfiguration(provider: .openai, modelID: "test", credential: .apiKey("fake"))
        let externalTags = try await AppleAITaskClient.generateTags(request(.external(external), text: "external source"))
        precondition(externalTags == ["external"] && LLMInsightClient.calls == 1)
        for lang in ["ko", "ja", "en"] {
            do {
                _ = try await AppleAITaskClient.generateTags(request(.apple(.privateCloud, language: lang), text: "Reading a book."))
                fatalError("PCC used without rollout approval")
            } catch AppleAIError.pccPending { }
            do {
                _ = try await AppleAITaskClient.summarize(text: "Reading a book.", mode: .privateCloud, language: lang)
                fatalError("PCC summary used without approval")
            } catch AppleAIError.pccPending { }
        }
        do {
            _ = try await AppleAITaskClient.generateTags(request(.apple(.onDevice, language: "ja"), text: String(repeating: "あ", count: 2_000)))
            fatalError("Input silently truncated")
        } catch AppleAIError.inputTooLong { }
        precondition(LLMInsightClient.calls == 1, "Apple failure fell back to external AI")
        if CommandLine.arguments.contains("--live") {
            for (language, text) in [
                ("ko", "민수는 매일 도서관에서 책을 읽습니다. 오늘은 우주에 관한 책을 읽고 별의 움직임을 배웠습니다."),
                ("ja", "毎日図書館で本を読みます。今日は宇宙の本を読み、星の動きについて学びました。"),
                ("en", "Mina reads at the library every day. Today she read about space and learned how stars move.")
            ] {
                if let error = AppleAITaskClient.availabilityError(mode: .onDevice, language: language) {
                    print("LIVE SKIP \(language): \(error)")
                    continue
                }
                do {
                    let tags = try await AppleAITaskClient.generateTags(request(.apple(.onDevice, language: language), text: text))
                    let summary = try await AppleAITaskClient.summarize(text: text, mode: .onDevice, language: language)
                    print("LIVE \(language): tags=\(tags), summary=\(summary)")
                } catch { print("LIVE FAIL \(language): \(error)") }
            }
        }
        print("PASS Apple AI routing, no external fallback, PCC gate, input limits and tags")
    }

    private static func request(_ configuration: AITagConfiguration, text: String) -> AITagRequest {
        AITagRequest(configuration: configuration, bookTitle: "", bookAuthor: "", bookSummary: "",
                     text: text, memo: "", existingTags: [], mode: .manualRegeneration)
    }
}
