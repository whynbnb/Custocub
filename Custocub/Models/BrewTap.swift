import Foundation

/// 一个已经通过 `brew tap` 安装到本机的 Tap。
///
/// 数据来自 `brew tap-info --json --installed`。第三方 Tap 的目录
/// 就是本地克隆仓库里的 `.rb` 文件，因此添加 Tap 后无需再访问网络
/// 就能列出其中的 Formula 与 Cask。
struct BrewTapInfo: Identifiable, Hashable, Sendable {
    var name: String
    var user: String
    var repo: String
    /// Tap 的 Git 远端地址，可能为空。
    var remote: String?
    /// Tap 在本机的克隆路径。
    var path: String?
    var isOfficial: Bool
    var isTrusted: Bool
    var formulaNames: [String]
    var caskTokens: [String]
    var formulaFiles: [String]
    var caskFiles: [String]
    var head: String?
    var lastCommit: String?
    var branch: String?
    var usesCustomRemote: Bool

    var id: String { name }

    var formulaCount: Int {
        Self.uniqueCount(names: formulaNames, files: formulaFiles)
    }

    var caskCount: Int {
        Self.uniqueCount(names: caskTokens, files: caskFiles)
    }

    var packageCount: Int { formulaCount + caskCount }

    var repositoryURL: URL? {
        guard let remote, let url = URL(string: remote) else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https":
            return url
        default:
            return nil
        }
    }

    var pathURL: URL? {
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    var headShort: String? {
        guard let head, !head.isEmpty else { return nil }
        return String(head.prefix(8))
    }

    /// 仓库地址的简短写法，用于 Tap 列表。
    var remoteLabel: String? {
        guard let remote else { return nil }
        if let repositoryURL {
            var text = repositoryURL.absoluteString
            for prefix in ["https://", "http://"] where text.hasPrefix(prefix) {
                text.removeFirst(prefix.count)
                break
            }
            if text.hasSuffix("/") { text.removeLast() }
            return text
        }
        return remote
    }

    /// `brew tap-info` 的 `last_commit` 是 Git 生成的英文相对时间。
    /// 中文界面里直接替换时间单位，保留 Git 原本的粒度，
    /// 例如 “8 weeks ago” → “8 周前”。英文界面保持原样。
    func localizedLastCommit(locale: Locale) -> String? {
        guard let lastCommit, !lastCommit.isEmpty else { return nil }
        guard locale.identifier.lowercased().hasPrefix("zh") else { return lastCommit }

        var text = lastCommit.lowercased()
        let replacements: [(String, String)] = [
            ("less than a minute", "不到 1 分钟"),
            ("today", "今天"),
            ("yesterday", "昨天"),
            ("seconds", "秒"),
            ("second", "秒"),
            ("minutes", "分钟"),
            ("minute", "分钟"),
            ("hours", "小时"),
            ("hour", "小时"),
            ("days", "天"),
            ("day", "天"),
            ("weeks", "周"),
            ("week", "周"),
            ("months", "个月"),
            ("month", "个月"),
            ("years", "年"),
            ("year", "年"),
            (" ago", "前"),
            (", ", " ")
        ]
        for (english, chinese) in replacements {
            text = text.replacingOccurrences(of: english, with: chinese)
        }
        return text
    }

    static func shortName(_ fullName: String) -> String {
        fullName.split(separator: "/").last.map(String.init) ?? fullName
    }

    static func fileBaseName(_ path: String) -> String {
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return name.isEmpty ? path : name
    }

    private static func uniqueCount(names: [String], files: [String]) -> Int {
        var values = Set(names.map(shortName))
        values.formUnion(files.map(fileBaseName))
        return values.count
    }
}

/// 从 Homebrew 官方安装统计里发现的第三方 Tap。
///
/// 匿名统计里的第三方包名形如 `user/tap/name`，按前两段汇总
/// 就能得到 Tap 级别的下载量。它比 GitHub topic 更能反映
/// 实际仍在使用的 Tap，而且复用了 Homebrew 自己的数据源。
struct BrewDiscoveredTap: Identifiable, Codable, Hashable, Sendable {
    var name: String
    var downloads: Int
    var formulaCount: Int
    var caskCount: Int
    /// 下载量最高的几个包，用于在列表里补充上下文。
    var topPackages: [String]

    var id: String { name }
    var packageCount: Int { formulaCount + caskCount }
}

/// 发现列表的磁盘缓存。
struct BrewTapDiscoverySnapshot: Codable, Sendable {
    static let currentVersion = 1

    var version: Int
    var fetchedAt: Date
    var taps: [BrewDiscoveredTap]
}

/// 添加 Tap 时解析出来的命令。
struct BrewTapRequest: Sendable {
    /// `user/repo` 形式的标准 Tap 名。
    let name: String
    /// 直接传给 `brew` 的参数，例如 `["tap", "user/repo"]`。
    let arguments: [String]

    /// 接受 `user/repo`、`https://github.com/user/homebrew-repo`
    /// 以及 `git@github.com:user/homebrew-repo.git`。
    ///
    /// 非 GitHub 的自定义远端使用 `user/repo URL` 两段形式；
    /// 第一段是 Tap 名，第二段是任意 Git 地址。
    static func parse(_ raw: String) -> BrewTapRequest? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count <= 2 else { return nil }

        // 两段形式：user/repo URL，可指向 GitHub 之外的自定义远端。
        if tokens.count == 2 {
            guard let name = tapName(from: tokens[0]),
                  isRepositoryURL(tokens[1]) else { return nil }
            return BrewTapRequest(name: name, arguments: ["tap", name, tokens[1]])
        }

        let single = tokens[0]
        if single.contains("://") || single.hasPrefix("git@") {
            guard let repository = githubRepository(from: single),
                  let repo = stripHomebrewPrefix(repository.repo) else { return nil }
            let name = "\(repository.owner)/\(repo)"
            return BrewTapRequest(name: name, arguments: ["tap", name, single])
        }

        guard let name = tapName(from: single) else { return nil }
        return BrewTapRequest(name: name, arguments: ["tap", name])
    }

    /// 把 `user/repo` 或 `user/homebrew-repo` 归一成 Tap 名。
    private static func tapName(from text: String) -> String? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              isValidComponent(String(parts[0])),
              let repo = stripHomebrewPrefix(String(parts[1])) else { return nil }
        return "\(parts[0])/\(repo)"
    }

    private static func isRepositoryURL(_ text: String) -> Bool {
        text.contains("://") || text.hasPrefix("git@")
    }

    private static func githubRepository(from text: String) -> (owner: String, repo: String)? {
        var path: String

        if text.hasPrefix("git@github.com:") {
            path = String(text.dropFirst("git@github.com:".count))
        } else if let url = URL(string: text),
                  url.host?.lowercased() == "github.com" {
            path = url.path
        } else {
            return nil
        }

        path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.hasSuffix(".git") { path.removeLast(4) }
        let parts = path.split(separator: "/")
        guard parts.count == 2,
              isValidComponent(String(parts[0])),
              isValidComponent(String(parts[1])) else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    private static func stripHomebrewPrefix(_ repo: String) -> String? {
        let cleaned = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.hasPrefix("homebrew-")
            ? String(cleaned.dropFirst("homebrew-".count))
            : cleaned
        guard isValidComponent(base) else { return nil }
        return base
    }

    private static func isValidComponent(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let allowed = CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "._-@"))
        return text.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
