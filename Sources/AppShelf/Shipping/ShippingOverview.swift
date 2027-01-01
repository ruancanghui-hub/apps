import Foundation

/// Local, script-free viewer for a single immutable export. All links are fixed
/// package paths. Only the separate Pages subtree is eligible for publication.
enum ShippingOverview {
    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func write(in folder: URL, pages: StorePagesPlan, pending: [String]) throws {
        let listing = try JSONDecoder().decode(StoreListing.self, from: Data(contentsOf: folder.appending(path: "listing.json")))
        let title = escape([listing.en.name, listing.zh.name].filter { !$0.isEmpty }.joined(separator: "  /  "))
        func exists(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: folder.appending(path: path).path)
        }
        func link(_ path: String, _ name: String) -> String {
            exists(path) ? "<a href=\"\(path)\">\(escape(name))</a>" : ""
        }
        func photo(_ path: String, _ label: String) -> String {
            guard exists(path) else { return "" }
            return "<a href=\"\(path)\"><img loading=\"lazy\" alt=\"\(escape(label))\" src=\"\(path)\"></a>"
        }
        func media(_ locale: String, _ language: String) -> String {
            let root = "creative/\(locale)"
            let primary = "media/" + (locale == "en" ? "en-US" : locale)
            let rows = [("iPhone","1206 × 2622"),("iPad","2064 × 2752"),("iPhoneLarge","1320 × 2868"),
                        ("iPhoneDuo","886 × 1920 · 设计参考")]
            var result = ""
            for (device, size) in rows {
                let images = (1...4).map { photo("\(root)/screenshots/\(device)/0\($0).png", "\(language) \(device) · \($0)") }.joined()
                if images.isEmpty { continue }
                let group = "<div class=\"shots\">\(images)</div>"
                let label = "\(device)　<small>\(size)</small>"
                if device == "iPhone" || device == "iPad" {
                    result += "<h3>\(label)</h3>\(group)"
                } else {
                    result += "<details><summary>\(label)</summary>\(group)</details>"
                }
            }
            if result.isEmpty {
                let shots = (1...20).map { number in
                    photo(primary + String(format: "/screenshots/%02d.png", number), "\(language)商店截图 \(number)")
                }.joined()
                if !shots.isEmpty { result = "<h3>商店截图</h3><div class=\"shots\">\(shots)</div>" }
            }
            let clips = [("previews/iPhone-Duo", "iPhone / Duo 预览", "886 × 1920"),
                         ("previews/iPad", "iPad 预览", "1200 × 1600"),
                         ("creative/header", "标题宣传栏", "3840 × 1646"),
                         ("creative/search", "搜索结果", "1920 × 1280")]
            var videos = ""
            for (clip, name, size) in clips {
                let path = "\(root)/\(clip)"
                let still = path + (clip.hasPrefix("previews/") ? "-5s.png" : ".png")
                let movie = clip.hasPrefix("previews/") && !exists(path + ".mp4")
                    ? "\(primary)/\(clip).mp4" : path + ".mp4"
                guard exists(still) || exists(movie) else { continue }
                let poster = exists(still) ? " poster=\"\(still)\"" : ""
                let playback = clip.hasPrefix("creative/") ? "autoplay" : "preload=\"none\""
                let visual = exists(movie)
                    ? "<video controls muted playsinline loop \(playback)\(poster) src=\"\(movie)\" aria-label=\"\(name)\"></video>"
                    : photo(still, name)
                videos += "<figure>\(visual)<figcaption>\(name)<br><small>\(size)</small><nav>\(link(movie,"MP4"))\(link(still,"静图"))</nav></figcaption></figure>"
            }
            if !videos.isEmpty { result = "<h3>预览与创意素材</h3><div class=\"clips\">\(videos)</div>" + result }
            let brief = link("creative/prompts-\(locale).md", language + "提示词")
            return "<nav>\(link("creative/rendered-storyboards.md","成片分镜"))\(link("creative/specs-check.md","规格报告"))\(brief)\(link("creative/storyboards.md","拍摄建议"))\(link("creative/待补素材.md","待补素材"))</nav>" + result
        }

