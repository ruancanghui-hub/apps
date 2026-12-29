import SwiftUI

enum DetailPage: String, CaseIterable {
    case workspace = "工作区"
    case handoff = "交接"
    case agreements = "上线协议"
}

struct ShelfCard: View {
    let product: Product
    let git: GitSnapshot?
    let selected: Bool
    let select: (DetailPage) -> Void
    let favorite: () -> Void
    let locate: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hover = false
    @State private var starPulse = 0
    @State private var starBurst = 0

    private var change: (String, Color) {
        if product.active == nil { return ("未关联目录", .secondary) }
        guard let git else { return ("读取中", .secondary) }
        if let error = git.error { return (error == "未关联 Git" ? "无仓库" : "需检查", .secondary) }
        if git.conflicts > 0 { return ("\(git.conflicts) 项冲突", .red) }
        return git.changes > 0 ? ("\(git.changes) 项改动", .orange) : ("无改动", .secondary)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let issues = product.agreementIssues
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    select(.workspace)
                } label: {
                    HStack(spacing: 11) {
                        ShelfIcon(product: product)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(product.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(
                                product.workspaces.count > 1
                                    ? "\(product.workspaces.count) 个工作区" : product.shortPlatform
                            )
                            .foregroundStyle(.secondary).font(.system(size: 12)).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(product.name)
                    .accessibilityLabel("查看 \(product.name) 工作区")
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
                HStack(spacing: 7) {
                    Image(systemName: "arrow.triangle.branch").frame(width: 16).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(git?.branch.nonEmpty ?? (product.active == nil ? "工程" : "Git"))
                        .lineLimit(1).truncationMode(.middle).fontDesign(.monospaced)
                        .contentTransition(.opacity)
                    Spacer(minLength: 4)
                    Text(change.0).foregroundStyle(change.1).lineLimit(1)
                }.help(git?.error ?? git?.branch ?? "等待刷新")
                HStack(spacing: 7) {
                    Image(systemName: "link").frame(width: 16).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("上线资料")
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Circle().frame(width: 6, height: 6)
                        Text(product.agreements.isEmpty ? "待添加" : issues > 0 ? "\(issues) 项待处理" : "已核对")
                            .contentTransition(.numericText())
                    }.foregroundStyle(product.agreements.isEmpty ? Color.secondary : issues > 0 ? .orange : .green)
                }
            }.font(.system(size: 12.5)).padding(.top, 19).padding(.bottom, 15)
            Divider()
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
                    select(.handoff)
                } label: {
                    HStack(spacing: 5) {
                        Text("交接")
                        Image(systemName: "arrow.right")
                    }
                }.buttonStyle(ShelfButtonStyle(prominent: true))
            }.buttonStyle(ShelfButtonStyle()).padding(.horizontal, -5).padding(.top, 10)
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
        .background {
            shape.fill(Color.shelfCard)
                .shadow(
                    color: selected ? Color.shelfBlue.opacity(0.13) : Color.black.opacity(hover ? 0.095 : 0.045),
                    radius: hover || selected ? 9 : 3, y: hover ? 4 : 2)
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
        .animation(reduce ? nil : .spring(duration: 0.26), value: hover)
        .animation(reduce ? nil : .snappy(duration: 0.2), value: selected)
        .animation(reduce ? nil : .easeInOut(duration: 0.2), value: issues)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(product.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
