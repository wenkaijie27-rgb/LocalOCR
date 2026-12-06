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
