import AppKit

extension PromoWorkspace {
    /// This temporary workspace never reads real cards or credentials.
    func seed() throws {
        book.draft.developer = "小岛工作室 · 演示"
        book.draft.market = "us"
        let samples: [(String, String, PromoCategory, String, NSColor)] = [
            ("果园蛇蛇", "在果树间穿梭，与好友一起收集苹果", .game, "leaf.fill", .systemGreen),
            ("LessDo", "把今天要完成的事整理成一张清单", .app, "checkmark", .systemBlue),
            ("麻薯连连看", "寻找相同的点心，轻松连线消除", .game, "square.grid.2x2.fill", .systemPink),
            ("365 Till", "用倒数日记住每个重要时刻", .app, "calendar", .systemOrange),
            ("星狐弹弹", "瞄准星球，反弹穿过奇妙的星系", .game, "sparkles", .systemIndigo),
            ("泡泡星战", "匹配星际泡泡，一次消除整片星空", .game, "circle.hexagongrid.fill", .systemTeal),
            ("逐风卡丁", "在海岛公路上漂移，刷新单圈纪录", .game, "flag.checkered", .systemPurple),
        ]
        for (index, row) in samples.enumerated() {
            let image = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
                NSGradient(starting: row.4.blended(withFraction: 0.32, of: .white) ?? row.4, ending: row.4)?.draw(
                    in: rect, angle: -60)
                let cfg = NSImage.SymbolConfiguration(paletteColors: [.white])
                if let icon = NSImage(systemSymbolName: row.3, accessibilityDescription: nil)?.withSymbolConfiguration(
                    cfg)
                {
                    let scale = 153 / max(icon.size.width, icon.size.height)
                    let w = icon.size.width * scale
                    let h = icon.size.height * scale
                    icon.draw(in: NSRect(x: (256 - w) / 2, y: (256 - h) / 2, width: w, height: h))
                }
                return true
            }
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw PromoFailure("无法生成演示图标")
            }
            let filename = try files.write(cg)
            available.insert(filename)
            let product = Product(name: row.0, iconPath: files.icons.appending(path: filename).path)
            sampleProducts.append(product)
            var resource = PromoResource(product: product)
            resource.summary = row.1
            resource.category = row.2
            resource.icon = filename
            resource.authorized = true
            for channel in PromoChannel.allCases {
                var listing = resource[channel]
                listing.publisher = book.draft.developer
                listing.market = "us"
                listing.age = 9
                listing.storeURL =
                    channel == .ios
                    ? "https://apps.apple.com/us/app/id9999999999\(index)"
                    : "https://play.google.com/store/apps/details?id=invalid.example.demo\(index)"
                listing.verifiedAt = .now
                listing.source = index < 2
                listing.target = index < 4
                listing.clientVersion = "1.0"
                listing.testedAt = .now
                resource[channel] = listing
            }
            book.draft.resources.append(resource)
        }
        active = Set(sampleProducts.map(\.id))
        source = book.draft.origins.first?.id ?? ""
    }

    func nextDemo() {
        guard demo, let i = book.draft.resources.firstIndex(where: { !$0[.ios].target }) else { return }
        for channel in PromoChannel.allCases { book.draft.resources[i][channel].target = true }
        toast("已加入「\(book.draft.resources[i].name)」· 两个来源自动继承")
    }
}
