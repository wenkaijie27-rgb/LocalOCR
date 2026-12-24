import AppKit
import Observation
import SwiftUI

public enum PopoverStudioCoordinateSpace {
    public static let name = "PopoverStudioSpace"
}

public struct PopoverGridSpanKey: LayoutValueKey {
    public static let defaultValue = PopoverWidgetSpan(cols: 1, rows: 1)
}

public struct ControlCenterGridMetrics: Equatable, Sendable {
    public let columns: Int
    public let cellWidth: CGFloat
    public let rowHeight: CGFloat
    public let spacing: CGFloat
    public let totalWidth: CGFloat
    public let originX: CGFloat

    public init(
        availableWidth: CGFloat,
        columns: Int,
        rowHeight: CGFloat = 76,
        spacing: CGFloat = 10
    ) {
        let cols = max(1, columns)
        let usable = max(60, floor(availableWidth))
        let exactCellW = max(44, floor((usable - CGFloat(cols - 1) * spacing) / CGFloat(cols)))
        let totalW = CGFloat(cols) * exactCellW + CGFloat(cols - 1) * spacing
        self.columns = cols
        self.cellWidth = exactCellW
        self.rowHeight = rowHeight
        self.spacing = spacing
        self.totalWidth = totalW
        self.originX = max(0, floor((usable - totalW) / 2))
    }

    public func size(for span: PopoverWidgetSpan) -> CGSize {
        let wCols = min(columns, max(1, span.cols))
        let hRows = max(1, span.rows)
        return CGSize(
            width: CGFloat(wCols) * cellWidth + CGFloat(wCols - 1) * spacing,
            height: CGFloat(hRows) * rowHeight + CGFloat(hRows - 1) * spacing
        )
    }
}

/// Content-intrinsic wrapping horizontal flow layout so pill chips never truncate on wide screens.
public struct WrappingFlowLayout: Layout {
    public var horizontalSpacing: CGFloat
    public var verticalSpacing: CGFloat

    public init(horizontalSpacing: CGFloat = 8, verticalSpacing: CGFloat = 8) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = (proposal.width?.isFinite == true && (proposal.width ?? 0) > 40) ? proposal.width! : 560
        let (_, totalSize) = arrange(maxWidth: maxW, subviews: subviews)
        return totalSize
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (frames, _) = arrange(maxWidth: max(40, bounds.width), subviews: subviews)
        for (idx, subview) in subviews.enumerated() where idx < frames.count {
            let f = frames[idx]
            subview.place(
                at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY),
                proposal: ProposedViewSize(width: f.width, height: f.height)
            )
        }
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> (frames: [CGRect], bounds: CGSize) {
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxUsedW: CGFloat = 0

        for subview in subviews {
            let measured = subview.sizeThatFits(.unspecified)
            let w = min(maxWidth, measured.width)
            let h = measured.height
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: w, height: h))
            rowHeight = max(rowHeight, h)
            maxUsedW = max(maxUsedW, x + w)
            x += w + horizontalSpacing
        }

        let totalH = frames.isEmpty ? 0 : (y + rowHeight)
        return (frames, CGSize(width: max(maxUsedW, min(maxWidth, maxUsedW)), height: totalH))
    }
}

/// First-fit 2D occupancy grid layout delivering iOS Control Center-style fluid tiles.
public struct ControlCenterGridLayout: Layout {
    public var columns: Int
    public var rowHeight: CGFloat
    public var spacing: CGFloat

    public init(columns: Int = 4, rowHeight: CGFloat = 76, spacing: CGFloat = 10) {
        self.columns = max(1, columns)
        self.rowHeight = rowHeight
        self.spacing = spacing
    }

    public static func computePlacements(
        spans: [PopoverWidgetSpan],
        columns: Int,
        availableWidth: CGFloat,
        rowHeight: CGFloat,
        spacing: CGFloat
    ) -> (rects: [CGRect], totalHeight: CGFloat) {
        let metrics = ControlCenterGridMetrics(
            availableWidth: availableWidth,
            columns: columns,
            rowHeight: rowHeight,
            spacing: spacing
        )
        let colsCount = metrics.columns

        var occupied: [[Bool]] = []
        func ensureRows(_ needed: Int) {
            while occupied.count < needed {
                occupied.append([Bool](repeating: false, count: colsCount))
            }
        }
        func fits(row: Int, col: Int, w: Int, h: Int) -> Bool {
            guard col >= 0, col + w <= colsCount else { return false }
            ensureRows(row + h)
            for r in row..<(row + h) {
                for c in col..<(col + w) {
                    if occupied[r][c] { return false }
                }
            }
            return true
        }

        var rects: [CGRect] = []
        rects.reserveCapacity(spans.count)
        var maxY: CGFloat = 0

        for span in spans {
            let w = min(colsCount, max(1, span.cols))
            let h = max(1, span.rows)

            var placedRow = 0
            var placedCol = 0
            var found = false
            var r = 0
            while !found {
                for c in 0...(colsCount - w) {
                    if fits(row: r, col: c, w: w, h: h) {
                        placedRow = r
                        placedCol = c
                        found = true
                        break
                    }
                }
                if !found { r += 1 }
            }

            ensureRows(placedRow + h)
            for rr in placedRow..<(placedRow + h) {
                for cc in placedCol..<(placedCol + w) {
                    occupied[rr][cc] = true
                }
            }

            let tileSize = metrics.size(for: PopoverWidgetSpan(cols: w, rows: h))
            let x = metrics.originX + CGFloat(placedCol) * (metrics.cellWidth + metrics.spacing)
            let y = CGFloat(placedRow) * (metrics.rowHeight + metrics.spacing)
            let rect = CGRect(x: x, y: y, width: tileSize.width, height: tileSize.height)
            rects.append(rect)
            maxY = max(maxY, rect.maxY)
        }

        return (rects, maxY)
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width: CGFloat = if let w = proposal.width, w.isFinite, w > 20 { w } else { 360 }
        let spans = subviews.map { $0[PopoverGridSpanKey.self] }
        let (_, totalH) = Self.computePlacements(
            spans: spans,
            columns: columns,
            availableWidth: width,
            rowHeight: rowHeight,
            spacing: spacing
        )
        return CGSize(width: width, height: max(20, totalH))
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let spans = subviews.map { $0[PopoverGridSpanKey.self] }
        let (rects, _) = Self.computePlacements(
            spans: spans,
            columns: columns,
            availableWidth: bounds.width,
            rowHeight: rowHeight,
            spacing: spacing
        )
        for (idx, subview) in subviews.enumerated() where idx < rects.count {
            let r = rects[idx]
            subview.place(
                at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY),
                proposal: ProposedViewSize(width: r.width, height: r.height)
            )
        }
    }
}

