import SwiftUI
import Observation
import AppKit
import os

private let pasteLog = Logger(subsystem: "app.blitztext.mac", category: "paste")

enum PopoverPage: Equatable {
    case main
    case onboarding
    case settings
    case workflow
}

@Observable
@MainActor
final class AppState {
    private static let pasteRetryInitialAttempts = 22
    private static let concealedPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    var activeWorkflow: (any Workflow)?
    var page: PopoverPage = .main
    var isPopoverShown = false
    var menuBarStatus: MenuBarStatus = .idle {
        didSet {
            guard oldValue != menuBarStatus else { return }
            onMenuBarStatusChange?(menuBarStatus)
        }
    }
    var accessibilityPermissionGranted = false
    var localModelDownloadProgress: Double?
    var localModelDownloadStatusText: String?
    var localModelDownloadErrorText: String?
    var onMenuBarStatusChange: ((MenuBarStatus) -> Void)?
    private var activeLaunchSource: WorkflowLaunchSource = .manual
    private var activePasteTarget: PasteTarget?
    private var lastPopoverPasteTarget: PasteTarget?
    private var menuBarStatusResetTask: Task<Void, Never>?
    private var workflowCleanupTask: Task<Void, Never>?

    // Persisted settings
    var appSettings: AppSettings {
        didSet {
            saveSettings()
            syncHotkeyCombinations()
            prewarmLocalTranscriptionIfNeeded()
        }
    }
    var transcriptionSettings: TranscriptionSettings {
        didSet { saveSettings() }
    }
    var textImprovementSettings: TextImprovementSettings {
        didSet { saveSettings() }
    }
    var dampfAblassenSettings: DampfAblassenSettings {
        didSet { saveSettings() }
    }
    var emojiTextSettings: EmojiTextSettings {
        didSet { saveSettings() }
    }

    // Hotkeys
    let hotkeyService = HotkeyService()

    // Computed
    var isConfigured: Bool {
        isWorkflowAvailable(.transcription)
            || isWorkflowAvailable(.textImprover)
            || isWorkflowAvailable(.dampfAblassen)
            || isWorkflowAvailable(.emojiText)
    }
    var shouldShowOnboarding: Bool {
        !isConfigured && !appSettings.hasSeenOnboarding
    }

    var currentPhase: WorkflowPhase {
        activeWorkflow?.phase ?? .idle
    }

    init() {
        self.appSettings = Self.loadAppSettings()
        self.transcriptionSettings = Self.loadTranscriptionSettings()
        self.textImprovementSettings = Self.loadTextImprovementSettings()
        self.dampfAblassenSettings = Self.loadDampfAblassenSettings()
        self.emojiTextSettings = Self.loadEmojiTextSettings()
        refreshAccessibilityPermission()
        syncHotkeyCombinations()
        autoSelectFastLocalModelIfNeeded()
        prewarmLocalTranscriptionIfNeeded()
    }

    // MARK: - Custom Display Names

    func displayName(for type: WorkflowType) -> String {
        switch type {
        case .textImprover:
            let name = textImprovementSettings.customName.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? type.displayName : name
        case .dampfAblassen:
            let name = dampfAblassenSettings.customName.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? type.displayName : name
        case .emojiText:
            let name = emojiTextSettings.customName.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? type.displayName : name
        default:
            return type.displayName
        }
    }

    func workflowSubtitle(for type: WorkflowType) -> String {
        switch type {
        case .transcription:
            switch appSettings.speechProvider {
            case .localWhisperKit:
                return selectedLocalModelIsInstalled
                    ? "Lokal: \(selectedLocalModelDisplayName)."
                    : "Lokales WhisperKit-Modell fehlt."
            case .openAI:
                return KeychainService.isConfigured
                    ? "Remote: OpenAI Whisper."
                    : "OpenAI Key fehlt."
            }
        case .localTranscription:
            return "Nur lokal. Kein Server."
        case .textImprover, .dampfAblassen, .emojiText:
            guard speechProviderIsAvailable else {
                return speechProviderUnavailableText
            }
            switch appSettings.textProvider {
            case .ollama:
                return appSettings.ollamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Ollama-Modell fehlt."
                    : "Text lokal mit Ollama: \(appSettings.ollamaModel)."
            case .openAI:
                return KeychainService.isConfigured
                    ? "Text remote mit OpenAI."
                    : "OpenAI Key fehlt."
            case .azureFoundryClaude:
                return azureFoundryTextProviderIsConfigured
                    ? "Text remote mit Azure Foundry Claude."
                    : azureFoundryUnavailableText
            }
        }
    }

