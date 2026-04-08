import AppKit
import ApplicationServices

extension AXUIElement {
    func arrayValue(for attribute: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value as AnyObject?
    }

    func boolValue(for attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value as? Bool
    }

    func cgPointValue(for attribute: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success,
              let axValue = value, CFGetTypeID(axValue) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        AXValueGetValue(axValue as! AXValue, .cgPoint, &point)
        return point
    }

    func cgSizeValue(for attribute: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success,
              let axValue = value, CFGetTypeID(axValue) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        AXValueGetValue(axValue as! AXValue, .cgSize, &size)
        return size
    }

    @discardableResult
    func set(point: CGPoint, for attribute: String) -> Bool {
        var mutablePoint = point
        guard let value = AXValueCreate(.cgPoint, &mutablePoint) else { return false }
        return AXUIElementSetAttributeValue(self, attribute as CFString, value) == .success
    }

    @discardableResult
    func set(size: CGSize, for attribute: String) -> Bool {
        var mutableSize = size
        guard let value = AXValueCreate(.cgSize, &mutableSize) else { return false }
        return AXUIElementSetAttributeValue(self, attribute as CFString, value) == .success
    }

    func pid() -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(self, &pid) == .success ? pid : nil
    }

    func firstAncestorWindow() -> AXUIElement? {
        var current: AXUIElement? = self
        while let element = current {
            var roleValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue) == .success,
               (roleValue as? String) == kAXWindowRole as String {
                return element
            }

            var parentValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parentValue) == .success else {
                return nil
            }
            current = parentValue as? AXUIElement
        }
        return nil
    }
}

final class GridOverlayController {
    private var windows: [NSWindow] = []
    private var views: [GridView] = []

    func install(for manager: CanvasManager) {
        windows.forEach { $0.close() }
        windows.removeAll()
        views.removeAll()

        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isOpaque = false
            window.backgroundColor = .clear
            window.ignoresMouseEvents = true
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            let view = GridView(frame: CGRect(origin: .zero, size: screen.frame.size), manager: manager, screenFrame: screen.frame)
            window.contentView = view
            window.orderFrontRegardless()
            windows.append(window)
            views.append(view)
        }
    }

    func refresh() {
        views.forEach { $0.needsDisplay = true }
    }
}

final class GridView: NSView {
    private weak var manager: CanvasManager?
    private let screenFrame: CGRect

    init(frame: CGRect, manager: CanvasManager, screenFrame: CGRect) {
        self.manager = manager
        self.screenFrame = screenFrame
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let manager, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        ctx.setLineWidth(1)

        let center = CGPoint(x: manager.desktopFrame.midX, y: manager.desktopFrame.midY)
        let step: CGFloat = 220
        let spacing = max(36, step * manager.scale)
        let majorEvery = 5

        var firstX = center.x + ((floor((manager.camera.x - 6000) / step) * step - manager.camera.x) * manager.scale)
        while firstX < screenFrame.minX { firstX += spacing }

        var line = 0
        var x = firstX
        while x <= screenFrame.maxX {
            let localX = x - screenFrame.minX
            ctx.setStrokeColor((line % majorEvery == 0 ? NSColor.white.withAlphaComponent(0.12) : NSColor.white.withAlphaComponent(0.05)).cgColor)
            ctx.move(to: CGPoint(x: localX, y: 0))
            ctx.addLine(to: CGPoint(x: localX, y: bounds.height))
            ctx.strokePath()
            x += spacing
            line += 1
        }

        var firstY = center.y + ((floor((manager.camera.y - 6000) / step) * step - manager.camera.y) * manager.scale)
        while firstY < screenFrame.minY { firstY += spacing }

        line = 0
        var y = firstY
        while y <= screenFrame.maxY {
            let localY = y - screenFrame.minY
            ctx.setStrokeColor((line % majorEvery == 0 ? NSColor.white.withAlphaComponent(0.12) : NSColor.white.withAlphaComponent(0.05)).cgColor)
            ctx.move(to: CGPoint(x: 0, y: localY))
            ctx.addLine(to: CGPoint(x: bounds.width, y: localY))
            ctx.strokePath()
            y += spacing
            line += 1
        }
    }
}
