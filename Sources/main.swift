import Cocoa
import Network
import SystemConfiguration

#if !TEST && !UITEST
  import Sparkle
#endif

struct ProxyConfig {
  var mode = 0
  var address = ""
  var port = 0
  static let titles = ["跟随系统代理", "请求直连", "HTTP / HTTPS", "SOCKS5"]
  static func systemInfo() -> String {
    let config = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
    func on(_ key: String) -> Bool { (config[key] as? NSNumber)?.boolValue == true }
    var items = [String]()
    if on("ProxyAutoConfigEnable") || on("ProxyAutoDiscoveryEnable") { items.append("自动配置") }
    for key in ["HTTP", "HTTPS", "SOCKS"] where on(key + "Enable") {
      if let host = config[key + "Proxy"] as? String, let port = config[key + "Port"] as? NSNumber,
        !host.contains("@")
      {
        items.append("\(key) \(host):\(port)")
      }
    }
    return items.isEmpty ? "未检测到已启用的系统代理" : items.joined(separator: "  ·  ")
  }
  static func parse(_ mode: Int, _ text: String, _ portText: String) -> ProxyConfig? {
    guard titles.indices.contains(mode) else { return nil }
    if mode < 2 { return ProxyConfig(mode: mode) }
    let host = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
      (1...65535).contains(port), !host.isEmpty, host.utf8.count <= 253
    else { return nil }
    if host.contains(":") {
      let raw =
        host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
      var ip = in6_addr()
      guard inet_pton(AF_INET6, raw, &ip) == 1 else { return nil }
      return ProxyConfig(mode: mode, address: "[" + raw + "]", port: port)
    }
    if host.allSatisfy({ $0.isNumber || $0 == "." }) {
      var ip = in_addr()
      guard inet_pton(AF_INET, host, &ip) == 1 else { return nil }
    } else {
      guard
        host.components(separatedBy: ".").allSatisfy({
          $0.range(
            of: #"^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$"#, options: .regularExpression)
            != nil
        })
      else { return nil }
    }
    return ProxyConfig(mode: mode, address: host, port: port)
  }
  var summary: String {
    if mode == 0 { return "跟随系统代理  ·  " + Self.systemInfo() }
    if mode == 1 { return "请求直连  ·  NO_PROXY=*" }
    return Self.titles[mode] + "  ·  " + address + ":" + String(port)
  }
  func environment(_ source: [String: String]) -> [String: String] {
    let names = ["http_proxy", "https_proxy", "all_proxy", "no_proxy", "socks_proxy"]
    var env = source.filter { !names.contains($0.key.lowercased()) }
    func set(_ k: String, _ v: String) {
      env[k] = v
      env[k.uppercased()] = v
    }
    switch mode {
    case 1: set("no_proxy", "*")
    case 2:
      let url = "http://\(address):\(port)"
      set("http_proxy", url)
      set("https_proxy", url)
    case 3:
      let url = "socks5h://\(address):\(port)"
      set("all_proxy", url)
      set("http_proxy", url)
      set("https_proxy", url)
    default: break  // Leave PAC and system bypass rules to macOS.
    }
    return env
  }
}

let fm = FileManager.default
let dev = "/Applications/Xcode.app/Contents/Developer"
let tool = dev + "/usr/bin/xcodebuild"
func valid(_ url: URL) -> Bool {
  guard
    let a = try? url.resourceValues(forKeys: [
      .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
    ]), a.isSymbolicLink != true
  else { return false }
  switch url.pathExtension.lowercased() {
  case "exportedbundle": return a.isDirectory == true
  case "dmg": return a.isRegularFile == true
  default: return false
  }
}
func exportedURL(_ row: String, platform: String, folder: URL) -> URL? {
  let prefix = "Exported 'com.apple.CoreSimulator.SimRuntime." + platform + "-"
  guard row.hasPrefix(prefix), let mark = row.range(of: "' to ") else { return nil }
  let file = URL(fileURLWithPath: String(row[mark.upperBound...])).standardizedFileURL
  guard
    file.deletingLastPathComponent().resolvingSymlinksInPath().path
      == folder.resolvingSymlinksInPath().path
  else { return nil }
  return file
}
func checkedExport(_ file: URL, platform: String) -> Bool {
  guard valid(file) else { return false }
  func nonempty(_ url: URL) -> Bool {
    guard
      let a = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey,
      ])
    else { return false }
    return a.isRegularFile == true && a.isSymbolicLink != true && (a.fileSize ?? 0) > 0
  }
  if file.pathExtension.lowercased() == "dmg" { return nonempty(file) }
  func plist(_ path: String) -> [String: Any]? {
    guard let data = try? Data(contentsOf: file.appendingPathComponent(path)) else { return nil }
    return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
  }
  // MobileAsset uses platform identifiers that can differ from xcodebuild names.
  let assetNames = ["tvOS": ["appleTVOS", "tvOS"], "visionOS": ["xrOS", "visionOS"]]
  let allowed = (assetNames[platform] ?? [platform]).map {
    "com.apple.MobileAsset." + $0 + "SimulatorRuntime"
  }
  guard let meta = plist("ExportedMetadata.plist"),
    let identifier = meta["CFBundleIdentifier"] as? String, allowed.contains(identifier),
    let properties = meta["MobileAssetProperties"] as? [String: Any],
    let build = properties["Build"] as? String,
    let manifest = plist("Restore/BuildManifest.plist"),
    manifest["ProductBuildVersion"] as? String == build,
    plist("Restore/Restore.plist")?["ProductBuildVersion"] as? String == build,
    let identities = manifest["BuildIdentities"] as? [[String: Any]]
  else { return false }
  return identities.contains { identity in
    guard let parts = identity["Manifest"] as? [String: [String: Any]] else { return false }
    let paths = parts.values.compactMap { ($0["Info"] as? [String: Any])?["Path"] as? String }
    return paths.contains { $0.hasSuffix(".dmg") }
      && paths.allSatisfy {
        !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..")
          && nonempty(file.appendingPathComponent("Restore").appendingPathComponent($0))
      }
  }
}
func run(_ path: String, _ args: [String]) throws {
  let p = Process()
  let pipe = Pipe()
  p.executableURL = URL(fileURLWithPath: path)
  p.arguments = args
  p.standardError = pipe
  p.standardOutput = pipe
  try p.run()
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit()
  if p.terminationStatus != 0 {
    throw NSError(
      domain: "Runtime", code: Int(p.terminationStatus),
      userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self)])
  }
}
func stage(_ file: URL, _ dir: URL, _ i: Int) throws -> URL {
  let sub = dir.appendingPathComponent("item\(i)")
  try fm.createDirectory(at: sub, withIntermediateDirectories: false)
  let target = sub.appendingPathComponent(file.lastPathComponent)
  try run("/bin/cp", ["-cR", file.path, target.path])
  return target
}
func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
func commands(_ files: [URL], _ log: URL, _ tag: String, build: String = tool) -> String {
  var lines = [
    "export DEVELOPER_DIR=" + quote(dev), "{", "echo \(tag)init",
    quote(build) + " -runFirstLaunch || { echo \(tag)failed; exit 1; }",
  ]
  for (i, f) in files.enumerated() {
    lines += [
      "echo \(tag)start\(i)", quote(build) + " -importPlatform " + quote(f.path), "rc=$?",
      "printf '\\n\(tag)end\(i):%s\\n' \"$rc\"",
    ]
  }
  lines += [
    "} 2>&1 | /usr/bin/sudo -n -u '#\(getuid())' /usr/bin/tee -a " + quote(log.path) + " >/dev/null"
  ]
  return lines.joined(separator: "\n")
}
func authorize(_ cmd: String) throws {
  try run(
    "/usr/bin/osascript",
    [
      "-e", "on run argv", "-e", "do shell script (item 1 of argv) with administrator privileges",
      "-e", "end run", cmd,
    ])
}
func label(_ size: CGFloat, _ weight: NSFont.Weight) -> NSTextField {
  let v = NSTextField(labelWithString: "")
  v.font = .systemFont(ofSize: size, weight: weight)
  v.lineBreakMode = .byTruncatingMiddle
  return v
}
// Use the window's effective appearance even if the Dock has its own icon style.
final class RuntimeIconView: NSImageView {
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    refreshIcon()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    refreshIcon()
  }

  private func refreshIcon() {
    let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let name = dark ? "RuntimeHeader-Dark" : "RuntimeHeader-Default"
    image = Bundle.main.url(forResource: name, withExtension: "png")
      .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
  }
}