    func hotkeyLabel(for type: WorkflowType) -> String {
        hotkeyCombination(for: type).displayLabel
    }

    func hotkeyCombination(for type: WorkflowType) -> HotkeyCombination {
        appSettings.hotkeys[type] ?? HotkeyCombination.defaultCombination(for: type)
    }

    func setHotkeyCombination(_ combination: HotkeyCombination, for type: WorkflowType) {
        appSettings.hotkeys[type] = combination
    }

    func resetHotkeyCombination(for type: WorkflowType) {
        appSettings.hotkeys[type] = HotkeyCombination.defaultCombination(for: type)
    }

    func workflowType(using combination: HotkeyCombination, excluding excludedType: WorkflowType) -> WorkflowType? {
        WorkflowType.allCases.first { type in
            type != excludedType && hotkeyCombination(for: type) == combination
        }
    }

    var resolvedLocalModelName: String {
        LocalTranscriptionService.resolvedModelName(appSettings.selectedLocalTranscriptionModelName)
    }

    var selectedLocalModelDisplayName: String {
        LocalTranscriptionModel.displayName(for: selectedLocalModelName)
    }

    var selectedLocalModelName: String {
        LocalTranscriptionService.normalizedModelName(appSettings.selectedLocalTranscriptionModelName)
    }

    var selectedLocalModelIsInstalled: Bool {
        LocalTranscriptionService.isModelInstalled(selectedLocalModelName)
    }

    var isDownloadingLocalModel: Bool {
        localModelDownloadProgress != nil
    }

    var localModelDownloadButtonTitle: String {
        selectedLocalModelIsInstalled
            ? "\(LocalTranscriptionModel.displayName(for: selectedLocalModelName)) ist installiert"
            : "\(LocalTranscriptionModel.displayName(for: selectedLocalModelName)) installieren"
    }

    var textGenerationConfiguration: TextGenerationConfiguration {
        switch appSettings.textProvider {
        case .ollama:
            return .ollama(baseURL: appSettings.ollamaBaseURL, model: appSettings.ollamaModel)
        case .openAI:
            return .openAI(model: appSettings.openAITextModel)
        case .azureFoundryClaude:
            return .azureFoundryClaude(
                endpoint: appSettings.azureFoundryEndpoint,
                deploymentName: appSettings.azureFoundryDeploymentName,
                apiVersion: appSettings.azureFoundryAPIVersion
            )
        }
    }

    var rewritePipelineConfiguration: RewritePipelineConfiguration {
        RewritePipelineConfiguration(
            transcriptionBackend: appSettings.speechProvider == .localWhisperKit ? .local : .remote,
            localTranscriptionModelName: selectedLocalModelName,
            remoteTranscriptionModelName: appSettings.openAISpeechModel,
            textGenerationConfiguration: textGenerationConfiguration
        )
    }

    var providerSummaryTitle: String {
        switch (appSettings.speechProvider, appSettings.textProvider) {
        case (.localWhisperKit, .ollama):
            return "Lokal: WhisperKit + Ollama"
        case (.localWhisperKit, _):
            return "Hybrid: WhisperKit + \(appSettings.textProvider.displayName)"
        case (.openAI, .ollama):
            return "Hybrid: OpenAI Whisper + Ollama"
        case (.openAI, _):
            return "Remote: OpenAI Whisper + \(appSettings.textProvider.displayName)"
        }
    }

