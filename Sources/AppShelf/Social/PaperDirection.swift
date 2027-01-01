import Foundation

/// The contact, fire front, tumbling corner and simulation use the real event times.
/// A camera path uses its own clock so a longer hold cannot make the camera arrive too soon.
struct PaperDirection: Encodable, Sendable {
    struct Chapter: Encodable, Sendable {
        let time: Double
        let title: String
        let still: Double
        let camera: String
    }
    let name: String
    let seed: Int
    let brand: String
    let title: String
    let body: String
    let task: String
    let otherNotes: [String]
    let chapters: [Chapter]
    let duration = 18.0
    let fps = 48
    let count: Int
    let isIllustrative = true
    let hold: Double
    enum Sketch: Int, Encodable, Sendable { case cat, book, sun }
    let sketch: Sketch
    let press, release, landing: Double
    let shakes: [Double]
    let heading, accent, caption: [String]
    private let rhythm: Rhythm
    var burn: Double { press + hold }
    var text: String { title + "\n\n" + body }

    private struct Rhythm: Encodable, Sendable {
        let reference: [Double]
        let actual: [Double]

        init(_ contact: Double, _ peel: Double, _ rim: Double, lead: Double, hold: Double, fire: Double, fall: Double) {
            let press = contact + lead
            let release = press + hold + (peel - contact - 0.6) * fire
            let landing = release + (rim - peel) * fall
            reference = [0, contact, contact + 0.6, peel, rim, 18]
            actual = [0, press, press + hold, release, landing, 18]
        }

        func map(_ seconds: Double, reverse: Bool = false) -> Double {
            let x = reverse ? actual : reference
            let y = reverse ? reference : actual
            let i = min(4, x.lastIndex(where: { seconds >= $0 }) ?? 0)
            let amount = (seconds - x[i]) / (x[i + 1] - x[i])
            return y[i] + amount * (y[i + 1] - y[i])
        }
    }

