import AudioToolbox
import CoreAudio
import Foundation

// MARK: - Config

struct Config: Codable {
    var maxVolume: Int
    var limitHeadphoneJack: Bool
    var limitBuiltInSpeakers: Bool
    var logPath: String
    var checkIntervalFallbackSeconds: Double

    static let headphoneJackSubstrings = ["Headphones", "Headphone Port"]
    static let builtInSpeakerSubstrings = ["MacBook Pro Speakers", "MacBook Air Speakers", "Built-in Speakers"]

    var limitedDeviceSubstrings: [String] {
        var result: [String] = []
        if limitHeadphoneJack { result += Config.headphoneJackSubstrings }
        if limitBuiltInSpeakers { result += Config.builtInSpeakerSubstrings }
        return result
    }

    var enabledDeviceDescription: String {
        var parts: [String] = []
        if limitHeadphoneJack { parts.append("Headphone Jack") }
        if limitBuiltInSpeakers { parts.append("MacBook Speakers") }
        return parts.isEmpty ? "none" : parts.joined(separator: ", ")
    }

    static let `default` = Config(
        maxVolume: 50,
        limitHeadphoneJack: true,
        limitBuiltInSpeakers: false,
        logPath: "~/Library/Logs/volume-nanny.log",
        checkIntervalFallbackSeconds: 5
    )

    static let defaultPath = "~/.config/volume-nanny/config.json"

    static func load(from path: String) -> Config {
        let expanded = (path as NSString).expandingTildeInPath
        guard let data = FileManager.default.contents(atPath: expanded) else {
            log("No config found at \(expanded), using defaults")
            return .default
        }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            log("Failed to parse config at \(expanded): \(error). Using defaults")
            return .default
        }
    }

    func save(to path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        let dir = (expanded as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: URL(fileURLWithPath: expanded), options: .atomic)
    }
}

// MARK: - Logging

var logFileHandle: FileHandle?

func setupLogging(path: String) {
    let expanded = (path as NSString).expandingTildeInPath
    let dir = (expanded as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: expanded) {
        FileManager.default.createFile(atPath: expanded, contents: nil)
    }
    logFileHandle = FileHandle(forWritingAtPath: expanded)
    logFileHandle?.seekToEndOfFile()
}

func log(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = "[\(formatter.string(from: Date()))] \(message)\n"
    FileHandle.standardOutput.write(line.data(using: .utf8)!)
    if let data = line.data(using: .utf8) {
        logFileHandle?.write(data)
    }
}

// MARK: - CoreAudio helpers

func getDefaultOutputDevice() -> AudioDeviceID? {
    var deviceID = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: 0
    )
    let status = AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID
    )
    guard status == noErr else { return nil }
    return deviceID
}

func getDeviceName(_ deviceID: AudioDeviceID) -> String? {
    var name: CFString = "" as CFString
    var size = UInt32(MemoryLayout<CFString?>.size)
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioObjectPropertyName,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: 0
    )
    let status = withUnsafeMutablePointer(to: &name) { ptr -> OSStatus in
        AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, ptr)
    }
    guard status == noErr else { return nil }
    return name as String
}

func getAllOutputDevices() -> [(id: AudioDeviceID, name: String)] {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: 0
    )
    var size = UInt32(0)
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else {
        return []
    }
    let count = Int(size) / MemoryLayout<AudioDeviceID>.size
    var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceIDs) == noErr else {
        return []
    }

    var result: [(AudioDeviceID, String)] = []
    for id in deviceIDs {
        var streamAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 0
        )
        var streamSize = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &streamAddress, 0, nil, &streamSize) == noErr, streamSize > 0 else {
            continue // not an output-capable device
        }
        if let name = getDeviceName(id) {
            result.append((id, name))
        }
    }
    return result
}

// The property that actually mirrors "system volume" (what the keyboard keys,
// menu bar slider, and `osascript ... output volume` all read/write) is the
// device's virtual master volume, not necessarily the raw per-channel scalar.
// We listen on both: virtual master when available (the reliable, primary
// signal), and per-channel scalars as a fallback for devices that lack it.
func volumeListenAddresses(for deviceID: AudioDeviceID) -> [AudioObjectPropertyAddress] {
    var addresses: [AudioObjectPropertyAddress] = []

    var virtualMasterAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: 0
    )
    if AudioObjectHasProperty(deviceID, &virtualMasterAddress) {
        addresses.append(virtualMasterAddress)
    }

    for element: UInt32 in [0, 1, 2] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        if AudioObjectHasProperty(deviceID, &address) {
            addresses.append(address)
        }
    }
    return addresses
}

// MARK: - Volume get/set (delegated to osascript for parity with system UI/keys)

func getSystemVolume() -> Int? {
    let output = runShell("/usr/bin/osascript", ["-e", "output volume of (get volume settings)"])
    return output.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
}

func setSystemVolume(_ value: Int) {
    _ = runShell("/usr/bin/osascript", ["-e", "set volume output volume \(value)"])
}

@discardableResult
func runShell(_ launchPath: String, _ args: [String]) -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: launchPath)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        log("Failed to run \(launchPath): \(error)")
        return nil
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(data: data, encoding: .utf8)
}

// MARK: - Daemon state (for UI observers)

struct DaemonState {
    var deviceName: String
    var isLimitedDevice: Bool
    var isEnabled: Bool
    var currentVolume: Int?
    var maxVolume: Int
    var lastCappedAt: Date?
}

protocol VolumeLimiterDaemonDelegate: AnyObject {
    func daemon(_ daemon: VolumeLimiterDaemon, didUpdateState state: DaemonState)
}

// MARK: - Daemon

