import SwiftUI

struct StoreCardStrip: View {
    let product: Product
    let store: LibraryStore
    let studio: PromoStudio
    @Environment(\.openWindow) private var openWindow
    private func open(_ page: Int) { studio.showGrowth(product, page: page, window: openWindow) }
    var body: some View {
        let resource = studio.main.book.entry(product.id)
        let listing = resource?[.ios]
        let url = listing?.publicLink(for: product.bundleID)
        let plan = listing?.plan
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                Button {
                    open(0)
                } label: {
                    Label("商店", systemImage: "storefront")
                }.help("上架与版本进度")
                Spacer(minLength: 2)
                if let url, let listing {
                    Link(destination: url) {
                        Text(listing.market.uppercased() + " · " + (listing.releaseVersion?.nonEmpty ?? "") + " 在售")
                            .foregroundStyle(listing.needsCheck ? Color.orange : Color.green)
                    }.help(listing.needsCheck ? "上次在售，本次待核实" : url.absoluteString)
                    Button {
                        ShelfPanel.copy(url.absoluteString, store, message: "已复制 " + product.name + " 商店链接")
                    } label: {
                        Image(systemName: "doc.on.doc").foregroundStyle(Color.accentColor).frame(width: 22, height: 18)
                    }.help("复制商店链接").accessibilityLabel("复制" + product.name + "商店链接")
                } else {
                    Button(
                        plan?.phase.rawValue
                            ?? (listing?.status == .removed ? "已下架" : (listing?.status == .live ? "需复核" : "未登记"))
                    ) { open(0) }
                    .foregroundStyle(Color.accentColor)
                }
            }
            if let plan, url != nil {
                Button {
                    open(0)
                } label: {
                    HStack {
                        Text("下一版 " + plan.version)
                        Spacer()
                        Text(plan.phase.rawValue).foregroundStyle(Color.accentColor)
                    }
                }
            }
            HStack(spacing: 4) {
                if url != nil, let apple = listing?.storefront {
                    Button {
                        open(0)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill").foregroundStyle(.orange).accessibilityHidden(true)
                            Text(apple.ratingLabel).monospacedDigit()
                        }
                    }
                } else {
                    Text(plan?.action ?? (url == nil ? "待匹配商店" : "评分待同步")).foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                let unread = resource?.pendingFeedbackCount ?? 0
                let total = resource?.tickets.count ?? 0
                Button {
                    open(2)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "bubble.left").accessibilityHidden(true)
                        Text(unread > 0 ? "待评估 \(unread)" : total > 0 ? "反馈 \(total)" : "反馈")
                    }.foregroundStyle(unread > 0 ? Color.accentColor : Color.secondary)
                }.accessibilityLabel("用户反馈，共 \(total) 条，\(unread) 条待评估")
            }
            if let sample = resource?.recentReviews, url != nil {
                Button {
                    open(2)
                } label: {
                    HStack {
                        Text("近期四五星评论")
                        Spacer()
                        Text(sample.total > 0 ? "\(sample.positive)/\(sample.total)" : "暂无评论").monospacedDigit()
                    }.foregroundStyle(.secondary)
                }.help("最近同步的一页有星文字评论")
            }
        }.buttonStyle(.plain).font(.callout).lineLimit(1).minimumScaleFactor(0.88)
    }
}