    /// Select example wording only from public product themes. No task history or raw
    /// snippets from the repository become captions. Signals also allocate screen time.
    static func design(
        brief: SocialBrief, subjects: Set<String>, holdMilliseconds: Int?,
        hero: String, hasRustle: Bool
    ) -> [Self] {
        let zh = String(brief.name.trimmed.prefix(32))
        let en = String(SocialLanguage.englishName(brief).prefix(40))
        let theme = ([brief.summary] + brief.highlights).joined(separator: " ").lowercased()
        let tasks = subjects.contains("task") || ["待办", "清单", "任务", "todo", "task"].contains(where: theme.contains)
        let focus = subjects.contains("timer") || ["专注", "聚焦", "focus"].contains(where: theme.contains)
        let week = ["这周", "一周", "本周", "周末", "weekly", "week"].contains(where: theme.contains)
        let count = week ? 19 : focus ? 12 : tasks ? 10 : 7
        let noun = tasks ? "待办" : "纸条"
        let when = week ? "这周" : "今天"
        let sketch: Sketch = focus ? .book : tasks ? .cat : .sun
        let subject = focus ? "读完最后两页" : tasks ? "下楼买猫粮" : "今天有太阳"
        let object = focus ? "一本书" : tasks ? "一只猫" : "个太阳"
        let input = focus ? "读完这一章" : tasks ? "把信寄出去" : "晚霞像橘子"
        let note = focus ? "Read one chapter" : tasks ? "Mail the letter" : "An apricot sunset"
        let extra =
            focus
            ? ["Journal", "Study French"]
            : tasks ? ["Water the plants", "Pick up mail"] : ["Pine trees", "A rainy day"]
        let validMs = holdMilliseconds.flatMap { (100...3000).contains($0) ? $0 : nil }
        let hold = Double(validMs ?? 600) / 1000
        let label = validMs == nil ? nil : "\(hold)"
        let fire = hero == "burn" ? 1.17 : focus ? 1.07 : 1.0
        let fall = hero == "drop" ? 1.14 : hero == "shake" ? 0.9 : 1.0
        func cut(
            _ channel: SocialPlatform, _ seed: Int, _ press: Double, _ peel: Double, _ rim: Double,
            _ shakes: [Double], _ plan: [(Double, Double, String, String)],
            _ title: String, _ body: String, _ task: String,
            _ heading: [String], _ accent: [String], _ caption: [String]
        ) -> Self {
            let brand = channel.isEnglish ? en : zh
            let span = channel.isEnglish ? Double(task.count) / 25 : Double(task.count) / 10
            let rhythm = Rhythm(
                press, peel, rim, lead: span * (seed == 4 ? 0.68 : 0.31), hold: hold, fire: fire, fall: fall)
            let chapters = plan.map {
                Chapter(time: rhythm.map($0.0), title: $0.2, still: rhythm.map($0.1), camera: $0.3)
            }
            let tag = String(brand.filter { $0.isLetter || $0.isNumber }.prefix(23))
            var hits = shakes
            if hero == "shake", seed == 1 || seed == 4 { hits.append(15.2) }
            let labelText = tag.isEmpty ? "" : "\n\n#\(tag)" + (channel == .youtube ? " #Shorts" : "")
            return Self(
                name: channel.title, seed: seed, brand: brand, title: title, body: body + labelText, task: task,
                otherNotes: extra, chapters: chapters, count: count, hold: hold, sketch: sketch,
                press: rhythm.actual[1], release: rhythm.actual[3], landing: rhythm.actual[4],
                shakes: hits.map { rhythm.map($0) }, heading: heading, accent: accent, caption: caption, rhythm: rhythm)
        }
        let pressLabel = label.map { "Hold the fold for \($0) s." } ?? "Hold the folded corner."
        return [
            cut(
                .douyin, 1, 0.74, 3.62, 6.42, [8.13, 9.36, 11.26],
                [
                    (0, 1.92, "按住，点燃", "斜切进折角，贴近燃烧的纸纤维"),
                    (3.44, 5.02, "跟住这枚纸角", "绕橙色碎片俯冲，在瓶口急停"),
                    (7.5, 9.92, "现在，摇一下", "撞击切到玻璃内壁，连续反打"),
                    (13.14, 16.5, "\(when)，\(count) 片", "拉出全景，让最后一粒灰落定"),
                ],
                "烧掉一张\(noun)，怎么还剩一角？",
                "在\(zh)里写下「\(input)」，再按住右上角。字迹被火线追上，橙色的纸角却翻了个身，掉进玻璃罐。\n\n摇一摇，你还能找到它吗？",
                input, ["按住", "别眨眼", "摇一摇", when], ["烧掉\(noun)", "盯紧这一角", "找得到它吗", "\(count) 片纸角"],
                ["长按「\(input)」的右上角", "纸烧完了，它要去哪儿？", "盯住橙色那一片", "都装在这个罐子里"]),
            cut(
                .facebook, 4, 3.32, 6.88, 9.62, [12.36, 13.66],
                [
                    (0, 0.29, note, "Glide over three notes in the morning light"),
                    (3.02, 5.07, "The folded edge", "Drift in as the paper catches"),
                    (6.6, 9.13, "Keep one corner", "Follow its slow descent to the glass"),
                    (11.76, 12.93, "In the jar", "Let the paper settle as the light turns amber"),
                ],
                focus
                    ? "One chapter before the day gets busy"
                    : tasks ? "That letter finally made it to the mailbox" : "A sunset worth keeping",
                "I wrote down three things in \(en). The one I want to remember? “\(note).”\n\nHold the corner and the words burn away. A little scrap falls into the jar. Give it a gentle shake. What would you keep in yours?",
                note, ["One little", "A moment", "One small", week ? "A whole week" : "A whole day"],
                [focus ? "chapter." : tasks ? "letter." : "sunset.", "to let go.", "corner stays.", "in a jar."],
                ["\(note)", "Hold the folded corner.", "Let the rest go.", "Give it a gentle shake."]),
            cut(
                .kuaishou, 2, 5.12, 7.88, 9.48, [0.28, 1.52, 11.55, 13.24],
                [
                    (0, 0.63, "\(when)攒了啥？", "开场横拨罐身，跟拍纸角翻起"),
                    (2.98, 4.23, "还差一张", "向上甩镜，逐笔画出\(object)"),
                    (6.04, 6.72, "按住折角", "锁住桌面，让纸和罐同框"),
                    (10.24, 11.94, "第 \(count) 片", "靠近罐底，圈出新数字"),
                ],
                "\(when)攒了啥？我给你摇出来看看",
                "「\(subject)」是我在\(zh)里写的第 \(count) 张纸条。按住折角，纸烧完，罐里刚好又添一片。\n\n你会在下一张写什么？",
                subject, ["\(when)攒了啥？", "就差这一张", focus ? "合上书啦" : tasks ? "猫粮买回来啦" : "记住今天的光", "攒够 \(count) 片啦"],
                [], [hasRustle ? "摇两下，听听响" : "摇两下，瞧瞧", "顺手画\(object)", "按住纸角，看它往哪儿落", "你想写点啥？"]),
            cut(
                .youtube, 3, 2.11, 5.57, 9.15, [10.96, 12.55, 14.32],
                [
                    (0, 2.41, "The fold", "Pull back from a cutaway of the fold"),
                    (2.78, 4.08, "The burn", "Slow down the heat front across the fibres"),
                    (5.49, 7.37, "The drop", "Track the arc against a fixed measuring grid"),
                    (10.22, 13.03, "The shake", "Cut to the glass and track the orange fragment"),
                ],
                "Where does the last corner go in \(en)?",
                "Press and hold the fold. As the note burns away, follow the orange corner through the rim. Can you pick it out of \(count) pieces after the shake?",
                note, ["THE FOLD", "THE BURN", "THE DROP", "THE SHAKE"],
                ["Press and hold", "Watch the edge", "One corner survives", "Find the orange one"],
                [
                    pressLabel, "The words go with the paper.", "Follow it through the rim.",
                    "Shake the jar to mix them up.",
                ]),
        ]
    }
    func chapter(at t: Double) -> Int { chapters.lastIndex(where: { $0.time <= t }) ?? 0 }

