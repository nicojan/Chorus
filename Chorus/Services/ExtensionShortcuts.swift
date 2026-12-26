import AppKit

/// Hands a key press to the extensions, unless Chorus's own menus use it.
@MainActor
enum ExtensionShortcuts {
    /// Whether an item in `menu` that could run now has the event's shortcut.
    /// Chorus's shortcuts are all menu items. A disabled one does not count:
    /// ⌘⇧L is Lock Now, and Bitwarden's fill while the app lock is off.
    ///
    /// `services` is the system's Services menu, which does not count either:
    /// Make New Sticky Note has ⌘⇧Y and Search With Google ⌘⇧L, Bitwarden's
    /// two, and both read as enabled until the menu opens.
    static func isTaken(_ event: NSEvent, in menu: NSMenu?, services: NSMenu? = NSApp.servicesMenu) -> Bool {
        guard let menu, let key = event.characters(byApplyingModifiers: [])?.lowercased(), !key.isEmpty else { return false }
        // Items go on and off as a menu opens, so bring them up to date.
        menu.update()
        let modifiers = event.modifierFlags.intersection(shortcutModifiers)
        return menu.items.contains { item in
            if let submenu = item.submenu { return submenu !== services && isTaken(event, in: submenu, services: services) }
            guard item.isEnabled, !item.isHidden, !item.keyEquivalent.isEmpty else { return false }
            // AppKit reads an uppercase key equivalent as one with Shift.
            let lowercased = item.keyEquivalent.lowercased()
            let shift: NSEvent.ModifierFlags = lowercased == item.keyEquivalent ? [] : .shift
            return lowercased == key && item.keyEquivalentModifierMask.intersection(shortcutModifiers).union(shift) == modifiers
        }
    }

    /// Whether the press could be a shortcut at all. Plain typing and Shift
    /// alone never are, nor is a key held down.
    static func isCandidate(_ event: NSEvent) -> Bool {
        event.type == .keyDown && !event.isARepeat
            && !event.modifierFlags.isDisjoint(with: [.command, .control, .option])
    }

    private static let shortcutModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
}
