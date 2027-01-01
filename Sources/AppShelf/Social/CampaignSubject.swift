import Foundation
import Vision

/// On-device labels keep observed strings (account names, contacts, etc.) out of prompts.
struct CampaignSubject: Sendable {
    let label: String
    var nonLatin = false
    var wholeImage = false

    static func inspect(_ image: CGImage, artwork: Bool) -> Self {
        let text = VNRecognizeTextRequest()
        text.recognitionLanguages = ["zh-Hans", "en-US"]
        text.usesLanguageCorrection = false
        let classification = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try? handler.perform(artwork ? [text, classification] : [text])
        var words = [image.width > image.height ? "横幅" : "竖幅"]
        if artwork {
            let categories = classification.results?.filter { $0.confidence >= 0.42 }.prefix(5) ?? []
            words += categories.map(\.identifier)
        }
        let observations = text.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        let detected = flags(observations)
        words.append(detected.label)
        return Self(
            label: words.joined(separator: " ").trimmed, nonLatin: detected.nonLatin, wholeImage: detected.wholeImage)
    }

    static func flags(_ lines: [String]) -> Self {
        let content = lines.joined(separator: " ").lowercased()
        let containsOtherScripts = content.range(of: #"[\p{L}&&[^\p{Latin}]]"#, options: .regularExpression) != nil
        let subjects = [
            ("设置页", ["隐私", "使用条款", "privacy", "face id"]),
            ("计时器", ["计时", "倒计时", "分钟", "专注每", "timer", "focus"]),
            ("清单", ["收件箱", "待办", "清单", "列表", "inbox", "tasks", "checklist"]),
            ("首页", ["今天", "首页", "today", "home"]),
            ("收藏", ["收藏", "珍藏", "喜欢", "favorites", "saved"]),
            ("编辑", ["编辑", "字体", "改文字", "画框", "落款", "edit", "customize"]),
            ("作品导出", ["保存图片", "导出", "export", "save image"]),
            ("统计", ["统计", "报告", "图表", "analysis", "statistics"]),
            ("日历", ["日历", "月份", "calendar"]),
            ("新年", ["元旦", "新年", "除夕", "春节", "new year"]),
            ("生日", ["生日", "birthday"]),
            ("圣诞", ["圣诞", "christmas"]),
            ("夜晚", ["晚安", "good night", "goodnight"]),
            ("空状态", ["暂无", "还没有", "空空", "nothing yet", "no items"]),
        ]
        var words = subjects.filter { $0.1.contains(where: content.contains) }.map(\.0)
        if content.range(of: #"\b\d{1,2}[:：]\d{2}\b"#, options: .regularExpression) != nil {
            words.append("时间数字")
            if !words.contains("计时器"),
                content.range(of: #"\b(?:2[0-5]|[3-5]\d)[:：]\d{2}\b"#, options: .regularExpression) != nil
            {
                words.append("计时器")
            }
        }
        let textHeavy = content.filter(\.isLetter).count >= 4
        if textHeavy { words.append("含文字，保持完整") }
        return Self(label: words.joined(separator: " "), nonLatin: containsOtherScripts, wholeImage: textHeavy)
    }
}
