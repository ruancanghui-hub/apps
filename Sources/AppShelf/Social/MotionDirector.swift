import Foundation

/// A candidate is one observed gesture / reaction, not a whole application.
struct MotionDirector {
    typealias Signal = InteractionScan.Signal
    struct Action {
        let source: Signal?
        let effect: MotionEffect
        let score: Int
        let phase: Int
        var subject: String { source?.subject ?? "" }
        var verb: String { source?.action ?? "" }
    }
    let brief: SocialBrief
    let scan: InteractionScan
    let pictures: [URL]
    let actions: [Action]
    let brand: String
    let english: String
    let seed: Int
    let volumes: [Int]

    init(brief: SocialBrief, scan: InteractionScan, imports: [URL]) {
        self.brief = brief
        self.scan = scan
        pictures = scan.images + imports
        brand = Self.clean(brief.name, 40).nonEmpty ?? "App"
        english = Self.clean(SocialLanguage.englishName(brief), 40).nonEmpty ?? "App"
        volumes = Array(scan.amounts.filter { $0 > 0 && $0 < 10000 }.prefix(4))
        var ranked: [Action] = scan.signals.map(Self.candidate)
        ranked.sort { (first: Action, second: Action) -> Bool in
            if first.score == second.score { return first.verb + first.subject < second.verb + second.subject }
            return first.score > second.score
        }
        var kinds = Set<MotionEffect>()
        var pool = ranked.filter { kinds.insert($0.effect).inserted }
        if pool.count < 4 {
            for a in ranked where pool.count < 4 && !pool.contains(where: { $0.source == a.source }) {
                pool.append(a)
            }
        }
        let fallback: [MotionEffect] = [.identity, .arrange, .develop, .reveal]
        for (index, effect) in fallback.enumerated() where pool.count < 4 {
            pool.append(Action(source: nil, effect: effect, score: -10, phase: index))
        }
        actions = Array(pool.prefix(8))
        let words: String = ranked.prefix(12).map { $0.subject + $0.verb }.joined()
        let names: String = pictures.prefix(6).map(\.lastPathComponent).joined()
        let signature = words + names + brief.summary + brief.highlights.joined()
        seed = signature.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 65521 }
    }

    static func clean(_ value: String, _ count: Int) -> String {
        String(value.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ").prefix(count))
    }

    static func candidate(_ s: Signal) -> Action {
        let verb = s.action
        let object = s.subject
        let (effect, phase, benefit): (MotionEffect, Int, Int)
        switch (verb, object) {
        case ("fill", _), ("burn", _): (effect, phase, benefit) = (.fill, 2, 105)
        case ("select", "apps"): (effect, phase, benefit) = (.choose, 0, 84)
        case ("drag", "duration"): (effect, phase, benefit) = (.adjust, 1, 79)
        case ("select", "photo"): (effect, phase, benefit) = (.develop, 1, 68)
        case ("record", "water"), ("select", "water"), ("select", "drink"): (effect, phase, benefit) = (.choose, 0, 96)
        case ("drag", "water"), ("adjust", _), ("slide", _): (effect, phase, benefit) = (.adjust, 1, 91)
        case ("input", _), ("search", _), ("type", _): (effect, phase, benefit) = (.typing, 0, 49)
        case ("layout", _), ("generate", _), ("shuffle", _), ("shake", _): (effect, phase, benefit) = (.arrange, 2, 84)
        case ("export", _), ("share", _), ("save", _):
            (effect, phase, benefit) = (.reveal, 3, verb == "export" ? 80 : 27)
        case ("capture", _), ("filter", _), ("crop", _), ("edit", "photo"), ("edit", "image"):
            (effect, phase, benefit) = (.develop, 1, 61)
        case ("timer", "limit"): (effect, phase, benefit) = (.dial, 2, 90)
        case ("timer", _), (_, "timer"), ("countdown", _), ("focus", _): (effect, phase, benefit) = (.dial, 1, 58)
        case ("complete", _), ("toggle", _), ("check", _): (effect, phase, benefit) = (.tick, 2, 44)
        case ("play", _), ("record", _), ("pause", _), (_, "audio"): (effect, phase, benefit) = (.sound, 1, 52)
        case ("draw", _), (_, "map"), (_, "chart"): (effect, phase, benefit) = (.trace, 2, 53)
        case ("swipe", _), ("drag", _), ("scroll", _), ("pinch", _): (effect, phase, benefit) = (.swipe, 1, 22)
        case ("select", _), (_, "pet"), (_, "character"): (effect, phase, benefit) = (.choose, 0, 46)
        default: (effect, phase, benefit) = (.touch, 0, 0)
        }
        let quality = ["control", "button", "screen", "unknown"].contains(object) ? -38 : 0
        return Action(
            source: s, effect: effect,
            score: benefit + min(45, s.weight) + max(-30, min(24, (s.weight - 60) / 2)) + quality, phase: phase)
    }

    static let verbs: [String: (String, String)] = [
        "input": ("输入", "Type"), "search": ("搜索", "Search"), "tap": ("轻点", "Tap"),
        "longPress": ("长按", "Press and hold"),
        "drag": ("拖动", "Drag"), "swipe": ("滑动", "Swipe"), "slide": ("滑动", "Slide"), "pinch": ("缩放", "Zoom"),
        "scroll": ("滚动", "Scroll"), "layout": ("排版", "Arrange"), "shake": ("摇动", "Shake"),
        "shuffle": ("重新排列", "Shuffle"),
        "fill": ("填色", "Fill"), "burn": ("点燃", "Burn"), "drop": ("落入", "Drop"), "export": ("导出", "Export"),
        "share": ("分享", "Share"), "save": ("保存", "Save"), "complete": ("完成", "Complete"), "timer": ("启动", "Start"),
        "focus": ("启动", "Start"), "play": ("播放", "Play"), "pause": ("暂停", "Pause"), "draw": ("绘制", "Draw"),
        "record": ("记录", "Record"), "generate": ("生成", "Create"), "select": ("选择", "Choose"), "edit": ("编辑", "Edit"),
        "capture": ("拍摄", "Capture"), "filter": ("筛选", "Filter"), "crop": ("裁剪", "Crop"), "toggle": ("切换", "Toggle"),
        "adjust": ("调整", "Adjust"), "start": ("开始", "Start"), "add": ("添加", "Add"), "track": ("跟踪", "Track"),
    ]
    static let subjects: [String: (String, String)] = [
        "duration": ("时长", "the duration"), "limit": ("限时使用", "a timed session"), "apps": ("应用", "apps"),
        "journal": ("手账", "a journal"), "text": ("文字", "text"), "image": ("图片", "an image"), "photo": ("照片", "a photo"),
        "card": ("卡片", "a card"),
        "pet": ("伙伴", "a companion"), "layout": ("版式", "the layout"), "paper": ("纸张", "the paper"),
        "jar": ("罐子", "the jar"),
        "water": ("饮水量", "water"), "timer": ("计时器", "the timer"), "task": ("任务", "a task"),
        "calendar": ("日期", "a date"),
        "document": ("文档", "a document"), "audio": ("声音", "audio"), "video": ("视频", "video"),
        "sticker": ("贴纸", "a sticker"),
        "chart": ("图表", "a chart"), "map": ("地图", "the map"), "list": ("列表", "the list"), "game": ("游戏", "the game"),
        "canvas": ("画布", "the canvas"), "keyboard": ("键盘", "the keyboard"), "postcard": ("明信片", "a postcard"),
        "note": ("便签", "a note"), "goal": ("目标", "a goal"), "color": ("颜色", "a color"), "habit": ("习惯", "a habit"),
        "progress": ("进度", "progress"), "record": ("记录", "a record"), "music": ("音乐", "music"),
        "sound": ("音效", "sound"),
        "message": ("消息", "a message"), "file": ("文件", "a file"), "drink": ("饮品", "a drink"),
    ]
    static func label(_ s: Signal, english: Bool = false) -> String {
        if s.action == "fill" && s.subject == "pet" { return english ? "Restore color" : "伙伴恢复颜色" }
        if s.action == "drag" && s.subject == "water" { return english ? "Adjust the volume" : "拖动容量尺" }
        if s.action == "drag" && s.subject == "duration" { return english ? "Adjust the time" : "拖动设置时长" }
        let v = verbs[s.action] ?? ("查看", "Explore")
        let n = subjects[s.subject] ?? ("", "")
        return english ? (v.1 + " " + n.1).trimmed : v.0 + n.0
    }

    static let platforms: [SocialPlatform] = [.douyin, .facebook, .kuaishou, .youtube]
    func movies() -> [MotionCut] {
        var history = [[Int]]()
        return Self.platforms.enumerated().map { style, platform in
            // Select each beat independently. Enforce variety in the lead and in adjacent pairs
            // without replacing a well supported action with an unrelated low-ranked control.
            let requests = [[2, 0, 1, 3], [0, 1, 2, 3], [3, 0, 1, 2], [1, 0, 2, 3]][style]
            var order = [Int]()
            for (step, wanted) in requests.enumerated() {
                let choices = actions.indices.filter { !order.contains($0) }
                func cost(_ i: Int) -> Int {
                    let a = actions[i]
                    var value = a.score - abs(a.phase - wanted) * 26 + (a.phase == wanted ? 58 : 0)
                    if a.source == nil && actions[0].source != nil { value -= 105 }
                    if a.effect == .typing && actions.contains(where: { $0.verb == "layout" }) {
                        value += style == 1 ? 21 : 58
                    }
                    for past in history {
                        if past[step] == i { value -= step == 0 ? 84 : 17 }
                        if step > 0 && past[step - 1] == order.last && past[step] == i { value -= 32 }
                    }
                    return value + (seed + i * 13 + style * 5) % 7
                }
                let best = choices.max { cost($0) < cost($1) }!
                order.append(best)
            }
            history.append(order)
            return make(platform, style, order.map { actions[$0] })
        }
    }
}
