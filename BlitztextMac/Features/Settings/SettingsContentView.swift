import SwiftUI
import AppKit

struct SettingsContentView: View {
    @Bindable var appState: AppState
    @State private var selectedTab = 0

    var body: some View {
        VStack(spacing: 0) {
            // Two-tab segmented picker
            Picker("", selection: $selectedTab) {
                Text("Anpassen").tag(0)
                Text("Zugang").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                if selectedTab == 0 {
                    CustomizeSettingsView(appState: appState)
                } else {
                    AccessSettingsView(appState: appState)
                }
            }
        }
        .onAppear {
            appState.refreshAccessibilityPermission()
            selectedTab = defaultTabSelection
        }
    }

    private var defaultTabSelection: Int {
        if !appState.accessibilityPermissionGranted {
            return 1
        }
        if appState.isConfigured && !BlitztextInstallLocationService.shouldOfferMoveToApplications {
            return 0
        }
        return 1
    }
}

// MARK: - Section Label (quiet style)

private struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
    }
}

// MARK: - Access Settings (Tab 1: Zugang)

struct AccessSettingsView: View {
    private static let openAIAPIKeyPattern = #"^sk-[A-Za-z0-9_-]{20,}$"#

    @Bindable var appState: AppState

    private enum FieldFocus {
        case openAIAPIKey
        case azureFoundryAPIKey
    }

    @State private var launchAtLoginService = LaunchAtLoginService()
    @State private var currentInstallLocation = BlitztextInstallLocationService.currentInstallLocation
    @State private var openAIAPIKey = ""
    @State private var azureFoundryAPIKey = ""
    @State private var editingAPIKey = false
    @State private var editingAzureAPIKey = false
    @State private var saved = false
    @State private var saveErrorText: String?
    @State private var installActionErrorText: String?
    @State private var showCleanupOptions = false
    @State private var deleteLocalDataOnCleanup = true
    @State private var cleanupStatusText: String?
    @State private var cleanupErrorText: String?
    @FocusState private var focusedField: FieldFocus?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Berechtigungen")

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: appState.accessibilityPermissionGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(appState.accessibilityPermissionGranted ? .green : .orange)
                        .frame(width: 18, height: 18)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(appState.accessibilityPermissionGranted ? "Direktes Einfügen ist freigegeben." : "Direktes Einfügen ist noch nicht freigegeben.")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text("Öffne Bedienungshilfen und aktiviere Blitztext. Falls Blitztext schon aktiv ist, einmal aus- und wieder einschalten.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 8) {
                    Button("Bedienungshilfen öffnen") {
                        appState.requestAccessibilityPermission()
                    }
                    .buttonStyle(SubtleButtonStyle())

                    Button("Erneut prüfen") {
                        appState.refreshAccessibilityPermission()
                    }
                    .buttonStyle(SubtleButtonStyle())
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel(text: "OpenAI optional")
                    Spacer()
                    if appState.hasValue(for: .openAIAPIKey) && !editingAPIKey {
                        Button("Aendern") { editingAPIKey = true }
                            .font(.system(size: 10, weight: .medium))
                            .buttonStyle(.plain)
                            .foregroundStyle(.blue)
                    }
                }

