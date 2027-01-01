import Foundation

extension MotionDirector {
    // Score semantic roles, never repository names, paths or bundle identifiers.
    func select(_ keywords:[String], numbered:Bool = false) -> [URL] {
        let hits: [(URL,Int)] = pictures.compactMap { url in
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            let base = String(stem.prefix(while: { !$0.isNumber })).trimmingCharacters(in: .punctuationCharacters)
            guard let j = keywords.firstIndex(where: { base == $0 || (!numbered && stem.contains($0)) }) else { return nil }
            let index = Int(stem.suffix(whileDigit: true)) ?? 0
            return (url,j*10000 + (base == keywords[j] ? 0 : 1000) + min(index,999))
        }
        return hits.sorted { $0.1 < $1.1 }.map(\.0)
    }

    func make(_ platform:SocialPlatform, _ style:Int, _ order:[Action]) -> MotionCut {
        let en = platform.isEnglish
        let name = en ? english : brand
        let moisture = order.contains { $0.subject == "water" }
        let pets = select(["pet","character","mascot","companion","avatar","bird","hero"])
        let vessels = select(["cup","glass","bottle"],numbered:true)
        let photos = select(["postcard","post","result","victory","cover","wallpaper","art","poster"])
        let backdropKeys = [["ocean","water","night","forest","sunset"],["morning","sunrise","lake","garden","sky"],
                            ["lagoon","day","cafe","valley","island"],["night","stars","ocean","sky","mountain"]][style]
        let fields = select(backdropKeys + ["landscape","scene","background","wallpaper","backdrop","bg","header"])
        let icon = select(["app_icon","appicon","logo","brand","icon"])
        let beatWeights: [Double] = order.enumerated().map { i,a in
            let complexity = [MotionEffect.arrange,.fill,.adjust,.develop,.trace].contains(a.effect) ? 0.72 : 0.12
            let rhythm = [[2.8,3.6,4.9,4.4],[4.5,4.3,4.4,4.0],[3.9,4.7,3.3,4.6],[4.6,3.5,4.2,4.2]][style][i]
            return rhythm + complexity + Double((seed + a.score + i*13 + 256) % 9)*0.046
        }
        let total = beatWeights.reduce(0,+)
        var clock = 0.0
        var shots = [MotionShot]()
        let lenses = [[0,3,2,1],[4,1,6,4],[5,2,3,6],[2,5,0,3]][style]
        let moves = ["急推微距","平移跟拍","侧向追焦","环绕切入","缓慢移焦","俯拍下落","低角度上升"]
        let lensOffset = (seed + order[0].effect.rawValue) % 3
        for (i,a) in order.enumerated() {
            let next = i == 3 ? 18 : (clock + 18*beatWeights[i]/total).roundedToFrame
            let span = next - clock
            let lens = lenses[(i + lensOffset) % 4]
            let (title, detail) = wording(a, style, i, name)
            var shot = MotionShot(time:clock, title:title,
                still:(clock + span * (a.effect == .fill ? 0.60 : a.effect == .reveal ? 0.72 : 0.65)).roundedToFrame,
                camera:moves[lens],effect:a.effect,action:a.verb,subject:a.subject,detail:detail,lens:lens)
            let subject = select([a.subject].filter { !$0.isEmpty })
            let matching = a.subject == "pet" ? pets : subject
            var layers = matching
            let setting = fields.first
            shot.backdrop = setting
            if a.subject == "water" {
                shot.values = volumes
                if !vessels.isEmpty { layers = vessels }
                else { layers = select(["glass","bottle","cup","water","drop"]) }
            }
            if a.effect == .reveal, !photos.isEmpty { layers = photos }
            if a.subject == "pet" && a.effect == .fill {
                let natural = select([["archipelago","valley"],["morning","garden"],["lagoon","sunrise"],["night","stars"]][style])
                shot.backdrop = natural.first ?? setting
            }
            if layers.isEmpty {
                let keys:[String]
                switch a.effect {
                case .sound: keys = ["cover","album","wave","speaker","audio"]
                case .dial: keys = ["clock","timer","focus","alarm"]
                case .develop,.arrange: keys = ["cover","photo","artwork","card","sticker"]
                default: keys = ["hero","character","logo","brand"]
                }
                layers = select(keys)
            }
            if layers.isEmpty { layers = icon.isEmpty ? pictures : icon }
            let preferred = layers.filter { $0 != shot.backdrop }
            shot.layers = Array((preferred.isEmpty ? layers : preferred).prefix(4))
            if shot.layers.first == shot.backdrop { shot.backdrop = nil }
            if moisture {
                shot.accent = [SIMD3(0.42,1,0.89),SIMD3(1,0.84,0.55),SIMD3(1,0.78,0.46),SIMD3(0.57,0.94,1)][style]
            } else {
                let hues:[SIMD3<Float>] = [SIMD3(0.67,0.88,1),SIMD3(1,0.67,0.49),SIMD3(0.65,1,0.76),
                    SIMD3(1,0.82,0.46),SIMD3(0.86,0.74,1),SIMD3(1,0.65,0.73)]
                shot.accent = hues[(seed+style) % hues.count]
            }
            shots.append(shot)
            clock = next
        }
        let tag = "#" + name.filter { $0.isLetter || $0.isNumber }
        let title: String
        let lead: String
        let closing: String
        switch platform {
        case .douyin:
            title = "\(shots[0].title)｜\(name)"
            lead = shots[0].detail
            closing = "你先注意到哪个细节？"
        case .facebook:
            title = moisture ? "The little face in my water log" : "\(name) · \(shots[0].title)"
            lead = moisture && order.contains(where: { $0.subject == "pet" }) ? "I open \(name) for the little face that changes with every glass." : "A closer look at \(name)."
            closing = "What would you try first?"
        case .kuaishou:
            title = "\(shots[0].title)｜\(name)"
            lead = "用\(name)的时候，我最喜欢这一步。"
            closing = moisture ? "你手边那个杯子，能装多少水？" : "换成你，平时会怎么用？"
        default:
            title = "\(name) | \(shots[0].title)"
            lead = shots[0].detail
            closing = "#Shorts"
        }
        let mid = shots.dropFirst().map { $0.detail }.joined(separator:en ? ". " : "。") + (en ? "." : "。")
        let body = [lead,mid,closing,tag.count > 1 ? tag : ""].filter { !$0.isEmpty }.joined(separator:"\n\n")
        return MotionCut(platform:platform,brand:name,title:title,body:body,chapters:shots,style:style)
    }

