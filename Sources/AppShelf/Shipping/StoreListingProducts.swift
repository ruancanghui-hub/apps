import Foundation

extension StoreListing {
    /// StoreKit test catalogs and source constants are discovery hints. A project may also use
    /// remotely configured IDs, so the operator always confirms the complete list.
    mutating func importProducts(_ files: ListingProject) throws {
        var candidates = [String: Item]()
        var clues = Set<String>()
        let excluded = Set([
            "build", "dist", "pods", "deriveddata", "node_modules", "vendor", "coverage",
            "docs", "output", "assets", "fastlane", "archives", "backup", "test", "tests", "tool",
            "tools", "example", "examples", "macos", "android", "windows", "linux", "web",
        ])
        let fm = FileManager.default
        guard
            let entries = fm.enumerator(
                at: files.root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles])
        else { throw PromoFailure("无法读取项目目录。") }
        var count = 0
        for case let file as URL in entries {
            try Task.checkCancellation()
            count += 1
            if count > 25_000 {
                diagnostics.append("项目文件较多，商品扫描未遍历全部目录。")
                break
            }
            guard let flags = try? file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                flags.isSymbolicLink != true
            else { continue }
            let name = file.lastPathComponent.lowercased()
            if flags.isDirectory == true {
                if excluded.contains(name) || fm.fileExists(atPath: file.appending(path: ".git").path) {
                    entries.skipDescendants()
                }
                continue
            }
            let ext = file.pathExtension.lowercased()
            guard ["dart", "swift", "storekit"].contains(ext), !name.hasSuffix("tests.swift"),
                !name.hasSuffix("_test.dart"), !name.hasSuffix(".g.dart")
            else { continue }
            // FileManager enumerates /private/var even when NSURL uses /var.
            let resolved = file.resolvingSymlinksInPath().path
            guard resolved.hasPrefix(files.root.path + "/") else { continue }
            let path = String(resolved.dropFirst(files.root.path.count + 1))
            if ext == "storekit" {
                guard let text = files.text(path, maxBytes: 1024 * 1024),
                    let catalog = try? JSONDecoder().decode(StoreKitCatalog.self, from: Data(text.utf8))
                else {
                    diagnostics.append("有 StoreKit 文件无法解析，请手动核对商品。")
                    continue
                }
                for item in catalog.items where item.validID && !item.productID.hasPrefix("local.appshelf.") {
                    if let current = candidates[item.productID], !current.referenceName.isEmpty,
                        current.kind != item.kind
                    {
                        diagnostics.append("多个配置的商品类型不一致，请核对 \(item.productID)。")
                    }
                    candidates[item.productID] = item
                    clues.insert("StoreKit")
                }
            } else {
                // Skip unrelated files. Even a matching constant is a candidate, never proof of a live product.
                let fileHint = [
                    "iap", "purchase", "product", "storekit", "billing", "subscription", "premium",
                    "membership", "paywall", "monetization", "entitlement",
                ].contains { name.contains($0) }
                guard fileHint || name.hasPrefix("store.") || name == "main.dart",
                    let text = files.text(path)
                else { continue }
                let lines = text.components(separatedBy: .newlines).filter { !$0.trimmed.hasPrefix("//") }
                let source = lines.joined(separator: "\n")
                if source.contains("InAppPurchase.instance") || source.contains("Product.products(")
                    || source.contains("import StoreKit") || source.contains("import RevenueCat")
                {
                    clues.insert("购买服务")
                }
                for item in ProductConstants.extract(source, explicitContext: fileHint) where item.validID {
                    if candidates[item.productID] == nil {
                        candidates[item.productID] = item
                        clues.insert("源码常量")
                    }
                }
            }
        }
        let folders = [
            "iap", "内购审核", "会员审核", "上架复核/iap", "docs/app_store_connect/iap", "docs/store/iap", "store/iap", "ios/fastlane/iap",
            "fastlane/iap", "ios/fastlane/screenshots/iap", "fastlane/screenshots/iap",
        ]
        for productID in candidates.keys.sorted() {
            guard var item = candidates[productID] else { continue }
            let images = folders.flatMap { folder in
                ["png", "jpg", "jpeg"].compactMap { ext in
                    files.regularFile("\(folder)/\(productID).\(ext)", maxBytes: 50 * 1024 * 1024)
                }
            }
            if images.count == 1, let image = images.first {
                do {
                    try StoreMedia.validateReviewScreenshot(image)
                    item.screenshotPath = image.path
                } catch {
                    diagnostics.append("商品 \(productID) 的候选审核截图不符合规格，请重新选择。")
                }
            }
            if images.count > 1 { diagnostics.append("商品 \(productID) 有多张候选审核截图，请选择一张。") }
            products.append(item)
        }
        if !clues.isEmpty {
            diagnostics.append(
                "从\(clues.sorted().joined(separator: "、"))发现 \(products.count) 项候选商品，请核实正式 ID、类型与实际上架范围。")
        }
    }
}

