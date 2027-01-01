import Foundation

private enum PromoCheck {
    static let markets = Set(Locale.Region.isoRegions.map { $0.identifier.lowercased() })

    static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
    }

    static func code(_ value: String) -> Bool { matches(value, "[a-z0-9-]{1,64}") }
    static func market(_ value: String) -> Bool { value.count == 2 && markets.contains(value) }
    static func icon(_ value: String) -> Bool { matches(value, #"icons/[a-z0-9-]{1,96}\.png"#) }

    static func text(_ value: String, limit: Int) -> Bool {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            value.utf16.count <= limit,
            value.rangeOfCharacter(from: .controlCharacters) == nil,
            !value.contains("<"), !value.contains(">")
        else { return false }
        let privateMarkers = [
            "://", "/Users/", "/Volumes/", "~/", "github.com/", "git@", "ghp_", "github_pat_", "-----BEGIN ",
        ]
        return !privateMarkers.contains { value.localizedCaseInsensitiveContains($0) }
    }

    static func feedback(_ value: String) -> Bool {
        value.isEmpty || (value.count <= 254 && matches(value, #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[a-zA-Z]{2,}"#))
    }

    static func route(_ value: String) -> (String, PromoChannel)? {
        let parts = value.components(separatedBy: "/")
        guard parts.count == 2, code(parts[0]), let channel = PromoChannel(rawValue: parts[1]) else { return nil }
        return (parts[0], channel)
    }
}

extension PromoDestination {
    fileprivate func valid(for channel: PromoChannel) -> Bool {
        guard store == channel.store, PromoCheck.market(market) else { return false }
        switch channel {
        case .ios:
            guard PromoCheck.matches(id, "[1-9][0-9]{5,11}") else { return false }
            guard let campaign else { return true }
            return campaign.count == 3 && campaign["mt"] == "8"
                && PromoCheck.matches(campaign["pt"] ?? "", "[0-9]{1,20}")
                && PromoCheck.matches(campaign["ct"] ?? "", "[a-zA-Z0-9_-]{1,40}")
        case .android:
            return campaign == nil && id.utf8.count <= 255
                && PromoCheck.matches(id, #"[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+"#)
        }
    }
}

extension PromoListing {
    /// The submitted URL stays on the Mac. Both publishing and the browser use
    /// the extracted identity only, never an administrator-supplied redirect.
    func destination(_ channel: PromoChannel) -> PromoDestination? {
        guard storeURL.utf8.count <= 2048, !storeURL.contains("\\"),
            storeURL.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            let url = URLComponents(string: storeURL), url.scheme == "https", url.user == nil,
            url.password == nil, url.port == nil, url.fragment == nil, url.percentEncodedQuery?.contains("%") != true
        else { return nil }
        var query: [String: String] = [:]
        for pair in url.queryItems ?? [] {
            guard query[pair.name] == nil, let value = pair.value, !value.isEmpty else { return nil }
            query[pair.name] = value
        }
        let destination: PromoDestination
        switch channel {
        case .ios:
            guard url.percentEncodedHost == "apps.apple.com" else { return nil }
            var parts = url.path.components(separatedBy: "/")
            guard parts.first == "", parts.dropFirst().allSatisfy({ $0 != "." && $0 != ".." }) else { return nil }
            parts.removeFirst()
            if parts.last == "" { parts.removeLast() }
            if parts.first?.lowercased() == market { parts.removeFirst() }
            guard (2...3).contains(parts.count), parts[0] == "app", !parts.contains(""),
                let last = parts.last, last.hasPrefix("id")
            else { return nil }
            destination = PromoDestination(
                store: channel.store, id: String(last.dropFirst(2)), market: market,
                campaign: query.isEmpty ? nil : query)
        case .android:
            guard url.percentEncodedHost == "play.google.com", url.percentEncodedPath == "/store/apps/details",
                let package = query.removeValue(forKey: "id")
            else { return nil }
            if let region = query.removeValue(forKey: "gl"), region.lowercased() != market { return nil }
            if let locale = query.removeValue(forKey: "hl"),
                !PromoCheck.matches(locale, "[a-zA-Z]{2,3}([-_][a-zA-Z]{2,4})?")
            {
                return nil
            }
            guard query.isEmpty else { return nil }
            destination = PromoDestination(store: channel.store, id: package, market: market)
        }
        return destination.valid(for: channel) ? destination : nil
    }
}

extension PromoCatalog {
    /// Validate both newly generated releases and versions read back for recovery.
    func validate() -> [String] {
        var errors: [String] = []
        if schema != 1 || !PromoCheck.code(version) { errors.append("清单版本不兼容") }
        if !PromoCheck.text(developer, limit: 60) { errors.append("请填写公开发行主体，限 60 字") }
        if !PromoCheck.feedback(feedback) { errors.append("反馈邮箱格式无效") }
        if views.isEmpty { errors.append("至少启用一个可用入口") }

        var markets = Set<String>()
        var used = Set<String>()
        var identities = Set<String>()
        for (code, item) in items.sorted(by: { $0.key < $1.key }) {
            if !PromoCheck.code(code) || !PromoCheck.text(item.name, limit: 60)
                || !PromoCheck.text(item.summary, limit: 100) || !PromoCheck.icon(item.icon)
                || item.destinations.isEmpty
            {
                errors.append("\(item.name) 的公开资料不完整或格式无效")
            }
            for (key, destination) in item.destinations {
                guard let channel = PromoChannel(rawValue: key), destination.valid(for: channel)
                else {
                    errors.append("\(item.name) 的商店目标无效")
                    continue
                }
                if !identities.insert(key + "/" + destination.id).inserted {
                    errors.append("\(item.name) 的商店 ID 重复")
                }
                markets.insert(destination.market)
            }
        }
        if markets.count > 1 { errors.append("首版只允许同一目标市场") }

        var assigned: [String: PromoCategory] = [:]
        for (key, sections) in views.sorted(by: { $0.key < $1.key }) {
            guard let (source, channel) = PromoCheck.route(key) else {
                errors.append("入口码或渠道无效")
                continue
            }
            if sections.isEmpty || Set(sections.map(\.category)).count != sections.count {
                errors.append("\(key) 入口为空或栏目重复")
            }
            var seen = Set<String>()
            for section in sections {
                if section.items.isEmpty { errors.append("\(key) 含空栏目") }
                for code in section.items {
                    guard code != source, seen.insert(code).inserted,
                        items[code]?.destinations[channel.rawValue] != nil,
                        assigned[code] == nil || assigned[code] == section.category
                    else {
                        errors.append("\(key) 含自身、重复项或无效推荐")
                        continue
                    }
                    used.insert(code + "/" + channel.rawValue)
                    assigned[code] = section.category
                }
            }
        }
        for (code, item) in items where item.destinations.keys.contains(where: { !used.contains(code + "/" + $0) }) {
            errors.append("\(item.name) 含未使用的渠道资料")
        }
        return errors
    }
}

extension PromoDraft {
    func compile(version: String, availableIcons: Set<String>, activeProductIDs: Set<UUID>) -> PromoBuild {
        var result = PromoBuild(
            catalog: PromoCatalog(version: version, developer: developer, feedback: feedback, views: [:], items: [:]))
        guard Set(resources.map(\.id)).count == resources.count, Set(resources.map(\.code)).count == resources.count,
            resources.allSatisfy({ PromoCheck.code($0.code) })
        else {
            result.issues.append("产品关联或永久公开码有冲突，请核对备份")
            return result
        }
        if !PromoCheck.market(market) { result.issues.append("请填写有效市场代码，例如 cn 或 us") }
        let names = Dictionary(uniqueKeysWithValues: resources.map { ($0.code, $0.name) })

        for channel in PromoChannel.allCases {
            var disallowed: [String: String] = [:]
            var targets: [String: PromoDestination] = [:]
            var sources: [PromoResource] = []
            let identities = resources.reduce(into: [String: Int]()) { counts, resource in
                let listing = resource[channel]
                if listing.target || listing.source, let id = listing.destination(channel)?.id {
                    counts[id, default: 0] += 1
                }
            }
            for resource in resources {
                let listing = resource[channel]
                let label = "\(resource.name) · \(channel.title)"
                let key = resource.key(channel)
                let reason = commonIssue(
                    for: resource, channel: channel, activeProductIDs: activeProductIDs, identities: identities)
                if let reason, listing.source || listing.target { result.issues.append("\(label) · \(reason)") }
                if listing.source && reason == nil {
                    if !["menu", "home", "profile"].contains(listing.position) {
                        result.issues.append("\(label) · 请选择有效入口位置")
                    } else {
                        sources.append(resource)
                        if listing.testedAt == nil || listing.clientVersion.isEmpty {
                            result.warnings.append("\(label) · 待登记客户端版本与真机验证")
                        }
                    }
                } else {
                    result.reasons[key] = Dictionary(
                        uniqueKeysWithValues: resources.map {
                            ($0.code, listing.source ? (reason ?? "入口无效") : "该渠道未提供入口")
                        })
                }
                if !listing.target {
                    disallowed[resource.code] =
                        resource[channel == .ios ? .android : .ios].target
                        ? "仅开放另一渠道" : "未开启被推荐"
                } else if let reason {
                    disallowed[resource.code] = reason
                } else if let problem = targetIssue(for: resource, channel: channel, availableIcons: availableIcons) {
                    result.issues.append("\(label) · \(problem)")
                    disallowed[resource.code] = problem
                } else {
                    targets[resource.code] = listing.destination(channel)
                }
            }

            for source in sources {
                let key = source.key(channel)
                let effective = plan(for: source.category, source: key)
                var reasons = disallowed
                var eligible: [PromoCategory: [String]] = [:]
                for resource in resources {
                    let code = resource.code
                    if code == source.code {
                        reasons[code] = "来源自身"
                    } else if targets[code] == nil {
                        continue
                    } else if resource[channel].age > source[channel].age {
                        reasons[code] = "最低适龄高于入口"
                    } else if !effective.isEnabled(resource.category) {
                        reasons[code] = "\(resource.category.title)栏目已关闭"
                    } else if effective.hidden.contains(code) {
                        reasons[code] = "此入口已隐藏"
                    } else {
                        eligible[resource.category, default: []].append(code)
                        var item =
                            result.catalog.items[code]
                            ?? PromoItem(
                                name: resource.name, summary: resource.summary, icon: "icons/" + resource.icon,
                                destinations: [:])
                        item.destinations[channel.rawValue] = targets[code]
                        result.catalog.items[code] = item
                    }
                }
                let sections = effective.categories.compactMap { category -> PromoSection? in
                    guard let codes = eligible[category], !codes.isEmpty else { return nil }
                    return PromoSection(
                        category: category,
                        items: ordered(codes, category: category, template: source.category, source: key))
                }
                let label = "\(source.name) · \(channel.title)"
                for move in self[source: key].moves where reasons[move.code] == nil && reasons[move.anchor] != nil {
                    result.warnings.append("\(label) · \(names[move.code] ?? "作品") 的定位项不可用，已跳过该次移动")
                }
                result.reasons[key] = reasons
                if sections.isEmpty {
                    result.issues.append("\(label) · 启用的入口没有合格作品")
                } else {
                    result.catalog.views[key] = sections
                }
            }
        }
        result.issues += result.catalog.validate()
        return result
    }

    private func commonIssue(
        for resource: PromoResource, channel: PromoChannel, activeProductIDs: Set<UUID>, identities: [String: Int]
    ) -> String? {
        let listing = resource[channel]
        if !activeProductIDs.contains(resource.id) { return "产品已归档或解除关联，请停用入口和推荐" }
        if let stage = listing.stage, stage != .live { return "当前为\(stage.rawValue)，请关闭互推或核对上架状态" }
        if channel == .ios && listing.identityConflict { return "商店 ID 与查询记录冲突，请先核对上架资料" }
        if listing.publisher.isEmpty || listing.publisher != developer { return "发行主体不一致或未填写" }
        if listing.market != market || !PromoCheck.market(market) { return "市场不一致或无效" }
        if !(0...18).contains(listing.age) { return "请确认最低适龄" }
        if !listing.storeURL.isEmpty {
            guard let destination = listing.destination(channel) else { return "官方详情地址无效或与市场不符" }
            if identities[destination.id, default: 0] > 1 { return "商店 ID 重复" }
        }
        if listing.verifiedAt == nil { return "未核验主体、市场、年龄与在售状态" }
        return nil
    }

    private func targetIssue(for resource: PromoResource, channel: PromoChannel, availableIcons: Set<String>) -> String?
    {
        if resource[channel].storeURL.isEmpty { return "缺少官方商店地址" }
        if !PromoCheck.text(resource.name, limit: 60) { return "公开名称需为 1～60 字纯文本" }
        if !PromoCheck.text(resource.summary, limit: 100) { return "简介需为 1～100 字纯文本" }
        if !PromoCheck.icon("icons/" + resource.icon) || !availableIcons.contains(resource.icon) { return "缺少展示图标" }
        if !resource.authorized { return "公开文案与图标尚未确认授权" }
        return nil
    }
}

extension PromoCatalog {
    func changes(from previous: PromoCatalog?) -> [PromoChange] {
        let keys = Set(views.keys).union(previous?.views.keys.map { $0 } ?? [])
        return keys.sorted().compactMap { key in
            guard let next = views[key] else { return PromoChange(id: key, summary: "撤回入口") }
            guard let previous, let prior = previous.views[key] else {
                return PromoChange(id: key, summary: "新增入口 · \(next.flatMap(\.items).count) 款")
            }
            let channel = PromoCheck.route(key)?.1.rawValue ?? ""
            let oldFront = prior.map { PromoSection(category: $0.category, items: Array($0.items.prefix(3))) }
            let newFront = next.map { PromoSection(category: $0.category, items: Array($0.items.prefix(3))) }
            let old = Set(prior.flatMap(\.items))
            let new = Set(next.flatMap(\.items))
            let front = Set(newFront.flatMap(\.items))
            let additions = new.subtracting(old)
            let removed = old.subtracting(new)
            func names(_ codes: Set<String>) -> String {
                codes.sorted().compactMap { items[$0]?.name ?? previous.items[$0]?.name }.joined(separator: "、")
            }
            var details: [String] = []
            if !additions.isDisjoint(with: front) { details.append("首屏新增 " + names(additions.intersection(front))) }
            if !additions.isSubset(of: front) { details.append("展开后新增 " + names(additions.subtracting(front))) }
            if !removed.isEmpty { details.append("移除 " + names(removed)) }
            if oldFront != newFront && additions.isDisjoint(with: front) { details.append("首屏顺序变化") }
            if details.isEmpty && prior != next { details.append("展开后顺序变化") }
            let edits = old.intersection(new).filter { code in
                guard let a = previous.items[code], let b = items[code] else { return true }
                return a.name != b.name || a.summary != b.summary || a.icon != b.icon
                    || a.destinations[channel] != b.destinations[channel]
            }
            if !edits.isEmpty { details.append("资料变更 " + names(edits)) }
            if previous.developer != developer || previous.feedback != feedback { details.append("站点资料变更") }
            return details.isEmpty ? nil : PromoChange(id: key, summary: details.joined(separator: " · "))
        }
    }
}
