import SwiftUI
import UniformTypeIdentifiers

struct ShippingMediaForm: View {
    @Binding var draft: ShippingDraft
    let package: ShippingPackage?
    let capture: (Bool) -> Void
    @State private var english = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Picker("素材语言", selection: $english) {
                    Text("English (U.S.)").tag(true)
                    Text("简体中文").tag(false)
                }.pickerStyle(.segmented).frame(width: 244).labelsHidden()
                Spacer()
                Toggle("iPhone", isOn: $draft.phone)
                Toggle("iPad", isOn: $draft.pad)
            }
            let locale = english ? "en-US" : "zh-Hans"
            if let package {
                let folder = package.folder.appending(path: "media/" + locale)
                let art = "creative/" + (english ? "en" : "zh-Hans") + "/creative/"
                HStack {
                    ForEach(["header", "search"], id: \.self) { name in
                        let path = art + name + ".png"
                        if package.manifest.files[path] != nil {
                            Button(name == "header" ? "标题横图" : "搜索横图", systemImage: "photo") {
                                NSWorkspace.shared.open(package.folder.appending(path: path))
                            }
                        }
                    }
                    if package.manifest.files.keys.contains(where: { $0.hasPrefix("media/\(locale)/screenshots/") }) {
                        Button("查看宣传图", systemImage: "photo.stack") { NSWorkspace.shared.open(folder.appending(path: "screenshots")) }
                    }
                    ForEach(["iPhone-Duo", "iPad"], id: \.self) { device in
                        let video = "previews/\(device).mp4"
                        if package.manifest.files["media/\(locale)/" + video] != nil {
                            Button(device + " 预览", systemImage: "play.rectangle") {
                                NSWorkspace.shared.open(folder.appending(path: video))
                            }
                        }
                    }
                    if package.manifest.files["media/\(locale)/preview.mp4"] != nil {
                        Button("播放预览视频", systemImage: "play.rectangle") { NSWorkspace.shared.open(folder.appending(path: "preview.mp4")) }
                    }
                }
            }
            ShippingMediaInput(input: english ? $draft.english : $draft.chinese) { capture(english) }.id(locale)
        }
    }
}

private struct ShippingMediaInput: View {
    @Binding var input: StoreMedia.Input
    let capture: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("应用内录屏").font(.headline)
                Spacer()
                Button("选择录屏…") {
                    let files = pick(images: false)
                    guard let first = files.first else { return }
                    var value = input
                    value.recording = first
                    value.secondRecording = files.dropFirst().first
                    input = value
                }
            }
            ForEach(Array(input.recordings.enumerated()), id: \.offset) { index, path in
                HStack {
                    Button(URL(fileURLWithPath: path).lastPathComponent) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    }.buttonStyle(.link).lineLimit(1)
                    Spacer()
                    Button("移除录屏", systemImage: "xmark.circle") {
                        var value = input
                        if index == 0 { value.recording = value.secondRecording ?? "" }
                        value.secondRecording = nil
                        input = value
                    }.labelStyle(.iconOnly)
                }
            }
            Text("每种设备一份当前语言的竖屏录屏，至少 15 秒。可同时选中 iPhone 和 iPad 两份。若截图不足四张，自动从对应录屏提取真实画面。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Text("宣传图 · \(input.screenshots.count)").font(.headline)
                Spacer()
                Button("模拟器截图", systemImage: "iphone", action: capture)
                    .help("打开已安装的应用，截取当前画面。请核对设备、语言和隐私信息。")
                Button("添加截图…", systemImage: "plus") {
                    var value = input
                    for path in pick(images: true) where !value.screenshots.contains(path) { value.screenshots.append(path) }
                    input = value
                }
            }
            Text("按展示顺序排列，每种设备最多 10 张。标题可留空，内购审核截图请在商店资料中单独添加。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if input.screenshots.isEmpty {
                ContentUnavailableView("尚未导入截图", systemImage: "photo.on.rectangle",
                    description: Text("选择当前语言的截图，或启动一台已安装此应用的 iOS 模拟器，逐页截图。"))
            }
            ForEach(Array(input.screenshots.enumerated()), id: \.element) { index, path in
                HStack(spacing: 12) {
                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: {
                        MediaThumb(path: path).frame(width: 66, height: 94)
                    }.buttonStyle(.plain).accessibilityLabel("查看第 \(index + 1) 张原图")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(index + 1)  " + URL(fileURLWithPath: path).lastPathComponent)
                            .lineLimit(1).truncationMode(.middle).font(.callout).help(path)
                        TextField("宣传标题（可选）", text: Binding(get: {
                            input.captions.indices.contains(index) ? input.captions[index] : ""
                        }, set: { new in
                            guard input.screenshots.indices.contains(index), input.screenshots[index] == path else { return }
                            // TextField can write its initial empty value while mounting.
                            // Materializing a missing caption would invalidate the package.
                            guard (input.captions.indices.contains(index) ? input.captions[index] : "") != new else { return }
                            var value = normalized
                            value.captions[index] = new
                            input = value
                        })).textFieldStyle(.roundedBorder)
                    }
                    Group {
                        Button("上移", systemImage: "chevron.up") { edit(index, to: index - 1) }.disabled(index == 0)
                        Button("下移", systemImage: "chevron.down") { edit(index, to: index + 1) }.disabled(index + 1 == input.screenshots.count)
                        Button("移除", systemImage: "minus.circle") { edit(index, to: nil) }
                    }.labelStyle(.iconOnly)
                }
                Divider()
            }
        }
    }

    private var normalized: StoreMedia.Input {
        var value = input
        value.captions = value.screenshots.indices.map { input.captions.indices.contains($0) ? input.captions[$0] : "" }
        return value
    }

    private func edit(_ index: Int, to destination: Int?) {
        var value = normalized
        guard value.screenshots.indices.contains(index) else { return }
        if let destination {
            guard value.screenshots.indices.contains(destination) else { return }
            value.screenshots.swapAt(index, destination)
            value.captions.swapAt(index, destination)
        } else {
            value.screenshots.remove(at: index)
            value.captions.remove(at: index)
        }
        input = value
    }

    private func pick(images: Bool) -> [String] {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = images ? [.png, .jpeg, .heic, .webP] : [.quickTimeMovie, .mpeg4Movie, UTType(filenameExtension: "m4v") ?? .movie]
        picker.allowsMultipleSelection = true
        guard picker.runModal() == .OK else { return [] }
        if !images && picker.urls.count > 2 {
            let alert = NSAlert()
            alert.messageText = "每种设备只需一份录屏，请最多选择两份。"
            alert.runModal()
            return []
        }
        return picker.urls.map(\.path)
    }
}

struct MediaThumb: View {
    let path: String
    @State private var thumbnail: CGImage?
    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 2).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4))
            } else { Image(systemName: "photo") }
        }.task(id: path) {
            thumbnail = await Task.detached { [path] in
                guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil as CGImage? }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 200,
                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
            }.value
        }
    }
}
