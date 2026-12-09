import Foundation
import OSLog
import PhotosUI
import SwiftUI
import UIKit

private let captureMetricsLogger = Logger(subsystem: "vote.aib.bzogak", category: "CaptureMetrics")

/// Settings → Capture: offer highlighter/underline marks already on a photographed page (default on).
enum CaptureReaderMarkPreference {
    static let key = "capture.detectsReaderMarks"
}

struct CaptureView: View {
    @Environment(\.captureTutorial) private var tutorial
    let cameraScanner: CameraTextScanner
    let isActive: Bool

    @Environment(ReadingLibrary.self) private var library
    @Environment(LLMSettingsStore.self) private var llmSettings
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.selectAppTab) private var selectAppTab
    @State private var selectedLineIDs: Set<Int> = []
    @State private var selectedCameraLineIDs: Set<CameraRecognizedTextLine.ID> = []
    /// Separate highlights saved together from one photo, in drawing order; empty for a single selection.
    @State private var selectedCameraPassages: [Set<CameraRecognizedTextLine.ID>] = []
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var importedPhotoRevision = 0
    @State private var speechRecorder = SpeechMemoRecorder()
    @State private var memo = ""
    @State private var pageReferenceText = ""
    @State private var tagsText = ""
    @State private var composerTagsBaseline = ""
    @State private var memoBeforeSpeech = ""
    @State private var lastSaved: Highlight?
    @State private var amendTargetHighlightID: Highlight.ID?
    @State private var continuationAvailableHighlightID: Highlight.ID?
    @State private var continuationCaptureTargetID: Highlight.ID?
    @State private var continuationSeed: CaptureContinuationSeed?
    @State private var amendDebounceTask: Task<Void, Never>?
    @State private var captureMessage: CaptureMessage?
    @State private var isRecognizingText = false
    @State private var presentedSheet: CaptureSheet?
    @State private var captureScreenOpenedAt = Date()
    @State private var delayedCameraStartTask: Task<Void, Never>?
    @State private var delayedCameraStopTask: Task<Void, Never>?
    @State private var isHighlighterGestureActive = false
    @AppStorage("capture.lastExperienceMode") private var lastExperienceMode = CaptureExperienceMode.highlight.rawValue
    @State private var selectedTone: StickyTone = .yellow
    @State private var isPageReaderPresented = false
    @State private var pageReaderRequestedAt: TimeInterval?
    @State private var pendingTabAfterPageReaderDismiss: AppTab?

    var body: some View {
        ScrollView {
                VStack(spacing: 16) {
                    CaptureBookSelector(
                        library: library,
                        openAddBook: { presentedSheet = .addBook }
                    )

                    CaptureStage(
                        selectedLineIDs: $selectedLineIDs,
                        selectedCameraLineIDs: $selectedCameraLineIDs,
                        selectedCameraPassages: $selectedCameraPassages,
                        selectedPhotoItem: $selectedPhotoItem,
                        importedPhotoRevision: importedPhotoRevision,
                        cameraScanner: cameraScanner,
                        isRecognizingText: isRecognizingText,
                        selectedTone: selectedTone,
                        canContinueCapture: canContinueLastSavedHighlight,
                        onCommit: commitSelection,
                        onRestartCapture: startNewCameraCapture,
                        onContinueCapture: continueLastSavedHighlight,
                        onMiss: showCaptureGuidance,
                        openSettings: openAppSettings,
                        onHighlighterGestureActiveChanged: { isActive in
                            isHighlighterGestureActive = isActive
                        }
                    )

                    if continuationCaptureTargetID != nil {
                        ContinuationCaptureStrip(cancel: cancelContinuationCapture)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if let captureMessage {
                        CaptureStatusStrip(
                            message: captureMessage,
                            deleteAction: canDeleteLastSavedHighlight ? { deleteLastSavedHighlight() } : nil
                        )
                            .offset(y: captureMessage.isSaveConfirmation ? -8 : 0)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    CaptureMetadataBar(
                        pageReference: $pageReferenceText,
                        tagsText: $tagsText,
                        selectedTone: $selectedTone
                    )

                }
                .padding(16)
                .padding(.bottom, 92)
            }
            .scrollIndicators(.hidden)
            .coordinateSpace(name: "captureViewport")
            .scrollDismissesKeyboard(.interactively)
            .overlineBottomMenuCompaction()
            .task(id: selectedPhotoItem) {
                await recognizeSelectedPhoto()
            }
            .onAppear {
                captureScreenOpenedAt = .now
                captureMetricsLogger.info("capture_screen_opened")
                captureMetricsLogger.info(
                    "camera_handoff event=highlight_appeared active=\(isActive, privacy: .public) reader_presented=\(isPageReaderPresented, privacy: .public)"
                )
                prefillTagsFromSelectedBookIfNeeded()
                if isActive {
                    scheduleCameraStart()
                    presentRememberedExperienceIfNeeded()
                }
            }
            .onDisappear {
                captureMetricsLogger.info(
                    "camera_handoff event=highlight_disappeared active=\(isActive, privacy: .public) reader_presented=\(isPageReaderPresented, privacy: .public)"
                )
                applyAmendIfNeeded(clearAfterSave: true, showConfirmation: false)
                amendDebounceTask?.cancel()
                amendDebounceTask = nil
                delayedCameraStartTask?.cancel()
                delayedCameraStartTask = nil
                delayedCameraStopTask?.cancel()
                delayedCameraStopTask = nil
                isHighlighterGestureActive = false
                speechRecorder.cancel()
                if !isPageReaderPresented {
                    scheduleCameraStopAfterGrace()
                }
            }
            .onChange(of: isActive) { _, active in
                if active {
                    scheduleCameraStart()
                    presentRememberedExperienceIfNeeded()
                } else {
                    applyAmendIfNeeded(clearAfterSave: true, showConfirmation: false)
                    delayedCameraStartTask?.cancel()
                    delayedCameraStartTask = nil
                    isHighlighterGestureActive = false
                    speechRecorder.cancel()
                    scheduleCameraStopAfterGrace()
                }
            }
            .onChange(of: lastExperienceMode) { _, _ in
                if isActive { presentRememberedExperienceIfNeeded() }
            }
            .onChange(of: speechRecorder.transcript) { _, transcript in
                guard speechRecorder.isRecording else { return }
                memo = mergedSpeechMemo(base: memoBeforeSpeech, transcript: transcript)
            }
            .onChange(of: memo) { _, _ in
                scheduleAmendIfNeeded()
            }
            .onChange(of: pageReferenceText) { _, _ in
                scheduleAmendIfNeeded()
            }
            .onChange(of: tagsText) { _, _ in
                scheduleAmendIfNeeded()
            }
            .onChange(of: selectedTone) { _, _ in
                scheduleAmendIfNeeded()
            }
            .onChange(of: library.selectedBookID) { _, selectedBookID in
                if shouldFinalizeContinuation(afterSelecting: selectedBookID) {
                    applyAmendIfNeeded(clearAfterSave: true, showConfirmation: false)
                }
                prefillTagsFromSelectedBookIfNeeded()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if isActive {
                        scheduleCameraStart()
                    }
                } else {
                    applyAmendIfNeeded(clearAfterSave: true, showConfirmation: false)
                    delayedCameraStartTask?.cancel()
                    delayedCameraStartTask = nil
                    delayedCameraStopTask?.cancel()
                    delayedCameraStopTask = nil
                    cameraScanner.stop(clearRecognitionResults: false, owner: "highlight.scene_inactive")
                }
            }
            .sheet(item: $presentedSheet) { sheet in
                switch sheet {
                case .addBook:
                    AddBookSheet()
                        .presentationDetents([.medium])
                        .presentationDragIndicator(.visible)
                }
            }
            .fullScreenCover(isPresented: $isPageReaderPresented, onDismiss: pageReaderDidDismiss) {
                PageReaderView(
                    cameraScanner: cameraScanner,
                    requestedAt: pageReaderRequestedAt,
                    onCloseToTab: { tab in
                        pendingTabAfterPageReaderDismiss = tab
                    }
                )
            }
    }

    private var rememberedExperience: CaptureExperienceMode {
        CaptureExperienceMode(rawValue: lastExperienceMode) ?? .highlight
    }

    private func presentRememberedExperienceIfNeeded() {
        guard rememberedExperience == .reader else { return }

        Task { @MainActor in
            await Task.yield()
            guard isActive, rememberedExperience == .reader else { return }
            presentPageReader()
        }
    }

    private func presentPageReader() {
        guard !isPageReaderPresented else { return }
        delayedCameraStartTask?.cancel()
        delayedCameraStartTask = nil
        delayedCameraStopTask?.cancel()
        delayedCameraStopTask = nil
        pageReaderRequestedAt = ProcessInfo.processInfo.systemUptime
        captureMetricsLogger.info("page_reader_requested")
        captureMetricsLogger.info("camera_handoff from=highlight to=reader")
        cameraScanner.previewRouter.selectOwner("reader")
        isPageReaderPresented = true
    }

    private func pageReaderDidDismiss() {
        let destinationTab = pendingTabAfterPageReaderDismiss
        pendingTabAfterPageReaderDismiss = nil
        captureMetricsLogger.info(
            "camera_handoff from=reader to=highlight active=\(isActive, privacy: .public) scene=\(String(describing: scenePhase), privacy: .public)"
        )
        cameraScanner.previewRouter.selectOwner("highlight")
        lastExperienceMode = destinationTab == nil || destinationTab == .capture
            ? CaptureExperienceMode.highlight.rawValue
            : CaptureExperienceMode.reader.rawValue
        pageReaderRequestedAt = nil

        if let destinationTab, destinationTab != .capture {
            cameraScanner.stop(
                clearRecognitionResults: false,
                owner: "highlight.reader_dismissed_for_tab"
            )
            selectAppTab(destinationTab)
            return
        }

        if isActive, scenePhase == .active, !cameraScanner.session.isRunning {
            scheduleCameraStart()
        } else if !isActive || scenePhase != .active {
            cameraScanner.stop(
                clearRecognitionResults: false,
                owner: "highlight.reader_dismissed_inactive"
            )
        } else {
            captureMetricsLogger.info(
                "camera_handoff session_reused=\(cameraScanner.session.isRunning, privacy: .public)"
            )
        }

        if let destinationTab {
            selectAppTab(destinationTab)
        }
    }

    private func toggleVoiceMemo() {
        Task {
            if speechRecorder.isRecording {
                markSpeechMemoIfNeeded()
                speechRecorder.stopRecording()
                memoBeforeSpeech = ""
            } else {
                memoBeforeSpeech = memo
                await speechRecorder.startRecording()
            }
        }
    }

    private func mergedSpeechMemo(base: String, transcript: String) -> String {
        let trimmedTranscript = transcript.trimmed
        guard !trimmedTranscript.isEmpty else { return base }
        guard !base.trimmed.isEmpty else { return trimmedTranscript }
        return "\(base.trimmed)\n\(trimmedTranscript)"
    }

    private func markSpeechMemoIfNeeded() {
        guard !speechRecorder.transcript.trimmed.isEmpty else { return }
        MVPReadinessStore.markVerified(.speechMemo, detail: "온디바이스 STT 전사 저장")
    }

    private func openAppSettings() {
        guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(settingsURL)
    }

    private func scheduleCameraStart() {
        guard isActive, scenePhase == .active, !isPageReaderPresented else { return }
        delayedCameraStopTask?.cancel()
        delayedCameraStopTask = nil
        delayedCameraStartTask?.cancel()

        guard isHighlighterGestureActive else {
            delayedCameraStartTask = nil
            cameraScanner.start(owner: "highlight.schedule.immediate")
            return
        }

        delayedCameraStartTask = Task { @MainActor in
            while isHighlighterGestureActive {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
            }

            guard isActive, scenePhase == .active, !isPageReaderPresented else { return }
            cameraScanner.start(owner: "highlight.schedule.delayed")
            delayedCameraStartTask = nil
        }
    }

    private func scheduleCameraStopAfterGrace() {
        delayedCameraStopTask?.cancel()
        delayedCameraStopTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, !isActive else { return }

            cameraScanner.stop(clearRecognitionResults: false, owner: "highlight.grace_timeout")
            delayedCameraStopTask = nil
        }
    }

    private func commitSelection() {
        guard !isRecognizingText else { return }

        Task { @MainActor in
            await commitSelectionAsync()
        }
    }

    @MainActor
    private func commitSelectionAsync() async {
        let continuationTargetID = continuationCaptureTargetID
        applyAmendIfNeeded(clearAfterSave: continuationTargetID == nil, showConfirmation: false)
        // Passages only belong to this selection when they cover exactly its lines.
        let passages = Set(selectedCameraPassages.flatMap { $0 }) == selectedCameraLineIDs
            ? selectedCameraPassages
            : [selectedCameraLineIDs]
        selectedCameraPassages = []
        let liveText = cameraScanner.text(
            forPassages: passages,
            boundaryTrimming: continuationTargetID == nil ? .all : .trailing
        )
        let firstPageContinuationText = continuationTargetID == nil
            ? cameraScanner.text(forPassages: passages, boundaryTrimming: .leading)
            : ""
        let isLiveCapture = !liveText.isEmpty
        let selectedLineCount = isLiveCapture ? selectedCameraLineIDs.count : selectedLineIDs.count
        let averageConfidence = isLiveCapture ? cameraScanner.averageConfidence(for: selectedCameraLineIDs) : nil
        let frameBrightness = isLiveCapture ? cameraScanner.frameBrightness : nil
        let durationMilliseconds = captureElapsedMilliseconds()
        let text = liveText.isEmpty
            ? SampleData.pageLines
                .filter { selectedLineIDs.contains($0.id) }
                .map(\.text)
                .joined(separator: " ")
                .trimmed
            : liveText

        guard !text.isEmpty else {
            showCaptureGuidance()
            return
        }

        let source = cameraScanner.isImportedPhoto ? "photo" : (isLiveCapture ? "camera" : "mock")
        let pathStepCount = capturePathStepCount(for: source)
        let detectedLanguage = CaptureLanguage.detect(from: text)
        if isLiveCapture {
            MVPReadinessStore.markVerified(
                .capturePath,
                detail: "\(pathStepCount)단계 · \(selectedLineCount)줄 · \(captureQualitySummary(confidence: averageConfidence, brightness: frameBrightness))"
            )
        }
        if isLiveCapture && durationMilliseconds <= 10_000 {
            MVPReadinessStore.markVerified(
                .captureSpeed,
                detail: "\(captureDurationLabel(milliseconds: durationMilliseconds)) · \(selectedLineCount)줄"
            )
        }
        let inferredPageReference = isLiveCapture ? cameraScanner.inferredPageReference() : nil
        if isLiveCapture, cameraScanner.detectedPage != nil {
            MVPReadinessStore.markVerified(
                .pageBoundary,
                detail: "페이지 경계 감지 상태에서 \(selectedLineCount)줄 저장"
            )
        }
        if isLiveCapture, cameraScanner.isLowLight {
            MVPReadinessStore.markVerified(
                .lowLight,
                detail: "\(captureQualitySummary(confidence: averageConfidence, brightness: frameBrightness))"
            )
        }

        let refinedText: String
        if isLiveCapture {
            refinedText = text
        } else {
            isRecognizingText = true
            captureMessage = .processing
            refinedText = await refinedOCRText(
                for: OCRTextRefinementRequest(
                    selectedText: text,
                    pageText: text,
                    selectedLines: [],
                    pageLines: [],
                    language: detectedLanguage,
                    selectedLineCount: selectedLineCount,
                    allowsBoundaryTrimming: false
                )
            )
            isRecognizingText = false
        }

        var savedHighlightID: Highlight.ID?
        var savedPageReference: String?
        if let continuationTargetID {
            guard
                let continuationSeed,
                continuationSeed.highlightID == continuationTargetID
            else {
                continuationCaptureTargetID = nil
                continuationAvailableHighlightID = nil
                self.continuationSeed = nil
                captureMessage = .error(String(localized: LocalizedStringResource("이어 붙일 첫 번째 글조각 정보를 찾지 못했어요.", locale: AppLocale.uiLocale)))
                return
            }
            guard let highlight = library.applyCaptureContinuation(
                firstPageText: continuationSeed.firstPageText,
                secondPageText: refinedText,
                to: continuationTargetID,
                expectedOriginalText: continuationSeed.persistedText
            ) else {
                continuationCaptureTargetID = nil
                continuationAvailableHighlightID = nil
                self.continuationSeed = nil
                captureMessage = .error(String(localized: LocalizedStringResource("이어 붙일 글조각을 찾지 못했어요.", locale: AppLocale.uiLocale)))
                return
            }

            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                lastSaved = highlight
                amendTargetHighlightID = highlight.id
                continuationCaptureTargetID = nil
                continuationAvailableHighlightID = nil
                self.continuationSeed = nil
                savedHighlightID = highlight.id
                savedPageReference = highlight.pageReference
                let updatedTagsText = highlight.tags.joined(separator: " ")
                tagsText = updatedTagsText
                composerTagsBaseline = updatedTagsText
                selectedLineIDs.removeAll()
                selectedCameraLineIDs.removeAll()
                captureMessage = .continued
            }
            captureMetricsLogger.info(
                "capture_continuation_saved page_count=2 line_count=\(selectedLineCount, privacy: .public)"
            )
        } else {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                let highlight = library.addCapturedHighlight(
                    text: refinedText,
                    memo: memo,
                    language: CaptureLanguage.detect(from: refinedText),
                    pageReference: liveText.isEmpty ? "p.42" : (inferredPageReference ?? ""),
                    explicitPageReference: pageReferenceText,
                    tagsText: tagsText,
                    stickyTone: selectedTone
                )
                lastSaved = highlight
                amendTargetHighlightID = highlight.id
                if isLiveCapture, !firstPageContinuationText.trimmed.isEmpty {
                    continuationAvailableHighlightID = highlight.id
                    continuationSeed = CaptureContinuationSeed(
                        highlightID: highlight.id,
                        persistedText: highlight.text,
                        firstPageText: firstPageContinuationText
                    )
                } else {
                    continuationAvailableHighlightID = nil
                    continuationSeed = nil
                }
                savedHighlightID = highlight.id
                savedPageReference = highlight.pageReference
                composerTagsBaseline = tagsText
                prefillPageReferenceIfNeeded(from: highlight.pageReference)
                selectedLineIDs.removeAll()
                selectedCameraLineIDs.removeAll()
                captureMessage = .saved(
                    lineCount: selectedLineCount,
                    confidence: averageConfidence,
                    durationMilliseconds: durationMilliseconds
                )
            }
        }
        if let savedHighlightID {
            tutorial?.advance(from: .selection, to: .saved)
            scheduleAutomaticOCRCorrection(for: savedHighlightID)
        }
        cameraScanner.stopSwipeRecognition()
        logCaptureSaved(
            source: source,
            lineCount: selectedLineCount,
            confidence: averageConfidence,
            brightness: frameBrightness,
            hasMemo: !memo.trimmed.isEmpty,
            durationMilliseconds: durationMilliseconds,
            pathStepCount: pathStepCount,
            pageReference: savedPageReference
        )
        resetCaptureTimer()
    }

    private func saveComposer() {
        if amendTargetHighlightID != nil {
            applyAmendIfNeeded(clearAfterSave: true, showConfirmation: true)
        } else {
            saveQuickThought()
        }
    }

    private func startNewCameraCapture() {
        applyAmendIfNeeded(clearAfterSave: true, showConfirmation: false)

        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            selectedLineIDs.removeAll()
            selectedCameraLineIDs.removeAll()
            captureMessage = nil
        }

        cameraScanner.clearSelectedLineCache()
        cameraScanner.clearFrozenFrame()
        cameraScanner.stopSwipeRecognition(clearResults: true)
        cameraScanner.start(owner: "highlight.new_capture")
        resetCaptureTimer()
    }

    private var canContinueLastSavedHighlight: Bool {
        guard
            let continuationAvailableHighlightID,
            continuationSeed?.highlightID == continuationAvailableHighlightID,
            amendTargetHighlightID == continuationAvailableHighlightID,
            lastSaved?.id == continuationAvailableHighlightID,
            library.highlight(with: continuationAvailableHighlightID) != nil,
            library.bookID(containing: continuationAvailableHighlightID) == library.selectedBookID
        else {
            return false
        }
        return true
    }

    private func shouldFinalizeContinuation(afterSelecting selectedBookID: ReadingBook.ID?) -> Bool {
        guard let targetID = continuationCaptureTargetID ?? continuationAvailableHighlightID else {
            return false
        }
        return library.bookID(containing: targetID) != selectedBookID
    }

    private func continueLastSavedHighlight() {
        guard
            canContinueLastSavedHighlight,
            let targetID = continuationAvailableHighlightID,
            let continuationSeed,
            continuationSeed.highlightID == targetID
        else {
            return
        }
        applyAmendIfNeeded(clearAfterSave: false, showConfirmation: false)

        if let currentHighlight = library.highlight(with: targetID) {
            self.continuationSeed = CaptureContinuationSeed(
                highlightID: continuationSeed.highlightID,
                persistedText: currentHighlight.text,
                firstPageText: continuationSeed.firstPageText
            )
        }

        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            continuationAvailableHighlightID = nil
            continuationCaptureTargetID = targetID
            selectedLineIDs.removeAll()
            selectedCameraLineIDs.removeAll()
            captureMessage = nil
        }

        cameraScanner.clearSelectedLineCache()
        cameraScanner.clearFrozenFrame()
        cameraScanner.stopSwipeRecognition(clearResults: true)
        cameraScanner.start(owner: "highlight.continuation")
        resetCaptureTimer()
    }

    private func cancelContinuationCapture() {
        applyAmendIfNeeded(clearAfterSave: true, showConfirmation: false)
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            captureMessage = .guidance(String(localized: LocalizedStringResource("첫 번째 글조각은 그대로 저장되어 있어요.", locale: AppLocale.uiLocale)))
        }
        resetCaptureTimer()
    }

    private func saveQuickThought() {
        guard !memo.trimmed.isEmpty else { return }

        var savedHighlightID: Highlight.ID?
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            let highlight = library.addQuickThought(
                memo,
                pageReference: pageReferenceText,
                tagsText: tagsText,
                stickyTone: selectedTone
            )
            lastSaved = highlight
            savedHighlightID = highlight.id
            composerTagsBaseline = tagsText
            clearComposerInputs()
            captureMessage = .saved(
                lineCount: 1,
                confidence: nil,
                durationMilliseconds: nil
            )
        }
        if let savedHighlightID {
            scheduleAutomaticTagGeneration(for: savedHighlightID)
        }
    }

    private var canDeleteLastSavedHighlight: Bool {
        guard captureMessage?.allowsLastSavedDeletion == true else { return false }
        return amendTargetHighlightID != nil || lastSaved != nil
    }

    private func deleteLastSavedHighlight() {
        amendDebounceTask?.cancel()
        amendDebounceTask = nil

        let targetID = amendTargetHighlightID ?? lastSaved?.id
        guard let targetID else { return }

        library.deleteHighlight(targetID)
        amendTargetHighlightID = nil
        continuationAvailableHighlightID = nil
        continuationCaptureTargetID = nil
        continuationSeed = nil
        lastSaved = nil

        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            captureMessage = .guidance("글조각 삭제됨")
        }
    }

    private func scheduleAmendIfNeeded() {
        guard amendTargetHighlightID != nil else { return }

        amendDebounceTask?.cancel()
        amendDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 360_000_000)
            guard !Task.isCancelled else { return }
            applyAmendIfNeeded(clearAfterSave: false, showConfirmation: false)
        }
    }

    private func applyAmendIfNeeded(clearAfterSave: Bool, showConfirmation: Bool) {
        amendDebounceTask?.cancel()
        amendDebounceTask = nil

        guard
            let amendTargetHighlightID,
            let highlight = library.highlight(with: amendTargetHighlightID)
        else {
            self.amendTargetHighlightID = nil
            if clearAfterSave {
                continuationAvailableHighlightID = nil
                continuationCaptureTargetID = nil
                continuationSeed = nil
            }
            return
        }

        let pageReference = amendedPageReference(existing: highlight.pageReference)
        let tagsTextForUpdate = composerTagsUnchangedFromBaseline
            ? highlight.tags.joined(separator: " ")
            : tagsText
        library.updateHighlight(
            amendTargetHighlightID,
            text: highlight.text,
            memo: memo,
            pageReference: pageReference,
            tagsText: tagsTextForUpdate,
            bookID: library.bookID(containing: amendTargetHighlightID),
            stickyTone: selectedTone,
            isReviewed: highlight.reviewedAt != nil
        )

        if let updatedHighlight = library.highlight(with: amendTargetHighlightID) {
            lastSaved = updatedHighlight
        }

        if clearAfterSave {
            self.amendTargetHighlightID = nil
            continuationAvailableHighlightID = nil
            continuationCaptureTargetID = nil
            continuationSeed = nil
            clearComposerInputs()
            if showConfirmation {
                captureMessage = .memoSaved
            }
            composerTagsBaseline = tagsText
        }
    }

    private func amendedPageReference(existing pageReference: String) -> String {
        let pageNumber = filteredPageNumber(pageReferenceText)
        guard !pageNumber.isEmpty else { return pageReference }
        return "p.\(pageNumber)"
    }

    @MainActor
    private func recognizeSelectedPhoto() async {
        guard let selectedPhotoItem else { return }
        isRecognizingText = true
        defer {
            isRecognizingText = false
            // Clearing the completed selection lets PhotosPicker retry the same image.
            if self.selectedPhotoItem == selectedPhotoItem { self.selectedPhotoItem = nil }
        }

        do {
            guard
                let data = try await selectedPhotoItem.loadTransferable(type: Data.self),
                let image = UIImage(data: data)
            else { throw OCRTextRecognizerError.invalidImage }
            try Task.checkCancellation()
            guard isActive, !isPageReaderPresented else { return }
            applyAmendIfNeeded(clearAfterSave: true, showConfirmation: false)
            cameraScanner.prepareImportedPhoto(image)
            selectedLineIDs.removeAll()
            selectedCameraLineIDs.removeAll()
            captureMessage = nil
            importedPhotoRevision += 1
            resetCaptureTimer()
        } catch is CancellationError {
            return
        } catch {
            captureMessage = .error(error.localizedDescription)
        }
    }

    private func refinedOCRText(for request: OCRTextRefinementRequest) async -> String {
        await Task.detached(priority: .utility) {
            await OCRTextRefiner().refinedText(for: request)
        }
        .value
    }

    private func clearComposerInputs() {
        memo.removeAll()
        pageReferenceText.removeAll()
        tagsText = defaultTagsTextForSelectedBook()
        composerTagsBaseline = tagsText
    }

    private func prefillTagsFromSelectedBookIfNeeded() {
        guard tagsText.trimmed.isEmpty else { return }
        tagsText = defaultTagsTextForSelectedBook()
        composerTagsBaseline = tagsText
    }

    private func defaultTagsTextForSelectedBook() -> String {
        library.suggestedTagsForSelectedBook().joined(separator: " ")
    }

    private func scheduleAutomaticOCRCorrection(for highlightID: Highlight.ID) {
        guard
            let highlight = library.highlight(with: highlightID),
            let bookID = library.bookID(containing: highlightID)
        else {
            captureMetricsLogger.info("local_ocr_correction_skipped reason=missing_highlight")
            return
        }

        let originalHighlight = highlight
        let contentRevision = library.contentRevision
        let originalText = originalHighlight.text
        captureMetricsLogger.info("local_ocr_correction_requested language=\(originalHighlight.language.rawValue, privacy: .public)")

        Task { @MainActor in
            let correctedText = await LocalOCRCorrectionService.shared.correctedText(for: originalText)
            guard !Task.isCancelled, library.contentRevision == contentRevision else { return }
            // Tag generation uses the latest record even when correction cannot be applied.
            defer { scheduleAutomaticTagGeneration(for: highlightID) }
            guard
                library.bookID(containing: highlightID) == bookID,
                library.highlight(with: highlightID)?.text == originalText
            else {
                captureMetricsLogger.info("local_ocr_correction_skipped reason=highlight_changed")
                return
            }

            guard continuationCaptureTargetID != highlightID else {
                captureMetricsLogger.info("local_ocr_correction_skipped reason=continuation_active")
                return
            }

            if let correctedText {
                guard canRebaseContinuationSeed(for: highlightID, originalText: originalText) else {
                    captureMetricsLogger.info("local_ocr_correction_skipped reason=continuation_rebase_failed")
                    return
                }
                guard let updatedHighlight = library.applyAutomaticOCRCorrection(
                    correctedText,
                    to: highlightID,
                    expectedHighlight: originalHighlight
                ) else {
                    captureMetricsLogger.info("local_ocr_correction_skipped reason=highlight_changed")
                    return
                }

                if lastSaved?.id == highlightID {
                    lastSaved = updatedHighlight
                }
                updateContinuationSeed(
                    for: highlightID,
                    originalText: originalText,
                    correctedText: correctedText
                )
                captureMetricsLogger.info("local_ocr_correction_applied")
            }

        }
    }

    private func canRebaseContinuationSeed(
        for highlightID: Highlight.ID,
        originalText: String
    ) -> Bool {
        guard continuationAvailableHighlightID == highlightID else { return true }
        guard let seed = continuationSeed, seed.highlightID == highlightID else { return false }

        let normalizedOriginal = originalText.normalizedQuotesForStorage.trimmed
        let normalizedFirstPage = seed.firstPageText.normalizedQuotesForStorage.trimmed
        return normalizedFirstPage.hasPrefix(normalizedOriginal)
    }

    private func updateContinuationSeed(
        for highlightID: Highlight.ID,
        originalText: String,
        correctedText: String
    ) {
        guard
            continuationAvailableHighlightID == highlightID,
            let seed = continuationSeed,
            seed.highlightID == highlightID
        else {
            return
        }

        let normalizedOriginal = originalText.normalizedQuotesForStorage.trimmed
        let normalizedFirstPage = seed.firstPageText.normalizedQuotesForStorage.trimmed
        let normalizedCorrection = correctedText.normalizedQuotesForStorage.trimmed

        guard normalizedFirstPage.hasPrefix(normalizedOriginal) else { return }
        let suffix = normalizedFirstPage.dropFirst(normalizedOriginal.count)
        let correctedFirstPage = "\(normalizedCorrection)\(suffix)"

        continuationSeed = CaptureContinuationSeed(
            highlightID: highlightID,
            persistedText: normalizedCorrection,
            firstPageText: correctedFirstPage
        )
    }

    private func scheduleAutomaticTagGeneration(for highlightID: Highlight.ID, mayRetry: Bool = true) {
        guard let configuration = llmSettings.tagConfiguration else {
            captureMetricsLogger.info("auto_tags_skipped reason=no_provider")
            return
        }

        guard
            let highlight = library.highlight(with: highlightID),
            let bookID = library.bookID(containing: highlightID),
            let book = library.book(with: bookID)
        else {
            captureMetricsLogger.info("auto_tags_skipped reason=missing_highlight")
            return
        }

        let originalText = highlight.text
        let originalMemo = highlight.memo
        let originalTags = highlight.tags
        let contentRevision = library.contentRevision

        let request = AITagRequest(
            configuration: configuration,
            bookTitle: book.title,
            bookAuthor: book.author,
            bookSummary: book.summary,
            text: highlight.text,
            memo: highlight.memo,
            existingTags: highlight.tags,
            mode: .automaticAppend
        )

        captureMetricsLogger.info(
            "auto_tags_requested provider=\(configuration.providerID, privacy: .public) model=\(configuration.modelID, privacy: .public)"
        )

        Task { @MainActor in
            do {
                let generatedTags = try await AppleAITaskClient.generateTags(request)
                guard library.contentRevision == contentRevision else { return }
                llmSettings.handleRequestSuccess(configuration: configuration)
                guard !generatedTags.isEmpty else {
                    captureMetricsLogger.info("auto_tags_empty provider=\(configuration.providerID, privacy: .public)")
                    throw LLMInsightError.emptyResponse
                }

                guard
                    let currentHighlight = library.highlight(with: highlightID),
                    library.bookID(containing: highlightID) == bookID
                else {
                    captureMetricsLogger.info("auto_tags_skipped reason=missing_before_apply")
                    return
                }

                guard
                    currentHighlight.text == originalText,
                    currentHighlight.memo == originalMemo,
                    currentHighlight.tags == originalTags
                else {
                    captureMetricsLogger.info("auto_tags_skipped reason=highlight_changed")
                    if mayRetry {
                        scheduleAutomaticTagGeneration(for: highlightID, mayRetry: false)
                    }
                    return
                }

                guard library.appendTags(generatedTags, to: highlightID) else {
                    captureMetricsLogger.info("auto_tags_skipped reason=no_new_tags")
                    return
                }

                if lastSaved?.id == highlightID, let updatedHighlight = library.highlight(with: highlightID) {
                    lastSaved = updatedHighlight
                }
                if
                    amendTargetHighlightID == highlightID,
                    composerTagsUnchangedFromBaseline,
                    let updatedHighlight = library.highlight(with: highlightID)
                {
                    let updatedTagsText = updatedHighlight.tags.joined(separator: " ")
                    composerTagsBaseline = updatedTagsText
                    tagsText = updatedTagsText
                }
                if continuationCaptureTargetID != highlightID {
                    captureMessage = .tagsSuggested
                }
                captureMetricsLogger.info(
                    "auto_tags_applied provider=\(configuration.providerID, privacy: .public) count=\(generatedTags.count, privacy: .public)"
                )
            } catch {
                guard !Task.isCancelled, !(error is CancellationError),
                      library.contentRevision == contentRevision else { return }
                llmSettings.handleRequestError(error, configuration: configuration)
                captureMetricsLogger.error(
                    "auto_tags_failed provider=\(configuration.providerID, privacy: .public) error=\(String(describing: type(of: error)), privacy: .public)"
                )
                let isTransient: Bool
                if let error = error as? LLMInsightError {
                    switch error {
                    case .timedOut, .networkUnavailable: isTransient = true
                    case .requestFailed(let statusCode, _):
                        isTransient = statusCode == 429 || (500...599).contains(statusCode)
                    default: isTransient = false
                    }
                } else {
                    isTransient = error is URLError
                }
                if mayRetry && isTransient {
                    if amendTargetHighlightID == highlightID {
                        captureMessage = .guidance(String(localized: LocalizedStringResource("글은 저장됐어요. 태그 생성을 다시 시도하는 중", locale: AppLocale.uiLocale)))
                    }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    guard library.contentRevision == contentRevision else { return }
                    scheduleAutomaticTagGeneration(for: highlightID, mayRetry: false)
                } else if amendTargetHighlightID == highlightID {
                    if case AppleAIError.notReady = error {
                        // Apple downloads or updates the model in the background (it took ~30 min on
                        // 2026-12-04). That is not a failure of this capture, so guide instead of alarming.
                        captureMessage = .guidance(String(localized: LocalizedStringResource("글은 저장됐어요. Apple AI 모델을 준비 중이라 태그는 나중에 편집 화면에서 만들 수 있어요.", locale: AppLocale.uiLocale)))
                    } else if error is AppleAIError {
                        captureMessage = .error(error.localizedDescription)
                    } else {
                        captureMessage = .error(String(localized: LocalizedStringResource("글은 저장됐지만 AI 태그를 만들지 못했어요. 네트워크와 API 설정을 확인해 주세요.", locale: AppLocale.uiLocale)))
                    }
                }
            }
        }
    }

    private var composerTagsUnchangedFromBaseline: Bool {
        tagsText.trimmed == composerTagsBaseline.trimmed
    }

    private func prefillPageReferenceIfNeeded(from pageReference: String) {
        guard
            pageReferenceText.trimmed.isEmpty,
            let pageNumber = pageNumberInput(from: pageReference)
        else {
            return
        }

        pageReferenceText = pageNumber
    }

    private func captureElapsedMilliseconds() -> Int {
        Int((Date().timeIntervalSince(captureScreenOpenedAt) * 1000).rounded())
    }

    private func resetCaptureTimer() {
        captureScreenOpenedAt = .now
    }

    private func captureDurationLabel(milliseconds: Int) -> String {
        let seconds = Double(milliseconds) / 1000
        return "\(seconds.formatted(.number.precision(.fractionLength(1))))초"
    }

    private func captureQualitySummary(confidence: Float?, brightness: Float?) -> String {
        let confidenceText = confidence.map { "신뢰도 \(Int(($0 * 100).rounded()))%" } ?? "신뢰도 -"
        let brightnessText = brightness.map { "밝기 \(Int(($0 * 100).rounded()))%" } ?? "밝기 -"
        return "\(confidenceText) · \(brightnessText)"
    }

    private func capturePathStepCount(for source: String) -> Int {
        switch source {
        case "camera", "mock":
            return 2
        case "photo":
            return 3
        default:
            return 3
        }
    }

    private func logCaptureSaved(
        source: String,
        lineCount: Int,
        confidence: Float?,
        brightness: Float?,
        hasMemo: Bool,
        durationMilliseconds: Int,
        pathStepCount: Int,
        pageReference: String? = nil
    ) {
        let confidencePercent = confidence.map { Int(($0 * 100).rounded()) } ?? -1
        let brightnessPercent = brightness.map { Int(($0 * 100).rounded()) } ?? -1
        let loggedPageReference = pageReference?.trimmed.isEmpty == false ? pageReference?.trimmed ?? "-" : "-"

        captureMetricsLogger.info(
            "capture_saved source=\(source, privacy: .public) duration_ms=\(durationMilliseconds, privacy: .public) path_steps=\(pathStepCount, privacy: .public) line_count=\(lineCount, privacy: .public) confidence_percent=\(confidencePercent, privacy: .public) brightness_percent=\(brightnessPercent, privacy: .public) has_memo=\(hasMemo, privacy: .public) page_reference=\(loggedPageReference, privacy: .public)"
        )

        CapturePerformanceStore.add(
            CapturePerformanceRecord(
                source: source,
                durationMilliseconds: durationMilliseconds,
                lineCount: lineCount,
                confidencePercent: confidence.map { Int(($0 * 100).rounded()) },
                brightnessPercent: brightness.map { Int(($0 * 100).rounded()) },
                hasMemo: hasMemo,
                pathStepCount: pathStepCount
            )
        )
    }

    private func showCaptureGuidance() {
        let message: String

        if let error = cameraScanner.recognitionErrorMessage {
            message = error
        } else if cameraScanner.isAnalyzingText {
            message = String(localized: LocalizedStringResource("글자를 인식하고 있어요. 잠시 기다려 주세요.", locale: AppLocale.uiLocale))
        } else if cameraScanner.canUseLiveCamera || cameraScanner.frozenFrameImage != nil {
            if cameraScanner.lines.isEmpty {
                if #unavailable(iOS 26.0) {
                    message = String(localized: LocalizedStringResource("글자를 찾지 못했어요. 일본어 세로쓰기 인식은 iOS 26 이상에서 지원해요.", locale: AppLocale.uiLocale))
                } else if cameraScanner.isLowLight {
                    message = String(localized: LocalizedStringResource("조명이 어두워요. 플래시를 켜거나 페이지를 더 밝게 비춰 주세요.", locale: AppLocale.uiLocale))
                } else {
                    message = String(localized: LocalizedStringResource("글자를 찾지 못했어요. 본문이 선명하게 보이도록 페이지를 가까이에서 다시 촬영해 주세요.", locale: AppLocale.uiLocale))
                }
            } else {
                message = String(localized: LocalizedStringResource("인식된 글줄을 따라 긋거나 네모로 영역을 선택해 주세요.", locale: AppLocale.uiLocale))
            }
        } else {
            message = String(localized: LocalizedStringResource("저장할 문장 위를 좌우로 그어 주세요.", locale: AppLocale.uiLocale))
        }

        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            captureMessage = .guidance(message)
        }
    }
}