    var providerSummaryDetail: String {
        "\(speechProviderDetail) · \(textProviderDetail)"
    }

    var speechProviderIsAvailable: Bool {
        switch appSettings.speechProvider {
        case .localWhisperKit:
            return selectedLocalModelIsInstalled
        case .openAI:
            return KeychainService.isConfigured
        }
    }

    var textProviderIsAvailable: Bool {
        switch appSettings.textProvider {
        case .ollama:
            return !appSettings.ollamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .openAI:
            return KeychainService.isConfigured
        case .azureFoundryClaude:
            return azureFoundryTextProviderIsConfigured
        }
    }

    var speechProviderDetail: String {
        switch appSettings.speechProvider {
        case .localWhisperKit:
            return selectedLocalModelIsInstalled
                ? "Speech lokal mit \(selectedLocalModelDisplayName)"
                : "\(selectedLocalModelDisplayName) fehlt"
        case .openAI:
            return KeychainService.isConfigured ? "Speech via OpenAI \(resolvedOpenAISpeechModel)" : "OpenAI Key fehlt"
        }
    }

    var textProviderDetail: String {
        switch appSettings.textProvider {
        case .ollama:
            let model = appSettings.ollamaModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return model.isEmpty ? "Ollama Modell fehlt" : "Text via Ollama \(model)"
        case .openAI:
            return KeychainService.isConfigured ? "Text via OpenAI \(resolvedOpenAITextModel)" : "OpenAI Key fehlt"
        case .azureFoundryClaude:
            return azureFoundryTextProviderIsConfigured
                ? "Text via Azure Foundry \(resolvedAzureFoundryDeploymentName)"
                : azureFoundryUnavailableText
        }
    }

    private var speechProviderUnavailableText: String {
        switch appSettings.speechProvider {
        case .localWhisperKit:
            return "Lokales WhisperKit-Modell fehlt."
        case .openAI:
            return "OpenAI Key für Transkription fehlt."
        }
    }

    var resolvedOpenAISpeechModel: String {
        let model = appSettings.openAISpeechModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? AppSettings.defaultOpenAISpeechModel : model
    }

    var resolvedOpenAITextModel: String {
        let model = appSettings.openAITextModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? "\(RewriteModel.fastEdit.rawValue)/\(RewriteModel.rageMode.rawValue)" : model
    }

    var resolvedAzureFoundryDeploymentName: String {
        let deployment = appSettings.azureFoundryDeploymentName.trimmingCharacters(in: .whitespacesAndNewlines)
        return deployment.isEmpty ? "Deployment fehlt" : deployment
    }

    var azureFoundryTextProviderIsConfigured: Bool {
        !appSettings.azureFoundryEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !appSettings.azureFoundryDeploymentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !appSettings.azureFoundryAPIVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && hasValue(for: .azureFoundryAPIKey)
    }

