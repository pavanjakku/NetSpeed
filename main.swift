// NetSpeed — a tiny menu bar network monitor built only with Apple frameworks.
// Shows live download or upload speed (whichever is busier); click it for data usage totals.

import Cocoa
import Network

// MARK: - Reading interface byte counters

struct Counters {
    var down: UInt64
    var up: UInt64
}

/// Sums 64-bit byte counters of physical network interfaces (en0 Wi-Fi, Ethernet, USB tethering…).
/// Loopback, VPN tunnels (utun) and AirDrop/Continuity links (awdl, llw) are skipped,
/// so traffic isn't double-counted and iPhone Mirroring doesn't inflate the numbers.
func readCounters() -> [String: Counters]? {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
    var len = 0
    guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: len)
    guard sysctl(&mib, UInt32(mib.count), &buf, &len, nil, 0) == 0 else { return nil }

    var result: [String: Counters] = [:]
    buf.withUnsafeBytes { raw in
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= len {
            let hdr = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
            let msgLen = Int(hdr.ifm_msglen)
            if msgLen == 0 { break }
            if Int32(hdr.ifm_type) == RTM_IFINFO2,
               offset + MemoryLayout<if_msghdr2>.size <= len {
                let m2 = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var nameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                if let p = if_indextoname(UInt32(m2.ifm_index), &nameBuf) {
                    let name = String(cString: p)
                    if name.hasPrefix("en") {
                        result[name] = Counters(down: m2.ifm_data.ifi_ibytes,
                                                up: m2.ifm_data.ifi_obytes)
                    }
                }
            }
            offset += msgLen
        }
    }
    return result
}

/// Bytes moved between two readings of one counter. macOS may hand apps 32-bit counters
/// that wrap at 4 GB. A drop is only treated as a wrap if the bytes it implies could really
/// have moved in that time (`maxWrapBytes`); otherwise the interface was reset (e.g. USB
/// tethering replugged) and nothing is counted. Normal increases are never capped.
func counterDelta(_ prev: UInt64, _ cur: UInt64, maxWrapBytes: UInt64) -> UInt64 {
    if cur >= prev { return cur - prev }
    let wrap: UInt64 = 1 << 32
    guard prev < wrap && cur < wrap else { return 0 }
    let delta = cur + wrap - prev
    return delta <= maxWrapBytes ? delta : 0
}

/// Total bytes moved across all interfaces between two snapshots `seconds` apart.
func totalDelta(_ prev: [String: Counters], _ cur: [String: Counters],
                seconds: Double) -> (down: Double, up: Double) {
    // 2.5 Gbit/s: faster than Mac Wi-Fi manages in practice.
    let maxWrapBytes = UInt64(max(seconds, 1) * 312_500_000)
    var d: UInt64 = 0, u: UInt64 = 0
    for (name, c) in cur {
        guard let p = prev[name] else { continue }   // new interface: start counting next tick
        d &+= counterDelta(p.down, c.down, maxWrapBytes: maxWrapBytes)
        u &+= counterDelta(p.up, c.up, maxWrapBytes: maxWrapBytes)
    }
    return (Double(d), Double(u))
}

// MARK: - Usage storage (per day, kept in UserDefaults)

final class UsageStore {
    private let key = "dailyUsage"            // ["yyyy-MM-dd": [down, up]]
    private let hotspotKey = "dailyHotspotUsage"   // same shape, only traffic while on iPhone hotspot
    private(set) var daily: [String: [Double]]
    private(set) var hotspotDaily: [String: [Double]]
    private let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    init() {
        daily = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        hotspotDaily = UserDefaults.standard.dictionary(forKey: hotspotKey) as? [String: [Double]] ?? [:]
        save()   // drops anything older than one month straight away
    }