private enum CaptureSheet: Identifiable {
    case addBook

    var id: String {
        switch self {
        case .addBook: "addBook"
        }
    }
}

private struct CaptureContinuationSeed {
    let highlightID: Highlight.ID
    let persistedText: String
    let firstPageText: String
}

private enum CaptureViewMetrics {
    static let memoKeyboardComfortSpacing: CGFloat = 220
}

private struct CaptureBookSelector: View {
    @Environment(\.captureTutorial) private var tutorial
    let library: ReadingLibrary
    let openAddBook: () -> Void
    @State private var isSelectionSheetPresented = false

    var body: some View {
        OverlineBookSelectorButton(
            title: library.selectedBook?.title ?? "Inbox",
            height: 52,
            cornerRadius: 26,
            highlightsChevron: tutorial?.step == .chooseBook
        ) {
            isSelectionSheetPresented = true
        }
        .accessibilityLabel("저장할 책 선택")
        .sheet(isPresented: $isSelectionSheetPresented) {
            OverlineBookPickerSheet(
                title: String(localized: LocalizedStringResource("책 선택", locale: AppLocale.uiLocale)),
                books: library.books,
                selectedBookID: library.selectedBookID,
                addBook: openAddBook,
                onSelect: { bookID in
                    guard let bookID else { return }
                    library.selectBook(bookID)
                }
            )
            .presentationDetents([.height(selectionSheetHeight), .medium])
            .presentationDragIndicator(.visible)
            .presentationBackground(.thinMaterial)
        }
    }