    var azureFoundryUnavailableText: String {
        if appSettings.azureFoundryEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Azure Foundry Endpoint fehlt."
        }
        if appSettings.azureFoundryDeploymentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Azure Foundry Deployment fehlt."
        }
        if appSettings.azureFoundryAPIVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Azure Foundry API-Version fehlt."
        }
        if !hasValue(for: .azureFoundryAPIKey) {
            return "Azure Foundry API Key fehlt."
        }
        return "Azure Foundry ist nicht vollständig konfiguriert."
    }

    // MARK: - Workflow Management

    func startWorkflow(_ type: WorkflowType, source: WorkflowLaunchSource = .manual) {
        guard isWorkflowAvailable(type) else {
            if source == .manual {
                page = .settings
            }
            return
        }

        activeWorkflow?.stop()
        menuBarStatusResetTask?.cancel()
        workflowCleanupTask?.cancel()
        activeLaunchSource = source
        activePasteTarget = capturePasteTarget(for: source)

        switch type {
        case .transcription:
            let workflow = TranscriptionWorkflow(
                customTerms: textImprovementSettings.customTerms,
                language: transcriptionSettings.language,
                backend: appSettings.speechProvider == .localWhisperKit ? .local : .remote,
                localModelName: selectedLocalModelName,
                remoteModelName: resolvedOpenAISpeechModel
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .localTranscription:
            let workflow = TranscriptionWorkflow(
                type: .localTranscription,
                customTerms: textImprovementSettings.customTerms,
                language: transcriptionSettings.language,
                backend: .local,
                localModelName: selectedLocalModelName,
                remoteModelName: resolvedOpenAISpeechModel
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .textImprover:
            let workflow = TextImprovementWorkflow(
                settings: textImprovementSettings,
                language: transcriptionSettings.language,
                pipeline: rewritePipelineConfiguration
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .dampfAblassen:
            let workflow = DampfAblassenWorkflow(
                settings: dampfAblassenSettings,
                customTerms: textImprovementSettings.customTerms,
                language: transcriptionSettings.language,
                pipeline: rewritePipelineConfiguration
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .emojiText:
            let workflow = EmojiTextWorkflow(
                settings: emojiTextSettings,
                customTerms: textImprovementSettings.customTerms,
                language: transcriptionSettings.language,
                pipeline: rewritePipelineConfiguration
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()
        }

        page = source.presentsWorkflowPage ? .workflow : .main
    }

    func isWorkflowAvailable(_ type: WorkflowType) -> Bool {
        switch type {
        case .localTranscription:
            return selectedLocalModelIsInstalled
        case .transcription:
            return speechProviderIsAvailable
        case .textImprover, .dampfAblassen, .emojiText:
            return speechProviderIsAvailable && textProviderIsAvailable
        }
    }

    func stopCurrentWorkflow() {
        activeWorkflow?.stop()
    }

    func resetCurrentWorkflow() {
        activeWorkflow?.reset()
        activeWorkflow = nil
        activePasteTarget = nil
        activeLaunchSource = .manual
        menuBarStatusResetTask?.cancel()
        workflowCleanupTask?.cancel()
        menuBarStatus = .idle
        page = .main
    }

    func enableSecureLocalMode() {
        setLocalFirstProviders()
    }

    func setLocalFirstProviders() {
        appSettings.speechProvider = .localWhisperKit
        appSettings.textProvider = .ollama
        appSettings.secureLocalModeEnabled = true
        if !selectedLocalModelIsInstalled {
            installSelectedLocalModel()
        }
    }

    func setRemoteOpenAIProviders() {
        appSettings.speechProvider = .openAI
        appSettings.textProvider = .openAI
        appSettings.secureLocalModeEnabled = false
    }

    func installSelectedLocalModel() {
        guard !isDownloadingLocalModel else { return }

        let modelName = selectedLocalModelName
        localModelDownloadProgress = 0
        localModelDownloadStatusText = "Download startet..."
        localModelDownloadErrorText = nil

        Task {
            do {
                let installedURL = try await LocalTranscriptionService.shared.downloadAndInstall(
                    modelName: modelName
                ) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let clampedProgress = min(max(progress, 0), 1)
                        self.localModelDownloadProgress = clampedProgress
                        self.localModelDownloadStatusText = "Download \(Int(clampedProgress * 100)) %"
                    }
                }

                appSettings.selectedLocalTranscriptionModelName = installedURL.lastPathComponent
                appSettings.speechProvider = .localWhisperKit
                localModelDownloadProgress = nil
                localModelDownloadStatusText = "\(LocalTranscriptionModel.displayName(for: modelName)) ist installiert."
                localModelDownloadErrorText = nil

                try? await LocalTranscriptionService.shared.prepare(modelName: modelName)
            } catch {
                localModelDownloadProgress = nil
                localModelDownloadStatusText = nil
                localModelDownloadErrorText = error.localizedDescription
            }
        }
    }

    func copyToClipboard(_ text: String) {
        writeSensitiveTextToPasteboard(text)
    }

    // MARK: - Auto-Paste

    /// Restores the original target and inserts text. Clipboard + Cmd+V remains
    /// only as a fallback for apps that do not expose writable text via Accessibility.
    private func pasteAtCursor(_ text: String, target: PasteTarget? = nil) {
        if isPopoverShown {
            NotificationCenter.default.post(name: .dismissPopover, object: nil)
        }
        NotificationCenter.default.post(name: .hideRecordingIndicator, object: nil)

        // Text immer zuerst in die Zwischenablage, damit er bei jedem Abbruch
        // weiter per Cmd+V eingefügt werden kann.
        writeSensitiveTextToPasteboard(text)
        pasteLog.notice("pasteAtCursor: \(text.count) Zeichen, Ziel: \(target?.bundleIdentifier ?? "keins", privacy: .public)")

        let trusted = AccessibilityPermissionService.isTrusted(promptIfNeeded: true)
        accessibilityPermissionGranted = trusted
        guard trusted else {
            pasteLog.error("Abbruch: Bedienungshilfen nicht freigegeben")
            menuBarStatus = .error(activeWorkflow?.type)
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.attemptPasteTrusted(
                text: text,
                target: target,
                attemptsRemaining: Self.pasteRetryInitialAttempts
            )
        }
    }

    private func writeSensitiveTextToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general

        pasteboard.clearContents()
        pasteboard.declareTypes([.string, Self.concealedPasteboardType], owner: nil)
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: Self.concealedPasteboardType)
    }

    func prepareForPopoverPresentation() {
        lastPopoverPasteTarget = captureCurrentFrontmostApp()
        if let activeWorkflow, activeWorkflow.phase.isActive {
            page = .workflow
        } else if shouldShowOnboarding {
            page = .onboarding
            markOnboardingSeen()
        } else if page == .workflow {
            page = .main
        } else if page == .onboarding {
            page = .main
        }
    }

    func markOnboardingSeen() {
        guard !appSettings.hasSeenOnboarding else { return }
        appSettings.hasSeenOnboarding = true
    }

    // MARK: - API Key Status

    func apiKeyDisplayValue(for key: KeychainKey) -> String {
        guard let value = KeychainService.load(key: key), !value.isEmpty else {
            return ""
        }
        if value.count > 8 {
            return String(value.prefix(4)) + " \u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}"
        }
        return "\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}"
    }

    func hasValue(for key: KeychainKey) -> Bool {
        guard let value = KeychainService.load(key: key) else { return false }
        return !value.isEmpty
    }

    // MARK: - Settings Persistence

    private static let settingsURL: URL = {
        try? AppSupportPaths.ensureAppSupportDirectoryExists()
        return AppSupportPaths.settingsURL
    }()

    private func saveSettings() {
        let container = SettingsContainer(
            app: appSettings,
            transcription: transcriptionSettings,
            textImprovement: textImprovementSettings,
            dampfAblassen: dampfAblassenSettings,
            emojiText: emojiTextSettings
        )
        if let data = try? JSONEncoder().encode(container) {
            try? data.write(to: Self.settingsURL)
        }
    }

    private static func loadAppSettings() -> AppSettings {
        loadContainer()?.app ?? AppSettings()
    }

    private static func loadTranscriptionSettings() -> TranscriptionSettings {
        loadContainer()?.transcription ?? TranscriptionSettings()
    }

    private static func loadTextImprovementSettings() -> TextImprovementSettings {
        loadContainer()?.textImprovement ?? TextImprovementSettings()
    }

    private static func loadDampfAblassenSettings() -> DampfAblassenSettings {
        loadContainer()?.dampfAblassen ?? DampfAblassenSettings()
    }

    private static func loadEmojiTextSettings() -> EmojiTextSettings {
        loadContainer()?.emojiText ?? EmojiTextSettings()
    }

    private static func loadContainer() -> SettingsContainer? {
        guard let data = try? Data(contentsOf: settingsURL) else { return nil }
        return try? JSONDecoder().decode(SettingsContainer.self, from: data)
    }

    func refreshAccessibilityPermission() {
        accessibilityPermissionGranted = AccessibilityPermissionService.currentStatus()
    }

    func requestAccessibilityPermission() {
        accessibilityPermissionGranted = AccessibilityPermissionService.requestPermissionPrompt()
        AccessibilityPermissionService.openSystemSettings()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshAccessibilityPermission()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.refreshAccessibilityPermission()
        }
    }

    private func autoSelectFastLocalModelIfNeeded() {
        guard !appSettings.hasAutoSelectedFastLocalModel,
              LocalTranscriptionService.shouldAutoSelectRecommendedFastModel(
                currentModelName: appSettings.selectedLocalTranscriptionModelName
              ) else {
            return
        }

        appSettings.selectedLocalTranscriptionModelName = LocalTranscriptionService.recommendedFastModelName
        appSettings.hasAutoSelectedFastLocalModel = true
    }

    private func prewarmLocalTranscriptionIfNeeded() {
        guard appSettings.speechProvider == .localWhisperKit,
              LocalTranscriptionService.isModelInstalled(resolvedLocalModelName) else {
            return
        }

        let modelName = resolvedLocalModelName
        Task.detached(priority: .utility) {
            try? await LocalTranscriptionService.shared.prepare(modelName: modelName)
        }
    }

    private func syncHotkeyCombinations() {
        hotkeyService.combinations = AppSettings.normalizedHotkeys(appSettings.hotkeys)
    }

    private func handleWorkflowOutput(_ text: String) {
        pasteAtCursor(text, target: activePasteTarget)
        if activeLaunchSource == .hotkeyBackground {
            page = .main
        }
        scheduleWorkflowCleanup(after: 1.05)
    }

    private func configureWorkflowHandlers<T: Workflow>(_ workflow: T) {
        workflow.onOutput = { [weak self] text in
            self?.handleWorkflowOutput(text)
        }
        workflow.onPhaseChange = { [weak self, weak workflow] phase in
            guard let self, let workflow else { return }
            self.handleWorkflowPhaseChange(phase, workflow: workflow)
        }
    }

    private func handleWorkflowPhaseChange(_ phase: WorkflowPhase, workflow: any Workflow) {
        menuBarStatusResetTask?.cancel()

        switch phase {
        case .idle:
            if activeWorkflow == nil {
                menuBarStatus = .idle
            }

        case .running:
            menuBarStatus = workflow.isRecording
                ? .recording(workflow.type)
                : .processing(workflow.type)

        case .done:
            menuBarStatus = .success(workflow.type)

        case .error:
            menuBarStatus = .error(workflow.type)
            if activeLaunchSource == .hotkeyBackground {
                activeWorkflow = nil
                activePasteTarget = nil
                page = .main
            }
            scheduleMenuBarStatusReset(after: 1.6)
        }
    }

    private func scheduleWorkflowCleanup(after delay: TimeInterval) {
        guard let workflow = activeWorkflow else { return }

        workflowCleanupTask?.cancel()
        let workflowID = ObjectIdentifier(workflow)

        workflowCleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, let activeWorkflow = self.activeWorkflow else { return }
            guard ObjectIdentifier(activeWorkflow) == workflowID else { return }

            activeWorkflow.reset()
            self.activeWorkflow = nil
            self.activePasteTarget = nil
            self.activeLaunchSource = .manual
            if !self.isPopoverShown {
                self.page = .main
            }
            self.menuBarStatus = .idle
        }
    }

    private func scheduleMenuBarStatusReset(after delay: TimeInterval) {
        menuBarStatusResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self else { return }
            if self.activeWorkflow == nil || !(self.activeWorkflow?.phase.isActive ?? false) {
                self.menuBarStatus = .idle
            }
        }
    }

    private func capturePasteTarget(for source: WorkflowLaunchSource) -> PasteTarget? {
        switch source {
        case .manual:
            return lastPopoverPasteTarget
        case .hotkeyBackground:
            return captureCurrentFrontmostApp()
        }
    }

    private func attemptPasteTrusted(
        text: String,
        target: PasteTarget?,
        attemptsRemaining: Int
    ) {
        let frontmostPid = NSWorkspace.shared.frontmostApplication?.processIdentifier

        if let target {
            if frontmostPid == target.processIdentifier {
                insertTextAtTargetCursor(text, target: target)
                return
            }

            target.application.activate(options: [.activateAllWindows])
        } else {
            pasteLog.error("Abbruch: kein Einfüge-Ziel erfasst, Text liegt in der Zwischenablage")
            return
        }

        guard attemptsRemaining > 0 else {
            pasteLog.error("Abbruch: Ziel-App wurde nicht aktiv, Text liegt in der Zwischenablage")
            return
        }

        let delay: TimeInterval
        switch attemptsRemaining {
        case 16...:
            delay = 0.015
        case 8...15:
            delay = 0.025
        default:
            delay = 0.04
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.attemptPasteTrusted(
                text: text,
                target: target,
                attemptsRemaining: attemptsRemaining - 1
            )
        }
    }

    /// Apps, deren Textfelder Schreibzugriffe über die Bedienungshilfen als
    /// erfolgreich melden, den Text aber nicht übernehmen (Web-Eingabefelder,
    /// Terminals). Hier wird direkt per Zwischenablage + Cmd+V eingefügt.
    private static let clipboardPasteBundleIdentifiers: Set<String> = [
        "com.microsoft.teams2",
        "com.microsoft.teams",
        "com.apple.Terminal",
        "com.googlecode.iterm2"
    ]

    private func insertTextAtTargetCursor(_ text: String, target: PasteTarget) {
        if let bundleIdentifier = target.bundleIdentifier,
           Self.clipboardPasteBundleIdentifiers.contains(bundleIdentifier) {
            pasteLog.notice("Cmd+V direkt für \(bundleIdentifier, privacy: .public)")
            writeSensitiveTextToPasteboard(text)
            performPaste()
            return
        }

        if let textTarget = target.textTarget,
           AccessibilityTextInsertion.insert(text, into: textTarget) {
            pasteLog.notice("Eingefügt über Bedienungshilfen (erfasstes Textfeld)")
            return
        }

        if AccessibilityTextInsertion.insertIntoCurrentFocus(text, expectedProcessIdentifier: target.processIdentifier) {
            pasteLog.notice("Eingefügt über Bedienungshilfen (aktuelles Fokusfeld)")
            return
        }

        pasteLog.notice("Fallback: Cmd+V")
        writeSensitiveTextToPasteboard(text)
        performPaste()
    }

    private func performPaste() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }

    private func captureCurrentFrontmostApp() -> PasteTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }

        let ownPid = NSRunningApplication.current.processIdentifier
        guard app.processIdentifier != ownPid else { return nil }

        return PasteTarget(
            bundleIdentifier: app.bundleIdentifier,
            processIdentifier: app.processIdentifier,
            application: app,
            textTarget: AccessibilityTextInsertion.captureFocusedTextTarget(
                expectedProcessIdentifier: app.processIdentifier
            )
        )
    }
}

