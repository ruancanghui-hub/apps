import Foundation

extension ShippingDraft {
    // Old saved drafts predate the private submission form.
    var review: ShippingSubmission {
        get { submission ?? ShippingSubmission() }
        set { submission = newValue }
    }

    /// Derive operator guidance at display/export time. Never persist a version, device
    /// or product count as a manual commercial decision when the draft changes.
    var preparedSubmission: ShippingSubmission {
        var info = review
        if info.primaryLanguage.trimmed.isEmpty { info.primaryLanguage = ShippingSubmission.defaultLanguage }
        if info.agreements.trimmed.isEmpty {
            let app = listing.en.name.trimmed.nonEmpty ?? listing.zh.name.trimmed
            let support = pages.email.trimmed.nonEmpty ?? "待补公开支持邮箱"
            info.agreements = [
                "适用应用｜\(app)（\(listing.bundleID)）",
                "服务主体｜\(pages.developer.trimmed.nonEmpty ?? "待确认服务主体")",
                "技术支持｜\(support)",
                "公开链接｜核对上方两种语言的隐私政策、用户协议和技术支持地址，验证通过后再填写。",
            ].joined(separator: "\n")
        }
        if info.release.trimmed.isEmpty {
            let devices = [phone ? "iPhone" : nil, pad ? "iPad" : nil].compactMap { $0 }.joined(separator: "、")
            info.release = [
                "本次提交｜\(listing.isUpdate ? "版本更新" : "首次上架") · \(listing.version)（\(listing.build)）",
                "支持设备｜\(devices.nonEmpty ?? "待选择")",
                "主要语言｜\(info.primaryLanguage)",
                "本地化｜英文（美国）、简体中文",
                "价格与销售地区｜待核对 App Store Connect 中的应用定价和销售范围",
                "发布方式｜待确认审核通过后的发布时间和方式",
            ].joined(separator: "\n")
        }
        if info.commerce.trimmed.isEmpty {
            if listing.products.isEmpty {
                info.commerce = listing.commerceConfirmed ? "内购与会员｜已核对本版没有待审商品。"
                    : "内购与会员｜当前清单为空，请对照本版购买入口与 App Store Connect 商品清单核实。"
            } else {
                info.commerce = listing.products.enumerated().map { i, product in
                    let name = product.productID.trimmed.nonEmpty ?? "商品 \(i + 1)"
                    let period = product.kind == .subscription || product.kind == .nonRenewing ? "订阅周期、" : ""
                    return "\(name)｜\(product.kind.title)，待核对\(period)价格和销售地区"
                }.joined(separator: "\n")
            }
        }
        return info
    }
}

extension ShippingSubmission {
    /// Use only field labels in public-facing progress, manifests and reports.
    func issues(for listing: StoreListing) -> [String] {
        var result = [String]()
        if primaryLanguage.trimmed.isEmpty { result.append("请确认 App Store 主语言") }
        if minimumOS.trimmed.isEmpty { result.append("请核对当前发行目标的最低 iOS 版本") }
        if ["games", "游戏"].contains(listing.category.trimmed.lowercased()), subcategories.trimmed.isEmpty {
            result.append("请核对游戏子类别")
        }
        if appleID.trimmed.isEmpty { result.append("请从 App Store Connect 补充应用的数字 Apple ID") }
        if signIn.isEmpty { result.append("请核实审核是否需要登录") }
        if !hasContact { result.append("请补全审核联系人姓名、邮箱和含国际区号的电话") }
        if listing.reviewNotes.trimmed.isEmpty { result.append("请补充英文审核操作步骤") }
        if reviewNotesZH.trimmed.isEmpty { result.append("请补充审核备注的中文对照") }
        var groups = [("年龄分级问卷", ageRating), ("App 隐私标签", privacy), ("协议发布与支持", agreements),
                      ("应用定价与发布", release)]
        if !listing.products.isEmpty { groups.append(("商品定价与销售范围", commerce)) }
        for (name, text) in groups {
            if text.trimmed.isEmpty || text.contains("待核") || text.contains("待确认") || text.contains("待补") {
                result.append("请核对" + name)
            }
        }
        for (locale, copy) in [("英文", listing.en), ("中文", listing.zh)]
            where copy.subtitle.trimmed.isEmpty || copy.promotionalText.trimmed.isEmpty {
            result.append("\(locale)副标题或推广文本尚未补齐（可选）")
        }
        return result
    }
}