    private var selectionSheetHeight: CGFloat {
        OverlineBookPickerMetrics.sheetHeight(bookCount: library.books.count, includesAddBook: true)
    }
}

private struct CaptureStage: View {
    @Environment(\.captureTutorial) private var tutorial
    @Binding var selectedLineIDs: Set<Int>
    @Binding var selectedCameraLineIDs: Set<CameraRecognizedTextLine.ID>
    @Binding var selectedCameraPassages: [Set<CameraRecognizedTextLine.ID>]
    @Binding var selectedPhotoItem: PhotosPickerItem?
    let importedPhotoRevision: Int
    let cameraScanner: CameraTextScanner
    let isRecognizingText: Bool
    let selectedTone: StickyTone
    let canContinueCapture: Bool
    let onCommit: () -> Void
    let onRestartCapture: () -> Void
    let onContinueCapture: () -> Void
    let onMiss: () -> Void
    let openSettings: () -> Void
    let onHighlighterGestureActiveChanged: (Bool) -> Void
    @State private var previousDragLocation: CGPoint?
    @State private var cameraGestureStartLocation: CGPoint?
    @State private var ignoresCurrentCameraDrag = false
    @State private var pendingCameraDragRects: [CGRect] = []
    @State private var activeHighlighterPoints: [CGPoint] = []
    @State private var confirmedCameraLines: [CameraRecognizedTextLine] = []
    /// Highlights drawn on a captured photo and not saved yet; the eraser takes them back newest first.
    @State private var draftHighlights: [CameraDraftHighlight] = []
    /// The page as read for the latest draft, for assembling and the page number when saving.
    @State private var draftPageLines: [CameraRecognizedTextLine] = []
    @State private var zoom = CaptureZoomTransform.identity
    @State private var isCaptureLocked = false
    @State private var pendingCameraCommit = false
    @State private var pendingCameraCommitTask: Task<Void, Never>?
    @State private var pendingCameraMissTask: Task<Void, Never>?
    @State private var delayedCameraRecognitionTask: Task<Void, Never>?
    @State private var pendingCameraGestures: [PendingCameraGesture] = []
    @State private var activeCameraStrokeID = 0
    @State private var pendingCameraStrokeID: Int?
    @State private var recognitionStartedStrokeID: Int?
    @State private var pendingCameraSelectionMode: CameraGestureSelectionMode?
    @State private var cameraRecognitionAttemptCount = 0
    @State private var cameraFeedbackPhase: CameraCaptureFeedbackPhase = .idle
    @State private var primaryCaptureMode: CameraPrimaryCaptureMode = .live
    @State private var isWholePageRecognitionPending = false
    @State private var primaryCaptureTimeoutTask: Task<Void, Never>?
    @AppStorage(CaptureReaderMarkPreference.key) private var detectsReaderMarks = true

    private var hasSelectableFrame: Bool {
        cameraScanner.isImportedPhoto || cameraScanner.canUseLiveCamera
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color(white: 0.11))

