import Accessibility
import Cocoa

class FlutterAccessibilityWindow: NSWindow {
    var needsDetailedHitTesting: Bool {
        let workspace = NSWorkspace.shared
        if workspace.isVoiceOverEnabled || workspace.isSwitchControlEnabled {
            return true
        }
        if #available(macOS 15.0, *), let technology = AccessibilityRequest.current?.technology {
            return technology != .automation
        }
        return false
    }

    // Avoid walking detached AX nodes during overlay changes. See .agents/flutter-upgrade.md.
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard !needsDetailedHitTesting,
              let content = contentView,
              let surfaceClass = NSClassFromString("FlutterView") else {
            return super.accessibilityHitTest(point)
        }
        let local = convertPoint(fromScreen: point)
        let frameView = content.superview ?? content
        let location = frameView.superview?.convert(local, from: nil) ?? local
        guard let hit = frameView.hitTest(location),
              hit.window === self, hit.isKind(of: surfaceClass) else {
            return super.accessibilityHitTest(point)
        }
        return hit
    }
}
