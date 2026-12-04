# Apple AI: tags, short summaries and PCC preparation

## Scope (2026-09-26)

Settings → Apple AI → Tags and short summaries selects existing external AI, Apple on-device AI, or PCC. Existing selections default to external AI; installing an update does not alter consent or provider settings. OCR automatic correction remains independent. Other insights, custom questions, reading drafts and manual OCR correction retain their existing external-provider behavior.

- On-device requires iOS 26+, supported hardware, Apple Intelligence enabled, a ready model and supported output language.
- Capture auto-tags and editor tag regeneration use the selected route. Apple receives the excerpt and memo only; tags are structured, deduplicated and limited to five.
- The insight “Summary” preset uses Apple AI for a short summary of selected excerpt text. Additional questions are rejected with guidance to clear the question or explicitly select external AI.
- Local input limit: 4,000 UTF-8 bytes, including separators. Oversized input is rejected, never silently truncated. Cloud preparation uses 24,000 bytes.
- Apple failure never invokes an external paid API. Existing tag snapshot guards remain. Summary saving checks the library revision and the exact source texts again.
- Settings refresh availability on entry, selection changes, foreground entry and manual refresh. Errors and UI have Korean, Japanese and English translations.

## 2026-12-04: iOS 27 changes

- `AppleAITaskClient.mappedError` maps `SystemLanguageModel.Error` (iOS 27, e.g. assets missing or updating) to `AppleAIError.notReady`.
- During an Apple model asset update the model reports `modelNotReady` for tens of minutes. Capture auto-tagging now shows guidance (text saved, make tags later in the editor) instead of a red error.
- Tags keep the `@Generable` output; on the iPhone with AFM 3 Core they produced five tags for Japanese and Korean captures. Local correction switched to String output — see `docs/LOCAL_OCR_CORRECTION.md`.

## PCC rollout gate

PCC remains disabled in this build. `BZOGAKPCCEnabled` is absent and defaults to false; no entitlement or provisioning changes were made. No PCC API is instantiated before the gate passes. The future implementation uses `PrivateCloudComputeLanguageModel` on iOS 27+, checks availability/language/quota, reports approaching quota and handles quota/network/service errors without automatic fallback.

After Apple approval:
1. Assign `com.apple.developer.private-cloud-compute` to the app and regenerate provisioning/signing assets through Apple’s supported process.
2. Update the published privacy policy and overseas-transfer details for the actual Apple service terms and data flow before activation. Current in-app selection explains that tags send excerpts/memos and summaries send selected excerpts.
3. Enable `BZOGAKPCCEnabled` in the signed app’s Info.plist, then validate the entitlement, language support, offline failures and quota simulations on a real device/TestFlight.
4. Confirm that the user deliberately selects PCC. The existing external-AI consent switch controls only the existing third-party providers.

Official reference: https://developer.apple.com/documentation/FoundationModels/adding-server-side-intelligence-with-private-cloud-compute/

## Validation

- `bash Tests/AppleAI/run.sh`: production task router with a fake external client; validates PCC gate, no fallback after Apple failure, empty/oversized inputs, multibyte limits and tag normalization. No cloud requests.
- `bash Tests/AppleAI/run.sh --live`: optional synthetic ko/ja/en text through the local model only. This Mac reported modelNotReady for all three languages, so actual generation quality remains unverified.
- `bash Tests/LegacyCredentialCleanup/run.sh`: ensures legacy cleanup preserves current API keys and unrelated preferences.
- `python3 Tests/Localization/check.py`: translation coverage.

Manual iPhone checks: choose on-device mode in Settings; verify availability; capture a short Korean/Japanese excerpt and inspect auto-tags; regenerate tags while editing then change text to ensure stale results are rejected; select Summary with a short excerpt; select a large collection and confirm the input-size message; disable Apple Intelligence and confirm original content is retained without external calls. PCC should remain unavailable pending the rollout above.

2026-09-26 validation result: routing tests passed; all 3 credential-cleanup checks passed; 582 Korean catalog entries have Japanese/English translations; Debug physical-device build passed. The real-model quality check was skipped because the Mac model was not ready, rather than counted as a pass.
