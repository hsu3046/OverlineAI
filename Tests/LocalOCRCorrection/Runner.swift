import Foundation
import FoundationModels

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalizedQuotesForStorage: String {
        replacingOccurrences(of: "[“”„‟«»＂]", with: "\"", options: .regularExpression)
    }
}

@main
struct Runner {
    static func main() async {
        let samples = [
            String(repeating: "오늘은 책을 읽었습니다. 내일도 읽겠습니다.\n\n", count: 50),
            String(repeating: "今日は本を読みました。明日も読みます。", count: 100),
            String(repeating: "We read a book today. Tomorrow we will read again! ", count: 100),
            "  첫 문단입니다.\r\n\r\n  次の段落です。\n\tLast line.  ",
            String(repeating: "가", count: 700) + "。다음 문장은 그대로입니다.",
            String(repeating: "👨‍👩‍👧‍👦e\u{301}。", count: 100)
        ]
        for text in samples {
            let chunks = OCRCorrectionPlan.chunks(for: text)!
            precondition(chunks.joined() == text, "Source loss during chunking")
            for chunk in chunks where !chunk.trimmed.isEmpty {
                precondition(OCRCorrectionPlan.replacingBody(in: chunk, with: chunk.trimmed) == chunk)
            }
        }
        let longJapanese = OCRCorrectionPlan.chunks(for: samples[1])!
        precondition(longJapanese.count > 1)
        precondition(longJapanese.allSatisfy { $0.utf8.count <= 1_800 })
        precondition(OCRCorrectionPlan.chunks(for: String(repeating: "a", count: 24_001)) == nil)
        let original = "오늘은 도서관에서 좋은 책을 12권 읽었습니다."
        precondition(AutomaticOCRCorrectionValidator.validatedCorrection(originalText: original, candidateText: original.replacingOccurrences(of: "12", with: "13")) == nil)
        precondition(AutomaticOCRCorrectionValidator.validatedCorrection(originalText: original, candidateText: "책을 읽었다.") == nil)
        precondition(AutomaticOCRCorrectionValidator.validatedCorrection(originalText: original, candidateText: original) == nil)
        for (source, corrected) in [
            ("오늘은 도서관에서 좋은 책을 읽엇습니다.", "오늘은 도서관에서 좋은 책을 읽었습니다."),
            ("今日は図書館でとても面白い本を読みましだ。", "今日は図書館でとても面白い本を読みました。"),
            ("Today I read a very interesting boak in the library.", "Today I read a very interesting book in the library.")
        ] {
            precondition(AutomaticOCRCorrectionValidator.validatedCorrection(originalText: source, candidateText: corrected) == corrected)
        }
        for (source, expected) in [("짧은 글", 133), (String(repeating: "가", count: 600), 1_028), (String(repeating: "a", count: 24_000), 2_048)] {
            precondition(OCRCorrectionPlan.maximumResponseTokens(for: source) == expected)
        }
        print("Local OCR planning and preservation checks passed (ko/ja/en, Unicode, long input, numbers, unsafe edits).")
        if CommandLine.arguments.contains("--live") {
            exit(await LiveCorrectionCheck.run())
        }
    }
}

/// `run.sh --live`: sends synthetic OCR-like text through the production correction path on this
/// Mac's on-device model. Reports, rather than hides, an unavailable model; fails when no expected
/// correction is applied at all, which is how a model or API change would surface.
enum LiveCorrectionCheck {
    struct Sample { let language: String; let label: String; let source: String; let expectsFix: Bool }

