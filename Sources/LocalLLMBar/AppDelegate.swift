import AppKit
import ServiceManagement
#if SWIFT_PACKAGE
import LocalLLMBarCore
#endif

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let detector = LLMDetector()
    private let defaults = UserDefaults.standard
    private let intervals = [2, 5, 10, 30]
    let menu = NSMenu()
    private var statusItem: NSStatusItem?
    private var snapshot: LLMSnapshot?
    private var polling: Task<Void, Never>?
    private var refreshing: Task<Void, Never>?
    private var actionInProgress = false
    private var isMenuOpen = false
    private var actionError: String?

    private var interval: Int { defaults.integer(forKey: "pollInterval") }
    private var showRAM: Bool { defaults.bool(forKey: "showRAM") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["pollInterval": 5, "showRAM": true])
        if !intervals.contains(interval) { defaults.set(5, forKey: "pollInterval") }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.menu = menu
        self.statusItem = statusItem

        menu.delegate = self
        menu.autoenablesItems = false
        updateButton()
        startPolling()
    }

    func applicationWillTerminate(_ notification: Notification) {
        polling?.cancel()
        refreshing?.cancel()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if !isMenuOpen { rebuildMenu() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        refresh()
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
    }

    private func startPolling() {
        polling?.cancel()
        refresh()
        let seconds = interval
        polling = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(seconds))
                } catch {
                    return
                }
                self?.refresh()
            }
        }
    }

    @objc private func refresh() {
        guard refreshing == nil, !actionInProgress else { return }
        refreshing = Task { [weak self, detector] in
            let result = await detector.snapshot()
            guard let self, !Task.isCancelled else { return }
            snapshot = result
            refreshing = nil
            updateButton()
            if !isMenuOpen { rebuildMenu() }
        }
    }

    private func updateButton() {
        guard let button = statusItem?.button else { return }
        let count = snapshot?.models.count ?? 0
        let ram = snapshot.map { MemoryMonitor.format($0.modelBytes) } ?? ""
        button.image = NSImage(systemSymbolName: "memorychip", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "cpu", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.title = showRAM && count > 0 ? (count > 1 ? "\(count) · \(ram)" : ram) : ""
        button.toolTip = count > 0 ? "LocalLLMBar · \(count) active · \(ram)" : "LocalLLMBar"
        button.setAccessibilityLabel(button.toolTip)
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let models = snapshot?.models ?? []
        if let snapshot {
            addMemoryHeader(snapshot.memory)
            menu.addItem(item("Local LLMs: \(models.count) active · \(MemoryMonitor.format(snapshot.modelBytes))"))
        } else {
            menu.addItem(item("Checking unified memory and local models…"))
        }
        menu.addItem(.separator())

        if models.isEmpty, snapshot != nil { menu.addItem(item("No local LLM models loaded")) }
        for model in models { addModel(model) }
        if let error = snapshot?.processError { menu.addItem(item("Process scan: \(error)")) }
        if actionInProgress { menu.addItem(item("Working…")) }
        if let actionError { menu.addItem(item(actionError)) }
        menu.addItem(.separator())

        menu.addItem(item("Unload All Models", action: #selector(unloadAll),
                          enabled: !actionInProgress && models.contains(where: \.canStop)))
        menu.addItem(item("Refresh Now", action: #selector(refresh), key: "r", enabled: !actionInProgress))
        menu.addItem(.separator())

        let preferences = item("Preferences", enabled: true)
        preferences.submenu = preferencesMenu()
        menu.addItem(preferences)
        menu.addItem(.separator())
        menu.addItem(item("Quit LocalLLMBar", action: #selector(quit), key: "q"))
    }

    private func addMemoryHeader(_ memory: SystemMemory) {
        let used = memory.used.map(MemoryMonitor.format) ?? "Unavailable"
        menu.addItem(item("Unified Memory: \(used) / \(MemoryMonitor.format(memory.total)) · Pressure: \(memory.pressure.rawValue)"))
        guard let bytes = memory.used, memory.total > 0 else { return }

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 14))
        let bar = NSProgressIndicator(frame: NSRect(x: 16, y: 4, width: 268, height: 6))
        bar.autoresizingMask = [.width]
        bar.style = .bar
        bar.controlSize = .small
        bar.isIndeterminate = false
        bar.maxValue = Double(memory.total)
        bar.doubleValue = Double(bytes)
        bar.setAccessibilityLabel("Unified memory usage")
        view.addSubview(bar)

        let barItem = NSMenuItem()
        barItem.view = view
        menu.addItem(barItem)
    }

    private func addModel(_ model: LocalModel) {
        let entry = item("\(model.engine.rawValue) · \(model.name) · \(MemoryMonitor.format(model.bytes))", enabled: true)
        let details = NSMenu()
        details.autoenablesItems = false
        if let pid = model.pid { details.addItem(item("PID: \(pid)")) }
        if let port = model.port { details.addItem(item("Port: \(port)")) }
        if let uptime = model.uptime { details.addItem(item("Uptime: \(uptime)")) }
        if let parameters = model.parameters { details.addItem(item("Parameters: \(parameters)")) }
        if let quantization = model.quantization { details.addItem(item("Quantization: \(quantization)")) }
        if let expiresAt = model.expiresAt {
            details.addItem(item("Expires: \(expiresAt.formatted(date: .abbreviated, time: .standard))"))
        }
        details.addItem(item("Memory: \(model.memorySource)"))
        details.addItem(.separator())

        let stop = item(model.actionTitle, action: #selector(stopModel(_:)), enabled: !actionInProgress && model.canStop)
        stop.representedObject = model
        details.addItem(stop)
        if model.canRestart {
            let restart = item("Restart", action: #selector(restartModel(_:)), enabled: !actionInProgress)
            restart.representedObject = model
            details.addItem(restart)
        }
        let copyModel = item("Copy Model Name", action: #selector(copy(_:)), enabled: model.modelName != nil)
        copyModel.representedObject = model.modelName
        details.addItem(copyModel)
        if let endpoint = model.endpoint {
            let copyEndpoint = item("Copy Endpoint URL", action: #selector(copy(_:)))
            copyEndpoint.representedObject = endpoint.absoluteString
            details.addItem(copyEndpoint)
        }
        entry.submenu = details
        menu.addItem(entry)
    }

    private func preferencesMenu() -> NSMenu {
        let preferences = NSMenu()
        preferences.autoenablesItems = false
        let poll = item("Poll Interval", enabled: true)
        let choices = NSMenu()
        choices.autoenablesItems = false
        for seconds in intervals {
            let choice = item("\(seconds)s", action: #selector(setInterval(_:)))
            choice.tag = seconds
            choice.state = interval == seconds ? .on : .off
            choices.addItem(choice)
        }
        poll.submenu = choices
        preferences.addItem(poll)

        let ram = item("Show RAM in Menu Bar", action: #selector(toggleRAM))
        ram.state = showRAM ? .on : .off
        preferences.addItem(ram)

        let loginStatus = SMAppService.mainApp.status
        let login = item("Launch at Login", action: #selector(toggleLogin), enabled: loginStatus != .notFound)
        login.state = loginStatus == .enabled ? .on : loginStatus == .requiresApproval ? .mixed : .off
        preferences.addItem(login)
        if loginStatus == .requiresApproval {
            preferences.addItem(item("Open Login Items Settings", action: #selector(openLoginSettings)))
        }
        return preferences
    }

    private func item(_ title: String, action: Selector? = nil, key: String = "", enabled: Bool? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled ?? (action != nil)
        return item
    }

    @objc private func setInterval(_ sender: NSMenuItem) {
        defaults.set(sender.tag, forKey: "pollInterval")
        startPolling()
    }

    @objc private func toggleRAM() {
        defaults.set(!showRAM, forKey: "showRAM")
        updateButton()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        actionError = nil
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            actionError = "Launch at Login: \(error.localizedDescription)"
        }
    }

    @objc private func openLoginSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    @objc private func copy(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func stopModel(_ sender: NSMenuItem) {
        guard let model = sender.representedObject as? LocalModel else { return }
        perform(on: [model], restarting: false)
    }

    @objc private func restartModel(_ sender: NSMenuItem) {
        guard let model = sender.representedObject as? LocalModel else { return }
        perform(on: [model], restarting: true)
    }

    @objc private func unloadAll() {
        perform(on: snapshot?.models.filter(\.canStop) ?? [], restarting: false)
    }

    private func perform(on models: [LocalModel], restarting: Bool) {
        guard !actionInProgress, !models.isEmpty else { return }
        actionInProgress = true
        actionError = nil
        if !isMenuOpen { rebuildMenu() }
        Task {
            var failures: [String] = []
            for model in models {
                do {
                    if restarting {
                        try await detector.restart(model)
                    } else {
                        try await detector.stop(model)
                    }
                } catch {
                    failures.append("\(model.name): \(error.localizedDescription)")
                }
            }
            let previousRefresh = refreshing
            await previousRefresh?.value
            actionError = failures.first.map { failures.count > 1 ? "\(failures.count) actions failed. \($0)" : $0 }
            actionInProgress = false
            refresh()
        }
    }

    @objc private func quit() { NSApplication.shared.terminate(nil) }
}
