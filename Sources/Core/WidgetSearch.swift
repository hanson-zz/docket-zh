import Foundation

/// How the widget library matches what someone types.
///
/// A name typed the way people actually type it: the Chinese name, its
/// pinyin ("tianqi"), its initials ("tq"), the English name ("weather") or a
/// common synonym ("番茄钟" for 专注计时). Matching is case and space blind.
public enum WidgetSearch {
    /// English names and synonyms by `WidgetKind.rawValue`.
    public static let keywords: [String: [String]] = [
        "clock": ["clock", "time", "表盘", "时间"],
        "world": ["world clock", "timezone", "时区"],
        "stopwatch": ["stopwatch", "计时器"],
        "timer": ["timer", "focus", "pomodoro", "番茄钟", "专注", "倒计时"],
        "time-insights": ["time insights", "screen time", "activity", "usage", "屏幕使用时间", "活跃时间", "时间统计", "应用使用"],
        "progress": ["progress", "进度", "今年", "本月"],
        "countdown": ["countdown", "倒数"],
        "alarm": ["alarm", "闹铃", "起床"],
        "calendar": ["calendar", "event", "日程", "会议"],
        "reminders": ["reminders", "todo", "待办"],
        "notes": ["notes", "sticky", "备忘", "笔记"],
        "music": ["music", "now playing", "spotify", "音乐", "歌曲", "播放", "网易云", "netease", "cloudmusic", "qq音乐", "qq 音乐", "qqmusic", "小宇宙", "播客", "podcast", "xiaoyuzhou"],
        "minesweeper": ["minesweeper", "mines", "mine", "game", "puzzle", "saolei", "扫雷", "地雷", "游戏", "小游戏", "益智"],
        "pull-tooth": ["pull a tooth", "tooth", "teeth", "hippo", "red panda", "dentist", "game", "party game", "baya", "拔牙", "牙齿", "河马", "小熊猫", "小游戏", "游戏", "派对", "啊呜"],
        "shiba-match": ["shiba match", "memory", "match", "pairs", "flip", "cards", "concentration", "shiba", "dog", "game", "fanfanle", "柴犬翻翻乐", "翻翻乐", "翻牌", "记忆", "配对", "连连看", "柴犬", "小狗", "小游戏", "游戏", "益智"],
        "divination": ["fortune", "fortune stick", "iching", "i ching", "yijing", "zhouyi", "hexagram", "oracle", "divination", "bugua", "卜卦", "抽签", "求签", "每日一签", "签", "易经", "周易", "算卦", "起卦", "六十四卦", "铜钱", "解忧书", "答案", "占卜", "运势"],
        "cassette": ["cassette", "tape", "walkman", "boombox", "deck", "retro", "磁带", "卡带", "复古", "随身听", "收录机", "卡座", "机芯", "音乐", "播放"],
        "battery": ["battery", "电量", "充电", "磁吸充电站", "magnetic"],
        "system": ["system", "cpu", "memory", "内存", "处理器"],
        "network": ["network", "speed", "网速", "流量", "wifi", "wi-fi", "信号", "无线"],
        "ai-usage": ["codex", "ai", "chatgpt", "openai", "用量", "额度"],
        "shortcut": ["shortcuts", "自动化"],
        "airdrop": ["airdrop", "传文件"],
        "weather": ["weather", "forecast", "温度", "下雨", "预报"],
        "stock": ["stock", "股市", "行情"],
        "watchlist": ["watchlist", "stocks", "股票"],
        "crypto": ["crypto", "bitcoin", "btc", "比特币", "币"],
        "photos": ["photos", "照片", "图片"],
        "screenshots": ["screenshots", "截屏"],
        "downloads": ["downloads", "下载文件夹"],
        "file-shelf": ["file shelf", "drop", "暂存", "拖放"],
        "clipboard": ["clipboard", "paste", "粘贴板", "复制", "拷贝"],
        "color-picker": ["color picker", "colour", "颜色", "吸管"],
        "capture": ["capture", "screenshot", "截屏", "录屏"],
        "emoji": ["emoji", "表情"],
        "search": ["search", "搜索", "查找"],
        "volume": ["volume", "sound", "声音"],
        "toggles": ["toggles", "quick", "开关", "深色模式"],
        "github": ["github", "git", "仓库"],
        // 「算」合并了计算器、单位换算和汇率换算，三种叫法都找得到它。
        "calculator": ["calculator", "calc", "计算", "计算器", "converter", "unit", "换算", "单位", "单位换算",
                       "currency", "exchange", "汇率", "汇率换算", "美元", "人民币"],
        "mail": ["mail", "email", "邮箱", "未读"],
        "recorder": ["recorder", "voice memo", "录音机"],
        "bookmarks": ["bookmarks", "links", "网址", "链接"],
        "app-switcher": ["app switcher", "running apps", "切换应用", "运行中"],
        "wallpaper": ["wallpaper", "背景", "桌面"],
        "microphone": ["microphone", "mic", "mute", "静音", "camera", "摄像头", "隐私"],
        "gauges": ["gauges", "disk", "storage", "磁盘", "存储", "仪表"],
        "posture": ["posture", "stand up", "break", "站起来", "休息"],
        "todo": ["todo", "tasks", "待办", "清单"],
        "ambient": ["ambient", "white noise", "rain", "白噪音", "雨声"],
        "lunar": ["lunar", "holiday", "农历", "节假日", "调休"],
        "trash": ["trash", "bin", "垃圾桶", "回收站"],
        "habit": ["habit", "streak", "打卡", "习惯"],
        "week": ["week", "agenda", "本周", "日程"],
        "app-volume": ["app volume", "mixer", "音量"],
        "radio": ["radio", "fm", "电台", "广播"],
        "anniversary": ["anniversary", "birthday", "生日", "倒数日"],
        "water": ["water", "drink", "hydration", "喝水", "饮水"],
        "translate": ["translate", "translation", "英文", "中英"],
        "pet": ["pet", "tamagotchi", "red panda", "宠物", "小熊猫", "养成"],
        "perfect-day": ["bamboo", "basket", "leaf", "badge", "rings", "三环", "今日三环", "竹篮", "竹叶", "金竹叶", "小熊猫", "满篮", "满篮一天", "丰收一天", "小有收获", "打卡汇总", "徽章", "成就"],
        "slacker": ["slacker", "moyu", "mo yu", "my", "摸鱼", "下班", "上班", "倒计时", "下班倒计时", "发薪", "发工资", "工资", "薪水", "周五", "周末", "打工", "打工人", "赚钱"],
        "ai-assistant": ["ai assistant", "assistant", "chat", "ask", "deepseek", "kimi", "doubao", "豆包", "通义", "千问", "元宝", "文心", "智谱", "gemini", "perplexity", "grok", "提问", "问答", "对话", "大模型", "小熊猫", "任意门", "ai portal", "portal"],
        "podcast": ["podcast", "podcasts", "bokee", "bk", "小宇宙", "xiaoyuzhou", "xyz", "订阅", "单集", "节目"],
    ]