        var items = ""
        for item in listing.products {
            let name = escape([item.zhName, item.enName].filter { !$0.isEmpty }.joined(separator: " / "))
            let screenshot = item.screenshotPath
            let allowed = item.validID && ["png","jpg","jpeg"].contains { screenshot == "iap/\(item.productID).\($0)" }
            let image = allowed ? photo(screenshot, name) : ""
            items += "<figure>\(image)<figcaption>\(name)<br><small>\(item.kind.title) · \(escape(item.productID))</small>\(image.isEmpty ? "<p>待补审核截图</p>" : "")</figcaption></figure>"
        }
        let issues = pending.map { "<li>\(escape($0))</li>" }.joined()
        let notice = issues.isEmpty ? "" : "<details open><summary>\(pending.count) 项待核对</summary><ul>\(issues)</ul></details>"
        let site = pages.verified ? "生成时已验证 6 个公开网址" : "公开网址待核验"
        let html = """
        <!doctype html><html lang="zh-Hans"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="no-referrer"><title>\(title) · 上架资料</title>
        <style>
        *{box-sizing:border-box}body{margin:0;color:#182b37;background:#f5f7fa;font:16px/1.55 -apple-system,BlinkMacSystemFont,sans-serif;overflow-wrap:anywhere}
        main{width:min(1120px,93%);margin:40px auto}header{padding:12px 0 24px}
        h1{font-size:clamp(26px,4.6vw,48px);letter-spacing:-.03em;margin:12px 0 0}h2,h3{margin:0 0 12px}h2{font-size:21px}h3{margin-top:28px;font-size:17px}
        em{font-style:normal;color:#175cbb;margin-right:14px;font-weight:600;font-variant-numeric:tabular-nums}small,p{color:#526577;font-size:14px;font-weight:400;margin:6px 0}
        section,main>details{background:white;border:1px solid #e1e7ef;border-radius:18px;padding:clamp(16px,3vw,32px);margin-bottom:20px}
        main>details{background:#fff8eb;color:#784500}nav{display:flex;gap:8px 20px;flex-wrap:wrap;margin:12px 0 4px}a{color:#1457ad;text-underline-offset:4px}
        input{accent-color:#175cbb}label{margin-right:20px;cursor:pointer}#zh:checked~.en,#en:checked~.zh{display:none}
        .shots,.clips,.products{display:grid;gap:16px;grid-template-columns:repeat(4,minmax(0,1fr));margin:12px 0 24px}
        .products{grid-template-columns:repeat(3,minmax(0,1fr))}img,video{width:100%;display:block;border-radius:12px;background:#0b1021}
        video{height:clamp(210px,30vw,368px);object-fit:contain}figure{margin:0}figcaption{margin-top:10px;font-weight:600;font-size:15px}
        details{margin:18px 0}summary{cursor:pointer;font-weight:600}summary::marker{color:#175cbb}
        @media(max-width:760px){.shots,.clips,.products{grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}main{margin-top:12px}}
        </style></head><body><main><header><em>应用架　/　App Store</em><small>本机资料 · 未上传 · 未送审</small>
        <h1>\(title)</h1><p>\(escape(listing.bundleID))　·　\(escape(listing.version)) (\(escape(listing.build)))</p></header>
        \(notice)
        <section><h2><em>01</em>双语协议</h2><p>\(site)　·　隐私政策、用户协议和技术支持</p><nav>\(link("Pages/index.html","查看中英文页面"))</nav></section>
        <section><h2><em>02</em>宣传图与视频</h2>
        <input type="radio" name="locale" id="en" checked><label for="en">English (U.S.)</label>
        <input type="radio" name="locale" id="zh"><label for="zh">简体中文</label>
        <div class="zh">\(media("zh-Hans","中文"))</div><div class="en" lang="en">\(media("en","英文"))</div></section>
        <section><h2><em>03</em>商店资料与审核截图</h2>
        <nav>\(link("上架AppStore填写资料.md","填写资料.md"))\(link("AppStore-en-US.md","English (U.S.)"))\(link("AppStore-zh-Hans.md","简体中文"))\(link("listing.json","商店数据"))\(link("准备检查.md","复核清单"))</nav>
        <p>内购与会员共 \(listing.products.count) 项。审核截图仅供审核使用，请勿公开此资料包。</p>
        <div class="products">\(items)</div></section></main></body></html>
        """
        try Data(html.utf8).write(to: folder.appending(path: "index.html"), options: .withoutOverwriting)
    }
}