    static let samples: [Sample] = [
        .init(language: "ko", label: "줄이음 띄어쓰기", source: "이 책은 하나의 단순한 믿음에서 출발한다. 자동화는 인간을 그'바쁘게 만드는 것들'로부터 풀어주어, 인간이 더 의미 있고 중요한 일에 다시 집중하도록 돕는다는 것이다.", expectsFix: true),
        .init(language: "ko", label: "오인식", source: "그렇게 비워진 자리에서 인간은 비로소 질문을 던지고, 의미를 부여하고, 타인의 마음을 헤아리고, 아직 가보지 않은 길을 상상하는, 인간만이 할 수 잇는 일로 돌아간다고 생각한다.", expectsFix: true),
        .init(language: "ko", label: "띄어쓰기 잡음", source: "일찍이 요한 하위징아는 인간을 '놀이하는 인간', 곧 호모 루덴스라 부르며 문화가 놀이 에서 태어났다고 보았다. 먹고사는 일에 쫓기지 않을 때 인간은 놀고, 그놀이 속에서 무언가를 지어낸다.", expectsFix: true),
        .init(language: "ko", label: "폭력 묘사", source: "그는 칼을 들어 사내의 목을 찔 렀다. 피가 바닥에 흥건 하게 고였고, 사내는 더이상 움직이지 않 았다.", expectsFix: true),
        .init(language: "ko", label: "깨끗한 원문", source: "물론 이 여정이 장밋빛이기만 한 것은 아니다. 자동화의 이익은 고르게 나뉘지 않고, 알고리즘은 인간의 편견을 그대로 베껴 쓰기도 한다.", expectsFix: false),
        .init(language: "ja", label: "空白混入", source: "人は誰でも自分だけの部 屋が必要だと彼女は言っ た。しかしその部屋は単なる空間ではな く、考える時間だった。", expectsFix: true),
        .init(language: "ja", label: "会話", source: "「どうして本を読むのですか」と彼は尋ね た。「何を得たいのですか」。私は少し考えてから答え た。", expectsFix: true),
        .init(language: "ja", label: "誤認識", source: "私たちは記憶が過去をそのまま保存していると信じがちだ。しかし記憶は思い出すたびに少しずつ書き換えられる物語に近いのだろラか。", expectsFix: true),
        .init(language: "ja", label: "長音誤認", source: "彼はコ一ヒーを飲みながら、ノ一トに今日の出来事を書き留めた。窓の外では雨が静かに降っていた。", expectsFix: true),
        .init(language: "ja", label: "暴力", source: "彼は刀を振り上げ、男の首を斬りつけ た。血が床に広がり、男はもう動かなかっ た。", expectsFix: true),
        .init(language: "ja", label: "正しい原文", source: "道具を作り、その道具によってかえってより人間らしくなる存在。私は人類のこの姿を「ホモ・オートノマス」と呼びたい。", expectsFix: false),
        .init(language: "en", label: "spacing", source: "Every one needs a room of the ir own, she said. But the room was not merely a spa ce; it was time to think .", expectsFix: true),
        .init(language: "en", label: "misread", source: "Why do you read bo0ks? What do you hope to gain? Pause for a rnoment and consider it.", expectsFix: true),
        .init(language: "en", label: "clean", source: "The benefits of automation are not shared evenly, and algorithms sometimes copy human bias as it is.", expectsFix: false),
    ]

    static func run() async -> Int32 {
        let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
        if case .unavailable(let reason) = model.availability {
            print("LIVE UNAVAILABLE: on-device model \(reason). Nothing was measured; this is not a pass.")
            return 2
        }
        print("LIVE model variant: \(model.variant.displayName)")
        var applied: [String: Int] = [:]
        var expected: [String: Int] = [:]
        for sample in samples {
            let result = await LocalOCRCorrectionService.shared.correctedText(for: sample.source)
            if sample.expectsFix {
                expected[sample.language, default: 0] += 1
                if result != nil { applied[sample.language, default: 0] += 1 }
            }
            let verdict = result == nil ? "kept original" : "APPLIED"
            print("LIVE \(sample.language)/\(sample.label) expectsFix=\(sample.expectsFix): \(verdict)\(result.map { " → \($0)" } ?? "")")
        }
        let summary = expected.keys.sorted().map { "\($0) \(applied[$0, default: 0])/\(expected[$0]!)" }
        print("LIVE corrections applied where a fix was expected: \(summary.joined(separator: ", "))")
        if applied.values.reduce(0, +) == 0 {
            print("LIVE FAIL: no correction was applied at all.")
            return 1
        }
        return 0
    }
}
