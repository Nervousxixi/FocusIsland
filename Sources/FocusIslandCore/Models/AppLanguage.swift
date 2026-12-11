import Foundation

/// Resolved UI language after resolving `.system` against `Locale.preferredLanguages`.
public enum ResolvedLanguage: Equatable, CaseIterable, Sendable {
    case zhHans
    case zhHant
    case english
    case japanese
    case french
    case spanish
    case korean
}

/// The language the whole app is shown in. `.system` follows the first preferred macOS language.
public enum AppLanguage: String, Codable, CaseIterable, Equatable, Sendable {
    case system
    case zhHans
    case zhHant
    case english
    case japanese
    case french
    case spanish
    case korean

    /// Resolves `preferredLanguages` into one of the seven supported languages. Only the first
    /// preferred language counts; anything unsupported reads the app in English.
    public static func resolved(preferredLanguages: [String]) -> ResolvedLanguage {
        guard let first = preferredLanguages.first?.lowercased() else { return .english }
        if first.hasPrefix("zh-hant")
            || first.hasPrefix("zh-tw")
            || first.hasPrefix("zh-hk")
            || first.hasPrefix("zh-mo")
            || first.contains("-hant") {
            return .zhHant
        }
        if first.hasPrefix("zh") {
            return .zhHans
        }
        // The language code alone ("ja" of "ja-JP" / "ja_JP"), so e.g. "fra" or "kok" never match.
        let code = first.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? first
        switch code {
        case "ja": return .japanese
        case "fr": return .french
        case "es": return .spanish
        case "ko": return .korean
        default: return .english
        }
    }

    /// True when the first preferred language is not one of the six translated ones.
    public static func prefersEnglish(preferredLanguages: [String]) -> Bool {
        resolved(preferredLanguages: preferredLanguages) == .english
    }

    public var effectiveLanguage: ResolvedLanguage {
        switch self {
        case .system: return Self.resolved(preferredLanguages: Locale.preferredLanguages)
        case .zhHans: return .zhHans
        case .zhHant: return .zhHant
        case .english: return .english
        case .japanese: return .japanese
        case .french: return .french
        case .spanish: return .spanish
        case .korean: return .korean
        }
    }

    public var effectiveIsEnglish: Bool {
        effectiveLanguage == .english
    }

    /// The fixed languages are always written in their own script; `.system` is localized.
    public func displayName(language: ResolvedLanguage) -> String {
        switch self {
        case .system: return L10n.t("跟随系统", "System", language: language)
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .english: return "English"
        case .japanese: return "日本語"
        case .french: return "Français"
        case .spanish: return "Español"
        case .korean: return "한국어"
        }
    }

    public func displayName(english: Bool) -> String {
        displayName(language: english ? .english : .zhHans)
    }
}

/// Inline strings: Simplified Chinese and English are written at the call site, Traditional
/// Chinese is derived from the Simplified text, and Japanese / French / Spanish / Korean are
/// looked up in `L10nCatalog` by the English text.
public enum L10n {
    /// Ordered macOS Traditional Chinese terminology replacements applied before Hans-to-Hant script conversion.
    private static let traditionalTerms: [(String, String)] = [
        ("屏幕边缘磁吸浮窗", "螢幕邊緣磁吸浮動視窗"),
        ("边缘浮窗", "邊緣浮動視窗"),
        ("专注岛", "專注島"),
        ("灵动岛", "動態島"),
        ("菜单栏", "選單列"),
        ("应用程序", "應用程式"),
        ("历史记录", "歷史記錄"),
        ("学习历史", "學習歷史"),
        ("网络连接", "網路連線"),
        ("快捷键", "快捷鍵"),
        ("钥匙串", "鑰匙圈"),
        ("自定义", "自訂"),
        ("倒计时", "倒數計時"),
        ("正计时", "正計時"),
        ("番茄钟", "番茄鐘"),
        ("浮窗", "浮動視窗"),
        ("鼠标", "滑鼠"),
        ("屏幕", "螢幕"),
        ("默认", "預設"),
        ("设置", "設定"),
        ("刷新", "重新整理"),
        ("登录", "登入"),
        ("账号", "帳號"),
        ("重启", "重新啟動"),
        ("网络", "網路"),
        ("响应", "回應"),
        ("凭据", "憑證"),
        ("配额", "配額"),
        ("信息", "資訊"),
        ("链接", "連結"),
        ("悬停", "懸停"),
        ("隐藏", "隱藏"),
        ("静音", "靜音"),
        ("软件", "軟體"),
        ("开机", "開機"),
        ("标签", "標籤"),
        ("勾选", "勾選"),
        ("插件", "外掛"),
        ("系统", "系統"),
        ("通用", "一般"),
        ("界面", "介面"),
        ("窗口", "視窗"),
        ("文件", "檔案"),
        ("复制", "複製"),
        ("切换", "切換"),
        ("展开", "展開"),
        ("收起", "收合"),
        ("点击", "點擊"),
        ("单击", "單擊"),
        ("右键", "右鍵"),
        ("拖动", "拖曳"),
        ("显示", "顯示"),
        ("开启", "開啟"),
        ("关闭", "關閉"),
        // Token Ledger and older UI wording (the script transform alone gave 緩存 / 實時 / 賬本 /
        // 數據 / 菜單 / 圖標 / 模塊 / 運行, Mainland terms in a Traditional UI).
        ("缓存", "快取"),
        ("实时", "即時"),
        ("账", "帳"),
        ("数据", "資料"),
        ("菜单", "選單"),
        ("图标", "圖示"),
        ("模块", "模組"),
        ("运行", "執行"),
        // Every 里 in the UI is the locative "in" (面板里, 设置里, 哪里), which is 裡 in Traditional
        // Chinese; the script transform keeps 里. (A future 公里 / 里程 would need an exception.)
        ("里", "裡")
    ]

    /// Whole strings whose Traditional Chinese wording is fixed. They skip `traditionalTerms`,
    /// which would otherwise rewrite a word inside them (here 刷新 → 重新整理).
    private static let traditionalOverrides: [String: String] = [
        "已隐藏（不刷新配额）": "已隱藏（不刷新配額）"
    ]

    public static func toTraditionalChinese(_ zhHans: String) -> String {
        if let fixed = traditionalOverrides[zhHans] { return fixed }
        var result = zhHans
        for (hans, hant) in traditionalTerms where result.contains(hans) {
            result = result.replacingOccurrences(of: hans, with: hant)
        }
        return (result as NSString).applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? result
    }

    public static func t(_ zh: String, _ en: String, language: ResolvedLanguage) -> String {
        switch language {
        case .english: return en
        case .zhHans: return zh
        case .zhHant: return toTraditionalChinese(zh)
        case .japanese, .french, .spanish, .korean:
            return L10nCatalog.translate(en, to: language) ?? en
        }
    }

    public static func t(_ zh: String, _ en: String, english: Bool) -> String {
        english ? en : zh
    }
}
