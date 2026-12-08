import Cocoa
import Carbon.HIToolbox
import os

private let kbLog = Logger(subsystem: "com.traple.app", category: "keyboard")

// Key codes (HIToolbox)
private let kVK_Delete:    CGKeyCode = 0x33
private let kVK_Return:    CGKeyCode = 0x24
private let kVK_Tab:       CGKeyCode = 0x30
private let kVK_Escape:    CGKeyCode = 0x35
private let kVK_LeftArrow: CGKeyCode = 0x7B
private let kVK_RightArrow:CGKeyCode = 0x7C
private let kVK_UpArrow:   CGKeyCode = 0x7E
private let kVK_DownArrow: CGKeyCode = 0x7D
private let kVK_Home:        CGKeyCode = 0x73
private let kVK_End:         CGKeyCode = 0x77
private let kVK_ForwardDel:  CGKeyCode = 0x75
private let kVK_Option:    CGKeyCode = 0x3A
private let kVK_RightOpt:  CGKeyCode = 0x3D
private let kVK_V:         CGKeyCode = 0x09
private let kVK_C:         CGKeyCode = 0x08

// Marker stamped on events we inject so we can skip re-processing them.
private let kInjectionMarker: Int64 = 0x4C53574954434852
/// Stamps real keys re-delivered after an injection (see `finishInjection`).
private let kReplayMarker: Int64 = 0x4C53574954434853

class KeyboardMonitor {
    static let shared = KeyboardMonitor()

    private static let kEnabled       = "isEnabled"
    private static let kAutoDetect    = "autoDetect"
    private static let kBlacklist     = "blacklist"
    private static let kUseClipboard  = "useClipboardInjection"
    private static let kVerboseLog    = "verboseLogging"
    private static let kPerAppMemory  = "perAppLayoutMemory"