                if hasSelectableFrame {
                    CameraPreview(router: cameraScanner.previewRouter, owner: "highlight")
                        .overlay(Color.black.opacity(0.12))

                    ZStack {
                    if let frozenFrameImage = cameraScanner.frozenFrameImage {
                        Image(uiImage: frozenFrameImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .overlay(Color.black.opacity(0.12))
                            .transition(.opacity.animation(.easeOut(duration: 0.10)))
                            .allowsHitTesting(false)
                    }

                    if showsReaderMarkSuggestion, let suggestion = cameraScanner.readerMarkSuggestion {
                        ConfirmedCameraHighlightOverlay(
                            lines: suggestion.fragments,
                            tone: selectedTone,
                            isSuggestion: true
                        )
                    }

                    ConfirmedCameraHighlightOverlay(
                        lines: confirmedCameraLines,
                        tone: selectedTone
                    )

                    ConfirmedCameraHighlightOverlay(
                        lines: draftHighlights.flatMap(\.lines),
                        tone: selectedTone
                    )

                    ForEach(pendingCameraGestures) { gesture in
                        LiveHighlighterStrokeOverlay(
                            points: gesture.points,
                            tone: selectedTone
                        )
                    }

                    LiveHighlighterStrokeOverlay(
                        points: activeHighlighterPoints,
                        tone: selectedTone
                    )
                    }
                    // Strokes and highlights live in unzoomed stage coordinates and move with the photo.
                    .scaleEffect(zoom.scale)
                    .offset(zoom.offset)
                } else {
                    PaperPage()
                        .padding(.horizontal, 34)
                        .padding(.top, 58)
                        .padding(.bottom, 34)

                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(SampleData.pageLines) { line in
                            CapturedLine(
                                text: line.text,
                                weight: line.weight,
                                isSelected: selectedLineIDs.contains(line.id),
                                tone: selectedTone
                            )
                        }
                    }
                    .padding(.horizontal, 54)
                    .padding(.top, 82)
                    .padding(.bottom, 52)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                if !isCaptureLocked {
                    CaptureTouchSurface(
                        canZoom: primaryCaptureMode == .frozen && cameraScanner.frozenFrameImage != nil,
                        zoom: zoom,
                        onDrawChanged: { start, location in
                            handleDrawChanged(
                                start: zoom.contentPoint(fromScreen: start, in: proxy.size),
                                location: zoom.contentPoint(fromScreen: location, in: proxy.size),
                                in: proxy.size
                            )
                        },
                        onDrawEnded: {
                            handleDrawEnded(in: proxy.size)
                        },
                        onDrawCancelled: {
                            discardActiveStroke(in: proxy.size)
                        },
                        onZoomChanged: { zoom = $0 },
                        onZoomReset: {
                            withAnimation(.smooth(duration: 0.22)) { zoom = .identity }
                        }
                    )
                }

                if !isCaptureLocked {
                    CameraHUD(
                        scannerStatus: cameraScanner.status,
                        isRecognizingText: isRecognizingText || cameraScanner.isAnalyzingText,
                        isTorchOn: cameraScanner.isTorchOn,
                        isLowLight: cameraScanner.isLowLight,
                        frameBrightness: cameraScanner.frameBrightness,
                        canToggleTorch: cameraScanner.canToggleTorch,
                        toggleTorch: {
                            cameraScanner.toggleTorch()
                        },
                        openSettings: openSettings
                    )
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }

                if !isCaptureLocked {
                    CameraCaptureFeedbackPill(phase: cameraFeedbackPhase)
                        .padding(.bottom, 22)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            }
            .accessibilityLabel("글조각 서랍 캡처 미리보기")
            .onChange(of: cameraScanner.recognitionUpdateCount) { _, _ in
                if isWholePageRecognitionPending {
                    resolveWholePageSelection()
                    return
                }
                guard let recognitionStartedStrokeID,
                      recognitionStartedStrokeID == pendingCameraStrokeID else { return }
                resolvePendingCameraSelection(in: proxy.size)
            }
            .onChange(of: cameraScanner.isAnalyzingText) { _, isAnalyzing in
                if !isAnalyzing {
                    guard !isCaptureLocked else { return }
                    if pendingCameraCommitTask == nil {
                        if isWholePageRecognitionPending {
                            finishFailedWholePageRecognition()
                            return
                        }
                        // Cancellation while drawing must not discard the queued selection.
                        guard recognitionStartedStrokeID != nil else { return }
                        let shouldShowMiss = pendingCameraCommit &&
                            recognitionStartedStrokeID == pendingCameraStrokeID &&
                            selectedCameraLineIDs.isEmpty &&
                            hasPendingCameraGesturePoints
                        cancelPendingCameraMiss()
                        pendingCameraDragRects.removeAll()
                        activeHighlighterPoints.removeAll()
                        pendingCameraGestures.removeAll()
                        if primaryCaptureMode == .live {
                            cameraScanner.clearFrozenFrame()
                        }
                        pendingCameraCommit = false
                        pendingCameraStrokeID = nil
                        recognitionStartedStrokeID = nil
                        pendingCameraSelectionMode = nil
                        setCameraFeedbackPhase(.idle)
                        if shouldShowMiss {
                            onMiss()
                        }
                    }
                }
            }
            .onChange(of: cameraScanner.frozenFrameImage != nil) { _, hasFrozenFrame in
                if hasFrozenFrame {
                    tutorial?.advance(from: .capture, to: .selection)
                }
                guard primaryCaptureMode == .freezing, hasFrozenFrame else { return }
                primaryCaptureTimeoutTask?.cancel()
                primaryCaptureTimeoutTask = nil
                withAnimation(.smooth(duration: 0.20, extraBounce: 0.02)) {
                    primaryCaptureMode = .frozen
                }
                setCameraFeedbackPhase(.idle)
                startReaderMarkDetectionIfEnabled()
            }
            .onChange(of: primaryCaptureMode) { _, mode in
                if mode != .frozen { zoom = .identity }
            }
            .onChange(of: isCaptureLocked) { _, isLocked in
                // A saved page is shown whole; the zoom gestures are gone until the next capture.
                if isLocked { withAnimation(.smooth(duration: 0.24)) { zoom = .identity } }
            }
            .onChange(of: importedPhotoRevision) { _, _ in
                zoom = .identity
                tutorial?.advance(from: .capture, to: .selection)
                resetLockedCameraCapture()
                previousDragLocation = nil
                primaryCaptureMode = .frozen
                startReaderMarkDetectionIfEnabled()
            }
            .overlay(alignment: .top) {
                VStack {
                    CaptureTutorialTip(step: .capture)
                    if !cameraFeedbackPhase.isVisible && !cameraScanner.isAnalyzingText && !isRecognizingText {
                        CaptureTutorialTip(step: .selection)
                    }
                }
                .alignmentGuide(.top) { dimensions in
                    min(dimensions[.bottom] + 8, max(0, proxy.frame(in: .named("captureViewport")).minY - 8))
                }
            }
            .overlay(alignment: .top) {
                VStack {
                    CaptureTutorialTip(step: .chooseBook)
                    CaptureTutorialTip(step: .saved)
                }
                .padding(12)
            }
            .overlay {
                if tutorial?.step == .selection,
                   previousDragLocation == nil,
                   !cameraFeedbackPhase.isVisible,
                   !cameraScanner.isAnalyzingText,
                   !isRecognizingText {
                    TutorialUnderlineGesture()
                }
            }
            .overlay(alignment: .bottom) {
                Group {
                    Group {
                        if isCaptureLocked {
                            CompletedCameraCaptureActions(
                                canContinue: canContinueCapture,
                                canErase: canEraseCameraSelection,
                                startNew: restartLiveCameraCapture,
                                continueCapture: continueLiveCameraCapture,
                                erase: eraseCameraSelection
                            )
                        } else {
                            CameraPrimaryCaptureControls(
                                selectedPhotoItem: $selectedPhotoItem,
                                action: primaryCaptureAction,
                                canCapture: cameraScanner.canUseLiveCamera,
                                isBusy: isPrimaryCaptureBusy,
                                showsRetake: primaryCaptureMode != .live,
                                showsGuidance: !cameraFeedbackPhase.isVisible && !cameraScanner.isAnalyzingText && !isRecognizingText,
                                markedPassageCount: showsReaderMarkSuggestion ? cameraScanner.readerMarkSuggestion?.passageCount ?? 0 : 0,
                                canErase: canEraseCameraSelection,
                                primaryAction: {
                                    performPrimaryCaptureAction(in: proxy.size)
                                },
                                retakeAction: returnToLiveCamera,
                                erase: eraseCameraSelection
                            )
                        }
                    }
                    .offset(y: CaptureStageMetrics.primaryControlOffset)
                    .transition(
                        .move(edge: .bottom)
                            .combined(with: .opacity)
                            .combined(with: .scale(scale: 0.96))
                    )
                }
            }
        }
        .aspectRatio(CameraCaptureLayout.stageAspectRatio, contentMode: .fit)
        .padding(.bottom, CaptureStageMetrics.primaryControlSpace)
        .onDisappear {
            cancelPendingCameraCommit()
            cancelPendingCameraMiss()
            cancelDelayedCameraRecognition()
            primaryCaptureTimeoutTask?.cancel()
            primaryCaptureTimeoutTask = nil
            pendingCameraDragRects.removeAll()
            activeHighlighterPoints.removeAll()
            pendingCameraGestures.removeAll()
            confirmedCameraLines.removeAll()
            draftHighlights.removeAll()
            isCaptureLocked = false
            cameraScanner.clearFrozenFrame()
            pendingCameraCommit = false
            pendingCameraStrokeID = nil
            recognitionStartedStrokeID = nil
            pendingCameraSelectionMode = nil
            cameraGestureStartLocation = nil
            ignoresCurrentCameraDrag = false
            primaryCaptureMode = .live
            isWholePageRecognitionPending = false
            setCameraFeedbackPhase(.idle)
        }
    }

    private var isAutoRecognitionEnabled: Bool {
        primaryCaptureMode == .live
    }

    private var primaryCaptureAction: CameraPrimaryCaptureAction {
        guard primaryCaptureMode != .live else { return .capture }
        if !pendingCameraGestures.isEmpty { return .selectedText }
        if !draftHighlights.isEmpty { return .drawnHighlights(draftHighlights.count) }
        return showsReaderMarkSuggestion ? .markedText : .wholePage
    }

    /// The reader-mark suggestion is visible only on an untouched frozen page: any drawing replaces it.
    private var showsReaderMarkSuggestion: Bool {
        cameraScanner.readerMarkSuggestion != nil &&
            primaryCaptureMode == .frozen &&
            !isCaptureLocked &&
            draftHighlights.isEmpty &&
            pendingCameraGestures.isEmpty &&
            activeHighlighterPoints.isEmpty &&
            !pendingCameraCommit &&
            !isWholePageRecognitionPending &&
            pendingCameraCommitTask == nil
    }

    private func startReaderMarkDetectionIfEnabled() {
        guard detectsReaderMarks, primaryCaptureMode == .frozen, !isCaptureLocked else { return }
        cameraScanner.detectReaderMarks()
    }

    private func saveReaderMarkSuggestion() {
        guard showsReaderMarkSuggestion else { return }
        let selectedIDs = cameraScanner.acceptReaderMarkSuggestion()
        guard !selectedIDs.isEmpty else { return }
        captureMetricsLogger.info("reader_marks_saved fragment_count=\(selectedIDs.count, privacy: .public)")
        selectedCameraLineIDs = selectedIDs
        commitPendingCameraSelection()
    }

    private var isPrimaryCaptureBusy: Bool {
        if isRecognizingText || primaryCaptureMode == .freezing || cameraScanner.isAnalyzingText {
            return true
        }
        if primaryCaptureAction == .selectedText {
            return true
        }
        return false
    }

    private var hasPendingCameraGesturePoints: Bool {
        !activeHighlighterPoints.isEmpty || pendingCameraGestures.contains { !$0.points.isEmpty }
    }

    private func performPrimaryCaptureAction(in size: CGSize) {
        switch primaryCaptureAction {
        case .capture:
            captureCurrentFrame()
        case .wholePage:
            beginWholePageRecognition()
        case .markedText:
            saveReaderMarkSuggestion()
        case .drawnHighlights:
            saveDraftHighlights()
        case .selectedText:
            break
        }
    }

    private func captureCurrentFrame() {
        guard primaryCaptureMode == .live else { return }
        guard !isCaptureLocked, !isRecognizingText, !cameraScanner.isAnalyzingText else { return }

        cancelPendingCameraCommit()
        cancelPendingCameraMiss()
        cancelDelayedCameraRecognition()
        pendingCameraCommit = false
        pendingCameraDragRects.removeAll()
        pendingCameraGestures.removeAll()
        activeHighlighterPoints.removeAll()
        selectedCameraLineIDs.removeAll()
        confirmedCameraLines.removeAll()
        draftHighlights.removeAll()
        pendingCameraStrokeID = nil
        recognitionStartedStrokeID = nil
        pendingCameraSelectionMode = nil
        cameraScanner.stopSwipeRecognition()
        cameraScanner.start(owner: "highlight.capture_button")

        withAnimation(.smooth(duration: 0.20, extraBounce: 0.02)) {
            primaryCaptureMode = .freezing
        }
        setCameraFeedbackPhase(.holding)
        cameraScanner.freezeNextFrame()
        schedulePrimaryCaptureTimeout()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func beginWholePageRecognition() {
        guard primaryCaptureMode == .frozen else { return }
        guard cameraScanner.frozenFrameImage != nil else {
            returnToLiveCamera()
            return
        }
        guard !cameraScanner.isAnalyzingText else { return }

        selectedCameraLineIDs.removeAll()
        confirmedCameraLines.removeAll()
        pendingCameraCommit = true
        isWholePageRecognitionPending = true
        setCameraFeedbackPhase(.reading)
        cameraScanner.beginFrozenFrameRecognition()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func resolveWholePageSelection() {
        guard isWholePageRecognitionPending else { return }
        let selectedIDs = cameraScanner.fullPageBodyLineIDs()
        guard !selectedIDs.isEmpty else { return }

        isWholePageRecognitionPending = false
        selectedCameraLineIDs = selectedIDs
        cameraScanner.cacheSelectedLines(for: selectedIDs)
        commitPendingCameraSelection()
    }

    private func finishFailedWholePageRecognition() {
        guard isWholePageRecognitionPending else { return }
        isWholePageRecognitionPending = false
        pendingCameraCommit = false
        selectedCameraLineIDs.removeAll()
        setCameraFeedbackPhase(.idle)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        onMiss()
    }

    private func returnToLiveCamera() {
        tutorial?.advance(from: .selection, to: .capture)
        primaryCaptureTimeoutTask?.cancel()
        primaryCaptureTimeoutTask = nil
        isWholePageRecognitionPending = false
        resetManualCameraSelection()
        withAnimation(.smooth(duration: 0.20, extraBounce: 0.02)) {
            primaryCaptureMode = .live
        }
        cameraScanner.start(owner: "highlight.retake")
    }

    private func schedulePrimaryCaptureTimeout() {
        primaryCaptureTimeoutTask?.cancel()
        primaryCaptureTimeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, primaryCaptureMode == .freezing else { return }

            cameraScanner.clearFrozenFrame()
            primaryCaptureMode = .live
            primaryCaptureTimeoutTask = nil
            setCameraFeedbackPhase(.idle)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onMiss()
        }
    }

    private func handleDrawChanged(start: CGPoint, location: CGPoint, in size: CGSize) {
        if previousDragLocation == nil, !isAutoRecognitionEnabled, !pendingCameraGestures.isEmpty {
            cancelPendingCameraMiss()
            cancelDelayedCameraRecognition()
            pendingCameraCommit = false
            recognitionStartedStrokeID = nil
            cameraScanner.stopSwipeRecognition()
        }
        selectLine(from: previousDragLocation ?? start, to: location, in: size)
        previousDragLocation = location
    }

    private func handleDrawEnded(in size: CGSize) {
        let shouldFinishSelection = !ignoresCurrentCameraDrag
        previousDragLocation = nil
        cameraGestureStartLocation = nil
        ignoresCurrentCameraDrag = false

        if shouldFinishSelection {
            finishLineSelection(in: size)
        } else {
            onHighlighterGestureActiveChanged(false)
            scheduleSelectedCameraRecognition(in: size)
        }
    }

    /// A second finger turned the touch into a zoom: drop the stroke it interrupted, keep queued ones.
    private func discardActiveStroke(in size: CGSize) {
        previousDragLocation = nil
        cameraGestureStartLocation = nil
        ignoresCurrentCameraDrag = false
        guard !activeHighlighterPoints.isEmpty || !pendingCameraDragRects.isEmpty else { return }
        activeHighlighterPoints.removeAll()
        pendingCameraDragRects.removeAll()
        onHighlighterGestureActiveChanged(false)
        if !isAutoRecognitionEnabled, !pendingCameraGestures.isEmpty {
            pendingCameraCommit = true
            pendingCameraStrokeID = pendingCameraGestures.last?.id
            setCameraFeedbackPhase(.manualReady)
            scheduleSelectedCameraRecognition(in: size)
        } else {
            if primaryCaptureMode == .live {
                cameraScanner.clearFrozenFrame()
            }
            setCameraFeedbackPhase(.idle)
        }
    }

    private func selectLine(from previousLocation: CGPoint?, to location: CGPoint, in size: CGSize) {
        if hasSelectableFrame {
            selectCameraLine(from: previousLocation, to: location, in: size)
            return
        }

        let top = size.height * 0.22
        let rowHeight = size.height * 0.082
        let index = Int(((location.y - top) / rowHeight).rounded(.down))

        guard SampleData.pageLines.indices.contains(index) else { return }

        let expectedCenter = top + (CGFloat(index) + 0.5) * rowHeight
        guard abs(location.y - expectedCenter) < rowHeight * 0.65 else { return }

        selectedLineIDs.insert(SampleData.pageLines[index].id)
    }

    private func finishLineSelection(in size: CGSize) {
        if hasSelectableFrame {
            guard !activeHighlighterPoints.isEmpty else {
                scheduleSelectedCameraRecognition(in: size)
                return
            }
            guard isValidCameraHighlighterGesture(in: size) else {
                let hasQueuedManualGestures = !isAutoRecognitionEnabled && !pendingCameraGestures.isEmpty
                activeHighlighterPoints.removeAll()
                pendingCameraDragRects.removeAll()
                if !hasQueuedManualGestures, primaryCaptureMode == .live {
                    cameraScanner.clearFrozenFrame()
                }
                cameraScanner.stopSwipeRecognition()
                onHighlighterGestureActiveChanged(false)
                if hasQueuedManualGestures {
                    pendingCameraCommit = true
                    pendingCameraStrokeID = pendingCameraGestures.last?.id
                    setCameraFeedbackPhase(.manualReady)
                    scheduleSelectedCameraRecognition(in: size)
                } else {
                    setCameraFeedbackPhase(.idle)
                }
                return
            }

            let strokeID = activeCameraStrokeID
            let selectionMode = cameraGestureSelectionMode(in: size)
            let rawPointCount = activeHighlighterPoints.count
            let rawBounds = boundingRect(for: activeHighlighterPoints)
            activeHighlighterPoints = correctedHighlighterPoints(
                activeHighlighterPoints,
                mode: selectionMode
            )
            let correctedBounds = boundingRect(for: activeHighlighterPoints)
            captureMetricsLogger.info(
                "camera_ar_gesture_finished stroke_id=\(strokeID, privacy: .public) mode=\(selectionMode.rawValue, privacy: .public) stage=\(debugSizeDescription(size), privacy: .public) raw_points=\(rawPointCount, privacy: .public) corrected_points=\(activeHighlighterPoints.count, privacy: .public) raw_bounds=\(debugRectDescription(rawBounds), privacy: .public) corrected_bounds=\(debugRectDescription(correctedBounds), privacy: .public)"
            )
            onHighlighterGestureActiveChanged(false)
            pendingCameraCommit = true
            pendingCameraStrokeID = strokeID
            pendingCameraSelectionMode = selectionMode
            recognitionStartedStrokeID = nil

            if !isAutoRecognitionEnabled {
                pendingCameraGestures.append(
                    PendingCameraGesture(
                        id: strokeID,
                        points: activeHighlighterPoints,
                        dragRects: pendingCameraDragRects,
                        mode: selectionMode
                    )
                )
                if pendingCameraGestures.count > 12 {
                    pendingCameraGestures.removeFirst(pendingCameraGestures.count - 12)
                }
                withAnimation(.easeOut(duration: 0.12)) {
                    activeHighlighterPoints.removeAll()
                }
                pendingCameraDragRects.removeAll()
                setCameraFeedbackPhase(.manualReady)
                scheduleSelectedCameraRecognition(in: size)
                return
            }

            let recognitionProfile = cameraRecognitionProfile()
            setCameraFeedbackPhase(.holding)
            startDelayedCameraRecognition(for: strokeID, profile: recognitionProfile)
            schedulePendingCameraMiss(in: size, strokeID: strokeID, profile: recognitionProfile)
            return
        }

        onCommit()
    }

    private func selectCameraLine(from previousLocation: CGPoint?, to location: CGPoint, in size: CGSize) {
        guard !isCaptureLocked, !ignoresCurrentCameraDrag else { return }

        let focusRect = CaptureStageMetrics.focusRect(in: size)
        let dragRect = dragRect(from: previousLocation, to: location)

        guard focusRect.intersects(dragRect) else { return }

        let startLocation = cameraGestureStartLocation ?? previousLocation ?? location
        if cameraGestureStartLocation == nil {
            cameraGestureStartLocation = startLocation
        }

        if activeHighlighterPoints.isEmpty {
            guard OCRHighlighterGesture.canBegin(from: startLocation, to: location) else { return }

            beginCameraStroke(at: startLocation, in: size)
            appendHighlighterPoint(startLocation, previousLocation: nil, in: size)
        }

        appendHighlighterPoint(location, previousLocation: previousLocation, in: size)
        pendingCameraDragRects.append(dragRect)
        if pendingCameraDragRects.count > 36 {
            pendingCameraDragRects.removeFirst(pendingCameraDragRects.count - 36)
        }
    }

    private func resolvePendingCameraSelection(in size: CGSize) {
        guard hasSelectableFrame else { return }
        guard pendingCameraCommit else { return }

        let gestures = pendingSelectionGestures(in: size)
        guard !gestures.isEmpty else { return }

        let pageLines = cameraScanner.lines
        var selectedIDs = Set<CameraRecognizedTextLine.ID>()
        var candidateCount = 0
        var debugCandidateSummaries: [String] = []
        var gestureSelections: [(id: Int, selectedIDs: Set<CameraRecognizedTextLine.ID>)] = []

        for gesture in gestures {
            let result = cameraSelectionResult(for: gesture, pageLines: pageLines, in: size)
            // Multiple deliberate strokes are one pending selection: do not save only
            // the resolved subset when another stroke is ambiguous.
            guard !result.selectedIDs.isEmpty else { return }
            gestureSelections.append((gesture.id, result.selectedIDs))
            selectedIDs.formUnion(result.selectedIDs)
            candidateCount += result.candidateCount
            debugCandidateSummaries.append(result.debugSummary)
        }

        let selectedLines = cameraScanner.selectedLineSnapshots(for: selectedIDs)
        let modeSummary = gestures.count == 1 ? gestures[0].mode.rawValue : "mixed"
        captureMetricsLogger.info(
            "camera_ar_resolve stroke_id=\(pendingCameraStrokeID ?? -1, privacy: .public) mode=\(modeSummary, privacy: .public) update_count=\(cameraScanner.recognitionUpdateCount, privacy: .public) ocr_line_count=\(pageLines.count, privacy: .public) candidate_count=\(candidateCount, privacy: .public) selected_count=\(selectedIDs.count, privacy: .public) gesture_bounds=\(debugRectDescription(boundingRect(for: gestures.flatMap(\.points))), privacy: .public) ocr=\(debugLineGeometrySummary(pageLines, in: size), privacy: .public) candidates=\(debugCandidateSummaries.joined(separator: "|"), privacy: .public) selected=\(debugLineGeometrySummary(selectedLines, in: size), privacy: .public)"
        )

        // On a captured photo each stroke becomes a draft highlight: the reader may add more
        // anywhere on the page or take some back before saving them together.
        if !isAutoRecognitionEnabled, !selectedIDs.isEmpty {
            cameraScanner.cacheSelectedLines(for: selectedIDs)
            for selection in gestureSelections {
                let snapshots = cameraScanner.selectedLineSnapshots(for: selection.selectedIDs)
                guard !snapshots.isEmpty else { continue }
                draftHighlights.append(CameraDraftHighlight(id: selection.id, lines: snapshots))
            }
            draftPageLines = pageLines
            finishDraftHighlight()
            return
        }

        if !selectedIDs.isEmpty {
            cameraScanner.cacheSelectedLines(for: selectedIDs)
            selectedCameraLineIDs = selectedIDs
        }

        if pendingCameraCommit, !selectedCameraLineIDs.isEmpty {
            captureMetricsLogger.info(
                "camera_ar_match line_count=\(selectedCameraLineIDs.count, privacy: .public) candidate_count=\(candidateCount, privacy: .public) update_count=\(cameraScanner.recognitionUpdateCount, privacy: .public) mode=\(modeSummary, privacy: .public)"
            )
            commitPendingCameraSelection()
        }
    }

    private func pendingSelectionGestures(in size: CGSize) -> [PendingCameraGesture] {
        if !pendingCameraGestures.isEmpty {
            return pendingCameraGestures
        }

        guard !activeHighlighterPoints.isEmpty || !pendingCameraDragRects.isEmpty else { return [] }
        return [
            PendingCameraGesture(
                id: pendingCameraStrokeID ?? activeCameraStrokeID,
                points: activeHighlighterPoints,
                dragRects: pendingCameraDragRects,
                mode: pendingCameraSelectionMode ?? cameraGestureSelectionMode(in: size)
            )
        ]
    }

    private func cameraSelectionResult(
        for gesture: PendingCameraGesture,
        pageLines: [CameraRecognizedTextLine],
        in size: CGSize
    ) -> CameraGestureSelectionResult {
        switch gesture.mode {
        case .region:
            let regionLines = pageLines.filter { line in
                cameraRegionSelectionContains(line: line, in: size, points: gesture.points)
            }
            return CameraGestureSelectionResult(
                selectedIDs: Set(regionLines.map(\.id)),
                candidateCount: regionLines.count,
                debugSummary: debugLineGeometrySummary(regionLines, in: size)
            )
        case .line:
            let orderedLines = pageLines.sorted { $0.readingIndex < $1.readingIndex }
            let slices = OCRSentenceSelector.select(lines: orderedLines.map { line in
                OCRSentenceSelectionLine(
                    id: line.id, text: line.text, rect: line.displayRect(in: size),
                    isVertical: line.isVertical,
                    characterBoxes: line.displayCharacterBoxes(in: size)
                )
            }, points: gesture.points)
            let fragments = slices.compactMap { slice in
                orderedLines.first { $0.id == slice.lineID }?.sentenceFragment(in: slice.range)
            }
            // If any source range lacks geometry, do not silently save an incomplete sentence.
            guard fragments.count == slices.count else {
                cameraScanner.reportSentenceSelectionAmbiguity(true)
                return CameraGestureSelectionResult(selectedIDs: [], candidateCount: 0, debugSummary: "sentence_geometry_missing")
            }
            cameraScanner.reportSentenceSelectionAmbiguity(fragments.isEmpty)
            cameraScanner.cacheSelectedFragments(fragments)
            return CameraGestureSelectionResult(
                selectedIDs: Set(fragments.map(\.id)),
                candidateCount: fragments.count,
                debugSummary: "sentence_slices=\(fragments.count)"
            )
        }
    }

    private func strokeLineMatches(from lines: [CameraRecognizedTextLine], in size: CGSize) -> [CameraStrokeLineMatch] {
        strokeLineMatches(
            from: lines,
            in: size,
            points: activeHighlighterPoints,
            dragRects: pendingCameraDragRects
        )
    }

    private func strokeLineMatches(
        from lines: [CameraRecognizedTextLine],
        in size: CGSize,
        points: [CGPoint],
        dragRects: [CGRect]
    ) -> [CameraStrokeLineMatch] {
        lines.compactMap { line -> CameraStrokeLineMatch? in
            guard let score = cameraStrokeScore(
                for: line,
                in: size,
                points: points,
                dragRects: dragRects
            ) else { return nil }
            return CameraStrokeLineMatch(id: line.id, score: score)
        }
    }

    /// Ends the work for strokes that became draft highlights, leaving the page open for more.
    private func finishDraftHighlight() {
        cancelPendingCameraMiss()
        cancelDelayedCameraRecognition()
        clearPendingCameraStrokes()
        cameraScanner.stopSwipeRecognition(clearResults: false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func clearPendingCameraStrokes() {
        withAnimation(.easeOut(duration: 0.16)) {
            activeHighlighterPoints.removeAll()
            pendingCameraGestures.removeAll()
        }
        pendingCameraDragRects.removeAll()
        pendingCameraCommit = false
        pendingCameraStrokeID = nil
        recognitionStartedStrokeID = nil
        pendingCameraSelectionMode = nil
        selectedCameraLineIDs.removeAll()
        setCameraFeedbackPhase(.idle)
    }

    /// Saves every draft highlight as one piece: separate places are joined with an elision marker.
    private func saveDraftHighlights() {
        guard !draftHighlights.isEmpty, pendingCameraGestures.isEmpty, activeHighlighterPoints.isEmpty else { return }
        let passages = draftHighlights.map(\.lines)
        let lines = passages.flatMap { $0 }
        // Each new stroke reads the page again and clears the scanner's cache; drafts keep their own copies.
        cameraScanner.restoreRecognizedLinesIfEmpty(draftPageLines)
        cameraScanner.cacheSelectedFragments(lines)
        selectedCameraPassages = passages.map { Set($0.map(\.id)) }
        selectedCameraLineIDs = Set(lines.map(\.id))
        captureMetricsLogger.info("camera_drafts_saved count=\(passages.count, privacy: .public)")
        commitPendingCameraSelection()
        draftHighlights.removeAll()
    }

    private func commitPendingCameraSelection() {
        guard pendingCameraCommitTask == nil else { return }

        cancelPendingCameraMiss()
        cancelDelayedCameraRecognition()
        confirmedCameraLines = cameraScanner.selectedLineSnapshots(for: selectedCameraLineIDs)
        captureMetricsLogger.info(
            "camera_commit ids=\(selectedCameraLineIDs.count, privacy: .public) lines=\(confirmedCameraLines.count, privacy: .public) characters=\(confirmedCameraLines.reduce(0) { $0 + $1.text.count }, privacy: .public) gestures=\(pendingCameraGestures.count, privacy: .public) suggestion=\(cameraScanner.readerMarkSuggestion != nil, privacy: .public) whole_page=\(isWholePageRecognitionPending, privacy: .public)"
        )
        // The reader's own selection wins: drop the suggestion, or a detection still running
        // could raise it again over the committed page.
        cameraScanner.dismissReaderMarkSuggestion()
        withAnimation(.easeOut(duration: 0.16)) {
            activeHighlighterPoints.removeAll()
        }
        pendingCameraCommit = false
        pendingCameraDragRects.removeAll()
        pendingCameraGestures.removeAll()
        pendingCameraStrokeID = nil
        recognitionStartedStrokeID = nil
        pendingCameraSelectionMode = nil
        setCameraFeedbackPhase(.saving)
        cameraScanner.stopSwipeRecognition(clearResults: false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        pendingCameraCommitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.smooth(duration: 0.24, extraBounce: 0.02)) {
                isCaptureLocked = true
            }
            pendingCameraCommitTask = nil
            setCameraFeedbackPhase(.idle)
            onCommit()
            cameraScanner.stop(clearRecognitionResults: false, owner: "highlight.commit")
        }
    }

    private func restartLiveCameraCapture() {
        resetLockedCameraCapture()
        onRestartCapture()
    }

    private var canEraseCameraSelection: Bool {
        showsReaderMarkSuggestion || !confirmedCameraLines.isEmpty || !draftHighlights.isEmpty || !pendingCameraGestures.isEmpty ||
            !activeHighlighterPoints.isEmpty || !selectedCameraLineIDs.isEmpty ||
            pendingCameraCommit || isWholePageRecognitionPending || pendingCameraCommitTask != nil
    }

    private func eraseCameraSelection() {
        guard canEraseCameraSelection else { return }
        // With draft highlights the eraser works like undo: a stroke still being read, then the newest highlight.
        if !isCaptureLocked, !draftHighlights.isEmpty, pendingCameraCommitTask == nil {
            if hasPendingCameraGesturePoints || pendingCameraCommit {
                cancelPendingCameraMiss()
                cancelDelayedCameraRecognition()
                cameraScanner.stopSwipeRecognition(clearResults: false)
                onHighlighterGestureActiveChanged(false)
                clearPendingCameraStrokes()
            } else {
                _ = withAnimation(.easeOut(duration: 0.14)) {
                    draftHighlights.removeLast()
                }
            }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            return
        }
        // Keep the photographed page and persisted highlights; cancel only screen selection work.
        let hasFrozenFrame = cameraScanner.frozenFrameImage != nil
        cameraScanner.dismissReaderMarkSuggestion()
        resetLockedCameraCapture()
        previousDragLocation = nil
        selectedLineIDs.removeAll()
        cameraScanner.stopSwipeRecognition()
        primaryCaptureMode = hasFrozenFrame ? .frozen : .live
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private func continueLiveCameraCapture() {
        guard canContinueCapture else { return }
        resetLockedCameraCapture()
        onContinueCapture()
    }

    private func resetLockedCameraCapture() {
        primaryCaptureTimeoutTask?.cancel()
        primaryCaptureTimeoutTask = nil
        isWholePageRecognitionPending = false
        cancelPendingCameraCommit()
        cancelPendingCameraMiss()
        cancelDelayedCameraRecognition()
        pendingCameraDragRects.removeAll()
        activeHighlighterPoints.removeAll()
        pendingCameraGestures.removeAll()
        confirmedCameraLines.removeAll()
        draftHighlights.removeAll()
        selectedCameraLineIDs.removeAll()
        selectedCameraPassages = []
        pendingCameraCommit = false
        pendingCameraStrokeID = nil
        recognitionStartedStrokeID = nil
        pendingCameraSelectionMode = nil
        cameraGestureStartLocation = nil
        ignoresCurrentCameraDrag = false
        onHighlighterGestureActiveChanged(false)
        setCameraFeedbackPhase(.idle)

        withAnimation(.smooth(duration: 0.22, extraBounce: 0.02)) {
            isCaptureLocked = false
            primaryCaptureMode = .live
        }
    }

    private func cancelPendingCameraCommit() {
        pendingCameraCommitTask?.cancel()
        pendingCameraCommitTask = nil
    }

    private func startDelayedCameraRecognition(for strokeID: Int, profile: CameraRecognitionProfile) {
        cancelDelayedCameraRecognition()
        delayedCameraRecognitionTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: profile.startDelayNanoseconds)
            guard !Task.isCancelled else { return }
            guard pendingCameraCommit, pendingCameraStrokeID == strokeID else { return }
            recognitionStartedStrokeID = strokeID
            cameraRecognitionAttemptCount += 1
            cameraScanner.start(owner: "highlight.recognition")
            setCameraFeedbackPhase(.reading)
            captureMetricsLogger.info(
                "camera_ar_recognition_started stroke_id=\(strokeID, privacy: .public) warmup=\(profile.isWarmup, privacy: .public) frozen=\((cameraScanner.frozenFrameImage != nil), privacy: .public) delay_ms=\(profile.startDelayMilliseconds, privacy: .public) duration_ms=\(profile.durationMilliseconds, privacy: .public) max_frames=\(profile.maxFrames, privacy: .public) min_frame_gap_ms=\(profile.minimumFrameIntervalMilliseconds, privacy: .public)"
            )
            if cameraScanner.frozenFrameImage != nil {
                cameraScanner.beginFrozenFrameRecognition()
            } else {
                cameraScanner.beginSwipeRecognition(
                    duration: profile.duration,
                    maxFrames: profile.maxFrames,
                    minimumFrameInterval: profile.minimumFrameInterval
                )
            }
        }
    }

    private func cancelDelayedCameraRecognition() {
        delayedCameraRecognitionTask?.cancel()
        delayedCameraRecognitionTask = nil
    }

    private func scheduleSelectedCameraRecognition(in size: CGSize) {
        guard hasSelectableFrame else { return }
        guard !isAutoRecognitionEnabled else { return }
        guard !isCaptureLocked, !pendingCameraGestures.isEmpty else { return }
        guard delayedCameraRecognitionTask == nil, !cameraScanner.isAnalyzingText else { return }

        let strokeID = pendingCameraStrokeID ?? pendingCameraGestures.last?.id ?? activeCameraStrokeID
        let baseProfile = cameraRecognitionProfile()
        let recognitionProfile = CameraRecognitionProfile(
            isWarmup: baseProfile.isWarmup,
            startDelay: 0.8,
            duration: baseProfile.duration,
            timeout: baseProfile.timeout + 0.8 - baseProfile.startDelay,
            maxFrames: baseProfile.maxFrames,
            minimumFrameInterval: baseProfile.minimumFrameInterval
        )
        pendingCameraCommit = true
        pendingCameraStrokeID = strokeID
        recognitionStartedStrokeID = nil
        setCameraFeedbackPhase(.holding)
        startDelayedCameraRecognition(for: strokeID, profile: recognitionProfile)
        schedulePendingCameraMiss(in: size, strokeID: strokeID, profile: recognitionProfile)
    }

    private func resetManualCameraSelection() {
        cancelPendingCameraCommit()
        cancelPendingCameraMiss()
        cancelDelayedCameraRecognition()
        cameraScanner.stopSwipeRecognition()
        cameraScanner.clearFrozenFrame()
        pendingCameraCommit = false
        pendingCameraDragRects.removeAll()
        pendingCameraGestures.removeAll()
        activeHighlighterPoints.removeAll()
        draftHighlights.removeAll()
        selectedCameraLineIDs.removeAll()
        pendingCameraStrokeID = nil
        recognitionStartedStrokeID = nil
        pendingCameraSelectionMode = nil
        cameraGestureStartLocation = nil
        ignoresCurrentCameraDrag = false
        onHighlighterGestureActiveChanged(false)
        setCameraFeedbackPhase(.idle)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private func schedulePendingCameraMiss(
        in size: CGSize,
        strokeID: Int,
        profile: CameraRecognitionProfile
    ) {
        guard pendingCameraMissTask == nil else { return }

        pendingCameraMissTask = Task { @MainActor in
            let deadline = Date().addingTimeInterval(profile.timeout)

            while Date() < deadline {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                guard pendingCameraCommit, pendingCameraStrokeID == strokeID else {
                    pendingCameraMissTask = nil
                    return
                }

                if recognitionStartedStrokeID == strokeID, cameraScanner.recognitionUpdateCount > 0 {
                    resolvePendingCameraSelection(in: size)
                    guard pendingCameraCommit, selectedCameraLineIDs.isEmpty else {
                        pendingCameraMissTask = nil
                        return
                    }
                    try? await Task.sleep(nanoseconds: 80_000_000)
                }
            }

            guard !Task.isCancelled else { return }
            guard pendingCameraCommit, pendingCameraStrokeID == strokeID, selectedCameraLineIDs.isEmpty else {
                pendingCameraMissTask = nil
                return
            }

            captureMetricsLogger.info(
                "camera_ar_miss stroke_id=\(strokeID, privacy: .public) mode=\((pendingCameraSelectionMode ?? .line).rawValue, privacy: .public) warmup=\(profile.isWarmup, privacy: .public) update_count=\(cameraScanner.recognitionUpdateCount, privacy: .public) line_count=\(cameraScanner.lines.count, privacy: .public) gesture_bounds=\(debugRectDescription(boundingRect(for: pendingSelectionGestures(in: size).flatMap(\.points))), privacy: .public) ocr=\(debugLineGeometrySummary(cameraScanner.lines, in: size), privacy: .public)"
            )
            pendingCameraCommit = false
            pendingCameraDragRects.removeAll()
            activeHighlighterPoints.removeAll()
            pendingCameraGestures.removeAll()
            if primaryCaptureMode == .live {
                cameraScanner.clearFrozenFrame()
            }
            pendingCameraMissTask = nil
            pendingCameraStrokeID = nil
            recognitionStartedStrokeID = nil
            pendingCameraSelectionMode = nil
            setCameraFeedbackPhase(.idle)
            cameraScanner.stopSwipeRecognition()
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onMiss()
        }
    }

    private func cancelPendingCameraMiss() {
        pendingCameraMissTask?.cancel()
        pendingCameraMissTask = nil
    }

    private func beginCameraStroke(at point: CGPoint, in size: CGSize) {
        // The reader-mark suggestion is only hidden while drawing (showsReaderMarkSuggestion).
        // A committed stroke replaces it; a stroke that matches no line brings it back.
        captureMetricsLogger.info(
            "camera_stroke_begin mode=\(String(describing: primaryCaptureMode), privacy: .public) suggestion=\(cameraScanner.readerMarkSuggestion != nil, privacy: .public) locked=\(isCaptureLocked, privacy: .public) selected=\(selectedCameraLineIDs.count, privacy: .public)"
        )
        cancelPendingCameraCommit()
        cancelPendingCameraMiss()
        cancelDelayedCameraRecognition()
        cameraScanner.stopSwipeRecognition()
        cameraScanner.start(owner: "highlight.stroke")
        if primaryCaptureMode == .live {
            cameraScanner.freezeNextFrame()
        }
        activeCameraStrokeID += 1
        onHighlighterGestureActiveChanged(true)
        pendingCameraCommit = false
        pendingCameraStrokeID = nil
        recognitionStartedStrokeID = nil
        pendingCameraSelectionMode = nil
        setCameraFeedbackPhase(.drawing)
        pendingCameraDragRects.removeAll()
        selectedCameraLineIDs.removeAll()
        activeHighlighterPoints = [point]
    }

    private func setCameraFeedbackPhase(_ phase: CameraCaptureFeedbackPhase) {
        guard cameraFeedbackPhase != phase else { return }

        withAnimation(.smooth(duration: 0.22, extraBounce: 0.03)) {
            cameraFeedbackPhase = phase
        }
    }

    private func cameraRecognitionProfile() -> CameraRecognitionProfile {
        let isWarmup = cameraRecognitionAttemptCount < 2
        return isWarmup ? .warmup : .normal
    }

    private func appendHighlighterPoint(_ point: CGPoint, previousLocation: CGPoint?, in size: CGSize) {
        if activeHighlighterPoints.isEmpty, let previousLocation {
            activeHighlighterPoints.append(previousLocation)
        }

        guard activeHighlighterPoints.last.map({ distance(from: $0, to: point) > 3 }) ?? true else {
            return
        }

        activeHighlighterPoints.append(point)
        if activeHighlighterPoints.count > 220 {
            activeHighlighterPoints.removeFirst(activeHighlighterPoints.count - 220)
        }
    }

    private func distance(from firstPoint: CGPoint, to secondPoint: CGPoint) -> CGFloat {
        hypot(firstPoint.x - secondPoint.x, firstPoint.y - secondPoint.y)
    }

    private func cameraStrokeScore(for line: CameraRecognizedTextLine, in size: CGSize) -> CGFloat? {
        cameraStrokeScore(
            for: line,
            in: size,
            points: activeHighlighterPoints,
            dragRects: pendingCameraDragRects
        )
    }

    private func cameraStrokeScore(
        for line: CameraRecognizedTextLine,
        in size: CGSize,
        points: [CGPoint],
        dragRects: [CGRect]
    ) -> CGFloat? {
        let lineRect = line.displayRect(in: size)

        guard !points.isEmpty else {
            let expandedLineRect = lineRect.insetBy(dx: -12, dy: -12)
            return dragRects.contains { expandedLineRect.intersects($0) } ? 0.32 : nil
        }

        if line.isVertical {
            return OCRVerticalSelection.score(lineRect: lineRect, points: points)
        }

        if let axis = cameraStrokeAxis(points: points) {
            return directionalCameraStrokeScore(for: line, in: size, axis: axis, points: points)
        }

        let verticalAllowance = max(lineRect.height * 0.95, 14)
        let horizontalAllowance = max(lineRect.height * 0.9, 12)
        let matchingRect = lineRect.insetBy(dx: -horizontalAllowance, dy: -verticalAllowance)
        let gestureBounds = boundingRect(for: points).insetBy(dx: -8, dy: -8)

        guard matchingRect.intersects(gestureBounds) else { return nil }

        let nearbyPoints = points.filter { point in
            matchingRect.contains(point)
                || (point.x >= matchingRect.minX && point.x <= matchingRect.maxX && abs(point.y - lineRect.midY) <= verticalAllowance)
        }

        guard !nearbyPoints.isEmpty else { return nil }

        let nearestDistance = nearbyPoints
            .map { abs($0.y - lineRect.midY) }
            .min() ?? .greatestFiniteMagnitude
        guard nearestDistance <= verticalAllowance else { return nil }

        let strokeRange = horizontalRange(for: nearbyPoints)
        let lineRange = lineRect.minX...lineRect.maxX
        let overlap = max(min(strokeRange.upperBound, lineRange.upperBound) - max(strokeRange.lowerBound, lineRange.lowerBound), 0)
        let overlapRatio = min(overlap / max(lineRect.width, 1), 1)
        let pointRatio = min(CGFloat(nearbyPoints.count) / max(CGFloat(points.count), 1), 1)
        let closeness = 1 - min(nearestDistance / max(verticalAllowance, 1), 1)
        let score = overlapRatio * 0.62 + closeness * 0.28 + pointRatio * 0.10

        guard score >= 0.28 else { return nil }
        return score
    }

    private func directionalCameraStrokeScore(for line: CameraRecognizedTextLine, in size: CGSize, axis: CameraStrokeAxis) -> CGFloat? {
        directionalCameraStrokeScore(for: line, in: size, axis: axis, points: activeHighlighterPoints)
    }

    private func directionalCameraStrokeScore(
        for line: CameraRecognizedTextLine,
        in size: CGSize,
        axis: CameraStrokeAxis,
        points: [CGPoint]
    ) -> CGFloat? {
        let samplePoints = line.displaySamplePoints(in: size)
        let lineProjection = projectionRange(for: samplePoints, axis: axis)
        let perpendicularAllowance = max(line.displayThickness(in: size) * 1.42, 18)
        let minimumLineWidth = max(lineProjection.upperBound - lineProjection.lowerBound, 1)
        let overlap = max(
            min(axis.projectionRange.upperBound, lineProjection.upperBound) -
                max(axis.projectionRange.lowerBound, lineProjection.lowerBound),
            0
        )
        let overlapRatio = min(overlap / minimumLineWidth, 1)

        guard overlapRatio > 0.07 else { return nil }

        let nearestDistance = samplePoints
            .map { abs(axis.perpendicularDistance(to: $0)) }
            .min() ?? .greatestFiniteMagnitude
        guard nearestDistance <= perpendicularAllowance else { return nil }

        let expandedLineProjection = (lineProjection.lowerBound - 12)...(lineProjection.upperBound + 12)
        let nearbyPoints = points.filter { point in
            expandedLineProjection.contains(axis.projection(of: point)) &&
                abs(axis.perpendicularDistance(to: point)) <= perpendicularAllowance
        }
        guard !nearbyPoints.isEmpty else { return nil }

        let pointRatio = min(CGFloat(nearbyPoints.count) / max(CGFloat(points.count), 1), 1)
        let closeness = 1 - min(nearestDistance / perpendicularAllowance, 1)
        let pageDirectionScore: CGFloat = 0.72
        let score = overlapRatio * 0.50 + closeness * 0.30 + pointRatio * 0.12 + pageDirectionScore * 0.08

        guard score >= 0.30 else { return nil }
        return score
    }

    private func selectedMatches(from matches: [CameraStrokeLineMatch], allowsMultiple: Bool) -> [CameraStrokeLineMatch] {
        let sortedMatches = matches.sorted { $0.score > $1.score }
        guard let bestMatch = sortedMatches.first else { return [] }
        guard bestMatch.score >= 0.40 else { return [] }

        guard allowsMultiple, isMultiLineCameraGestureLikely() else {
            return [bestMatch]
        }

        let cutoff = max(0.42, bestMatch.score * 0.86)
        return sortedMatches
            .prefix(3)
            .filter { $0.score >= cutoff }
    }

    private func isValidCameraHighlighterGesture(in size: CGSize) -> Bool {
        let points = activeHighlighterPoints
        guard points.count >= 2 else { return false }

        let bounds = boundingRect(for: points)
        let length = pathLength(for: points)

        switch cameraGestureSelectionMode(in: size) {
        case .line:
            return OCRHighlighterGesture.isValidLine(bounds: bounds, pathLength: length)
        case .region:
            return bounds.width >= 64 &&
                bounds.height >= 38 &&
                length >= 120
        }
    }

    private func cameraGestureSelectionMode(in size: CGSize) -> CameraGestureSelectionMode {
        let points = selectionGesturePoints(in: size)
        guard points.count >= 8 else { return .line }

        let bounds = boundingRect(for: points)
        let minimumDimension = min(bounds.width, bounds.height)
        let maximumDimension = max(bounds.width, bounds.height)
        guard bounds.width >= 64, bounds.height >= 38, minimumDimension / max(maximumDimension, 1) >= 0.18 else {
            return .line
        }

        let length = pathLength(for: points)
        let closureDistance = points.first.flatMap { firstPoint in
            points.last.map { distance(from: firstPoint, to: $0) }
        } ?? .greatestFiniteMagnitude
        let closedLoop = closureDistance <= max(minimumDimension * 0.78, 42)
        let hasLoopLength = length >= maximumDimension * 2.05
        let boxedArea = gestureTouchesRegionEdges(points, in: bounds) && length >= maximumDimension * 2.2

        return (hasLoopLength && (closedLoop || boxedArea)) ? .region : .line
    }

    private func cameraRegionSelectionContains(line: CameraRecognizedTextLine, in size: CGSize) -> Bool {
        cameraRegionSelectionContains(line: line, in: size, points: selectionGesturePoints(in: size))
    }

    private func cameraRegionSelectionContains(
        line: CameraRecognizedTextLine,
        in size: CGSize,
        points: [CGPoint]
    ) -> Bool {
        guard points.count >= 3 else { return false }

        let bounds = boundingRect(for: points).insetBy(dx: -10, dy: -10)
        let lineRect = line.displayRect(in: size)
        guard bounds.intersects(lineRect) else { return false }

        let center = CGPoint(x: lineRect.midX, y: lineRect.midY)
        let samplePoints = line.displaySamplePoints(in: size) + [center]
        let insidePolygon = samplePoints.contains { point in
            bounds.contains(point) && pointInPolygon(point, polygon: points)
        }

        if insidePolygon {
            return true
        }

        return bounds.contains(center) && gestureTouchesRegionEdges(points, in: bounds.insetBy(dx: 10, dy: 10))
    }

    private func selectionGesturePoints(in size: CGSize) -> [CGPoint] {
        activeHighlighterPoints
    }

    private func correctedHighlighterPoints(
        _ points: [CGPoint],
        mode: CameraGestureSelectionMode
    ) -> [CGPoint] {
        guard points.count >= 2 else { return points }

        switch mode {
        case .line:
            // Preserve the touched range; extending endpoints can reach another sentence.
            return points
        case .region:
            return correctedRegionPoints(from: points)
        }
    }

    private func correctedLinePoints(from points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }

        let centroid = points.reduce(CGPoint.zero) { partial, point in
            CGPoint(x: partial.x + point.x, y: partial.y + point.y)
        }
        .divided(by: CGFloat(points.count))

        let covariance = points.reduce((xx: CGFloat.zero, yy: CGFloat.zero, xy: CGFloat.zero)) { partial, point in
            let dx = point.x - centroid.x
            let dy = point.y - centroid.y
            return (
                xx: partial.xx + dx * dx,
                yy: partial.yy + dy * dy,
                xy: partial.xy + dx * dy
            )
        }

        let angle = 0.5 * atan2(2 * covariance.xy, covariance.xx - covariance.yy)
        let direction = CGPoint(x: cos(angle), y: sin(angle))
        let projections = points.map { point in
            (point.x - centroid.x) * direction.x + (point.y - centroid.y) * direction.y
        }
        let minProjection = projections.min() ?? 0
        let maxProjection = projections.max() ?? 0
        let extensionLength: CGFloat = 8

        let start = CGPoint(
            x: centroid.x + direction.x * (minProjection - extensionLength),
            y: centroid.y + direction.y * (minProjection - extensionLength)
        )
        let end = CGPoint(
            x: centroid.x + direction.x * (maxProjection + extensionLength),
            y: centroid.y + direction.y * (maxProjection + extensionLength)
        )

        return [start, end]
    }

    private func correctedRegionPoints(from points: [CGPoint]) -> [CGPoint] {
        let bounds = boundingRect(for: points).insetBy(dx: -6, dy: -6)
        guard bounds.width > 0, bounds.height > 0 else { return points }

        if shouldCorrectRegionAsOval(points, bounds: bounds) {
            return ellipsePoints(in: bounds)
        }

        return rectanglePoints(in: bounds)
    }

    private func shouldCorrectRegionAsOval(_ points: [CGPoint], bounds: CGRect) -> Bool {
        guard points.count >= 12, bounds.width > 0, bounds.height > 0 else { return false }

        let aspectRatio = max(bounds.width, bounds.height) / max(min(bounds.width, bounds.height), 1)
        guard aspectRatio <= 1.85 else { return false }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let halfWidth = max(bounds.width / 2, 1)
        let halfHeight = max(bounds.height / 2, 1)
        let cornerLikeCount = points.filter { point in
            let normalizedX = abs((point.x - center.x) / halfWidth)
            let normalizedY = abs((point.y - center.y) / halfHeight)
            return normalizedX > 0.72 && normalizedY > 0.72
        }
        .count
        let cornerRatio = CGFloat(cornerLikeCount) / CGFloat(points.count)

        return cornerRatio < 0.18
    }

    private func rectanglePoints(in bounds: CGRect) -> [CGPoint] {
        [
            CGPoint(x: bounds.minX, y: bounds.minY),
            CGPoint(x: bounds.maxX, y: bounds.minY),
            CGPoint(x: bounds.maxX, y: bounds.maxY),
            CGPoint(x: bounds.minX, y: bounds.maxY),
            CGPoint(x: bounds.minX, y: bounds.minY)
        ]
    }

    private func ellipsePoints(in bounds: CGRect) -> [CGPoint] {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radiusX = bounds.width / 2
        let radiusY = bounds.height / 2
        let segmentCount = 40

        return (0...segmentCount).map { index in
            let angle = CGFloat(index) / CGFloat(segmentCount) * .pi * 2
            return CGPoint(
                x: center.x + cos(angle) * radiusX,
                y: center.y + sin(angle) * radiusY
            )
        }
    }

    private func pathLength(for points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(CGFloat.zero) { partial, pair in
            partial + distance(from: pair.0, to: pair.1)
        }
    }

    private func gestureTouchesRegionEdges(_ points: [CGPoint], in bounds: CGRect) -> Bool {
        let edgeBand = max(min(bounds.width, bounds.height) * 0.22, 14)
        let touchesLeft = points.contains { abs($0.x - bounds.minX) <= edgeBand }
        let touchesRight = points.contains { abs($0.x - bounds.maxX) <= edgeBand }
        let touchesTop = points.contains { abs($0.y - bounds.minY) <= edgeBand }
        let touchesBottom = points.contains { abs($0.y - bounds.maxY) <= edgeBand }

        return touchesLeft && touchesRight && touchesTop && touchesBottom
    }

    private func pointInPolygon(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }

        var isInside = false
        var previousIndex = polygon.count - 1

        for currentIndex in polygon.indices {
            let currentPoint = polygon[currentIndex]
            let previousPoint = polygon[previousIndex]
            let crossesY = (currentPoint.y > point.y) != (previousPoint.y > point.y)

            if crossesY {
                let denominator = previousPoint.y - currentPoint.y
                if abs(denominator) > 0.001 {
                    let intersectX = (previousPoint.x - currentPoint.x) * (point.y - currentPoint.y) / denominator + currentPoint.x
                    if point.x < intersectX {
                        isInside.toggle()
                    }
                }
            }

            previousIndex = currentIndex
        }

        return isInside
    }

    private func isMultiLineCameraGestureLikely() -> Bool {
        guard let axis = cameraStrokeAxis(points: activeHighlighterPoints), activeHighlighterPoints.count >= 4 else {
            return false
        }

        let perpendicularDistances = activeHighlighterPoints.map { axis.perpendicularDistance(to: $0) }
        let minDistance = perpendicularDistances.min() ?? 0
        let maxDistance = perpendicularDistances.max() ?? minDistance
        let perpendicularSpread = maxDistance - minDistance
        let verticalSpread = boundingRect(for: activeHighlighterPoints).height

        return perpendicularSpread >= 32 || verticalSpread >= 48
    }

    private func boundingRect(for points: [CGPoint]) -> CGRect {
        guard let firstPoint = points.first else { return .zero }

        return points.dropFirst().reduce(CGRect(origin: firstPoint, size: .zero)) { rect, point in
            rect.union(CGRect(origin: point, size: .zero))
        }
    }

    private func horizontalRange(for points: [CGPoint]) -> ClosedRange<CGFloat> {
        let minX = points.map(\.x).min() ?? 0
        let maxX = points.map(\.x).max() ?? minX
        return minX...maxX
    }

    private func cameraStrokeAxis() -> CameraStrokeAxis? {
        cameraStrokeAxis(points: activeHighlighterPoints)
    }

    private func cameraStrokeAxis(points: [CGPoint]) -> CameraStrokeAxis? {
        guard
            let firstPoint = points.first,
            let lastPoint = points.last
        else {
            return nil
        }

        let dx = lastPoint.x - firstPoint.x
        let dy = lastPoint.y - firstPoint.y
        let length = hypot(dx, dy)
        guard length >= 14 else { return nil }

        let direction = CGVector(dx: dx / length, dy: dy / length)
        let projections = points.map { point in
            (point.x - firstPoint.x) * direction.dx + (point.y - firstPoint.y) * direction.dy
        }
        let minProjection = projections.min() ?? 0
        let maxProjection = projections.max() ?? length

        return CameraStrokeAxis(
            origin: firstPoint,
            direction: direction,
            projectionRange: minProjection...maxProjection
        )
    }

    private func projectionRange(for points: [CGPoint], axis: CameraStrokeAxis) -> ClosedRange<CGFloat> {
        let projections = points.map { axis.projection(of: $0) }
        let minProjection = projections.min() ?? 0
        let maxProjection = projections.max() ?? minProjection
        return minProjection...maxProjection
    }

    private func dragRect(from previousLocation: CGPoint?, to location: CGPoint) -> CGRect {
        guard let previousLocation else {
            return CGRect(origin: location, size: .zero).insetBy(dx: -6, dy: -6)
        }

        let minX = min(previousLocation.x, location.x)
        let maxX = max(previousLocation.x, location.x)
        let minY = min(previousLocation.y, location.y)
        let maxY = max(previousLocation.y, location.y)

        return CGRect(
            x: minX,
            y: minY,
            width: max(maxX - minX, 1),
            height: max(maxY - minY, 1)
        )
        .insetBy(dx: -8, dy: -10)
    }

    private func debugSizeDescription(_ size: CGSize) -> String {
        String(format: "%.0fx%.0f", Double(size.width), Double(size.height))
    }

    private func debugRectDescription(_ rect: CGRect) -> String {
        guard !rect.isNull, !rect.isInfinite else { return "-" }

        return String(
            format: "x%.1f,y%.1f,w%.1f,h%.1f",
            Double(rect.minX),
            Double(rect.minY),
            Double(rect.width),
            Double(rect.height)
        )
    }

    private func debugLineGeometrySummary(
        _ lines: [CameraRecognizedTextLine],
        in size: CGSize,
        limit: Int = 4
    ) -> String {
        guard !lines.isEmpty else { return "-" }

        return lines
            .prefix(limit)
            .map { line in
                let confidence = Int((line.confidence * 100).rounded())
                return "#\(line.readingIndex)@\(debugRectDescription(line.displayRect(in: size))):c\(confidence)"
            }
            .joined(separator: ";")
    }

    private func debugScoreSummary(
        _ matches: [CameraStrokeLineMatch],
        lines: [CameraRecognizedTextLine],
        in size: CGSize,
        limit: Int = 5
    ) -> String {
        guard !matches.isEmpty else { return "-" }

        let linesByID = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0) })
        return matches
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { match in
                guard let line = linesByID[match.id] else {
                    return String(format: "?:s%.2f", Double(match.score))
                }

                return String(
                    format: "#%d:s%.2f@%@",
                    line.readingIndex,
                    Double(match.score),
                    debugRectDescription(line.displayRect(in: size))
                )
            }
            .joined(separator: ";")
    }
}

