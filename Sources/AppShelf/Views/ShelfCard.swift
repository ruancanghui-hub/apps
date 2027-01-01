import SwiftUI

enum DetailPage: String, CaseIterable {
    case workspace = "工作区"
    case handoff = "交接"
    case agreements = "上线协议"
}

struct ShelfCard: View {
    let store: LibraryStore
    let product: Product
    let subtitle: String
    let issues: Int
    let selected: Bool
    let select: (DetailPage) -> Void
    let favorite: () -> Void
    let locate: () -> Void
    let resume: () -> Void
    let quickCommit: (GitSnapshot) -> Void
    @Environment(\.openWindow) private var openWindow
    @Environment(PromoStudio.self) private var studio
    @Environment(MonetizationStore.self) private var monetization
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hover = false
    @State private var starPulse = 0
    @State private var starBurst = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    select(.workspace)
                } label: {
                    HStack(spacing: 11) {
                        ShelfIcon(product: product)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(product.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(subtitle)
                                .foregroundStyle(.secondary).font(.system(size: 12)).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(product.name)
                    .accessibilityLabel("查看 \(product.name) 工作区")
                Button {
                    openWindow(id: "social", value: product.id)
                } label: {
                    Image(systemName: "megaphone")
                        .foregroundStyle(selected || hover ? Color.accentColor : .secondary)
                        .frame(width: 21, height: 23).contentShape(Rectangle())
                }.buttonStyle(.plain).help("我要推广").accessibilityLabel("我要推广 " + product.name)
                Button {
                    if !reduce {
                        starPulse += 1
                        if !product.favorite { starBurst += 1 }
                    }
                    favorite()
                } label: {
                    Image(systemName: product.favorite ? "star.fill" : "star")
                        .foregroundStyle(product.favorite ? Color.orange : .secondary.opacity(hover ? 1 : 0.6))
                        .symbolEffect(.bounce, value: starPulse)
                        .overlay { FavoriteBurst(trigger: starBurst) }
                        .frame(width: 21, height: 23).contentShape(Rectangle())
                }.buttonStyle(.plain).help(product.favorite ? "取消收藏" : "收藏")
                    .accessibilityLabel((product.favorite ? "取消收藏 " : "收藏 ") + product.name)
            }
            VStack(spacing: 9) {
                if product.iosCandidate {
                    StoreCardStrip(product: product, store: store, studio: studio)
                }
                CardGitLine(
                    store: store, workspaceID: product.active?.id, quickCommit: product.archived ? nil : quickCommit)
                HStack(spacing: product.iosCandidate ? 5 : 7) {
                    if product.iosCandidate {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 5) { Text("协议"); agreementState }
                            HStack(spacing: 4) {
                                Circle().fill(agreementColor).frame(width: 6, height: 6)
                                Text("协议")
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("协议，" + agreementStatus)
                        .help("协议 · " + agreementStatus)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button { openWindow(id: "shipping-document", value: product.id) } label: {
                            Text("填写资料").font(.system(size: 12, weight: .medium))
                                .fixedSize().padding(.horizontal, 3).frame(height: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help("在应用架查看上架AppStore填写资料.md、宣传图与视频路径")
                        .accessibilityLabel(product.name + " · 查看填写资料")
                        .accessibilityIdentifier("shipping.document." + product.id.uuidString)
                        ShippingLaunchButton(product: product, card: true)
                    } else {
                        Image(systemName: "link").frame(width: 16).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("上线资料")
                        Spacer(minLength: 4)
                        agreementState
                    }
                }
            }.font(.system(size: 12.5)).padding(.top, 19).padding(.bottom, 15)
            Divider()
            ViewThatFits(in: .horizontal) {
                actions
                actions.labelStyle(.titleOnly)
            }
            .buttonStyle(ShelfButtonStyle()).padding(.horizontal, -5).padding(.top, 10)
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
        .background {
            shape.fill(Color.shelfCard)
                .shadow(
                    color: selected ? Color.shelfBlue.opacity(0.13) : Color.black.opacity(hover ? 0.09 : 0),
                    radius: hover || selected ? 6 : 0, y: hover ? 3 : 0)
        }
        .overlay { SelectionGleam(selected: selected) }
        .overlay(
            shape.strokeBorder(
                selected ? Color.accentColor : Color.primary.opacity(hover ? 0.18 : 0.095), lineWidth: selected ? 2 : 1)
        )
        .contentShape(shape)
        .onTapGesture { select(.workspace) }
        .onHover { hover = $0 }
        .offset(y: hover && !reduce ? -2 : 0)
        .animation(reduce ? nil : .easeOut(duration: 0.13), value: hover)
        .animation(reduce ? nil : .snappy(duration: 0.2), value: selected)
        .animation(reduce ? nil : .easeInOut(duration: 0.2), value: issues)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(product.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var agreementColor: Color { product.agreements.isEmpty ? .secondary : issues > 0 ? .orange : .green }
    private var agreementStatus: String {
        product.agreements.isEmpty ? "待添加" : issues > 0 ? "\(issues) 项待处理" : "已核对"
    }
    private var agreementState: some View {
        HStack(spacing: 4) {
            Circle().frame(width: 6, height: 6)
            Text(agreementStatus).contentTransition(.numericText())
        }.foregroundStyle(agreementColor)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button(action: locate) { Label("目录", systemImage: "folder") }
                .help("在 Finder 打开工程目录")
            Spacer(minLength: 2)
            Button {
                select(.agreements)
            } label: {
                Label("协议", systemImage: "doc.text")
            }
            Spacer(minLength: 2)
            Button {
                openWindow(id: "monetization", value: product.id)
            } label: {
                let running = monetization.running(product.id)
                Label(running ? "接入中" : "变现", systemImage: running ? "hourglass" : "dollarsign.circle")
                    .foregroundStyle(running ? Color.accentColor : .primary)
            }
            .help("Google 广告、会员订阅和一次性内购")
            .accessibilityLabel(product.name + " 应用变现")
            .disabled(product.archived)
            Spacer(minLength: 2)
            Button(action: resume) {
                HStack(spacing: 5) {
                    Text("开发")
                    Image(systemName: "arrow.right")
                }
            }.buttonStyle(ShelfButtonStyle(prominent: true)).help("继续开发  ⌘↩")
                .accessibilityLabel("继续开发 " + product.name)
        }
    }
}

private struct CardGitLine: View {
    let store: LibraryStore
    let workspaceID: UUID?
    let quickCommit: ((GitSnapshot) -> Void)?

    private func change(_ git: GitSnapshot?) -> (String, Color) {
        if workspaceID == nil { return ("未关联目录", .secondary) }
        guard let git else { return ("读取中", .secondary) }
        if let error = git.error { return (error == "未关联 Git" ? "无仓库" : "需检查", .secondary) }
        if git.conflicts > 0 { return ("\(git.conflicts) 项冲突", .red) }
        return git.changes > 0 ? ("\(git.changes) 项改动", .orange) : ("无改动", .secondary)
    }

    var body: some View {
        let git = workspaceID.flatMap { store.cardGit($0) }
        let status = change(git)
        HStack(spacing: 7) {
            Image(systemName: "arrow.triangle.branch").frame(width: 16)
                .foregroundStyle(git?.isDetached == true ? Color.orange : .secondary)
                .accessibilityHidden(true)
            Text(git?.branch.nonEmpty ?? (workspaceID == nil ? "工程" : "Git"))
                .lineLimit(2, reservesSpace: true).truncationMode(.middle).fontDesign(.monospaced).fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(git?.isDetached == true ? Color.orange : .primary)
                .contentTransition(.opacity)
                .help(git?.error ?? git?.branch ?? "等待刷新")
            Spacer(minLength: 4)
            if let git, git.canQuickCommit, let quickCommit {
                Button {
                    quickCommit(git)
                } label: {
                    HStack(spacing: 3) {
                        Text("\(git.changes) 项待提交")
                        Image(systemName: "chevron.right").font(.caption2)
                    }.foregroundStyle(.orange).contentShape(Rectangle())
                }
                .buttonStyle(.plain).fixedSize()
                .help("快速提交到 \(git.branch)…")
                .accessibilityLabel("快速提交到 \(git.branch)，共 \(git.changes) 项改动")
            } else {
                Text(status.0).foregroundStyle(status.1).lineLimit(1)
            }
        }
    }
}

struct StartShelf: View {
    let scan: () -> Void
    let quickScan: (String) -> Void
    let create: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var appeared = false

    private var suggestion: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/work").path
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(0..<3, id: \.self) { line in
                    RoundedRectangle(cornerRadius: CGFloat(34 + line * 12), style: .continuous)
                        .stroke(Color.shelfBlue.opacity(0.17 - 0.043 * Double(line)), lineWidth: 1.25)
                        .frame(width: CGFloat(122 + line * 40), height: CGFloat(122 + line * 40))
                        .rotationEffect(.degrees(appeared ? -12 + 10 * Double(line) : 0))
                        .scaleEffect(appeared ? 1 : 0.72)
                }
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 115, height: 115)
                    .shadow(color: Color.shelfBlue.opacity(0.23), radius: 16, y: 9)
                    .scaleEffect(appeared ? 1 : 0.65)
            }.frame(height: 215).accessibilityHidden(true)
                .background(
                    RadialGradient(
                        colors: [Color.shelfBlue.opacity(0.12), .clear], center: .center, startRadius: 20,
                        endRadius: 160
                    ).frame(width: 330, height: 330))
            Text("建立你的应用库").font(.system(size: 27, weight: .semibold)).padding(.top, 22)
            Text("选择存放项目的文件夹，预览识别到的应用、工作区和协议。")
                .font(.body).foregroundStyle(.secondary).padding(.top, 10)
            HStack(spacing: 12) {
                Button(action: scan) { Label("扫描项目目录", systemImage: "folder.badge.plus").frame(minWidth: 118) }
                    .buttonStyle(.borderedProminent)
                Button("手动添加", action: create).buttonStyle(.bordered)
            }.controlSize(.large).padding(.top, 25)
            if FileManager.default.fileExists(atPath: suggestion) {
                Button {
                    quickScan(suggestion)
                } label: {
                    HStack {
                        Image(systemName: "folder")
                        Text("扫描 ~/Documents/work")
                        Image(systemName: "arrow.right")
                    }
                }.buttonStyle(.link).padding(.top, 18)
            }
            Label("仅在本机整理，不会移动或修改项目文件", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 34)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                withAnimation(reduce ? nil : .spring(duration: 0.7, bounce: 0.24)) { appeared = true }
            }
    }
}