    private static let defaultBlacklist: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.apple.dt.Xcode",
        "com.apple.keychainaccess",
        "com.1password.1password",
        "com.1password.1password7",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
    ]

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.kEnabled)
            statusBarController?.updateStatus(enabled: isEnabled)
        }
    }
    var autoDetect: Bool {
        didSet { UserDefaults.standard.set(autoDetect, forKey: Self.kAutoDetect) }
    }
    var blacklist: Set<String> {
        didSet { UserDefaults.standard.set(Array(blacklist), forKey: Self.kBlacklist) }
    }
    var useClipboardInjection: Bool {
        didSet { UserDefaults.standard.set(useClipboardInjection, forKey: Self.kUseClipboard) }
    }
    var verboseLogging: Bool {
        didSet { UserDefaults.standard.set(verboseLogging, forKey: Self.kVerboseLog) }
    }
    var perAppLayoutMemory: Bool {
        didSet { UserDefaults.standard.set(perAppLayoutMemory, forKey: Self.kPerAppMemory) }
    }

    weak var statusBarController: StatusBarController?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            Self.kEnabled:      true,
            Self.kAutoDetect:   true,
            Self.kBlacklist:    Self.defaultBlacklist,
            Self.kUseClipboard: true,
            Self.kVerboseLog:   false,
            Self.kPerAppMemory: true,
        ])
        self.isEnabled             = d.bool(forKey: Self.kEnabled)
        self.autoDetect            = d.bool(forKey: Self.kAutoDetect)
        self.blacklist             = Set(d.stringArray(forKey: Self.kBlacklist) ?? Self.defaultBlacklist)
        self.useClipboardInjection = d.bool(forKey: Self.kUseClipboard)
        self.verboseLogging        = d.bool(forKey: Self.kVerboseLog)
        self.perAppLayoutMemory    = d.bool(forKey: Self.kPerAppMemory)
    }

    // MARK: - Private state

    private var eventTap: CFMachPort?
    private var wordBuffer: [Character] = []
    /// Keycode + shift state for each char in `wordBuffer`. Translated under
    /// the *current* TIS layout at terminator time so detection sees what the
    /// document actually contains, even if the system flipped layouts during
    /// typing (`event.keyboardGetUnicodeString` reflects layout-at-event-time
    /// while target apps re-translate via `UCKeyTranslate` under current).
    private var wordKeycodes: [(code: CGKeyCode, shift: Bool)] = []
    /// Source ID active when the first char of the current buffer was typed.
    /// If a later char is typed under a different source, the buffer is mixed
    /// (layout flipped mid-word) and must be reset.
    private var bufferLayoutID: String?
    // .hidSystemState: events carry the same source ID as real keyboard input.
    // Apps that filter by source (some accessibility-aware ones) accept HID
    // events more reliably than .privateState. Modifier flags from the user's
    // physical keyboard are stripped per-event via `ev.flags = []`.
    private let injectionSource = CGEventSource(stateID: .hidSystemState)
    private let injectionQueue = DispatchQueue(label: "com.traple.injection")

    private struct SwitchRecord {
        let original: String
        let converted: String
        let terminator: String
        let fromLocale: String
    }
    private var lastSwitch: SwitchRecord?

    /// Word just committed by a printable terminator (typically a space) that
    /// auto-detect left alone. Lets a smart-convert tap right after the space
    /// re-convert it. Dropped on any further keystroke, click, app/layout change.
    private struct CommittedWord {
        let text: String
        let terminator: String
    }
    private var lastWord: CommittedWord?

    // Punto-style modifier-tap detection: down + up of same modifier with no
    // intervening keystroke and within timeout = a "smart convert" trigger.
    private struct ModifierTracking {
        let keyCode: CGKeyCode
        let pressTime: Date
        var contaminated: Bool
    }
    private var modifierTracking: ModifierTracking?
    /// Real keyDowns swallowed while an injection was running; replayed in order after.
    private var heldEvents: [CGEvent] = []
    /// True from the end of an injection until its held keys have been re-posted.
    private var replayPending = false
    private static let maxHeldEvents = 64

    /// Number of injections (switch/undo) still running on `injectionQueue`.
    /// Main-thread only. While > 0, smart-convert taps are ignored so a
    /// double-tap can't interleave a second backspace/retype run.
    private var switchesInFlight = 0
    private static let modifierTapTimeout: TimeInterval = 0.5
    private static let smartConvertKeyCode: CGKeyCode = kVK_Option   // left Option (0x3A)

    // MARK: - Lifecycle

    func start() {
        guard eventTap == nil else { return }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
                              | (1 << CGEventType.flagsChanged.rawValue)
                              | (1 << CGEventType.leftMouseDown.rawValue)
                              | (1 << CGEventType.rightMouseDown.rawValue)
                              | (1 << CGEventType.otherMouseDown.rawValue)

        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo -> Unmanaged<CGEvent>? in
                let monitor = Unmanaged<KeyboardMonitor>.fromOpaque(userInfo!).takeUnretainedValue()
                return monitor.handle(proxy: proxy, type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )

        guard let tap else {
            NSLog("[Traple] CGEvent tap failed — Accessibility not granted")
            return
        }

        eventTap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        // App switch: clear buffer + restore the layout the user last had in
        // the newly-active app (per-app layout memory).
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == Bundle.main.bundleIdentifier { return }
            self?.wordBuffer.removeAll()
            self?.wordKeycodes.removeAll()
            self?.lastSwitch = nil; self?.lastWord = nil

            guard let self, self.perAppLayoutMemory, let bundleID = app?.bundleIdentifier else { return }
            let current = InputSourceManager.shared.currentSourceID()
            if let saved = InputSourceManager.shared.savedLayout(forApp: bundleID) {
                if saved != current {
                    InputSourceManager.shared.switchToSource(id: saved)
                    if self.verboseLogging {
                        kbLog.notice("per-app restore: \(bundleID, privacy: .public) → \(saved, privacy: .public)")
                    }
                }
            } else if let current {
                // First visit — seed the memory with whatever's active right now.
                InputSourceManager.shared.rememberLayout(current, forApp: bundleID)
                if self.verboseLogging {
                    kbLog.notice("per-app seed: \(bundleID, privacy: .public) ← \(current, privacy: .public)")
                }
            }
        }

        // Reset buffer on system input-source switch (Cmd+Space / Caps / etc.).
        // Identify our own switches by comparing current TIS source against
        // what we last selected — time-based gating misses cases where the
        // user toggles within the gating window.
        DistributedNotificationCenter.default.addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let current = InputSourceManager.shared.currentSourceID() ?? "?"
            let last    = InputSourceManager.shared.lastSetSourceID ?? "?"
            let verbose = self?.verboseLogging ?? false
            if current == last {
                if verbose { kbLog.notice("layout-notif: own (id=\(current, privacy: .public)) — skip") }
                // Still remember own-initiated switches per app — auto-correction
                // updates the per-app layout memory.
                if let self, self.perAppLayoutMemory,
                   let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                   bundleID != Bundle.main.bundleIdentifier {
                    InputSourceManager.shared.rememberLayout(current, forApp: bundleID)
                }
                return
            }
            if verbose { kbLog.notice("layout-notif: external (current=\(current, privacy: .public) vs last=\(last, privacy: .public)) — clear buffer") }
            self?.wordBuffer.removeAll()
            self?.wordKeycodes.removeAll()
            self?.lastSwitch = nil; self?.lastWord = nil

            // External switch (Cmd+Space etc.) — record for the front app.
            if let self, self.perAppLayoutMemory,
               let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
               bundleID != Bundle.main.bundleIdentifier {
                InputSourceManager.shared.rememberLayout(current, forApp: bundleID)
            }
        }
    }

    func stop() {
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    // MARK: - Event handling

    private func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // System disabled the tap (timeout watchdog or user input). Re-enable and bail.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return nil
        }

        // Skip any event we injected ourselves.
        if event.getIntegerValueField(.eventSourceUserData) == kInjectionMarker {
            return Unmanaged.passRetained(event)
        }
        guard isEnabled else { return Unmanaged.passRetained(event) }

        // A mouse click moves the caret: the buffered word no longer matches
        // what's under the cursor, and an Option+click isn't a lone tap.
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            wordBuffer.removeAll()
            wordKeycodes.removeAll()
            lastSwitch = nil; lastWord = nil
            modifierTracking?.contaminated = true
            return Unmanaged.passRetained(event)
        }

        // Blacklisted app — pass through, don't accumulate state.
        if isBlacklistedFrontApp() {
            wordBuffer.removeAll()
            wordKeycodes.removeAll()
            lastSwitch = nil; lastWord = nil
            return Unmanaged.passRetained(event)
        }

        // Modifier-tap detection (Punto-style). Pass-through always; fire on clean release.
        if type == .flagsChanged {
            let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
            let pressed = isModifierPressed(code: code, flags: event.flags)
            if pressed {
                if modifierTracking?.keyCode != code {
                    modifierTracking = ModifierTracking(keyCode: code, pressTime: Date(), contaminated: false)
                }
            } else if let t = modifierTracking, t.keyCode == code {
                let held = Date().timeIntervalSince(t.pressTime)
                if !t.contaminated, held < Self.modifierTapTimeout, code == Self.smartConvertKeyCode {
                    smartConvert()
                }
                modifierTracking = nil
            }
            return Unmanaged.passRetained(event)
        }

        guard type == .keyDown else { return Unmanaged.passRetained(event) }

        // An injection is rewriting the document (backspaces + paste): a real
        // key arriving now would interleave with it and be eaten by a
        // backspace. Hold it and replay once the injection has finished.
        let isReplay = event.getIntegerValueField(.eventSourceUserData) == kReplayMarker
        if switchesInFlight > 0 || (replayPending && !isReplay),
           heldEvents.count < Self.maxHeldEvents, let copy = event.copy() {
            heldEvents.append(copy)
            return nil
        }

        // Secure event input (password fields, some password managers): never
        // buffer, never inject.
        if IsSecureEventInputEnabled() {
            wordBuffer.removeAll()
            wordKeycodes.removeAll()
            lastSwitch = nil; lastWord = nil
            return Unmanaged.passRetained(event)
        }

        // Any user keystroke commits the prior switch (no longer undoable)
        // and contaminates any in-flight modifier-tap.
        lastSwitch = nil
        modifierTracking?.contaminated = true

        // Cmd+anything (paste/cut/undo/select-all/word-nav) invalidates buffer.
        if event.flags.contains(.maskCommand) {
            lastWord = nil
            wordBuffer.removeAll()
            wordKeycodes.removeAll()
            return Unmanaged.passRetained(event)
        }

        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))

        // --- Buffer invalidation keys ---
        if isNavigationKey(code) {
            lastWord = nil
            wordBuffer.removeAll()
            wordKeycodes.removeAll()
            return Unmanaged.passRetained(event)
        }

        // --- Backspace ---
        if code == kVK_Delete {
            lastWord = nil
            if !wordBuffer.isEmpty { wordBuffer.removeLast() }
            if !wordKeycodes.isEmpty { wordKeycodes.removeLast() }
            return Unmanaged.passRetained(event)
        }

        // --- Read the typed character ---
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &chars)
        guard length > 0 else { return Unmanaged.passRetained(event) }
        let str = String(utf16CodeUnits: Array(chars.prefix(length)), count: length)
        guard let char = str.first else { return Unmanaged.passRetained(event) }

        // --- Word terminators: space, enter, punctuation ---
        let isSpecialTerminator = code == kVK_Return || code == kVK_Tab || code == kVK_Escape
        // Tab / Enter end the word but should never trigger a conversion —
        // they're often used for navigation or commit actions, not typing.
        let suppressDetection = code == kVK_Return || code == kVK_Tab
        if isTerminator(char) || isSpecialTerminator {
            if !suppressDetection, autoDetect, !wordBuffer.isEmpty {
                // Translate buffered keycodes under the *current* TIS layout —
                // that's what target apps actually rendered into their document.
                // Falls back to wordBuffer if translation fails.
                let currentLocale = InputSourceManager.shared.currentLocale()
                let translated = translate(keycodes: wordKeycodes, layout: nil) ?? String(wordBuffer)
                let mapping = LanguageDetector.detectRequiredMapping(for: translated, terminator: char, currentLocale: currentLocale)
                if verboseLogging {
                    kbLog.notice("term: buf='\(String(self.wordBuffer), privacy: .private)' tr='\(translated, privacy: .private)' loc=\(currentLocale, privacy: .public) → \(mapping == nil ? "skip" : "convert", privacy: .public)")
                }
                if let mapping = mapping {
                    let termCode: CGKeyCode? = isSpecialTerminator ? code : nil
                    // Use translated word as the original — that's what's on screen.
                    performSwitch(mapping: mapping, original: translated, terminatorChar: char, terminatorCode: termCode)
                    wordBuffer.removeAll()
                    wordKeycodes.removeAll()
                    return nil
                }
            }
            // Remember an unconverted word ended by a printable terminator so
            // smart-convert can still reach it. Return/Tab move the caret to
            // a new line/field — not reachable by backspacing.
            if !isSpecialTerminator, !wordBuffer.isEmpty {
                lastWord = CommittedWord(
                    text: translate(keycodes: wordKeycodes, layout: nil) ?? String(wordBuffer),
                    terminator: String(char))
            } else {
                lastWord = nil
            }
            wordBuffer.removeAll()
            wordKeycodes.removeAll()
            return Unmanaged.passRetained(event)
        }

        // --- Regular character: add to buffer ---
        lastWord = nil
        // Reset buffer if the input source changed mid-word; otherwise the
        // buffer mixes scripts from two layouts and detection misclassifies.
        let nowID = InputSourceManager.shared.currentSourceID()
        if !wordBuffer.isEmpty, let prev = bufferLayoutID, prev != nowID {
            if verboseLogging {
                kbLog.notice("layout-shift mid-word: \(prev, privacy: .public) → \(nowID ?? "nil", privacy: .public) — buffer reset")
            }
            wordBuffer.removeAll()
            wordKeycodes.removeAll()
        }
        if wordBuffer.isEmpty {
            bufferLayoutID = nowID
        }
        wordBuffer.append(char)
        wordKeycodes.append((code: code, shift: event.flags.contains(.maskShift)))
        return Unmanaged.passRetained(event)
    }

    // MARK: - Switch logic

    /// Manually switch the current word buffer (called from menu).
    func switchCurrentWord() {
        guard !wordBuffer.isEmpty else { return }
        let locale = InputSourceManager.shared.currentLocale()
        let mapping = locale == "ru" ? LayoutMappings.russianToQwerty : LayoutMappings.qwertyToRussian
        let translated = translate(keycodes: wordKeycodes, layout: nil) ?? String(wordBuffer)
        performSwitch(mapping: mapping, original: translated, terminatorChar: nil, terminatorCode: nil)
        wordBuffer.removeAll()
        wordKeycodes.removeAll()
    }

    private func performSwitch(mapping: LayoutMapping, original: String, terminatorChar: Character?, terminatorCode: CGKeyCode?, alreadyTyped trailing: String = "") {
        let converted = mapping.convert(original)
        // `trailing` is a terminator already in the document: delete it along
        // with the word and retype it verbatim (not layout-mapped).
        let originalCount = original.count + trailing.count
        let useClipboard = useClipboardInjection
        let toLocale = mapping.toLocale

        // Capture pasteboard snapshot synchronously on main thread before
        // launching async injection — keeps the user's clipboard state safe.
        let snapshot: [NSPasteboardItem]? = useClipboard ? snapshotPasteboard() : nil

        // Save lastSwitch BEFORE injection — so a fast user Option-tap during
        // the post-injection settling window can still find it.
        lastSwitch = SwitchRecord(
            original: original,
            converted: converted,
            terminator: terminatorChar.map(String.init) ?? trailing,
            fromLocale: mapping.fromLocale
        )

        switchesInFlight += 1
        injectionQueue.async { [weak self] in
            guard let self = self else { return }
            defer { DispatchQueue.main.async { self.finishInjection() } }
            let t0 = Date()
            if self.verboseLogging {
                kbLog.notice("inject START orig='\(original, privacy: .private)' conv='\(converted, privacy: .private)' useClip=\(useClipboard, privacy: .public)")
            }

            // Pre-delay to let the app stabilize after the user's terminator
            // keystroke + any modifier release — matches punto-switcher.
            Thread.sleep(forTimeInterval: 0.05)

            // Delete original word (backspaces).
            for _ in 0..<originalCount {
                self.postKey(code: kVK_Delete, isDown: true)
                self.postKey(code: kVK_Delete, isDown: false)
                Thread.sleep(forTimeInterval: 0.02)
            }
            Thread.sleep(forTimeInterval: 0.02)
            if self.verboseLogging {
                kbLog.notice("inject backspaces done at +\(Int(Date().timeIntervalSince(t0)*1000), privacy: .public)ms")
            }

            // Insert converted text.
            if useClipboard {
                DispatchQueue.main.sync {
                    self.setTransientPasteboard(converted + trailing)
                }
                self.postKey(code: kVK_V, isDown: true,  flags: .maskCommand)
                self.postKey(code: kVK_V, isDown: false, flags: .maskCommand)
                Thread.sleep(forTimeInterval: 0.03)
            } else {
                for char in converted + trailing {
                    var utf16 = Array(String(char).utf16)
                    self.postUnicode(&utf16, isDown: true)
                    self.postUnicode(&utf16, isDown: false)
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }

            // Switch input source BEFORE replaying terminator.
            DispatchQueue.main.sync {
                InputSourceManager.shared.switchTo(locale: toLocale)
            }

            // Replay terminator: special keys by keycode, printable as unicode.
            if let code = terminatorCode {
                self.postKey(code: code, isDown: true)
                self.postKey(code: code, isDown: false)
            } else if let char = terminatorChar {
                var utf16 = Array(String(char).utf16)
                self.postUnicode(&utf16, isDown: true)
                self.postUnicode(&utf16, isDown: false)
            }

            if self.verboseLogging {
                kbLog.notice("inject DONE total=\(Int(Date().timeIntervalSince(t0)*1000), privacy: .public)ms")
            }

            // Restore pasteboard well after the paste has settled.
            if let snapshot {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self.restorePasteboard(snapshot)
                }
            }
        }
    }

    /// Main thread, at the end of every injection: drop the in-flight count and,
    /// once the last injection is done, re-deliver keys held meanwhile.
    private func finishInjection() {
        switchesInFlight -= 1
        guard switchesInFlight == 0, !heldEvents.isEmpty else { return }
        // Let the app finish consuming the injected paste/terminator first.
        // New real keys keep queueing behind the held ones meanwhile.
        replayPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self = self else { return }
            self.replayPending = false
            guard self.switchesInFlight == 0 else { return }  // next injection's finish will replay
            let events = self.heldEvents
            self.heldEvents.removeAll()
            for down in events {
                // Not injection-stamped: they flow through the tap like typed keys,
                // so the word buffer sees them. If one starts a new injection the
                // rest are held again, in order.
                down.setIntegerValueField(.eventSourceUserData, value: kReplayMarker)
                down.post(tap: .cghidEventTap)
                if let up = down.copy() {
                    up.type = .keyUp
                    up.post(tap: .cghidEventTap)
                }
            }
        }
    }

    private func snapshotPasteboard() -> [NSPasteboardItem] {
        let pb = NSPasteboard.general
        return (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    /// changeCount right after our last pasteboard write (main thread only).
    /// Restore is skipped if it moved: the user copied something in between.
    private var ownPasteboardCount = -1

    /// Put text on the pasteboard flagged concealed + transient so clipboard
    /// managers (nspasteboard.org convention) don't record what the user typed.
    /// Main thread only.
    private func setTransientPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        pb.declareTypes([.string, concealed, transient], owner: nil)
        pb.setString(text, forType: .string)
        pb.setData(Data(), forType: concealed)
        pb.setData(Data(), forType: transient)
        ownPasteboardCount = pb.changeCount
    }

    private func restorePasteboard(_ snapshot: [NSPasteboardItem]) {
        let pb = NSPasteboard.general
        guard pb.changeCount == ownPasteboardCount else { return }
        pb.clearContents()
        if !snapshot.isEmpty {
            pb.writeObjects(snapshot)
        }
    }

    private func performUndo() {
        guard let rec = lastSwitch else { return }
        lastSwitch = nil; lastWord = nil

        let restored = rec.original + rec.terminator
        let deleteCount = rec.terminator.count + rec.converted.count
        let useClipboard = useClipboardInjection
        let toLocale = rec.fromLocale

        let snapshot: [NSPasteboardItem]? = useClipboard ? snapshotPasteboard() : nil

        switchesInFlight += 1
        injectionQueue.async { [weak self] in
            guard let self = self else { return }
            defer { DispatchQueue.main.async { self.finishInjection() } }

            Thread.sleep(forTimeInterval: 0.05)
            for _ in 0..<deleteCount {
                self.postKey(code: kVK_Delete, isDown: true)
                self.postKey(code: kVK_Delete, isDown: false)
                Thread.sleep(forTimeInterval: 0.02)
            }
            Thread.sleep(forTimeInterval: 0.02)

            if useClipboard {
                DispatchQueue.main.sync {
                    self.setTransientPasteboard(restored)
                }
                self.postKey(code: kVK_V, isDown: true,  flags: .maskCommand)
                self.postKey(code: kVK_V, isDown: false, flags: .maskCommand)
                Thread.sleep(forTimeInterval: 0.03)
            } else {
                for char in restored {
                    var utf16 = Array(String(char).utf16)
                    self.postUnicode(&utf16, isDown: true)
                    self.postUnicode(&utf16, isDown: false)
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }

            DispatchQueue.main.sync {
                InputSourceManager.shared.switchTo(locale: toLocale)
            }

            if let snapshot {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self.restorePasteboard(snapshot)
                }
            }
        }

        wordBuffer.removeAll()
        wordKeycodes.removeAll()
        // Keep the word reachable so the next tap converts it again (toggle),
        // unless the terminator was a control key (Esc).
        let ctl = rec.terminator.unicodeScalars.contains { $0.value < 0x20 }
        lastWord = ctl ? nil : CommittedWord(text: rec.original, terminator: rec.terminator)
    }

    // MARK: - Event posting helpers

    private func postKey(code: CGKeyCode, isDown: Bool, flags: CGEventFlags = []) {
        guard let ev = CGEvent(keyboardEventSource: injectionSource, virtualKey: code, keyDown: isDown) else { return }
        ev.flags = flags
        ev.setIntegerValueField(.eventSourceUserData, value: kInjectionMarker)
        ev.post(tap: .cghidEventTap)
    }

    private func postUnicode(_ utf16: inout [UniChar], isDown: Bool) {
        guard let ev = CGEvent(keyboardEventSource: injectionSource, virtualKey: 0, keyDown: isDown) else { return }
        ev.flags = []
        ev.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
        ev.setIntegerValueField(.eventSourceUserData, value: kInjectionMarker)
        ev.post(tap: .cghidEventTap)
    }

    // MARK: - Helpers

    func frontAppBundleID() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    func isBlacklistedFrontApp() -> Bool {
        guard let id = frontAppBundleID() else { return false }
        return blacklist.contains(id)
    }

    func toggleBlacklistFrontApp() {
        guard let id = frontAppBundleID() else { return }
        if blacklist.contains(id) { blacklist.remove(id) }
        else { blacklist.insert(id) }
    }

    // Smart-convert priority:
    // 1. Selected text → relayout the selection in place (Punto-style).
    // 2. Pending auto-switch → undo it.
    // 3. Otherwise → manual switch on the current word buffer.
    private func smartConvert() {
        guard switchesInFlight == 0 else { return }
        let probe = SelectionService.probe()
        if verboseLogging {
            kbLog.notice("smart-convert: probe=\(String(describing: probe), privacy: .private) front=\(self.frontAppBundleID() ?? "?", privacy: .public) buf=\(self.wordBuffer.count) lastSwitch=\(self.lastSwitch != nil) lastWord=\(self.lastWord != nil)")
        }
        if case .text(let sel) = probe {
            relayoutSelection(sel)
            return
        }
        // With no typing state to act on, a selection is the only thing left:
        // try via Cmd+C when AX didn't report one.
        // Chromium/Electron can answer "no selection" even when text is selected,
        // so `.none` is not trusted here either.
        if lastSwitch == nil, wordBuffer.isEmpty, lastWord == nil {
            convertSelectionViaClipboard()
            return
        }
        if lastSwitch != nil {
            performUndo()
        } else if wordBuffer.isEmpty, let w = lastWord {
            // Right after a space/punctuation: re-convert the word before it.
            lastWord = nil
            let hasCyrillic = w.text.unicodeScalars.contains { $0.value >= 0x0400 && $0.value <= 0x04FF }
            let mapping = hasCyrillic ? LayoutMappings.russianToQwerty : LayoutMappings.qwertyToRussian
            performSwitch(mapping: mapping, original: w.text, terminatorChar: nil, terminatorCode: nil,
                          alreadyTyped: w.terminator)
        } else {
            switchCurrentWord()
        }
    }

    /// Mixed selections: pick the direction by the majority script.
    private func selectionMapping(for text: String) -> LayoutMapping {
        let cyrillic = text.unicodeScalars.filter { $0.value >= 0x0400 && $0.value <= 0x04FF }.count
        let latin = text.unicodeScalars.filter { $0.isASCII && CharacterSet.letters.contains($0) }.count
        return cyrillic > latin ? LayoutMappings.russianToQwerty : LayoutMappings.qwertyToRussian
    }

    /// Selection read via Cmd+C, replaced via Cmd+V. Runs on the injection
    /// queue (the tap callback must not block on the target app).
    private func convertSelectionViaClipboard(knownText: String? = nil) {
        let snapshot = snapshotPasteboard()
        let pb = NSPasteboard.general
        pb.clearContents()
        let baseline = pb.changeCount
        ownPasteboardCount = baseline
        switchesInFlight += 1
        injectionQueue.async { [weak self] in
            guard let self = self else { return }
            defer { DispatchQueue.main.async { self.finishInjection() } }

            Thread.sleep(forTimeInterval: 0.03)
            // AX already gave us the text: skip Cmd+C (Electron apps ignore the
            // injected copy) and just paste over the still-selected text.
            var copied: String? = knownText
            if knownText == nil {
                self.postKey(code: kVK_C, isDown: true,  flags: .maskCommand)
                self.postKey(code: kVK_C, isDown: false, flags: .maskCommand)
            }
            for _ in 0..<(knownText == nil ? 25 : 0) {
                Thread.sleep(forTimeInterval: 0.01)
                if pb.changeCount != baseline {
                    Thread.sleep(forTimeInterval: 0.01)
                    copied = pb.string(forType: .string)
                    break
                }
            }
            if self.verboseLogging {
                kbLog.notice("clip-copy: \(copied == nil ? "TIMEOUT (nothing copied)" : "got \(copied!.count) chars", privacy: .public) changeCount \(baseline)→\(pb.changeCount)")
            }
            guard let text = copied, !text.isEmpty else {
                DispatchQueue.main.async { self.restorePasteboard(snapshot) }   // nothing was selected
                return
            }
            let mapping = self.selectionMapping(for: text)
            let converted = mapping.convert(text)
            DispatchQueue.main.sync {
                self.setTransientPasteboard(converted)
            }
            self.postKey(code: kVK_V, isDown: true,  flags: .maskCommand)
            self.postKey(code: kVK_V, isDown: false, flags: .maskCommand)
            Thread.sleep(forTimeInterval: 0.05)
            if self.verboseLogging { kbLog.notice("clip-paste: pasted \(converted.count) chars") }
            DispatchQueue.main.sync {
                InputSourceManager.shared.switchTo(locale: mapping.toLocale)
            }
            // Electron reads the pasteboard late; restoring too early pastes the
            // user's OLD clipboard instead of the converted text.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                self.restorePasteboard(snapshot)
            }
        }
    }

    private func relayoutSelection(_ text: String) {
        let mapping = selectionMapping(for: text)
        let converted = mapping.convert(text)
        if SelectionService.replaceSelection(with: converted) {
            InputSourceManager.shared.switchTo(locale: mapping.toLocale)
            wordBuffer.removeAll()
            wordKeycodes.removeAll()
            lastSwitch = nil; lastWord = nil
            // Chromium/Electron report success but ignore the AX write. If the
            // same text is still selected a moment later, redo it via clipboard.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self = self, self.switchesInFlight == 0 else { return }
                if case .text(let now) = SelectionService.probe(), now == text {
                    if self.verboseLogging { kbLog.notice("AX replace ignored — clipboard fallback") }
                    self.convertSelectionViaClipboard(knownText: text)
                }
            }
        } else {
            // AX read the selection but refused the write (browsers, some
            // Electron views) — replace it via clipboard instead.
            convertSelectionViaClipboard(knownText: text)
        }
    }

    private func isModifierPressed(code: CGKeyCode, flags: CGEventFlags) -> Bool {
        switch code {
        case 0x3A, 0x3D: return flags.contains(.maskAlternate)   // Option L/R
        case 0x37, 0x36: return flags.contains(.maskCommand)     // Cmd L/R
        case 0x38, 0x3C: return flags.contains(.maskShift)       // Shift L/R
        case 0x3B, 0x3E: return flags.contains(.maskControl)     // Ctrl L/R
        default: return false
        }
    }

    /// Translate buffered keycodes into a string under the given TIS layout
    /// (or current layout if `nil`). Mirrors what target apps do via
    /// `interpretKeyEvents:` → `UCKeyTranslate`. Returns nil on any failure.
    private func translate(keycodes: [(code: CGKeyCode, shift: Bool)], layout: TISInputSource?) -> String? {
        guard !keycodes.isEmpty else { return "" }
        let src: TISInputSource
        if let layout {
            src = layout
        } else {
            guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
            src = cur
        }
        guard let dataPtr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let cfData = Unmanaged<CFData>.fromOpaque(dataPtr).takeUnretainedValue()
        let data = cfData as Data

        var deadKeyState: UInt32 = 0
        let kbdType = UInt32(LMGetKbdType())
        var result = ""

        for entry in keycodes {
            let mods: UInt32 = entry.shift ? 2 : 0   // shift bit in UCKeyTranslate modifier-key state
            var buf = [UniChar](repeating: 0, count: 4)
            var actualLen = 0
            let status = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> OSStatus in
                guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
                return UCKeyTranslate(
                    layout,
                    UInt16(entry.code),
                    UInt16(kUCKeyActionDisplay),
                    mods,
                    kbdType,
                    OptionBits(kUCKeyTranslateNoDeadKeysBit),
                    &deadKeyState,
                    4,
                    &actualLen,
                    &buf
                )
            }
            guard status == noErr, actualLen > 0 else { return nil }
            result += String(utf16CodeUnits: buf, count: actualLen)
        }
        return result
    }

    private func isNavigationKey(_ code: CGKeyCode) -> Bool {
        [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
         kVK_Home, kVK_End, kVK_ForwardDel].contains(code)
    }

    private func isTerminator(_ char: Character) -> Bool {
        " \t\r\n.,!?;:()[]{}\"".contains(char)
    }
}
