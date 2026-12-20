//
//  HistoryDropTargetView.swift
//  SixOne
//  置顶拖拽落点层：只在拖拽期间挂载，负责落点换算、实时预览回调与边缘自动滚动。
//

import AppKit

@MainActor
final class HistoryDropTargetView: NSView {
    private let sourceID: UUID
    private weak var tableView: NSTableView?
    private weak var scrollView: ListScrollView?
    private let visibleIDs: () -> [UUID]
    private let pinnedRowCount: () -> Int
    private let onPreviewMove: (HistoryDropTarget) -> Void
    private let onDrop: () -> Bool

    private var lastPointerInOverlay: NSPoint?
    private var isDropAllowed = false
    private var autoScrollVelocity: CGFloat = 0
    private var autoScrollTimer: Timer?

    private let autoScrollEdge: CGFloat = 32
    private let autoScrollTickInterval: TimeInterval = 1.0 / 60.0

    init(
        sourceID: UUID,
        tableView: NSTableView,
        scrollView: ListScrollView,
        visibleIDs: @escaping () -> [UUID],
        pinnedRowCount: @escaping () -> Int,
        onPreviewMove: @escaping (HistoryDropTarget) -> Void,
        onDrop: @escaping () -> Bool
    ) {
        self.sourceID = sourceID
        self.tableView = tableView
        self.scrollView = scrollView
        self.visibleIDs = visibleIDs
        self.pinnedRowCount = pinnedRowCount
        self.onPreviewMove = onPreviewMove
        self.onDrop = onDrop
        super.init(frame: scrollView.bounds)
        autoresizingMask = [.width, .height]
        registerForDraggedTypes(HistoryDragPasteboard.draggedTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    func tearDown() {
        stopAutoScroll()
        isDropAllowed = false
        lastPointerInOverlay = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { tearDown() }
    }

    // MARK: - 拖拽目标

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        update(with: sender) ? .move : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        update(with: sender) ? .move : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        isDropAllowed = false
        lastPointerInOverlay = nil
        stopAutoScroll()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let allowed = update(with: sender)
        stopAutoScroll()
        guard allowed else { return false }
        return onDrop()
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        stopAutoScroll()
    }

    private func update(with sender: NSDraggingInfo) -> Bool {
        guard HistoryDragSourceMatcher.matches(
                sourceID: sourceID,
                draggingSource: sender.draggingSource,
                pasteboard: sender.draggingPasteboard
              ),
              let tableView else {
            isDropAllowed = false
            lastPointerInOverlay = nil
            stopAutoScroll()
            return false
        }
        let pointerInOverlay = convert(sender.draggingLocation, from: nil)
        lastPointerInOverlay = pointerInOverlay
        let pointerInTable = tableView.convert(sender.draggingLocation, from: nil)
        isDropAllowed = handlePointer(pointerInTable: pointerInTable)
        updateAutoScroll(pointerInOverlay: pointerInOverlay)
        return isDropAllowed
    }

    /// 指针在置顶区内时按当前显示顺序换算落点并实时让位；返回是否可放置。
    private func handlePointer(pointerInTable: NSPoint) -> Bool {
        guard let tableView else { return false }
        let ids = visibleIDs()
        let pinned = pinnedRowCount()
        let insertion = insertionIndex(pointerY: pointerInTable.y, in: tableView)
        guard pinned > 0,
              insertion <= pinned,
              ids.prefix(pinned).contains(sourceID) else { return false }
        if let target = HistoryDropPolicy.target(
            visibleIDs: ids,
            pinnedRowCount: pinned,
            sourceID: sourceID,
            insertionIndex: insertion
        ) {
            onPreviewMove(target)
        }
        return true
    }

    /// 表格行高单调递增，按行中线二分定位插入槽位。
    private func insertionIndex(pointerY: CGFloat, in tableView: NSTableView) -> Int {
        let count = tableView.numberOfRows
        var low = 0
        var high = count
        while low < high {
            let mid = (low + high) / 2
            if pointerY < tableView.rect(ofRow: mid).midY {
                high = mid
            } else {
                low = mid + 1
            }
        }
        return low
    }

    // MARK: - 自动滚动

    private func updateAutoScroll(pointerInOverlay pointer: NSPoint) {
        let bounds = bounds
        guard bounds.contains(pointer) else {
            stopAutoScroll()
            return
        }
        let topOverlap = autoScrollEdge - pointer.y
        let bottomOverlap = pointer.y - (bounds.maxY - autoScrollEdge)
        if topOverlap > 0 {
            autoScrollVelocity = -speed(forOverlap: topOverlap)
            startAutoScrollIfNeeded()
        } else if bottomOverlap > 0 {
            autoScrollVelocity = speed(forOverlap: bottomOverlap)
            startAutoScrollIfNeeded()
        } else {
            stopAutoScroll()
        }
    }

    private func speed(forOverlap overlap: CGFloat) -> CGFloat {
        let clamped = min(overlap, 24)
        return 1.5 + clamped * 0.2
    }

    private func startAutoScrollIfNeeded() {
        guard autoScrollTimer == nil else { return }
        let timer = Timer(timeInterval: autoScrollTickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.autoScrollTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoScrollTimer = timer
    }

    private func stopAutoScroll() {
        autoScrollVelocity = 0
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    private func autoScrollTick() {
        guard let scrollView,
              let clip = scrollView.contentView as? ListClipView,
              let tableView else {
            stopAutoScroll()
            return
        }
        let visible = clip.bounds
        let documentHeight = max(tableView.frame.height, tableView.bounds.height)
        let maxY = max(0, documentHeight - visible.height)
        let targetY = min(max(0, visible.origin.y + autoScrollVelocity), maxY)
        guard abs(targetY - visible.origin.y) > 0.01 else {
            stopAutoScroll()
            return
        }
        let origin = NSPoint(x: visible.origin.x, y: targetY)
        clip.scrollSynchronously(to: origin)
        scrollView.reflectScrolledClipView(clip)
        guard let pointerInOverlay = lastPointerInOverlay else { return }
        isDropAllowed = handlePointer(
            pointerInTable: tableView.convert(pointerInOverlay, from: self)
        )
    }
}
