import AppKit
import ApplicationServices

final class CanvasManager: NSObject {
    private struct WindowKey: Hashable {
        let pid: pid_t
        let raw: UInt
    }

    private final class TrackedWindow {
        let ax: AXUIElement
        let pid: pid_t
        var worldOrigin: CGPoint
        var worldSize: CGSize

        init(ax: AXUIElement, pid: pid_t, worldOrigin: CGPoint, worldSize: CGSize) {
            self.ax = ax
            self.pid = pid
            self.worldOrigin = worldOrigin
            self.worldSize = worldSize
        }
    }

    private enum DragState {
        case pan(start: CGPoint, camera: CGPoint)
        case window(key: WindowKey, start: CGPoint, worldOrigin: CGPoint)
    }

    private let systemWide = AXUIElementCreateSystemWide()
    private let overlay = GridOverlayController()
    private var statusItem: NSStatusItem?
    private var refreshTimer: Timer?
    private var monitors: [Any] = []
    private var windows: [WindowKey: TrackedWindow] = [:]
    private var dragState: DragState?
    private var spaceHeld = false

    private(set) var camera = CGPoint.zero
    private(set) var scale: CGFloat = 1.0
    private(set) var desktopFrame = NSScreen.screens.reduce(into: CGRect.null) { $0 = $0.union($1.frame) }

    func start() {
        buildStatusItem()
        guard requestAccessibilityIfNeeded() else { return }
        installOverlay()
        refreshWindows()
        installEventMonitors()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.refreshWindows()
        }
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "Canvas"
        let menu = NSMenu()
        menu.addItem(withTitle: "Retry Accessibility", action: #selector(retryAccessibility), keyEquivalent: "")
        menu.addItem(withTitle: "Reset View", action: #selector(resetViewFromMenu), keyEquivalent: "r")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit CanvasWM", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    private func requestAccessibilityIfNeeded() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        guard trusted else {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "CanvasWM needs Accessibility access"
            alert.informativeText = "Enable CanvasWM in System Settings > Privacy & Security > Accessibility, then use the menu bar item to retry."
            alert.runModal()
            return false
        }
        return true
    }

    private func installOverlay() {
        desktopFrame = NSScreen.screens.reduce(into: CGRect.null) { $0 = $0.union($1.frame) }
        overlay.install(for: self)
    }