private struct SettingsContainer: Codable {
    var app: AppSettings?
    var transcription: TranscriptionSettings
    var textImprovement: TextImprovementSettings
    var dampfAblassen: DampfAblassenSettings?
    var emojiText: EmojiTextSettings?
}

// MARK: - Notification for Popover Dismissal

extension Notification.Name {
    static let dismissPopover = Notification.Name("dismissPopover")
    static let hideRecordingIndicator = Notification.Name("hideRecordingIndicator")
}

private struct PasteTarget {
    let bundleIdentifier: String?
    let processIdentifier: pid_t
    let application: NSRunningApplication
    let textTarget: AccessibilityTextTarget?
}

private struct AccessibilityTextTarget {
    let element: AXUIElement
    let selectedRange: NSRange?
}

private enum AccessibilityTextInsertion {
    static func captureFocusedTextTarget(expectedProcessIdentifier: pid_t) -> AccessibilityTextTarget? {
        guard let focusedElement = focusedUIElement(),
              elementProcessIdentifier(focusedElement) == expectedProcessIdentifier,
              isTextInputElement(focusedElement) else {
            return nil
        }

        return AccessibilityTextTarget(
            element: focusedElement,
            selectedRange: rangeAttribute(kAXSelectedTextRangeAttribute, in: focusedElement)
        )
    }

