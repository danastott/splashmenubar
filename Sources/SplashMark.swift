// The menu bar marks: a water drop (waiting for the server) and a drop
// landing in a pool (serving). Both are template images the system tints
// for the menu bar's own appearance (light, dark, or wallpaper-tinted) —
// including right at launch, before the status item's appearance has settled.

import AppKit

enum SplashMark {
    /// The mark for the current state, as a template image: the system
    /// draws it in the menu bar's own color, so no light/dark decision
    /// happens here.
    static func menuBarImage(serving: Bool) -> NSImage {
        let name = serving ? "MenuBarIconTemplate" : "MenuBarIconDropTemplate"
        let image = NSImage(named: name) ?? NSImage()
        image.isTemplate = true
        return image
    }
}