private extension CGPoint {
    func divided(by value: CGFloat) -> CGPoint {
        guard value != 0 else { return self }
        return CGPoint(x: x / value, y: y / value)
    }
}

private enum CaptureStageMetrics {
    static let focusHorizontalPadding: CGFloat = 26
    static let focusTopPadding: CGFloat = 46
    static let focusBottomPadding: CGFloat = 30
    static let primaryControlOffset: CGFloat = 64
    static let primaryControlSpace: CGFloat = 72

    static func focusRect(in size: CGSize) -> CGRect {
        CGRect(
            x: focusHorizontalPadding,
            y: focusTopPadding,
            width: max(size.width - focusHorizontalPadding * 2, 0),
            height: max(size.height - focusTopPadding - focusBottomPadding, 0)
        )
    }
}

private struct PaperPage: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.overlinePaper)

            VStack(spacing: 11) {
                ForEach(0..<15, id: \.self) { index in
                    Rectangle()
                        .fill(Color.overlineInk.opacity(index.isMultiple(of: 4) ? 0.16 : 0.07))
                        .frame(height: 1)
                }
            }
            .padding(.horizontal, 20)
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.overlineInk.opacity(0.22))
                .frame(width: 2)
                .padding(.leading, 28)
                .padding(.vertical, 16)
        }
    }
}