    /// The pinyin of `text` without tones, as one run ("tianqi") and as its
    /// initials ("tq"). Latin words pass through whole.
    public static func pinyin(_ text: String) -> (full: String, initials: String) {
        let latin = (text.applyingTransform(.toLatin, reverse: false) ?? text)
            .applyingTransform(.stripDiacritics, reverse: false) ?? text
        let words = latin.lowercased().split { !$0.isLetter && !$0.isNumber }
        return (words.joined(), String(words.compactMap(\.first)))
    }

    private static func squash(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    /// Whether `query` matches any of `names` (or the kind's keywords).
    public static func matches(_ query: String, names: [String], kind: String) -> Bool {
        let q = squash(query)
        guard !q.isEmpty else { return true }
        let texts = names + (keywords[kind] ?? [])
        for text in texts {
            if squash(text).contains(q) { return true }
            let p = pinyin(text)
            if p.full.contains(q) { return true }
            // Initials only from the start, so "q" alone does not match half the library.
            if q.count >= 2, p.initials.hasPrefix(q) { return true }
        }
        return false
    }

    /// The permission a kind cannot work without, for the library's badge.
    /// Optional ones (weather's location, clipboard's paste-on-click) are left out.
    public static let permissions: [String: String] = [
        "calendar": "日历",
        "week": "日历",
        "reminders": "提醒事项",
        "mail": "自动化（邮件）",
        "music": "自动化（音乐 App）",
        "cassette": "自动化（音乐 App）",
        "recorder": "麦克风",
        "app-volume": "录制系统音频",
        "trash": "完全磁盘访问权限",
        "capture": "屏幕录制",
    ]
}
