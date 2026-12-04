# Contributing to Splash Menu Bar

Thanks for your interest in Splash Menu Bar! It's a personal project that I
maintain in my spare time, so contributions are welcome but reviewed when I
get to them. A few ground rules:

- Open an issue before starting anything large, so we agree on the approach
  first.
- Keep pull requests small and focused — one change per PR.
- Bugs: use the [issue form](https://github.com/danastott/splashmenubar/issues/new/choose).
  Feature ideas are welcome too.
- Security problems are never public issues: see [SECURITY.md](SECURITY.md).

## Requirements

- Apple silicon (M3 or later), macOS 13.0 or later
- The Swift toolchain from Xcode or the Command Line Tools
- A full Xcode (not just the CLT) for the unit tests

## Build and test

```sh
make                # builds SplashMenuBar.app
make run            # builds and launches
make test           # runs the unit tests (needs a full Xcode)
make check-i18n     # verifies the localization files (see below)
make dmg              # builds the release .dmg (maintainers; see README "Releasing")
make clean
```

If you have [SwiftLint](https://github.com/realm/SwiftLint) installed, run
`swiftlint` in the repo root — the config is committed
([.swiftlint.yml](.swiftlint.yml)).

## Localized strings

Every user-facing string goes through
`Resources/en.lproj/Localizable.strings`. The key is the English source text
itself; a missing key falls back to the key, so the app degrades gracefully.

When you add or change UI text in `Sources/`:

1. Add the key (the new English text) to `en.lproj`.
2. Add the same key to **every** other locale — `de`, `es`, `fr`, `it`, `ja`,
   `ko`, `nl`, `pl`, `pt-BR`, `pt-PT`, `ru`, `tr`, `zh-Hans`, `zh-Hant` —
   translated if you can, otherwise the English text as a placeholder.
3. `make check-i18n` must pass: it checks key-set parity across all locales,
   that format specifiers (`%@`, `%lld`, …) line up with the English key, and
   that no simple UI literal in `Sources/` is missing from `en.lproj`.

If you're contributing a translation rather than code, don't touch
`en.lproj`; edit one `Resources/<locale>.lproj/Localizable.strings` and run
the per-locale check:

```sh
python3 scripts/check_locale.py <locale>   # e.g. de
```

## Pull requests

- Fill in the PR template checklist — build, tests, i18n.
- Don't bump the version, touch `Info.plist`, or edit `Casks/` — releases are
  handled by the maintainer (see [Releasing](README.md#releasing)).
- Commit messages are short, with a lower-case area prefix:
  `i18n: splash 1.7.5 strings in 15 locales`,
  `README: app icon in the header`.

## Where things live

- `Sources/` — the whole app (AppKit menu bar extra + SwiftUI UI)
- `Tests/` — unit tests (XCTest)
- `Resources/*.lproj` — localizations (15 locales)
- `scripts/` — the localization checks
- `Casks/splashmenubar.rb` — the Homebrew Cask (synced with the
  [danastott/homebrew-tap](https://github.com/danastott/homebrew-tap) repo)
