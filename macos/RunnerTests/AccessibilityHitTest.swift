import Cocoa

@objc(FlutterView)
private final class TestSurface: NSView {
    var visits = 0

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        visits += 1
        return self
    }
}

private final class TestWindow: FlutterAccessibilityWindow {
    var detailed = false
    override var needsDetailedHitTesting: Bool { detailed }
}

// Run as a standalone AppKit executable, without loading Flutter or the proxy.
@main
struct AccessibilityHitTest {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        let window = TestWindow(
            contentRect: NSRect(x: 50, y: 80, width: 540, height: 420),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        let wrapper = NSVisualEffectView(frame: window.contentView!.bounds)
        window.contentView = wrapper
        let surface = TestSurface(frame: wrapper.bounds.insetBy(dx: 16, dy: 32))
        wrapper.addSubview(surface)
        let button = NSButton(frame: NSRect(x: 24, y: 40, width: 100, height: 36))
        wrapper.addSubview(button)
        func hit(_ view: NSView) -> AnyObject? {
            let center = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
            let point = window.convertPoint(toScreen: view.convert(center, to: nil))
            return window.accessibilityHitTest(point) as AnyObject?
        }

        for i in 0..<10000 {
            surface.setFrameSize(NSSize(width: 400 + i % 40, height: 320))
            precondition(hit(surface) === surface)
        }
        precondition(surface.visits == 0, "Entered the Flutter AX subtree")
        let close = window.standardWindowButton(.closeButton)!
        window.detailed = true
        let nativeButton = hit(button)
        let nativeClose = hit(close)
        _ = hit(surface)
        precondition(surface.visits > 0, "Detailed AX traversal was blocked")
        window.detailed = false
        precondition(nativeButton != nil && hit(button) === nativeButton)
        precondition(nativeClose != nil && hit(close) === nativeClose)
        surface.removeFromSuperview()
        precondition(hit(wrapper) !== surface)
        print("Passed 10000 surface hits, native controls, detailed AX and removal")
    }
}