/// Curved corner-arc resize grip hugging the bottom-right squircle edge, matching iOS Control Center.
public struct ControlCenterCornerArcShape: Shape {
    public var radius: CGFloat

    public init(radius: CGFloat = 11) {
        self.radius = radius
    }

    public func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(radius, min(rect.width, rect.height) * 0.72)
        let center = CGPoint(x: rect.maxX - r - 2.5, y: rect.maxY - r - 2.5)
        p.addArc(
            center: center,
            radius: r,
            startAngle: .degrees(82),
            endAngle: .degrees(8),
            clockwise: true
        )
        return p
    }
}

@MainActor
@Observable
public final class PopoverStudioState {
    public enum DragOrigin: Equatable, Sendable {
        case popover
        case library
    }

    public var liveWidgets: [PopoverWidgetID] = []
    public var liveSpans: [PopoverWidgetID: PopoverWidgetSpan] = [:]
    public var activeDragWidget: PopoverWidgetID? = nil
    public var activeResizeWidget: PopoverWidgetID? = nil
    public var dragOrigin: DragOrigin = .popover
    public var dragLocation: CGPoint = .zero
    public var isPointerInPopover: Bool = false
    public var isOutsideToRemove: Bool = false

    public var liveWidth: CGFloat = 380
    public var liveHeight: CGFloat = 490

    @ObservationIgnored public var dragStartWidth: CGFloat? = nil
    @ObservationIgnored public var dragStartHeight: CGFloat? = nil
    @ObservationIgnored public var slotFrames: [PopoverWidgetID: CGRect] = [:]
    @ObservationIgnored public var popoverFrame: CGRect = .zero
    @ObservationIgnored private var initialDragWidgets: [PopoverWidgetID] = []
    @ObservationIgnored private var lastMagneticIndex: Int? = nil
    @ObservationIgnored private var resizeStartSpan = PopoverWidgetSpan(cols: 1, rows: 1)
    @ObservationIgnored private var resizeCellMetrics: (cellW: CGFloat, rowH: CGFloat, spacing: CGFloat, maxCols: Int) = (80, 76, 10, 4)

    public init() {}

    public func syncFromSettings(
        widgets: [PopoverWidgetID],
        spans: [PopoverWidgetID: PopoverWidgetSpan]? = nil,
        width: Double,
        height: Double,
        defaultWidth: CGFloat = 380,
        defaultHeight: CGFloat = 490,
        force: Bool = false
    ) {
        guard force || (activeDragWidget == nil && activeResizeWidget == nil && dragStartWidth == nil && dragStartHeight == nil) else {
            return
        }
        if liveWidgets != widgets {
            liveWidgets = widgets
        }
        if let spans, liveSpans != spans {
            liveSpans = spans
        }
        let targetW = width > 100 ? CGFloat(width) : defaultWidth
        let targetH = height > 100 ? CGFloat(height) : defaultHeight
        if abs(liveWidth - targetW) > 0.5 {
            liveWidth = targetW
        }
        if abs(liveHeight - targetH) > 0.5 {
            liveHeight = targetH
        }
    }

    public func span(for widget: PopoverWidgetID, fallback: PopoverWidgetSpan) -> PopoverWidgetSpan {
        (liveSpans[widget] ?? fallback).clamped(minSpan: widget.minSpan, maxSpan: widget.maxSpan)
    }

    public func setSlotFrame(_ rect: CGRect, for widget: PopoverWidgetID) {
        slotFrames[widget] = rect
    }

    // MARK: - 2D Control Center Corner-Arc Tile Resize

    public func beginTileResize(
        widget: PopoverWidgetID,
        initialSpan: PopoverWidgetSpan,
        cellWidth: CGFloat,
        rowHeight: CGFloat,
        spacing: CGFloat,
        gridColumns: Int
    ) {
        guard activeResizeWidget == nil else { return }
        activeResizeWidget = widget
        let visibleCols = min(max(1, gridColumns), initialSpan.cols)
        resizeStartSpan = PopoverWidgetSpan(cols: visibleCols, rows: initialSpan.rows)
        resizeCellMetrics = (max(28, cellWidth), max(32, rowHeight), spacing, max(1, gridColumns))
        if liveSpans[widget] == nil {
            liveSpans[widget] = initialSpan
        }
    }

