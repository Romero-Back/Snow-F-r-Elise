import AppKit
import SpriteKit
import ServiceManagement
import SwiftUI
import Combine
import Sparkle

/// SpriteKit view with a configurable rendering scale for the transparent overlays.
final class LowResSKView: SKView {
    var renderScale: CGFloat = 1 { didSet { applyScale() } }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyScale()
    }

    override func layout() {
        super.layout()
        applyScale()
    }

    private func applyScale() {
        guard let layer = layer else { return }
        if layer.contentsScale != renderScale { layer.contentsScale = renderScale }
        layer.magnificationFilter = .linear
        layer.minificationFilter = .linear
        if let metal = layer as? CAMetalLayer {
            let size = CGSize(width: bounds.width * renderScale, height: bounds.height * renderScale)
            if metal.drawableSize != size { metal.drawableSize = size }
        }
    }
}

final class Overlay {
    let window: NSWindow
    let view: LowResSKView
    let scene: SnowScene
    let displayUUID: String?
    let visibleFrame: CGRect
    private(set) var background: DesktopDecor?
    private var backgroundRevision = -1

    init(screen: NSScreen) {
        let frame = screen.frame
        displayUUID = SpaceTracker.uuid(of: screen)
        visibleFrame = screen.visibleFrame
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true   // клики проходят сквозь снег
        window.level = .statusBar          // выше Dock
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isReleasedWhenClosed = false

        view = LowResSKView(frame: NSRect(origin: .zero, size: frame.size))
        view.allowsTransparency = true
        view.ignoresSiblingOrder = true
        view.preferredFramesPerSecond = 60
        window.contentView = view
        window.setFrame(frame, display: false)

        scene = SnowScene(screenFrame: frame, menuBarInset: max(0, frame.maxY - screen.visibleFrame.maxY))
        view.presentScene(scene)
        view.renderScale = min(1.25, screen.backingScaleFactor)
        syncPaused()
    }

    /// Экран сейчас показывает полноэкранное приложение: окно снега спрятано, сцена на паузе,
    /// накопленный снег ждёт возврата на обычный рабочий стол.
    private(set) var away = true

    func setAway(_ value: Bool) {
        guard value != away else { return }
        away = value
        if value { window.orderOut(nil) } else { window.orderFrontRegardless() }
        syncPaused()
    }

    func syncPaused() {
        let paused = Settings.shared.paused || away
        if view.isPaused && !paused { scene.resetFrameClock() }
        view.isPaused = paused
        background?.setVisible(!paused)
    }

    func updateBackground() {
        let store = DecorStore.shared
        guard backgroundRevision != store.revision else { return }
        backgroundRevision = store.revision
        let frame = scene.screenFrame
        if store.items.contains(where: { item in
            guard item.isBehindWindows, let point = item.position(in: []) else { return false }
            return frame.intersects(item.renderRegion(at: point))
        }) {
            if background == nil {
                background = DesktopDecor(frame: frame)
                syncPaused()
            }
        } else {
            background?.close()
            background = nil
        }
    }