    func wording(_ a:Action,_ style:Int,_ index:Int,_ name:String) -> (String,String) {
        let en = style == 1 || style == 3
        let amount = volumes.dropFirst().first ?? volumes.first
        let quantity = amount.map { "\($0) mL" }
        if a.subject == "water" && a.effect == .adjust {
            return [
                ("对准刻度", "横向轻拖，调整这一杯的容量"),
                ("Just my size", "Slide the scale to match your glass"),
                ("杯子大小不一样", "横着拖一拖，调到你喝的量"),
                ("Slide the scale", "Drag the ruler under the fixed mark")
            ][style]
        }
        if a.subject == "water" && a.effect == .choose {
            let prompt1 = quantity.map { "点一下，记下这杯 " + $0 } ?? "点一下，记下刚喝的水"
            let prompt2 = quantity.map { "我这杯刚好是 " + $0 } ?? "选和手里一样大的杯子"
            let prompt3 = quantity.map { "Tap " + $0 + " to log it" } ?? "Tap the amount you drank"
            return [
                ("这一杯，记下了", prompt1),
                ("One small sip", "Tap the glass to log a drink"),
                ("你用哪只杯子？",prompt2),
                ("Pick a glass", prompt3)
            ][style]
        }
        if a.subject == "pet" && a.effect == .fill {
            return [
                ("它怎么亮了？","盯住脚尖，颜色正一点点爬上来"),
                ("A little brighter", "Watch the color rise from its toes"),
                ("瞧，颜色回来啦","进度往上走，它也慢慢亮起来了"),
                ("Watch the edge","Color rises with your progress")
            ][style]
        }
        if a.effect == .reveal && ["postcard","card"].contains(a.subject) {
            let postcard = a.subject == "postcard" || (a.source?.file.lowercased().contains("postcard") == true)
            if postcard {
                return [
                    ("今天，寄给自己","把今天存成一张明信片"),
                    ("A day to keep","Save the day as a postcard"),
                    ("这张明信片哪来的？","把今天的记录收进明信片里"),
                    ("Keep the card","Export the postcard to keep it")
                ][style]
            }
        }
        let claims = en ? (brief.english?.highlights ?? []) + [brief.english?.summary ?? ""] : brief.highlights + [brief.summary]
        let lines = claims.filter { !$0.trimmed.isEmpty && (!en || SocialLanguage.isEnglish($0)) }
        let caption = lines.isEmpty ? "" : Self.clean(lines[index % lines.count], en ? 45 : 21)
        if let s = a.source {
            let title = Self.label(s,english:en)
            let hints:[MotionEffect:(String,String)] = [
                .typing:("让字一个个落下来","Start with a few words"),
                .arrange:("留意每一处位置的变化","Watch the pieces move into place"),
                .dial:("看看指针走到了哪里","Follow the sweep of the dial"),
                .swipe:("跟着手势看下一步","Follow the gesture"),
                .sound:("听一听这一段","Follow the sound"),
                .reveal:("看最后呈现的样子","Take a closer look at the result"),
                .trace:("沿着这条线往前看","Trace the line as it grows"),
                .tick:("留意完成时的变化","Watch the state change"),
                .develop:("看清每一处细节","Look closely at the details")
            ]
            let hint = hints[a.effect] ?? ("看这里的变化","See what changes")
            return (title, caption.isEmpty ? (en ? hint.1 : hint.0) : caption)
        }
        let lead = en ? ["A closer look","In detail","In motion","One last look"] : ["初见","细看","换个角度","再看一眼"]
        return (caption.isEmpty ? lead[index] : caption,name)
    }
}
private extension Double {
    var roundedToFrame: Double { (self * 48).rounded() / 48 }
}
private extension String {
    func suffix(whileDigit:Bool) -> String { String(reversed().prefix(while: \.isNumber).reversed()) }
}