private struct CapturedLine: View {
    let text: String
    let weight: Font.Weight
    let isSelected: Bool
    let tone: StickyTone

    var body: some View {
        Text(text)
            .font(.system(size: weight == .semibold ? 21 : 16, weight: weight, design: .serif))
            .lineLimit(2)
            .minimumScaleFactor(0.72)
            .foregroundStyle(Color.overlineInk)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(alignment: .bottom) {
                if isSelected {
                    Capsule()
                        .fill(tone.paper.opacity(0.42))
                        .frame(height: 12)
                        .offset(y: -3)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isSelected)
    }
}

private struct ConfirmedCameraHighlightOverlay: View {
    let lines: [CameraRecognizedTextLine]
    let tone: StickyTone
    /// A reader-mark suggestion is drawn lighter with a dashed outline: found, not yet saved.
    var isSuggestion = false

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                guard !lines.isEmpty else { return }

                var glowContext = context
                glowContext.addFilter(.blur(radius: 3.2))

                let highlightContext = context

                for line in lines {
                    let path = confirmedHighlightPath(for: line, in: size)
                    if isSuggestion {
                        highlightContext.fill(path, with: .color(tone.paper.opacity(0.12)))
                        highlightContext.stroke(
                            path,
                            with: .color(tone.paper.opacity(0.95)),
                            style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                        )
                        continue
                    }
                    glowContext.fill(
                        path,
                        with: .color(tone.paper.opacity(0.08))
                    )
                    highlightContext.fill(
                        path,
                        with: .color(tone.paper.opacity(0.20))
                    )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func confirmedHighlightPath(for line: CameraRecognizedTextLine, in size: CGSize) -> Path {
        if let corners = line.quadrilateral?.displayCorners(in: size), corners.count == 4 {
            // Rotate corner roles so the band follows top-to-bottom columns.
            let ordered = line.isVertical ? [corners[0], corners[3], corners[2], corners[1]] : corners
            return centeredHighlightBand(ordered, thickness: line.displayThickness(in: size), extendsEnds: !line.isExactSelection)
        }

        let lineRect = line.displayRect(in: size)
        let extensionLength: CGFloat = line.isExactSelection ? 0 : 6
        if line.isVertical {
            let width = min(max(lineRect.width * 0.56, 9), 18)
            return Path(roundedRect: CGRect(x: lineRect.midX - width / 2, y: lineRect.minY - extensionLength,
                                           width: width, height: lineRect.height + extensionLength * 2), cornerRadius: 4)
        }
        let bandHeight = min(max(lineRect.height * 0.56, 9), 18)
        let rect = CGRect(
            x: lineRect.minX - extensionLength,
            y: lineRect.midY - bandHeight / 2,
            width: lineRect.width + extensionLength * 2,
            height: bandHeight
        )
        return Path(roundedRect: rect, cornerRadius: max(bandHeight * 0.48, 4))
    }

    private func centeredHighlightBand(_ corners: [CGPoint], thickness: CGFloat, extendsEnds: Bool) -> Path {
        let leftMidpoint = midpoint(corners[0], corners[3])
        let rightMidpoint = midpoint(corners[1], corners[2])
        let dx = rightMidpoint.x - leftMidpoint.x
        let dy = rightMidpoint.y - leftMidpoint.y
        let length = max(hypot(dx, dy), 0.001)
        let direction = CGPoint(x: dx / length, y: dy / length)
        let normal = CGPoint(x: -direction.y, y: direction.x)
        let halfHeight = min(max(thickness * 0.34, 4.5), 9)
        let extensionLength: CGFloat = extendsEnds ? min(max(thickness * 0.18, 3), 7) : 0
        let start = CGPoint(
            x: leftMidpoint.x - direction.x * extensionLength,
            y: leftMidpoint.y - direction.y * extensionLength
        )
        let end = CGPoint(
            x: rightMidpoint.x + direction.x * extensionLength,
            y: rightMidpoint.y + direction.y * extensionLength
        )
        let bandCorners = [
            CGPoint(x: start.x + normal.x * halfHeight, y: start.y + normal.y * halfHeight),
            CGPoint(x: end.x + normal.x * halfHeight, y: end.y + normal.y * halfHeight),
            CGPoint(x: end.x - normal.x * halfHeight, y: end.y - normal.y * halfHeight),
            CGPoint(x: start.x - normal.x * halfHeight, y: start.y - normal.y * halfHeight)
        ]

        return Path { path in
            guard let firstPoint = bandCorners.first else { return }
            path.move(to: firstPoint)
            bandCorners.dropFirst().forEach { path.addLine(to: $0) }
            path.closeSubpath()
        }
    }

    private func midpoint(_ firstPoint: CGPoint, _ secondPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: (firstPoint.x + secondPoint.x) / 2,
            y: (firstPoint.y + secondPoint.y) / 2
        )
    }
}

private struct LiveHighlighterStrokeOverlay: View {
    let points: [CGPoint]
    let tone: StickyTone