    public func updateTileResize(translation: CGSize) {
        guard let widget = activeResizeWidget else { return }
        let stepX = resizeCellMetrics.cellW + resizeCellMetrics.spacing
        let stepY = resizeCellMetrics.rowH + resizeCellMetrics.spacing
        let deltaCols = Int((translation.width / max(24, stepX)).rounded())
        let deltaRows = Int((translation.height / max(24, stepY)).rounded())

        let raw = PopoverWidgetSpan(
            cols: resizeStartSpan.cols + deltaCols,
            rows: resizeStartSpan.rows + deltaRows
        )
        var finalSpan = raw.clamped(
            minSpan: widget.minSpan,
            maxSpan: widget.maxSpan,
            maxColumns: resizeCellMetrics.maxCols
        )
        if widget.snapsToFullWidthAtMaxCols && finalSpan.cols >= resizeCellMetrics.maxCols && widget.maxSpan.cols >= 6 {
            finalSpan.cols = 6
        }

        if liveSpans[widget] != finalSpan {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                liveSpans[widget] = finalSpan
            }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    @discardableResult
    public func endTileResize() -> (widget: PopoverWidgetID, span: PopoverWidgetSpan)? {
        guard let widget = activeResizeWidget else { return nil }
        let finalSpan = liveSpans[widget] ?? resizeStartSpan
        activeResizeWidget = nil
        return (widget, finalSpan)
    }

    // MARK: - 2D Magnetic Reorder / Library Drag-In / Drag-Out Removal

    public func beginDrag(
        widget: PopoverWidgetID,
        origin: DragOrigin,
        location: CGPoint,
        currentWidgets: [PopoverWidgetID]
    ) {
        guard activeResizeWidget == nil else { return }
        if activeDragWidget == nil {
            initialDragWidgets = currentWidgets
            liveWidgets = currentWidgets
            activeDragWidget = widget
            dragOrigin = origin
            isOutsideToRemove = false
            lastMagneticIndex = currentWidgets.firstIndex(of: widget)
        }
        updateDrag(location: location)
    }

    public func updateDrag(location: CGPoint) {
        dragLocation = location
        guard let dragged = activeDragWidget else { return }

        let insidePopover = popoverFrame.width > 20
            && popoverFrame.height > 20
            && popoverFrame.insetBy(dx: -18, dy: -18).contains(location)
        isPointerInPopover = insidePopover

        if insidePopover {
            isOutsideToRemove = false
            let targetIndex = computeMagneticInsertionIndex(excluding: dragged, at: location)
            var next = liveWidgets.filter { $0 != dragged }
            let clamped = min(next.count, max(0, targetIndex))
            next.insert(dragged, at: clamped)

            if next != liveWidgets {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                    liveWidgets = next
                }
                if lastMagneticIndex != clamped {
                    lastMagneticIndex = clamped
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
        } else {
            if dragOrigin == .library {
                isOutsideToRemove = false
                if liveWidgets.contains(dragged) {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                        liveWidgets.removeAll { $0 == dragged }
                    }
                    lastMagneticIndex = nil
                }
            } else {
                let removableBoundary = popoverFrame.insetBy(dx: -34, dy: -34)
                isOutsideToRemove = liveWidgets.count > 1 && !removableBoundary.contains(location)
            }
        }
    }

    @discardableResult
    public func endDrag() -> [PopoverWidgetID] {
        if let dragged = activeDragWidget,
           dragOrigin == .popover,
           isOutsideToRemove,
           liveWidgets.count > 1 {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                liveWidgets.removeAll { $0 == dragged }
            }
        }
        let committed = liveWidgets.isEmpty ? initialDragWidgets : liveWidgets
        liveWidgets = committed
        activeDragWidget = nil
        isPointerInPopover = false
        isOutsideToRemove = false
        initialDragWidgets = []
        lastMagneticIndex = nil
        return committed
    }

    public func cancelDrag() {
        if !initialDragWidgets.isEmpty {
            liveWidgets = initialDragWidgets
        }
        activeDragWidget = nil
        isPointerInPopover = false
        isOutsideToRemove = false
        initialDragWidgets = []
        lastMagneticIndex = nil
    }

    public func updateResize(
        translationWidth: CGFloat,
        translationHeight: CGFloat,
        minW: CGFloat,
        maxW: CGFloat,
        minH: CGFloat,
        maxH: CGFloat,
        adjustWidth: Bool,
        adjustHeight: Bool
    ) {
        if adjustWidth {
            if dragStartWidth == nil { dragStartWidth = liveWidth }
            let baseW = dragStartWidth ?? liveWidth
            liveWidth = min(maxW, max(minW, (baseW + translationWidth).rounded()))
        }
        if adjustHeight {
            if dragStartHeight == nil { dragStartHeight = liveHeight }
            let baseH = dragStartHeight ?? liveHeight
            liveHeight = min(maxH, max(minH, (baseH + translationHeight).rounded()))
        }
    }

    public func endResize() -> (width: Double, height: Double) {
        dragStartWidth = nil
        dragStartHeight = nil
        return (Double(liveWidth.rounded()), Double(liveHeight.rounded()))
    }

    private func computeMagneticInsertionIndex(excluding dragged: PopoverWidgetID, at location: CGPoint) -> Int {
        let others = liveWidgets.filter { $0 != dragged }
        guard !others.isEmpty else { return 0 }

        var positioned: [(otherIndex: Int, rect: CGRect)] = []
        positioned.reserveCapacity(others.count)
        for (idx, w) in others.enumerated() {
            if let rect = slotFrames[w], rect.width > 1, rect.height > 1 {
                positioned.append((idx, rect))
            }
        }
        guard !positioned.isEmpty else { return others.count }

        let sameRow = positioned.filter { location.y >= ($0.rect.minY - 6) && location.y <= ($0.rect.maxY + 6) }
        if sameRow.count > 1 {
            let sortedX = sameRow.sorted { $0.rect.minX < $1.rect.minX }
            for item in sortedX where location.x < item.rect.midX {
                return item.otherIndex
            }
            return (sortedX.last?.otherIndex ?? others.count - 1) + 1
        }

        let sortedY = positioned.sorted {
            if abs($0.rect.midY - $1.rect.midY) > 6 {
                return $0.rect.midY < $1.rect.midY
            }
            return $0.rect.minX < $1.rect.minX
        }
        for item in sortedY where location.y < item.rect.midY {
            return item.otherIndex
        }
        return others.count
    }
}

public struct PopoverWidgetEditWrapper<Content: View>: View {
    public let widget: PopoverWidgetID
    public let currentSpan: PopoverWidgetSpan
    public let gridColumns: Int
    public let cellWidth: CGFloat
    public let rowHeight: CGFloat
    public let gridSpacing: CGFloat
    public let isEditMode: Bool
    public let canRemove: Bool
    public let lang: AppLanguage
    public let studioState: PopoverStudioState?
    public let currentWidgetsProvider: () -> [PopoverWidgetID]
    public let onCommitSpan: (PopoverWidgetSpan) -> Void
    public let onRemove: () -> Void
    public let onCommitWidgets: ([PopoverWidgetID]) -> Void
    @ViewBuilder public let content: () -> Content

    public init(
        widget: PopoverWidgetID,
        currentSpan: PopoverWidgetSpan,
        gridColumns: Int = 4,
        cellWidth: CGFloat = 80,
        rowHeight: CGFloat = 68,
        gridSpacing: CGFloat = 9,
        isEditMode: Bool,
        canRemove: Bool,
        lang: AppLanguage,
        studioState: PopoverStudioState? = nil,
        currentWidgetsProvider: @escaping () -> [PopoverWidgetID] = { [] },
        onCommitSpan: @escaping (PopoverWidgetSpan) -> Void = { _ in },
        onRemove: @escaping () -> Void,
        onCommitWidgets: @escaping ([PopoverWidgetID]) -> Void = { _ in },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.widget = widget
        self.currentSpan = currentSpan
        self.gridColumns = gridColumns
        self.cellWidth = cellWidth
        self.rowHeight = rowHeight
        self.gridSpacing = gridSpacing
        self.isEditMode = isEditMode
        self.canRemove = canRemove
        self.lang = lang
        self.studioState = studioState
        self.currentWidgetsProvider = currentWidgetsProvider
        self.onCommitSpan = onCommitSpan
        self.onRemove = onRemove
        self.onCommitWidgets = onCommitWidgets
        self.content = content
    }