    static func insert(_ text: String, into target: AccessibilityTextTarget) -> Bool {
        if let selectedRange = target.selectedRange,
           replaceValue(text, selectedRange: selectedRange, in: target.element) {
            return true
        }

        if setSelectedText(text, in: target.element) {
            return true
        }

        return replaceValueAroundSelection(text, in: target.element)
    }

    static func insertIntoCurrentFocus(_ text: String, expectedProcessIdentifier: pid_t) -> Bool {
        guard let focusedElement = focusedUIElement(),
              elementProcessIdentifier(focusedElement) == expectedProcessIdentifier,
              isTextInputElement(focusedElement) else {
            return false
        }

        let target = AccessibilityTextTarget(
            element: focusedElement,
            selectedRange: rangeAttribute(kAXSelectedTextRangeAttribute, in: focusedElement)
        )
        return insert(text, into: target)
    }

    private static func focusedUIElement() -> AXUIElement? {
        let systemWideElement = AXUIElementCreateSystemWide()
        var focusedElement: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElement
        )

        guard result == .success else { return nil }
        return (focusedElement as! AXUIElement)
    }

    private static func setSelectedText(_ text: String, in element: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            text as CFTypeRef
        ) == .success
    }

    private static func replaceValueAroundSelection(_ text: String, in element: AXUIElement) -> Bool {
        guard let value = stringAttribute(kAXValueAttribute, in: element),
              let selectedRange = rangeAttribute(kAXSelectedTextRangeAttribute, in: element) else {
            return false
        }

        return replaceValue(text, selectedRange: selectedRange, value: value, in: element)
    }

    private static func replaceValue(_ text: String, selectedRange: NSRange, in element: AXUIElement) -> Bool {
        guard let value = stringAttribute(kAXValueAttribute, in: element) else {
            return false
        }

        return replaceValue(text, selectedRange: selectedRange, value: value, in: element)
    }

    private static func replaceValue(
        _ text: String,
        selectedRange: NSRange,
        value: String,
        in element: AXUIElement
    ) -> Bool {
        guard let range = Range(selectedRange, in: value) else {
            return false
        }

        var updatedValue = value
        updatedValue.replaceSubrange(range, with: text)

        let valueResult = AXUIElementSetAttributeValue(
            element,
            kAXValueAttribute as CFString,
            updatedValue as CFTypeRef
        )
        guard valueResult == .success else { return false }

        let cursorLocation = selectedRange.location + (text as NSString).length
        var cursorRange = CFRange(location: cursorLocation, length: 0)
        guard let cursorAXValue = AXValueCreate(.cfRange, &cursorRange) else { return true }

        AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            cursorAXValue
        )
        return true
    }

    private static func stringAttribute(_ attribute: String, in element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard result == .success else { return nil }
        return value as? String
    }

    private static func rangeAttribute(_ attribute: String, in element: AXUIElement) -> NSRange? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard result == .success, let axValue = value else { return nil }

        var range = CFRange()
        guard AXValueGetValue((axValue as! AXValue), .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private static func elementProcessIdentifier(_ element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        let result = AXUIElementGetPid(element, &pid)
        guard result == .success else { return nil }
        return pid
    }

    private static func isTextInputElement(_ element: AXUIElement) -> Bool {
        if rangeAttribute(kAXSelectedTextRangeAttribute, in: element) != nil {
            return true
        }

        var names: CFArray?
        let result = AXUIElementCopyAttributeNames(element, &names)
        guard result == .success, let attributes = names as? [String] else { return false }
        return attributes.contains(kAXSelectedTextAttribute)
            || attributes.contains(kAXValueAttribute)
    }
}
