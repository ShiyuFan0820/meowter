// 菜单栏显示 Claude 用量：「会话% · 本周%」。只给本机用。
// 凭证来自 Claude Code 存在钥匙串里的登录（claude auth login），通过 /usr/bin/security 读写，
// 这样不会弹钥匙串授权框，也和 CLI 共用同一份登录。
import AppKit

let service = ProcessInfo.processInfo.environment["CUB_SERVICE"] ?? "Claude Code-credentials"  // 环境变量仅供测试出错状态
let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
let tokenURL = URL(string: "https://platform.claude.com/v1/oauth/token")!
let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"  // Claude Code 的公开 client id
let loginHint = "Signed out of Claude Code"

struct Fail: Error { let msg: String }

func security(_ args: [String], stdin: String? = nil) -> (ok: Bool, out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = args
    let out = Pipe(), inp = Pipe()
    p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = inp
    guard (try? p.run()) != nil else { return (false, "") }
    if let s = stdin { inp.fileHandleForWriting.write(Data(s.utf8)) }
    inp.fileHandleForWriting.closeFile()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus == 0, String(decoding: data, as: UTF8.self))
}

func loadCreds() throws -> [String: Any] {
    let r = security(["find-generic-password", "-s", service, "-w"])
    guard r.ok, let obj = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
          obj["claudeAiOauth"] is [String: Any] else { throw Fail(msg: loginHint) }
    return obj
}

// 密文走 stdin（-i），不出现在进程参数里；-U 原地更新，保留其它字段（如 mcpOAuth）
func saveCreds(_ creds: [String: Any]) throws {
    let hex = try JSONSerialization.data(withJSONObject: creds).map { String(format: "%02x", $0) }.joined()
    let cmd = "add-generic-password -U -a \"\(NSUserName())\" -s \"\(service)\" -X \"\(hex)\"\n"
    guard security(["-i"], stdin: cmd).ok else { throw Fail(msg: "Couldn't save the refreshed sign-in to Keychain") }
}

func http(_ req: URLRequest) async throws -> (Int, [String: Any]) {
    var req = req
    req.timeoutInterval = 20
    guard let (data, resp) = try? await URLSession.shared.data(for: req) else { throw Fail(msg: "Network error - will retry") }
    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    return ((resp as? HTTPURLResponse)?.statusCode ?? 0, json)
}

