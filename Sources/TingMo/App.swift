import AppKit
import SwiftUI

@main
@MainActor
enum App {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

// The visual layout and the input router share one coordinate system.
// Moving from ANY part of the window (including a button) starts a drag.
// Only a stationary release in the original target can invoke a command.
enum CaptionCommand: Int, CaseIterable {
    case appearance, console, listening, hide
    static let width: CGFloat = 44
    static let height: CGFloat = 40
    static let right: CGFloat = 12
    static let top: CGFloat = 3

    static func hit(_ point: NSPoint, in size: NSSize) -> CaptionCommand? {
        let left = size.width - right - width * CGFloat(allCases.count)
        let x = point.x - left
        let y = size.height - top - point.y
        guard x >= 0, x < width * CGFloat(allCases.count), y >= 0, y < height else { return nil }
        return CaptionCommand(rawValue: Int(x / width))
    }

    @MainActor func run(_ model: Controller) {
        switch self {
        case .appearance: model.showGlassControls.toggle()
        case .console: model.showConsole?()
        case .listening: if model.phase != .finishing { model.toggle() }
        case .hide: model.floating = false
        }
    }
}

struct CaptionGrab {
    let point: NSPoint
    let origin: NSPoint
    private(set) var moved = false

    init(point: NSPoint, origin: NSPoint) {
        self.point = point
        self.origin = origin
    }

    mutating func drag(to pointer: NSPoint) -> NSPoint? {
        let target = NSPoint(x: pointer.x - point.x, y: pointer.y - point.y)
        if hypot(target.x - origin.x, target.y - origin.y) >= 4 { moved = true }
        return moved ? target : nil
    }

    func click(at release: NSPoint, in size: NSSize) -> CaptionCommand? {
        guard !moved, let action = CaptionCommand.hit(point, in: size),
              action == CaptionCommand.hit(release, in: size) else { return nil }
        return action
    }
}

final class CaptionPanel: NSPanel {
    weak var model: Controller?
    private var grab: CaptionGrab?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            grab = CaptionGrab(point: event.locationInWindow, origin: frame.origin)
        case .leftMouseDragged where grab != nil:
            let pointer = convertPoint(toScreen: event.locationInWindow)
            if let target = grab?.drag(to: pointer) {
                if model?.showGlassControls == true { model?.showGlassControls = false }
                setFrameOrigin(target)
            }
        case .leftMouseUp where grab != nil:
            defer { grab = nil }
            if grab?.moved == true {
                UserDefaults.standard.set(NSStringFromPoint(frame.origin), forKey: "captionOrigin")
            } else if let model {
                grab?.click(at: event.locationInWindow, in: frame.size)?.run(model)
            }
        default:
            super.sendEvent(event)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Controller()
    private let console = NSWindow(contentRect: .zero, styleMask: [.titled, .miniaturizable, .closable],
                                   backing: .buffered, defer: false)
    private let panel = CaptionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private var item: NSStatusItem!
    private var quitting = false
    private var positioned = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.onPanel = { [weak self] visible in self?.display(visible) }
        model.showConsole = { [weak self] in self?.show() }
        model.changed = { [weak self] in self?.updateMenus() }

        console.title = "听墨"
        console.titleVisibility = .hidden
        console.titlebarAppearsTransparent = true
        console.backgroundColor = NSColor(Color.paper)
        console.appearance = NSAppearance(named: .aqua)
        console.isMovableByWindowBackground = true
        console.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Console(model: model))
        console.contentView = host
        console.setContentSize(host.fittingSize)
        console.center()
        console.setFrameAutosaveName("TingMoConsole")