    func close() {
        background?.close()
        view.presentScene(nil)
        window.orderOut(nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private lazy var decorStudio = DecorStudio()
    private var overlays: [Overlay] = []
    private var decorClickMonitor: Any?
    private lazy var desktopDrag: DesktopDecorDrag = {
        let drag = DesktopDecorDrag()
        drag.targetAt = { [weak self] point in self?.dragTarget(at: point) }
        drag.didMove = { [weak self] in self?.decorStudio.updateAfterDesktopMove() }
        return drag
    }()
    private weak var dragPollingOverlay: Overlay?
    private var timer: Timer?
    private let windowQueue = DispatchQueue(label: "app.snowfall.FurElise.windows", qos: .userInitiated)
    private var samplingWindows = false
    private var windowGeneration = 0
    private var tick = 0
    private var needsFullscreenSnapshot = true
    private var fullscreenDisplays: Set<String> = []
    private var dockPID: pid_t?
    private var dockFrame: CGRect?
    private var latestWindows: [WinInfo] = []

    private let popover = NSPopover()
    private let panelState = PanelState()
    private var subs: Set<AnyCancellable> = []
    private var outsideClickMonitor: Any?
    private var clock: Timer?
    private var newYearFired = false
    private var nextSantaAt = Date().addingTimeInterval(.random(in: 120...300))
    /// Sparkle: раз в день сам проверяет ленту обновлений из Info.plist (SUFeedURL).
    private let updater = UpdateCheck()

    func applicationDidFinishLaunching(_ notification: Notification) {
        updater.start()
        setupStatusItem()
        setupPopover()
        observeSettings()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeSpaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // Автоматизация (скрипты, Shortcuts): distributed notifications app.snowfall.FurElise.<действие>.
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(callTractor), name: .init("app.snowfall.FurElise.tractor"), object: nil)
        dnc.addObserver(self, selector: #selector(automationFireworks), name: .init("app.snowfall.FurElise.fireworks"), object: nil)
        dnc.addObserver(self, selector: #selector(automationSanta), name: .init("app.snowfall.FurElise.santa"), object: nil)
        dnc.addObserver(self, selector: #selector(automationMusic), name: .init("app.snowfall.FurElise.music"), object: nil)
        dnc.addObserver(self, selector: #selector(automationSedan), name: .init("app.snowfall.FurElise.sedan"), object: nil)
        dnc.addObserver(self, selector: #selector(automationDrift), name: .init("app.snowfall.FurElise.drift"), object: nil)
        WeatherService.shared.start()
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.everySecond() }
        if Settings.shared.enabled { start() }
    }

    /// Новогодний отсчёт и редкие пролёты Деда Мороза.
    private func everySecond() {
        let s = Settings.shared
        guard s.enabled, !s.paused else { return }
        let now = Date()
        let c = Calendar.current.dateComponents([.month, .day, .hour, .minute, .second], from: now)
        if s.newYear, c.month == 12, c.day == 31, c.hour == 23, c.minute == 59, let sec = c.second, sec >= 50, !newYearFired {
            newYearFired = true
            overlays.filter { !$0.away }.forEach { $0.scene.startCountdown(seconds: 60 - sec) }
        }
        if c.month == 1, c.day == 1, (c.hour ?? 0) >= 1 { newYearFired = false }

        if s.santa, now >= nextSantaAt {
            nextSantaAt = now.addingTimeInterval(.random(in: 360...900))
            overlays.filter { !$0.away }.randomElement()?.scene.launchSleigh()
        }
    }

    /// Создать окна снега и запустить опрос окон.
    private func start() {
        buildOverlays()
        decorClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, !Settings.shared.paused, !event.modifierFlags.contains(.control) else { return }
            let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
            guard let overlay = self.overlay(at: point) else { return }
            let screen = overlay.scene.screenFrame
            let foreground = overlay.scene.holidayDecor
            if foreground.click(at: point, screen: screen) { return }
            guard foreground.decoration(at: point, screen: screen) == nil,
                  self.isDesktopExposed(at: point, on: overlay) else { return }
            overlay.background?.renderer.click(at: point, screen: screen)
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: 0.1, target: self, selector: #selector(pollWindows),
                                     userInfo: nil, repeats: true)
    }

    /// Полное выключение: окна и сцены уничтожаются, таймер останавливается — ни CPU, ни GPU.
    private func stop() {
        if let monitor = decorClickMonitor { NSEvent.removeMonitor(monitor); decorClickMonitor = nil }
        desktopDrag.stop()
        windowGeneration += 1
        latestWindows = []
        dockFrame = nil
        tick = 0
        decorStudio.updateHandles(windows: [], visibleScreens: [])
        timer?.invalidate()
        timer = nil
        overlays.forEach { $0.close() }
        overlays = []
    }

    private func buildOverlays() {
        desktopDrag.stop()
        windowGeneration += 1
        latestWindows = []
        dockFrame = nil
        tick = 0
        needsFullscreenSnapshot = true
        overlays.forEach { $0.close() }
        overlays = NSScreen.screens.map { Overlay(screen: $0) }
        for o in overlays {
            o.scene.onSnowman = {
                let s = Settings.shared
                if s.musicOnSnowman, s.sounds { MusicBox.shared.play() }
            }
        }
        connectDragPolling()
        pollWindows()
    }

    private func connectDragPolling() {
        let active = overlays.first { !$0.away }
        guard dragPollingOverlay !== active else { return }
        dragPollingOverlay?.scene.onFrame = nil
        dragPollingOverlay = active
        if let active {
            active.scene.onFrame = { [weak self] in self?.desktopDrag.update() }
        } else {
            desktopDrag.stop()
        }
    }

    private func overlay(at point: CGPoint) -> Overlay? {
        overlays.first { !$0.away && $0.scene.screenFrame.contains(point) }
    }

    private func isDesktopExposed(at point: CGPoint, on overlay: Overlay) -> Bool {
        overlay.visibleFrame.contains(point) && !latestWindows.contains { $0.frame.contains(point) }
    }

    private func dragTarget(at point: CGPoint) -> DesktopDecorDrag.Target? {
        guard !Settings.shared.paused, !popover.isShown, !decorStudio.containsWindow(at: point),
              let overlay = overlay(at: point), overlay.visibleFrame.contains(point) else { return nil }
        let screen = overlay.scene.screenFrame
        let hit = overlay.scene.holidayDecor.decoration(at: point, screen: screen) ??
            (isDesktopExposed(at: point, on: overlay) ? overlay.background?.renderer.decoration(at: point, screen: screen) : nil)
        guard let hit else { return nil }
        return DesktopDecorDrag.Target(id: hit.id, origin: hit.origin,
                                       frame: hit.frame.intersection(overlay.visibleFrame))
    }

    @objc private func screensChanged() {
        if Settings.shared.enabled { buildOverlays() }
    }

    @objc private func activeSpaceChanged() {
        windowGeneration += 1
        needsFullscreenSnapshot = true
        desktopDrag.stop()
        pollWindows()
    }

    @objc private func pollWindows() {
        guard Settings.shared.enabled, !samplingWindows else { return }
        let screens = NSScreen.screens.map(\.frame)
        guard let primary = screens.first else { return }
        let generation = windowGeneration
        let sampleFullscreen = needsFullscreenSnapshot || tick.isMultiple(of: 10)
        let previousFullscreen = fullscreenDisplays
        let displayIDs = overlays.map(\.displayUUID)
        let sampleDock = tick.isMultiple(of: 3)
        if tick.isMultiple(of: 50) {
            dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        }
        let currentDockPID = dockPID
        let paused = Settings.shared.paused
        tick += 1
        needsFullscreenSnapshot = false
        samplingWindows = true
        windowQueue.async { [weak self] in
            let fullscreen = sampleFullscreen ? SpaceTracker.fullscreenDisplays() : previousFullscreen
            let desktopVisible = !fullscreen.contains("Main") && displayIDs.contains { $0.map(fullscreen.contains) != true }
            let trackWindows = !paused && desktopVisible
            let wins = trackWindows ? WindowTracker.fetch(primaryHeight: primary.height) : []
            let dock = sampleDock && trackWindows ? DockTracker.snapshot(screens: screens, pid: currentDockPID) : nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.samplingWindows = false
                guard Settings.shared.enabled else { return }
                guard generation == self.windowGeneration, paused == Settings.shared.paused else {
                    self.pollWindows()
                    return
                }
                if let dock {
                    self.dockFrame = dock.frame
                    DockTracker.publish(dock.status)
                }
                self.fullscreenDisplays = fullscreen
                self.applyWindows(wins, fullscreen: fullscreen, paused: paused)
            }
        }
    }

    private func applyWindows(_ sampled: [WinInfo], fullscreen: Set<String>, paused: Bool) {
        for overlay in overlays {
            overlay.setAway(fullscreen.contains("Main") || overlay.displayUUID.map(fullscreen.contains) == true)
        }
        connectDragPolling()
        guard !paused, overlays.contains(where: { !$0.away }) else {
            latestWindows = []
            decorStudio.updateHandles(windows: [], visibleScreens: [])
            return
        }

        var wins = sampled
        if let dock = dockFrame, let display = overlays.first(where: { $0.scene.screenFrame.intersects(dock) }) {
            // Include the area below the Dock while trimming its transparent top margin.
            let bottom = display.scene.screenFrame.minY
            let frame = CGRect(x: dock.minX, y: bottom, width: dock.width, height: dock.maxY - 6 - bottom)
            wins.insert(WinInfo(id: -2, frame: frame), at: 0)
        }
        latestWindows = wins
        let visible = overlays.filter { !$0.away }
        decorStudio.updateHandles(windows: wins, visibleScreens: visible.map { $0.scene.screenFrame })
        for overlay in visible {
            overlay.scene.updateWindows(wins)
            overlay.updateBackground()
        }
    }

    // MARK: - Строка меню и панель

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Für Elise")
        img?.isTemplate = true
        statusItem.button?.image = img
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
    }

    private func setupPopover() {
        let actions = PanelActions(
            openDecorStudio: { [weak self] in
                self?.popover.performClose(nil)
                self?.decorStudio.show()
            },
            callTractor: { [weak self] in self?.callTractor() },
            clearSnow: { [weak self] in self?.overlays.forEach { $0.scene.clearAll() } },
            dockAction: { [weak self] in self?.dockAction() },
            setLaunchAtLogin: { [weak self] on in self?.setLaunchAtLogin(on) },
            checkForUpdates: { [weak self] in
                self?.popover.performClose(nil)
                NSApp.activate(ignoringOtherApps: true)
                self?.updater.check()
            },
            playMusic: { MusicBox.shared.play() },
            fireworks: { [weak self] in
                self?.popover.performClose(nil)
                self?.overlays.forEach { $0.scene.launchFireworks(seconds: 15) }
            },
            santa: { [weak self] in
                self?.popover.performClose(nil)
                self?.overlays.filter { !$0.away }.first?.scene.launchSleigh()
            },
            sedan: { [weak self] in self?.overlays.filter { !$0.away }.first?.scene.callSedan(drift: false) },
            drift: { [weak self] in
                self?.popover.performClose(nil)
                self?.overlays.filter { !$0.away }.first?.scene.callSedan(drift: true)
            },
            quit: { NSApp.terminate(nil) })
        let host = NSHostingController(rootView: PanelView(state: panelState, actions: actions))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }
        refreshPanelState()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Панель должна быть над окнами снега (у них уровень statusBar).
        popover.contentViewController?.view.window?.level = .popUpMenu
        // Приложение без Dock-иконки: клик мимо панели не всегда её закрывает — страхуемся.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.popover.performClose(nil)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m) }
        outsideClickMonitor = nil
    }

    private func refreshPanelState() {
        switch (DockTracker.hasAccess, DockTracker.status) {
        case (false, _):
            panelState.dockText = tr("Снег на Dock: нужен доступ", "Snow on Dock: needs access")
            panelState.dockAction = .grant
        case (true, .ok):
            panelState.dockText = tr("Снег на Dock: работает ✓", "Snow on Dock: working ✓")
            panelState.dockAction = .none
        case (true, .hidden):
            panelState.dockText = tr("Снег на Dock: Dock скрыт", "Snow on Dock: Dock is hidden")
            panelState.dockAction = .none
        case (true, _):
            // Доступ выдан, но API Dock ещё не отвечает — обычно помогает перезапуск.
            panelState.dockText = tr("Снег на Dock: нужен перезапуск", "Snow on Dock: relaunch needed")
            panelState.dockAction = .relaunch
        }
        panelState.launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Реакция на изменения настроек из панели. @Published шлёт значение до записи — поэтому async.
    private func observeSettings() {
        let s = Settings.shared
        s.$enabled.dropFirst().removeDuplicates().sink { [weak self] on in
            DispatchQueue.main.async {
                if on { self?.start() } else { self?.stop() }
                self?.updateIcon()
            }
        }.store(in: &subs)
        s.$paused.dropFirst().removeDuplicates().sink { [weak self] paused in
            DispatchQueue.main.async {
                if paused { self?.desktopDrag.stop() }
                self?.overlays.forEach { $0.syncPaused() }
                self?.pollWindows()
                self?.updateIcon()
            }
        }.store(in: &subs)
        updateIcon()
    }

    private func updateIcon() {
        statusItem.button?.appearsDisabled = Settings.shared.paused || !Settings.shared.enabled
    }

    @objc private func automationFireworks() { overlays.forEach { $0.scene.launchFireworks(seconds: 15) } }
    @objc private func automationSanta() { overlays.filter { !$0.away }.first?.scene.launchSleigh() }
    @objc private func automationMusic() { MusicBox.shared.play() }
    @objc private func automationSedan() { overlays.filter { !$0.away }.first?.scene.callSedan(drift: false) }
    @objc private func automationDrift() { overlays.filter { !$0.away }.first?.scene.callSedan(drift: true) }

    @objc private func callTractor() { overlays.forEach { $0.scene.callTractor() } }

    private func dockAction() {
        switch panelState.dockAction {
        case .grant: DockTracker.requestAccess()
        case .relaunch: relaunch()
        case .none: break
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        let svc = SMAppService.mainApp
        do {
            if on { try svc.register() } else { try svc.unregister() }
        } catch {
            NSLog("Für Elise: не удалось изменить автозапуск: \(error)")
        }
        panelState.launchAtLogin = svc.status == .enabled
    }

    private func relaunch() {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