final class Installer: NSObject, NSApplicationDelegate, NSOpenSavePanelDelegate, NSWindowDelegate {
  var win: NSWindow!
  let title = label(21, .semibold), status = label(14, .medium), count = label(13, .regular),
    clock = label(13, .regular)
  let bar = NSProgressIndicator(), spin = NSProgressIndicator(), button = NSButton()
  var output = NSTextView()
  let tag = "R" + UUID().uuidString
  var files = [URL](), ready = [URL](), done = 0, ok = 0, busy = false
  var timer: Timer?, start = Date(), stream: FileHandle?, pending = Data()
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.activate(ignoringOtherApps: true)
    monitor.start(queue: .main)
    setupMenus()
    #if !TEST && !UITEST
      setupUpdates()
    #endif
    showHome()
  }
  let home = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 604, height: 600),
    styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
  let arch = NSPopUpButton(), pathLabel = label(13, .regular)
  var folder = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent(
    "XcodeComponents")
  var choices = [NSButton]()
  var downloads = [String]()
  var active: Process?, cancelled = false
  let stop = NSButton(), reveal = NSButton()
  var total: Int { downloads.isEmpty ? files.count : downloads.count }
  var proxy = ProxyConfig()
  let proxyMenu = NSPopUpButton(), hostField = NSTextField(), portField = NSTextField()
  let proxyInfo = label(12, .regular)
  var lastMode = 0
  var drafts = [Int: (String, String)]()
  @objc func switchProxy() {
    if lastMode >= 2 { drafts[lastMode] = (hostField.stringValue, portField.stringValue) }
    let mode = proxyMenu.indexOfSelectedItem
    lastMode = mode
    hostField.isHidden = mode < 2
    portField.isHidden = mode < 2
    proxyInfo.isHidden = mode >= 2
    if mode >= 2 {
      let d = UserDefaults.standard
      let pair =
        drafts[mode] ?? (
          d.string(forKey: "proxyHost\(mode)") ?? "127.0.0.1",
          d.string(forKey: "proxyPort\(mode)") ?? (mode == 2 ? "7890" : "7891")
        )
      hostField.stringValue = pair.0
      portField.stringValue = pair.1
    } else {
      proxyInfo.stringValue = mode == 0 ? "使用 macOS 网络设置和例外规则" : "向下载进程传入 NO_PROXY=*"
      proxyInfo.toolTip = mode == 0 ? ProxyConfig.systemInfo() : proxyInfo.stringValue
    }
  }
  func saveProxy() {
    let d = UserDefaults.standard
    d.set(proxy.mode, forKey: "proxyMode")
    if proxy.mode >= 2 {
      d.set(proxy.address, forKey: "proxyHost\(proxy.mode)")
      d.set(String(proxy.port), forKey: "proxyPort\(proxy.mode)")
    }
  }
  var menus = [NSPopUpButton]()
  var catalog: RuntimeCatalog?
  let catalogStatus = label(12, .regular)
  let refresh = NSButton()
  var sourceLabel = ""
  let cacheKey = "AppleSimulatorIndex2"
  var versionsByPlatform = [String: String]()
  @objc func togglePlatform() {
    for (i, b) in choices.enumerated() { menus[i].isEnabled = b.state == .on }
  }
  @objc func changeArchitecture() { rebuildMenus() }
  func localVersion(_ platform: String) -> String? {
    let sdk = [
      "iOS": "iPhoneSimulator", "watchOS": "WatchSimulator", "tvOS": "AppleTVSimulator",
      "visionOS": "XRSimulator",
    ]
    guard let n = sdk[platform],
      let data = try? Data(
        contentsOf: URL(
          fileURLWithPath: dev
            + "/Platforms/\(n).platform/Developer/SDKs/\(n).sdk/SDKSettings.plist")),
      let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let v = info["Version"] as? String,
      v.range(of: #"^[0-9]+(\.[0-9]+){0,2}$"#, options: .regularExpression) != nil
    else { return nil }
    return v
  }
  func rebuildMenus(preserve: Bool = false) {
    for (i, b) in choices.enumerated() {
      let menu = menus[i]
      let selected =
        menu.indexOfSelectedItem > 0 ? menu.selectedItem?.representedObject as? String : nil
      let entries = catalog?.versions(b.title, arch.indexOfSelectedItem) ?? []
      menu.removeAllItems()
      for (j, item) in entries.enumerated() {
        let suffix = item.preview ? " 预览" : (j == 0 ? " 最新" : "")
        menu.addItem(withTitle: item.version + suffix)
        menu.lastItem?.representedObject = item.version
      }
      if entries.isEmpty {
        if catalog == nil, let version = localVersion(b.title) {
          menu.addItem(withTitle: version + " SDK")
          menu.lastItem?.representedObject = version
        } else {
          menu.addItem(withTitle: "暂无版本")
        }
      }
      if preserve, let selected,
        let idx = menu.itemArray.firstIndex(where: { ($0.representedObject as? String) == selected }
        )
      {
        menu.selectItem(at: idx)
      } else {
        menu.selectItem(at: 0)
      }
      menu.toolTip = "\(b.title) · Apple 目录中有 \(entries.count) 个版本"
    }
    togglePlatform()
    catalogStatus.stringValue = sourceLabel
  }
  @objc func loadCatalog() {
    refresh.isEnabled = false
    catalogStatus.stringValue = "正在读取 Apple 版本目录…"
    let req = URLRequest(
      url: RuntimeCatalog.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
      let payload = (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
      let parsed = payload.flatMap(RuntimeCatalog.init)
      DispatchQueue.main.async {
        guard let self else { return }
        self.refresh.isEnabled = true
        if let parsed, let payload {
          let keep = self.catalog != nil
          self.catalog = parsed
          UserDefaults.standard.set(payload, forKey: self.cacheKey)
          self.sourceLabel = "Apple 目录已更新 · 各平台默认选最新版本"
          self.rebuildMenus(preserve: keep)
        } else {
          self.sourceLabel = self.catalog == nil ? "目录不可用，显示本机 SDK 版本" : "刷新失败，正在使用上次的版本目录"
          self.catalogStatus.stringValue = self.sourceLabel
        }
        self.catalogStatus.toolTip =
          error?.localizedDescription ?? RuntimeCatalog.endpoint.absoluteString
      }
    }.resume()
  }
  func showHome() {
    home.title = "RuntimeKit"
    home.delegate = self
    home.isReleasedWhenClosed = false
    func put(_ v: NSView, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
      v.frame = NSRect(x: x, y: y, width: w, height: h)
      home.contentView!.addSubview(v)
    }
    func text(
      _ str: String, _ x: Int, _ y: Int, _ w: Int, _ size: CGFloat = 13,
      _ weight: NSFont.Weight = .regular
    ) {
      let v = label(size, weight)
      v.stringValue = str
      put(v, x, y, w, Int(size) + 10)
    }
    put(RuntimeIconView(), 25, 513, 60, 60)
    text("RuntimeKit", 103, 542, 300, 22, .semibold)
    text("从 Apple 下载，或导入本地安装包", 104, 514, 310)
    let imp = NSButton(title: "导入本地包…", target: self, action: #selector(pickLocal))
    imp.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
    imp.imagePosition = .imageLeading
    put(imp, 429, 520, 153, 40)
    let rule = NSBox()
    rule.boxType = .separator
    put(rule, 28, 493, 548, 1)
    text("下载平台", 29, 450, 88, 14, .semibold)
    text("系统版本", 29, 411, 88, 14, .semibold)
    for (i, name) in RuntimeCatalog.platforms.enumerated() {
      let b = NSButton(checkboxWithTitle: name, target: self, action: #selector(togglePlatform))
      b.state = i == 0 ? .on : .off
      choices.append(b)
      let x = 119 + i * 116
      put(b, x + 5, 452, 108, 22)
      let menu = NSPopUpButton()
      menus.append(menu)
      put(menu, x, 406, 114, 32)
    }
    catalogStatus.textColor = .secondaryLabelColor
    put(catalogStatus, 125, 373, 352, 23)
    refresh.title = "刷新"
    refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
    refresh.imagePosition = .imageLeading
    refresh.bezelStyle = .rounded
    refresh.target = self
    refresh.action = #selector(loadCatalog)
    put(refresh, 481, 368, 101, 35)
    text("架构", 29, 316, 88, 14, .semibold)
    arch.addItems(withTitles: ["自动选择", "Apple 芯片 (arm64)", "通用 (universal)"])
    arch.target = self
    arch.action = #selector(changeArchitecture)
    put(arch, 118, 312, 205, 32)
    directOnly.toolTip = "仅使用 Apple 提供的旧版 DMG 直链，不支持时不启动系统下载。"
    put(directOnly, 344, 315, 237, 26)
    #if !UITEST
      if let data = UserDefaults.standard.data(forKey: cacheKey) { catalog = RuntimeCatalog(data) }
    #endif
    rebuildMenus()
    #if !UITEST
      loadCatalog()
    #endif
    text("保存位置", 29, 263, 88, 14, .semibold)
    put(pathLabel, 125, 263, 346, 23)
    refreshPath()
    put(NSButton(title: "更改…", target: self, action: #selector(changeFolder)), 474, 257, 107, 35)
    text("下载代理", 29, 206, 88, 14, .semibold)
    proxyMenu.addItems(withTitles: ProxyConfig.titles)
    let saved = UserDefaults.standard.integer(forKey: "proxyMode")
    if ProxyConfig.titles.indices.contains(saved) { proxyMenu.selectItem(at: saved) }
    proxyMenu.target = self
    proxyMenu.action = #selector(switchProxy)
    put(proxyMenu, 118, 201, 174, 32)
    hostField.placeholderString = "主机名或 IP 地址"
    hostField.toolTip = "代理主机，不含协议、端口或密码"
    portField.placeholderString = "端口"
    portField.toolTip = "代理端口（1–65535）"
    hostField.bezelStyle = .roundedBezel
    portField.bezelStyle = .roundedBezel
    put(hostField, 300, 205, 187, 26)
    put(portField, 494, 205, 81, 26)
    put(proxyInfo, 300, 204, 276, 23)
    proxyInfo.textColor = .secondaryLabelColor
    switchProxy()
    let scope = NSTextField(wrappingLabelWithString: "代理设置仅作用于下载进程。Apple 后台服务可能仍使用系统网络设置。")
    scope.textColor = .secondaryLabelColor
    scope.font = .systemFont(ofSize: 12)
    put(scope, 30, 155, 548, 36)
    let hint = NSTextField(
      wrappingLabelWithString:
        "系统托管下载停止队列后可能继续传输。勾选「仅可中断的 DMG」可避免系统后台下载，仅支持部分旧版，遇到登录限制将停止。")
    hint.textColor = .secondaryLabelColor
    hint.font = .systemFont(ofSize: 13)
    put(hint, 30, 79, 544, 67)
    let start = NSButton(title: "开始下载", target: self, action: #selector(startDownloads))
    start.keyEquivalent = "\r"
    put(start, 447, 20, 137, 39)
    let updates = NSButton(title: "检查更新…", target: self, action: #selector(checkForUpdates))
    updates.image = NSImage(
      systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
    updates.imagePosition = .imageLeading
    updates.toolTip = "检查 RuntimeKit 应用更新"
    put(updates, 20, 20, 139, 39)
    home.center()
    home.initialFirstResponder = start
    #if !UITEST
      home.makeKeyAndOrderFront(nil)
    #endif
  }
  func refreshPath() {
    pathLabel.stringValue = folder.path
    pathLabel.toolTip = folder.path
  }
  @objc func changeFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.prompt = "选择保存位置"
    panel.directoryURL = folder
    if panel.runModal() == .OK, let u = panel.url {
      folder = u
      refreshPath()
    }
  }
  func warn(_ message: String) {
    let a = NSAlert()
    a.messageText = message
    a.beginSheetModal(for: home)
  }
  var batch: URL?
  @objc func openDestination() { if let u = batch { NSWorkspace.shared.open(u) } }
  let monitor = NWPathMonitor()
  let xcodeButton = NSButton()
  let directOnly = NSButton(checkboxWithTitle: "仅可中断的 DMG", target: nil, action: nil)
  var directFiles = [String: RuntimeCatalog.Entry]()
  var managedName: String?
  var permittedMetered = false

  func metered() -> Bool {
    if monitor.currentPath.isExpensive || monitor.currentPath.isConstrained { return true }
    guard let store = SCDynamicStoreCreate(nil, "RuntimeKit" as CFString, nil, nil) else {
      return false
    }
    for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
      if let info = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
        let id = info["PrimaryService"] as? String,
        let service = SCDynamicStoreCopyValue(store, "Setup:/Network/Service/\(id)" as CFString)
          as? [String: Any],
        let name = service["UserDefinedName"] as? String,
        name.lowercased().contains("iphone") || name.lowercased().contains("ipad")
      {
        return true
      }
    }
    return false
  }

  @objc func showXcode() {
    NSWorkspace.shared.openApplication(
      at: URL(fileURLWithPath: "/Applications/Xcode.app"),
      configuration: NSWorkspace.OpenConfiguration()
    ) { _, error in
      if let error { DispatchQueue.main.async { self.note(error.localizedDescription, "失败") } }
    }
  }

  func confirmTransfer(_ names: [String]) -> Bool {
    directFiles.removeAll()
    var sizes: [String] = []
    for name in names {
      let version = versionsByPlatform[name] ?? ""
      let entry = catalog?.versions(name, arch.indexOfSelectedItem).first { $0.version == version }
      if directOnly.state == .on {
        guard let entry, entry.directURL != nil else {
          warn("\(name) \(version) 没有 Apple DMG 直链，未启动任何下载。使用系统托管模式前请确认网络。")
          return false
        }
        directFiles[name] = entry
      }
      let size =
        entry.flatMap { $0.bytes }.map {
          ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        } ?? "大小未知"
      sizes.append("\(name) \(version) · \(size)")
    }
    permittedMetered = false
    let costly = metered()
    if !costly && directOnly.state == .on { return true }
    let alert = NSAlert()
    alert.messageText = costly ? "当前网络可能使用手机流量" : "使用 Xcode 系统托管下载？"
    let warning =
      directOnly.state == .on
      ? "可随时中断下载。" : "停止队列后，macOS 仍可能继续下载并自动续传。如需取消，请在 Xcode 的 Settings → Components 中停止对应任务。"
    alert.informativeText = sizes.joined(separator: "\n") + "\n\n" + warning
    alert.addButton(withTitle: "取消")
    alert.addButton(withTitle: costly ? "仍要继续" : "继续")
    guard alert.runModal() == .alertSecondButtonReturn else { return false }
    permittedMetered = costly
    return true
  }
  @objc func cancelQueue() {
    guard busy, !downloads.isEmpty, !cancelled else { return }
    cancelled = true
    stop.isEnabled = false
    status.stringValue = "正在停止下载…"
    note("已请求停止，后续平台不会启动。", "提示")
    guard let task = active, task.isRunning else { return }
    // Give xcodebuild a chance to cancel its own requests as it would on Ctrl-C.
    task.interrupt()
    for (delay, signal) in [(1.5, SIGTERM), (3.0, SIGKILL)] {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak task] in
        guard let self, let task, self.cancelled, self.active === task, task.isRunning else {
          return
        }
        // Never signal other Xcode sessions or shared system download services.
        if signal == SIGTERM {
          task.terminate()
        } else if task.processIdentifier > 0 {
          _ = Darwin.kill(task.processIdentifier, signal)
        }
      }
    }
  }
  @objc func startDownloads() {
    let names = choices.filter { $0.state == .on }.map { $0.title }
    versionsByPlatform = [:]
    for (i, b) in choices.enumerated() where b.state == .on {
      guard let value = menus[i].selectedItem?.representedObject as? String, !value.isEmpty else {
        warn(b.title + " 暂无可选版本，请刷新目录或更改架构。")
        return
      }
      versionsByPlatform[b.title] = value
    }
    guard !names.isEmpty else {
      warn("请至少选择一个平台")
      return
    }
    guard fm.isExecutableFile(atPath: tool) else {
      warn("未找到 /Applications/Xcode.app")
      return
    }
    guard
      let config = ProxyConfig.parse(
        proxyMenu.indexOfSelectedItem, hostField.stringValue, portField.stringValue)
    else {
      warn("请输入有效的 IP 地址或主机名和 1–65535 的端口号。无需填写协议或账号密码。")
      return
    }
    guard confirmTransfer(names) else { return }
    proxy = config
    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd-HHmmss"
    let dest = folder.appendingPathComponent(
      "Runtime-" + f.string(from: Date()) + "-" + UUID().uuidString.prefix(4))
    do {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      try fm.createDirectory(at: dest, withIntermediateDirectories: false)
    } catch {
      warn(error.localizedDescription)
      return
    }
    saveProxy()
    batch = dest
    downloads = names
    home.orderOut(nil)
    setup()
    download(names, "", ["", "arm64", "universal"][arch.indexOfSelectedItem], dest)
  }
  func download(
    _ names: [String], _ fallback: String, _ variant: String, _ dest: URL, build: String = tool
  ) {
    busy = true
    startActivity()
    title.stringValue = "正在下载模拟器运行时"
    status.stringValue = "准备下载…"
    start = Date()
    update()
    let requested = versionsByPlatform
    let direct = directFiles
    note(
      names.map { name in
        let version = requested[name] ?? fallback
        return name + " " + (version.isEmpty ? "自动匹配" : version)
      }.joined(separator: "、"), "队列")
    note(dest.path, "保存")
    let network = proxy
    note(network.summary, "代理")
    note("以上为下载配置，未验证后台服务的实际网络路径。", "提示")
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      guard let self else { return }
      let t = Int(Date().timeIntervalSince(self.start))
      self.clock.stringValue = String(format: "已用 %02d:%02d", t / 60, t % 60)
    }
    DispatchQueue.global(qos: .userInitiated).async {
      for (index, name) in names.enumerated() {
        let v = requested[name] ?? fallback
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: build)
        var args = ["-downloadPlatform", name, "-exportPath", dest.path]
        if !v.isEmpty { args += ["-buildVersion", v] }
        if !variant.isEmpty { args += ["-architectureVariant", variant] }
        let target = dest.appendingPathComponent(name + "-" + v + ".dmg")
        let partial = dest.appendingPathComponent("." + UUID().uuidString + ".part")
        let source = direct[name]?.directURL
        defer { if source != nil { try? fm.removeItem(at: partial) } }
        if let source {
          #if UITEST
            p.executableURL = dest.appendingPathComponent("fake-direct")
          #else
            p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
          #endif
          args = [
            "-q", "--proto", "=https", "--proto-redir", "=https", "--location", "--fail",
            "--progress-bar", "--connect-timeout", "20", "--output", partial.path,
            source.absoluteString,
          ]
        }
        p.arguments = args
        var env = network.environment(ProcessInfo.processInfo.environment)
        env["DEVELOPER_DIR"] = dev
        env["NSUnbufferedIO"] = "YES"
        p.environment = env
        p.standardOutput = pipe
        p.standardError = pipe
        let caption = "下载 \(index+1)/\(names.count)  ·  " + name + " " + v
        var result = false
        var exported: URL?
        var reason = "下载失败"
        do {
          let launched = try DispatchQueue.main.sync { () throws -> Bool in
            if self.cancelled { return false }
            if build == tool && !self.permittedMetered && self.metered() {
              self.cancelled = true
              self.note("检测到计费网络，未启动下一项。", "警告")
              return false
            }
            self.managedName = source == nil ? name + " " + v : nil
            self.stop.title = source == nil ? "停止队列" : "停止下载"
            self.status.stringValue = caption
            self.note(caption, "下载")
            try p.run()
            self.active = p
            return true
          }
          if !launched { break }
          var data = Data()
          var last = -1
          func line(_ str: String) {
            let row = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if row.isEmpty { return }
            if let u = exportedURL(row, platform: name, folder: dest) { exported = u }
            if let r = row.range(of: #"\d{1,3}(?:\.\d+)?\s*%"#, options: .regularExpression),
              let pct = Double(row[r].dropLast().trimmingCharacters(in: .whitespaces)), pct <= 100
            {
              let bucket = Int(pct / 10)
              DispatchQueue.main.sync {
                if !self.cancelled {
                  self.status.stringValue = caption + "  ·  " + String(row[r])
                  self.bar.doubleValue = Double(index) + pct / 100
                  if bucket != last { self.note(row, "下载") }
                }
              }
              last = bucket
            } else {
              DispatchQueue.main.sync {
                guard !self.cancelled else { return }
                self.note(row, row.lowercased().contains("error") ? "失败" : "输出")
              }
            }
          }
          // A helper can inherit stdout and keep the pipe open after xcodebuild exits.
          let reader = pipe.fileHandleForReading
          var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
          var buffer = [UInt8](repeating: 0, count: 16384)
          while true {
            let count = poll(&descriptor, 1, 100)
            if count < 0 && errno == EINTR { continue }
            if count < 0 || (count == 0 && !p.isRunning) { break }
            if count == 0 { continue }
            let length = buffer.withUnsafeMutableBytes {
              Darwin.read(descriptor.fd, $0.baseAddress, $0.count)
            }
            if length < 0 && errno == EINTR { continue }
            if length <= 0 { break }
            data.append(contentsOf: buffer.prefix(length))
            while let e = data.firstIndex(where: { $0 == 10 || $0 == 13 }) {
              line(String(decoding: data[..<e], as: UTF8.self))
              data.removeSubrange(...e)
            }
          }
          line(String(decoding: data, as: UTF8.self))
          try? reader.close()
          p.waitUntilExit()
          let clean = p.terminationReason == .exit && p.terminationStatus == 0
          if source != nil {
            if clean && !DispatchQueue.main.sync(execute: { self.cancelled }),
              let size = direct[name]?.bytes, size > 0,
              (try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(size)
            {
              try run("/usr/bin/hdiutil", ["imageinfo", "-plist", partial.path])
              try DispatchQueue.main.sync {
                if !self.cancelled {
                  try fm.moveItem(at: partial, to: target)
                  result = true
                  exported = target
                }
              }
            }
            reason = result ? "DMG 已保存" : "未获得完整 DMG。链接可能需要登录，未启动系统下载。"
          } else if let url = exported {
            result = (clean || p.terminationReason == .exit) && checkedExport(url, platform: name)
            reason = result ? "已导出 " + url.lastPathComponent : "导出包检查未通过，请检查文件"
            if !clean && result {
              DispatchQueue.main.sync {
                self.note("Xcode 返回码 \(p.terminationStatus)，已核对导出文件", "提示")
              }
            }
          } else {
            result = clean && !DispatchQueue.main.sync { self.cancelled }
            reason = clean ? "下载完成" : "下载失败，Xcode 返回码 \(p.terminationStatus)"
          }
        } catch { DispatchQueue.main.sync { self.note(error.localizedDescription, "失败") } }
        DispatchQueue.main.sync {
          self.active = nil
          if !self.cancelled || result { self.managedName = nil }
          if self.cancelled && (!result || exported == nil) { return }
          self.done += 1
          if result { self.ok += 1 }
          self.update()
          self.note(name + " " + reason, result ? "成功" : "失败")
        }
        if DispatchQueue.main.sync(execute: { self.cancelled }) { break }
      }
      DispatchQueue.main.sync {
        self.timer?.invalidate()
        self.spin.stopAnimation(nil)
        self.stop.isHidden = true
        self.busy = false
        if self.cancelled {
          self.update()
          let skipped = names.count - self.done
          self.title.stringValue = skipped > 0 ? "下载队列已停止" : "任务已结束"
          self.note(
            skipped > 0
              ? "RuntimeKit 已停止，取消或跳过 \(skipped) 项。已导出的文件已保留。"
              : "停止请求到达时任务已完成，已保留导出文件。", "提示")
          if let item = self.managedName {
            self.title.stringValue = "队列已停止，系统可能仍在下载"
            self.xcodeButton.isHidden = false
            self.note(
              item + " 由系统接管。请在 Xcode → Settings → Components 中取消对应下载。若只显示 Get，无法确认停止，请勿反复点击。", "警告"
            )
          }
        } else {
          self.title.stringValue = self.ok == names.count ? "下载完成" : "下载结束，有任务失败"
        }
        self.status.frame.origin.x = 92
        self.status.stringValue =
          self.cancelled && self.managedName != nil
          ? "请在 Xcode → Settings → Components 中确认 " + (self.managedName ?? "") : dest.path
        self.status.toolTip = dest.path
        self.button.isEnabled = true
        self.finishActivity()
      }
    }
  }
  @objc func pickLocal() {
    let p = NSOpenPanel()
    p.title = "RuntimeKit · 导入本地包"
    p.message = "选择模拟器安装包（.exportedBundle 或 .dmg），按住 ⌘ 可多选"
    p.prompt = "安装"
    p.canChooseFiles = true
    // Some Xcode bundles are ordinary directories until registered with Launch Services.
    p.canChooseDirectories = true
    p.allowsMultipleSelection = true
    p.treatsFilePackagesAsDirectories = false
    p.delegate = self
    if p.runModal() != .OK { return }
    files = p.urls
    guard !files.isEmpty, files.allSatisfy(valid) else {
      NSApp.terminate(nil)
      return
    }
    home.orderOut(nil)
    setup()
    begin()
  }
  func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
    url.hasDirectoryPath
      || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true || valid(url)
  }
  func panel(_ sender: Any, validate url: URL) throws {
    if !valid(url) {
      throw NSError(
        domain: "Runtime", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "请选择 .exportedBundle 或 .dmg 安装包。"])
    }
  }
  func setup() {
    win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 712, height: 550),
      styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    win.title = "RuntimeKit · 安装"
    win.delegate = self
    win.isReleasedWhenClosed = false
    func put(_ v: NSView, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
      v.frame = NSRect(x: x, y: y, width: w, height: h)
      win.contentView!.addSubview(v)
    }
    put(RuntimeIconView(), 24, 482, 52, 52)
    put(title, 92, 502, 455, 30)
    put(clock, 572, 506, 116, 20)
    clock.alignment = .right
    clock.textColor = .secondaryLabelColor
    put(spin, 93, 479, 16, 16)
    spin.style = .spinning
    spin.isDisplayedWhenStopped = false
    spin.startAnimation(nil)
    put(status, 116, 475, 570, 22)
    put(bar, 25, 445, 662, 16)
    bar.isIndeterminate = false
    bar.maxValue = Double(total)
    win.standardWindowButton(.closeButton)?.toolTip = "隐藏窗口，任务将在后台继续"
    put(count, 232, 406, 456, 20)
    count.alignment = .right
    count.textColor = .secondaryLabelColor
    let heading = label(14, .semibold)
    heading.stringValue = downloads.isEmpty ? "安装日志" : "下载日志"
    put(heading, 26, 406, 190, 21)
    let scroll = NSScrollView()
    put(scroll, 24, 68, 664, 329)
    scroll.borderType = .noBorder
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 12
    scroll.layer?.masksToBounds = true
    scroll.layer?.borderWidth = 0.6
    scroll.layer?.borderColor = NSColor.gray.withAlphaComponent(0.23).cgColor
    scroll.hasVerticalScroller = true
    output.frame = NSRect(origin: .zero, size: scroll.contentSize)
    output.autoresizingMask = [.width]
    output.isEditable = false
    output.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    output.textContainer?.containerSize = NSSize(
      width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
    output.isVerticallyResizable = true
    output.textContainerInset = NSSize(width: 15, height: 15)
    output.textContainer?.widthTracksTextView = true
    scroll.documentView = output
    button.title = "返回首页"
    button.isHidden = true
    button.bezelStyle = .rounded
    button.target = self
    button.action = #selector(progressAction)
    button.isEnabled = true
    put(button, 585, 15, 110, 36)
    button.keyEquivalent = "\r"
    let copy = NSButton(title: "复制日志", target: self, action: #selector(copyLog(_:)))
    copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
    copy.imagePosition = .imageLeading
    copy.bezelStyle = .rounded
    put(copy, 17, 15, 120, 36)
    if !downloads.isEmpty {
      win.title = "RuntimeKit · 下载"
      xcodeButton.title = "打开 Xcode"
      xcodeButton.target = self
      xcodeButton.action = #selector(showXcode)
      xcodeButton.bezelStyle = .rounded
      xcodeButton.isHidden = true
      put(xcodeButton, 284, 15, 139, 36)
      stop.title = "停止队列"
      stop.target = self
      stop.action = #selector(cancelQueue)
      stop.bezelStyle = .rounded
      put(stop, 575, 15, 120, 36)
      reveal.title = "打开文件夹"
      reveal.target = self
      reveal.action = #selector(openDestination)
      reveal.bezelStyle = .rounded
      put(reveal, 139, 15, 140, 36)
    }
    win.center()
    #if !UITEST
      win.makeKeyAndOrderFront(nil)
    #endif
  }
  var work: NSObjectProtocol?
  #if !TEST && !UITEST
    private var updater: SPUUpdater?
    private var driver: SPUStandardUserDriver?
    private var startupError: String?
    func setupUpdates() {
      let ui = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
      driver = ui
      let service = SPUUpdater(
        hostBundle: .main, applicationBundle: .main, userDriver: ui, delegate: nil)
      do {
        try service.start()
        updater = service
      } catch { startupError = error.localizedDescription }
    }
  #endif
  @objc func checkForUpdates() {
    #if !TEST && !UITEST
      NSApp.activate(ignoringOtherApps: true)
      let message: String
      if busy {
        message = "请等当前任务结束后再检查更新。"
      } else if let updater, updater.canCheckForUpdates {
        updater.checkForUpdates()
        return
      } else {
        message = startupError ?? "更新检查正在进行中。"
      }
      let alert = NSAlert()
      alert.messageText = "RuntimeKit 更新"
      alert.informativeText = message
      alert.runModal()
    #endif
  }
  func setupMenus() {
    let top = NSMenu()
    let appItem = top.addItem(withTitle: "RuntimeKit", action: nil, keyEquivalent: "")
    let appMenu = NSMenu(title: "RuntimeKit")
    appItem.submenu = appMenu
    appMenu.addItem(
      withTitle: "关于 RuntimeKit", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: ""
    ).target = NSApp
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "显示 RuntimeKit", action: #selector(restore), keyEquivalent: "0")
      .target = self
    appMenu.addItem(
      withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "退出 RuntimeKit", action: #selector(closeApp), keyEquivalent: "q")
      .target = self
    let edit = top.addItem(withTitle: "编辑", action: nil, keyEquivalent: "")
    let m = NSMenu(title: "编辑")
    edit.submenu = m
    for (name, action, key) in [
      ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
    ] {
      m.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
    }
    NSApp.mainMenu = top
  }
  func startActivity() {
    work = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep, reason: "RuntimeKit 正在处理模拟器运行时")
  }
  func finishActivity() {
    if let work { ProcessInfo.processInfo.endActivity(work) }
    work = nil
    button.isHidden = false
  }
  @objc func restore() {
    let window = NSApp.modalWindow ?? win ?? home
    if window.isMiniaturized { window.deminiaturize(nil) }
    NSApp.unhide(nil)
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    restore()
    return true
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  @objc func progressAction() {
    guard !busy else { return }
    win.orderOut(nil)
    win.delegate = nil
    win.close()
    win = nil
    files = []
    ready = []
    downloads = []
    done = 0
    ok = 0
    batch = nil
    active = nil
    managedName = nil
    directFiles.removeAll()
    cancelled = false
    stream = nil
    timer = nil
    pending = Data()
    transcript = ""
    output = NSTextView()
    stop.isHidden = false
    stop.isEnabled = true
    title.stringValue = ""
    status.stringValue = ""
    status.toolTip = nil
    clock.stringValue = ""
    bar.doubleValue = 0
    #if !UITEST
      restore()
    #endif
  }
  @objc func closeApp() { NSApp.terminate(nil) }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard busy else { return .terminateNow }
    restore()
    if win.attachedSheet == nil {
      let alert = NSAlert()
      alert.messageText = downloads.isEmpty ? "安装仍在进行" : "下载仍在进行"
      alert.informativeText =
        downloads.isEmpty ? "关闭窗口即可在后台继续安装。安装结束后可退出。" : "关闭窗口即可在后台继续下载。要退出，请先停止下载或等待下载完成。"
      alert.beginSheetModal(for: win)
    }
    return .terminateCancel
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    sender.orderOut(nil)
    return false
  }
  let stamp: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm:ss"
    return f
  }()
  var transcript = ""
  @objc func copyLog(_ sender: NSButton) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(transcript, forType: .string)
    sender.title = "已复制"
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { sender.title = "复制日志" }
  }
  func note(_ s: String, _ kind: String = "系统") {
    let time = stamp.string(from: Date())
    let color: NSColor
    let mark: String
    switch kind {
    case "成功":
      (color, mark) = (
        NSColor(name: nil) {
          $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .systemGreen : NSColor(srgbRed: 0.01, green: 0.48, blue: 0.26, alpha: 1)
        }, "✓"
      )
    case "失败": (color, mark) = (.systemRed, "×")
    case "警告": (color, mark) = (.systemOrange, "!")
    case "安装", "下载": (color, mark) = (.systemBlue, "↓")
    case "准备", "授权", "代理": (color, mark) = (.systemIndigo, "◇")
    default: (color, mark) = (.secondaryLabelColor, "·")
    }
    let text = s.replacingOccurrences(
      of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return }
    transcript += "[\(time)] [\(kind)] \(text)\n"
    let row = NSMutableAttributedString()
    let style = NSMutableParagraphStyle()
    style.tabStops = [74, 137].map { NSTextTab(textAlignment: .left, location: CGFloat($0)) }
    style.headIndent = 137
    style.lineSpacing = 2
    style.paragraphSpacing = 9
    style.lineBreakMode = .byCharWrapping
    func add(_ str: String, _ font: NSFont, _ tint: NSColor) {
      row.append(
        NSAttributedString(
          string: str, attributes: [.font: font, .foregroundColor: tint, .paragraphStyle: style]))
    }
    add(time + "\t", .monospacedDigitSystemFont(ofSize: 12, weight: .regular), .secondaryLabelColor)
    add(mark + " " + kind + "\t", .systemFont(ofSize: 13, weight: .semibold), color)
    let raw = kind == "构建" || kind == "输出"
    add(
      text + "\n",
      raw
        ? .monospacedSystemFont(ofSize: 12, weight: .regular)
        : .systemFont(ofSize: 13, weight: .medium), raw ? .secondaryLabelColor : .labelColor)
    let follow = output.visibleRect.maxY >= output.bounds.maxY - 12
    output.textStorage?.append(row)
    if follow { output.scrollToEndOfDocument(nil) }
  }
  func update() {
    bar.doubleValue = Double(done)
    count.stringValue = "已处理 \(done) / \(total)     成功 \(ok)     失败 \(done-ok)"
  }
  func readLog() {
    guard let h = stream else { return }
    pending.append(h.readDataToEndOfFile())
    while let end = pending.firstIndex(where: { $0 == 10 || $0 == 13 }) {
      let row = String(decoding: pending[..<end], as: UTF8.self)
      pending.removeSubrange(...end)
      if row.isEmpty { continue }
      if !row.hasPrefix(tag) {
        let lower = row.lowercased()
        note(
          row,
          lower.contains("error") || lower.contains("failed")
            ? "失败" : (lower.contains("warning") ? "警告" : "输出"))
        continue
      }
      let m = String(row.dropFirst(tag.count))
      if m == "init" {
        status.stringValue = "正在初始化 Xcode…"
        note("初始化 Xcode", "准备")
      }
      if m == "failed" { note("Xcode 初始化失败，未开始导入。", "失败") }
      if m.hasPrefix("start"), let i = Int(m.dropFirst(5)), ready.indices.contains(i) {
        status.stringValue = "正在导入 \(i+1)/\(ready.count)  ·  " + ready[i].lastPathComponent
        note(ready[i].lastPathComponent, "安装")
      }
      if m.hasPrefix("end") {
        let pass = m.hasSuffix(":0")
        done += 1
        if pass { ok += 1 }
        let i = Int(m.dropFirst(3).prefix(while: { $0 != ":" })) ?? -1
        let name = ready.indices.contains(i) ? ready[i].lastPathComponent : "模拟器运行时"
        note(name + (pass ? " 已导入" : " 导入失败"), pass ? "成功" : "失败")
        update()
      }
    }
  }
  func begin() {
    busy = true
    startActivity()
    title.stringValue = "正在安装模拟器运行时"
    clock.stringValue = "已用 00:00"
    start = Date()
    update()
    note("本次共选择 \(files.count) 个安装包", "队列")
    timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
      guard let self else { return }
      let t = Int(Date().timeIntervalSince(self.start))
      self.clock.stringValue = String(format: "已用 %02d:%02d", t / 60, t % 60)
      self.readLog()
    }
    let list = files
    let marker = tag
    DispatchQueue.global(qos: .userInitiated).async {
      let dir = URL(fileURLWithPath: "/private/tmp/Runtime-" + UUID().uuidString)
      var failure: String?
      do {
        guard fm.isExecutableFile(atPath: tool) else {
          throw NSError(
            domain: "Runtime", code: 2,
            userInfo: [NSLocalizedDescriptionKey: "未找到 /Applications/Xcode.app"])
        }
        try fm.createDirectory(
          at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
          do { try fm.removeItem(at: dir) } catch {
            DispatchQueue.main.sync { self.note("清理失败：" + error.localizedDescription, "警告") }
          }
        }
        var targets = [URL]()
        for (i, file) in list.enumerated() {
          DispatchQueue.main.sync {
            self.status.stringValue = "正在准备 \(i+1)/\(list.count)  ·  " + file.lastPathComponent
            self.note(file.lastPathComponent, "准备")
          }
          do { targets.append(try stage(file, dir, i)) } catch {
            DispatchQueue.main.sync {
              self.note("准备失败：" + file.lastPathComponent + "  " + error.localizedDescription, "失败")
              self.done += 1
              self.update()
            }
          }
        }
        if !targets.isEmpty {
          let log = dir.appendingPathComponent("progress.log")
          try Data().write(to: log)
          let reader = try FileHandle(forReadingFrom: log)
          DispatchQueue.main.sync {
            self.ready = targets
            self.stream = reader
            self.status.stringValue = "等待管理员授权…"
            self.note("等待管理员确认", "授权")
          }
          try authorize(commands(targets, log, marker))
        }
      } catch { failure = error.localizedDescription }
      DispatchQueue.main.sync {
        self.readLog()
        try? self.stream?.close()
        self.timer?.invalidate()
        self.spin.stopAnimation(nil)
        self.busy = false
        if let failure { self.note(failure, "失败") }
        let left = list.count - self.done
        self.title.stringValue =
          left > 0 ? "安装未完成" : (self.ok == list.count ? "全部安装成功" : "安装结束，有任务失败")
        self.status.stringValue =
          left > 0
          ? "还有 \(left) 个未确认完成，请查看日志。"
          : "共 \(list.count) 个安装包，成功 \(self.ok) 个，失败 \(self.done-self.ok) 个。"
        self.status.frame.origin.x = 92
        self.button.isEnabled = true
        self.finishActivity()
      }
    }
  }
}
#if UITEST
  let application = NSApplication.shared
  let c = Installer()
  let root = URL(fileURLWithPath: CommandLine.arguments[1])
  c.files = [
    root.appendingPathComponent("watchsimulator_27.3_24S308.exportedBundle"),
    root.appendingPathComponent("iOS 27.3 Simulator Runtime.dmg"),
  ]
  c.ready = c.files
  c.setup()
  c.title.stringValue = "安装结束，有任务失败"
  c.clock.stringValue = "已用 01:38"
  c.status.stringValue = "共 2 个安装包，成功 1 个，失败 1 个。"
  c.status.frame.origin.x = 92
  c.spin.stopAnimation(nil)
  c.button.isEnabled = true
  c.note("本次共选择 2 个安装包", "队列")
  c.ready.forEach { c.note($0.lastPathComponent, "准备") }
  c.note("等待管理员确认", "授权")
  let fake = root.appendingPathComponent("log-test")
  try Data().write(to: fake)
  c.stream = try FileHandle(forReadingFrom: fake)
  let writer = try FileHandle(forWritingTo: fake)
  try writer.write(
    contentsOf: Data(
      "\(c.tag)start0\nError: Simulator runtime could not be imported.\n\(c.tag)end0:1\n".utf8))
  c.readLog()
  precondition(c.done == 1 && c.ok == 0)
  try writer.write(
    contentsOf: Data("\(c.tag)start1\nVerifying simulator runtime…\n\(c.tag)end1:0\n".utf8))
  c.readLog()
  print(c.count.stringValue, c.bar.doubleValue)
  precondition(c.done == 2 && c.ok == 1 && c.bar.doubleValue == 2)
  c.showHome()
  for (window, screen) in [(c.home, "home"), (c.win!, "install")] {
    let icon = window.contentView!.subviews.compactMap { $0 as? RuntimeIconView }.first!
    var frames: [Data] = []
    for (index, style) in [NSAppearance.Name.aqua, .darkAqua, .aqua].enumerated() {
      window.appearance = NSAppearance(named: style)
      window.contentView!.layoutSubtreeIfNeeded()
      let bitmap = icon.bitmapImageRepForCachingDisplay(in: icon.bounds)!
      icon.cacheDisplay(in: icon.bounds, to: bitmap)
      let png = bitmap.representation(using: .png, properties: [:])!
      try png.write(to: root.appendingPathComponent("\(screen)-\(index).png"))
      frames.append(png)
    }
    precondition(frames[0] != frames[1] && frames[0] == frames[2], "Icon failed to follow appearance")
    window.appearance = nil
    print(screen, "light/dark/light passed")
  }
  let updates = c.home.contentView!.subviews.compactMap { $0 as? NSButton }
    .filter { $0.action == #selector(Installer.checkForUpdates) }
  precondition(updates.count == 1 && updates[0].isEnabled && !updates[0].isHidden)
  precondition(
    !c.home.contentView!.subviews.compactMap { $0 as? NSButton }.contains { $0.title == "退出" })
  print("Offline:", c.menus.map { $0.title })
  precondition(
    c.menus.allSatisfy { ($0.selectedItem?.representedObject as? String)?.isEmpty == false })
  let fixtures: [[String: Any]] = ["iphoneos", "watchos", "appletvos", "xros"].flatMap { platform in
    ["27.3", "27.2", "27.1"].map { version in
      [
        "category": "simulator", "platform": "com.apple.platform." + platform,
        "simulatorVersion": ["version": version],
        "architectures": version == "27.3" ? ["arm64"] : ["arm64", "x86_64"],
      ] as [String: Any]
    }
  }
  let data = try PropertyListSerialization.data(
    fromPropertyList: ["downloadables": fixtures], format: .xml, options: 0)
  let parsed = RuntimeCatalog(data)!
  c.catalog = parsed
  c.sourceLabel = "Apple 目录已更新 · 各平台默认选最新版本"
  c.rebuildMenus()
  for (i, name) in RuntimeCatalog.platforms.enumerated() {
    let entries = parsed.versions(name, 0)
    precondition(c.menus[i].numberOfItems == entries.count)
    print(name, entries.map { $0.version }.joined(separator: ","))
    precondition(
      !entries.isEmpty
        && (c.menus[i].selectedItem?.representedObject as? String) == entries.first?.version)
    precondition(Set(entries.map { $0.version }).count == entries.count)
    precondition(c.menus[i].isEnabled == (i == 0))
  }
  c.choices[1].state = .on
  c.togglePlatform()
  precondition(c.menus[1].isEnabled)
  c.menus[1].selectItem(at: 1)
  c.rebuildMenus(preserve: true)
  precondition(c.menus[1].indexOfSelectedItem == 1)
  c.arch.selectItem(at: 2)
  c.changeArchitecture()
  for (i, b) in c.choices.enumerated() {
    let universal = parsed.versions(b.title, 2)
    precondition(
      c.menus[i].numberOfItems == max(1, universal.count)
        && universal.allSatisfy { $0.arch.isEmpty || $0.arch.contains("x86_64") })
  }
  c.arch.selectItem(at: 0)
  c.changeArchitecture()
  precondition(RuntimeCatalog.compare("18.10", "18.9") == .orderedDescending)
  precondition(RuntimeCatalog(Data()) == nil)
  c.proxyMenu.selectItem(at: 2)
  c.switchProxy()
  let http = ProxyConfig.parse(2, "127.0.0.1", "7890")!
  let socks = ProxyConfig.parse(3, "::1", "7891")!
  let inherited = [
    "http_proxy": "old", "ALL_PROXY": "old", "NO_PROXY": "local", "PATH": "/usr/bin",
  ]
  precondition(ProxyConfig().environment(inherited) == ["PATH": "/usr/bin"])
  precondition(ProxyConfig(mode: 1).environment(inherited)["no_proxy"] == "*")
  precondition(socks.environment(inherited)["ALL_PROXY"] == "socks5h://[::1]:7891")
  precondition(http.environment(inherited)["HTTPS_PROXY"] == "http://127.0.0.1:7890")
  precondition(
    ProxyConfig.parse(2, "user:pass@127.0.0.1", "7890") == nil
      && ProxyConfig.parse(3, "localhost", "65536") == nil)

  let view = c.home.contentView!
  view.layoutSubtreeIfNeeded()
  view.wantsLayer = true
  view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
  view.cacheDisplay(in: view.bounds, to: bitmap)
  let preview = NSImage(size: view.bounds.size)
  preview.lockFocus()
  NSColor.windowBackgroundColor.setFill()
  view.bounds.fill()
  bitmap.draw(in: view.bounds)
  preview.unlockFocus()
  let finalImage = NSBitmapImageRep(data: preview.tiffRepresentation!)!
  try finalImage.representation(using: .png, properties: [:])!.write(
    to: root.appendingPathComponent("preview.png"))
  let trial = Installer()
  trial.setupMenus()
  trial.downloads = ["iOS", "watchOS"]
  trial.versionsByPlatform = ["iOS": "27.3", "watchOS": "27.2"]
  trial.proxy = http
  trial.setup()
  trial.download(
    trial.downloads, "27.3", "arm64", root, build: root.appendingPathComponent("fake-xcode").path)
  func waitFor(_ t: Installer) {
    let limit = Date().addingTimeInterval(10)
    while t.busy && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    precondition(!t.busy)
  }
  precondition(trial.busy && trial.win.standardWindowButton(.closeButton)?.isEnabled == true)
  trial.win.alphaValue = 0
  trial.restore()
  precondition(trial.win.isVisible)
  trial.win.performClose(nil)
  precondition(trial.busy && !trial.win.isVisible)
  precondition(
    trial.applicationShouldHandleReopen(application, hasVisibleWindows: false)
      && trial.win.isVisible)
  trial.win.performClose(nil)
  waitFor(trial)
  precondition(!trial.button.isHidden && trial.button.title == "返回首页" && trial.work == nil)
  print(trial.transcript)
  precondition(trial.done == 2 && trial.ok == 1 && trial.transcript.contains("42.5%"))
  trial.progressAction()
  precondition(trial.win == nil && trial.done == 0 && trial.total == 0 && trial.transcript.isEmpty)
  trial.downloads = ["iOS", "watchOS"]
  trial.setup()
  trial.download(
    trial.downloads, "27.3", "arm64", root, build: root.appendingPathComponent("fake-xcode").path)
  precondition(trial.button.isHidden)
  trial.win.performClose(nil)
  waitFor(trial)
  precondition(trial.done == 2 && trial.ok == 1)
  print("Background and repeat passed")
  if CommandLine.arguments.count > 2 {
    let batch = URL(fileURLWithPath: CommandLine.arguments[2])
    let replay = Installer()
    replay.downloads = ["iOS", "watchOS", "visionOS"]
    replay.setup()
    replay.download(
      replay.downloads, "", "", batch, build: root.appendingPathComponent("replay").path)
    waitFor(replay)
    print(replay.transcript)
    precondition(
      replay.done == 3 && replay.ok == 2 && replay.transcript.contains("watchOS 已导出")
        && replay.transcript.contains("iOS 已导出"))
  }
  let dm = Installer()
  dm.downloads = ["visionOS", "tvOS"]
  dm.directFiles["visionOS"] = RuntimeCatalog.Entry(
    platform: "visionOS", version: "1.0", preview: false, arch: [],
    directURL: URL(string: "https://download.developer.apple.com/demo.dmg"), bytes: 1024)
  dm.setup()
  dm.download(dm.downloads, "1.0", "", root, build: root.appendingPathComponent("fake-xcode").path)
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { dm.cancelQueue() }
  waitFor(dm)
  precondition(dm.cancelled && dm.done == 0 && dm.xcodeButton.isHidden)
  precondition(!dm.transcript.contains("下载 2/2") && !dm.title.stringValue.contains("系统可能"))
  let remaining = try fm.contentsOfDirectory(atPath: root.path)
  precondition(!remaining.contains { $0.hasSuffix(".part") })
  print("Direct cancel passed. Metered:", dm.metered())
  let quick = Installer()
  quick.downloads = ["visionOS", "tvOS"]
  quick.setup()
  quick.download(
    quick.downloads, "", "", root, build: root.appendingPathComponent("fake-xcode").path)
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { quick.cancelQueue() }
  waitFor(quick)
  precondition(quick.cancelled && quick.done == 0 && !quick.transcript.contains("下载 2/2"))
  precondition(quick.active == nil && quick.start.timeIntervalSinceNow > -2.8)
  print("Quick cancel passed", -quick.start.timeIntervalSinceNow)
  let cancel = Installer()
  cancel.downloads = ["tvOS", "visionOS"]
  cancel.setup()
  cancel.download(
    cancel.downloads, "", "", root, build: root.appendingPathComponent("fake-xcode").path)
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { cancel.cancelQueue() }
  waitFor(cancel)
  precondition(cancel.cancelled && cancel.done == 0 && !cancel.transcript.contains("下载 2/2"))
  precondition(cancel.active == nil && cancel.start.timeIntervalSinceNow > -4.7)
  precondition(cancel.title.stringValue.contains("系统可能仍在下载") && !cancel.xcodeButton.isHidden)
  print("Cancel passed", -cancel.start.timeIntervalSinceNow)
#elseif TEST
  let dir = URL(fileURLWithPath: CommandLine.arguments[1])
  let sample = URL(fileURLWithPath: CommandLine.arguments[2])
  precondition(valid(sample) && !valid(dir))
  if CommandLine.arguments.count > 3 {
    let sample = URL(fileURLWithPath: CommandLine.arguments[3])
    precondition(checkedExport(sample, platform: "tvOS"))
    precondition(!checkedExport(sample, platform: "iOS"))
    print("Real tvOS export passed")
  }
  do {
    let sample = dir.appendingPathComponent("fixture.exportedBundle")
    let restore = sample.appendingPathComponent("Restore")
    try fm.createDirectory(at: restore, withIntermediateDirectories: true)
    func writePlist(_ values: [String: Any], _ path: String) throws {
      let data = try PropertyListSerialization.data(
        fromPropertyList: values, format: .xml, options: 0)
      try data.write(to: sample.appendingPathComponent(path))
    }
    try writePlist(
      [
        "CFBundleIdentifier": "com.apple.MobileAsset.appleTVOSSimulatorRuntime",
        "MobileAssetProperties": ["Build": "24K310"],
      ], "ExportedMetadata.plist")
    try writePlist(["ProductBuildVersion": "24K310"], "Restore/Restore.plist")
    try writePlist(
      [
        "ProductBuildVersion": "24K310",
        "BuildIdentities": [["Manifest": ["OS": ["Info": ["Path": "image.dmg"]]]]],
      ], "Restore/BuildManifest.plist")
    precondition(!checkedExport(sample, platform: "tvOS"))
    try Data([1]).write(to: restore.appendingPathComponent("image.dmg"))
    precondition(checkedExport(sample, platform: "tvOS"))
    precondition(!checkedExport(sample, platform: "watchOS"))
    print("tvOS export checks passed")
  }
  let copy = try stage(sample, dir, 0)
  let dmg = dir.appendingPathComponent("有 空格'测试.dmg")
  try Data().write(to: dmg)
  precondition(valid(dmg))
  let log = dir.appendingPathComponent("progress")
  let cmd = commands([copy, dmg], log, "TEST", build: dir.appendingPathComponent("mock").path)
  try run(
    "/bin/sh",
    ["-c", cmd.replacingOccurrences(of: "/usr/bin/sudo -n -u '#\(getuid())' ", with: "")])
  let result = try String(contentsOf: log)
  print(result)
  precondition(result.contains("TESTend0:1") && result.contains("TESTend1:0"))
  try fm.removeItem(at: copy)
#else
  let app = NSApplication.shared
  let controller = Installer()
  app.setActivationPolicy(.regular)
  app.delegate = controller
  app.run()
#endif
