import Cocoa

/// Borrows the clipboard for paste-based fixes and gives it back afterwards.
///
/// Fixes can overlap: a second tap may start before the first one's clipboard
/// has been put back. The clipboard then holds Traple's own text, so the copy
/// saved by the first fix is kept until the last one is done.
/// Main thread only.
final class ClipboardKeeper {
    private let pasteboard: NSPasteboard
    private var saved: [NSPasteboardItem]?
    /// changeCount right after our last write. If it moved, somebody else
    /// copied something and the clipboard is theirs.
    private var ownCount = -1
    /// Bumped by every new fix; cancels restores scheduled by earlier ones.
    private var generation = 0

    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    /// Call at the start of every fix, before touching the clipboard.
    func begin() {
        generation += 1
        if saved == nil || pasteboard.changeCount != ownCount { saved = snapshot() }
    }

    /// Empty the clipboard; returns the changeCount to compare against when
    /// waiting for an app to answer Cmd+C.
    func clear() -> Int {
        pasteboard.clearContents()
        ownCount = pasteboard.changeCount
        return ownCount
    }

    /// Put our text on the clipboard: this Mac only (no Universal Clipboard),
    /// flagged so clipboard managers don't record it (nspasteboard.org).
    func write(_ text: String) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.concealed)
        item.setData(Data(), forType: Self.transient)
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.writeObjects([item])
        ownCount = pasteboard.changeCount
    }

    /// Treat what is on the clipboard now (the answer to our Cmd+C) as ours,
    /// so that restoring may replace it.
    func adoptCurrent() { ownCount = pasteboard.changeCount }

    func restore(after delay: TimeInterval) {
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.generation == g else { return }
            self.restoreNow()
        }
    }

    func restoreNow() {
        guard let items = saved else { return }
        saved = nil
        guard pasteboard.changeCount == ownCount else { return }
        // A password manager's copy must not start syncing because we put it back.
        let secret = items.contains { $0.types.contains(Self.concealed) }
        pasteboard.prepareForNewContents(with: secret ? .currentHostOnly : [])
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    private func snapshot() -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    /// Editors such as VS Code copy the whole current line on Cmd+C when
    /// nothing is selected: one line ending in a line break.
    static func looksLikeWholeLine(_ text: String) -> Bool {
        guard let last = text.last, last.isNewline else { return false }
        return !text.dropLast().contains { $0.isNewline }
    }
}
