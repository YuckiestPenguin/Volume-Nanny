# Volume Nanny

Caps system volume automatically when audio is routed through a specific
output device (e.g. the 3.5mm headphone jack), and leaves other outputs
uncapped. Aimed at parents who want to enforce a safe volume ceiling on a
laptop kids use — set the cap once, forget it. Ships as a menu bar app
(recommended) or a headless CLI daemon.

- **Event-driven, not polled.** Uses CoreAudio property listeners to react
  instantly to device switches and to volume changes — including keyboard
  volume keys — by listening on the device's virtual master volume (the same
  property the system volume HUD reads/writes), with per-channel scalars as
  a fallback for devices that don't expose it. A 5s check (configurable) is
  a safety net only, e.g. for the rare case a CoreAudio notification is
  missed around sleep/wake.
- **No hardcoded device name.** Matches by case-insensitive substring, so it
  works across Mac models that name the jack differently.
- **No external dependency.** Talks to CoreAudio directly.
- Menu bar app: a stepped slider (0-100 in increments of 10) for the cap —
  it applies ~1s after you stop dragging, not on every tick, so it stays
  smooth — checkboxes for which outputs it applies to (headphone jack /
  MacBook speakers), a pause toggle, and a login-item toggle.
- Config file, logging to `~/Library/Logs/volume-nanny.log`.

## Install (Homebrew)

```bash
brew tap yuckiestpenguin/volume-nanny
brew install --cask volume-nanny
```

See [homebrew-volume-nanny](https://github.com/YuckiestPenguin/homebrew-volume-nanny)
for details (including a `brew trust` step required on newer Homebrew
versions for third-party taps).

## Install (menu bar app, from source)

Requires Xcode Command Line Tools (`xcode-select --install`) to compile.

```bash
./scripts/install-app.sh
```

Builds `VolumeNanny.app`, installs it to `/Applications`, launches it, and
registers it as a login item (`SMAppService`) so it starts automatically at
login. Look for the icon in the menu bar — click it for the cap slider,
output checkboxes, and pause/login-item toggles.

If you'd previously installed the CLI-only `launchd` version
(`scripts/install.sh`), this script stops and removes that agent so there's
a single source of truth.

To rebuild after editing source: `./scripts/build-app.sh`, then relaunch, or
just re-run `./scripts/install-app.sh`.

## Install (headless CLI daemon)

For a lighter-weight setup without a menu bar icon:

```bash
./scripts/install.sh
```

Installs the CLI binary and a `launchd` agent
(`~/Library/LaunchAgents/com.user.volumenanny.plist`) that starts it at
login and restarts it if it exits. Change config by editing the file
directly (see below) and running:

```bash
launchctl kickstart -k gui/$(id -u)/com.user.volumenanny
```

Find your device's exact name:

```bash
"$HOME/Library/Application Support/VolumeNanny/volume-nanny" --list-devices
```

## Config

`~/.config/volume-nanny/config.json` — the menu bar app reads and writes
this file live as you use the slider/checkboxes; the CLI reads it once at
startup.

```json
{
  "maxVolume": 80,
  "limitHeadphoneJack": true,
  "limitBuiltInSpeakers": false,
  "logPath": "~/Library/Logs/volume-nanny.log",
  "checkIntervalFallbackSeconds": 5
}
```

- `maxVolume` — cap applied when a limited output is active and volume
  exceeds this value (0-100).
- `limitHeadphoneJack` / `limitBuiltInSpeakers` — which outputs the cap
  applies to (independently toggleable, matched by substring against the
  device name — e.g. `limitHeadphoneJack` matches "Headphones" or
  "Headphone Port").
- `logPath` — where the daemon logs.
- `checkIntervalFallbackSeconds` — interval for the safety-net check; not
  the primary trigger, so it can be left as-is.

## Uninstall

```bash
./scripts/uninstall.sh          # removes the CLI's launchd agent and binary, keeps config/logs
./scripts/uninstall.sh --purge  # also removes config and logs
```

For the menu bar app: click "Start at Login" in the menu to unregister it,
Quit from the menu, then delete `/Applications/VolumeNanny.app`.

## Troubleshooting

- Check `~/Library/Logs/volume-nanny.log` for device-switch and
  volume-cap events.
- Check `~/Library/Logs/volume-nanny.err.log` for crashes.
- `launchctl list | grep volumenanny` (CLI daemon only) to confirm the
  agent is loaded and see its last exit status.
