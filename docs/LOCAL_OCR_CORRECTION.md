# Local OCR correction

## 2026-09-26

- Uses Apple Foundation Models on supported iOS 26+ devices; no PCC or external API.
- Instructions follow detected source language (Korean, Japanese, English), independently of app UI language.
- Previously the entire input was skipped above 1,800 UTF-8 bytes. Inputs up to 24,000 bytes are now processed as source-preserving slices at sentence/newline boundaries. Individual requests remain limited to 1,800 bytes. A sentence longer than this is preserved, not truncated.
- At most 16 eligible slices are requested per capture. Remaining slices stay unchanged. This bounds background model work.
- Each proposed slice passes the existing conservative validator (length, edit distance, numeric sequences, sentence boundaries). Unsafe, unchanged, unsupported and failed slices retain their original source. Boundary whitespace/newlines are restored from the source.
- Existing capture snapshot/content-revision guards still prevent delayed corrections from overwriting user edits.
- Logs distinguish model availability and generation failures without recording captured text.

## 2026-12-04: iOS 27 / AFM 3 fix

Symptom: local correction stopped applying after iOS 27.2, and the capture screen showed "Apple AI model is getting ready".

Root causes:
1. Apple pushed an on-device model asset update around 19:26 KST (`modelmanagerd`: `updateAvailable for com.apple.fm.language.instruct_3b.base`). While it downloads, `SystemLanguageModel.availability` reports `.unavailable(.modelNotReady)` — ~40 min on the iPhone, longer on the Mac. Nothing in the app is broken during that window.
2. After the model returned, corrections were still discarded. Output used a `@Generable` struct: `.permissiveContentTransformations` applies **only to String responses**, so Generable fell back to the default guardrail (book passages with violence threw "May contain unsafe content"), and on Japanese the field ran past its closing `」` until the token limit, which the validator rejected.

Changes:
- Correction now requests plain `String` output with `samplingMode: .greedy` (the iOS 27 replacement for the deprecated `sampling:`) and `maximumResponseTokens = min(2048, sourceBytes / 2 + 128)` so a runaway answer stops early.
- Failure logging maps the iOS 27 error types (`LanguageModelError`, `SystemLanguageModel.Error.assetsUnavailable`, `LanguageModelSession.Error.concurrentRequests`) and still the iOS 26 `GenerationError`.
- `AutomaticOCRCorrectionValidator.evaluate` returns the first failing check name; skips log `reason=<check>` (empty, unchanged, heading, length, empty_comparable, comparable_length, digits, edit_distance, sentence_boundaries). No captured or generated text is logged.
- Capture auto-tag `notReady` shows guidance ("text saved; tags can be made later in the editor") instead of an error.

Verification (iPhone 16 Pro Max, iOS 27.2.1, AFM 3 Core): Japanese and Korean captures logged `local_ocr_correction_applied` (4–6 s) and five on-device tags each. Deterministic suites passed. `bash Tests/LocalOCRCorrection/run.sh --live` runs 14 synthetic ko/ja/en samples through the real model; it exits 2 (not a pass) when the model is unavailable.

Reading device logs: `xcrun devicectl device process launch --console --terminate-existing --environment-variables '{"OS_ACTIVITY_DT_MODE":"YES"}' <bundle id>` with the device unlocked.

## Verification

`bash Tests/LocalOCRCorrection/run.sh` checks ko/ja/en correction validation, lossless splitting/reassembly, Unicode graphemes, long input, numbers and unsafe edits. These deterministic checks do not measure model accuracy.

Manual iPhone checks: capture short Korean and vertical Japanese passages; capture a passage above 1,800 bytes; compare names/numbers/paragraphs with the book; edit a saved capture while correction is pending and verify edits remain. Repeat with Apple Intelligence disabled to check original-text fallback.

Validation performed: deterministic OCR checks passed; all 9 LibraryContentRevision scenarios passed after restoring the missing test-only AppLocale fixture; physical-device Debug build passed. Real-model correction quality still requires Korean/Japanese book captures on the phone.