    func ignition(at t: Double) -> Double {
        let x = min(1, max(0, (t - burn) / (release - burn)))
        switch seed {
        case 3: return x + 0.10 * sin(x * 2 * .pi)
        case 1: return pow(x, 0.81)
        default: return x * (1.28 - 0.28 * x)
        }
    }

    // Centre in frame-width units, object width, roll in radians. Negative y is above frame.
    func pose(at seconds: Double) -> [SIMD4<Float>] {
        let t = rhythm.map(seconds, reverse: true)
        typealias V = SIMD4<Double>
        func fade(_ a: Double, _ b: Double, clock: Double = seconds) -> Double {
            let x = min(1, max(0, (clock - a) / (b - a)))
            return x * x * (3 - 2 * x)
        }
        func ramp(_ a: Double, _ b: Double) -> Double { fade(a, b, clock: t) }
        func mix(_ a: V, _ b: V, _ u: Double) -> V { a + (b - a) * u }
        let page = chapter(at: seconds)
        let next = page < 3 ? chapters[page + 1].time : duration + 1
        let local = seconds - chapters[page].time
        let inTime = seed == 1 ? 0.20 : seed == 4 ? 0.66 : 0.34
        let show =
            (page == 0 ? 1 : fade(seconds - local, seconds - local + inTime)) * (1 - fade(next - inTime * 0.67, next))
        let held = fade(press, press + 0.15) * (1 - fade(burn, burn + 0.16))
        let fly = min(1, max(0, (seconds - release) / (landing - release)))
        let move = fly * fly * (3 - 2 * fly)
        let impulse = shakes.reduce(0.0) { current, s in
            let u = seconds - s
            return current + (u < 0 || u > 1.2 ? 0 : sin(u * 18.3) * sin(min(1, u * 3) * 1.57) * exp(-u * 2.5))
        }
        let angle = impulse * [0.0, 0.176, 0.126, 0.016, 0.066][seed]
        var jar: V
        var paper: V
        var orbit: V  // pitch, yaw, plane height, background displacement
        switch seed {
        case 1:
            let push = ramp(-0.2, 1.44)
            paper = mix(V(0.487, 0.92, 0.847, -0.215), V(0.456, 0.93, 0.949, -0.076), push)
            if t >= 1.49 {
                let sweep = ramp(1.49, 3.45)
                paper = mix(V(0.093, 0.992, 1.75, 0.187), V(0.44, 0.93, 0.93, -0.14), sweep)
            }
            orbit = V(-0.33 + 0.33 * ramp(1.65, 3.39), 0.22 * (1 - ramp(1.5, 3.38)), 0.18, move * 1.65)
            jar = mix(V(0.29, 2.48, 0.48, -0.15), V(0.5, 1.33, 0.81, 0.0), ramp(4.23, 6.52))
            jar = mix(jar, V(0.48, 0.93, 1.015, 0.028), ramp(6.44, 7.23))
            if t >= 7.5 {
                let snap = ramp(7.5, 8.13)
                jar = mix(V(0.445, 1.02, 1.24, -0.11), V(0.52, 0.967, 1.015, 0.035), snap)
                if t >= 9.32 && t < 10.93 {
                    jar = mix(V(0.50, 0.934, 1.108, 0.12), V(0.49, 0.97, 1.026, 0), ramp(9.32, 10.93))
                }
                jar = mix(jar, V(0.50, 1.008, 0.853, 0), ramp(11.1, 14.6))
            }
        case 2:
            let pan = ramp(2.68, 3.56)
            let drift = ramp(3.46, 6.35)
            let come = ramp(9.78, 11.53)
            paper = V(
                0.495, 0.90 - 1.27 * (1 - pan) - 0.32 * drift - 0.94 * come, 0.87 - 0.122 * drift,
                -0.045 + 0.046 * drift)
            jar = mix(V(0.5, 1, 0.915, 0), V(0.55, 2.19, 0.56, 0), pan)
            jar = mix(jar, V(0.51, 1.167, 0.628, 0), drift)
            jar = mix(jar, V(0.5, 1.003, 0.86, 0), come)
            let hand = 0.0051 * sin(5 * t) + 0.0035 * cos(3.1 * t)
            paper.x += hand
            jar.x += hand
            orbit = V(-0.102 * (1 - drift), 0, 0.054, 0.9 * pan - 0.4 * drift - 0.64 * come)
        case 3:
            let retract = ramp(0.48, 1.87)
            paper = mix(V(-0.517, 0.983, 2.407, 0), V(0.494, 0.88, 0.84, 0), retract)
            paper = mix(paper, V(0.48, 0.723, 1.02, 0.065), ramp(2.75, 4.35))
            paper = mix(paper, V(0.46, 0.594, 0.711, 0), ramp(4.51, 5.53))
            let cross = ramp(5.12, 6.74)
            jar = mix(V(0.295, 2.38, 0.68, 0), V(0.362, 1.054, 0.598, 0), cross)
            if t >= 10.22 { jar = V(0.491, 0.889, 0.885, 0) }
            orbit = V(0.09 * (1 - retract), 0, 0.10, cross * 0.4)
        default:
            let glide = ramp(-1.8, 5.88)
            let follow = ramp(6.80, 10.17)
            let pull = ramp(13.7, 18.92)
            paper = mix(V(0.614, 1.038, 0.677, -0.12), V(0.398, 0.88, 1.005, -0.023), glide)
            paper.y -= follow * 1.05
            jar = mix(V(0.995, 2.306, 0.678, -0.068), V(0.503, 0.956, 0.91, 0.018), follow)
            jar = mix(jar, V(0.485, 0.953, 0.758, -0.021), pull)
            orbit = V(-0.31 * (1 - glide), -0.12 * (1 - glide), 0.05, 0.17 * glide - 1.09 * follow + 0.12 * pull)
        }
        jar.w += angle
        jar.x += angle * 0.24
        // Match the fold to the front of the sheet at separation. All four cameras have
        // reached their zero-tilt mark here. The last flight pose maps exactly to the jar mouth.
        let z = -0.42 * sin(orbit.y) - 0.09 * cos(orbit.y) * sin(orbit.x)
        let perspective = 2.28 / (2.28 - z)
        let dx = (0.416 * cos(orbit.y) - 0.09 * sin(orbit.y) * sin(orbit.x)) * perspective
        let dy = -0.087 * cos(orbit.x) * perspective
        let base = V(
            paper.x + paper.z * (dx * cos(paper.w) - dy * sin(paper.w)),
            paper.y + paper.z * (dx * sin(paper.w) + dy * cos(paper.w)), 0.12 * paper.z * perspective, paper.w - .pi / 2
        )
        let target = V(
            jar.x + jar.z * 0.404 * sin(jar.w), jar.y - jar.z * 0.404 * cos(jar.w), jar.z * 0.145, Double.pi / 2)
        var scrap = mix(base, target, move)
        let arc = sin(Double.pi * fly)
        switch seed {
        case 1:
            scrap.x -= arc * (0.22 + 0.18 * sin(fly * 6))
            scrap.y =
                base.y * (1 - move) + target.y * move - arc * (0.14 - 0.086 * sin(7 * fly)) - 0.98 * move * (1 - move)
            scrap.z += arc * 0.213
        case 2:
            scrap.x += arc * 0.053 * cos(fly * 6)
            scrap.y -= arc * 0.033
            scrap.z += arc * 0.018
        case 3:
            scrap.x -= arc * 0.191
            scrap.y -= arc * 0.087
            scrap.z += arc * 0.049
        default:
            scrap.x -= arc * (0.23 + 0.15 * cos(fly * 6))
            if seconds > release { scrap.y = 0.781 * (1 - move) + target.y * move - arc * 0.067 }
            scrap.z += arc * 0.081
        }
        scrap.w = base.w + (Double.pi - paper.w) * fly + (seed == 1 ? 2.0 : seed == 4 ? 0 : 1.0) * 2 * Double.pi * move
        let peel = 0.66 * sin(ignition(at: seconds) * Double.pi)
        scrap.w += peel * 0.4
        let spin = V(peel + arc * 1.13 * sin(8 * fly), arc * 1.31 * cos(9 * fly), fly, impulse)
        let timing = V(t, Double(seed), Double(page), show)
        let fire = V(held, min(1, max(0, (seconds - press) / hold)), ignition(at: seconds), seconds - release)
        let events = V(
            seconds - landing, seconds - burn, local, shakes.map { seconds - $0 }.filter { $0 >= 0 }.last ?? -1)
        return [timing, paper, jar, orbit, scrap, spin, fire, events].map { SIMD4<Float>($0) }
    }
}
