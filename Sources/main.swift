import Foundation

let configPathEnv = ProcessInfo.processInfo.environment["VN_CONFIG_PATH"]
let arguments = CommandLine.arguments

if arguments.contains("--list-devices") {
    let devices = getAllOutputDevices()
    print("Available output devices:")
    for device in devices {
        print("  - \(device.name)")
    }
    exit(0)
}

if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    volume-nanny

    Usage:
      volume-nanny                 Run the daemon (event-driven, uses ~/.config/volume-nanny/config.json)
      volume-nanny --list-devices   Print available audio output device names
      volume-nanny --config <path>  Use a specific config file

    Env:
      VN_CONFIG_PATH   Overrides the config file path
    """)
    exit(0)
}

var configPath = configPathEnv ?? Config.defaultPath
if let flagIndex = arguments.firstIndex(of: "--config"), arguments.count > flagIndex + 1 {
    configPath = arguments[flagIndex + 1]
}

let config = Config.load(from: configPath)
setupLogging(path: config.logPath)

let daemon = VolumeLimiterDaemon(config: config, configPath: configPath)
daemon.start()

dispatchMain()
