import Foundation
import LocalOCRCore

/// What ⌘F in Settings can find: every card, by its title and the names of the settings inside it.
/// The card title must match the title the page passes to `settingsCard` / `card`, so a hit can scroll to it.
struct SettingsSearchEntry: Identifiable, Hashable {
    let tab: SettingsTab
    let lexiconSection: LexiconSection?
    let zh: String
    let en: String
    let keywords: [String]

    var id: String { "\(tab.rawValue)/\(lexiconSection.map { "\($0)" } ?? "")/\(zh)" }
    func title(_ lang: AppLanguage) -> String { L10n.t(zh, en, lang) }

    init(_ tab: SettingsTab, _ zh: String, _ en: String, section: LexiconSection? = nil, _ keywords: [String] = []) {
        self.tab = tab
        self.lexiconSection = section
        self.zh = zh
        self.en = en
        self.keywords = keywords
    }
}

enum SettingsSearch {
    static let index: [SettingsSearchEntry] = [
        .init(.general, "语言与快捷键", "Language & shortcuts", ["界面语言", "language", "快捷键", "shortcut", "hotkey", "截屏识别", "capture", "取色", "长截屏", "会议录制", "录音", "meeting", "recording", "microphone", "mic", "麦克风", "audio", "音频", "permission", "权限", "screen recording", "录屏", "屏幕录制", "红点", "red dot", "状态栏", "提示音", "sound", "引导", "onboarding", "运行环境"]),
        .init(.general, "取色与长截屏", "Color picker & scrolling capture", ["色号", "HEX", "RGB", "color", "阴影", "shadow", "长截屏", "scroll", "保存位置", "PNG", "PDF", "Markdown"]),
        .init(.general, "这台 Mac", "This Mac", ["芯片", "内存", "chip", "memory", "硬件", "hardware", "组件", "Whisper", "FFmpeg", "microphone", "mic", "麦克风", "audio", "音频", "permission", "权限", "screen recording", "录屏", "屏幕录制"]),
        .init(.general, "文件位置", "Folders", ["目录", "folder", "模型文件夹", "path"]),
        .init(.general, "更新", "Updates", ["版本", "version", "升级", "update", "下载"]),
        .init(.general, "备份与迁移", "Backup & migration", ["导出", "导入", "export", "import", "备份", "backup", "换 Mac"]),
        .init(.appearance, "外观", "Appearance", ["深色", "浅色", "dark", "light", "主题", "theme", "动效", "hover", "悬停"]),
        .init(.appearance, "控制中心布局", "Control Center layout", ["菜单栏", "menu bar", "弹窗", "popover", "组件", "tile", "尺寸", "size"]),
        .init(.ocr, "识别方式", "Recognition", ["OCR", "截屏识别", "批量识别", "engine", "引擎", "Vision", "精识别", "冻屏", "冻结", "freeze", "下拉菜单", "菜单"]),
        .init(.ocr, "计算设备", "Compute", ["CPU", "GPU", "硬件加速", "accelerat"]),
        .init(.ocr, "模型内存", "Model memory", ["释放", "unload", "内存", "memory", "预加载", "preload", "闲置"]),
        .init(.ocr, "PDF、漫画和整本书", "PDFs, manga and whole books", ["批量", "batch", "PDF", "cbz", "竖排"]),
        .init(.translation, "翻译引擎", "Translation engine", ["Google", "微软", "Microsoft", "Apple", "离线", "offline", "API Key", "DeepSeek", "OpenAI", "Claude", "Gemini", "Ollama", "目标语言", "target language", "草稿", "draft"]),
        .init(.translation, "翻译风格与自动化", "Style & automation", ["风格", "style", "字幕翻译", "剪贴板", "clipboard", "翻译记忆", "自动翻译"]),
        .init(.translation, "漫画翻译", "Manga translation", ["拟声词", "SFX", "气泡", "bubble", "竖排", "压缩", "擦除"]),
        .init(.translation, "术语和指定译法", "Terms and required translations", ["术语", "glossary", "词库", "译法"]),
        .init(.translation, "翻译记忆与测试", "Translation memory & test", ["翻译记忆", "memory", "清空", "测试", "test"]),
        .init(.subtitle, "语音识别", "Speech recognition", ["Whisper", "语音模型", "音频语言", "speech", "拖入", "会议录制", "录音", "meeting", "recording", "microphone", "mic", "麦克风", "audio", "音频"]),
        .init(.subtitle, "字幕格式与保存位置", "Format & output folder", ["SRT", "ASS", "VTT", "TXT", "格式", "format", "保存", "output"]),
        .init(.subtitle, "这次用的词", "Terms for this session", ["场景", "scene", "热词"]),
        .init(.subtitle, "术语纠错与校对", "Term correction & proofreading", ["纠错", "correction", "校对", "proofread", "大模型", "读音", "拼写", "Qwen"]),
        .init(.lexicon, "每个模型的提示名额", "Prompt room per model", ["提示词", "prompt", "token", "名额", "quota"]),
        .init(.lexicon, "这次用的词", "This job's terms", section: .session, ["场景", "scene", "人名", "热词", "错 → 对", "提示名额", "quota", "份额"]),
        .init(.lexicon, "钉住的词", "Pinned terms", section: .pinned, ["钉住", "pin"]),
        .init(.lexicon, "自动挑的相关词", "Related terms", section: .hits, ["相关", "related", "命中"]),
        .init(.lexicon, "常用领域词", "Domain terms", section: .tree, ["词库树", "tree", "文件夹", "folder", "勾选", "领域"]),
        .init(.lexicon, "专业程度", "Termness", section: .tree, ["日常词", "门槛", "everyday", "threshold"]),
        .init(.lexicon, "自动纠错", "Automatic correction", section: .pool, ["纠错", "correction", "同音", "读音"]),
        .init(.lexicon, "最近自动改过的地方", "Recent automatic fixes", section: .pool, ["纠错", "correction", "改过", "history"]),
        .init(.lexicon, "学到的纠错", "Learned corrections", section: .learned, ["学到", "learned", "校对"]),
        .init(.lexicon, "场景预设", "Scene presets", section: .presets, ["场景", "scene", "preset", "会议"]),
        .init(.lexicon, "词库源", "Term sources", section: .sources, ["下载", "安装", "install", "MeSH", "IATE", "TBX", "医学", "法律", "金融", "计算机", "GitHub", "scel", "镜像"]),
        .init(.lexicon, "Picktype 整理的分层词库", "Curated layered lexicons", section: .sources, ["下载", "安装", "install", "Wikidata", "领域", "医学", "法律"]),
        .init(.lexicon, "从官方网站下载到本机", "Download from the official site", section: .sources, ["MeSH", "IATE", "许可", "license", "下载"]),
        .init(.lexicon, "其他开源词表", "Other open word lists", section: .sources, ["开源", "open source", "词表", "下载"]),
        .init(.lexicon, "从 GitHub、链接或文件安装", "Install from GitHub, a link or a file", section: .sources, ["GitHub", "链接", "link", "scel", "TBX", "导入", "import"]),
        .init(.lexicon, "我的词库", "My lexicons", section: .mine, ["术语表", "glossary", "新建", "导入", "导出", "Finder"]),
        .init(.models, "正在使用的模型", "Models in use", ["模型选择", "精识别", "版面", "layout", "翻译模型", "模型"]),
        .init(.models, "已安装模型概览", "Installed overview", ["已安装", "占用", "空间", "disk", "目录", "folder"]),
        .init(.modelLibrary, "全部模型", "All models", ["模型管理", "模型下载", "模型库", "下载", "download", "Hugging Face", "镜像", "mirror", "删除", "卸载", "评分", "排行榜", "benchmark", "OmniDocBench", "Open ASR", "Whisper", "Qwen", "Hy-MT", "PaddleOCR"]),
        .init(.lan, "局域网服务", "LAN service", ["Wi-Fi", "手机", "iPad", "浏览器", "browser", "二维码", "QR", "地址", "端口", "访问码", "access code", "密码"]),
        .init(.lan, "上传结果保存位置", "Where uploads are saved", ["上传", "upload", "保存", "folder"]),
        .init(.advanced, "运行时硬件诊断", "Runtime diagnostics", ["高级", "诊断", "diagnostics", "MLX", "GPU", "内存", "memory", "wired", "加速器", "neural"]),
        .init(.advanced, "框架底层参数", "Framework parameters", ["高级", "MLX", "wired", "cache", "缓存", "CoreML", "ONNX", "Vision", "识别级别", "VAD", "语音", "说话人", "恢复默认", "撤销"]),
        .init(.advanced, "单模型微调参数", "Per-model parameters", ["高级", "VLM", "max_tokens", "batch", "temperature", "温度", "top_p", "repetition", "重复惩罚", "prefix", "投机解码", "score_thresh", "阈值", "dilate", "外扩"]),
        .init(.diagnostics, "AI 排障提示词", "AI troubleshooting prompts", ["排障", "诊断", "Prompt", "提示词", "ChatGPT", "Gemini", "Claude", "Agent", "修复建议", "picktype-fix"]),
        .init(.diagnostics, "诊断日志与导出", "Diagnostic logs & export", ["日志", "log", "zip", "导出", "清理", "脱敏", "server.log", "app.jsonl"]),
        .init(.diagnostics, "本机只读调试接口", "Local read-only debug interfaces", ["MCP", "CLI", "命令行", "调试", "Token", "127.0.0.1", "47832"]),
    ]

    /// Entries whose title, tab name or keywords contain every word of the query, best matches first.
    static func results(for query: String, lang: AppLanguage) -> [SettingsSearchEntry] {
        let words = query.lowercased().split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
        guard !words.isEmpty else { return [] }
        func haystack(_ e: SettingsSearchEntry) -> String {
            ([e.zh, e.en, e.tab.localizedTitle(.zhHans), e.tab.localizedTitle(.en)] + e.keywords).joined(separator: " ").lowercased()
        }
        func score(_ e: SettingsSearchEntry) -> Int {
            let title = e.title(lang).lowercased()
            return words.reduce(0) { $0 + (title.contains($1) ? 2 : 0) + (title.hasPrefix($1) ? 1 : 0) }
        }
        return index
            .filter { e in let h = haystack(e); return words.allSatisfy { h.contains($0) } }
            .sorted { score($0) > score($1) }
    }
}
