---
trigger: always_on
---

# LocalOCR macOS SwiftUI & Apple HIG Standards

When editing SwiftUI views in `LocalOCR`, `LocalOCRLite`, or `LocalOCRCore`, follow these mandatory project rules:

1. **macOS ScrollView Gutter (Apple HIG `contentMargins(_:for:)`)**
   - NEVER wrap a `ScrollView` inside outer horizontal `.padding(...)` — outer padding pulls the `NSScrollView` inward and forces the macOS scroller thumb to overlap buttons, cards, and text on the trailing edge.
   - Keep every `ScrollView` edge-to-edge within its container/pane. Apply padding only to non-scrolling chrome (headers, toolbars, dividers, footers).
   - Always apply `.macOSScrollGutter(...)` (from `LocalOCRCore/UI/MacOSScrollGutter.swift`) on outer `ScrollView`s and `.macOSInnerTextScrollGutter(...)` on nested card/text `ScrollView`s so `.scrollContent` keeps safe breathing room while `.scrollIndicators` remain cleanly anchored at the edge.

2. **No `@State` in SwiftUI Views**
   - Swift Command Line Tools builds lack `libSwiftUIMacros.dylib`, which causes `@State` compilation/macro issues.
   - Store all mutable view state inside `@MainActor @Observable` state objects (`UIInteractionState`, `LiteInteractionState`, `HotKeyRecorderState`, `ParallaxHoverStore`, `AppSettings`, etc.) and bind via `@Bindable` or explicit `Binding(get:set:)`.

3. **Liquid Glass & Responsive Layout Safety**
   - Always clamp deterministic `ProgressView(value:total:)` values to `0...1`.
   - Use `.fixedSize(horizontal: false, vertical: true)` for explanatory captions/diagnostics inside Settings and Onboarding cards so text never truncates prematurely.
   - Maintain adaptive compact/vertical stacking when popovers resize narrower (`width < 430pt` / `width < 330pt`).

4. **Full & Lite Screenshot OCR Parity**
   - Any UX improvement to screenshot OCR, sound feedback, status bar progress/spinner, floating HUD, custom shortcut recording, popover resizing, or scrollbar gutters MUST be applied consistently to both `LocalOCR` and `LocalOCRLite`, while keeping `LocalOCRLite` strictly zero-Python / zero-MLX / macOS 26 Intel lightweight.

5. **Layout & copy system (checked by `LocalOCR/scripts/ui_lint.py`, run by `build.sh` and the Python tests)**
   - Build settings pages from `LocalOCRCore/UI/DesignSystem.swift`: `SettingsCard`, `SettingsRow`, `HelpText`, `InfoButton` (ⓘ), `StatusLine`, `QuotaBar`, `TagLabel`, `.insetPanel()`, `GroupDivider`. Do not hand-roll cards, rows or bars.
   - Spacing/padding only 0 · 4 · 8 · 12 · 16 · 24 (`DS.Space`); corner radius only 6 · 10 · 14 (`DS.Radius`); a caption sits `DS.captionGap` (6) under the bar/control it explains.
   - System text styles only (`.title2` page · `.headline` card title · body row · `.caption` help · `.caption2` counts). No `.font(.system(size:))` for text; readable text ≥ 11 pt.
   - On screen: the setting's name, its value, and what changes the user's decision now (errors, warnings, over budget). Help under a row is one line, ≤ 40 Chinese characters, ≤ 560 pt wide. How it works, why, examples, defaults and technical details (model files, token, MLX/ANE, databases) go into `InfoButton` (≤ 6 lines) or the introduction.
   - No marketing words (一键 极速 毫秒级 零延迟 智能 超强 极致 无缝 突破), no ①–⑥ numbering, no internal file names or raw prompts on screen.
   - The baseline `LocalOCR/ui_lint_baseline.json` is empty: every page passes, and any new finding fails `build.sh`. A justified exception carries `// ui-lint: allow <reason>` on that line (`ui_lint.py --report-allowed` lists them). Banned words are checked in every Chinese string literal of every file (model descriptions, enum titles, errors, ⓘ text), not only in views.
   - `Tests/LocalOCRTests/DesignSystemLayoutTests.swift` lays the shared components out at 440 and 900 pt, light and dark, Chinese and English, and checks caption gaps, label/control overlap, help width and overflow through `LayoutProbe`; it also compares snapshots in `LocalOCR/Tests/Snapshots` (re-record on purpose with `UPDATE_SNAPSHOTS=1 swift test`). A change to a shared component must keep these passing; a new component gets probes and a fixture.
