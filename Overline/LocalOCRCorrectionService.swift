import Foundation
import NaturalLanguage
import OSLog

#if canImport(FoundationModels)
import FoundationModels
#endif

actor LocalOCRCorrectionService {
    static let shared = LocalOCRCorrectionService()

    private var requestTail: Task<Void, Never>?
    private var requestGeneration = 0

    func correctedText(for text: String) async -> String? {
        requestGeneration += 1
        let generation = requestGeneration
        let previousRequest = requestTail
        let request = Task<String?, Never>(priority: .utility) {
            await previousRequest?.value
            guard !Task.isCancelled else { return nil }
            return await Self.generateCorrection(for: text)
        }
        requestTail = Task { _ = await request.value }
        let result = await request.value
        if requestGeneration == generation {
            requestTail = nil
        }
        return result
    }

    nonisolated private static func generateCorrection(for text: String) async -> String? {
        let sourceText = text.normalizedQuotesForStorage.trimmed
        guard sourceText.count >= 8, sourceText.utf8.count <= OCRCorrectionPlan.sourceByteLimit else {
            log.info("local_ocr_correction_skipped reason=text_length")
            return nil
        }

        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard let chunks = OCRCorrectionPlan.chunks(for: sourceText) else { return nil }
            var output = ""
            var changed = false
            var requests = 0
            for chunk in chunks {
                guard !Task.isCancelled else { return nil }
                let body = chunk.trimmed
                guard body.count >= 8, body.utf8.count <= OCRCorrectionPlan.chunkByteLimit, requests < 16 else {
                    output += chunk
                    continue
                }
                requests += 1
                if let corrected = await generateFoundationModelCorrection(for: body) {
                    output += OCRCorrectionPlan.replacingBody(in: chunk, with: corrected)
                    changed = true
                } else {
                    output += chunk
                }
            }
            return changed ? output : nil
        }
        #endif

        log.info("local_ocr_correction_skipped reason=os_unavailable")
        return nil
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    nonisolated private static func generateFoundationModelCorrection(
        for sourceText: String
    ) async -> String? {
        let model = SystemLanguageModel(
            useCase: .general,
            guardrails: .permissiveContentTransformations
        )
        if case .unavailable(let reason) = model.availability {
            // Availability reasons contain no captured text or model-generated content.
            log.info("local_ocr_correction_skipped availability=\(String(describing: reason), privacy: .public)")
            return nil
        }

        guard let locale = correctionLocale(for: sourceText) else {
            log.info("local_ocr_correction_skipped reason=language_unrecognized")
            return nil
        }
        guard model.supportsLocale(locale) else {
            log.info("local_ocr_correction_skipped reason=locale_unsupported")
            return nil
        }

        let language = locale.language.languageCode?.identifier ?? "ko"
        let session = LanguageModelSession(
            model: model,
            instructions: OCRCorrectionPlan.instructions(language: language)
        )

        do {
            // Plain String output on purpose. The permissive guardrail applies only to String
            // responses (Generable output falls back to the default guardrail and rejects violent
            // passages), and on AFM 3 the Generable field could run past its closing quote until
            // the token limit, which the validator then discarded.
            let response = try await session.respond(
                to: sourceText,
                options: GenerationOptions(
                    samplingMode: .greedy,
                    maximumResponseTokens: OCRCorrectionPlan.maximumResponseTokens(for: sourceText)
                )
            )
            let candidate = response.content

            switch AutomaticOCRCorrectionValidator.evaluate(originalText: sourceText, candidateText: candidate) {
            case .accepted(let validated):
                return validated
            case .rejected(let check):
                // Check name and counts only; never the text. "unchanged" is the normal no-fix case.
                log.info(
                    "local_ocr_correction_skipped reason=\(check, privacy: .public) source_chars=\(sourceText.count, privacy: .public) candidate_chars=\(candidate.count, privacy: .public)"
                )
                return nil
            }
        } catch {
            log.error("local_ocr_correction_failed reason=\(failureReason(error), privacy: .public)")
            return nil
        }
    }

    /// iOS 27 throws `LanguageModelError` / `SystemLanguageModel.Error` / `LanguageModelSession.Error`;
    /// iOS 26 throws `LanguageModelSession.GenerationError`. Both are mapped so logs keep a reason.
    @available(iOS 26.0, *)
    nonisolated private static func failureReason(_ error: Error) -> String {
        if #available(iOS 27.0, *) {
            if let error = error as? LanguageModelError {
                switch error {
                case .contextSizeExceeded: return "context_limit"
                case .rateLimited: return "rate_limited"
                case .guardrailViolation: return "guardrail"
                case .refusal: return "refusal"
                case .unsupportedLanguageOrLocale: return "unsupported_language"
                case .unsupportedGenerationGuide: return "unsupported_schema"
                case .timeout: return "timeout"
                default: return "language_model_error"
                }
            }
            if let error = error as? SystemLanguageModel.Error {
                switch error {
                case .assetsUnavailable: return "assets_unavailable"
                @unknown default: return "system_model_error"
                }
            }
            if let error = error as? LanguageModelSession.Error {
                switch error {
                case .concurrentRequests: return "concurrent_request"
                default: return "session_error"
                }
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return "context_limit"
            case .assetsUnavailable: return "assets_unavailable"
            case .guardrailViolation: return "guardrail"
            case .unsupportedGuide: return "unsupported_schema"
            case .unsupportedLanguageOrLocale: return "unsupported_language"
            case .decodingFailure: return "decoding"
            case .rateLimited: return "rate_limited"
            case .concurrentRequests: return "concurrent_request"
            case .refusal: return "refusal"
            @unknown default: return "unknown_generation_error"
            }
        }
        return "unexpected_\(String(describing: type(of: error)))"
    }

    @available(iOS 26.0, *)
    nonisolated private static func correctionLocale(for sourceText: String) -> Locale? {
        if sourceText.range(of: #"[가-힣]"#, options: .regularExpression) != nil {
            return Locale(identifier: "ko_KR")
        }
        if sourceText.range(of: #"[ぁ-ゟ゠-ヿ]"#, options: .regularExpression) != nil {
            return Locale(identifier: "ja_JP")
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sourceText)
        switch recognizer.dominantLanguage {
        case .korean: return Locale(identifier: "ko_KR")
        case .english: return Locale(identifier: "en_US")
        case .japanese: return Locale(identifier: "ja_JP")
        default: return nil
        }
    }
    #endif

    nonisolated private static var log: Logger {
        Logger(subsystem: "vote.aib.bzogak", category: "LocalOCRCorrection")
    }
}
