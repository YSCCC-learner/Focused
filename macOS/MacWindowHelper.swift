#if os(macOS)
import SwiftUI
import AppKit

extension Notification.Name {
    static let focusedToggleFloatingBall = Notification.Name("FocusedToggleFloatingBall")
    static let focusedOpenSettings = Notification.Name("FocusedOpenSettings")
}

class FloatingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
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

            // 中间空白区作为显式拖动把手
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 24)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { _ in FocusedWindowDragHelper.shared.onChanged() }
                        .onEnded { _ in FocusedWindowDragHelper.shared.onEnded() }
                )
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
        win.contentView = NSHostingView(rootView: ContentView(window: win))
        win.makeKeyAndOrderFront(nil)

        self.window = win
        if let appIcon = NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = appIcon
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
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