extension StoreListing.Kind {
    static func catalogType(_ type: String) -> Self? {
        switch type.lowercased().replacingOccurrences(of: "_", with: "") {
        case "consumable": .consumable
        case "nonconsumable": .nonConsumable
        case "recurringsubscription", "autorenewablesubscription", "subscription": .subscription
        case "nonrenewingsubscription", "nonrenewablesubscription": .nonRenewing
        default: nil
        }
    }
}

private struct StoreKitCatalog: Decodable {
    struct Group: Decodable { let subscriptions: [Entry]? }
    struct Translation: Decodable {
        let locale: String?
        let displayName: String?
        let description: String?
    }
    struct Entry: Decodable {
        let productID: String?
        let type: String?
        let referenceName: String?
        let localizations: [Translation]?

        func item(defaultKind: StoreListing.Kind) -> StoreListing.Item? {
            guard let id = productID, !StoreListing.privateText(id) else { return nil }
            var item = StoreListing.Item(productID: id, referenceName: referenceName ?? "")
            item.kind = type.flatMap(StoreListing.Kind.catalogType) ?? defaultKind
            for entry in localizations ?? [] {
                let locale = entry.locale?.lowercased().replacingOccurrences(of: "_", with: "-")
                if ["zh", "zh-cn", "zh-hans", "zh-hans-cn"].contains(locale) {
                    item.zhName = entry.displayName ?? ""
                    item.zhDescription = entry.description ?? ""
                } else if locale == "en" || locale == "en-us" {
                    item.enName = entry.displayName ?? ""
                    item.enDescription = entry.description ?? ""
                }
            }
            return item
        }
    }
    let products: [Entry]?
    let nonRenewingSubscriptions: [Entry]?
    let subscriptionGroups: [Group]?

    var items: [StoreListing.Item] {
        var values = (products ?? []).compactMap { $0.item(defaultKind: .nonConsumable) }
        values += (nonRenewingSubscriptions ?? []).compactMap { $0.item(defaultKind: .nonRenewing) }
        for group in subscriptionGroups ?? [] {
            values += (group.subscriptions ?? []).compactMap { $0.item(defaultKind: .subscription) }
        }
        return values
    }
}

private enum ProductConstants {
    static let literal = try! NSRegularExpression(
        pattern: #"(?i)['"]([A-Za-z0-9][A-Za-z0-9_.-]{1,98}[A-Za-z0-9])['"]"#)

    static func extract(_ source: String, explicitContext: Bool) -> [StoreListing.Item] {
        let raw = source as NSString
        let range = NSRange(location: 0, length: raw.length)
        var items: [StoreListing.Item] = []
        for match in literal.matches(in: source, range: range) {
            let id = raw.substring(with: match.range(at: 1))
            let lower = id.lowercased()
            guard !lower.hasPrefix("local.appshelf."), !lower.hasPrefix("com.example."), !StoreListing.privateText(id)
            else { continue }
            let length = min(90, match.range.location)
            let prefix = raw.substring(with: NSRange(location: match.range.location - length, length: length))
                .lowercased()
            let context =
                prefix.range(
                    of: #"(?:product_?id|monthly_?id|yearly_?id|lifetime_?id|subscription_?id|iap_?id)\s*(?:=|:)\s*$"#,
                    options: .regularExpression) != nil
            guard context || (explicitContext && (lower.contains(".") || lower.contains("_"))) else { continue }
            let kind: StoreListing.Kind
            if lower.range(
                of: #"(?:^|[._-])(?:lifetime|permanent|forever|unlock|removeads|remove_ads)$"#,
                options: .regularExpression) != nil
            {
                kind = .nonConsumable
            } else if lower.range(
                of: #"(?:^|[._-])(?:annual|annually|weekly|monthly|yearly|quarterly|week|month|year)(?:[._-]\d+)?$"#,
                options: .regularExpression) != nil
            {
                kind = .subscription
            } else if context && (lower.contains(".") || lower.contains("_")) {
                kind = .nonConsumable
            } else {
                continue
            }
            items.append(.init(productID: id, kind: kind))
        }
        return items
    }
}
