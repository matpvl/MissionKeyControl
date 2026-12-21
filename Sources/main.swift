// MissionKeyControl — keyboard window selection for macOS Mission Control.
//
// Open Mission Control as usual (F3 / Control-Up / swipe). While it is on screen:
//   Arrows / IJKL   move the selection to the nearest window in that direction
//   Return / Enter  open the selected window
//   Space           (native) Quick Look the selected window
//   Escape          (native) close Mission Control
//
// How it works: Mission Control is drawn by the Dock process, which exposes the
// window thumbnails through the Accessibility API (that's what VoiceOver uses).
// MissionKeyControl reads those thumbnails, intercepts those plain keys only while
// Mission Control is open, moves the cursor onto the chosen thumbnail (so macOS
// draws its own hover highlight) and clicks it on Return.

import Cocoa
import ApplicationServices
import ServiceManagement

// MARK: - Configuration

enum Config {
    /// AXIdentifier of the Dock child that exists only while Mission Control is open.
    /// If Diagnose shows a different identifier on your macOS version, change it here.
    static let missionControlIdentifier = "mc"
    /// Subtrees whose identifier starts with this are the Spaces bar — skipped.
    static let spacesIdentifierPrefix = "mc.spaces"
    /// Ignore tiny buttons (anything smaller than this isn't a window thumbnail).
    static let minThumbnailSize: CGFloat = 40
    /// Max time (seconds) to wait on any single Accessibility call.
    static let axTimeout: Float = 0.3
}

// MARK: - Accessibility helpers

func axAttr<T>(_ element: AXUIElement, _ attribute: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
    return value as? T
}

func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    axAttr(element, "AXChildren") ?? []
}

func axFrame(_ element: AXUIElement) -> CGRect? {
    var posRef: CFTypeRef?
    var sizeRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, "AXPosition" as CFString, &posRef) == .success,
          AXUIElementCopyAttributeValue(element, "AXSize" as CFString, &sizeRef) == .success,
          let posValue = posRef, let sizeValue = sizeRef,
          CFGetTypeID(posValue) == AXValueGetTypeID(),
          CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(posValue as! AXValue, .cgPoint, &point),
          AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: point, size: size)
}

// MARK: - Mission Control model

struct Thumbnail {
    let element: AXUIElement
    let frame: CGRect      // global coordinates, top-left origin (same space as CGEvent)
    let title: String
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

final class MissionControl {
    private func dockElement() -> AXUIElement? {
        guard let dock = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let element = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(element, Config.axTimeout)
        return element
    }

    /// The Mission Control overlay element, or nil when Mission Control is closed.
    func overlay() -> AXUIElement? {
        guard let dock = dockElement() else { return nil }
        return axChildren(dock).first {
            (axAttr($0, "AXIdentifier") as String?) == Config.missionControlIdentifier
        }
    }

    /// Window thumbnails currently shown in Mission Control (empty when closed).
    func thumbnails(in overlay: AXUIElement) -> [Thumbnail] {
        var result: [Thumbnail] = []
        collect(overlay, depth: 0, into: &result)
        return result
    }

    private func collect(_ element: AXUIElement, depth: Int, into result: inout [Thumbnail]) {
        guard depth <= 12 else { return }
        let identifier: String = axAttr(element, "AXIdentifier") ?? ""
        if identifier.hasPrefix(Config.spacesIdentifierPrefix) { return }

        let role: String = axAttr(element, "AXRole") ?? ""
        if role == "AXButton", let frame = axFrame(element),
           frame.width >= Config.minThumbnailSize, frame.height >= Config.minThumbnailSize {
            let title: String = axAttr(element, "AXTitle") ?? axAttr(element, "AXDescription") ?? ""
            result.append(Thumbnail(element: element, frame: frame, title: title))
            return
        }
        for child in axChildren(element) {
            collect(child, depth: depth + 1, into: &result)
        }
    }

