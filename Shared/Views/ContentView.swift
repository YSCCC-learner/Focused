import SwiftUI
import Combine
#if os(macOS)
import AppKit
#endif

#if os(macOS)
final class FocusedViewModel: ObservableObject {
    @Published var activeTab: Int = 0
    @Published var isCollapsed: Bool = true
    @Published var showRoutineCountdown: Bool = false
    @Published var showExpenseView: Bool = false
    @Published var showSettings: Bool = false
    @Published var isPinned: Bool = UserDefaults.standard.bool(forKey: "Focused_BallAlwaysOnTop") {
        didSet {
            UserDefaults.standard.set(isPinned, forKey: "Focused_BallAlwaysOnTop")
            applyWindowLevel()
        }
    }

    func applyWindowLevel() {
        let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first
        let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        win?.level = isPinned ? .floating : desktopLevel
        win?.collectionBehavior = isPinned
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }

    @Published var autoCollapseEnabled: Bool = (UserDefaults.standard.object(forKey: "Focused_AutoCollapseEnabled") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(autoCollapseEnabled, forKey: "Focused_AutoCollapseEnabled")
            registerMainActivity()
        }
    }
    @Published var autoCollapseSeconds: Int = {
        let saved = UserDefaults.standard.integer(forKey: "Focused_AutoCollapseSeconds")
        return saved > 0 ? saved : 300
    }() {
        didSet {
            UserDefaults.standard.set(autoCollapseSeconds, forKey: "Focused_AutoCollapseSeconds")
            registerMainActivity()
        }
    }
    @Published var customCollapseMinutes: String = UserDefaults.standard.string(forKey: "Focused_CustomCollapseMinutes") ?? "3" {
        didSet {
            UserDefaults.standard.set(customCollapseMinutes, forKey: "Focused_CustomCollapseMinutes")
        }
    }
    @Published var radialHoverSeconds: Double = UserDefaults.standard.object(forKey: "Focused_RadialHoverSeconds") as? Double ?? 1.0 {
        didSet {
            UserDefaults.standard.set(radialHoverSeconds, forKey: "Focused_RadialHoverSeconds")
        }
    }

    // 悬浮球与半圆展开菜单状态
    @Published var isBallHovered: Bool = false
    @Published var isRadialExpanded: Bool = false
    @Published var isRadialCanvasActive: Bool = false
    @Published var radialHoverProgress: CGFloat = 0
    @Published var radialIsNearLeft: Bool = false
    @Published var showRadialAddInput: Bool = false
    @Published var radialNewItemText: String = ""
    @Published var radialAbsorbingText: String? = nil
    @Published var radialAbsorbingProgress: CGFloat = 0
    @Published var radialBallPulse: CGFloat = 1.0
    @Published var radialSplitResetting: Bool = false
    @Published var radialCheckingKeys: Set<String> = []
    @Published var isDraggingBall: Bool = false

    private var savedBallOrigin: NSPoint?
    private var expandedFrameSize: NSSize = NSSize(width: 340, height: 480)
    private var lastActivityTime: Date = Date()
    private var activityMonitor: Any?
    private var idleCheckTimer: AnyCancellable?
    private var swipeMonitor: Any?
    private var swipeAccumX: CGFloat = 0
    private var lastSwipeTime: Date = .distantPast
    private var lastRadialSubmitText: String = ""
    private var lastRadialSubmitTime: Date = .distantPast
    private var radialHoverTimer: Timer?
    private var radialReverseTimer: Timer?
    private var radialCollapseWork: DispatchWorkItem?
    private var radialHoverStart: Date?
    private var radialBallCenterOnScreen: NSPoint?
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private var didDragBall: Bool = false
    private var dragCooldownUntil: Date = .distantPast
    private var mainDragStartMouse: NSPoint?
    private var mainDragStartOrigin: NSPoint?
    private var cancellables = Set<AnyCancellable>()

    init() {
        setupSwipeMonitor()
        startIdleMonitoring()

        NotificationCenter.default.publisher(for: .focusedToggleFloatingBall)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.toggleFloatingBall()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .focusedOpenSettings)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self else { return }
                withAnimation(.easeInOut(duration: 0.16)) {
                    self.showRoutineCountdown = false
                    self.showExpenseView = false
                    self.showSettings.toggle()
                }
                self.registerMainActivity()
            }
            .store(in: &cancellables)
    }

    deinit {
        if let am = activityMonitor { NSEvent.removeMonitor(am) }
        if let sm = swipeMonitor { NSEvent.removeMonitor(sm) }
    }

    func registerMainActivity() {
        lastActivityTime = Date()
    }

    func applyCustomCollapseMinutes() {
        let cleaned = customCollapseMinutes.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mins = Double(cleaned), mins > 0 {
            autoCollapseEnabled = true
            autoCollapseSeconds = max(10, Int((mins * 60).rounded()))
        }
    }

    func autoCollapseDescription() -> String {
        if !autoCollapseEnabled { return "已关闭自动收起" }
        if autoCollapseSeconds < 60 { return "无操作 \(autoCollapseSeconds) 秒后自动变成小球" }
        if autoCollapseSeconds % 60 == 0 {
            return "无操作 \(autoCollapseSeconds / 60) 分钟后自动变成小球"
        }
        return "无操作 \(String(format: "%.1f", Double(autoCollapseSeconds) / 60.0)) 分钟后自动变成小球"
    }

    private func startIdleMonitoring() {
        guard idleCheckTimer == nil else { return }
        lastActivityTime = Date()
        idleCheckTimer = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.checkAutoCollapse()
            }
        activityMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            self?.lastActivityTime = Date()
            return event
        }
    }

    private func checkAutoCollapse() {
        guard !isCollapsed, autoCollapseEnabled, autoCollapseSeconds > 0 else { return }
        if Date().timeIntervalSince(lastActivityTime) >= Double(autoCollapseSeconds) {
            DispatchQueue.main.async {
                if !self.isCollapsed {
                    self.showSettings = false
                    self.toggleFloatingBall()
                }
            }
        }
    }

    private func setupSwipeMonitor() {
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self = self, event.window != nil, !self.isCollapsed, !self.showExpenseView, !self.showSettings else {
                return event
            }
            if !event.momentumPhase.isEmpty { return event }
            if event.phase == .began || event.phase == .ended || event.phase == .cancelled {
                self.swipeAccumX = 0
                if event.phase == .began { return event }
            }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            if abs(dx) > abs(dy) * 1.3 && abs(dx) > 1.0 {
                self.swipeAccumX += dx
                let now = Date()
                if now.timeIntervalSince(self.lastSwipeTime) > 0.4 {
                    if self.swipeAccumX < -35 && self.activeTab != 1 {
                        self.lastSwipeTime = now
                        self.swipeAccumX = 0
                        DispatchQueue.main.async {
                            withAnimation(.easeInOut(duration: 0.18)) { self.activeTab = 1 }
                        }
                    } else if self.swipeAccumX > 35 && self.activeTab != 0 {
                        self.lastSwipeTime = now
                        self.swipeAccumX = 0
                        DispatchQueue.main.async {
                            withAnimation(.easeInOut(duration: 0.18)) { self.activeTab = 0 }
                        }
                    }
                }
            }
            return event
        }
    }

    // MARK: - 悬浮球半圆菜单逻辑

    func completeRadialItem(listTitle: String, item: String) {
        let key = "\(listTitle)||\(item)"
        guard !radialCheckingKeys.contains(key) else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.55)) {
            _ = radialCheckingKeys.insert(key)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self = self else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                TodoStore.shared.completeAndArchiveItem(listTitle: listTitle, item: item)
                self.radialCheckingKeys.remove(key)
            }
        }
    }

    func submitRadialNewItem() {
        guard radialAbsorbingText == nil else { return }
        let trimmed = radialNewItemText.trimmingCharacters(in: .whitespacesAndNewlines)
        radialNewItemText = ""
        showRadialAddInput = false
        guard !trimmed.isEmpty, let list = TodoStore.shared.currentList ?? TodoStore.shared.lists.first else { return }

        let now = Date()
        if trimmed == lastRadialSubmitText && now.timeIntervalSince(lastRadialSubmitTime) < 0.6 {
            return
        }
        lastRadialSubmitText = trimmed
        lastRadialSubmitTime = now

        radialAbsorbingText = trimmed
        radialAbsorbingProgress = 0
        withAnimation(.easeIn(duration: 0.24)) {
            radialAbsorbingProgress = 1.0
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            guard let self = self else { return }
            self.radialAbsorbingText = nil
            self.radialAbsorbingProgress = 0

            withAnimation(.spring(response: 0.22, dampingFraction: 0.48)) {
                self.radialBallPulse = 1.15
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) {
                    self?.radialBallPulse = 1.0
                }
            }

            self.radialSplitResetting = true
            let todoStore = TodoStore.shared
            let existsInList = todoStore.lists
                .first(where: { $0.title == list.title })?
                .items
                .contains(where: { $0 == trimmed && !todoStore.completedKeys.contains("\(list.title)||\($0)") }) ?? false
            if !existsInList {
                todoStore.addTodoItem(to: list.title, text: trimmed)
            }
            DispatchQueue.main.async {
                self.radialSplitResetting = false
            }
        }
    }

    func handleBallHoverChange(_ hovering: Bool) {
        if isDraggingBall {
            isBallHovered = hovering
            return
        }
        isBallHovered = hovering
        if hovering {
            if Date() < dragCooldownUntil { return }
            cancelRadialCollapse()
            stopRadialReverseTimer()
            if !isRadialExpanded {
                startRadialForwardTimer()
            } else {
                radialHoverProgress = 1.0
            }
        } else {
            if isRadialExpanded {
                if !showRadialAddInput {
                    scheduleRadialCollapse()
                }
            } else {
                stopRadialForwardTimer()
                if radialHoverProgress > 0 {
                    startRadialReverseTimer(finishCollapse: false)
                }
            }
        }
    }

    private func startRadialForwardTimer() {
        guard radialHoverTimer == nil else { return }
        stopRadialReverseTimer()
        let duration = max(0.1, radialHoverSeconds)
        let currentP = Double(radialHoverProgress)
        let startTime = Date().addingTimeInterval(-currentP * duration)
        radialHoverStart = startTime
        let timer = Timer(timeInterval: 1.0 / 75.0, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            guard self.isCollapsed, self.isBallHovered, !self.isDraggingBall, let start = self.radialHoverStart else {
                t.invalidate()
                self.radialHoverTimer = nil
                return
            }
            let elapsed = Date().timeIntervalSince(start)
            let progress = min(1.0, CGFloat(elapsed / duration))
            self.radialHoverProgress = progress
            if progress >= 1.0 {
                t.invalidate()
                self.radialHoverTimer = nil
                self.radialHoverStart = nil
                self.radialHoverProgress = 1.0
                if !self.isRadialExpanded {
                    self.expandRadialMenu()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        radialHoverTimer = timer
    }

    private func stopRadialForwardTimer() {
        radialHoverTimer?.invalidate()
        radialHoverTimer = nil
        radialHoverStart = nil
    }

    private func startRadialReverseTimer(finishCollapse: Bool) {
        stopRadialForwardTimer()
        stopRadialReverseTimer()
        let startP = Double(radialHoverProgress)
        guard startP > 0 else {
            if finishCollapse { finalizeRadialCanvasCollapse() }
            return
        }
        let duration = max(0.18, 0.55 * startP)
        let startTime = Date()
        let timer = Timer(timeInterval: 1.0 / 75.0, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            let elapsed = Date().timeIntervalSince(startTime)
            let ratio = max(0.0, 1.0 - elapsed / duration)
            let nextP = CGFloat(startP * ratio)
            self.radialHoverProgress = nextP
            if nextP <= 0.001 {
                t.invalidate()
                self.radialReverseTimer = nil
                self.radialHoverProgress = 0
                if finishCollapse {
                    self.finalizeRadialCanvasCollapse()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        radialReverseTimer = timer
    }

    private func stopRadialReverseTimer() {
        radialReverseTimer?.invalidate()
        radialReverseTimer = nil
    }

    func cancelBallHoverCharge() {
        stopRadialForwardTimer()
        stopRadialReverseTimer()
        radialHoverProgress = 0
    }

    func scheduleRadialCollapse() {
        radialCollapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.collapseRadialMenu()
        }
        radialCollapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    func cancelRadialCollapse() {
        radialCollapseWork?.cancel()
        radialCollapseWork = nil
        stopRadialReverseTimer()
        if isRadialCanvasActive && radialHoverProgress < 1.0 {
            radialHoverProgress = 1.0
        }
    }

    func expandRadialMenu() {
        guard isCollapsed, !isRadialCanvasActive, !isDraggingBall else { return }
        let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first
        guard let window = win else { return }

        let oldFrame = window.frame
        let ballCenter = NSPoint(x: oldFrame.midX, y: oldFrame.midY)
        radialBallCenterOnScreen = ballCenter

        let screen = window.screen ?? NSScreen.main
        let nearLeft = screen.map { ballCenter.x < $0.frame.midX } ?? false
        radialIsNearLeft = nearLeft

        let canvasW: CGFloat = 340
        let canvasH: CGFloat = 310
        let anchorXInWin: CGFloat = nearLeft ? 54 : (canvasW - 54)
        let anchorYInWin: CGFloat = canvasH / 2
        let newOrigin = NSPoint(x: ballCenter.x - anchorXInWin, y: ballCenter.y - anchorYInWin)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        isRadialCanvasActive = true
        radialHoverProgress = 1.0
        window.hasShadow = false
        window.setFrame(NSRect(origin: newOrigin, size: NSSize(width: canvasW, height: canvasH)), display: true, animate: false)
        window.contentView?.layoutSubtreeIfNeeded()
        CATransaction.commit()

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isRadialCanvasActive else { return }
            self.objectWillChange.send()
            self.isRadialExpanded = true
        }
    }

    func collapseRadialMenu() {
        guard isRadialCanvasActive || isRadialExpanded else { return }
        radialCollapseWork?.cancel()
        radialCollapseWork = nil
        stopRadialForwardTimer()
        showRadialAddInput = false
        radialNewItemText = ""
        radialAbsorbingText = nil
        radialAbsorbingProgress = 0
        radialSplitResetting = false

        isRadialExpanded = false
        startRadialReverseTimer(finishCollapse: true)
    }

    private func finalizeRadialCanvasCollapse() {
        guard isCollapsed, !isRadialExpanded, isRadialCanvasActive else { return }
        let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first
        guard let window = win else { return }
        let ballSize = NSSize(width: 72, height: 72)
        let center = radialBallCenterOnScreen ?? NSPoint(x: window.frame.midX, y: window.frame.midY)
        let newOrigin = NSPoint(x: center.x - ballSize.width / 2, y: center.y - ballSize.height / 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        isRadialCanvasActive = false
        radialHoverProgress = 0
        window.setFrame(NSRect(origin: newOrigin, size: ballSize), display: true, animate: false)
        window.contentView?.layoutSubtreeIfNeeded()
        CATransaction.commit()
        radialBallCenterOnScreen = nil
    }

    func handleBallDragChanged() {
        let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first
        guard let window = win else { return }
        let currentMouse = NSEvent.mouseLocation

        if dragStartMouse == nil || dragStartOrigin == nil {
            isDraggingBall = true
            stopRadialForwardTimer()
            stopRadialReverseTimer()
            cancelRadialCollapse()
            radialHoverProgress = 0

            if isRadialCanvasActive || isRadialExpanded {
                isRadialExpanded = false
                isRadialCanvasActive = false
                showRadialAddInput = false
                radialNewItemText = ""
                if let center = radialBallCenterOnScreen {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    window.setFrame(NSRect(x: center.x - 36, y: center.y - 36, width: 72, height: 72), display: true, animate: false)
                    CATransaction.commit()
                    radialBallCenterOnScreen = nil
                }
            }

            dragStartMouse = currentMouse
            dragStartOrigin = window.frame.origin
            didDragBall = false
            return
        }

        let dx = currentMouse.x - dragStartMouse!.x
        let dy = currentMouse.y - dragStartMouse!.y
        if hypot(dx, dy) > 2 { didDragBall = true }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.setFrameOrigin(NSPoint(x: dragStartOrigin!.x + dx, y: dragStartOrigin!.y + dy))
        CATransaction.commit()
    }

    func handleBallDragEnded() {
        let wasDrag = didDragBall
        dragStartMouse = nil
        dragStartOrigin = nil
        didDragBall = false
        isDraggingBall = false
        stopRadialForwardTimer()
        stopRadialReverseTimer()
        radialHoverProgress = 0

        if wasDrag {
            if let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first {
                savedBallOrigin = win.frame.origin
            }
            dragCooldownUntil = Date().addingTimeInterval(0.45)
        } else {
            dragCooldownUntil = Date().addingTimeInterval(0.25)
            toggleFloatingBall()
        }
    }

    func handleMainWindowDragChanged() {
        let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first
        guard let window = win else { return }
        let currentMouse = NSEvent.mouseLocation
        if mainDragStartMouse == nil || mainDragStartOrigin == nil {
            mainDragStartMouse = currentMouse
            mainDragStartOrigin = window.frame.origin
            window.isMovable = true
            return
        }
        let dx = currentMouse.x - mainDragStartMouse!.x
        let dy = currentMouse.y - mainDragStartMouse!.y
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.setFrameOrigin(NSPoint(x: mainDragStartOrigin!.x + dx, y: mainDragStartOrigin!.y + dy))
        CATransaction.commit()
    }

    func handleMainWindowDragEnded() {
        mainDragStartMouse = nil
        mainDragStartOrigin = nil
    }

    func toggleFloatingBall() {
        let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first
        guard let window = win else { return }
        let current = window.frame

        if isCollapsed {
            cancelBallHoverCharge()
            cancelRadialCollapse()
            isRadialExpanded = false
            isRadialCanvasActive = false
            isBallHovered = false

            let ballSize = NSSize(width: 72, height: 72)
            let ballCenter: NSPoint
            if let center = radialBallCenterOnScreen {
                ballCenter = center
                savedBallOrigin = NSPoint(x: center.x - ballSize.width / 2, y: center.y - ballSize.height / 2)
                radialBallCenterOnScreen = nil
            } else {
                ballCenter = NSPoint(x: current.midX, y: current.midY)
                savedBallOrigin = NSPoint(x: current.midX - ballSize.width / 2, y: current.midY - ballSize.height / 2)
            }

            let newSize = expandedFrameSize
            var targetX = ballCenter.x - newSize.width / 2
            var targetY = ballCenter.y - newSize.height / 2
            if let screen = window.screen ?? NSScreen.main {
                let vf = screen.visibleFrame
                targetX = min(max(targetX, vf.minX + 8), vf.maxX - newSize.width - 8)
                targetY = min(max(targetY, vf.minY + 8), vf.maxY - newSize.height - 8)
            }
            let targetFrame = NSRect(origin: NSPoint(x: targetX, y: targetY), size: newSize)

            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.isMovable = true
            window.isMovableByWindowBackground = true
            lastActivityTime = Date()
            startIdleMonitoring()

            withAnimation(.easeOut(duration: 0.36)) {
                isCollapsed = false
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.38
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                ctx.allowsImplicitAnimation = true
                window.animator().setFrame(targetFrame, display: true)
            }, completionHandler: {
                window.invalidateShadow()
                window.isMovable = true
                window.isMovableByWindowBackground = true
                NSApp.activate(ignoringOtherApps: true)
                window.makeKey()
            })
        } else {
            if current.width > 120 && current.height > 120 {
                expandedFrameSize = current.size
            }
            showSettings = false
            showExpenseView = false
            showRoutineCountdown = false
            isBallHovered = false
            cancelBallHoverCharge()
            cancelRadialCollapse()
            isRadialExpanded = false
            isRadialCanvasActive = false

            let ballSize = NSSize(width: 72, height: 72)
            var targetOrigin: NSPoint
            if let saved = savedBallOrigin {
                targetOrigin = saved
            } else {
                targetOrigin = NSPoint(x: current.midX - ballSize.width / 2, y: current.midY - ballSize.height / 2)
            }
            if let screen = window.screen ?? NSScreen.main {
                let vf = screen.visibleFrame
                targetOrigin.x = min(max(targetOrigin.x, vf.minX), vf.maxX - ballSize.width)
                targetOrigin.y = min(max(targetOrigin.y, vf.minY), vf.maxY - ballSize.height)
            }
            let targetFrame = NSRect(origin: targetOrigin, size: ballSize)

            window.hasShadow = false
            window.isMovableByWindowBackground = false
            withAnimation(.easeInOut(duration: 0.28)) {
                isCollapsed = true
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.32
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                ctx.allowsImplicitAnimation = true
                window.animator().setFrame(targetFrame, display: true)
            }, completionHandler: {
                window.invalidateShadow()
            })
        }
    }
}

final class RadialPillHoverState: ObservableObject {
    @Published var isHovered: Bool = false
}

struct RadialHoverScaleModifier: ViewModifier {
    @StateObject private var hoverState = RadialPillHoverState()
    let scale: CGFloat
    let onHoverChange: ((Bool) -> Void)?

    init(scale: CGFloat = 1.12, onHoverChange: ((Bool) -> Void)? = nil) {
        self.scale = scale
        self.onHoverChange = onHoverChange
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(hoverState.isHovered ? scale : 1.0)
            .shadow(
                color: Color.black.opacity(hoverState.isHovered ? 0.26 : 0.16),
                radius: hoverState.isHovered ? 8 : 5,
                x: 0,
                y: hoverState.isHovered ? 3 : 2
            )
            .animation(.spring(response: 0.20, dampingFraction: 0.60), value: hoverState.isHovered)
            .onHover { hovering in
                hoverState.isHovered = hovering
                onHoverChange?(hovering)
            }
    }
}

struct RadialBubbleModifier: ViewModifier {
    let isExpanded: Bool
    let anchor: CGPoint
    let target: CGPoint
    let canvasSize: CGSize
    let delay: Double

    func body(content: Content) -> some View {
        let currentPos = isExpanded ? target : anchor
        content
            .scaleEffect(isExpanded ? 1.0 : 0.15)
            .opacity(isExpanded ? 1.0 : 0.0)
            .offset(
                x: currentPos.x - canvasSize.width / 2,
                y: currentPos.y - canvasSize.height / 2
            )
            .animation(
                isExpanded
                ? .spring(response: 0.42, dampingFraction: 0.66).delay(delay)
                : .easeIn(duration: 0.22),
                value: isExpanded
            )
    }
}
#endif

struct ContentView: View {
    #if os(macOS)
    @StateObject private var vm = FocusedViewModel()
    @ObservedObject private var todoStore = TodoStore.shared
    @ObservedObject private var cloudStore = ICloudJSONStore.shared
    weak var window: NSWindow?
    #endif

    var body: some View {
        #if os(macOS)
        macOSBody
        #else
        IOSRootView()
        #endif
    }

    #if os(macOS)
    private var macOSBody: some View {
        Group {
            if vm.isCollapsed {
                floatingBallView
            } else {
                ZStack(alignment: .topLeading) {
                    ZStack {
                        VisualEffectView()
                            .ignoresSafeArea()

                        VStack(spacing: 10) {
                            Color.clear.frame(height: 12)

                            HStack {
                                Text("Focused")
                                    .font(.system(size: 16, weight: .bold, design: .rounded))

                                WindowDragHandleView()
                                    .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 28)

                                Button(action: {
                                    cloudStore.refreshNow(showFeedback: true)
                                    AppleRemindersStore.shared.reloadFromCloud()
                                }) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 12))
                                        .rotationEffect(.degrees(cloudStore.isRefreshing ? 360 : 0))
                                        .animation(cloudStore.isRefreshing ? .linear(duration: 0.45) : .default, value: cloudStore.isRefreshing)
                                }
                                .buttonStyle(.plain)
                                .help("立即刷新云盘同步")

                                Button(action: {
                                    vm.isPinned.toggle()
                                }) {
                                    Image(systemName: vm.isPinned ? "pin.fill" : "pin.slash")
                                        .font(.system(size: 12))
                                        .foregroundColor(vm.isPinned ? .accentColor : .secondary)
                                }
                                .buttonStyle(.plain)
                                .help(vm.isPinned ? "当前：始终在 App 之上（点击切回桌面层）" : "当前：仅在桌面层显示（点击置顶）")
                            }
                            .padding(.top, 24)
                            .padding(.horizontal, 14)

                            if !cloudStore.syncStatusMessage.isEmpty {
                                Text(cloudStore.syncStatusMessage)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.blue)
                                    .padding(.horizontal, 14)
                            }

                            Picker("", selection: $vm.activeTab) {
                                Text("待办清单").tag(0)
                                Text("提醒").tag(1)
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal, 14)

                            if vm.activeTab == 0 {
                                TodoListView()
                            } else {
                                AppleRemindersView()
                                    .padding(.horizontal, 10)
                            }

                            // 底部页面指示条
                            HStack(spacing: 8) {
                                Capsule()
                                    .fill(vm.activeTab == 0 ? Color.blue : Color.primary.opacity(0.22))
                                    .frame(width: vm.activeTab == 0 ? 22 : 7, height: 5)
                                    .onTapGesture {
                                        withAnimation(.easeInOut(duration: 0.18)) { vm.activeTab = 0 }
                                    }
                                    .help("待办清单")

                                Capsule()
                                    .fill(vm.activeTab == 1 ? Color.blue : Color.primary.opacity(0.22))
                                    .frame(width: vm.activeTab == 1 ? 22 : 7, height: 5)
                                    .onTapGesture {
                                        withAnimation(.easeInOut(duration: 0.18)) { vm.activeTab = 1 }
                                    }
                                    .help("提醒")
                            }
                            .animation(.easeInOut(duration: 0.18), value: vm.activeTab)
                            .padding(.top, 2)
                            .padding(.bottom, 2)
                        }
                        .padding(.bottom, 8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(
                    Group {
                        if vm.showSettings {
                            settingsOverlayView
                        }
                    }
                )
                .overlay(
                    HStack(spacing: 6) {
                        Button(action: { vm.toggleFloatingBall() }) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 20, height: 20)
                                .background(Color.blue.opacity(0.88))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("切换为桌面悬浮球")

                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                vm.showSettings.toggle()
                            }
                            vm.registerMainActivity()
                        }) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 20, height: 20)
                                .background(vm.showSettings ? Color.blue : Color.gray.opacity(0.75))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("设置")
                    }
                    .padding(.top, 10)
                    .padding(.leading, 12),
                    alignment: .topLeading
                )
                .overlay(
                    Group {
                        if !vm.isCollapsed && vm.showExpenseView {
                            ExpenseView(showsMacWindowBar: true)
                        }
                    }
                )
                .overlay(
                    Group {
                        if !vm.isCollapsed && vm.showRoutineCountdown {
                            RoutineCountdownView(showsMacWindowBar: true)
                        }
                    }
                )
                .overlay(
                    Group {
                        if !vm.isCollapsed {
                            WindowDragHandleView()
                                .frame(height: 38)
                                .padding(.leading, 64)
                                .padding(.trailing, 134)
                        }
                    },
                    alignment: .top
                )
                .overlay(
                    Group {
                        if !vm.isCollapsed {
                            HStack(spacing: 8) {
                                Button(action: {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        vm.showRoutineCountdown.toggle()
                                        if vm.showRoutineCountdown {
                                            vm.showExpenseView = false
                                            vm.showSettings = false
                                        }
                                    }
                                }) {
                                    HStack(spacing: 4) {
                                        if !vm.showRoutineCountdown {
                                            Image(systemName: "timer")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        Text(vm.showRoutineCountdown ? "待办" : "倒计时")
                                            .font(.system(size: 11, weight: .semibold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundColor(vm.showRoutineCountdown ? .white : .primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(vm.showRoutineCountdown ? Color.blue : Color.primary.opacity(0.08))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button(action: {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        vm.showExpenseView.toggle()
                                        if vm.showExpenseView {
                                            vm.showSettings = false
                                            vm.showRoutineCountdown = false
                                        }
                                    }
                                }) {
                                    HStack(spacing: 4) {
                                        Image(systemName: vm.showExpenseView ? "checklist" : "yensign.circle")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(vm.showExpenseView ? "待办" : "支出")
                                            .font(.system(size: 11, weight: .semibold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.yellow)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 10)
                            .padding(.trailing, 12)
                        }
                    },
                    alignment: .topTrailing
                )
                .background(Color(NSColor.windowBackgroundColor).opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var settingsOverlayView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape.fill")
                        .foregroundColor(.blue)
                    Text("设置")
                        .font(.system(size: 16, weight: .bold))
                }
                Spacer()
                Button("完成") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        vm.showSettings = false
                    }
                    vm.registerMainActivity()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("悬浮球显示层级")
                            .font(.system(size: 13, weight: .semibold))
                        Picker("", selection: $vm.isPinned) {
                            Text("仅在桌面层").tag(false)
                            Text("在所有 App 之上").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        Text(vm.isPinned ? "悬浮球与窗口将始终浮在所有应用之上" : "悬浮球与窗口将贴在桌面层，不遮挡其他应用")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(8)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("悬浮球悬停展开时间")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text(String(format: "%.1f 秒", vm.radialHoverSeconds))
                                .font(.caption)
                                .foregroundColor(.blue)
                        }

                        HStack(spacing: 6) {
                            ForEach([(0.3, "0.3秒"), (0.5, "0.5秒"), (1.0, "1.0秒"), (2.0, "2.0秒")], id: \.0) { sec, label in
                                Button(action: {
                                    vm.radialHoverSeconds = sec
                                }) {
                                    Text(label)
                                        .font(.caption)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(
                                            abs(vm.radialHoverSeconds - sec) < 0.05
                                            ? Color.blue
                                            : Color.primary.opacity(0.08)
                                        )
                                        .foregroundColor(
                                            abs(vm.radialHoverSeconds - sec) < 0.05
                                            ? .white
                                            : .primary
                                        )
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Slider(value: $vm.radialHoverSeconds, in: 0.1...3.0, step: 0.1)
                            .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(8)

                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $vm.autoCollapseEnabled) {
                            Text("无操作自动收起为小球")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .toggleStyle(.switch)
                        .controlSize(.small)

                        Text(vm.autoCollapseDescription())
                            .font(.caption)
                            .foregroundColor(.blue)

                        HStack(spacing: 6) {
                            ForEach([(30, "30秒"), (60, "1分钟"), (300, "5分钟"), (600, "10分钟")], id: \.0) { sec, label in
                                Button(action: {
                                    vm.autoCollapseEnabled = true
                                    vm.autoCollapseSeconds = sec
                                }) {
                                    Text(label)
                                        .font(.caption)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(
                                            vm.autoCollapseEnabled && vm.autoCollapseSeconds == sec
                                            ? Color.blue
                                            : Color.primary.opacity(0.08)
                                        )
                                        .foregroundColor(
                                            vm.autoCollapseEnabled && vm.autoCollapseSeconds == sec
                                            ? .white
                                            : .primary
                                        )
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 6) {
                            Text("自定义")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            TextField("分钟", text: $vm.customCollapseMinutes)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 60)
                                .onSubmit { vm.applyCustomCollapseMinutes() }
                            Text("分钟")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("应用") {
                                vm.applyCustomCollapseMinutes()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(8)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: cloudStore.isUsingSharedFolder ? "icloud.fill" : "folder")
                                .foregroundColor(cloudStore.isUsingSharedFolder ? .blue : .secondary)
                            Text("iCloud 云盘免费同步")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            if cloudStore.isUsingSharedFolder {
                                Text("已连接")
                                    .font(.caption2)
                                    .foregroundColor(.green)
                            }
                        }

                        Text(cloudStore.storageDescription)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(2)

                        if !cloudStore.syncStatusMessage.isEmpty {
                            Text(cloudStore.syncStatusMessage)
                                .font(.caption2)
                                .foregroundColor(.blue)
                        }

                        HStack(spacing: 6) {
                            Button("选择 iCloud 文件夹") {
                                cloudStore.chooseSyncFolderOnMac()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            if cloudStore.isUsingSharedFolder {
                                Button("立即同步") {
                                    cloudStore.refreshNow(showFeedback: true)
                                    AppleRemindersStore.shared.reloadFromCloud()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("恢复本地") {
                                    cloudStore.resetToLocalDefault()
                                }
                                .buttonStyle(.plain)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(8)

                    HStack {
                        Spacer()
                        Button("彻底退出 Focused") {
                            NSApp.terminate(nil)
                        }
                        .font(.caption)
                        .foregroundColor(.red)
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 40)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }

    private var floatingBallView: some View {
        let allItems = todoStore.radialTodoItems()
        let maxShow = 6
        let displayItems = Array(allItems.prefix(maxShow))
        let hasMore = allItems.count > maxShow
        let totalNodes = displayItems.count + (hasMore ? 1 : 0) + 1

        let ballCore = ZStack {
            Circle()
                .fill(Color.white)
                .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 2)

            Circle()
                .stroke(vm.isDraggingBall ? Color.blue.opacity(0.65) : Color.black.opacity(0.15), lineWidth: vm.isDraggingBall ? 2.0 : 1.2)

            if vm.radialHoverProgress > 0 && !vm.isDraggingBall {
                Circle()
                    .trim(from: 0, to: vm.radialHoverProgress)
                    .stroke(Color.blue, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 56, height: 56)
                    .transaction { $0.animation = nil }
            }

            Image(systemName: "checklist")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.black)
        }
        .frame(width: 52, height: 52)
        .scaleEffect(vm.isDraggingBall ? 0.94 : 1.0)
        .opacity((vm.isDraggingBall || vm.isBallHovered || vm.isRadialCanvasActive || vm.radialHoverProgress > 0) ? 1.0 : 0.62)
        .frame(width: 72, height: 72)
        .contentShape(Rectangle())
        .onHover { hovering in
            vm.handleBallHoverChange(hovering)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in vm.handleBallDragChanged() }
                .onEnded { _ in vm.handleBallDragEnded() }
        )
        .help("停留 \(String(format: "%.1f", vm.radialHoverSeconds)) 秒半圆展开待办，轻点展开主页面，按住拖动")

        if !vm.isRadialCanvasActive {
            return AnyView(ballCore)
        }

        let canvasW: CGFloat = 340
        let canvasH: CGFloat = 310
        let canvasSize = CGSize(width: canvasW, height: canvasH)
        let anchorX: CGFloat = vm.radialIsNearLeft ? 54 : (canvasW - 54)
        let anchorY: CGFloat = canvasH / 2

        func nodePosition(index: Int, count: Int) -> CGPoint {
            guard count > 1 else {
                let dir: CGFloat = vm.radialIsNearLeft ? 1.0 : -1.0
                return CGPoint(x: anchorX + dir * 82, y: anchorY)
            }
            let maxSpanY: CGFloat = 248
            let preferredStepY: CGFloat = {
                switch count {
                case 2: return 50
                case 3: return 46
                case 4: return 44
                case 5: return 42
                default: return 38
                }
            }()
            let totalSpanY = min(maxSpanY, CGFloat(count - 1) * preferredStepY)
            let startY = anchorY - totalSpanY / 2
            let y = startY + (totalSpanY / CGFloat(count - 1)) * CGFloat(index)
            let normalizedY = totalSpanY > 0 ? ((y - anchorY) / (totalSpanY / 2)) : 0
            let baseRadiusX: CGFloat = count <= 2 ? 78 : (count <= 4 ? 86 : 92)
            let curveDrop: CGFloat = normalizedY * normalizedY * (count <= 2 ? 8 : 22)
            let dir: CGFloat = vm.radialIsNearLeft ? 1.0 : -1.0
            let x = anchorX + dir * (baseRadiusX - curveDrop)
            return CGPoint(x: x, y: y)
        }

        return AnyView(
            ZStack {
                if displayItems.isEmpty && !hasMore {
                    Text("暂无待办")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.95))
                        .cornerRadius(14)
                        .modifier(RadialHoverScaleModifier(scale: 1.08) { h in
                            h ? vm.cancelRadialCollapse() : vm.scheduleRadialCollapse()
                        })
                        .modifier(RadialBubbleModifier(
                            isExpanded: vm.isRadialExpanded,
                            anchor: CGPoint(x: anchorX, y: anchorY),
                            target: CGPoint(x: anchorX + (vm.radialIsNearLeft ? 82 : -82), y: anchorY - 26),
                            canvasSize: canvasSize,
                            delay: 0.02
                        ))
                }

                ForEach(Array(displayItems.enumerated()), id: \.offset) { idx, entry in
                    let dir: CGFloat = vm.radialIsNearLeft ? 1.0 : -1.0
                    let maxSpanY: CGFloat = 248
                    let preferredStepY: CGFloat = {
                        switch totalNodes {
                        case ...1: return 0
                        case 2: return 50
                        case 3: return 46
                        case 4: return 44
                        case 5: return 42
                        default: return 38
                        }
                    }()
                    let totalSpanY = totalNodes <= 1 ? 0 : min(maxSpanY, CGFloat(totalNodes - 1) * preferredStepY)
                    let edgeY = totalNodes <= 1 ? anchorY : (anchorY - totalSpanY / 2 + (totalSpanY / CGFloat(totalNodes - 1)) * CGFloat(idx))
                    let normalizedY = totalSpanY > 0 ? ((edgeY - anchorY) / (totalSpanY / 2)) : 0
                    let baseEdgeDist: CGFloat = totalNodes <= 2 ? 44 : 46
                    let edgeCurveOffset: CGFloat = (1.0 - normalizedY * normalizedY) * 6
                    let edgeX = anchorX + dir * (baseEdgeDist + edgeCurveOffset)
                    let slotW: CGFloat = 190
                    let centerPos = CGPoint(x: edgeX + dir * (slotW / 2), y: edgeY)
                    let itemKey = "\(entry.listTitle)||\(entry.text)"
                    let isChecking = vm.radialCheckingKeys.contains(itemKey)
                    let isPinned = todoStore.isPinnedTodo(listTitle: entry.listTitle, item: entry.text)

                    HStack(spacing: 0) {
                        if !vm.radialIsNearLeft { Spacer(minLength: 0) }
                        HStack(spacing: 6) {
                            Image(systemName: isChecking ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(isChecking ? .green : .blue)
                                .scaleEffect(isChecking ? 1.28 : 1.0)
                            Text(entry.text)
                                .font(.system(size: 12, weight: .medium))
                                .strikethrough(isChecking)
                                .foregroundColor(isChecking ? .secondary : .black)
                                .lineLimit(1)
                            if isPinned && !isChecking {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.orange)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.96))
                        .overlay(
                            Capsule().stroke(isChecking ? Color.green.opacity(0.45) : (isPinned ? Color.orange.opacity(0.45) : Color.black.opacity(0.10)), lineWidth: 1)
                        )
                        .clipShape(Capsule())
                        .scaleEffect(isChecking ? 0.94 : 1.0)
                        .opacity(isChecking ? 0.68 : 1.0)
                        .animation(.spring(response: 0.25, dampingFraction: 0.6), value: isChecking)
                        .modifier(RadialHoverScaleModifier(scale: 1.12) { h in
                            h ? vm.cancelRadialCollapse() : vm.scheduleRadialCollapse()
                        })
                        .onTapGesture {
                            vm.completeRadialItem(listTitle: entry.listTitle, item: entry.text)
                        }
                        .contextMenu {
                            Button(isPinned ? "从专注常驻条移出" : "钉到专注常驻条") {
                                todoStore.togglePinTodo(listTitle: entry.listTitle, item: entry.text)
                            }
                            Button("标记完成") {
                                vm.completeRadialItem(listTitle: entry.listTitle, item: entry.text)
                            }
                        }
                        if vm.radialIsNearLeft { Spacer(minLength: 0) }
                    }
                    .frame(width: slotW)
                    .modifier(RadialBubbleModifier(
                        isExpanded: vm.isRadialExpanded && !vm.radialSplitResetting,
                        anchor: CGPoint(x: anchorX, y: anchorY),
                        target: centerPos,
                        canvasSize: canvasSize,
                        delay: vm.radialSplitResetting ? 0 : Double(idx) * 0.04
                    ))
                }

                if hasMore {
                    let pos = nodePosition(index: displayItems.count, count: totalNodes)
                    HStack(spacing: 4) {
                        Text("全部 (\(allItems.count))")
                            .font(.system(size: 11, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.blue)
                    .clipShape(Capsule())
                    .modifier(RadialHoverScaleModifier(scale: 1.16) { h in
                        h ? vm.cancelRadialCollapse() : vm.scheduleRadialCollapse()
                    })
                    .offset(x: pos.x - canvasW / 2, y: pos.y - canvasH / 2)
                    .onTapGesture { vm.toggleFloatingBall() }
                }

                let addIndex = displayItems.count + (hasMore ? 1 : 0)
                let addDir: CGFloat = vm.radialIsNearLeft ? 1.0 : -1.0
                let addPos = nodePosition(index: addIndex, count: totalNodes)
                let addSlotW: CGFloat = 190
                let addEdgeDist: CGFloat = 48
                let addAlignedCenter = CGPoint(x: anchorX + addDir * (addEdgeDist + addSlotW / 2), y: addPos.y)
                if vm.showRadialAddInput {
                    HStack(spacing: 0) {
                        if !vm.radialIsNearLeft { Spacer(minLength: 0) }
                        HStack(spacing: 6) {
                            TextField("输入新待办...", text: $vm.radialNewItemText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.black)
                                .frame(width: 112)
                                .onSubmit { vm.submitRadialNewItem() }

                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    vm.showRadialAddInput = false
                                    vm.radialNewItemText = ""
                                }
                            }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.secondary)
                                    .frame(width: 18, height: 18)
                                    .background(Color.black.opacity(0.06))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)

                            Button(action: { vm.submitRadialNewItem() }) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 22, height: 22)
                                    .background(Color.blue)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.leading, 12)
                        .padding(.trailing, 5)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.97))
                        .overlay(Capsule().stroke(Color.blue.opacity(0.55), lineWidth: 1.2))
                        .clipShape(Capsule())
                        .shadow(color: Color.black.opacity(0.18), radius: 6, x: 0, y: 2)
                        .onHover { h in h ? vm.cancelRadialCollapse() : nil }
                        if vm.radialIsNearLeft { Spacer(minLength: 0) }
                    }
                    .frame(width: addSlotW)
                    .modifier(RadialBubbleModifier(
                        isExpanded: vm.isRadialExpanded,
                        anchor: CGPoint(x: anchorX, y: anchorY),
                        target: addAlignedCenter,
                        canvasSize: canvasSize,
                        delay: 0
                    ))
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text("新建")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(.blue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.96))
                    .overlay(Capsule().stroke(Color.blue.opacity(0.35), lineWidth: 1))
                    .clipShape(Capsule())
                    .modifier(RadialHoverScaleModifier(scale: 1.16) { h in
                        h ? vm.cancelRadialCollapse() : vm.scheduleRadialCollapse()
                    })
                    .onTapGesture {
                        vm.cancelRadialCollapse()
                        withAnimation(.easeInOut(duration: 0.15)) {
                            vm.showRadialAddInput = true
                        }
                        NSApp.activate(ignoringOtherApps: true)
                        if let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first {
                            win.makeKey()
                        }
                    }
                    .modifier(RadialBubbleModifier(
                        isExpanded: vm.isRadialExpanded && !vm.radialSplitResetting,
                        anchor: CGPoint(x: anchorX, y: anchorY),
                        target: addPos,
                        canvasSize: canvasSize,
                        delay: vm.radialSplitResetting ? 0 : Double(addIndex) * 0.04
                    ))
                }

                if let absorbing = vm.radialAbsorbingText {
                    let t = vm.radialAbsorbingProgress
                    let fx = addPos.x + (anchorX - addPos.x) * t
                    let fy = addPos.y + (anchorY - addPos.y) * t
                    Text(absorbing)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.blue.opacity(0.92))
                        .clipShape(Capsule())
                        .shadow(color: Color.blue.opacity(0.28), radius: 4, x: 0, y: 1)
                        .scaleEffect(1.0 - 0.65 * t)
                        .opacity(Double(1.0 - 0.35 * t))
                        .offset(x: fx - canvasW / 2, y: fy - canvasH / 2)
                        .allowsHitTesting(false)
                }

                ballCore
                    .scaleEffect(vm.radialBallPulse)
                    .offset(x: anchorX - canvasW / 2, y: anchorY - canvasH / 2)
                    .transaction { $0.animation = nil }
            }
            .frame(width: canvasW, height: canvasH)
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering {
                    vm.cancelRadialCollapse()
                } else {
                    vm.scheduleRadialCollapse()
                }
            }
        )
    }
    #endif
}
