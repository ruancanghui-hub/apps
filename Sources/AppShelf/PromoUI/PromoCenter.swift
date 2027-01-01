import SwiftUI

struct PromoCenter: View {
    let library: LibraryStore
    @Bindable var studio: PromoStudio
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var tabs
    private var model: PromoWorkspace { studio.current }
    private var motion: Animation? { reduce ? nil : .snappy(duration: 0.26) }
    private var products: [Product] { studio.demo ? model.sampleProducts : library.products }

    var body: some View {
        @Bindable var workspace = model
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.swap")
                    .font(.title2.bold()).foregroundStyle(.white).frame(width: 36, height: 36)
                    .background(
                        LinearGradient(colors: [.indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text("互推中心").font(.title3.bold())
                    Text(
                        studio.demo
                            ? "隔离演示 · 仅本机"
                            : (model.book.online ? "HTTPS 站点" : "本地站点") + " · " + model.book.draft.market.uppercased()
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 3) {
                    ForEach(PromoPage.allCases, id: \.self) { tab in
                        let active = studio.page == tab
                        Button {
                            withAnimation(motion) {
                                studio.page = tab
                                model.proof = false
                            }
                        } label: {
                            Label(tab.rawValue, systemImage: tab.icon).font(.body.weight(active ? .semibold : .regular))
                                .padding(.horizontal, 16).frame(height: 32)
                                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                .background {
                                    if active {
                                        RoundedRectangle(cornerRadius: 8).fill(Color.shelfCard)
                                            .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                            .matchedGeometryEffect(id: "active", in: tabs)
                                    }
                                }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                    }
                }.padding(3).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 11))
                Spacer()
                Button(studio.demo ? "退出演示" : "体验演示", systemImage: studio.demo ? "xmark.circle" : "play.circle") {
                    withAnimation(motion) {
                        studio.demo.toggle()
                        studio.page = studio.demo ? .plan : .resources
                    }
                }
                Button("站点设置", systemImage: "gearshape") { studio.setup = true }.disabled(studio.demo || !model.ready)
            }.padding(.horizontal, 22).padding(.vertical, 14)
            Divider()
            if !model.storageError.isEmpty {
                HStack {
                    Text(model.storageError)
                    Button("重试保存") { model.retrySave() }
                }.foregroundStyle(.red).padding(8)
            }
            if model.ready {
                if studio.demo {
                    HStack {
                        Label("演示资料与真实产品隔离，商店跳转已关闭。", systemImage: "testtube.2")
                        Spacer()
                        if let next = model.book.draft.resources.first(where: { !$0[.ios].target }) {
                            Button("加入「\(next.name)」", systemImage: "plus.circle.fill") {
                                withAnimation(motion) { model.nextDemo() }
                            }.buttonStyle(.borderedProminent)
                        }
                    }.padding(.horizontal, 22).frame(height: 43).background(Color.indigo.opacity(0.09))
                }
                Group {
                    switch studio.page {
                    case .resources:
                        PromoResources(studio: studio, model: model, products: products).id(studio.request)
                    case .plan:
                        PromoPlans(studio: studio, model: model)
                    case .publish:
                        PromoReleaseView(studio: studio, model: model)
                    }
                }
                .id(studio.page).transition(reduce ? .identity : .opacity.combined(with: .offset(y: 7)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.error.isEmpty {
                ProgressView("正在准备互推资源…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("无法打开互推草稿", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(model.error)
                } actions: {
                    Button("重试") { Task { await model.load() } }
                }
            }
        }
        .background(Color.shelfCanvas)
        .disabled(model.busy)
        .overlay(alignment: .bottom) {
            if model.busy || !model.message.isEmpty {
                HStack(spacing: 9) {
                    if model.busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    Text(model.busy ? "正在处理，请稍候…" : model.message)
                }.padding(.vertical, 10).padding(.horizontal, 18).background(.thickMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 4).padding(.bottom, 23).allowsHitTesting(false)
                    .transition(reduce ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(motion, value: model.message)
        .animation(motion, value: model.busy)
        .sheet(isPresented: $studio.setup) { PromoSetup(model: model) }
        .sheet(isPresented: $studio.review) { PromoObservations(model: model) }
        .alert(
            "互推中心",
            isPresented: Binding(
                get: { workspace.ready && !workspace.error.isEmpty }, set: { if !$0 { workspace.error = "" } })
        ) {
            Button("知道了") { workspace.error = "" }
        } message: {
            Text(workspace.error)
        }
        .task(id: studio.demo) {
            let current = model
            await current.load()
            if !current.demo { current.active = Set(library.products.filter { !$0.archived }.map(\.id)) }
        }
        .onChange(of: library.products) { _, items in studio.main.active = Set(items.filter { !$0.archived }.map(\.id))
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            studio.main.flush()
            if studio.sample.ready { try? FileManager.default.removeItem(at: studio.sample.files.folder) }
        }
        .onDisappear { studio.main.flush() }
    }
}

extension View {
    func promoCard(_ inset: CGFloat = 16) -> some View {
        padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.shelfCard, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.06)))
            .shadow(color: .black.opacity(0.025), radius: 5, y: 2)
    }
}

struct PromoHeading: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title, systemImage: icon).font(.headline).foregroundStyle(.primary)
    }
}

struct PromoBadge: View {
    let text: String
    var color = Color.blue
    var body: some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 8).frame(height: 21).background(color.opacity(0.11), in: Capsule())
    }
}