                if appState.hasValue(for: .openAIAPIKey) && !editingAPIKey {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.green.opacity(0.8))
                        Text(appState.apiKeyDisplayValue(for: .openAIAPIKey))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                } else {
                    HStack(spacing: 8) {
                        SecureField("sk-...", text: $openAIAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                            .focused($focusedField, equals: .openAIAPIKey)

                        Button("Einfuegen") {
                            pasteAPIKeyFromClipboard()
                        }
                        .buttonStyle(SubtleButtonStyle())
                    }
                }

                Text("Nur nötig, wenn Speech oder Textprovider auf OpenAI stehen. Dein Key bleibt lokal im macOS Keychain.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Speech")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        TextField(AppSettings.defaultOpenAISpeechModel, text: $appState.appSettings.openAISpeechModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }

                    HStack(spacing: 8) {
                        Text("Text")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        TextField("leer = Workflow-Defaults", text: $appState.appSettings.openAITextModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel(text: "Azure Foundry optional")
                    Spacer()
                    if appState.hasValue(for: .azureFoundryAPIKey) && !editingAzureAPIKey {
                        Button("Aendern") { editingAzureAPIKey = true }
                            .font(.system(size: 10, weight: .medium))
                            .buttonStyle(.plain)
                            .foregroundStyle(.blue)
                    }
                }

                if appState.hasValue(for: .azureFoundryAPIKey) && !editingAzureAPIKey {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.green.opacity(0.8))
                        Text(appState.apiKeyDisplayValue(for: .azureFoundryAPIKey))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                } else {
                    HStack(spacing: 8) {
                        SecureField("Azure API Key", text: $azureFoundryAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                            .focused($focusedField, equals: .azureFoundryAPIKey)

                        Button("Einfuegen") {
                            pasteAzureAPIKeyFromClipboard()
                        }
                        .buttonStyle(SubtleButtonStyle())
                    }
                }

                Text("Nur nötig, wenn Textprovider auf Azure Foundry Claude steht. Dein Key bleibt lokal im macOS Keychain.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Installation")

                Text(installationHeadline)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(installationDetail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(BlitztextInstallLocationService.bundleURL.path)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if !BlitztextInstallLocationService.otherInstalledBundleURLs.isEmpty {
                    Text("Weitere Blitztext-Kopien auf diesem Mac können doppelte Login-Items auslösen.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    if BlitztextInstallLocationService.shouldOfferMoveToApplications {
                        Button("Nach /Applications bewegen") {
                            moveToApplications()
                        }
                        .buttonStyle(SubtleButtonStyle())
                    }

                    Button("Im Finder zeigen") {
                        revealInFinder(urls: [BlitztextInstallLocationService.bundleURL])
                    }
                    .buttonStyle(SubtleButtonStyle())

                    if !BlitztextInstallLocationService.otherInstalledBundleURLs.isEmpty {
                        Button("Weitere Kopien zeigen") {
                            revealInFinder(urls: BlitztextInstallLocationService.otherInstalledBundleURLs)
                        }
                        .buttonStyle(SubtleButtonStyle())
                    }
                }

                if let installActionErrorText {
                    Text(installActionErrorText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Updates")

                Text("Diese Preview hat keinen oeffentlichen Update-Feed. Baue neue Versionen selbst aus dem Repo.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !currentInstallLocation.isCanonicalInstall {
                    Text("Hotkeys und Login-Start laufen am stabilsten, wenn Blitztext aus /Applications gestartet wird.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Updates sind in dieser Preview manuell: pull, build, starten.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            // Launch at Login
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Beim Anmelden")

                Toggle("Blitztext automatisch starten", isOn: Binding(
                    get: { launchAtLoginService.isEnabled },
                    set: { launchAtLoginService.setEnabled($0) }
                ))
                .toggleStyle(.switch)

                Text(launchAtLoginService.errorText ?? launchAtLoginService.helperText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(
                        launchAtLoginService.errorText == nil
                            ? AnyShapeStyle(.secondary)
                            : AnyShapeStyle(.red)
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let saveErrorText {
                Text(saveErrorText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(text: "Hinweis")

                Text("Fuer direktes Einfuegen: Blitztext einmal nach /Applications legen und danach Mikrofon sowie Bedienungshilfen erlauben.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.5)
                    )
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Sauber Entfernen")

                Text("Vor dem Löschen Blitztext erst auf diesem Mac bereinigen. So verschwinden Anmeldestart und lokale Daten sauber aus dem Weg.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if showCleanupOptions {
                    Toggle("Zugangsdaten und Einstellungen dieses Macs löschen", isOn: $deleteLocalDataOnCleanup)
                        .toggleStyle(.switch)

                    Text("Danach Blitztext beenden und die App aus /Applications löschen. Bereits verwaiste alte Login-Items können in den Systemeinstellungen einmalig manuell entfernt werden.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button("Abbrechen") {
                            showCleanupOptions = false
                        }
                        .buttonStyle(SubtleButtonStyle())

                        Button("Jetzt bereinigen") {
                            runCleanup()
                        }
                        .buttonStyle(SubtleButtonStyle())
                        .foregroundStyle(.red)
                    }
                } else {
                    Button("Entfernung vorbereiten") {
                        showCleanupOptions = true
                    }
                    .buttonStyle(SubtleButtonStyle())
                }

                if let cleanupStatusText {
                    Text(cleanupStatusText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let cleanupErrorText {
                    Text(cleanupErrorText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Save button (right-aligned, text only)
            HStack {
                Spacer()
                Button {
                    save()
                } label: {
                    if saved {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                            Text("Gespeichert")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.green)
                    } else {
                        Text("Speichern")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.blue)
                    }
                }
                .buttonStyle(SubtleButtonStyle())
                .animation(.easeInOut(duration: 0.2), value: saved)
            }
        }
        .padding(16)
        .onAppear {
            launchAtLoginService.refresh()
            refreshInstallState()
            load()
            editingAPIKey = false
            editingAzureAPIKey = false
        }
    }

    private func load() {
        openAIAPIKey = ""
        azureFoundryAPIKey = ""
    }

    private func save() {
        saveErrorText = nil
        cleanupStatusText = nil
        cleanupErrorText = nil
        KeychainService.invalidateCache()
        let trimmedAPIKey = openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAzureAPIKey = azureFoundryAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldSaveOpenAIKey = editingAPIKey || !appState.hasValue(for: .openAIAPIKey)
        let shouldSaveAzureKey = editingAzureAPIKey || !appState.hasValue(for: .azureFoundryAPIKey)

        if shouldSaveOpenAIKey && !trimmedAPIKey.isEmpty {
            do {
                try KeychainService.save(key: .openAIAPIKey, value: trimmedAPIKey)
                openAIAPIKey = ""
                editingAPIKey = false
            } catch {
                saveErrorText = "OpenAI API Key konnte nicht gespeichert werden."
                return
            }
        } else if editingAPIKey && trimmedAPIKey.isEmpty {
            editingAPIKey = false
        }

        if shouldSaveAzureKey && !trimmedAzureAPIKey.isEmpty {
            do {
                try KeychainService.save(key: .azureFoundryAPIKey, value: trimmedAzureAPIKey)
                azureFoundryAPIKey = ""
                editingAzureAPIKey = false
            } catch {
                saveErrorText = "Azure Foundry API Key konnte nicht gespeichert werden."
                return
            }
        } else if editingAzureAPIKey && trimmedAzureAPIKey.isEmpty {
            editingAzureAPIKey = false
        }

        KeychainService.invalidateCache()

        withAnimation(.easeInOut(duration: 0.2)) { saved = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation(.easeInOut(duration: 0.2)) { saved = false }
        }
    }

    private func pasteAPIKeyFromClipboard() {
        guard let rawText = NSPasteboard.general.string(forType: .string) else {
            saveErrorText = "Zwischenablage enthält keinen Text."
            return
        }

        let firstLine = rawText.components(separatedBy: .newlines).first ?? rawText
        let trimmedKey = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedKey.range(of: Self.openAIAPIKeyPattern, options: .regularExpression) != nil else {
            saveErrorText = "Zwischenablage enthält keinen plausiblen OpenAI API Key."
            return
        }

        openAIAPIKey = trimmedKey
        NSPasteboard.general.clearContents()
        saveErrorText = nil
    }

    private func pasteAzureAPIKeyFromClipboard() {
        guard let rawText = NSPasteboard.general.string(forType: .string) else {
            saveErrorText = "Zwischenablage enthält keinen Text."
            return
        }

        let firstLine = rawText.components(separatedBy: .newlines).first ?? rawText
        let trimmedKey = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            saveErrorText = "Zwischenablage enthält keinen Azure Foundry API Key."
            return
        }

        azureFoundryAPIKey = trimmedKey
        NSPasteboard.general.clearContents()
        saveErrorText = nil
    }

    private var installationHeadline: String {
        switch currentInstallLocation {
        case .applications:
            return "Blitztext liegt am richtigen Ort."
        case .userApplications:
            return "Blitztext liegt noch in ~/Applications."
        case .outsideApplications:
            return "Blitztext liegt noch nicht in /Applications."
        case .unknown:
            return "Der Installationsort konnte nicht sicher erkannt werden."
        }
    }

    private var installationDetail: String {
        switch currentInstallLocation {
        case .applications:
            if BlitztextInstallLocationService.otherInstalledBundleURLs.isEmpty {
                return "Für stabile Login-Items und Updates nur diese Kopie weiterverwenden."
            }
            return "Diese Kopie ist korrekt. Zusätzliche Kopien solltest du später entfernen."
        case .userApplications:
            return "Fuer stabile Hotkeys und Login-Items sollte Blitztext nur aus /Applications laufen."
        case .outsideApplications:
            return "Verschiebe Blitztext einmal nach /Applications, damit Anmeldestart und Hotkeys sauber bleiben."
        case .unknown:
            return "Öffne Blitztext möglichst direkt aus /Applications."
        }
    }

    private func refreshInstallState() {
        currentInstallLocation = BlitztextInstallLocationService.currentInstallLocation
        installActionErrorText = nil
    }

    private func moveToApplications() {
        installActionErrorText = nil

        do {
            try BlitztextInstallLocationService.moveToApplicationsAndRelaunch()
        } catch {
            installActionErrorText = error.localizedDescription
        }
    }

    private func runCleanup() {
        cleanupStatusText = nil
        cleanupErrorText = nil

        let report = deleteLocalDataOnCleanup
            ? BlitztextCleanupService.cleanupUserData()
            : BlitztextCleanupService.removeLaunchAtLoginRegistration()

        KeychainService.invalidateCache()
        launchAtLoginService.refresh()
        refreshInstallState()

        if deleteLocalDataOnCleanup {
            openAIAPIKey = ""
            azureFoundryAPIKey = ""
            editingAPIKey = true
            editingAzureAPIKey = true
        }

        if report.failedItems.isEmpty {
            cleanupStatusText = deleteLocalDataOnCleanup
                ? "Anmeldestart und lokale Daten wurden bereinigt. Jetzt Blitztext beenden und aus /Applications löschen."
                : "Anmeldestart wurde deaktiviert. Jetzt Blitztext beenden und aus /Applications löschen."
            showCleanupOptions = false

            let urlsToReveal = report.knownInstallBundleURLs.isEmpty
                ? [BlitztextInstallLocationService.bundleURL]
                : report.knownInstallBundleURLs
            revealInFinder(urls: urlsToReveal)
            return
        }

        let failureSummary = report.failedItems
            .map { "\($0.url.lastPathComponent): \($0.errorDescription)" }
            .joined(separator: "\n")
        cleanupErrorText = "Nicht alles konnte bereinigt werden:\n\(failureSummary)"
    }

    private func revealInFinder(urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

// MARK: - Customize Settings (Tab 2: Anpassen)

struct CustomizeSettingsView: View {
    @Bindable var appState: AppState
    @State private var newTerm = ""
    @State private var ollamaTestStatusText: String?
    @State private var ollamaTestIsRunning = false
    @State private var azureFoundryTestStatusText: String?
    @State private var azureFoundryTestIsRunning = false

    private var installedLocalModels: [LocalTranscriptionModel] {
        LocalTranscriptionService.installedModels()
    }

    private var localModelOptions: [LocalTranscriptionModel] {
        LocalTranscriptionService.modelOptions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {

            // MARK: Provider
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Provider")

                VStack(alignment: .leading, spacing: 8) {
                    Text("Speech-to-Text")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Picker("", selection: Binding(
                        get: { appState.appSettings.speechProvider },
                        set: { provider in
                            appState.appSettings.speechProvider = provider
                            appState.appSettings.secureLocalModeEnabled = provider == .localWhisperKit && appState.appSettings.textProvider == .ollama
                            if provider == .localWhisperKit && !appState.selectedLocalModelIsInstalled {
                                appState.installSelectedLocalModel()
                            }
                        }
                    )) {
                        ForEach(SpeechProviderKind.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Textgenerierung")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Picker("", selection: Binding(
                        get: { appState.appSettings.textProvider },
                        set: { provider in
                            appState.appSettings.textProvider = provider
                            appState.appSettings.secureLocalModeEnabled = appState.appSettings.speechProvider == .localWhisperKit && provider == .ollama
                        }
                    )) {
                        ForEach(TextProviderKind.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .pickerStyle(.menu)
                    .controlSize(.small)
                }

                Text(appState.providerSummaryDetail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if appState.appSettings.textProvider == .ollama {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(text: "Ollama")

                    HStack(spacing: 8) {
                        Text("URL")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        TextField(AppSettings.defaultOllamaBaseURL, text: $appState.appSettings.ollamaBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }

                    HStack(spacing: 8) {
                        Text("Modell")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        TextField(AppSettings.defaultOllamaModel, text: $appState.appSettings.ollamaModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }

                    HStack(spacing: 8) {
                        Button(ollamaTestIsRunning ? "Teste ..." : "Verbindung testen") {
                            testOllamaConnection()
                        }
                        .buttonStyle(SubtleButtonStyle())
                        .disabled(ollamaTestIsRunning)

                        if let ollamaTestStatusText {
                            Text(ollamaTestStatusText)
                                .font(.system(size: 10.5))
                                .foregroundStyle(ollamaTestStatusText.hasPrefix("OK") ? .green : .orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if appState.appSettings.textProvider == .azureFoundryClaude {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(text: "Azure Foundry Claude")

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Endpoint")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("https://<resource>.services.ai.azure.com", text: $appState.appSettings.azureFoundryEndpoint)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }

                    HStack(spacing: 8) {
                        Text("Deployment")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 76, alignment: .leading)
                        TextField("claude-...", text: $appState.appSettings.azureFoundryDeploymentName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }

                    HStack(spacing: 8) {
                        Text("API-Version")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 76, alignment: .leading)
                        TextField(AppSettings.defaultAzureFoundryAPIVersion, text: $appState.appSettings.azureFoundryAPIVersion)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }

                    Text("Verwendet die Claude Messages API unter /anthropic/v1/messages.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button(azureFoundryTestIsRunning ? "Teste ..." : "Verbindung testen") {
                            testAzureFoundryConnection()
                        }
                        .buttonStyle(SubtleButtonStyle())
                        .disabled(azureFoundryTestIsRunning)

                        if let azureFoundryTestStatusText {
                            Text(azureFoundryTestStatusText)
                                .font(.system(size: 10.5))
                                .foregroundStyle(azureFoundryTestStatusText.hasPrefix("OK") ? .green : .orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if appState.appSettings.speechProvider == .localWhisperKit {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(text: "Lokale Transkription")

                    HStack(spacing: 6) {
                        Image(systemName: appState.selectedLocalModelIsInstalled ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(appState.selectedLocalModelIsInstalled ? .green : .blue)
                        Text(appState.selectedLocalModelIsInstalled ? "\(installedLocalModels.count) lokales WhisperKit-Modell installiert." : "Das ausgewählte Modell wird beim Installieren lokal gespeichert.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }

                    HStack(spacing: 8) {
                        Text("Modell")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        Picker("", selection: Binding(
                            get: { appState.selectedLocalModelName },
                            set: { appState.appSettings.selectedLocalTranscriptionModelName = $0 }
                        )) {
                            ForEach(localModelOptions) { model in
                                Text("\(model.displayName) · \(model.installStateLabel)").tag(model.id)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .disabled(appState.isDownloadingLocalModel)
                    }

                    if let progress = appState.localModelDownloadProgress {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: progress)
                            Text(appState.localModelDownloadStatusText ?? "Modell wird geladen...")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: 10) {
                            Button(appState.localModelDownloadButtonTitle) {
                                appState.installSelectedLocalModel()
                            }
                            .controlSize(.small)
                            .disabled(appState.selectedLocalModelIsInstalled)

                            Link("Modellseite", destination: LocalTranscriptionService.modelPageURL(for: appState.selectedLocalModelName))
                                .font(.system(size: 10.5, weight: .medium))
                        }
                    }

                    if let errorText = appState.localModelDownloadErrorText {
                        Text(errorText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // MARK: Tastenkuerzel
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Tastenk\u{00FC}rzel")

                VStack(spacing: 8) {
                    ForEach(WorkflowType.mainMenuCases) { type in
                        HotkeySettingsRow(appState: appState, type: type)
                    }
                }

                Text("Aufnehmen akzeptiert F1 bis F20, optional mit Shift, Ctrl, Option, Cmd oder fn. Reset stellt die bisherigen Standardkürzel wieder her.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                // Mode picker
                VStack(alignment: .leading, spacing: 8) {
                    Text("Modus")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Picker("", selection: $appState.appSettings.hotkeyMode) {
                        ForEach(HotkeyMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            // MARK: Blitztext+
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Blitztext+")

                // Tone
                VStack(alignment: .leading, spacing: 8) {
                    Text("Schreibstil")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Picker("", selection: $appState.textImprovementSettings.tone) {
                        ForEach(TextImprovementSettings.TextTone.allCases) { tone in
                            Text(tone.displayName).tag(tone)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // System Prompt
                VStack(alignment: .leading, spacing: 8) {
                    Text("Eigene Anweisung")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    TextEditor(text: $appState.textImprovementSettings.systemPrompt)
                        .font(.system(size: 11))
                        .frame(height: 64)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
                        .overlay(alignment: .topLeading) {
                            if appState.textImprovementSettings.systemPrompt.isEmpty {
                                Text("z.B. \"Schreibe pr\u{00E4}gnant und ohne F\u{00FC}llw\u{00F6}rter.\"")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.quaternary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 12)
                                    .allowsHitTesting(false)
                            }
                        }
                }

                // Context
                VStack(alignment: .leading, spacing: 8) {
                    Text("Kontext")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    TextField("z.B. \"E-Mails im Bereich Unternehmensberatung\"", text: $appState.textImprovementSettings.context)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                }
            }

            // MARK: Blitztext $%&!
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Blitztext $%&!")

                VStack(alignment: .leading, spacing: 8) {
                    Text("Eigene Anweisung")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    TextEditor(text: $appState.dampfAblassenSettings.systemPrompt)
                        .font(.system(size: 11))
                        .frame(height: 80)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
                        .overlay(alignment: .topLeading) {
                            if appState.dampfAblassenSettings.systemPrompt.isEmpty {
                                Text("z.B. \"Formuliere den Text sachlich und freundlich um.\"")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.quaternary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 12)
                                    .allowsHitTesting(false)
                            }
                        }
                }
            }

            // MARK: Blitztext :)
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Blitztext :)")

                VStack(alignment: .leading, spacing: 8) {
                    Text("Emoji-Dichte")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Picker("", selection: $appState.emojiTextSettings.emojiDensity) {
                        ForEach(EmojiTextSettings.EmojiDensity.allCases) { density in
                            Text(density.displayName).tag(density)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            // MARK: Eigennamen
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Eigennamen")

                // Term chips
                if !appState.textImprovementSettings.customTerms.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(appState.textImprovementSettings.customTerms, id: \.self) { term in
                            HStack(spacing: 3) {
                                Text(term)
                                    .font(.system(size: 10.5))
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        appState.textImprovementSettings.customTerms.removeAll { $0 == term }
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 7, weight: .bold))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(SubtleButtonStyle())
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color(nsColor: .controlBackgroundColor))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.5)
                            )
                        }
                    }
                }

                HStack(spacing: 6) {
                    TextField("Neuer Begriff", text: $newTerm)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .onSubmit { addTerm() }

                    Button { addTerm() } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.blue.opacity(0.7))
                    }
                    .buttonStyle(SubtleButtonStyle())
                    .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

        }
        .padding(16)
    }

    private func addTerm() {
        let trimmed = newTerm.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !appState.textImprovementSettings.customTerms.contains(trimmed) else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            appState.textImprovementSettings.customTerms.append(trimmed)
        }
        newTerm = ""
    }

    private func testOllamaConnection() {
        ollamaTestIsRunning = true
        ollamaTestStatusText = nil

        let baseURL = appState.appSettings.ollamaBaseURL
        let model = appState.appSettings.ollamaModel
        Task {
            let status = await LLMService.ollamaHealthStatus(baseURL: baseURL, model: model)
            await MainActor.run {
                ollamaTestIsRunning = false
                switch status {
                case .reachable:
                    ollamaTestStatusText = "OK: Ollama ist bereit."
                case .notRunning:
                    ollamaTestStatusText = "Ollama läuft nicht."
                case .modelMissing(let missingModel):
                    ollamaTestStatusText = "Modell fehlt: \(missingModel)"
                case .requestFailed(let message):
                    ollamaTestStatusText = "Fehler: \(message)"
                }
            }
        }
    }

    private func testAzureFoundryConnection() {
        azureFoundryTestIsRunning = true
        azureFoundryTestStatusText = nil

        let endpoint = appState.appSettings.azureFoundryEndpoint
        let deploymentName = appState.appSettings.azureFoundryDeploymentName
        let apiVersion = appState.appSettings.azureFoundryAPIVersion
        Task {
            let status = await LLMService.azureFoundryHealthStatus(
                endpoint: endpoint,
                deploymentName: deploymentName,
                apiVersion: apiVersion
            )
            await MainActor.run {
                azureFoundryTestIsRunning = false
                switch status {
                case .reachable:
                    azureFoundryTestStatusText = "OK: Azure Foundry ist bereit."
                case .missingAPIKey:
                    azureFoundryTestStatusText = "Azure API Key fehlt."
                case .notConfigured(let message):
                    azureFoundryTestStatusText = message
                case .requestFailed(let message):
                    azureFoundryTestStatusText = "Fehler: \(message)"
                }
            }
        }
    }
}

private struct HotkeySettingsRow: View {
    @Bindable var appState: AppState
    let type: WorkflowType

    @State private var isRecording = false
    @State private var captureErrorText: String?
    @State private var keyMonitor: Any?
    @State private var flagsMonitor: Any?
    @State private var peakModifiers = HotkeyModifiers()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                HotkeyBadge(label: appState.hotkeyLabel(for: type), enabled: true)
                    .frame(width: 128, alignment: .leading)

                Text(appState.displayName(for: type))
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button(isRecording ? "Tasten drücken" : "Aufnehmen") {
                    isRecording ? stopCapture() : startCapture()
                }
                .font(.system(size: 10.5, weight: .medium))
                .buttonStyle(SubtleButtonStyle())

                Button {
                    appState.resetHotkeyCombination(for: type)
                    captureErrorText = nil
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .help("Standard wiederherstellen")
            }

            if let captureErrorText {
                Text(captureErrorText)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isRecording ? Color.blue.opacity(0.08) : Color.primary.opacity(0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isRecording ? Color.blue.opacity(0.18) : Color.primary.opacity(0.05), lineWidth: 0.5)
        )
        .onDisappear {
            stopCapture()
        }
    }

    private func startCapture() {
        captureErrorText = nil
        isRecording = true
        appState.hotkeyService.isCapturingShortcut = true

        peakModifiers = HotkeyModifiers()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKeyEvent(event)
            return nil
        }

        // Reine Modifier-Kombinationen: größte gleichzeitig gedrückte Kombination
        // merken und beim Loslassen aller Modifier übernehmen.
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handleFlagsEvent(event)
            return event
        }
    }

    private func stopCapture() {
        isRecording = false
        appState.hotkeyService.isCapturingShortcut = false
        peakModifiers = HotkeyModifiers()

        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
    }

    private func handleFlagsEvent(_ event: NSEvent) {
        let current = HotkeyModifiers(eventFlags: event.modifierFlags)

        if current.isEmpty {
            let captured = peakModifiers
            peakModifiers = HotkeyModifiers()
            guard !captured.isEmpty else { return }

            // Ein einzelner Modifier würde bei jeder normalen Eingabe auslösen.
            guard captured.labelParts.count >= 2 else {
                captureErrorText = "Bitte mindestens zwei Modifier-Tasten gleichzeitig drücken oder eine Funktionstaste (F1–F20)."
                return
            }
            applyCombination(HotkeyCombination(keyCode: nil, modifiers: captured))
        } else if current.labelParts.count >= peakModifiers.labelParts.count {
            peakModifiers = current
        }
    }

    private func handleKeyEvent(_ event: NSEvent) {
        if event.keyCode == 53 {
            captureErrorText = nil
            stopCapture()
            return
        }

        guard let combination = HotkeyCombination.fromKeyEvent(event) else {
            captureErrorText = "Bitte eine Funktionstaste (F1–F20) oder mindestens zwei Modifier-Tasten drücken."
            return
        }

        applyCombination(combination)
    }

    private func applyCombination(_ combination: HotkeyCombination) {
        if let conflict = appState.workflowType(using: combination, excluding: type) {
            captureErrorText = "Dieses Kürzel ist bereits für \(appState.displayName(for: conflict)) vergeben."
            return
        }

        appState.setHotkeyCombination(combination, for: type)
        captureErrorText = nil
        stopCapture()
    }
}

// MARK: - Flow Layout (for term tags)

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y), proposal: .unspecified)
        }
    }

    private func arrangeSubviews(proposal: ProposedViewSize, subviews: Subviews) -> (positions: [CGPoint], size: CGSize) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
            maxX = max(maxX, x)
        }

        return (positions, CGSize(width: maxX, height: y + rowHeight))
    }
}
