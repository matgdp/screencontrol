import Foundation

struct ChromeProfile: Identifiable, Equatable {
    var id: String
    var name: String
}

struct ChromeTab: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var url: String
    var included = true
    var canRestore: Bool { ChromeTabPlan.isRestorable(url) }
}

struct ChromeWindowHandle: Codable, Equatable, Hashable {
    var session: String
    var windowID: Int
}

struct ChromeWindowState: Codable, Equatable {
    var source: ChromeWindowHandle
    var tabs: [ChromeTab]
    var activeTabIndex: Int
    var profileDirectory: String?
    var profileName: String?
    var selectedTabs: [ChromeTab] { tabs.filter(\.included) }
    var selectedActiveIndex: Int {
        guard tabs.indices.contains(activeTabIndex), tabs[activeTabIndex].included else { return 0 }
        return tabs.prefix(activeTabIndex).filter(\.included).count
    }
}

/// Pure planning: retain intentional duplicate tabs, and never remove unrelated tabs.
enum ChromeTabPlan {
    static func isRestorable(_ string: String) -> Bool {
        guard !string.unicodeScalars.contains(where: { $0.value < 32 }),
              let url = URL(string: string), let scheme = url.scheme?.lowercased() else { return false }
        switch scheme {
        case "http", "https": return url.host?.isEmpty == false
        case "chrome", "chrome-extension": return url.host?.isEmpty == false
        case "about": return string.lowercased() == "about:blank"
        case "file": return url.isFileURL
        default: return false
        }
    }

    static func key(_ string: String) -> String {
        guard var parts = URLComponents(string: string) else { return string }
        parts.scheme = parts.scheme?.lowercased(); parts.host = parts.host?.lowercased()
        if parts.path.isEmpty, parts.host != nil { parts.path = "/" }
        return parts.string ?? string
    }

    static func missing(saved: [String], existing: [String]) -> [String] {
        var available = Dictionary(existing.map { (key($0), 1) }, uniquingKeysWith: +)
        return saved.filter { url in
            let normalized = key(url)
            if let count = available[normalized], count > 0 { available[normalized] = count - 1; return false }
            return true
        }
    }

    static func matchedIndices(saved: [String], existing: [String]) -> [Int?] {
        var used = Set<Int>()
        return saved.map { url in
            let index = existing.indices.first { !used.contains($0) && key(existing[$0]) == key(url) }
            if let index { used.insert(index) }
            return index
        }
    }
}

enum ChromeProfileCatalog {
    static func decode(_ data: Data) throws -> [ChromeProfile] {
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let profile = root?["profile"] as? [String: Any]
        let cache = profile?["info_cache"] as? [String: [String: Any]] ?? [:]
        return cache.compactMap { directory, info in
            guard validDirectory(directory) else { return nil }
            return ChromeProfile(id: directory, name: info["name"] as? String ?? directory)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func validDirectory(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && !value.contains("/") && !value.contains("\\") &&
        !value.unicodeScalars.contains { $0.value < 32 }
    }

    static func inferredProfile(title: String, profiles: [ChromeProfile]) -> ChromeProfile? {
        if profiles.count == 1 { return profiles.first }
        let candidates = profiles.filter { profile in
            let separators = [" - ", " – ", " — "]
            return separators.contains { before in separators.contains { after in
                title.hasSuffix(before + "Google Chrome" + after + profile.name)
            } }
        }
        return candidates.count == 1 ? candidates.first : nil
    }
}
