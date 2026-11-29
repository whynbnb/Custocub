import Foundation

/// 读取应用包内的本地化名称。
///
/// 系统应用的 `Info.plist` 通常只写英文名称，中文名称放在资源里：
/// 新系统使用 `Contents/Resources/InfoPlist.loctable`（按语言分区的字典），
/// 第三方和旧应用使用 `<语言>.lproj/InfoPlist.strings`。
/// 这里把两种来源都收集成「语言 → 名称」，界面切换语言时无需重新扫描。
enum AppNameLocalizer {
    /// 应用界面支持的语言，与 `AppLanguage` 的 `languageCode` 保持一致。
    static let supportedLanguages = ["zh-Hans", "en"]

    /// `InfoPlist.loctable` 里的语言键，按优先级排列。
    private static let tableKeys: [String: [String]] = [
        "zh-Hans": ["zh_CN", "zh-Hans", "zh_Hans", "zh-CN", "zh"],
        "en": ["en", "en_US", "Base"]
    ]

    /// `<语言>.lproj` 目录名，按优先级排列。
    private static let directoryNames: [String: [String]] = [
        "zh-Hans": ["zh_CN.lproj", "zh-Hans.lproj", "zh-CN.lproj", "zh_Hans.lproj", "zh.lproj"],
        "en": ["en.lproj", "Base.lproj"]
    ]

    /// 收集应用包提供的本地化名称。与 `fallbackName` 相同的条目会被省略，
    /// 避免在快照里保存没有意义的重复名称。
    static func names(resourcesURL: URL, fallbackName: String) -> [String: String]? {
        let table = NSDictionary(contentsOf: resourcesURL.appendingPathComponent("InfoPlist.loctable"))
            as? [String: Any]

        var result: [String: String] = [:]
        for language in supportedLanguages {
            var localized: String?

            if let table {
                for key in tableKeys[language] ?? [] {
                    if let entry = table[key] as? [String: Any], let value = name(in: entry) {
                        localized = value
                        break
                    }
                }
            }

            if localized == nil {
                for directory in directoryNames[language] ?? [] {
                    let url = resourcesURL
                        .appendingPathComponent(directory, isDirectory: true)
                        .appendingPathComponent("InfoPlist.strings")
                    if let entry = readStrings(at: url), let value = name(in: entry) {
                        localized = value
                        break
                    }
                }
            }

            guard let localized, localized != fallbackName else { continue }
            result[language] = localized
        }

        return result.isEmpty ? nil : result
    }

    /// 从名称表里取指定语言的名称。中文变体统一回退到简体中文。
    static func name(for language: String, in names: [String: String]) -> String? {
        if let exact = names[language], AppRecord.hasVisibleText(exact) {
            return exact
        }
        if language.hasPrefix("zh"), let chinese = names["zh-Hans"], AppRecord.hasVisibleText(chinese) {
            return chinese
        }
        if !language.hasPrefix("zh"), let english = names["en"], AppRecord.hasVisibleText(english) {
            return english
        }
        return nil
    }

    /// 旧快照没有保存名称表时，按安装路径补读一次，并在本次运行期间缓存。
    /// 应用已经卸载时直接返回 nil，不做多余的磁盘访问。
    static func cachedNames(forBundleAt path: String, fallbackName: String) -> [String: String]? {
        cache.lock.lock()
        if let cached = cache.values[path] {
            cache.lock.unlock()
            return cached.isEmpty ? nil : cached
        }
        cache.lock.unlock()

        var resolved: [String: String] = [:]
        let bundleURL = URL(fileURLWithPath: path)
        let contentsResources = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let hasContents = FileManager.default.fileExists(atPath: contentsResources.path)
        let resources = hasContents ? contentsResources : bundleURL

        if hasContents || FileManager.default.fileExists(atPath: bundleURL.path) {
            resolved = names(resourcesURL: resources, fallbackName: fallbackName) ?? [:]
        }

        cache.lock.lock()
        cache.values[path] = resolved
        cache.lock.unlock()
        return resolved.isEmpty ? nil : resolved
    }

    // MARK: - 解析

    private static func name(in entry: [String: Any]) -> String? {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = entry[key] as? String, AppRecord.hasVisibleText(value) {
                return value
            }
        }
        return nil
    }

    /// `.strings` 通常是编译后的二进制 plist，少数旧应用仍是文本格式。
    private static func readStrings(at url: URL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        if let dictionary = NSDictionary(contentsOf: url) as? [String: Any] {
            return dictionary
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let plist = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] {
            return plist
        }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return parseTextStrings(text)
    }

    /// 极简 `"key" = "value";` 解析，只覆盖旧式文本 `.strings`。
    private static func parseTextStrings(_ text: String) -> [String: Any]? {
        var result: [String: Any] = [:]

        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("\""),
                  let separator = line.range(of: "\" = \"") else { continue }
            let key = String(line[line.index(after: line.startIndex)..<separator.lowerBound])
            let remainder = line[separator.upperBound...]
            guard let end = remainder.range(of: "\";") else { continue }
            result[key] = String(remainder[..<end.lowerBound]).replacingOccurrences(of: "\\\"", with: "\"")
        }

        return result.isEmpty ? nil : result
    }

    // MARK: - 缓存

    private final class NameCache: @unchecked Sendable {
        let lock = NSLock()
        var values: [String: [String: String]] = [:]
    }

    private static let cache = NameCache()
}