func accessToken(forceRefresh: Bool = false) async throws -> String {
    var creds = try loadCreds()  // 每次重读：CLI 可能刚刷新过
    var oauth = creds["claudeAiOauth"] as! [String: Any]
    let expires = ((oauth["expiresAt"] as? NSNumber)?.doubleValue ?? 0) / 1000
    if !forceRefresh, expires > Date().timeIntervalSince1970 + 300, let t = oauth["accessToken"] as? String { return t }

    guard let refresh = oauth["refreshToken"] as? String else { throw Fail(msg: loginHint) }
    var req = URLRequest(url: tokenURL)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONSerialization.data(withJSONObject:
        ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
    let (code, json) = try await http(req)
    guard code == 200, let token = json["access_token"] as? String else {
        throw Fail(msg: (400...403).contains(code) ? loginHint : "Sign-in refresh failed (HTTP \(code))")
    }
    let now = Date().timeIntervalSince1970
    oauth["accessToken"] = token
    if let r = json["refresh_token"] as? String { oauth["refreshToken"] = r }
    oauth["expiresAt"] = Int((now + ((json["expires_in"] as? NSNumber)?.doubleValue ?? 3600)) * 1000)
    if let s = (json["refresh_token_expires_in"] as? NSNumber)?.doubleValue {
        oauth["refreshTokenExpiresAt"] = Int((now + s) * 1000)
    }
    creds["claudeAiOauth"] = oauth
    try saveCreds(creds)  // 刷新令牌是一次性的，必须写回，否则登录就丢了
    return token
}

func fetchUsage() async throws -> [String: Any] {
    func get(_ token: String) async throws -> (Int, [String: Any]) {
        var req = URLRequest(url: usageURL)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        return try await http(req)
    }
    var (code, json) = try await get(try await accessToken())
    if code == 401 { (code, json) = try await get(try await accessToken(forceRefresh: true)) }
    guard code == 200 else { throw Fail(msg: code == 401 ? loginHint : "Usage API returned HTTP \(code)") }
    return json
}

struct Limit {
    let pct: Int
    let resets: Date?
    init(_ any: Any?) {
        let d = any as? [String: Any]
        pct = Int(((d?["utilization"] as? NSNumber)?.doubleValue ?? 0).rounded())
        // 接口给的是带微秒的 ISO 时间，去掉小数秒再解析
        let s = (d?["resets_at"] as? String)?.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        resets = s.flatMap { ISO8601DateFormatter().date(from: $0) }
    }
    func line(_ name: String, _ fmt: String) -> String {
        guard let resets else { return "\(name) \(pct)%" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US"); f.dateFormat = fmt
        return "\(name) \(pct)% · resets \(f.string(from: resets))"
    }
}

// 菜单栏上的「墨水色」：浅色菜单栏纯黑、深色菜单栏纯白，跟系统图标（如 Thaw 的墨镜）一样实。
// 不用 labelColor：它带透明度，画出来是灰的。
// 不在 Claude 里时（猫生气）改成浅灰。
let barInk = NSColor(name: nil) { ap in
    let dark = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let front = MainActor.assumeIsolated { claudeFront }
    if front { return dark ? .white : .black }
    return dark ? NSColor(white: 0.55, alpha: 1) : NSColor(white: 0.6, alpha: 1)
}

// 小猫生气：用户正在用的程序不是 Claude 时，猫头上冒 💢。
let claudeBundleIDs: Set<String> = ["com.anthropic.claudefordesktop"]
@MainActor var claudeFront = true

// 另外，接了多块屏时，真按钮只在「正在用的那块屏」的菜单栏上；其它屏上显示的是系统给按钮拍的快照
// （画进位图）。所以画进位图 = 这块屏被冷落了 → 猫也生气。
final class CatView: NSView {
    var calm = false  // 浮窗里的猫：浮窗本身就画进位图，不能拿这个判断屏幕是否被冷落
    override func draw(_ dirtyRect: NSRect) {
        let otherScreen = !calm && (NSGraphicsContext.current?.cgContext.width ?? 0) > 0
        let angry = otherScreen || !MainActor.assumeIsolated { claudeFront }
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular).applying(.init(paletteColors: [barInk]))
        guard let cat = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
        cat.draw(at: NSPoint(x: 0, y: (bounds.height - cat.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
        if angry {
            ("💢" as NSString).draw(at: NSPoint(x: cat.size.width - 9, y: bounds.height / 2 + 1), withAttributes: [.font: NSFont.systemFont(ofSize: 9)])
        }
    }
}

// 兜底浮窗：macOS 27 上菜单栏管理器 Thaw 开着时，系统会把它没排进去的图标收起来（按钮窗口高度变 0）。
// 这时小猫改成自己在菜单栏上、刘海右边画一个小浮窗，不经过系统的菜单栏排位，Thaw 管不到它。
// 图标一恢复正常（比如 Thaw 退出），浮窗就收起来，回到普通菜单栏图标。
final class Floater: NSPanel {
    let button = NSButton()
    let cat = CatView()
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]  // 不进全屏 App 的空间
        hidesOnDeactivate = false
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.focusRingType = .none
        cat.calm = true
        cat.autoresizingMask = [.height, .maxXMargin]
        button.addSubview(cat)
        contentView = button
    }
    override var canBecomeKey: Bool { false }

    // rightEdge：小猫右边要贴着的位置（Thaw 墨镜图标的左边）；拿不到就放在刘海右边紧挨着
    func place(image: NSImage, rightEdge: CGFloat?) {
        button.image = image
        guard let screen = NSScreen.screens.first(where: { $0.auxiliaryTopRightArea != nil }) ?? NSScreen.main else { return }
        let f = screen.frame
        let barH = max(24, f.maxY - screen.visibleFrame.maxY)  // 菜单栏高度（刘海屏约 33-38）
        let w = image.size.width + 8
        let notchRight = (screen.auxiliaryTopRightArea?.minX ?? f.midX + 100) + 10
        let x = rightEdge.map { max(notchRight, $0 - w - 4) } ?? notchRight
        setFrame(NSRect(x: x, y: f.maxY - barH, width: w, height: barH), display: true)
        cat.frame = NSRect(x: 4, y: 0, width: 22, height: barH)
    }
}

// 抢在 Thaw 前面接住点在浮窗上的鼠标：Thaw 会截走菜单栏「空白处」的点击去展开它的隐藏栏，
// 而浮窗在它眼里就是空白，所以不先接住的话，点小猫弹出来的是 Thaw 的栏。
func clickTapCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    let app = Unmanaged<App>.fromOpaque(info).takeUnretainedValue()
    let handled = MainActor.assumeIsolated { app.handleTap(type, event) }
    return handled ? nil : Unmanaged.passUnretained(event)
}

@MainActor final class App: NSObject, NSApplicationDelegate {
    var clickTap: CFMachPort?
    var swallowUp = false

    // 返回 true 表示这下点击是我们的，吞掉不往下传
    func handleTap(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let clickTap { CGEvent.tapEnable(tap: clickTap, enable: true) }
            return false
        }
        if type == .leftMouseUp, swallowUp { swallowUp = false; return true }
        guard type == .leftMouseDown, let h = NSScreen.screens.first?.frame.height else { return false }
        let p = event.location  // 左上角为原点
        let cocoa = NSPoint(x: p.x, y: h - p.y)
        if floater.isVisible, floater.frame.contains(cocoa) {
            swallowUp = true
            DispatchQueue.main.async { self.floaterClicked() }
            return true
        }
        return false
    }

    func installClickTap() {
        guard clickTap == nil, AXIsProcessTrusted() else { return }
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(mask), callback: clickTapCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        clickTap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var limits: (session: Limit, week: Limit)?
    var updated: Date?
    let floater = Floater()
    var statusCat: CatView?

    // 切到别的程序就生气，切回 Claude 就消气；点小猫自己弹菜单时不算
    func updateMood(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let front = claudeBundleIDs.contains(app.bundleIdentifier ?? "")
        guard front != claudeFront else { return }
        claudeFront = front
        statusCat?.needsDisplay = true
        floater.cat.needsDisplay = true
        render(error: lastError)  // 数字也跟着变色
    }

    // Thaw 在运行吗？（正常模式和它的「恢复」窗口都算）
    var thawRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.stonerl.Thaw" }
    }

    // Thaw 用的是 Standard 隐藏法吗？只有 Standard 会接管整条菜单栏、让系统不画小猫；
    // Native 只关掉被选中藏起来的程序，小猫可以照常当普通菜单栏图标。
    var thawTakesOverBar: Bool {
        guard thawRunning else { return false }
        return !(UserDefaults(suiteName: "com.stonerl.Thaw")?.bool(forKey: "EnableNativeAppHiding") ?? false)
    }

    // 读 Thaw 自己的菜单栏图标（墨镜和隐藏区分界线）：最左那个的 x，以及隐藏区是不是收着。
    // 墨镜收着时是实心（描述里带 "filled"），展开时是空心。需要小工具有「辅助功能」权限，没有就返回 nil。
    func thawBar() -> (minX: CGFloat, collapsed: Bool)? {
        guard AXIsProcessTrusted(),
              let thaw = NSRunningApplication.runningApplications(withBundleIdentifier: "com.stonerl.Thaw").first else { return nil }
        let ax = AXUIElementCreateApplication(thaw.processIdentifier)
        var bar: CFTypeRef?, kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXExtrasMenuBarAttribute as CFString, &bar) == .success,
              AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids) == .success,
              let items = kids as? [AXUIElement], !items.isEmpty else { return nil }
        var minX = CGFloat.infinity, collapsed = true, sawIcon = false
        for el in items {
            var v: CFTypeRef?, d: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &v) == .success, let v {
                var p = CGPoint.zero
                AXValueGetValue(v as! AXValue, .cgPoint, &p)
                minX = min(minX, p.x)
            }
            if AXUIElementCopyAttributeValue(el, kAXDescriptionAttribute as CFString, &d) == .success,
               let desc = d as? String, desc.lowercased().contains("sunglasses") {
                sawIcon = true
                collapsed = desc.lowercased().contains("filled")
            }
        }
        if !sawIcon { collapsed = true }  // 用户换了 Thaw 图标就判断不了展开，当作收着
        return minX.isFinite ? (minX, collapsed) : nil
    }

    var askedForAccess = false
    var lastTrusted: Bool?
    var thawLeft: CGFloat?           // Thaw 图标最左边的 x（墨镜在它右边约 40 点宽）
    var suppressUntil = Date.distantPast

    // 有程序全屏吗？（屏幕上有一个普通窗口铺满整块屏）全屏时系统菜单栏藏起来了，小猫也得让开。
    func fullScreenActive() -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.auxiliaryTopRightArea != nil }) ?? NSScreen.main,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let f = screen.frame
        return list.contains { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            // 刘海屏全屏时窗口不盖刘海那一条：宽度铺满、底边到底、顶边在最上面 50 点以内
            let y = b["Y"] ?? 999, h = b["Height"] ?? 0
            return abs((b["Width"] ?? 0) - f.width) < 1 && abs(y + h - f.height) < 1 && y < 50
        }
    }

    // 点墨镜、点菜单栏空白处、在菜单栏上滚动，都会让 Thaw 展开隐藏区。
    // 等它展开完再让开就晚了（会叠在一起），所以一看到这些动作就立刻让开，确认收起后再回来。
    func menuBarEvent(_ type: NSEvent.EventType) {
        guard thawRunning, floater.isVisible else { return }
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) else { return }
        let barH = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        guard p.y >= screen.frame.maxY - barH, !floater.frame.contains(p) else { return }
        let onThawOrEmpty = p.x < (thawLeft ?? floater.frame.maxX) + 44
        if type == .scrollWheel || onThawOrEmpty {
            suppressUntil = Date().addingTimeInterval(1.2)
            floater.orderOut(nil)
        }
    }

    // macOS 27 上 Thaw 开着时，系统会悄悄不画它没排进去的图标，而且不告诉 App（位置看着正常，实际没画）。
    // 所以只要 Thaw 在跑，就干脆不进系统菜单栏排队，改用浮窗自己画；Thaw 退出就变回普通菜单栏图标。
    // 另外按钮窗口高度变 0 也算被收起（第一次见到的那种被藏法）。
    func syncFloater() {
        guard let img = item.button?.image else { return }
        let collapsed = (item.button?.window?.frame.height ?? 0) < 1
        let takeover = thawTakesOverBar
        let useFloater = takeover || (item.isVisible && collapsed)
        if item.isVisible == takeover { item.isVisible = !takeover }
        // 第一次遇到 Thaw 且没有辅助功能权限：请系统弹一次授权提示（由用户自己点）
        if thawRunning && !askedForAccess && !AXIsProcessTrusted() {
            askedForAccess = true
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
        let trusted = AXIsProcessTrusted()
        if trusted != lastTrusted {
            lastTrusted = trusted
            let dir = NSHomeDirectory() + "/Library/Application Support/claude-usage-bar"
            try? "\(Date()) accessibility=\(trusted)\n".write(toFile: dir + "/status.txt", atomically: true, encoding: .utf8)
        }
        if thawRunning { installClickTap() }
        let thaw = thawRunning ? thawBar() : nil
        if let x = thaw?.minX { thawLeft = x }
        // 隐藏区展开时，展开的图标会一直铺到刘海，没地方放小猫，先让开，收起后回来
        if useFloater && (thaw?.collapsed ?? true) && Date() >= suppressUntil && !fullScreenActive() {
            floater.appearance = item.button?.effectiveAppearance  // 跟菜单栏的深浅色走
            floater.place(image: img, rightEdge: thaw?.minX)
            if !floater.isVisible { floater.orderFrontRegardless() }
        } else if floater.isVisible {
            floater.orderOut(nil)
        }
    }



    @objc func syncSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.syncFloater() }
    }

    @objc func floaterClicked() {
        guard let menu = item.menu else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: floater.button)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        // SF Symbol 是模板图，会跟随菜单栏深浅色；想换图标改这个名字即可
        // 透明占位图只负责留出位置，猫由 CatView 自己画（这样才能分屏画不同表情）
        if let b = item.button {
            b.image = NSImage(size: NSSize(width: 15, height: 16))
            b.imagePosition = .imageLeading
            let cat = CatView(frame: NSRect(x: 0, y: 0, width: 22, height: b.bounds.height))
            cat.autoresizingMask = [.height, .maxXMargin]
            b.addSubview(cat)
            statusCat = cat
        }
        updateMood(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in self.updateMood(app) }
        }
        floater.button.target = self
        floater.button.action = #selector(floaterClicked)
        render(error: nil)
        refresh()
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in Task { @MainActor in self.refresh() } }
        // Thaw 开关、换屏时马上切换；另外每秒看一眼（跟上 Thaw 隐藏区的展开/收起）
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { _ in Task { @MainActor in self.syncFloater() } }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { e in
            let t = e.type
            Task { @MainActor in self.menuBarEvent(t) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(syncSoon),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(syncSoon), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc func refresh() {
        Task {
            do {
                let u = try await fetchUsage()
                limits = (Limit(u["five_hour"]), Limit(u["seven_day"]))
                updated = Date()
                render(error: nil)
            } catch { render(error: (error as? Fail)?.msg ?? "\(error)") }
        }
    }

    // 一键修复登录：后台跑 CLI 的登录，它会自己弹浏览器，授权完成后自动刷新
    var login: Process?
    @objc func signIn() {
        login?.terminate()
        let p = Process()
        // launchd 启动的进程没有 nvm 的 PATH，直接按常见安装位置找 claude
        let home = NSHomeDirectory(), fm = FileManager.default
        let nvm = ((try? fm.contentsOfDirectory(atPath: home + "/.nvm/versions/node")) ?? []).sorted().reversed()
            .map { home + "/.nvm/versions/node/\($0)/bin/claude" }
        let paths = [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"] + nvm
        guard let cli = paths.first(where: fm.isExecutableFile(atPath:)) else {
            return render(error: "Claude CLI not found - run: npm i -g @anthropic-ai/claude-code")
        }
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = ["auth", "login"]
        p.standardInput = Pipe()  // stdin 保持打开，CLI 才会一直等浏览器回调
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in Task { @MainActor in self.refresh() } }
        try? p.run()
        login = p
    }

    var lastError: String?
    func render(error: String?) {
        lastError = error
        let font = NSFont.systemFont(ofSize: 12, weight: .regular, width: .condensed)  // 窄体，省菜单栏位置
        let title = NSMutableAttributedString()
        func add(_ s: String, _ color: NSColor) {
            title.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]))
        }
        func color(_ pct: Int) -> NSColor { pct >= 80 ? .systemRed : barInk }
        if let l = limits {
            add("\(l.session.pct)%", color(l.session.pct)); add("\u{2009}/\u{2009}", barInk); add("\(l.week.pct)%", color(l.week.pct))
            if error != nil { add(" !", .systemOrange) }  // 数字是旧的
        } else {
            add(error == nil ? "…" : "Claude !", error == nil ? barInk : .systemOrange)
        }
        // 文字画进图片，按钮标题留空：菜单栏管理器 Thaw 用图标窗口的标题认图标，
        // 标题跟着百分比变，它就把这个图标当成丢了（stranded）而不显示。
        if let b = item.button {
            let ts = title.size()
            let lead: CGFloat = 21  // 给小猫留的位置（猫图标宽 19，再空 2 点）
            let img = NSImage(size: NSSize(width: lead + ceil(ts.width), height: 16), flipped: false) { rect in
                title.draw(at: NSPoint(x: lead, y: (rect.height - ts.height) / 2))
                return true
            }
            b.title = ""
            b.attributedTitle = NSAttributedString(string: "")
            b.imagePosition = .imageOnly
            b.image = img
            item.length = img.size.width + 8  // 自己定宽度：系统自动算会在右边多留一截，猫和右边图标显得离得远
            // 按钮会在图片两边留边、把图片居中；小猫要跟着图片的起点，不然猫和数字之间会多出一截空
            DispatchQueue.main.async {
                self.statusCat?.frame.origin.x = max(0, floor((b.bounds.width - img.size.width) / 2))
            }
        }

        let menu = NSMenu()
        if let l = limits {
            menu.addItem(withTitle: l.session.line("Session", "HH:mm"), action: nil, keyEquivalent: "")
            menu.addItem(withTitle: l.week.line("Week", "EEE, MMM d HH:mm"), action: nil, keyEquivalent: "")
        }
        if let error {
            menu.addItem(withTitle: error, action: nil, keyEquivalent: "")
            if error == loginHint {
                menu.addItem(withTitle: "Sign In to Claude…", action: #selector(signIn), keyEquivalent: "").target = self
            }
        }
        if let updated {
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            menu.addItem(withTitle: "Updated \(f.string(from: updated))", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Refresh Now", action: #selector(refresh), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        syncFloater()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)  // 只在菜单栏，不进 Dock
    app.run()
}