    private var isBeingDragged: Bool {
        studioState?.activeDragWidget == widget
    }

    private var isBeingResized: Bool {
        studioState?.activeResizeWidget == widget
    }

    private var showRemoveHint: Bool {
        isBeingDragged && (studioState?.isOutsideToRemove == true)
    }

    private var canResize: Bool {
        widget.minSpan != widget.maxSpan
    }

    public var body: some View {
        if !isEditMode {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack {
                if isBeingDragged {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(showRemoveHint ? Color.red.opacity(0.12) : Color.accentColor.opacity(0.14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    showRemoveHint ? Color.red.opacity(0.75) : Color.accentColor.opacity(0.8),
                                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])
                                )
                        }
                        .overlay {
                            VStack(spacing: 4) {
                                Image(systemName: showRemoveHint ? "trash" : "arrow.down.circle.dotted")
                                    .font(.caption)
                                Text(showRemoveHint
                                    ? L10n.t("松开移除", "Remove", lang)
                                    : L10n.t("落位", "Drop", lang))
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(showRemoveHint ? Color.red : Color.accentColor)
                        }
                } else {
                    content()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isBeingResized ? Color.accentColor.opacity(0.88) : Color.primary.opacity(0.20),
                                    style: StrokeStyle(lineWidth: isBeingResized ? 1.8 : 1.0, dash: isBeingResized ? [] : [4, 3])
                                )
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .center) {
                if isBeingResized {
                    Text(currentSpan.badgeText)
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.92), in: Capsule())
                        .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                if canRemove && !isBeingDragged {
                    Button(action: onRemove) {
                        ZStack {
                            Circle()
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.96))
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.26), lineWidth: 0.8)
                            Image(systemName: "minus")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(.primary)
                        }
                        .frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                    }
                    .buttonStyle(.plain)
                    .offset(x: -5, y: -5)
                    .help(L10n.t("从控制中心移除", "Remove tile", lang))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if canResize && !isBeingDragged {
                    ControlCenterCornerArcShape(radius: 11)
                        .stroke(
                            isBeingResized ? Color.accentColor : Color.primary.opacity(0.45),
                            style: StrokeStyle(lineWidth: 4.2, lineCap: .round)
                        )
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                        .offset(x: 3, y: 3)
                        .onHover { hovering in
                            if hovering { NSCursor.crosshair.push() } else { NSCursor.pop() }
                        }
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .named(PopoverStudioCoordinateSpace.name))
                                .onChanged { val in
                                    guard let studioState else { return }
                                    if studioState.activeResizeWidget == nil {
                                        studioState.beginTileResize(
                                            widget: widget,
                                            initialSpan: currentSpan,
                                            cellWidth: cellWidth,
                                            rowHeight: rowHeight,
                                            spacing: gridSpacing,
                                            gridColumns: gridColumns
                                        )
                                    }
                                    studioState.updateTileResize(translation: val.translation)
                                }
                                .onEnded { _ in
                                    guard let studioState,
                                          let (_, finalSpan) = studioState.endTileResize() else { return }
                                    onCommitSpan(finalSpan)
                                }
                        )
                        .help(L10n.t("拖拽角弧自由拉宽/拉高", "Drag corner arc to resize tile", lang))
                }
            }
            .background {
                GeometryReader { geo in
                    let frame = geo.frame(in: .named(PopoverStudioCoordinateSpace.name))
                    let _ = studioState?.setSlotFrame(frame, for: widget)
                    Color.clear
                }
            }
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .named(PopoverStudioCoordinateSpace.name))
                    .onChanged { val in
                        guard let studioState, studioState.activeResizeWidget == nil else { return }
                        if studioState.activeDragWidget == nil {
                            studioState.beginDrag(
                                widget: widget,
                                origin: .popover,
                                location: val.location,
                                currentWidgets: currentWidgetsProvider()
                            )
                        } else {
                            studioState.updateDrag(location: val.location)
                        }
                    }
                    .onEnded { _ in
                        guard let studioState, studioState.activeDragWidget != nil else { return }
                        let committed = studioState.endDrag()
                        onCommitWidgets(committed)
                    }
            )
        }
    }
}

public struct PopoverStudioFloatingDragCard: View {
    public let studioState: PopoverStudioState
    public let lang: AppLanguage

    public init(studioState: PopoverStudioState, lang: AppLanguage) {
        self.studioState = studioState
        self.lang = lang
    }

    public var body: some View {
        if let widget = studioState.activeDragWidget {
            HStack(spacing: 8) {
                Image(systemName: widget.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(studioState.isOutsideToRemove ? Color.red : Color.accentColor)
                Text(widget.localizedTitle(lang))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(badgeText)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(badgeColor.opacity(0.18), in: Capsule())
                    .foregroundStyle(badgeColor)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(badgeColor.opacity(0.75), lineWidth: 1.5)
            }
            .shadow(color: .black.opacity(0.32), radius: 12, y: 6)
            .position(x: studioState.dragLocation.x, y: studioState.dragLocation.y - 16)
            .allowsHitTesting(false)
            .zIndex(999)
        }
    }

    private var badgeColor: Color {
        if studioState.isOutsideToRemove { return .red }
        if studioState.isPointerInPopover { return .accentColor }
        return .secondary
    }

    private var badgeText: String {
        if studioState.isOutsideToRemove {
            return L10n.t("松开移除", "Drop to Remove", lang)
        }
        if studioState.isPointerInPopover {
            return L10n.t("磁吸落位", "Magnetic Snap", lang)
        }
        return L10n.t("拖入左侧弹窗", "Drag into Popover", lang)
    }
}

public struct ColorPickerPopoverWidget: View {
    public let span: PopoverWidgetSpan
    public let hotKeyLabel: String
    public let colorService: ScreenColorPickerService
    public let copyFormat: ColorCopyFormat
    public let parallaxStore: ParallaxHoverStore
    public let isEditMode: Bool
    public let lang: AppLanguage
    public let playSound: Bool
    public let onCycleFormat: () -> Void
    public let onPick: () -> Void

