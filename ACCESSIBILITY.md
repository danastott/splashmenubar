# Accessibility

Splash Menu Bar is a small, single-user macOS menu bar app. The commitment
is practical: standard macOS assistive technologies should be able to read
and drive every screen.

## Supported environments

- macOS 13.0 or later, Apple silicon
- The flyout (an NSPopover), the Settings window, and the Logs and Model
  windows are native SwiftUI UI built from standard controls — buttons,
  pickers, steppers, toggles, lists, text fields — so they expose the
  platform's default accessibility traits.

## What the app supports

- **VoiceOver**: every control is a standard SwiftUI control with a
  sensible label; the numeric readouts (tok/s, prefill, cache hit, GPU/CPU/
  RAM, temperature) are real text next to the gauges, not rendered
  graphics.
- **Keyboard**: the flyout opens from the menu bar item; Settings opens
  with ⌘, after focusing the flyout; all dialogs are keyboard-navigable.
- **Appearance**: follows the system light/dark appearance and accent
  color; the menu bar icon is a template image that adapts automatically.
- **Language**: the UI is fully localizable (15 locales), and screen
  readers read the app in the active macOS language.

## Known limitations

- The gauges and the speed-over-time graph are visual: their values are
  shown as text, but the *trend* they show is not described.
- The Logs dialog holds an in-memory buffer (the last 400 lines per
  channel) — long logs scroll but can't be searched.
- The app has no web content, so web standards (WCAG, ARIA) don't apply
  directly.

## Reporting an accessibility barrier

Open a [bug report](https://github.com/danastott/splashmenubar/issues/new?template=bug_report.yml)
with `[A11y]` in the title, and include:

- macOS version, app version, and the input method (VoiceOver, keyboard, …)
- the exact screen and control
- what happened vs. what you expected

…or email danastott@gmail.com.
