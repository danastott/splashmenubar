## Checklist

- [ ] `make` builds cleanly
- [ ] `make test` passes (needs a full Xcode)
- [ ] `make check-i18n` passes — new or changed UI strings have keys in
      `en.lproj` **and** every other locale
- [ ] `swiftlint` reports no new violations (if installed)
- [ ] UI changes include a screenshot in the description

## What this PR does

<!-- What changed and why. One change per PR. -->

## Notes for review

<!-- Anything non-obvious: design decisions, edge cases, follow-ups. -->

Please don't bump the version, edit `Info.plist`, or touch `Casks/` in a PR —
the maintainer handles releases (see [README → Releasing](README.md#releasing)).
