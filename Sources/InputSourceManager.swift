import Carbon.HIToolbox
import Foundation

class InputSourceManager {
    static let shared = InputSourceManager()

    /// Source ID we last selected, so listeners can distinguish a notification
    /// fired for our own switch (current ID matches this) from an external one.
    private(set) var lastSetSourceID: String?

    private static let kLastEnglishSourceID = "lastEnglishSourceID"
    private static let kPerAppLayouts       = "perAppLayouts"

    /// `[bundleID: TIS-source-ID]` — last layout the user/we settled on per app.
    private var perAppLayouts: [String: String] = {
        UserDefaults.standard.dictionary(forKey: kPerAppLayouts) as? [String: String] ?? [:]
    }()

    func savedLayout(forApp bundleID: String) -> String? {
        perAppLayouts[bundleID]
    }

    func rememberLayout(_ sourceID: String, forApp bundleID: String) {
        guard perAppLayouts[bundleID] != sourceID else { return }
        perAppLayouts[bundleID] = sourceID
        UserDefaults.standard.set(perAppLayouts, forKey: Self.kPerAppLayouts)
    }

    /// Switch to the given source ID directly (bypasses locale resolution).
    @discardableResult
    func switchToSource(id: String) -> Bool {
        guard let list = enabledSources() else { return false }
        return select(in: list, where: { $0 == id })
    }

    static func overrideKey(forLocale locale: String) -> String { "inputSourceID_\(locale)" }

    struct SourceInfo {
        let id: String
        let name: String
    }

    func enabledKeyboardSources() -> [SourceInfo] {
        guard let list = enabledSources() else { return [] }
        return list.compactMap { src in
            guard let id = sourceID(src), id.hasPrefix("com.apple.keylayout.") else { return nil }
            let name = sourceName(src) ?? id
            return SourceInfo(id: id, name: name)
        }
    }

    func overrideID(forLocale locale: String) -> String? {
        UserDefaults.standard.string(forKey: Self.overrideKey(forLocale: locale))
    }

    func setOverride(_ id: String?, forLocale locale: String) {
        let key = Self.overrideKey(forLocale: locale)
        if let id { UserDefaults.standard.set(id, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }

    func currentLocale() -> String {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = sourceID(src) else { return "en" }
        if isRussianID(id) { return "ru" }
        if isSpanishID(id) { return "es" }
        UserDefaults.standard.set(id, forKey: Self.kLastEnglishSourceID)
        return "en"
    }

    /// Switch the system input source to the given locale.
    func switchTo(locale: String) {
        guard let list = enabledSources() else { return }

        // 0. User-set override wins.
        if let override = overrideID(forLocale: locale),
           select(in: list, where: { $0 == override }) { return }

        switch locale {
        case "ru":
            select(in: list) { isRussianID($0) }
        case "es":
            select(in: list) { isSpanishID($0) }
        default:
            // 1. Exact match on cached last-seen English source.
            if let cached = UserDefaults.standard.string(forKey: Self.kLastEnglishSourceID),
               select(in: list, where: { $0 == cached }) { return }
            // 2. First enabled keyboard layout that isn't Russian or Spanish.
            if select(in: list, where: { id in
                id.hasPrefix("com.apple.keylayout.") && !isRussianID(id) && !isSpanishID(id)
            }) { return }
            // 3. Last-resort fallback.
            select(in: list) { $0 == "com.apple.keylayout.US" || $0 == "com.apple.keylayout.ABC" }
        }
    }

    // MARK: - Helpers

    private func enabledSources() -> [TISInputSource]? {
        TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource]
    }

    @discardableResult
    private func select(in list: [TISInputSource], where match: (String) -> Bool) -> Bool {
        for source in list {
            guard let id = sourceID(source) else { continue }
            if match(id) {
                TISSelectInputSource(source)
                lastSetSourceID = id
                return true
            }
        }
        return false
    }

    /// Currently-active TIS source ID (or nil if query fails).
    func currentSourceID() -> String? {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return sourceID(src)
    }

    /// Map a known source ID to a locale tag.
    func locale(forSourceID id: String?) -> String? {
        guard let id else { return nil }
        if isRussianID(id) { return "ru" }
        if isSpanishID(id) { return "es" }
        return "en"
    }

    private func isRussianID(_ id: String) -> Bool {
        id.contains("Russian") || id.lowercased().contains(".ru")
    }

    private func isSpanishID(_ id: String) -> Bool {
        id.contains("Spanish") || id.contains(".es-") || id.contains("-ES")
            || id.lowercased().contains("spanish")
    }

    private func sourceID(_ source: TISInputSource) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private func sourceName(_ source: TISInputSource) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }
}
