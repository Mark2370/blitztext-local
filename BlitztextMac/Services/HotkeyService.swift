import Cocoa
import Observation

struct HotkeyModifiers: Codable, Equatable, Hashable {
    var function = false
    var shift = false
    var control = false
    var option = false
    var command = false

    private enum CodingKeys: String, CodingKey {
        case function
        case shift
        case control
        case option
        case command
    }

    init(
        function: Bool = false,
        shift: Bool = false,
        control: Bool = false,
        option: Bool = false,
        command: Bool = false
    ) {
        self.function = function
        self.shift = shift
        self.control = control
        self.option = option
        self.command = command
    }

    init(eventFlags: NSEvent.ModifierFlags) {
        let flags = eventFlags.intersection(.deviceIndependentFlagsMask)
        function = flags.contains(.function)
        shift = flags.contains(.shift)
        control = flags.contains(.control)
        option = flags.contains(.option)
        command = flags.contains(.command)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        function = try container.decodeIfPresent(Bool.self, forKey: .function) ?? false
        shift = try container.decodeIfPresent(Bool.self, forKey: .shift) ?? false
        control = try container.decodeIfPresent(Bool.self, forKey: .control) ?? false
        option = try container.decodeIfPresent(Bool.self, forKey: .option) ?? false
        command = try container.decodeIfPresent(Bool.self, forKey: .command) ?? false
    }

    var eventFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if function { flags.insert(.function) }
        if shift { flags.insert(.shift) }
        if control { flags.insert(.control) }
        if option { flags.insert(.option) }
        if command { flags.insert(.command) }
        return flags
    }

    var isEmpty: Bool {
        !function && !shift && !control && !option && !command
    }

    var labelParts: [String] {
        var parts: [String] = []
        if function { parts.append("fn") }
        if shift { parts.append("Shift") }
        if control { parts.append("Ctrl") }
        if option { parts.append("Option") }
        if command { parts.append("Cmd") }
        return parts
    }
}

struct HotkeyCombination: Codable, Equatable, Hashable {
    var keyCode: UInt16?
    var modifiers: HotkeyModifiers

    init(keyCode: UInt16? = nil, modifiers: HotkeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    static func defaultCombination(for type: WorkflowType) -> HotkeyCombination {
        switch type {
        case .transcription:
            return HotkeyCombination(modifiers: HotkeyModifiers(function: true, shift: true))
        case .localTranscription:
            return HotkeyCombination(modifiers: HotkeyModifiers(function: true, shift: true, control: true))
        case .textImprover:
            return HotkeyCombination(modifiers: HotkeyModifiers(function: true, control: true))
        case .dampfAblassen:
            return HotkeyCombination(modifiers: HotkeyModifiers(function: true, option: true))
        case .emojiText:
            return HotkeyCombination(modifiers: HotkeyModifiers(function: true, command: true))
        }
    }

    static var defaults: [WorkflowType: HotkeyCombination] {
        Dictionary(uniqueKeysWithValues: WorkflowType.allCases.map { ($0, defaultCombination(for: $0)) })
    }

    static func fromKeyEvent(_ event: NSEvent) -> HotkeyCombination? {
        guard Self.functionKeyName(for: event.keyCode) != nil else { return nil }
        return HotkeyCombination(
            keyCode: event.keyCode,
            modifiers: HotkeyModifiers(eventFlags: event.modifierFlags)
        )
    }

    static func fromModifierEvent(_ event: NSEvent) -> HotkeyCombination? {
        let modifiers = HotkeyModifiers(eventFlags: event.modifierFlags)
        guard !modifiers.isEmpty else { return nil }
        return HotkeyCombination(keyCode: nil, modifiers: modifiers)
    }

    var isModifierOnly: Bool {
        keyCode == nil
    }

    var displayLabel: String {
        var parts = modifiers.labelParts
        if let keyCode {
            parts.append(Self.functionKeyName(for: keyCode) ?? "Key \(keyCode)")
        }
        return parts.isEmpty ? "Nicht gesetzt" : parts.joined(separator: " + ")
    }

    func matchesKeyDown(_ event: NSEvent) -> Bool {
        guard let keyCode, event.keyCode == keyCode else { return false }
        return modifiers == HotkeyModifiers(eventFlags: event.modifierFlags)
    }

    func matchesFlags(_ event: NSEvent) -> Bool {
        guard keyCode == nil else { return false }
        return modifiers == HotkeyModifiers(eventFlags: event.modifierFlags)
    }

    func matchesModifierState(_ flags: NSEvent.ModifierFlags) -> Bool {
        modifiers == HotkeyModifiers(eventFlags: flags)
    }

    static func functionKeyName(for keyCode: UInt16) -> String? {
        switch keyCode {
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        case 105: return "F13"
        case 107: return "F14"
        case 113: return "F15"
        case 106: return "F16"
        case 64: return "F17"
        case 79: return "F18"
        case 80: return "F19"
        case 90: return "F20"
        default: return nil
        }
    }
}

enum HotkeyMode: String, Codable, CaseIterable, Identifiable {
    case hold    // Tasten halten = aufnehmen, loslassen = stoppen
    case toggle  // Einmal drücken = starten, nochmal/Escape = stoppen

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hold: return "Halten"
        case .toggle: return "Drücken"
        }
    }

    var description: String {
        switch self {
        case .hold: return "Tasten halten zum Aufnehmen, loslassen zum Stoppen"
        case .toggle: return "Einmal drücken zum Starten, nochmal oder Escape zum Stoppen"
        }
    }
}