    private func installEventMonitors() {
        let mask: NSEvent.EventTypeMask = [
            .keyDown, .keyUp, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .otherMouseDown, .otherMouseDragged, .otherMouseUp, .scrollWheel
        ]
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
        } as Any)
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            if event.keyCode == 49 { spaceHeld = true }
            if event.charactersIgnoringModifiers?.lowercased() == "r" { resetView() }
        case .keyUp:
            if event.keyCode == 49 { spaceHeld = false }
        case .leftMouseDown:
            beginPrimaryDrag(at: NSEvent.mouseLocation, modifiers: event.modifierFlags)
        case .leftMouseDragged:
            continueDrag(at: NSEvent.mouseLocation)
        case .leftMouseUp, .otherMouseUp:
            dragState = nil
        case .otherMouseDown:
            if event.buttonNumber == 2 {
                dragState = .pan(start: NSEvent.mouseLocation, camera: camera)
            }
        case .otherMouseDragged:
            if event.buttonNumber == 2 { continueDrag(at: NSEvent.mouseLocation) }
        case .scrollWheel:
            handleScroll(event)
        default:
            break
        }
    }

    private func beginPrimaryDrag(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if spaceHeld || modifiers.contains(.option) {
            dragState = .pan(start: point, camera: camera)
            return
        }

        guard let (key, window) = windowUnderCursor(at: point) else { return }
        dragState = .window(key: key, start: point, worldOrigin: window.worldOrigin)
    }

    private func continueDrag(at point: CGPoint) {
        guard let dragState else { return }
        switch dragState {
        case let .pan(start, cameraStart):
            let dx = point.x - start.x
            let dy = point.y - start.y
            camera = CGPoint(x: cameraStart.x - (dx / scale), y: cameraStart.y - (dy / scale))
            applyTransformToAllWindows()
        case let .window(key, start, origin):
            guard let window = windows[key] else { return }
            let dx = (point.x - start.x) / scale
            let dy = (point.y - start.y) / scale
            window.worldOrigin = CGPoint(x: origin.x + dx, y: origin.y + dy)
            applyTransform(window)
        }
        overlay.refresh()
    }

    private func handleScroll(_ event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let factor = exp(-event.scrollingDeltaY * 0.01)
            zoom(by: factor, around: NSEvent.mouseLocation)
            return
        }

        camera.x -= event.scrollingDeltaX / scale
        camera.y += event.scrollingDeltaY / scale
        applyTransformToAllWindows()
        overlay.refresh()
    }

    private func zoom(by factor: CGFloat, around point: CGPoint) {
        let worldAnchor = screenToWorld(point)
        scale = min(2.5, max(0.35, scale * factor))
        let center = CGPoint(x: desktopFrame.midX, y: desktopFrame.midY)
        camera = CGPoint(
            x: worldAnchor.x - ((point.x - center.x) / scale),
            y: worldAnchor.y - ((point.y - center.y) / scale)
        )
        applyTransformToAllWindows()
        overlay.refresh()
    }

    private func refreshWindows() {
        guard AXIsProcessTrusted() else { return }
        desktopFrame = NSScreen.screens.reduce(into: CGRect.null) { $0 = $0.union($1.frame) }
        var discovered = Set<WindowKey>()

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let appAX = AXUIElementCreateApplication(app.processIdentifier)
            guard let axWindows = appAX.arrayValue(for: kAXWindowsAttribute as String) as? [AXUIElement] else { continue }

            for axWindow in axWindows {
                if axWindow.boolValue(for: kAXMinimizedAttribute as String) == true { continue }
                guard let position = axWindow.cgPointValue(for: kAXPositionAttribute as String),
                      let size = axWindow.cgSizeValue(for: kAXSizeAttribute as String) else { continue }

                let screenRect = CGRect(origin: axToScreen(position), size: size)
                let key = makeKey(for: axWindow, pid: app.processIdentifier)
                discovered.insert(key)

                if let tracked = windows[key] {
                    if dragState == nil {
                        tracked.worldSize = CGSize(width: max(160, size.width / scale), height: max(120, size.height / scale))
                    }
                    continue
                }

                windows[key] = TrackedWindow(
                    ax: axWindow,
                    pid: app.processIdentifier,
                    worldOrigin: screenToWorld(screenRect.origin),
                    worldSize: CGSize(width: max(160, screenRect.width / scale), height: max(120, screenRect.height / scale))
                )
            }
        }

        windows.keys.filter { !discovered.contains($0) }.forEach { windows.removeValue(forKey: $0) }
        applyTransformToAllWindows()
        overlay.refresh()
    }

    private func applyTransformToAllWindows() {
        for window in windows.values { applyTransform(window) }
    }

    private func applyTransform(_ window: TrackedWindow) {
        let origin = screenToAX(worldToScreen(window.worldOrigin))
        let size = CGSize(width: max(120, window.worldSize.width * scale), height: max(80, window.worldSize.height * scale))
        _ = window.ax.set(point: origin, for: kAXPositionAttribute as String)
        _ = window.ax.set(size: size, for: kAXSizeAttribute as String)
    }

    private func windowUnderCursor(at point: CGPoint) -> (WindowKey, TrackedWindow)? {
        var element: AXUIElement?
        let axPoint = screenToAX(point)
        let result = AXUIElementCopyElementAtPosition(systemWide, Int(axPoint.x), Int(axPoint.y), &element)
        guard result == .success, let hit = element, let axWindow = hit.firstAncestorWindow() else { return nil }
        let pid = axWindow.pid() ?? 0
        let key = makeKey(for: axWindow, pid: pid)

        if let tracked = windows[key] {
            return (key, tracked)
        }

        guard let position = axWindow.cgPointValue(for: kAXPositionAttribute as String),
              let size = axWindow.cgSizeValue(for: kAXSizeAttribute as String) else { return nil }

        let tracked = TrackedWindow(
            ax: axWindow,
            pid: pid,
            worldOrigin: screenToWorld(axToScreen(position)),
            worldSize: CGSize(width: max(160, size.width / scale), height: max(120, size.height / scale))
        )
        windows[key] = tracked
        return (key, tracked)
    }

    func screenToWorld(_ point: CGPoint) -> CGPoint {
        let center = CGPoint(x: desktopFrame.midX, y: desktopFrame.midY)
        return CGPoint(
            x: camera.x + ((point.x - center.x) / scale),
            y: camera.y + ((point.y - center.y) / scale)
        )
    }

    func worldToScreen(_ point: CGPoint) -> CGPoint {
        let center = CGPoint(x: desktopFrame.midX, y: desktopFrame.midY)
        return CGPoint(
            x: center.x + ((point.x - camera.x) * scale),
            y: center.y + ((point.y - camera.y) * scale)
        )
    }

    private func axToScreen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: desktopFrame.maxY - point.y)
    }

    private func screenToAX(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: desktopFrame.maxY - point.y)
    }

    private func makeKey(for window: AXUIElement, pid: pid_t) -> WindowKey {
        WindowKey(pid: pid, raw: UInt(bitPattern: Unmanaged.passUnretained(window).toOpaque()))
    }

    @objc private func retryAccessibility() {
        if requestAccessibilityIfNeeded() {
            installOverlay()
            refreshWindows()
            if monitors.isEmpty { installEventMonitors() }
            if refreshTimer == nil {
                refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                    self?.refreshWindows()
                }
            }
        }
    }

    @objc private func resetViewFromMenu() {
        resetView()
    }

    private func resetView() {
        camera = .zero
        scale = 1.0
        applyTransformToAllWindows()
        overlay.refresh()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