    var body: some View {
        GeometryReader { _ in
            let renderPoints = points

            if renderPoints.count > 1 {
                let simplifiedPoints = simplifiedStrokePoints(renderPoints)
                let width = highlighterWidth(for: renderPoints)
                let path = smoothPath(simplifiedPoints)
                let mainRibbonPath = ribbonPath(for: simplifiedPoints, width: width)
                let glowRibbonPath = ribbonPath(for: simplifiedPoints, width: width * 1.12)

                ZStack {
                    glowRibbonPath
                        .fill(tone.paper.opacity(0.08))

                    mainRibbonPath
                        .fill(tone.paper.opacity(0.24))

                    path
                        .stroke(
                            tone.paper.opacity(0.06),
                            style: StrokeStyle(lineWidth: max(width * 0.48, 6), lineCap: .butt, lineJoin: .round)
                        )

                    path
                        .offsetBy(dx: 0, dy: -width * 0.12)
                        .stroke(
                            Color.white.opacity(0.025),
                            style: StrokeStyle(lineWidth: max(width * 0.12, 1.6), lineCap: .round, lineJoin: .round)
                        )
                }
            }
        }
        .allowsHitTesting(false)
        .transaction { transaction in
            transaction.animation = nil
        }
    }

    private func highlighterWidth(for points: [CGPoint]) -> CGFloat {
        17
    }

    private func smoothPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.move(to: points[0])

        guard points.count > 2 else {
            path.addLine(to: points[1])
            return path
        }

        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let midpoint = CGPoint(
                x: (previous.x + current.x) / 2,
                y: (previous.y + current.y) / 2
            )
            path.addQuadCurve(to: midpoint, control: previous)
        }

        if let last = points.last {
            path.addLine(to: last)
        }

        return path
    }

    private func simplifiedStrokePoints(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }

        return points.reduce(into: [CGPoint]()) { result, point in
            guard let lastPoint = result.last else {
                result.append(point)
                return
            }

            if hypot(lastPoint.x - point.x, lastPoint.y - point.y) >= 4 {
                result.append(point)
            }
        }
    }

    private func ribbonPath(for points: [CGPoint], width: CGFloat) -> Path {
        guard points.count > 1 else { return Path() }

        let halfWidth = width / 2
        let leftEdge = points.indices.map { index in
            let normal = strokeNormal(at: index, in: points)
            return CGPoint(
                x: points[index].x + normal.x * halfWidth,
                y: points[index].y + normal.y * halfWidth
            )
        }
        let rightEdge = points.indices.map { index in
            let normal = strokeNormal(at: index, in: points)
            return CGPoint(
                x: points[index].x - normal.x * halfWidth,
                y: points[index].y - normal.y * halfWidth
            )
        }

        return Path { path in
            guard let firstPoint = leftEdge.first else { return }
            path.move(to: firstPoint)
            leftEdge.dropFirst().forEach { path.addLine(to: $0) }
            rightEdge.reversed().forEach { path.addLine(to: $0) }
            path.closeSubpath()
        }
    }

    private func strokeNormal(at index: Int, in points: [CGPoint]) -> CGPoint {
        let previousPoint = points[max(index - 1, 0)]
        let nextPoint = points[min(index + 1, points.count - 1)]
        let dx = nextPoint.x - previousPoint.x
        let dy = nextPoint.y - previousPoint.y
        let length = max(hypot(dx, dy), 0.001)
        return CGPoint(x: -dy / length, y: dx / length)
    }
}

private struct CameraStrokeLineMatch {
    let id: CameraRecognizedTextLine.ID
    let score: CGFloat
}

private struct CameraGestureSelectionResult {
    let selectedIDs: Set<CameraRecognizedTextLine.ID>
    let candidateCount: Int
    let debugSummary: String
}

private struct CameraDraftHighlight: Identifiable {
    let id: Int
    let lines: [CameraRecognizedTextLine]
}

private struct PendingCameraGesture: Identifiable {
    let id: Int
    let points: [CGPoint]
    let dragRects: [CGRect]
    let mode: CameraGestureSelectionMode
}

private enum CameraPrimaryCaptureMode: Equatable {
    case live
    case freezing
    case frozen
}

private enum CameraPrimaryCaptureAction: Equatable {
    case capture
    case wholePage
    case markedText
    case drawnHighlights(Int)
    case selectedText

    var title: String {
        switch self {
        case .capture: String(localized: LocalizedStringResource("글 캡처", locale: AppLocale.uiLocale))
        case .wholePage: String(localized: LocalizedStringResource("모든 글 저장", locale: AppLocale.uiLocale))
        case .markedText: String(localized: LocalizedStringResource("표시한 글 저장", locale: AppLocale.uiLocale))
        case .drawnHighlights(let count): String(localized: LocalizedStringResource("\(count)곳 저장", locale: AppLocale.uiLocale))
        case .selectedText: String(localized: LocalizedStringResource("자동 저장", locale: AppLocale.uiLocale))
        }
    }

    var systemImage: String {
        switch self {
        case .capture: "camera.fill"
        case .wholePage: "doc.text.magnifyingglass"
        case .markedText: "highlighter"
        case .drawnHighlights: "square.and.arrow.down"
        case .selectedText: "checkmark"
        }
    }
}

private struct CameraPrimaryCaptureControls: View {
    @Environment(\.captureTutorial) private var tutorial
    @Binding var selectedPhotoItem: PhotosPickerItem?
    let action: CameraPrimaryCaptureAction
    let canCapture: Bool
    let isBusy: Bool
    let showsRetake: Bool
    let showsGuidance: Bool
    var markedPassageCount = 0
    let canErase: Bool
    let primaryAction: () -> Void
    let retakeAction: () -> Void
    let erase: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            if action != .capture && showsGuidance && tutorial?.step != .selection {
                Group {
                    if action == .markedText {
                        Text("이미 표시한 \(markedPassageCount)곳을 찾았어요 · 직접 그으면 바뀌어요")
                    } else if case .drawnHighlights = action {
                        Text("다른 곳도 그어 더할 수 있어요 · 지우개는 하나씩 되돌려요")
                    } else {
                        Text("밑줄이나 네모를 그려서 원하는 문장을 선택")
                    }
                }
                .font(.overline(.footnote, weight: .regular))
                .foregroundStyle(Color.overlineMutedInk)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .allowsHitTesting(false)
            }

            captureButtons
        }
    }

    @ViewBuilder
    private var captureButtons: some View {
        if showsRetake {
            HStack(spacing: 8) {
                CaptureSecondaryActionButton(title: String(localized: LocalizedStringResource("다시 캡처", locale: AppLocale.uiLocale)), systemImage: "arrow.counterclockwise", action: retakeAction)
                    .disabled(isBusy)
                CaptureSecondaryActionButton(title: action.title, systemImage: action.systemImage, isBusy: isBusy, action: primaryAction)
                    .disabled(isBusy)
                CameraSelectionEraserButton(isEnabled: canErase, action: erase)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, 8)
        } else {
            liveCaptureButtons
        }
    }

    private var liveCaptureButtons: some View {
        ZStack {
            Button(action: primaryAction) {
                HStack(spacing: 8) {
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: action.systemImage)
                    }

                    Text(action.title)
                }
                .frame(minWidth: 100)
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(OverlineActionStyle(prominent: true))
            .disabled(isBusy || !canCapture)
            .accessibilityLabel(action.title)
            .tutorialHighlight(tutorial?.step == .capture, cornerRadius: 30)

            Group {
                if canErase {
                    CameraSelectionEraserButton(isEnabled: canErase, action: erase)
                } else {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Image(systemName: "photo.badge.plus")
                            .font(.overline(.callout, weight: .bold))
                            .foregroundStyle(Color.overlineAccent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                    .accessibilityLabel("사진 불러오기")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .padding(.horizontal, 8)
    }
}

private enum CameraCaptureFeedbackPhase: Equatable {
    case idle
    case drawing
    case manualReady
    case holding
    case reading
    case saving

    var isVisible: Bool {
        switch self {
        case .holding, .reading, .saving:
            return true
        case .idle, .drawing, .manualReady:
            return false
        }
    }

    var text: String {
        switch self {
        case .idle, .drawing:
            return ""
        case .manualReady:
            return String(localized: LocalizedStringResource("인식 대기", locale: AppLocale.uiLocale))
        case .holding:
            return String(localized: LocalizedStringResource("잠시 그대로 있어 주세요", locale: AppLocale.uiLocale))
        case .reading:
            return String(localized: LocalizedStringResource("글조각 읽는 중", locale: AppLocale.uiLocale))
        case .saving:
            return String(localized: LocalizedStringResource("저장하는 중", locale: AppLocale.uiLocale))
        }
    }

    var systemImage: String {
        switch self {
        case .idle, .drawing:
            return "sparkles"
        case .manualReady:
            return "text.viewfinder"
        case .holding:
            return "hand.raised"
        case .reading:
            return "text.viewfinder"
        case .saving:
            return "checkmark.circle"
        }
    }

    var showsProgress: Bool {
        switch self {
        case .reading, .saving:
            return true
        case .idle, .drawing, .manualReady, .holding:
            return false
        }
    }
}

private struct CameraCaptureFeedbackPill: View {
    let phase: CameraCaptureFeedbackPhase

    var body: some View {
        if phase.isVisible {
            HStack(spacing: 8) {
                if phase.showsProgress {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white.opacity(0.78))
                        .frame(width: 16, height: 16)
                } else {
                    Image(systemName: phase.systemImage)
                        .font(.overline(.caption, weight: .semibold))
                        .frame(width: 16, height: 16)
                }

                Text(phase.text)
                    .font(.overline(.caption, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .cameraCaptureFeedbackSurface()
            .transition(
                .move(edge: .bottom)
                    .combined(with: .opacity)
                    .combined(with: .scale(scale: 0.96))
            )
            .accessibilityLabel(phase.text)
        }
    }
}

private struct CompletedCameraCaptureActions: View {
    let canContinue: Bool
    let canErase: Bool
    let startNew: () -> Void
    let continueCapture: () -> Void
    let erase: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            actionButton(
                String(localized: LocalizedStringResource("새로 밑줄긋기", locale: AppLocale.uiLocale)),
                systemImage: "plus", action: startNew
            )

            if canContinue {
                actionButton(
                    String(localized: LocalizedStringResource("이어서 밑줄긋기", locale: AppLocale.uiLocale)),
                    systemImage: "text.append", action: continueCapture
                )
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            CameraSelectionEraserButton(isEnabled: canErase, action: erase)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .padding(.horizontal, 8)
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        CaptureSecondaryActionButton(title: title, systemImage: systemImage, action: action)
    }
}

private struct CaptureSecondaryActionButton: View {
    let title: String
    let systemImage: String
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Color.overlineAccent)
                } else {
                    Image(systemName: systemImage)
                }
                Text(title)
            }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(OverlineActionStyle())
        .accessibilityLabel(title)
    }
}

