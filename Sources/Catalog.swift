import Foundation

struct RuntimeCatalog {
  static let endpoint = URL(
    string: "https://devimages-cdn.apple.com/downloads/xcode/simulators/index2.dvtdownloadableindex"
  )!
  static let platforms = ["iOS", "watchOS", "tvOS", "visionOS"]
  struct Entry {
    let platform: String
    let version: String
    let preview: Bool
    let arch: [String]
    let directURL: URL?
    let bytes: Int64?
  }
  let entries: [Entry]
  static func compare(_ a: String, _ b: String) -> ComparisonResult {
    let x = a.split(separator: ".").map { Int($0) ?? 0 }
    let y = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(x.count, y.count) {
      let l = i < x.count ? x[i] : 0
      let r = i < y.count ? y[i] : 0
      if l != r { return l < r ? .orderedAscending : .orderedDescending }
    }
    return .orderedSame
  }
  init?(_ data: Data) {
    guard
      let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let list = root["downloadables"] as? [[String: Any]]
    else { return nil }
    let platforms = [
      "com.apple.platform.iphoneos": "iOS", "com.apple.platform.watchos": "watchOS",
      "com.apple.platform.appletvos": "tvOS", "com.apple.platform.xros": "visionOS",
    ]
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let host = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    let xcode =
      Bundle(path: "/Applications/Xcode.app")?.object(
        forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    entries = list.compactMap { row -> Entry? in
      guard row["category"] as? String == "simulator", let id = row["platform"] as? String,
        let p = platforms[id],
        let meta = row["simulatorVersion"] as? [String: Any], let v = meta["version"] as? String,
        v.range(of: #"^[0-9]{1,3}(\.[0-9]{1,3}){0,2}$"#, options: .regularExpression) != nil
      else { return nil }
      let rules = row["hostRequirements"] as? [String: Any] ?? [:]
      if (rules["excludedHostArchitectures"] as? [String])?.contains("arm64") == true { return nil }
      for (suffix, value) in [("HostVersion", host), ("XcodeVersion", xcode ?? "")]
      where !value.isEmpty {
        if let min = rules["min" + suffix] as? String, Self.compare(value, min) == .orderedAscending
        {
          return nil
        }
        if let max = rules["max" + suffix] as? String,
          Self.compare(value, max) == .orderedDescending
        {
          return nil
        }
      }
      let name = (row["name"] as? String ?? "").lowercased()
      let link = (row["source"] as? String).flatMap { URL(string: $0) }
      let direct =
        row["contentType"] as? String == "diskImage" && link?.scheme == "https"
        && link?.host == "download.developer.apple.com" && link?.pathExtension.lowercased() == "dmg"
      return Entry(
        platform: p, version: v,
        preview: name.contains("beta") || name.contains("release candidate")
          || name.contains(" rc "), arch: row["architectures"] as? [String] ?? [],
        directURL: direct ? link : nil, bytes: (row["fileSize"] as? NSNumber)?.int64Value)
    }
    if entries.isEmpty { return nil }
  }
  func versions(_ platform: String, _ variant: Int) -> [Entry] {
    var result = [String: Entry]()
    for e in entries where e.platform == platform {
      if !e.arch.isEmpty
        && (!e.arch.contains("arm64") || (variant == 2 && !e.arch.contains("x86_64")))
      {
        continue
      }
      if result[e.version]?.preview == false { continue }
      result[e.version] = e
    }
    return result.values.sorted { Self.compare($0.version, $1.version) == .orderedDescending }
  }
}
