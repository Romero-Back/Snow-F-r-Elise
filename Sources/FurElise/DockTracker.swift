import AppKit
import ApplicationServices

/// Границы Dock через Accessibility API. Окно Dock в CGWindowList занимает весь экран,
/// поэтому настоящий размер панели можно узнать только так — нужен доступ «Универсальный доступ».
enum DockTracker {
    private static var cachedPid: pid_t = 0
    private static var cachedApp: AXUIElement?

    static var hasAccess: Bool { AXIsProcessTrusted() }

    enum Status: Equatable {
        case noAccess, notFound, hidden, unsupportedSide, ok(CGRect)
    }
    /// Последнее состояние — для строки в меню и журнала.
    private(set) static var status: Status = .noAccess

    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Sample on the window-tracking queue. Publish the result on the main thread.
    static func snapshot(screens: [CGRect], pid: pid_t?) -> (status: Status, frame: CGRect?) {
        guard AXIsProcessTrusted() else { return (.noAccess, nil) }
        guard let pid, let primary = screens.first, let f = rawFrame(pid: pid, primaryHeight: primary.height) else {
            return (.notFound, nil)
        }
        switch classifyDock(f, screens: screens) {
        case .hidden: return (.hidden, nil)
        case .unsupportedSide: return (.unsupportedSide, nil)
        case .bottom: return (.ok(f), f)
        }
    }

    static func publish(_ value: Status) {
        if status != value {
            status = value
            NSLog("Für Elise: Dock — \(value)")
        }
    }

    private static func rawFrame(pid: pid_t, primaryHeight: CGFloat) -> CGRect? {
        if pid != cachedPid || cachedApp == nil {
            cachedPid = pid
            cachedApp = AXUIElementCreateApplication(pid)
            if let cachedApp { AXUIElementSetMessagingTimeout(cachedApp, 0.05) }
        }
        guard let app = cachedApp else { return nil }

        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
              let list = (children as? [AXUIElement])?.first(where: { role(of: $0) == kAXListRole as String })
        else { return nil }

        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(list, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(list, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard CFGetTypeID(posRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID(),
              AXValueGetValue(posRef as! AXValue, .cgPoint, &p),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &s),
              p.x.isFinite, p.y.isFinite, s.width.isFinite, s.height.isFinite,
              min(s.width, s.height) > 1, max(s.width, s.height) > 10 else { return nil }
        return CGRect(x: p.x, y: primaryHeight - p.y - s.height, width: s.width, height: s.height)
    }

    private static func role(of e: AXUIElement) -> String? {
        var r: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &r)
        return r as? String
    }
}