    func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }

    func add(down: Double, up: Double, hotspot: Bool, on date: Date = Date()) {
        let k = dayKey(date)
        var v = daily[k] ?? [0, 0]
        v[0] += down
        v[1] += up
        daily[k] = v
        if hotspot {
            var h = hotspotDaily[k] ?? [0, 0]
            h[0] += down
            h[1] += up
            hotspotDaily[k] = h
        }
    }

    func day(_ offset: Int) -> (Double, Double) {
        guard let day = Calendar.current.date(byAdding: .day, value: -offset, to: Date()),
              let v = daily[dayKey(day)] else { return (0, 0) }
        return (v[0], v[1])
    }

    func thisMonth(hotspotOnly: Bool = false) -> (Double, Double) {
        let prefix = String(dayKey(Date()).prefix(7))   // "yyyy-MM"
        var d = 0.0, u = 0.0
        for (k, v) in (hotspotOnly ? hotspotDaily : daily) where k.hasPrefix(prefix) { d += v[0]; u += v[1] }
        return (d, u)
    }

    /// Keeps only the last 31 days (always covers the whole current month); deletes older days.
    func pruneOld(now: Date = Date()) {
        guard let cutoffDate = Calendar.current.date(byAdding: .day, value: -31, to: now) else { return }
        let cutoff = dayKey(cutoffDate)        // "yyyy-MM-dd" strings sort by date
        daily = daily.filter { $0.key >= cutoff }
        hotspotDaily = hotspotDaily.filter { $0.key >= cutoff }
    }

    func save() {
        pruneOld()
        UserDefaults.standard.set(daily, forKey: key)
        UserDefaults.standard.set(hotspotDaily, forKey: hotspotKey)
    }

    func reset() {
        daily = [:]
        hotspotDaily = [:]
        save()
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let store = UsageStore()
    private var last: [String: Counters]?
    private var lastTime = Date()
    private var ticks = 0

    private let menu = NSMenu()
    private var usageItems: [NSMenuItem] = []
    private var hotspotItem: NSMenuItem!
    private var controlsItem: NSMenuItem!
    private var healthCheckbox: NSButton!

    /// macOS marks iPhone Personal Hotspot (Wi-Fi or USB) as an "expensive" connection.
    private let pathMonitor = NWPathMonitor()
    private var isHotspot = false

    /// The menu bar's own font with its normal digits, exactly like the weather and clock.
    private let barFont = NSFont.menuBarFont(ofSize: 0)
    private let unitFont = NSFont.systemFont(ofSize: 9, weight: .medium)
    /// A little space between the number and the small unit ("↓10 KB/s").
    private let unitGap: CGFloat = 2

    /// Just wide enough for the widest possible title ("↓999MB/s"), so the item never changes size.
    private lazy var fixedWidth: CGFloat = {
        let widest = ["↓999KB/s", "↑999KB/s", "↓999MB/s", "↓888KB/s", "↑888MB/s"].map { sample -> CGFloat in
            let digits = String(sample.dropLast(4)), unit = String(sample.suffix(4))
            let s = NSMutableAttributedString(string: digits, attributes: [.font: barFont])
            s.addAttribute(.kern, value: unitGap, range: NSRange(location: s.length - 1, length: 1))
            s.append(NSAttributedString(string: unit, attributes: [.font: unitFont]))
            return s.size().width
        }.max() ?? 70
        return ceil(widest) + 4
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.length = fixedWidth
        setTitle(down: 0, up: 0)

        buildMenu()
        statusItem.menu = menu

        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isHotspot = path.status == .satisfied && path.isExpensive
                if self?.isMenuOpen == true { self?.refreshMenu() }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "netspeed.path"))

        last = readCounters()
        lastTime = Date()
        let timer = Timer(timeInterval: 2.0, target: self, selector: #selector(tick),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)   // keeps updating while the menu is open
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.save()
    }

    /// Shows one value like "↓10KB/s": whichever direction is busier right now,
    /// with the unit in a smaller font.
    private func setTitle(down: Double, up: Double) {
        let isUp = up > down
        let (number, unit) = compactSpeed(isUp ? up : down)
        let para = NSMutableParagraphStyle()
        para.alignment = .left        // arrow stays put; any spare room is on the right
        let title = NSMutableAttributedString(
            string: (isUp ? "↑" : "↓") + number, attributes: [.font: barFont, .paragraphStyle: para])
        title.addAttribute(.kern, value: unitGap, range: NSRange(location: title.length - 1, length: 1))
        title.append(NSAttributedString(
            string: unit, attributes: [.font: unitFont, .paragraphStyle: para]))
        statusItem.button?.attributedTitle = title
    }

    /// "10" + "KB/s", "1.2" + "MB/s", "250" + "MB/s".
    private func compactSpeed(_ bytesPerSecond: Double) -> (String, String) {
        var value = max(0, bytesPerSecond) / 1000
        var unit = "KB/s"
        for next in ["MB/s", "GB/s"] where value >= 999.5 {
            value /= 1000
            unit = next
        }
        let number = (unit != "KB/s" && value < 9.95)
            ? String(format: "%.1f", value)
            : String(format: "%.0f", value)
        return (number, unit)
    }

    @objc private func tick() {
        let now = Date()
        guard let current = readCounters() else { return }
        defer { last = current; lastTime = now }
        guard let prev = last else { return }

        let elapsed = max(now.timeIntervalSince(lastTime), 0.001)
        let (dDown, dUp) = totalDelta(prev, current, seconds: elapsed)

        // Always count the bytes, even after sleep or a long pause (Power Nap, iCloud sync…).
        store.add(down: dDown, up: dUp, hotspot: isHotspot, on: now)

        // After a long gap, an average speed would be meaningless, so show 0 for that tick.
        if elapsed < 10 {
            setTitle(down: dDown / elapsed, up: dUp / elapsed)
        } else {
            setTitle(down: 0, up: 0)
        }

        if menu.highlightedItem != nil || isMenuOpen { refreshMenu() }
        ticks += 1
        if ticks % 15 == 0 { store.save() }   // every ~30 s
    }

    // MARK: Menu

    private var isMenuOpen = false

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "Network Usage", action: nil, keyEquivalent: "")
        header.isEnabled = false
        header.attributedTitle = NSAttributedString(
            string: "Network Usage", attributes: [.font: barFont, .foregroundColor: NSColor.secondaryLabelColor])
        menu.addItem(header)

        for _ in 0..<2 {
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.isEnabled = true
            menu.addItem(item)
            usageItems.append(item)
        }

        hotspotItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        hotspotItem.isEnabled = true
        hotspotItem.isHidden = true
        menu.addItem(hotspotItem)

        menu.addItem(.separator())
        // One row: [✓ Mac Health Alerts]            [Reset Usage…]
        healthCheckbox = NSButton(checkboxWithTitle: "Mac Health Alerts", target: self,
                                  action: #selector(healthCheckboxClicked))
        healthCheckbox.font = barFont
        let resetButton = NSButton(title: "", target: self, action: #selector(resetClicked))
        resetButton.isBordered = false
        resetButton.attributedTitle = NSAttributedString(string: "Reset Usage…", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.labelColor])   // white in dark mode, black in light mode

        let row = NSStackView(views: [healthCheckbox, NSView(), resetButton])
        row.orientation = .horizontal
        row.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 12)
        row.frame = NSRect(x: 0, y: 0, width: 310, height: 26)
        row.autoresizingMask = [.width]
        controlsItem = NSMenuItem()
        controlsItem.view = row
        menu.addItem(controlsItem)
    }

    private func usageLine(_ label: String, _ v: (Double, Double)) -> NSAttributedString {
        // Same look as the menu bar item: 13 pt digits, a little space, then a small 9 pt unit ("↓1.2 GB").
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .left, location: 90),
                         NSTextTab(textAlignment: .left, location: 160),
                         NSTextTab(textAlignment: .left, location: 230)]
        let line = NSMutableAttributedString(
            string: label, attributes: [.font: barFont, .paragraphStyle: para])
        for (arrow, bytes) in [("↓", v.0), ("↑", v.1), ("Σ", v.0 + v.1)] {
            let (number, unit) = compactBytes(bytes)
            let num = NSMutableAttributedString(string: "\t\(arrow)\(number)",
                                                attributes: [.font: barFont, .paragraphStyle: para])
            num.addAttribute(.kern, value: unitGap, range: NSRange(location: num.length - 1, length: 1))   // gap before the unit only
            line.append(num)
            line.append(NSAttributedString(string: unit,
                                           attributes: [.font: unitFont, .paragraphStyle: para]))
        }
        return line
    }

    /// "850" + "MB", "1.2" + "GB", "42" + "GB" — same number style as the speed.
    private func compactBytes(_ bytes: Double) -> (String, String) {
        var value = max(0, bytes) / 1000
        var unit = "KB"
        for next in ["MB", "GB", "TB"] where value >= 999.5 {
            value /= 1000
            unit = next
        }
        let number = (unit != "KB" && value < 9.95)
            ? String(format: "%.1f", value)
            : String(format: "%.0f", value)
        return (number, unit)
    }

    private func refreshMenu() {
        let rows: [(String, (Double, Double))] = [
            ("Today", store.day(0)),
            ("This Month", store.thisMonth()),
        ]
        for (item, row) in zip(usageItems, rows) {
            item.attributedTitle = usageLine(row.0, row.1)
        }
        healthCheckbox.isHidden = !FileManager.default.fileExists(atPath: macHealthPlist)
        healthCheckbox.state = isMacHealthRunning ? .on : .off
        hotspotItem.isHidden = !isHotspot
        if isHotspot {
            hotspotItem.attributedTitle = usageLine("Hotspot", store.thisMonth(hotspotOnly: true))
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        refreshMenu()
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
    }

    // MARK: Mac Health on/off switch (separate project in ~/Claude Projects/MacHealth)

    private let macHealthLabel = "local.machealth.menubar"
    private var macHealthPlist: String {
        NSHomeDirectory() + "/Library/LaunchAgents/\(macHealthLabel).plist"
    }
    private var isMacHealthRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: macHealthLabel).isEmpty
    }

    private func launchctl(_ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    @objc private func healthCheckboxClicked() {
        menu.cancelTracking()
        toggleMacHealth()
    }

    @objc private func resetClicked() {
        menu.cancelTracking()
        DispatchQueue.main.async { self.resetUsage() }   // show the alert after the menu has closed
    }

    private func toggleMacHealth() {
        let domain = "gui/\(getuid())"
        if isMacHealthRunning {
            launchctl(["disable", "\(domain)/\(macHealthLabel)"])
            launchctl(["bootout", "\(domain)/\(macHealthLabel)"])
        } else {
            launchctl(["enable", "\(domain)/\(macHealthLabel)"])
            launchctl(["bootstrap", domain, macHealthPlist])   // fails harmlessly if already loaded
            launchctl(["kickstart", "\(domain)/\(macHealthLabel)"])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refreshMenu() }
    }

    private func resetUsage() {
        let alert = NSAlert()
        alert.messageText = "Reset all usage data?"
        alert.informativeText = "This clears every saved daily total. It can't be undone."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            store.reset()
            refreshMenu()
        }
    }
}

signal(SIGTERM, SIG_IGN)
let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termSource.setEventHandler { NSApp.terminate(nil) }   // launchd stop/logout: save totals first
termSource.resume()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only: no Dock icon, no app menu
app.run()