final class VolumeLimiterDaemon {
    private(set) var config: Config
    private let configPath: String
    weak var delegate: VolumeLimiterDaemonDelegate?

    var isEnabled = true {
        didSet {
            workQueue.async { [weak self] in self?.enforceIfNeeded(reason: "limiting re-enabled") }
        }
    }

    // All CoreAudio callbacks, the fallback timer, and UI-triggered setters
    // serialize on this queue so they never race on `config`/`currentDeviceID`,
    // and so a slider drag on the main thread never blocks on a shell-out.
    private let workQueue = DispatchQueue(label: "com.user.volumenanny.daemon", qos: .userInitiated)

    private var currentDeviceID: AudioDeviceID?
    private var attachedVolumeAddresses: [AudioObjectPropertyAddress] = []
    private let volumeListenerBlock: AudioObjectPropertyListenerBlock
    private var fallbackTimer: DispatchSourceTimer?

    init(config: Config, configPath: String) {
        self.config = config
        self.configPath = configPath
        var enforceRef: (() -> Void)?
        self.volumeListenerBlock = { _, _ in
            enforceRef?()
        }
        enforceRef = { [weak self] in self?.enforceIfNeeded(reason: "volume changed") }
    }

    func start() {
        log("Starting Volume Nanny (max volume: \(config.maxVolume), limited devices: \(config.enabledDeviceDescription))")
        addDefaultDeviceListener()
        startFallbackTimer()
        workQueue.async { [weak self] in self?.handleDeviceChange() }
    }

    // MARK: Live config updates (from the menu bar UI)

    func setMaxVolume(_ value: Int) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let clamped = max(0, min(100, value))
            guard clamped != self.config.maxVolume else { return }
            self.config.maxVolume = clamped
            self.persistConfig()
            self.enforceIfNeeded(reason: "max volume changed to \(clamped)")
        }
    }

    func setLimitHeadphoneJack(_ enabled: Bool) {
        workQueue.async { [weak self] in
            guard let self else { return }
            self.config.limitHeadphoneJack = enabled
            self.persistConfig()
            log("Headphone jack limiting \(enabled ? "enabled" : "disabled")")
            self.enforceIfNeeded(reason: "headphone jack limiting toggled")
        }
    }

    func setLimitBuiltInSpeakers(_ enabled: Bool) {
        workQueue.async { [weak self] in
            guard let self else { return }
            self.config.limitBuiltInSpeakers = enabled
            self.persistConfig()
            log("MacBook speaker limiting \(enabled ? "enabled" : "disabled")")
            self.enforceIfNeeded(reason: "speaker limiting toggled")
        }
    }

    private func persistConfig() {
        config.save(to: configPath)
    }

    // CoreAudio listeners can occasionally miss a callback around sleep/wake;
    // this timer is a cheap safety net, not the primary trigger.
    private func startFallbackTimer() {
        let timer = DispatchSource.makeTimerSource(queue: workQueue)
        timer.schedule(deadline: .now() + config.checkIntervalFallbackSeconds, repeating: config.checkIntervalFallbackSeconds)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if getDefaultOutputDevice() != self.currentDeviceID {
                self.handleDeviceChange()
            } else {
                self.enforceIfNeeded(reason: "periodic check")
            }
        }
        timer.resume()
        fallbackTimer = timer
    }

    private func addDefaultDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0
        )
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, workQueue
        ) { [weak self] _, _ in
            self?.handleDeviceChange()
        }
        if status != noErr {
            log("Warning: failed to register default-output-device listener (status \(status))")
        }
    }

    private func handleDeviceChange() {
        detachVolumeListener()

        guard let deviceID = getDefaultOutputDevice() else {
            log("Could not read default output device")
            return
        }
        currentDeviceID = deviceID
        let name = getDeviceName(deviceID) ?? "Unknown device"
        log("Default output device: \(name)")

        attachVolumeListener(to: deviceID)
        enforceIfNeeded(reason: "device switched to \(name)")
    }

    private func attachVolumeListener(to deviceID: AudioDeviceID) {
        let addresses = volumeListenAddresses(for: deviceID)
        for var address in addresses {
            let status = AudioObjectAddPropertyListenerBlock(deviceID, &address, workQueue, volumeListenerBlock)
            if status == noErr {
                attachedVolumeAddresses.append(address)
            }
        }
        if addresses.isEmpty {
            log("Warning: device exposes no volume property to watch; relying on device-switch events only")
        }
    }

    private func detachVolumeListener() {
        guard let deviceID = currentDeviceID else { return }
        for var address in attachedVolumeAddresses {
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, workQueue, volumeListenerBlock)
        }
        attachedVolumeAddresses.removeAll()
    }

    private func isLimitedDevice(_ name: String) -> Bool {
        config.limitedDeviceSubstrings.contains { name.localizedCaseInsensitiveContains($0) }
    }

    private func enforceIfNeeded(reason: String) {
        guard let deviceID = currentDeviceID, let name = getDeviceName(deviceID) else { return }
        let limited = isLimitedDevice(name)
        let volume = getSystemVolume()
        var lastCappedAt: Date?

        if isEnabled, limited, let volume, volume > config.maxVolume {
            log("Capping volume on \(name): \(volume) -> \(config.maxVolume) (\(reason))")
            setSystemVolume(config.maxVolume)
            lastCappedAt = Date()
        }

        delegate?.daemon(self, didUpdateState: DaemonState(
            deviceName: name,
            isLimitedDevice: limited,
            isEnabled: isEnabled,
            currentVolume: getSystemVolume(),
            maxVolume: config.maxVolume,
            lastCappedAt: lastCappedAt
        ))
    }
}