private struct CameraSelectionEraserButton: View {
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        if isEnabled {
            eraserButton
        }
    }

    private var eraserButton: some View {
        Button(action: action) {
            Image(systemName: "eraser")
                .font(.overline(.headline, weight: .semibold))
                .foregroundStyle(Color.overlineMutedInk)
                .frame(width: 44, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("선택 지우기")
        .accessibilityHint("화면의 선택 표시만 지웁니다. 저장된 글조각은 유지됩니다.")
    }
}

private struct ContinuationCaptureStrip: View {
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Label("직전 글조각에 이어 붙이는 중", systemImage: "text.append")
                .font(.overline(.caption, weight: .semibold))
                .foregroundStyle(Color.overlineAccent)

            Spacer(minLength: 8)

            Button(action: cancel) {
                Image(systemName: "xmark")
                    .font(.overline(.caption, weight: .bold))
                    .foregroundStyle(Color.overlineMutedInk)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("이어 밑줄긋기 취소")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.46), lineWidth: 1)
        }
    }
}

private extension View {
    func cameraCaptureFeedbackSurface() -> some View {
        self.overlineControlSurface(interactive: false)
    }
}

private enum CameraGestureSelectionMode: String {
    case line
    case region
}

private struct CameraRecognitionProfile {
    let isWarmup: Bool
    let startDelay: TimeInterval
    let duration: TimeInterval
    let timeout: TimeInterval
    let maxFrames: Int
    let minimumFrameInterval: TimeInterval

    var startDelayNanoseconds: UInt64 {
        UInt64(startDelay * 1_000_000_000)
    }

    var startDelayMilliseconds: Int {
        Int((startDelay * 1000).rounded())
    }

    var durationMilliseconds: Int {
        Int((duration * 1000).rounded())
    }

    var minimumFrameIntervalMilliseconds: Int {
        Int((minimumFrameInterval * 1000).rounded())
    }

    static let warmup = CameraRecognitionProfile(
        isWarmup: true,
        startDelay: 0.34,
        duration: 4.0,
        timeout: 4.35,
        maxFrames: 8,
        minimumFrameInterval: 0.30
    )

    static let normal = CameraRecognitionProfile(
        isWarmup: false,
        startDelay: 0.16,
        duration: 2.6,
        timeout: 2.95,
        maxFrames: 5,
        minimumFrameInterval: 0.24
    )
}

private struct CameraStrokeAxis {
    let origin: CGPoint
    let direction: CGVector
    let projectionRange: ClosedRange<CGFloat>

    func projection(of point: CGPoint) -> CGFloat {
        (point.x - origin.x) * direction.dx + (point.y - origin.y) * direction.dy
    }

    func perpendicularDistance(to point: CGPoint) -> CGFloat {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        return dx * (-direction.dy) + dy * direction.dx
    }
}

private enum CaptureMessage: Equatable {
    case processing
    case captured(lineCount: Int)
    case saved(lineCount: Int, confidence: Float?, durationMilliseconds: Int?)
    case continued
    case memoSaved
    case tagsSuggested
    case guidance(String)
    case error(String)

    var isSaveConfirmation: Bool {
        switch self {
        case .saved, .continued: true
        default: false
        }
    }

    var systemImage: String {
        switch self {
        case .processing:
            return "text.viewfinder"
        case .captured:
            return "square.and.pencil"
        case .saved, .continued, .memoSaved:
            return "checkmark.circle.fill"
        case .tagsSuggested:
            return "tag.fill"
        case .guidance:
            return "hand.draw"
        case .error:
            return "exclamationmark.circle"
        }
    }

    var text: String {
        switch self {
        case .processing:
            return String(localized: LocalizedStringResource("글조각 정리 중", locale: AppLocale.uiLocale))
        case .captured(let lineCount):
            return lineCount > 0 ? "\(lineCount)줄 준비됨" : String(localized: LocalizedStringResource("글조각 준비됨", locale: AppLocale.uiLocale))
        case .saved:
            return String(localized: LocalizedStringResource("글조각 저장됨", locale: AppLocale.uiLocale))
        case .continued:
            return "두 페이지가 한 글조각으로 저장됨"
        case .memoSaved:
            return String(localized: LocalizedStringResource("메모 반영됨", locale: AppLocale.uiLocale))
        case .tagsSuggested:
            return "태그 추천됨"
        case .guidance(let message):
            return message
        case .error(let message):
            return message
        }
    }

    var color: Color {
        switch self {
        case .processing, .captured:
            return Color.overlineAccent
        case .saved, .continued, .memoSaved, .tagsSuggested:
            return Color.overlineAccent
        case .guidance:
            return Color.overlineMutedInk
        case .error:
            return Color.overlineCoral
        }
    }

    var allowsLastSavedDeletion: Bool {
        switch self {
        case .saved, .continued, .memoSaved, .tagsSuggested:
            return true
        case .processing, .captured, .guidance, .error:
            return false
        }
    }
}

private struct CaptureStatusStrip: View {
    let message: CaptureMessage
    let deleteAction: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Label(message.text, systemImage: message.systemImage)
                .font(.overline(.caption, weight: .semibold))
                .foregroundStyle(message.color)
                .lineLimit(2)

            Spacer(minLength: 8)

            if let deleteAction {
                Button(action: deleteAction) {
                    Image(systemName: "trash")
                        .font(.overline(.caption, weight: .bold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.overlineCoral.opacity(0.82))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("방금 저장한 글조각 삭제")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 12)
        .padding(.trailing, deleteAction == nil ? 12 : 8)
        .padding(.vertical, 10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.46), lineWidth: 1)
        }
    }
}

private struct CameraHUD: View {
    let scannerStatus: CameraScannerStatus
    let isRecognizingText: Bool
    let isTorchOn: Bool
    let isLowLight: Bool
    let frameBrightness: Float?
    let canToggleTorch: Bool
    let toggleTorch: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Spacer()

            if showsCameraSettingsButton {
                Button(action: openSettings) {
                    HUDIconButton(systemImage: "gearshape")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("카메라 권한 설정 열기")
            }

            Button(action: toggleTorch) {
                HUDIconButton(
                    systemImage: torchSystemImage,
                    isActive: isTorchOn || isLowLight,
                    tint: torchTint,
                    isEnabled: canToggleTorch
                )
            }
            .buttonStyle(.plain)
            .disabled(!canToggleTorch)
            .accessibilityLabel(isTorchOn ? "플래시 끄기" : "플래시 켜기")
            .accessibilityValue(torchAccessibilityValue)
        }
    }

    private var showsCameraSettingsButton: Bool {
        guard case .unavailable(let message) = scannerStatus else { return false }
        return message.contains("권한")
    }

    private var torchSystemImage: String {
        isTorchOn ? "bolt.fill" : "bolt.slash.fill"
    }

    private var torchTint: Color {
        if isTorchOn {
            return Color.overlineHighlight
        }
        return .white.opacity(isLowLight ? 0.92 : 0.72)
    }

    private var torchAccessibilityValue: String {
        guard let frameBrightness else {
            return canToggleTorch ? (isTorchOn ? String(localized: LocalizedStringResource("켜짐", locale: AppLocale.uiLocale)) : String(localized: LocalizedStringResource("꺼짐", locale: AppLocale.uiLocale))) : String(localized: LocalizedStringResource("사용할 수 없음", locale: AppLocale.uiLocale))
        }

        let brightnessPercent = Int((frameBrightness * 100).rounded())
        let torchState = isTorchOn ? String(localized: LocalizedStringResource("켜짐", locale: AppLocale.uiLocale)) : String(localized: LocalizedStringResource("꺼짐", locale: AppLocale.uiLocale))
        if isLowLight {
            return "\(torchState), 어두움, 밝기 \(brightnessPercent)%"
        }
        return "\(torchState), 밝기 \(brightnessPercent)%"
    }
}

private struct HUDIconButton: View {
    let systemImage: String
    var isActive = false
    var tint: Color = .white
    var isEnabled = true

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(isEnabled ? tint : .white.opacity(0.38))
            .symbolRenderingMode(.hierarchical)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
    }
}

private extension StickyTone {
    var memoPaperGradientColors: [Color] {
        switch self {
        case .yellow:
            [
                Color(red: 1.00, green: 0.91, blue: 0.48),
                Color(red: 0.97, green: 0.80, blue: 0.38)
            ]
        case .rose:
            [
                Color(red: 1.00, green: 0.75, blue: 0.80),
                Color(red: 0.96, green: 0.58, blue: 0.68)
            ]
        case .blue:
            [
                Color(red: 0.73, green: 0.88, blue: 0.98),
                Color(red: 0.53, green: 0.77, blue: 0.91)
            ]
        case .mint:
            [
                Color(red: 0.75, green: 0.91, blue: 0.80),
                Color(red: 0.55, green: 0.80, blue: 0.66)
            ]
        case .purple:
            [
                Color(red: 0.85, green: 0.78, blue: 0.97),
                Color(red: 0.72, green: 0.61, blue: 0.89)
            ]
        }
    }
}

private struct MemoComposerCard: View {
    @Binding var memo: String
    let tone: StickyTone
    let hasPendingCapture: Bool
    let canSave: Bool
    let isListening: Bool
    let voiceErrorMessage: String?
    let toggleVoiceMemo: () -> Void
    let save: () -> Void
    let openSettings: () -> Void
    @FocusState private var isMemoFocused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                MemoPaperLines(lineCount: lineCount)

                if memo.isEmpty {
                    Text(hasPendingCapture ? "필요하면 메모 추가" : "떠오른 생각을 바로 적기")
                        .font(.system(size: MemoNoteMetrics.fontSize, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.overlineMutedInk.opacity(0.62))
                        .padding(.top, MemoNoteMetrics.textTopInset)
                        .padding(.leading, MemoNoteMetrics.textLeadingInset)
                        .padding(.trailing, MemoNoteMetrics.actionButtonSpace)
                }

                TextEditor(text: $memo)
                    .font(.system(size: MemoNoteMetrics.fontSize, weight: .medium, design: .rounded))
                    .lineSpacing(MemoNoteMetrics.lineSpacing)
                    .foregroundStyle(Color.overlineInk)
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                    .frame(height: noteHeight - MemoNoteMetrics.editorTopInset)
                    .padding(.top, MemoNoteMetrics.editorTopInset)
                    .padding(.leading, MemoNoteMetrics.editorLeadingInset)
                    .padding(.trailing, MemoNoteMetrics.actionButtonSpace)
                    .accessibilityLabel("Memo")
                    .focused($isMemoFocused)
            }
            .frame(height: noteHeight)

            HStack(spacing: 2) {
                Button(action: toggleVoiceMemo) {
                    Image(systemName: isListening ? "stop.circle.fill" : "mic")
                        .font(.overline(.subheadline, weight: .bold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isListening ? Color.overlineCoral.opacity(0.82) : Color.overlineInk.opacity(0.54))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isListening ? "음성 메모 중지" : "음성 메모 시작")

                Button(action: save) {
                    Image(systemName: "checkmark")
                        .font(.overline(.subheadline, weight: .bold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(canSave ? Color.overlineInk.opacity(0.66) : Color.overlineInk.opacity(0.24))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .disabled(!canSave)
                .accessibilityLabel(hasPendingCapture ? "글조각 저장" : "메모 저장")
            }
            .padding(.top, MemoNoteMetrics.actionButtonTopInset)
            .padding(.trailing, MemoNoteMetrics.actionButtonTrailingInset)
            .frame(maxWidth: .infinity, alignment: .topTrailing)

            if let voiceErrorMessage {
                HStack(alignment: .bottom, spacing: 8) {
                    Text(voiceErrorMessage)
                        .font(.overline(.caption2, weight: .semibold))
                        .foregroundStyle(Color.overlineCoral)
                        .lineLimit(2)

                    if showsVoiceSettingsButton {
                        Button(action: openSettings) {
                            Label("설정", systemImage: "gearshape")
                                .font(.overline(.caption2, weight: .bold))
                                .foregroundStyle(Color.overlineInk.opacity(0.66))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("음성 메모 권한 설정 열기")
                    }
                }
                .padding(.leading, MemoNoteMetrics.textLeadingInset)
                .padding(.trailing, MemoNoteMetrics.actionButtonSpace)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .background(
            LinearGradient(
                colors: tone.memoPaperGradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(alignment: .top) {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.34))
                .frame(width: 92, height: 14)
                .offset(y: -7)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.overlineInk.opacity(0.10), lineWidth: 1)
        }
        .frame(height: noteHeight)
        .animation(.smooth(duration: 0.22, extraBounce: 0.02), value: tone)
    }

    private var lineCount: Int {
        let estimatedTypedLines = memo.isEmpty ? 1 : memo
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                max(1, Int(ceil(Double(line.count) / MemoNoteMetrics.charactersPerLine)))
            }
            .reduce(0, +)

        return min(max(estimatedTypedLines + 2, MemoNoteMetrics.minimumLineCount), MemoNoteMetrics.maximumLineCount)
    }

    private var noteHeight: CGFloat {
        MemoNoteMetrics.topInset + MemoNoteMetrics.bottomInset + CGFloat(lineCount) * MemoNoteMetrics.lineHeight
    }

    private var showsVoiceSettingsButton: Bool {
        guard let voiceErrorMessage else { return false }
        return voiceErrorMessage.contains("권한")
    }
}

private struct CaptureMetadataBar: View {
    @Binding var pageReference: String
    @Binding var tagsText: String
    @Binding var selectedTone: StickyTone

    var body: some View {
        HStack(spacing: 4) {
            PageReferenceField(pageNumber: $pageReference)
            .frame(width: 74)

            TagEntryField(tagsText: $tagsText)
            .frame(maxWidth: .infinity)

            HighlightTonePicker(selectedTone: $selectedTone)
        }
        .padding(.horizontal, 2)
    }
}

private struct PageReferenceField: View {
    @Binding var pageNumber: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "text.book.closed")
                .font(.overline(.caption, weight: .semibold))
                .foregroundStyle(Color.overlineInk.opacity(0.38))
                .frame(width: 15)

            HStack(spacing: 0) {
                Text("p.")
                    .font(.overline(.caption, weight: .semibold))
                    .foregroundStyle(Color.overlineInk.opacity(0.52))

                TextField("42", text: $pageNumber)
                    .keyboardType(.numberPad)
                    .onChange(of: pageNumber) { _, newValue in
                        let filteredValue = filteredPageNumber(newValue)
                        guard filteredValue != newValue else { return }
                        pageNumber = filteredValue
                    }
            }
            .font(.overline(.caption, weight: .semibold))
            .foregroundStyle(Color.overlineInk.opacity(0.68))
            .tint(Color.overlineAccent)
            .lineLimit(1)
        }
        .frame(minWidth: 58, minHeight: 28)
        .padding(.horizontal, 4)
    }
}

private struct TagEntryField: View {
    @Binding var tagsText: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "tag")
                .font(.overline(.caption, weight: .semibold))
                .foregroundStyle(Color.overlineInk.opacity(0.38))
                .frame(width: 15)

            TextField("태그", text: $tagsText)
                .font(.overline(.caption, weight: .semibold))
                .foregroundStyle(Color.overlineInk.opacity(0.68))
                .tint(Color.overlineAccent)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .lineLimit(1)
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 4)
    }
}

private func filteredPageNumber(_ value: String) -> String {
    String(value.filter { $0.isNumber }.prefix(4))
}

private func pageNumberInput(from pageReference: String) -> String? {
    Highlight.firstPageNumber(in: pageReference).map(String.init)
}

private struct MemoPaperLines: View {
    let lineCount: Int

    var body: some View {
        GeometryReader { proxy in
            ForEach(0..<lineCount, id: \.self) { index in
                let y = MemoNoteMetrics.firstRuleOffset + CGFloat(index) * MemoNoteMetrics.lineHeight

                Path { path in
                    path.move(to: CGPoint(x: MemoNoteMetrics.ruleHorizontalInset, y: y))
                    path.addLine(to: CGPoint(x: proxy.size.width - MemoNoteMetrics.ruleHorizontalInset, y: y))
                }
                .stroke(Color.overlineInk.opacity(0.10), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
    }
}

private enum MemoNoteMetrics {
    static let fontSize: CGFloat = 17
    static let lineSpacing: CGFloat = 14
    static let lineHeight: CGFloat = 34
    static let topInset: CGFloat = 18
    static let bottomInset: CGFloat = 20
    static let firstRuleOffset: CGFloat = 49
    static let textTopInset: CGFloat = 30
    static let textLeadingInset: CGFloat = 21
    static let editorTopInset: CGFloat = 17
    static let editorLeadingInset: CGFloat = 13
    static let ruleHorizontalInset: CGFloat = 23
    static let actionButtonSpace: CGFloat = 80
    static let actionButtonTopInset: CGFloat = 10
    static let actionButtonTrailingInset: CGFloat = 12
    static let minimumLineCount = 6
    static let maximumLineCount = 10
    static let charactersPerLine = 22.0
}

#Preview {
    NavigationStack {
        CaptureView(cameraScanner: CameraTextScanner(), isActive: true)
            .navigationTitle("캡처")
    }
    .environment(ReadingLibrary.preview)
    .environment(LLMSettingsStore())
}
