# NetSpeed

A tiny menu bar network meter for macOS, built only with Apple's own frameworks (no third-party code).

- Menu bar: one value like `↓10KB/s`, whichever direction is busier, updated every 2 seconds; fixed, compact width so nearby icons never shift
- Click: data used Today and This Month; a Hotspot row appears while on iPhone Personal Hotspot
- Keeps only the last 31 days of usage; older days are deleted automatically
- Runs as a background service (LaunchAgent), not an app: starts at login, restarts itself
- Bottom row of the menu: **Mac Health Alerts** checkbox and **Reset Usage…**, side by side. The checkbox turns the Mac Health project on or off (✓ = running; it stays hidden until something runs high)

<p align="center">
  <img src="docs/menubar.png" width="56" alt="NetSpeed in the menu bar showing an upload speed of 39 KB/s"><br>
  <em>In the menu bar: the busier direction, here uploading at 39 KB/s</em>
</p>

## At a glance

- **What it is:** a menu bar meter showing your live download or upload speed, whichever is busier.
- **Data use:** click it for Today and This Month, plus a Hotspot row while on an iPhone's Personal Hotspot.
- **Small and steady:** fixed width so nearby menu bar icons never jump; updates every 2 seconds; keeps only 31 days of history.
- **Also:** its menu has the on/off switch for Mac Health.
- Built only with Apple's frameworks, one source file, runs on Apple chip and Intel Macs.

## Requirements

- A Mac with **macOS 26 Tahoe or later**: Apple chip (M1 and newer) or Intel. One universal app runs on both.
- Apple's free **Command Line Tools**, to build it (no full Xcode needed). Check with `xcode-select -p`; if that prints an error, install them with `xcode-select --install` and click Install.
- Nothing else: no Homebrew, no third-party code. Everything is built from the source in this repository on your own Mac.

## Install, step by step

1. Open **Terminal** (Applications → Utilities → Terminal).
2. Make sure the Command Line Tools are there (see Requirements):
   ```bash
   xcode-select -p || xcode-select --install
   ```
3. Download this project:
   ```bash
   git clone https://github.com/pavanjakku/NetSpeed.git
   cd NetSpeed
   ```
   (No git? On this repository's GitHub page click **Code → Download ZIP**, double-click the zip, then `cd` into the unzipped folder.)
4. Build and install it:
   ```bash
   ./build.sh
   ```
   **The first time** you build any of Island, NetSpeed or MacHealth on a Mac, it makes a signing certificate for your Mac ("Claude Projects Code Signing", in your login keychain; the three share it). macOS then shows a box saying *codesign wants to sign using key "Claude Projects Code Signing"*: **type your Mac's login password and click Always Allow.** You won't be asked again, and with it macOS keeps the permissions you give the app across updates. (Clicking Deny is fine too: the app is then signed without it and works the same, but macOS may ask for its permissions again after each update.)

   This compiles `main.swift` for Apple chips and Intel, copies the app to `~/Library/Application Support/NetSpeed.noindex/`, and installs a background service (`~/Library/LaunchAgents/local.netspeed.menubar.plist`) that starts it now and at every login, and restarts it if it ever quits. It ends with `Installed and started local.netspeed.menubar`.
5. Look at the right side of the menu bar: a speed like `↓10KB/s` appears. Click it for today's and this month's data use.

That's it. There is no Dock icon and nothing in Applications or Launchpad: it runs like a built-in part of macOS.

`./uninstall.sh --data` also deletes the saved usage history.

### Update to a newer version

```bash
cd NetSpeed
git pull
./build.sh
```

### Remove it

```bash
./uninstall.sh
```

---

**Everything below is the full detail: how each part behaves, why, and how it was tested.**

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

`build.sh` signs the app with **Claude Projects Code Signing**, a self-signed certificate in the login keychain shared by Island, NetSpeed and MacHealth, so the app's identity stays the same across rebuilds and macOS keeps its permissions. If the Mac doesn't have it yet, `signing.sh` makes it on the first build: a 10-year code-signing certificate created with the Mac's own `openssl`, imported into the login keychain for `codesign` only; the temporary files are deleted at once, so the private key exists only in the keychain and never leaves the Mac. macOS then asks once for the login password to let `codesign` use it. If that's refused or anything fails, `build.sh` falls back to ad-hoc signing. To remove the certificate: Keychain Access → login → My Certificates → Claude Projects Code Signing → Delete.

## Every Mac

One universal app for Apple chips and Intel, macOS 26 Tahoe or later (`build.sh` builds both and joins them with `lipo`; `MIN` there must match `LSMinimumSystemVersion` in Info.plist).

## Licence

MIT: free to use, change and share, keeping the copyright notice. See [LICENSE](LICENSE).
