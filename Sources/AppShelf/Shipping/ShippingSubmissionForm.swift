import SwiftUI

struct ShippingSubmissionForm: View {
    @Binding var submission: ShippingSubmission?
    @Binding var englishNotes: String
    let prepared: ShippingSubmission
    @State private var blockedField: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("审核与发布资料", systemImage: "lock").font(.headline)
                Spacer()
                Picker("需要登录", selection: field(\.signIn, "需要登录")) {
                    Text("待核实").tag("")
                    Text("否 · No").tag("No")
                    Text("是 · Yes").tag("Yes")
                }.pickerStyle(.segmented).fixedSize()
            }
            Text("请核对分类、年龄和隐私草稿。审核联系方式仅保存在本机，演示凭据请直接填在 Apple 后台。")
                .font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .top) {
                input("Apple ID", \.appleID, "应用的数字 ID")
                input("主语言", \.primaryLanguage, ShippingSubmission.defaultLanguage)
                input("子类别", \.subcategories)
                input("最低系统版本", \.minimumOS)
            }
            HStack(alignment: .top) {
                input("审核联系人 · 姓", \.lastName).frame(maxWidth: 110)
                input("名", \.firstName).frame(maxWidth: 110)
                input("审核联系邮箱", \.email)
                input("电话", \.phone, "含国际区号")
            }
            if submission?.signIn == "Yes" {
                Text("演示账号及登录凭据请只在 App Store Connect 的审核信息中填写。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            DisclosureGroup {
                TextField("英文审核操作说明", text: $englishNotes, axis: .vertical)
                    .lineLimit(3...12).labelsHidden().accessibilityLabel("英文审核操作说明").padding(.vertical, 5)
            } label: {
                HStack {
                    Text("审核备注 · English (U.S.)")
                    Spacer()
                    Text(englishNotes.trimmed.isEmpty ? "待填写" : "\(englishNotes.utf8.count) / 4000 字节")
                        .font(.caption).foregroundStyle(englishNotes.utf8.count > 4000 ? Color.red : Color.secondary)
                }
            }
            editor("审核备注 · 中文对照", \.reviewNotesZH, prompt: "按英文审核备注的顺序核对操作步骤和预期结果。")
            editor("年龄分级问卷", \.ageRating)
            editor("App 隐私标签", \.privacy)
            editor("协议发布与支持", \.agreements)
            editor("应用定价与发布", \.release)
            editor("商品定价与销售范围", \.commerce)
            Divider()
        }
        .textFieldStyle(.roundedBorder)
    }

    private var warning: String? {
        if let blockedField { return "“\(blockedField)”含疑似凭据或私有路径，本次输入未保存。" }
        do { try submission?.validate() }
        catch { return error.localizedDescription }
        return nil
    }

    /// Merely viewing a pre-existing draft should not replace it or invalidate its last package.
    private func field(_ path: WritableKeyPath<ShippingSubmission, String>, _ label: String) -> Binding<String> {
        Binding(get: {
            let stored = submission?[keyPath: path] ?? ""
            return stored.isEmpty ? prepared[keyPath: path] : stored
        }, set: { value in
            guard !ShippingSubmission.unsafe(value) else { blockedField = label; return }
            blockedField = nil
            var draft = submission ?? ShippingSubmission()
            guard draft[keyPath: path] != value else { return }
            draft[keyPath: path] = value
            submission = draft
        })
    }

    private func input(_ title: String, _ path: WritableKeyPath<ShippingSubmission, String>, _ hint: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.medium))
            TextField(title, text: field(path, title), prompt: Text(hint))
                .labelsHidden().accessibilityLabel(title)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func editor(_ title: String, _ path: WritableKeyPath<ShippingSubmission, String>, prompt: String? = nil) -> some View {
        let value = field(path, title)
        let count = value.wrappedValue.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.count
        let hint = prompt ?? "每行一项，用全角竖线分隔字段和内容，如「字段名｜填写结论与依据」。"
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 5) {
                Text(hint).font(.callout).foregroundStyle(.secondary)
                TextField(title, text: value, axis: .vertical)
                    .lineLimit(3...12).labelsHidden().accessibilityLabel(title).accessibilityHint(hint)
            }.padding(.vertical, 5)
        } label: {
            HStack {
                Text(title)
                Spacer()
                Text(count == 0 ? "待填写" : "\(count) 行").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