    /// Plain-text dump of the Dock's accessibility tree, for diagnostics.
    func dumpTree() -> String {
        guard let dock = dockElement() else { return "Dock process not found.\n" }
        var lines: [String] = []
        func walk(_ element: AXUIElement, _ depth: Int) {
            guard depth <= 10 else { return }
            let role: String = axAttr(element, "AXRole") ?? "?"
            let identifier: String = axAttr(element, "AXIdentifier") ?? ""
            let title: String = axAttr(element, "AXTitle") ?? ""
            let desc: String = axAttr(element, "AXDescription") ?? ""
            var line = String(repeating: "  ", count: depth) + role
            if !identifier.isEmpty { line += "  id=\(identifier)" }
            if !title.isEmpty { line += "  title=\"\(title)\"" }
            if !desc.isEmpty { line += "  desc=\"\(desc)\"" }
            if let f = axFrame(element) {
                line += "  frame=(\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)))"
            }
            lines.append(line)
            for child in axChildren(element) { walk(child, depth + 1) }
        }
        walk(dock, 0)
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Navigation

enum Direction { case left, right, up, down }

enum Navigator {
    /// Nearest thumbnail in the given direction, favouring ones that are well aligned.
    static func neighbor(of index: Int, in thumbs: [Thumbnail], toward direction: Direction) -> Int? {
        let origin = thumbs[index].center
        var best: (index: Int, score: CGFloat)?
        for (i, thumb) in thumbs.enumerated() where i != index {
            let dx = thumb.center.x - origin.x
            let dy = thumb.center.y - origin.y
            let primary: CGFloat
            let secondary: CGFloat
            switch direction {
            case .right: primary = dx;  secondary = dy
            case .left:  primary = -dx; secondary = dy
            case .down:  primary = dy;  secondary = dx
            case .up:    primary = -dy; secondary = dx
            }
            guard primary > 4 else { continue }
            let score = primary + 2 * abs(secondary)
            if best == nil || score < best!.score { best = (i, score) }
        }
        return best?.index
    }

    static func nearest(to point: CGPoint, in thumbs: [Thumbnail]) -> Int? {
        thumbs.indices.min { a, b in
            hypot(thumbs[a].center.x - point.x, thumbs[a].center.y - point.y) <
            hypot(thumbs[b].center.x - point.x, thumbs[b].center.y - point.y)
        }
    }
}

// MARK: - Mouse synthesis

enum Mouse {
    static var location: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Move the cursor so Mission Control shows its native hover highlight.
    static func hover(_ point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    static func click(_ point: CGPoint) {
        hover(point)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
}

// MARK: - Keyboard interception

enum KeyCode {
    static let left: CGKeyCode = 123
    static let right: CGKeyCode = 124
    static let down: CGKeyCode = 125
    static let up: CGKeyCode = 126
    // Physical key positions: I/J/K/L on a QWERTY layout.
    static let i: CGKeyCode = 34
    static let j: CGKeyCode = 38
    static let k: CGKeyCode = 40
    static let l: CGKeyCode = 37
    static let returnKey: CGKeyCode = 36
    static let keypadEnter: CGKeyCode = 76
    static let handled: Set<CGKeyCode> = [left, right, down, up, i, j, k, l, returnKey, keypadEnter]
}

final class KeyInterceptor {
    private(set) var tap: CFMachPort?
    /// Return true to swallow the key event.
    let handler: (CGKeyCode, CGEventFlags) -> Bool

    init(handler: @escaping (CGKeyCode, CGEventFlags) -> Bool) {
        self.handler = handler
    }

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<KeyInterceptor>.fromOpaque(refcon).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = me.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown else { return Unmanaged.passUnretained(event) }
                let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
                return me.handler(code, event.flags) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else { return false }

        tap = newTap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        return true
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let missionControl = MissionControl()
    private var interceptor: KeyInterceptor!
    private var statusItem: NSStatusItem!
    private var retryTimer: Timer?

    private var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Config.axTimeout)

        interceptor = KeyInterceptor { [weak self] code, flags in
            self?.handleKey(code, flags) ?? false
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        tryStart()

        // Keep retrying until Accessibility permission is granted.
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.tryStart()
        }
    }

    private func tryStart() {
        if !interceptor.isRunning && AXIsProcessTrusted() {
            interceptor.start()
        }
        if interceptor.isRunning {
            retryTimer?.invalidate()
            retryTimer = nil
        }
        updateIcon()
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let ok = interceptor.isRunning
        let symbol = ok ? (enabled ? "keyboard" : "keyboard.chevron.compact.down") : "exclamationmark.triangle"
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MissionKeyControl") {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.image = nil
            button.title = ok ? "MK" : "MK!"
        }
        button.appearsDisabled = ok && !enabled
    }

    // MARK: Key handling

    private func handleKey(_ code: CGKeyCode, _ flags: CGEventFlags) -> Bool {
        guard enabled, KeyCode.handled.contains(code) else { return false }
        // Leave modified keys alone (Control-arrows switch Spaces, etc.).
        if !flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty {
            return false
        }
        guard let overlay = missionControl.overlay() else { return false }
        let thumbs = missionControl.thumbnails(in: overlay)
        guard !thumbs.isEmpty else { return false }

        let mouse = Mouse.location
        let current = thumbs.firstIndex { $0.frame.contains(mouse) }

        switch code {
        case KeyCode.returnKey, KeyCode.keypadEnter:
            if let i = current {
                Mouse.click(thumbs[i].center)
            } else if let i = Navigator.nearest(to: mouse, in: thumbs) {
                Mouse.hover(thumbs[i].center)   // nothing selected yet: select first
            }
        default:
            let direction: Direction
            switch code {
            case KeyCode.left, KeyCode.j: direction = .left
            case KeyCode.right, KeyCode.l: direction = .right
            case KeyCode.up, KeyCode.i: direction = .up
            default: direction = .down
            }
            let target: Int?
            if let i = current {
                target = Navigator.neighbor(of: i, in: thumbs, toward: direction) ?? i
            } else {
                target = Navigator.nearest(to: mouse, in: thumbs)
            }
            if let t = target { Mouse.hover(thumbs[t].center) }
        }
        return true
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let title = NSMenuItem(title: "MissionKeyControl", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        if !interceptor.isRunning {
            let warn = NSMenuItem(title: "Grant Accessibility Permission…",
                                  action: #selector(openAccessibilitySettings), keyEquivalent: "")
            warn.target = self
            menu.addItem(warn)
        }
        menu.addItem(.separator())

        let toggle = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.target = self
        toggle.state = enabled ? .on : .off
        menu.addItem(toggle)

        if #available(macOS 13.0, *) {
            let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
            login.target = self
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(login)
        }

        let diag = NSMenuItem(title: "Diagnose (open Mission Control within 4 s)",
                              action: #selector(diagnose), keyEquivalent: "")
        diag.target = self
        menu.addItem(diag)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        updateIcon()
    }

    @objc private func toggleLogin() {
        guard #available(macOS 13.0, *) else { return }
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func diagnose() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            let overlay = self.missionControl.overlay()
            let thumbs = overlay.map { self.missionControl.thumbnails(in: $0) } ?? []
            var report = "MissionKeyControl diagnostics — \(Date())\n"
            report += "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
            report += "Accessibility trusted: \(AXIsProcessTrusted())\n"
            report += "Key interceptor running: \(self.interceptor.isRunning)\n"
            report += "Mission Control detected (id=\"\(Config.missionControlIdentifier)\"): \(overlay != nil)\n"
            report += "Window thumbnails found: \(thumbs.count)\n"
            for t in thumbs {
                report += "  - \"\(t.title)\" at (\(Int(t.frame.minX)),\(Int(t.frame.minY))) "
                report += "\(Int(t.frame.width))x\(Int(t.frame.height))\n"
            }
            report += "\nDock accessibility tree:\n"
            report += self.missionControl.dumpTree()

            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Desktop/MissionKeyControl-diagnostics.txt")
            do {
                try report.write(to: url, atomically: true, encoding: .utf8)
                NSSound.beep()
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
app.run()
