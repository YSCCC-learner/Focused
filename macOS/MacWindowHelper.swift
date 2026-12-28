#if os(macOS)
import SwiftUI
import AppKit
import Combine

extension Notification.Name {
    static let focusedToggleFloatingBall = Notification.Name("FocusedToggleFloatingBall")
    static let focusedOpenSettings = Notification.Name("FocusedOpenSettings")
}

class FloatingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

class FocusStickyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class FocusStickyWindowController {
    static let shared = FocusStickyWindowController()

    private var window: FocusStickyWindow?
    private var cancellables = Set<AnyCancellable>()
    private var startMouse: NSPoint?
    private var startOrigin: NSPoint?

    private let originXKey = "Focused_StickyOriginX"
    private let originYKey = "Focused_StickyOriginY"
    private let cardWidth: CGFloat = 248

    private init() {}

    func startObserving() {
        let store = TodoStore.shared
        cancellables.removeAll()
        Publishers.CombineLatest3(store.$pinnedKeys, store.$lists, store.$completedKeys)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.syncWindow()
            }
            .store(in: &cancellables)
        syncWindow()
    }

    func syncWindow() {
        let items = TodoStore.shared.pinnedTodoItems
        guard !items.isEmpty else {
            window?.orderOut(nil)
            return
        }

        let targetHeight = CGFloat(34 + items.count * 38 + 10)
        let targetSize = NSSize(width: cardWidth, height: targetHeight)

        if let existing = window {
            let oldFrame = existing.frame
            var nextOrigin = NSPoint(x: oldFrame.origin.x, y: oldFrame.maxY - targetHeight)
            if let screen = existing.screen ?? NSScreen.main {
                let vf = screen.visibleFrame
                nextOrigin.x = min(max(nextOrigin.x, vf.minX + 6), vf.maxX - cardWidth - 6)
                nextOrigin.y = min(max(nextOrigin.y, vf.minY + 6), vf.maxY - targetHeight - 6)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            existing.setFrame(NSRect(origin: nextOrigin, size: targetSize), display: true, animate: false)
            CATransaction.commit()
            existing.orderFrontRegardless()
            return
        }

        let screenRect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        var initialOrigin = NSPoint(
            x: screenRect.maxX - cardWidth - 24,
            y: screenRect.maxY - 72 - 24 - 12 - targetHeight
        )
        if UserDefaults.standard.object(forKey: originXKey) != nil,
           UserDefaults.standard.object(forKey: originYKey) != nil {
            initialOrigin = NSPoint(
                x: UserDefaults.standard.double(forKey: originXKey),
                y: UserDefaults.standard.double(forKey: originYKey)
            )
            initialOrigin.x = min(max(initialOrigin.x, screenRect.minX + 6), screenRect.maxX - cardWidth - 6)
            initialOrigin.y = min(max(initialOrigin.y, screenRect.minY + 6), screenRect.maxY - targetHeight - 6)
        }

        let win = FocusStickyWindow(
            contentRect: NSRect(origin: initialOrigin, size: targetSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.isReleasedWhenClosed = false
        win.isMovable = false
        win.isMovableByWindowBackground = false
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let hosting = NSHostingView(rootView: FocusStickyBarView())
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = []
        }
        win.contentView = hosting
        win.orderFrontRegardless()
        self.window = win
    }

    func handleDragChanged() {
        guard let win = window else { return }
        let current = NSEvent.mouseLocation
        if startMouse == nil || startOrigin == nil {
            startMouse = current
            startOrigin = win.frame.origin
            return
        }
        let dx = current.x - startMouse!.x
        let dy = current.y - startMouse!.y
        var nextOrigin = NSPoint(x: startOrigin!.x + dx, y: startOrigin!.y + dy)
        if let screen = win.screen ?? NSScreen.main {
            let vf = screen.visibleFrame
            nextOrigin.x = min(max(nextOrigin.x, vf.minX + 6), vf.maxX - win.frame.width - 6)
            nextOrigin.y = min(max(nextOrigin.y, vf.minY + 6), vf.maxY - win.frame.height - 6)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        win.setFrameOrigin(nextOrigin)
        CATransaction.commit()
    }

    func handleDragEnded() {
        if let origin = window?.frame.origin {
            UserDefaults.standard.set(Double(origin.x), forKey: originXKey)
            UserDefaults.standard.set(Double(origin.y), forKey: originYKey)
        }
        startMouse = nil
        startOrigin = nil
    }
}

struct FocusStickyBarView: View {
    @ObservedObject var store = TodoStore.shared

    var body: some View {
        let items = store.pinnedTodoItems
        VStack(alignment: .leading, spacing: 0) {
            // 顶部极简拖拽条
            HStack(spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.orange)
                    Text("专注常驻")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                    Text("\(items.count)/3")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(.orange)
                    Spacer()
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in FocusStickyWindowController.shared.handleDragChanged() }
                        .onEnded { _ in FocusStickyWindowController.shared.handleDragEnded() }
                )

                Button(action: {
                    store.clearPinnedTodos()
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 18, height: 18)
                        .background(Color.primary.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("取消全部专注常驻")
            }
            .padding(.horizontal, 12)
            .frame(height: 34)

            Divider()
                .opacity(0.45)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, entry in
                    let entryKey = "\(entry.listTitle)||\(entry.text)"
                    let isCompleting = store.completingKeys.contains(entryKey)

                    HStack(spacing: 8) {
                        HStack(spacing: 8) {
                            ZStack {
                                CompletionBurstEffect(isBursting: isCompleting)
                                Image(systemName: isCompleting ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(isCompleting ? .green : .orange)
                                    .scaleEffect(isCompleting ? 1.3 : 1.0)
                                    .animation(.spring(response: 0.24, dampingFraction: 0.48), value: isCompleting)
                            }
                            .frame(width: 18, height: 18)

                            Text(entry.text)
                                .font(.system(size: 12, weight: .medium))
                                .strikethrough(isCompleting, color: .green)
                                .foregroundColor(isCompleting ? .secondary : .primary)
                                .lineLimit(1)

                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.completeWithCelebration(listTitle: entry.listTitle, item: entry.text)
                        }

                        if !isCompleting {
                            Button(action: {
                                store.togglePinTodo(listTitle: entry.listTitle, item: entry.text)
                            }) {
                                Image(systemName: "pin.slash")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary.opacity(0.75))
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help("移出专注常驻条")
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(isCompleting ? Color.green.opacity(0.14) : Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .frame(width: 248)
        .background(.ultraThinMaterial)
        .background(Color(NSColor.windowBackgroundColor).opacity(0.32))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color.orange.opacity(0.55), Color.white.opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }
}

final class FocusedWindowDragHelper {
    static let shared = FocusedWindowDragHelper()
    private var startMouse: NSPoint?
    private var startOrigin: NSPoint?

    func onChanged() {
        let win = NSApp.windows.first(where: { $0 is FloatingWindow }) ?? NSApp.windows.first
        guard let window = win else { return }
        let current = NSEvent.mouseLocation
        if startMouse == nil || startOrigin == nil {
            startMouse = current
            startOrigin = window.frame.origin
            window.isMovable = true
            return
        }
        let dx = current.x - startMouse!.x
        let dy = current.y - startMouse!.y
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.setFrameOrigin(NSPoint(x: startOrigin!.x + dx, y: startOrigin!.y + dy))
        CATransaction.commit()
    }

    func onEnded() {
        startMouse = nil
        startOrigin = nil
    }
}

struct VisualEffectView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

final class NativeWindowDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

struct WindowDragHandleView: NSViewRepresentable {
    func makeNSView(context: Context) -> NativeWindowDragNSView {
        let view = NativeWindowDragNSView()
        view.wantsLayer = false
        return view
    }

    func updateNSView(_ nsView: NativeWindowDragNSView, context: Context) {}
}

struct MacSubViewWindowBar: View {
    var body: some View {
        HStack(spacing: 8) {
            Button(action: {
                NotificationCenter.default.post(name: .focusedToggleFloatingBall, object: nil)
            }) {
                Circle()
                    .fill(Color(red: 0.18, green: 0.52, blue: 1.0))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                    )
            }
            .buttonStyle(.plain)

            Button(action: {
                NotificationCenter.default.post(name: .focusedOpenSettings, object: nil)
            }) {
                Circle()
                    .fill(Color(white: 0.58))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                    )
            }
            .buttonStyle(.plain)

            // 中间空白区使用原生 AppKit 拖拽视图（非激活窗口首次点击即可丝滑拖动）
            WindowDragHandleView()
                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 32)
        }
        .padding(.top, 10)
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    var window: FloatingWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screenRect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let ballSize: CGFloat = 72
        let origin = NSPoint(x: screenRect.maxX - ballSize - 24, y: screenRect.maxY - ballSize - 24)

        let win = FloatingWindow(
            contentRect: NSRect(origin: origin, size: NSSize(width: ballSize, height: ballSize)),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovable = true
        win.isMovableByWindowBackground = false
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.acceptsMouseMovedEvents = true
        win.standardWindowButton(.closeButton)?.isHidden = true
        win.standardWindowButton(.miniaturizeButton)?.isHidden = true
        win.standardWindowButton(.zoomButton)?.isHidden = true
        let alwaysOnTop = UserDefaults.standard.bool(forKey: "Focused_BallAlwaysOnTop")
        let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        win.level = alwaysOnTop ? .floating : desktopLevel
        win.collectionBehavior = alwaysOnTop
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let hosting = NSHostingView(rootView: ContentView(window: win))
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = []
        }
        win.contentView = hosting
        win.makeKeyAndOrderFront(nil)

        self.window = win
        if let appIcon = NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = appIcon
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        FocusStickyWindowController.shared.startObserving()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
#endif
