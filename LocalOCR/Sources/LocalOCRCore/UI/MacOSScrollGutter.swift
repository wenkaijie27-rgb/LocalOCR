import SwiftUI

public extension View {
    /// Applies Apple's macOS HIG separation between scrollable content and scroll indicators (`contentMargins(_:for:)`),
    /// keeping the `ScrollView` edge-to-edge so scrollbars never overlap content, controls, or Liquid Glass borders.
    func macOSScrollGutter(
        leading: CGFloat = 14,
        trailing: CGFloat = 16,
        top: CGFloat = 2,
        bottom: CGFloat = 4,
        indicatorTrailing: CGFloat = 3,
        indicatorVertical: CGFloat = 4
    ) -> some View {
        self
            .contentMargins(.leading, leading, for: .scrollContent)
            .contentMargins(.trailing, trailing, for: .scrollContent)
            .contentMargins(.top, top, for: .scrollContent)
            .contentMargins(.bottom, bottom, for: .scrollContent)
            .contentMargins(.trailing, indicatorTrailing, for: .scrollIndicators)
            .contentMargins(.vertical, indicatorVertical, for: .scrollIndicators)
    }

    /// Separates nested text/code `ScrollView` content from its inner macOS scrollbar.
    func macOSInnerTextScrollGutter(
        leading: CGFloat = 0,
        trailing: CGFloat = 12,
        top: CGFloat = 0,
        bottom: CGFloat = 0,
        indicatorTrailing: CGFloat = 2
    ) -> some View {
        self
            .contentMargins(.leading, leading, for: .scrollContent)
            .contentMargins(.trailing, trailing, for: .scrollContent)
            .contentMargins(.top, top, for: .scrollContent)
            .contentMargins(.bottom, bottom, for: .scrollContent)
            .contentMargins(.trailing, indicatorTrailing, for: .scrollIndicators)
    }
}