        panel.model = model
        panel.title = "听墨字幕"
        panel.isFloatingPanel = true
        panel.level = .floating
        // Fully clear pixels pass clicks through to other apps. A one-step
        // alpha hit surface retains dragging even with both controls at zero.
        panel.backgroundColor = NSColor.white.withAlphaComponent(1.0 / 255)
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovable = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let subtitle = NSHostingView(rootView: FloatingCaption(model: model))
        subtitle.sizingOptions = []
        panel.contentView = subtitle
        updatePanelSize()

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.toolTip = "听墨"
        installMenus()
        updateMenus()
        show()
        #if DEBUG
        if ProcessInfo.processInfo.environment["TINGMO_DEMO"] != nil {
            runReplay(console: host, subtitle: subtitle)
        }
        #endif
    }

    private func updatePanelSize() {
        let screen = panel.screen ?? NSScreen.main
        let width = min(640, (screen?.visibleFrame.width ?? 900) - 36)
        let size = NSSize(width: width, height: ceil(CaptionCommand.top + CaptionCommand.height + 10 + model.fontSize * 2.85))
        panel.setContentSize(size)
        withObservationTracking {
            _ = model.fontSize
        } onChange: { [weak self] in
            Task { @MainActor in self?.updatePanelSize() }
        }
    }

    private func display(_ visible: Bool) {
        defer { updateMenus() }
        if !visible { model.showGlassControls = false; panel.orderOut(nil); return }
        if !positioned, let stored = UserDefaults.standard.string(forKey: "captionOrigin") {
            panel.setFrameOrigin(NSPointFromString(stored))
            positioned = true
        }
        let screens = NSScreen.screens
        let visible = screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(panel.frame)
            return overlap.width >= 100 && overlap.height >= 36
        }
        if !positioned || !visible {
            let screen = console.screen ?? NSScreen.main
            if let frame = screen?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 72))
            }
            positioned = true
        }
        panel.orderFrontRegardless()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !model.busy { return .terminateNow }
        quitting = true
        model.stop()
        return .terminateLater
    }

    @objc private func show() {
        NSApp.activate(ignoringOtherApps: true)
        console.makeKeyAndOrderFront(nil)
    }
    @objc private func toggle() { model.toggle() }
    @objc private func record() { model.toggleRecord() }
    @objc private func float() { model.floating.toggle() }
    @objc private func openFolder() { model.openFolder() }

    private func menuCommand(_ title: String, _ command: Selector, _ key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: command, keyEquivalent: key)
        entry.target = self
        return entry
    }

    private var commands: [NSMenuItem] = []
    private func commandMenu() -> NSMenu {
        let menu = NSMenu(title: "控制")
        menu.autoenablesItems = false
        menu.addItem(menuCommand("显示控制台", #selector(show), "1"))
        menu.addItem(.separator())
        let actions = [
            menuCommand("", #selector(toggle), "\r"),
            menuCommand("", #selector(record), "r"),
            menuCommand("", #selector(float), "f")
        ]
        actions.forEach { menu.addItem($0) }
        commands.append(contentsOf: actions)
        menu.addItem(.separator())
        menu.addItem(menuCommand("打开记录目录", #selector(openFolder), "o"))
        return menu
    }

    private func installMenus() {
        let bar = NSMenu()
        let appMenu = NSMenu(title: "听墨")
        appMenu.addItem(withTitle: "关于听墨", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏听墨", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出听墨", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "编辑")
        for (label, selector, key) in [("撤销","undo:","z"), ("剪切","cut:","x"),
                                       ("复制","copy:","c"), ("粘贴","paste:","v"), ("全选","selectAll:","a")] {
            edit.addItem(withTitle: label, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        for menu in [appMenu, commandMenu(), edit] {
            let entry = NSMenuItem()
            entry.submenu = menu
            bar.addItem(entry)
        }
        NSApp.mainMenu = bar
        let status = commandMenu()
        status.addItem(.separator())
        status.addItem(withTitle: "退出听墨", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = status
    }

    private func updateMenus() {
        if quitting && !model.busy {
            quitting = false
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        let symbol = model.recording ? "record.circle" : model.busy ? "waveform.circle.fill" : "waveform"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "听墨" + model.status)
        for (i, entry) in commands.enumerated() {
            switch i % 3 {
            case 0: entry.title = model.action
                entry.isEnabled = model.phase != .finishing
            case 1: entry.title = model.recording ? "停止记录" : "开始记录"
                entry.isEnabled = model.phase == .live || model.phase == .idle
            default: entry.title = model.floating ? "隐藏字幕浮窗" : "显示字幕浮窗"
            }
        }
    }

    #if DEBUG
    private func runReplay(console: NSView, subtitle: NSView) {
        let folder = ProcessInfo.processInfo.environment["TINGMO_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
        func snapshot(_ view: NSView, _ name: String) {
            guard let folder, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            snapshot(console, "console")
            if let folder { model.folder = folder }
            model.toggleRecord()
            guard folder != nil else { return }
            try? await Task.sleep(for: .seconds(4.7))
            snapshot(console, "live")
            snapshot(subtitle, "floating")
            while model.busy { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(250))
            snapshot(console, "end")
            NSApp.terminate(nil)
        }
    }
    #endif
}