enum HotkeyEvent {
    case down(WorkflowType)  // Keys pressed
    case up(WorkflowType)    // Keys released (for hold mode)
    case cancel              // Escape pressed
}

@Observable
@MainActor
final class HotkeyService {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var keyMonitor: Any?
    private var localKeyMonitor: Any?
    private var keyUpMonitor: Any?
    private var localKeyUpMonitor: Any?
    private var activeCombo: WorkflowType?  // Which combo is currently held
    var combinations = HotkeyCombination.defaults
    var isCapturingShortcut = false

    var onHotkeyEvent: ((HotkeyEvent) -> Void)?

    func start() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor in
                self?.handleFlags(event)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor in
                self?.handleFlags(event)
            }
            return event
        }
        // Escape key monitor for toggle mode and configurable Function-key hotkeys.
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in
                self?.handleKeyDown(event)
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in
                self?.handleKeyDown(event)
            }
            return event
        }
        keyUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyUp) { [weak self] event in
            Task { @MainActor in
                self?.handleKeyUp(event)
            }
        }
        localKeyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
            Task { @MainActor in
                self?.handleKeyUp(event)
            }
            return event
        }
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let keyUpMonitor { NSEvent.removeMonitor(keyUpMonitor) }
        if let localKeyUpMonitor { NSEvent.removeMonitor(localKeyUpMonitor) }
        globalMonitor = nil
        localMonitor = nil
        keyMonitor = nil
        localKeyMonitor = nil
        keyUpMonitor = nil
        localKeyUpMonitor = nil
    }

    private func handleFlags(_ event: NSEvent) {
        guard !isCapturingShortcut else { return }

        if let combo = activeCombo,
           let combination = combinations[combo],
           !combination.matchesModifierState(event.modifierFlags) {
            activeCombo = nil
            onHotkeyEvent?(.up(combo))
            return
        }

        guard activeCombo == nil else { return }

        if let type = WorkflowType.allCases.first(where: { combinations[$0]?.matchesFlags(event) == true }) {
            if activeCombo == nil {
                activeCombo = type
                onHotkeyEvent?(.down(type))
            }
            return
        }
    }

    private func handleKeyDown(_ event: NSEvent) {
        guard !isCapturingShortcut else { return }

        if event.keyCode == 53 { // Escape
            handleEscape()
            return
        }

        guard activeCombo == nil else { return }

        if let type = WorkflowType.allCases.first(where: { combinations[$0]?.matchesKeyDown(event) == true }) {
            activeCombo = type
            onHotkeyEvent?(.down(type))
        }
    }

    private func handleKeyUp(_ event: NSEvent) {
        guard !isCapturingShortcut else { return }

        guard let combo = activeCombo,
              combinations[combo]?.keyCode == event.keyCode else {
            return
        }

        activeCombo = nil
        onHotkeyEvent?(.up(combo))
    }

    private func handleEscape() {
        if activeCombo != nil {
            activeCombo = nil
        }
        onHotkeyEvent?(.cancel)
    }
}
