import Cocoa
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, VolumeLimiterDaemonDelegate {
    private var statusItem: NSStatusItem!
    private var daemon: VolumeLimiterDaemon!
    private var menu: NSMenu!

    private var deviceItem: NSMenuItem!
    private var statusLineItem: NSMenuItem!
    private var sliderLabel: NSTextField!
    private var slider: NSSlider!
    private var enabledItem: NSMenuItem!
    private var jackItem: NSMenuItem!
    private var speakersItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var maxVolumeDebounceWorkItem: DispatchWorkItem?

    private let configPath = (ProcessInfo.processInfo.environment["VN_CONFIG_PATH"]) ?? Config.defaultPath

    private static func menuBarIcon(dimmed: Bool) -> NSImage? {
        guard let path = Bundle.main.path(forResource: "MenuBarIcon", ofType: "png"),
              let base = NSImage(contentsOfFile: path) else { return nil }
        base.size = NSSize(width: 18, height: 18)
        base.isTemplate = true
        guard dimmed else { return base }

        let dimmedImage = NSImage(size: base.size)
        dimmedImage.lockFocus()
        base.draw(in: NSRect(origin: .zero, size: base.size), from: .zero, operation: .sourceOver, fraction: 0.4)
        dimmedImage.unlockFocus()
        dimmedImage.isTemplate = true
        return dimmedImage
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = Config.load(from: configPath)
        setupLogging(path: config.logPath)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.menuBarIcon(dimmed: false)

        daemon = VolumeLimiterDaemon(config: config, configPath: configPath)
        daemon.delegate = self

        buildMenu()
        statusItem.menu = menu

        daemon.start()
        registerLoginItemIfNeeded()
        refreshToggleStates()
    }

    // MARK: - Login item

    private func registerLoginItemIfNeeded() {
        if SMAppService.mainApp.status == .notRegistered {
            do {
                try SMAppService.mainApp.register()
                log("Registered as login item")
            } catch {
                log("Failed to register as login item: \(error)")
            }
        }
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            log("Failed to toggle login item: \(error)")
        }
        refreshToggleStates()
    }

    // MARK: - Menu construction (built once; labels updated in place afterward)

    private func buildMenu() {
        menu = NSMenu()

        deviceItem = disabledItem("Output: —")
        menu.addItem(deviceItem)
        statusLineItem = disabledItem("—")
        menu.addItem(statusLineItem)

        menu.addItem(.separator())
        menu.addItem(makeSliderItem())

        menu.addItem(.separator())
        enabledItem = checkboxItem("Limiting Enabled", action: #selector(toggleEnabled))
        menu.addItem(enabledItem)

        menu.addItem(.separator())
        menu.addItem(disabledItem("Limit these outputs:"))
        jackItem = checkboxItem("Headphone Jack", action: #selector(toggleHeadphoneJack))
        menu.addItem(jackItem)
        speakersItem = checkboxItem("MacBook Speakers", action: #selector(toggleBuiltInSpeakers))
        menu.addItem(speakersItem)

        menu.addItem(.separator())
        loginItem = checkboxItem("Start at Login", action: #selector(toggleLoginItem))
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(actionItem("Reveal Log", action: #selector(revealLog)))
        menu.addItem(.separator())
        menu.addItem(actionItem("Quit", action: #selector(quit), keyEquivalent: "q"))
    }

    private func makeSliderItem() -> NSMenuItem {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 52))

        sliderLabel = NSTextField(labelWithString: "Max Volume: \(daemon.config.maxVolume)")
        sliderLabel.frame = NSRect(x: 18, y: 32, width: 184, height: 16)
        sliderLabel.font = NSFont.menuFont(ofSize: 12)
        container.addSubview(sliderLabel)

        slider = NSSlider(value: Double(daemon.config.maxVolume), minValue: 0, maxValue: 100, target: self, action: #selector(sliderChanged(_:)))
        slider.isContinuous = true
        // Steps of 10 — snappier to use, and avoids firing a shell-out on every
        // pixel of drag movement.
        slider.numberOfTickMarks = 11
        slider.allowsTickMarkValuesOnly = true
        slider.tickMarkPosition = .below
        slider.frame = NSRect(x: 18, y: 4, width: 184, height: 24)
        container.addSubview(slider)

        let item = NSMenuItem()
        item.view = container
        return item
    }

    private func checkboxItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func actionItem(_ title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func refreshToggleStates() {
        enabledItem.state = daemon.isEnabled ? .on : .off
        jackItem.state = daemon.config.limitHeadphoneJack ? .on : .off
        speakersItem.state = daemon.config.limitBuiltInSpeakers ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func statusLine(for state: DaemonState) -> String {
        if !state.isEnabled { return "Limiting paused" }
        if state.isLimitedDevice { return "Limiting active (cap \(state.maxVolume))" }
        return "Not a limited device"
    }

    // MARK: - Actions

    @objc private func sliderChanged(_ sender: NSSlider) {
        let value = Int(sender.doubleValue.rounded())
        sliderLabel.stringValue = "Max Volume: \(value)"

        // Debounce the actual enforcement (disk write + osascript calls).
        // Each tick during a drag was queuing its own slow async pass; those
        // resolved late and out of order, each one yanking the slider back
        // to a stale value. Only commit once the drag settles for 1s.
        maxVolumeDebounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.daemon.setMaxVolume(value)
        }
        maxVolumeDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: workItem)
    }

    @objc private func toggleEnabled() {
        daemon.isEnabled.toggle()
        refreshToggleStates()
    }

    @objc private func toggleHeadphoneJack() {
        // Config mutation now happens off the main thread (see workQueue in
        // VolumeLimiterDaemon), so flip the checkbox from its own last-known
        // state rather than reading daemon.config back immediately — that
        // read could race the in-flight write and show the stale value.
        let newValue = jackItem.state != .on
        jackItem.state = newValue ? .on : .off
        daemon.setLimitHeadphoneJack(newValue)
    }

    @objc private func toggleBuiltInSpeakers() {
        let newValue = speakersItem.state != .on
        speakersItem.state = newValue ? .on : .off
        daemon.setLimitBuiltInSpeakers(newValue)
    }

    @objc private func revealLog() {
        let expanded = (daemon.config.logPath as NSString).expandingTildeInPath
        NSWorkspace.shared.selectFile(expanded, inFileViewerRootedAtPath: "")
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - VolumeLimiterDaemonDelegate

    func daemon(_ daemon: VolumeLimiterDaemon, didUpdateState state: DaemonState) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.deviceItem.title = "Output: \(state.deviceName)"
            self.statusLineItem.title = self.statusLine(for: state)
            self.sliderLabel.stringValue = "Max Volume: \(state.maxVolume)"
            if Int(self.slider.doubleValue) != state.maxVolume {
                self.slider.doubleValue = Double(state.maxVolume)
            }
            self.statusItem.button?.image = Self.menuBarIcon(dimmed: !state.isEnabled)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
