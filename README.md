# NetSpeed

A tiny menu bar network meter for macOS, built only with Apple's own frameworks (no third-party code).

- Menu bar: one value like `↓10KB/s`, whichever direction is busier, updated every 2 seconds; fixed, compact width so nearby icons never shift
- Click: data used Today and This Month; a Hotspot row appears while on iPhone Personal Hotspot
- Keeps only the last 31 days of usage; older days are deleted automatically
- Runs as a background service (LaunchAgent), not an app: starts at login, restarts itself
- Bottom row of the menu: **Mac Health Alerts** checkbox and **Reset Usage…**, side by side. The checkbox turns the Mac Health project on or off (✓ = running; it stays hidden until something runs high)

## Accuracy notes

- Counts Wi-Fi, Ethernet and USB tethering (`en*`); skips VPN tunnels, AirDrop/iPhone Mirroring links and loopback
- macOS gives apps 32-bit byte counters that wrap at 4 GB; wraps are handled, and a counter reset (e.g. USB tethering replugged) is never mistaken for a wrap
- Data moved while the Mac sleeps is still counted
- Hotspot = connections macOS marks "expensive" (iPhone Personal Hotspot over Wi-Fi or USB)

## Files

| File | What it is |
|---|---|
| `main.swift` | All the code |
| `Info.plist` | App bundle settings (no Dock icon) |
| `build.sh` | Builds and (re)installs the service |
| `uninstall.sh` | Removes it (`--data` also deletes usage history) |

## Commands

```bash
./build.sh            # rebuild + restart after editing main.swift
./uninstall.sh        # remove the service
./uninstall.sh --data # remove it and its usage history
```

Installed copy: `~/Library/Application Support/NetSpeed.noindex/NetSpeed.app` (`.noindex` keeps it out of Spotlight, like a system component)
Service: `~/Library/LaunchAgents/local.netspeed.menubar.plist`
Usage data: `defaults read local.netspeed.menubar`

## Signing

Built with the self-signed **Claude Projects Code Signing** certificate (login keychain), so the app's identity stays the same across rebuilds and macOS keeps its permissions. Without the certificate, `build.sh` falls back to ad-hoc signing.
