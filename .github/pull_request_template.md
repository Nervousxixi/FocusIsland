## Summary

- What changed and why:
- Related issue (if any): Closes #

## Testing on a Real Mac

- **Mac model:**
- **Display / cutout style tested:**
  - [ ] OLED floating pill
  - [ ] Classic notch
  - [ ] No cutout / external display
- **macOS version:**
- **Languages verified:**
  - [ ] English
  - [ ] 简体中文
- **Appearance verified** *(for UI changes)*:
  - [ ] Light Mode
  - [ ] Dark Mode
- **Scenarios checked** *(especially for geometry, multi-display, full-screen, media/camera coexistence, or touch/pointer input)*:

## Screenshots / Recordings *(for UI changes)*

Add before/after screenshots (in light and dark mode if relevant).

## Verification Output

```text
# Paste the final line from `swift run TokenisleTestRunner` and `bash scripts/build_app.sh`
```

## Checklist

- [ ] `swift run TokenisleTestRunner` passes locally with `0 failed`.
- [ ] `bash scripts/build_app.sh` completes cleanly (`Info.plist` valid and ad-hoc signature verified).
- [ ] Every user-facing string is bilingual (`L10n.t("中文", "English", english:)`) and checked for layout/truncation in both languages.
- [ ] No third-party dependencies were added (`Package.swift` uses Apple system frameworks only).
- [ ] Testable logic is placed in `Sources/FocusIslandCore/` with corresponding checks in `Tests/FocusIslandTestSuite/*Tests.swift`.
- [ ] If the version changed: `VERSION` and `AppVersion.fallback` match, and `CHANGELOG.md` is updated.
- [ ] Privacy & hygiene: no build output, personal paths, tokens, cookies, or credentials are committed. If this PR adds new network requests, local files, Keychain items, or child processes, the Privacy section of `README.md` / `README.zh-CN.md` and `SECURITY.md` are updated accordingly.