    public init(
        span: PopoverWidgetSpan,
        hotKeyLabel: String,
        colorService: ScreenColorPickerService,
        copyFormat: ColorCopyFormat = .hex,
        parallaxStore: ParallaxHoverStore,
        isEditMode: Bool = false,
        lang: AppLanguage,
        playSound: Bool,
        onCycleFormat: @escaping () -> Void = {},
        onPick: @escaping () -> Void
    ) {
        self.span = span
        self.hotKeyLabel = hotKeyLabel
        self.colorService = colorService
        self.copyFormat = copyFormat
        self.parallaxStore = parallaxStore
        self.isEditMode = isEditMode
        self.lang = lang
        self.playSound = playSound
        self.onCycleFormat = onCycleFormat
        self.onPick = onPick
    }

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        if span.rows >= 2 && span.cols >= 2 {
            // 2x2 or 3x2: Parallax surface + clickable header trigger + live format switch + swatch history
            AppleTVParallaxSurface(
                id: "tile-color-expanded",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: colorService.latestColor?.swiftUIColor ?? .accentColor,
                isEnabled: !isEditMode
            ) { parallax, _ in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button(action: onPick) {
                            HStack(spacing: 8) {
                                Image(systemName: "eyedropper.halffull")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(colorService.latestColor?.swiftUIColor ?? .accentColor)
                                    .offset(x: parallax.width * 0.6, y: parallax.height * 0.6)
                                Text(span.cols >= 3 ? t("屏幕取色器", "Color Picker") : t("取色", "Color"))
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 2)

                        Button(action: onCycleFormat) {
                            Text(copyFormat.shortBadge)
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                        .help(t("点击切换默认复制格式 (HEX/RGB/HSL/SwiftUI)", "Click to cycle copy format"))
                    }

                    if colorService.recentColors.isEmpty {
                        Button(action: onPick) {
                            Text(t("点击拾取像素，自动复制 \(copyFormat.shortBadge)", "Tap to pick pixel & copy \(copyFormat.shortBadge)"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack(spacing: 8) {
                            ForEach(colorService.recentColors.prefix(span.cols >= 3 ? 5 : 3)) { swatch in
                                Button {
                                    colorService.copy(swatch, format: copyFormat, playSound: playSound)
                                } label: {
                                    VStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(swatch.swiftUIColor)
                                            .frame(width: 22, height: 20)
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .strokeBorder(.white.opacity(0.45), lineWidth: 1)
                                            }
                                        Text(swatch.hexString.dropFirst())
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .help(swatch.formatted(as: copyFormat))
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .tileCardSurface()
            }
        } else if span.cols >= 3 && span.rows == 1 {
            // 3x1: Parallax surface with clickable pick area + live format toggle pill
            AppleTVParallaxSurface(
                id: "tile-color-wide",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: colorService.latestColor?.swiftUIColor ?? .accentColor,
                isEnabled: !isEditMode
            ) { parallax, _ in
                HStack(spacing: 8) {
                    Button(action: onPick) {
                        HStack(spacing: 8) {
                            Image(systemName: "eyedropper.halffull")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(colorService.latestColor?.swiftUIColor ?? .accentColor)
                                .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(t("屏幕取色器", "Color Picker"))
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                Text(colorService.latestColor?.formatted(as: copyFormat) ?? t("点击取色并复制", "Click to sample color"))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if let latest = colorService.latestColor {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(latest.swiftUIColor)
                            .frame(width: 16, height: 16)
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(.white.opacity(0.55), lineWidth: 1)
                            }
                    }

                    Button(action: onCycleFormat) {
                        Text(copyFormat.shortBadge)
                            .font(.caption2.monospaced().weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help(t("点击切换复制格式", "Click to switch format"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .tileCardSurface()
            }
        } else if span.cols == 1 {
            // 1x1 or 1x2: Authentic Control Center square icon button with Apple TV parallax
            AppleTVParallaxButton(
                id: "tile-color-compact",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: colorService.latestColor?.swiftUIColor ?? .accentColor,
                isEnabled: !isEditMode,
                action: onPick
            ) { parallax, _ in
                VStack(spacing: 4) {
                    Image(systemName: "eyedropper.halffull")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(colorService.latestColor?.swiftUIColor ?? .accentColor)
                        .frame(width: 24, height: 24)
                        .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                    Text(PopoverWidgetID.colorPicker.compactTileTitle(lang))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if span.rows >= 2 {
                        Text(colorService.latestColor?.hexString ?? hotKeyLabel)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    if let latest = colorService.latestColor {
                        Circle()
                            .fill(latest.swiftUIColor)
                            .frame(width: 9.5, height: 9.5)
                            .overlay { Circle().strokeBorder(.white.opacity(0.8), lineWidth: 0.9) }
                            .padding(8)
                    }
                }
                .tileCardSurface()
            }
            .help("\(t("屏幕取色器", "Color Picker")) (\(hotKeyLabel))")
        } else {
            // 2x1: Horizontal pill with Apple TV parallax
            AppleTVParallaxButton(
                id: "tile-color-pill",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: colorService.latestColor?.swiftUIColor ?? .accentColor,
                isEnabled: !isEditMode,
                action: onPick
            ) { parallax, _ in
                HStack(spacing: 8) {
                    Image(systemName: "eyedropper.halffull")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(colorService.latestColor?.swiftUIColor ?? .accentColor)
                        .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                    Text(t("取色", "Color"))
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let latest = colorService.latestColor {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(latest.swiftUIColor)
                            .frame(width: 15, height: 15)
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(.white.opacity(0.55), lineWidth: 0.9)
                            }
                    } else {
                        Text(hotKeyLabel)
                            .font(.caption2.monospaced().weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .tileCardSurface()
            }
            .help("\(t("屏幕取色器", "Color Picker")) (\(hotKeyLabel))")
        }
    }
}

public struct ScrollCapturePopoverWidget: View {
    public let span: PopoverWidgetSpan
    public let hotKeyLabel: String
    public let includeShadow: Bool
    public let autoOCREnabled: Bool
    public let supportsOCR: Bool
    public let parallaxStore: ParallaxHoverStore
    public let isEditMode: Bool
    public let lang: AppLanguage
    public let onToggleShadow: () -> Void
    public let onToggleAutoOCR: (() -> Void)?
    public let onStartScrollCapture: () -> Void

    public init(
        span: PopoverWidgetSpan,
        hotKeyLabel: String,
        includeShadow: Bool,
        autoOCREnabled: Bool = true,
        supportsOCR: Bool,
        parallaxStore: ParallaxHoverStore,
        isEditMode: Bool = false,
        lang: AppLanguage,
        onToggleShadow: @escaping () -> Void = {},
        onToggleAutoOCR: (() -> Void)? = nil,
        onStartScrollCapture: @escaping () -> Void
    ) {
        self.span = span
        self.hotKeyLabel = hotKeyLabel
        self.includeShadow = includeShadow
        self.autoOCREnabled = autoOCREnabled
        self.supportsOCR = supportsOCR
        self.parallaxStore = parallaxStore
        self.isEditMode = isEditMode
        self.lang = lang
        self.onToggleShadow = onToggleShadow
        self.onToggleAutoOCR = onToggleAutoOCR
        self.onStartScrollCapture = onStartScrollCapture
    }

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        if span.rows >= 2 && span.cols >= 2 {
            // 2x2 or 3x2: Parallax surface + clickable capture header + real clickable shadow & OCR switches
            AppleTVParallaxSurface(
                id: "tile-scroll-expanded",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode
            ) { parallax, _ in
                VStack(alignment: .leading, spacing: 8) {
                    Button(action: onStartScrollCapture) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: "rectangle.expand.vertical")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.tint)
                                    .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                                Text(span.cols >= 3 ? t("滚动长截屏", "Scrolling Screenshot") : t("长截屏", "Scroll"))
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(hotKeyLabel)
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                            }
                            Text(supportsOCR
                                ? t("框选后缓慢下滚：实时预览与裁切导出", "Drag & scroll: live printer preview & export")
                                : t("框选后缓慢下滚：裁切与多格式导出", "Drag & scroll: crop & multi-format export"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 2)

                    HStack(spacing: 4) {
                        Button(action: onToggleShadow) {
                            HStack(spacing: 4) {
                                Image(systemName: includeShadow ? "checkmark.circle.fill" : "circle")
                                Text(t("阴影", "Shadow"))
                            }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                includeShadow ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.08),
                                in: Capsule()
                            )
                            .foregroundStyle(includeShadow ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(t("长截屏是否加窗口阴影", "Window shadow on scrolling captures"))

                        if supportsOCR, let onToggleAutoOCR {
                            Button(action: onToggleAutoOCR) {
                                HStack(spacing: 4) {
                                    Image(systemName: autoOCREnabled ? "sparkles" : "circle")
                                    Text(span.cols >= 3 ? t("实时 OCR", "Live OCR") : "OCR")
                                }
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    autoOCREnabled ? Color.green.opacity(0.18) : Color.primary.opacity(0.08),
                                    in: Capsule()
                                )
                                .foregroundStyle(autoOCREnabled ? Color.green : Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(t("点击开关滚动时同步运行 OCR -> Markdown", "Toggle streaming OCR -> Markdown while scrolling"))
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .tileCardSurface()
            }
        } else if span.cols >= 3 && span.rows == 1 {
            // 3x1: Parallax surface with clickable capture area + live clickable shadow toggle
            AppleTVParallaxSurface(
                id: "tile-scroll-wide",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode
            ) { parallax, _ in
                HStack(spacing: 8) {
                    Button(action: onStartScrollCapture) {
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.expand.vertical")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.tint)
                                .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(t("滚动长截屏", "Scroll Capture"))
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                Text(supportsOCR ? t("边滚边拼 + 实时 MD", "Stitch & Live OCR") : t("滚动拼接 + 裁切导出", "Stitch & Crop"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(action: onToggleShadow) {
                        Text(includeShadow ? t("阴影 开", "Shadow On") : t("阴影 关", "Shadow Off"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(includeShadow ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08), in: Capsule())
                            .foregroundStyle(includeShadow ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(t("点击切换长截屏阴影", "Toggle scroll capture shadow"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .tileCardSurface()
            }
        } else if span.cols == 1 {
            // 1x1 or 1x2: Authentic Control Center square icon button with Apple TV parallax
            AppleTVParallaxButton(
                id: "tile-scroll-compact",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode,
                action: onStartScrollCapture
            ) { parallax, _ in
                VStack(spacing: 4) {
                    Image(systemName: "rectangle.expand.vertical")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 24, height: 24)
                        .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                    Text(PopoverWidgetID.scrollCapture.compactTileTitle(lang))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if span.rows >= 2 {
                        Text(hotKeyLabel)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tileCardSurface()
            }
            .help("\(t("滚动长截屏", "Scroll Capture")) (\(hotKeyLabel))")
        } else {
            // 2x1: Horizontal pill with Apple TV parallax
            AppleTVParallaxButton(
                id: "tile-scroll-pill",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: .accentColor,
                isEnabled: !isEditMode,
                action: onStartScrollCapture
            ) { parallax, _ in
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.expand.vertical")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.tint)
                        .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                    Text(t("长截屏", "Scroll"))
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(hotKeyLabel)
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .tileCardSurface()
            }
            .help("\(t("滚动长截屏", "Scroll Capture")) (\(hotKeyLabel))")
        }
    }
}

private extension View {
    func tileCardSurface() -> some View {
        self
            .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
            }
    }
}

public struct MeetingRecorderPopoverWidget: View {
    public let span: PopoverWidgetSpan
    public let recorder: MeetingRecorderService
    public let mode: MeetingRecordingMode
    public let hotKeyLabel: String
    public let parallaxStore: ParallaxHoverStore
    public let isEditMode: Bool
    public let lang: AppLanguage
    public let onToggleRecording: () -> Void
    public let onCycleMode: () -> Void
    public let onOpenWorkbench: () -> Void
    /// 「同时生成字幕」; nil hides it (Lite has no speech recognition).
    public let autoTranscribe: Binding<Bool>?
    /// 「区分说话人」 for those subtitles; nil hides it.
    public let speakerLabels: Binding<Bool>?

    public init(
        span: PopoverWidgetSpan,
        recorder: MeetingRecorderService,
        mode: MeetingRecordingMode,
        hotKeyLabel: String,
        parallaxStore: ParallaxHoverStore,
        isEditMode: Bool = false,
        lang: AppLanguage,
        onToggleRecording: @escaping () -> Void,
        onCycleMode: @escaping () -> Void,
        onOpenWorkbench: @escaping () -> Void,
        autoTranscribe: Binding<Bool>? = nil,
        speakerLabels: Binding<Bool>? = nil
    ) {
        self.autoTranscribe = autoTranscribe
        self.speakerLabels = speakerLabels
        self.span = span
        self.recorder = recorder
        self.mode = mode
        self.hotKeyLabel = hotKeyLabel
        self.parallaxStore = parallaxStore
        self.isEditMode = isEditMode
        self.lang = lang
        self.onToggleRecording = onToggleRecording
        self.onCycleMode = onCycleMode
        self.onOpenWorkbench = onOpenWorkbench
    }

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }
    private var isRec: Bool { recorder.state.isRecording }

    @ViewBuilder
    private var subtitleMenu: some View {
        if let autoTranscribe {
            Toggle(t("同时生成字幕", "Make subtitles"), isOn: autoTranscribe)
            if let speakerLabels {
                Toggle(t("字幕区分说话人", "Label speakers in subtitles"), isOn: speakerLabels)
                    .disabled(!autoTranscribe.wrappedValue)
            }
        }
        Button(t("打开会议录制页", "Open Meeting Recorder"), action: onOpenWorkbench)
    }

    /// Recording mode, subtitles and the way to the recorder page; icons only where the words do not fit.
    private func controls(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button(action: onCycleMode) {
                Group {
                    if compact {
                        Image(systemName: mode == .audioOnly ? "waveform" : "video")
                    } else {
                        Text(mode.localizedShortLabel(lang))
                    }
                }
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.16), in: Capsule())
                .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(recorder.state.isBusy)
            .help(mode.localizedTitle(lang))
            .accessibilityLabel(t("录制模式", "Recording Mode"))
            .accessibilityValue(mode.localizedTitle(lang))

            if let autoTranscribe {
                Button {
                    autoTranscribe.wrappedValue.toggle()
                } label: {
                    let symbol = autoTranscribe.wrappedValue ? "captions.bubble.fill" : "captions.bubble"
                    Group {
                        if compact { Image(systemName: symbol) } else { Label(t("字幕", "Subs"), systemImage: symbol) }
                    }
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((autoTranscribe.wrappedValue ? Color.accentColor : Color.primary).opacity(autoTranscribe.wrappedValue ? 0.16 : 0.08), in: Capsule())
                    .foregroundStyle(autoTranscribe.wrappedValue ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(autoTranscribe.wrappedValue
                    ? t("同时生成字幕：开。录完自动转成字幕，点一下关闭", "Subtitles on: made when recording stops. Click to turn off")
                    : t("同时生成字幕：关。只录音，点一下打开", "Subtitles off: recording only. Click to turn on"))
                .accessibilityLabel(t("同时生成字幕", "Make subtitles"))
                .accessibilityValue(autoTranscribe.wrappedValue ? t("开", "On") : t("关", "Off"))
            }

            Button(action: onOpenWorkbench) {
                Group {
                    if compact { Image(systemName: "macwindow") } else { Text(t("工作台", "Studio")) }
                }
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(t("打开会议录制页", "Open Meeting Recorder"))
            .accessibilityLabel(t("打开会议录制页", "Open Meeting Recorder"))
        }
        .lineLimit(1)
    }

    public var body: some View {
        if span.rows >= 2 || span.cols >= 3 {
            AppleTVParallaxSurface(
                id: "tile-meeting-expanded",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: isRec ? .red : .accentColor,
                isEnabled: !isEditMode
            ) { parallax, _ in
                VStack(alignment: .leading, spacing: 8) {
                    Button(action: onToggleRecording) {
                        HStack(spacing: 8) {
                            Image(systemName: isRec ? "stop.circle.fill" : "waveform.badge.mic")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isRec ? .red : .accentColor)
                                .offset(x: parallax.width * 0.7, y: parallax.height * 0.7)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(isRec ? recorder.formattedElapsed : t("会议录制", "Meeting Recorder"))
                                    .font(isRec ? Font.callout.monospaced().weight(.semibold) : Font.callout.weight(.semibold))
                                    .lineLimit(1)
                                ViewThatFits(in: .horizontal) {
                                    Text(isRec ? t("点击停止并保存文件", "Click to stop & save") : "\(hotKeyLabel) · \(t("录系统声音和麦克风", "System audio + mic"))")
                                    Text(isRec ? t("点击停止", "Click to stop") : hotKeyLabel)
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if span.rows >= 2 { Spacer(minLength: 2) }

                    ViewThatFits(in: .horizontal) {
                        controls(compact: false)
                        controls(compact: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .tileCardSurface()
            }
        } else if span.cols == 1 {
            AppleTVParallaxButton(
                id: "tile-meeting-compact",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: isRec ? .red : .accentColor,
                isEnabled: !isEditMode,
                action: onToggleRecording
            ) { parallax, _ in
                VStack(spacing: 4) {
                    Image(systemName: isRec ? "stop.circle.fill" : "waveform.badge.mic")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isRec ? .red : .accentColor)
                        .frame(width: 24, height: 24)
                        .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                    Text(isRec ? recorder.formattedElapsed : PopoverWidgetID.meetingRecorder.compactTileTitle(lang))
                        .font(isRec ? Font.caption2.monospaced().weight(.semibold) : Font.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tileCardSurface()
            }
            .help(t("开始或停止会议录制（\(hotKeyLabel)）；右键有更多选项", "Start or stop meeting recording (\(hotKeyLabel)); right-click for options"))
            .contextMenu { subtitleMenu }
        } else {
            AppleTVParallaxButton(
                id: "tile-meeting-pill",
                store: parallaxStore,
                cornerRadius: 14,
                accentGlow: isRec ? .red : .accentColor,
                isEnabled: !isEditMode,
                action: onToggleRecording
            ) { parallax, _ in
                HStack(spacing: 8) {
                    Image(systemName: isRec ? "stop.circle.fill" : "waveform.badge.mic")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isRec ? .red : .accentColor)
                        .frame(width: 20, height: 20)
                        .offset(x: parallax.width * 0.85, y: parallax.height * 0.85)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isRec ? t("录制中", "Recording") : t("会议录制", "Meeting"))
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        ViewThatFits(in: .horizontal) {
                            if !isRec { Text("\(mode.localizedShortLabel(lang)) · \(hotKeyLabel)") }
                            Text(isRec ? recorder.formattedElapsed : mode.localizedShortLabel(lang))
                        }
                        .font(isRec ? Font.caption2.monospaced() : Font.caption2)
                        .foregroundStyle(isRec ? Color.red : Color.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .tileCardSurface()
            }
            .help(t("开始或停止会议录制（\(hotKeyLabel)）；右键有更多选项", "Start or stop meeting recording (\(hotKeyLabel)); right-click for options"))
            .contextMenu { subtitleMenu }
        }
    }
}

/// Interactive container wrapping the live same-source Popover inside Settings with 1:1 cursor-tracked resizing.
public struct WYSIWYGResizablePopoverStage<Content: View>: View {
    public let studioState: PopoverStudioState
    public let minWidth: CGFloat
    public let maxWidth: CGFloat
    public let minHeight: CGFloat
    public let maxHeight: CGFloat
    public let availableWidth: CGFloat?
    public let availableHeight: CGFloat?
    public let lang: AppLanguage
    public let onCommitResize: (Double, Double) -> Void
    @ViewBuilder public let content: () -> Content

    public init(
        studioState: PopoverStudioState,
        minWidth: CGFloat = 280,
        maxWidth: CGFloat = 620,
        minHeight: CGFloat = 280,
        maxHeight: CGFloat = 560,
        availableWidth: CGFloat? = nil,
        availableHeight: CGFloat? = nil,
        lang: AppLanguage,
        onCommitResize: @escaping (Double, Double) -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.studioState = studioState
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        self.availableWidth = availableWidth
        self.availableHeight = availableHeight
        self.lang = lang
        self.onCommitResize = onCommitResize
        self.content = content
    }

    private var effectiveW: CGFloat {
        min(maxWidth, max(minWidth, studioState.liveWidth))
    }

    private var effectiveH: CGFloat {
        min(maxHeight, max(minHeight, studioState.liveHeight))
    }

    private var fitScale: CGFloat {
        var scale: CGFloat = 1.0
        if let availableWidth, availableWidth > 120 {
            let neededW = effectiveW + 28
            scale = min(scale, (availableWidth - 24) / neededW)
        }
        if let availableHeight, availableHeight > 200 {
            // Reserve room for top instruction caption (~30pt), padding (~28pt), and bottom resize handle bar (~36pt)
            let neededH = effectiveH
            scale = min(scale, (availableHeight - 96) / neededH)
        }
        return min(1.0, max(0.50, scale))
    }

    public var body: some View {
        let scale = fitScale
        let scaledW = (effectiveW + 18) * scale
        let scaledH = effectiveH * scale

        VStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                content()
                    .frame(width: effectiveW, height: effectiveH)
                    .background {
                        GeometryReader { geo in
                            let _ = studioState.popoverFrame = geo.frame(in: .named(PopoverStudioCoordinateSpace.name))
                            Color.clear
                        }
                    }
                    .overlay {
                        if studioState.isPointerInPopover && studioState.dragOrigin == .library {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                    }
                    .shadow(color: .black.opacity(0.28), radius: 14, y: 6)

                // Right-Edge 1:1 Width Drag Handle
                Capsule()
                    .fill(Color.accentColor.opacity(0.72))
                    .frame(width: 6, height: 68)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 0.8) }
                    .contentShape(Rectangle().inset(by: -10))
                    .onHover { hovering in
                        if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(PopoverStudioCoordinateSpace.name))
                            .onChanged { val in
                                studioState.updateResize(
                                    translationWidth: val.translation.width / scale,
                                    translationHeight: 0,
                                    minW: minWidth,
                                    maxW: maxWidth,
                                    minH: minHeight,
                                    maxH: maxHeight,
                                    adjustWidth: true,
                                    adjustHeight: false
                                )
                            }
                            .onEnded { _ in
                                let finalSize = studioState.endResize()
                                onCommitResize(finalSize.width, finalSize.height)
                            }
                    )
                    .help(L10n.t("左右拖拽实时调整弹窗宽度（自动切换 3–6 列）", "Drag horizontally to resize popover width (3-6 adaptive cols)", lang))
            }
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: scaledW, height: scaledH, alignment: .topLeading)

            HStack(spacing: 12) {
                // Bottom-Edge 1:1 Height Drag Handle
                Capsule()
                    .fill(Color.accentColor.opacity(0.72))
                    .frame(width: 72, height: 6)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 0.8) }
                    .contentShape(Rectangle().inset(by: -8))
                    .onHover { hovering in
                        if hovering { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(PopoverStudioCoordinateSpace.name))
                            .onChanged { val in
                                studioState.updateResize(
                                    translationWidth: 0,
                                    translationHeight: val.translation.height / scale,
                                    minW: minWidth,
                                    maxW: maxWidth,
                                    minH: minHeight,
                                    maxH: maxHeight,
                                    adjustWidth: false,
                                    adjustHeight: true
                                )
                            }
                            .onEnded { _ in
                                let finalSize = studioState.endResize()
                                onCommitResize(finalSize.width, finalSize.height)
                            }
                    )
                    .help(L10n.t("上下拖拽实时调整弹窗高度", "Drag vertically to resize popover height", lang))

                let cols = PopoverWidgetSpan.gridColumns(forContentWidth: effectiveW - 32)
                let scaleTag = scale < 0.99 ? " · \(Int((scale * 100).rounded()))%" : ""
                Text("\(Int(effectiveW))×\(Int(effectiveH)) · \(cols)col\(scaleTag)")
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.08), in: Capsule())

                // Corner 2-axis Handle
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(4)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .onHover { hovering in
                        if hovering { NSCursor.crosshair.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(PopoverStudioCoordinateSpace.name))
                            .onChanged { val in
                                studioState.updateResize(
                                    translationWidth: val.translation.width / scale,
                                    translationHeight: val.translation.height / scale,
                                    minW: minWidth,
                                    maxW: maxWidth,
                                    minH: minHeight,
                                    maxH: maxHeight,
                                    adjustWidth: true,
                                    adjustHeight: true
                                )
                            }
                            .onEnded { _ in
                                let finalSize = studioState.endResize()
                                onCommitResize(finalSize.width, finalSize.height)
                            }
                    )
                    .help(L10n.t("斜向拖拽同时调节宽高", "Drag diagonally to resize both width & height", lang))
            }
        }
    }
}
