import Darwin
import Foundation

/// Local, bounded static analysis. Only controlled vocabulary and locations leave the lexer.
/// A signal is evidence of an implementation, not proof that the user took that action.
struct InteractionScan: Sendable {
    struct Signal: Equatable, Sendable {
        let action: String
        let subject: String
        let file: String
        let line: Int
        let weight: Int
    }

    var signals: [Signal] = []
    var images: [URL] = []
    var sounds: [URL] = []
    var fonts: [URL] = []
    var filesRead = 0
    var amounts: [Int] = []
    var englishName = ""
    var holdMilliseconds: Int?
    var workspace: Workspace?

    static func inspect(_ workspace: Workspace) async -> Self {
        guard let root = Root(workspace) else { return Self() }
        var reader = Reader(root: root)
        reader.visit("")
        reader.analyze()
        guard !Task.isCancelled, Root(workspace) != nil else { return Self() }
        reader.scan.workspace = workspace
        return reader.scan
    }

    /// Recheck project identity and every path component when the renderer actually consumes a resource.
    func data(_ url: URL, limit: Int = 60_000_000) -> Data? {
        guard url.isFileURL, images.contains(url) || sounds.contains(url) || fonts.contains(url),
            let workspace, let root = Root(workspace), url.path.hasPrefix(root.path + "/")
        else { return nil }
        return root.read(String(url.path.dropFirst(root.path.count + 1)), limit: min(limit, 60_000_000))
    }

    fileprivate final class Root {
        let path: String
        let fd: Int32

        init?(_ workspace: Workspace) {
            let raw = workspace.path
            guard !Task.isCancelled, raw.hasPrefix("/"), !raw.split(separator: "/").isEmpty,
                !workspace.identity.isEmpty,
                raw.rangeOfCharacter(from: .controlCharacters) == nil,
                !raw.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
            else { return nil }
            path =
                (raw.hasPrefix("/var/") || raw.hasPrefix("/tmp/") ? "/private" : "")
                + URL(fileURLWithPath: raw, isDirectory: true).path
            fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_DIRECTORY)
            var st = stat()
            guard fd >= 0, fstat(fd, &st) == 0, workspace.identity == "\(st.st_dev):\(st.st_ino)" else { return nil }
        }
        deinit { if fd >= 0 { close(fd) } }

        func read(_ file: String, limit: Int, checkOnly: Bool = false) -> Data? {
            guard !Task.isCancelled, !file.isEmpty, !file.hasPrefix("/"), !file.contains("\0"),
                !file.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
            else { return nil }
            let handle = openat(fd, file, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
            guard handle >= 0 else { return nil }
            defer { close(handle) }
            var st = stat()
            guard fstat(handle, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1,
                st.st_size > 0, st.st_size <= limit
            else { return nil }
            if checkOnly { return Data() }
            let input = FileHandle(fileDescriptor: handle, closeOnDealloc: false)
            guard let bytes = try? input.read(upToCount: Int(st.st_size)), bytes.count == st.st_size else { return nil }
            return bytes
        }
    }

    fileprivate struct Reader {
        let root: Root
        var scan = InteractionScan()
        var folders = 600
        var entries = 16_000
        var source: [(file: String, priority: Int)] = []
        var media: [String] = []
        var references: Set<String> = []
        var evidence: [String: Signal] = [:]
        var occurrences: [String: Int] = [:]
        static let code: Set<String> = [
            "dart", "swift", "m", "mm", "kt", "java", "ts", "tsx", "js", "jsx", "vue", "svelte", "html", "ets", "qml",
            "cs", "py",
        ]
        static let image: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "avif", "gif"]
        static let audio: Set<String> = ["wav", "aif", "aiff", "caf", "m4a", "mp3", "ogg"]
        static let font: Set<String> = ["ttf", "otf"]
        static let resources: Set<String> = [
            "assets", "images", "art", "artwork", "drawable", "mipmap", "resources", "res", "media", "raw", "branding",
            "sprites", "textures", "public", "static", "sounds", "audio", "icons", "fonts", "pictures", "img",
            "illustrations",
        ]
        static let ignore: Set<String> = [
            "pods", "node_modules", "vendor", "third_party", "dependencies", "packages", "deriveddata", "carthage",
            "coverage",
            "test", "tests", "integration_test", "uitests", "e2e", "example", "examples", "samples", "sample", "mock",
            "mocks",
            "generated", "generated_sources", "source_images", "layout_designs", "design_refs", "design", "catalog",
            "devtools",
            "docs", "doc", "screenshots", "output", "dist", "build", "qa", "backups", "temp", "builds", "target",
            "local",
            "licenses", "debug", "legal", "analytics", "feedback", "storage", "network", "settings", "security",
            "authentication",
            "cache", "logs", "log", "uploads", "downloads", "database", "env", "config", "secrets", "personal", "user",
            "users",
            "审核", "截图", "设计稿", "私有", "内部", "测试", "隐私", "账号", "登录", "密码",
        ]
        static let sensitive = [
            "token", "secret", "password", "credential", "internal", "private", "login", "signup", "signin", "api_key",
            "apikey",
            "profile", "checkout", "receipt", "payment", "purchase", "account", "keychain", "keystore", "certificate",
            "privacy",
            "firebase", "oauth", "diagnostic", ".min.", ".freezed.", ".g.dart", "_test.", "_spec.", ".test.", ".spec.",
            "debug",
        ]

        /// Entry limits include excluded files. An unrelated repository nested inside this workspace
        /// is not a source of visuals or interaction evidence.
        mutating func visit(_ folder: String, depth: Int = 0, assets: Bool = false) {
            guard !Task.isCancelled, folders > 0, entries > 0, depth <= 14 else { return }
            let fd = openat(root.fd, folder.isEmpty ? "." : folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard fd >= 0 else { return }
            guard let dir = fdopendir(fd) else {
                close(fd)
                return
            }
            defer { closedir(dir) }
            folders -= 1
            var list: [(String, Bool)] = []
            var remaining = 1600
            while entries > 0, remaining > 0, !Task.isCancelled, let item = readdir(dir) {
                remaining -= 1
                entries -= 1
                let len = Int(item.pointee.d_namlen)
                guard
                    let name = withUnsafeBytes(
                        of: &item.pointee.d_name, { String(bytes: $0.prefix(len), encoding: .utf8) })
                else { continue }
                if depth > 0 && [".git", "pubspec.yaml", "Package.swift", "package.json"].contains(name) { return }
                guard !name.hasPrefix("."), name.rangeOfCharacter(from: .controlCharacters) == nil,
                    item.pointee.d_type == DT_DIR || item.pointee.d_type == DT_REG
                else { continue }
                let lower = name.lowercased()
                guard !Self.ignore.contains(lower), !Self.sensitive.contains(where: lower.contains),
                    !lower.hasSuffix("tests"), !lower.hasSuffix(".app"), !lower.hasSuffix(".framework")
                else { continue }
                list.append((name, item.pointee.d_type == DT_DIR))
            }
            // Protect source discovery from unusually large asset catalogs.
            let primary: Set<String> = ["lib", "src", "Sources", "app", "pages", "views", "assets", "res"]
            for (name, directory) in list.sorted(by: {
                if depth == 0, primary.contains($0.0) != primary.contains($1.0) { return primary.contains($0.0) }
                return $0.0 < $1.0
            }) {
                guard !Task.isCancelled else { return }
                let path = folder.isEmpty ? name : folder + "/" + name
                let lower = name.lowercased()
                if directory {
                    if assets && lower == "source" { continue }
                    let material =
                        assets || Self.resources.contains(lower) || lower.hasSuffix(".xcassets")
                        || lower.hasPrefix("drawable-") || lower.hasPrefix("mipmap-")
                    visit(path, depth: depth + 1, assets: material)
                    continue
                }
                let ext = (lower as NSString).pathExtension
                if assets, lower.hasPrefix("launchimage") || lower.contains("splash") && path.contains("/res/drawable")
                {
                    continue
                }
                if assets && (Self.image.contains(ext) || Self.audio.contains(ext) || Self.font.contains(ext)) {
                    media.append(path)
                } else if Self.code.contains(ext) || ["app_en.arb", "infoplist.strings", "strings.xml"].contains(lower)
                {
                    let parts = path.lowercased().split(separator: "/")
                    var priority = 0
                    if parts.contains(where: { ["features", "modules", "views", "pages", "screens"].contains($0) }) {
                        priority += 4
                    }
                    if [
                        "controller", "home", "main", "app_localizations", "appwidget", "activity", "viewmodel", "page",
                    ].contains(where: lower.contains) {
                        priority += 6
                    }
                    if ["theme", "helpers", "util", "splash", "onboarding", "generated"].contains(where: lower.contains)
                    {
                        priority -= 4
                    }
                    source.append((path, priority))
                }
            }
        }

        mutating func analyze() {
            source.sort { $0.priority == $1.priority ? $0.file < $1.file : $0.priority > $1.priority }
            var budget = 4_000_000
            for item in source.prefix(360) {
                guard !Task.isCancelled, budget > 0 else { break }
                guard let bytes = root.read(item.file, limit: min(320_000, budget)) else { continue }
                budget -= bytes.count
                guard !bytes.contains(0), let text = String(data: bytes, encoding: .utf8) else { continue }
                scan.filesRead += 1
                analyze(text, file: item.file, priority: item.priority)
            }
            let ranked = evidence.map { key, s in
                Signal(
                    action: s.action, subject: s.subject, file: s.file, line: s.line,
                    weight: s.weight + min(8, occurrences[key, default: 1] - 1))
            }.sorted {
                $0.weight == $1.weight ? ($0.action, $0.subject) < ($1.action, $1.subject) : $0.weight > $1.weight
            }
            scan.signals = Array(ranked.prefix(48))
            let domain = Set(scan.signals.prefix(10).map(\.subject))
            let base = URL(fileURLWithPath: root.path, isDirectory: true)
            var candidates: [(String, Int)] = []
            for path in media {
                let name = path.lowercased()
                let leaf = (name as NSString).lastPathComponent
                let stem = (leaf as NSString).deletingPathExtension
                let family = stem.trimmingCharacters(in: .decimalDigits)
                var weight = references.contains(name) || references.contains(leaf) ? 80 : 0
                if references.contains(family + ".*")
                    || references.contains((name as NSString).deletingLastPathComponent + "/*")
                {
                    weight += 50
                }
                if ["hero", "logo", "background", "scene", "portrait"].contains(where: stem.contains) { weight += 12 }
                if domain.contains(where: { stem.contains($0) }) { weight += 24 }
                if ["setting", "onboarding", "nav_", "banner", "insight", "placeholder", "splash"].contains(
                    where: name.contains)
                {
                    weight -= 25
                }
                if stem.hasPrefix("icon") || stem.hasPrefix("app_icon") || stem.hasPrefix("ic_launcher")
                    || name.contains(".appiconset/")
                {
                    weight += stem.contains("1024") ? 11 : -60
                }
                candidates.append((path, weight))
            }
            candidates.sort { $0.1 == $1.1 ? $0.0.localizedStandardCompare($1.0) == .orderedAscending : $0.1 > $1.1 }
            var resourceNames = Set<String>()
            for (path, _) in candidates.prefix(512) {
                guard !Task.isCancelled else { return }
                let url = base.appending(path: path)
                let ext = url.pathExtension.lowercased()
                let image = Self.image.contains(ext)
                let audio = Self.audio.contains(ext)
                guard image ? scan.images.count < 96 : audio ? scan.sounds.count < 48 : scan.fonts.count < 12,
                    root.read(path, limit: 60_000_000, checkOnly: true) != nil
                else { continue }
                if image {
                    let name = url.lastPathComponent.lowercased()
                    let variant =
                        name.hasPrefix("icon-") || name.hasPrefix("app_icon") || name.hasPrefix("ic_launcher")
                        || path.lowercased().contains(".appiconset/")
                    if variant && !resourceNames.insert("app-icon").inserted { continue }
                    if path.contains("/res/drawable") && !resourceNames.insert("drawable/" + name).inserted { continue }
                    scan.images.append(url)
                } else if audio {
                    scan.sounds.append(url)
                } else {
                    scan.fonts.append(url)
                }
            }
        }
    }
}

extension InteractionScan.Reader {
    private struct Cue {
        let action: String
        let subject: String?
        let score: Int
    }

    // Controls, recognizers and effect methods. Match identifiers, not substrings in prose.
    private static let cues: [String: Cue] = {
        var map: [String: Cue] = [:]
        func add(_ action: String, _ subject: String?, _ score: Int, _ identifiers: String) {
            for word in identifiers.split(separator: " ") {
                map[String(word)] = Cue(action: action, subject: subject, score: score)
            }
        }
        add(
            "tap", nil, 22,
            "ontap ontapgesture ontapup onclick setonclicklistener onclicklistener onpress onpressed ontouch touchupinside addtarget ontouchstart onpointerdown ontouchdown onpointerup click"
        )
        add(
            "longPress", nil, 56,
            "onlongpress onlongpressgesture longpressgesture longpressgesturerecognizer uilongpressgesturerecognizer onlongclick setonlongclicklistener onlongpressstart onlongpressend"
        )
        add(
            "drag", nil, 48,
            "draggesture draggable uipangesturerecognizer ondrag ondragstart ondragend ondragupdate ondragmove onpanstart onpanupdate onpandown onpanend onmousemove onpointermove detectdraggestures onverticaldragupdate onhorizontaldragupdate"
        )
        add("drag", nil, 31, "slider rangeslider seekbar uislider onchangeprogress onprogresschanged")
        add(
            "swipe", nil, 43,
            "onswipe swipegesture uiswipegesturerecognizer swipeactions swipedismiss swipetodismiss horizontalpager dismissible onpagechanged"
        )
        add(
            "pinch", nil, 49,
            "magnifygesture magnificationgesture uipinchgesturerecognizer onscaleupdate onpinch onzoom")
        add("shake", nil, 58, "shake onshake handleshake motionended motionshake onmotionshake")
        add("drop", nil, 43, "ondrop droptarget dropreceiver dropdestination dropdelegate onacceptwithdetails")
        add("scroll", nil, 24, "onscroll onscrollnotification onscrollchanged scrollviewdidscroll scrolltoindex")
        add(
            "input", "text", 33,
            "textfield texteditor textformfield textinput textviewdelegate inputfield textinputedittext edittext basictextfield textarea oninput onsubmit onsubmitted onchangetext ontextchanged textdidchange"
        )
        add(
            "search", nil, 43,
            "searchbar searchable searchview onsearch searchfield searchcontroller submitsearch onquerytextchange performsearch"
        )
        add(
            "select", nil, 35,
            "onselected onselect didselectitem onselectionchanged onitemselected selectitem onvaluechange picker")
        add(
            "toggle", nil, 30,
            "switch toggle uiswitch togglebutton onswitch ontoggle oncheckedchanged oncheckchange checkbox checkedchange"
        )
        add("adjust", nil, 42, "onvaluechanged onseekchanged stepper slidervaluechanged")
        add(
            "record", "water", 74,
            "addintake addwater logwater logdrink logintake recordwater savedrink recorddrink drinkwater addhydration")
        add("fill", "water", 49, "waterlevel fillwater fillbottle waterfill")
        add(
            "record", "audio", 67,
            "audiorecorder avaudiorecorder startrecording startrecorder recordaudio mediarecorder stoprecording")
        add(
            "play", nil, 49,
            "playaudio playsound playvideo playtrack playmusic onplay startplayback playpause toggleplayback")
        add("pause", nil, 38, "pauseaudio pausevideo onpause pauseplayback pauseplayer")
        add(
            "draw", "canvas", 56,
            "startstroke addstroke drawstroke finishstroke drawlinefrom ondrawstart drawpoint pencilinteraction pkcanvasview brushstroke"
        )
        add(
            "timer", "timer", 63,
            "starttimer startcountdown countdowncontroller countdowntimer begintimer resumetimer pausetimer startfocus startfocussession startpomodoro"
        )
        add(
            "complete", "task", 63,
            "completetask finishtask markcomplete markcompleted toggletask toggledone togglecompleted toggletodo checktask"
        )
        add("complete", "habit", 64, "checkin dailycheckin loghabit completehabit markhabit togglehabit")
        add("burn", "paper", 74, "burnpaper burnnote burntask paperfire ignitepaper burncard")
        add("layout", "card", 74, "startlayout generatelayout relayoutcard layoutcard arrangeblocks composelayout")
        add("edit", "sticker", 55, "addsticker updatesticker stickeredit rotatesticker scalesticker movesticker")
        add("edit", "text", 46, "edittextblock updateblocktext setfontfamily settextstyle inserttext")
        add(
            "capture", "photo", 66,
            "takepicture takephoto capturephoto captureimage cameracontroller"
        )
        add("select", "photo", 65, "photopicker photospicker pickimage imagepicker pickphoto openphotopicker")
        add("select", "apps", 67, "pickguardedapps familyactivitypicker selectapps chooseapps openappselector")
        add("timer", "limit", 68, "begindelayedsession setapplimit setusagelimit setdurationlimit starttimedsession")
        add("crop", "photo", 64, "cropimage cropview imagecropper cropcontroller cropviewcontroller cropclipper")
        add("filter", "photo", 60, "applyfilter setimagefilter applypreset applylut applyimagefilter")
        add("share", "card", 40, "sharecard")
        add("share", nil, 40, "share sharefile shareimage sharelink sharesheet uiactivityviewcontroller")
        add("export", "image", 54, "exportimage exportasimage saveimagebytes saveimage")
        add("export", "photo", 54, "exportphoto savephoto savetoalbum")
        add("export", "postcard", 54, "exportpostcard")
        add("export", "card", 54, "exportcard")
        add("export", "video", 54, "exportvideo")
        add("export", "document", 54, "exportdocument exportpdf exportfile")
        add("save", nil, 34, "savefile savenote savedocument savecard savechanges onsave saveitem")
        add("generate", nil, 50, "generateimage generatetext generatestory generatereport generatecard generatevideo")
        return map
    }()

    private static let subjects: [String: String] = {
        var names: [String: String] = [:]
        for group in [
            "water hydration hydrate intake drink drinks bottle beverages",
            "jar jars", "paper corner sticky", "sticker stickers", "card cards scheme schemes", "postcard postcards",
            "pet pets mascot species sprite companion friend character avatar",
            "timer countdown pomodoro stopwatch focus", "task tasks todo todos checklist",
            "note notes memo", "habit habits checkin", "calendar date dates day month", "chart stats graph statistics",
            "keyboard keys", "canvas sketch drawing brush strokes ink pen", "photo photos camera gallery album",
            "image images picture pictures", "video movie clip footage",
            "audio sound music song recorder playback player",
            "map mapview mapkit mapmarker mapcontroller latlng", "document pdf file folder",
            "game puzzle board ball score", "layout template",
            "journal diary", "message chat messages", "text caption title", "list items", "progress",
        ] {
            let entries = group.split(separator: " ").map(String.init)
            for word in entries { names[word] = entries[0] }
        }
        return names
    }()

    private static let camel = try! NSRegularExpression(pattern: #"([a-z])([A-Z])"#)
    private static func subject(_ text: String) -> String? {
        let spaced = camel.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1 $2")
        let normalized = spaced.replacingOccurrences(of: ".map(", with: "(")
            .replacingOccurrences(of: ".map {", with: "{")
        let words = normalized.lowercased().split { !$0.isLetter }
        for word in words { if let subject = subjects[String(word)] { return subject } }
        return nil
    }

    private static let skipped = try! NSRegularExpression(
        pattern:
            #"(?s:/\*.*?(?:\*/|\z))|//[^\r\n]*|(?s:\"\"\".*?\"\"\"|\x27\x27\x27.*?\x27\x27\x27)|\"(?:[^\"\\\r\n]|\\.)*\"|'(?:[^'\\\r\n]|\\.)*'|`(?:[^`\\]|\\.)*`"#
    )
    private static let appTitle = try! NSRegularExpression(
        pattern:
            #"(?im)^(?:\s*(?:(?:static|final|const|let|var|get|String|val)\s+)*[\"']?(?:app_?title|app_?name|CFBundleDisplayName)[\"']?\s*(?:=>|=|:)\s*(?:tr\(\s*[\"'][^\"'\n]{1,48}[\"']\s*,\s*)?[\"']|\s*<string\s+name=[\"']app_name[\"']>)([A-Za-z][A-Za-z& +.0-9-]{0,38})[\"'<]"#
    )
    private static let metricOptions = try! NSRegularExpression(
        pattern: #"\[\s*(?:\d{2,4}\s*,\s*){1,9}\d{2,4}\s*,?\s*\]"#)
    private static let holdTime = try! NSRegularExpression(
        pattern: #"(?i)millisecond[s]?\s*[:=(]\s*([1-9][0-9]{2,3})\b"#)

    /// Erase comments and quoted text without changing source line numbers. Asset references are
    /// used only as votes for files already enumerated inside the project, never as paths to open.
    private mutating func code(_ text: String, readName: Bool) -> String {
        let input = text as NSString
        var clean = ""
        var declarations = ""
        var offset = 0
        for match in Self.skipped.matches(in: text, range: NSRange(location: 0, length: input.length)) {
            let chunk = input.substring(with: NSRange(location: offset, length: match.range.location - offset))
            clean += chunk
            let token = input.substring(with: match.range)
            if readName {
                let literal = token.first != "/" && !token.contains("\n") && token.utf8.count < 120
                declarations += chunk + (literal ? token : "\n")
            }
            if token.first != "/", token.utf8.count < 240, token.contains(".") {
                let ref = String(token.dropFirst().dropLast()).lowercased()
                let ext = (ref as NSString).pathExtension
                if Self.image.contains(ext) || Self.audio.contains(ext) || Self.font.contains(ext) {
                    if let variable = ref.firstIndex(where: { "$%{\\".contains($0) }) {
                        let prefix = String(ref[..<variable])
                        if prefix.hasSuffix("/") {
                            references.insert(prefix + "*")
                        } else {
                            references.insert((prefix as NSString).lastPathComponent + ".*")
                        }
                    } else {
                        references.insert(ref)
                    }
                }
            }
            clean += " " + String(token.filter { $0 == "\n" })
            offset = NSMaxRange(match.range)
        }
        let tail = input.substring(from: offset)
        if readName {
            declarations += tail
            if let title = Self.appTitle.firstMatch(
                in: declarations, range: NSRange(declarations.startIndex..., in: declarations))
            {
                let name = (declarations as NSString).substring(with: title.range(at: 1))
                if name.range(
                    of: #"(?i)\d{6}|credential|secret|password|token|private|api.?key|^example$"#,
                    options: .regularExpression) == nil
                {
                    scan.englishName = name
                }
            }
        }
        return clean + tail
    }

    private mutating func analyze(_ text: String, file: String, priority: Int) {
        let fileLower = file.lowercased()
        let localized = fileLower.contains("localiz") || fileLower.contains("app") || fileLower.contains("strings")
        let source = code(
            text.replacingOccurrences(of: "\r\n", with: "\n"), readName: scan.englishName.isEmpty && localized)
        guard !fileLower.contains("localiz"), !fileLower.contains("l10n/"), !fileLower.hasSuffix(".xml") else { return }
        let raw = source.components(separatedBy: "\n")
        let lower = source.lowercased()
        let stem = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        let topic = Self.subject(stem) ?? Self.subject(file)
        let paper = lower.contains("paper") || topic == "paper"
        let layout =
            lower.contains("layout")
            && (lower.contains("scheme") || lower.contains("template") || lower.contains("startlayout"))
        let pet = lower.contains("character") || lower.contains("pet(") || topic == "pet"
        let progress = lower.contains("progress") || lower.contains("level")
        let water = topic == "water" || lower.contains("addintake") || lower.contains("drinktype")
        if scan.amounts.isEmpty, water, lower.contains("ml"),
            let match = Self.metricOptions.firstMatch(in: source, range: NSRange(source.startIndex..., in: source))
        {
            let values = (source as NSString).substring(with: match.range).split(whereSeparator: { !$0.isNumber })
                .compactMap { Int($0) }
            if values.count >= 2 && values.allSatisfy({ (30...3000).contains($0) })
                && values == Array(Set(values)).sorted()
            {
                scan.amounts = values
            }
        }

        // First prefer an explicit object from the invoked method, then a component's
        // name and finally a nearby callback. Keep the strongest site for each pair.
        for (index, line) in raw.enumerated() {
            guard !Task.isCancelled else { return }
            if line.utf8.count > 1800 { continue }
            let terms = line.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            guard !terms.isEmpty, terms.first != "import", terms.first != "package" else { continue }
            for token in terms {
                let cue: Cue
                switch token {
                case "clippath", "mask", "clipshape", "masklayer":
                    guard pet && progress,
                        lower.contains("colorfilter") || lower.contains("tint") || lower.contains("filllevel")
                    else { continue }
                    cue = Cue(action: "fill", subject: "pet", score: 78)
                case "shuffle" where layout: cue = Cue(action: "shuffle", subject: "card", score: 68)
                case "burn", "ignite", "onburn":
                    guard paper else { continue }
                    cue = Cue(action: "burn", subject: "paper", score: 64)
                case "fallpainter", "burnfall", "paperfall", "drop", "fall":
                    guard paper else { continue }
                    if token == "drop" || token == "fall" {
                        guard line.lowercased().contains(String(token) + "(") else { continue }
                    } else if !line.contains("(") && !line.contains(":") {
                        continue
                    }
                    cue = Cue(action: "drop", subject: "paper", score: 60)
                case "press" where terms.contains("timer"):
                    cue = Cue(action: "longPress", subject: paper ? "paper" : topic, score: 59)
                default:
                    guard let known = Self.cues[String(token)] else { continue }
                    cue = known
                }
                let direct = cue.subject ?? Self.subject(line)
                var subject = direct ?? topic ?? "control"
                if cue.action == "drag" && (lower.contains("maxminutes") || lower.contains("maxduration")) {
                    subject = "duration"
                }
                if cue.action == "shake" && layout && lower.contains("shuffle") { subject = "layout" }
                if cue.action == "longPress" {
                    if paper { subject = "paper" }
                    let context = raw[index..<min(raw.count, index + 3)].joined(separator: " ")
                    if let time = Self.holdTime.firstMatch(
                        in: context, range: NSRange(context.startIndex..., in: context))
                    {
                        scan.holdMilliseconds = Int((context as NSString).substring(with: time.range(at: 1)))
                    }
                }
                if cue.action == "tap", direct == nil, topic == nil, index + 1 < raw.count,
                    line.contains("=>") || line.contains("{")
                {
                    subject = Self.subject(raw[index + 1]) ?? subject
                }
                if cue.action == "play" && paper { continue }
                if cue.action == "tap"
                    && (line.contains("_remove") || line.contains("delete") || line.contains("Delete"))
                {
                    continue
                }
                if cue.action == "drag" && (line.contains("DismissBehavior") || line.contains("onDrag,")) { continue }
                if cue.action == "filter" && token == "applypreset" && !lower.contains("image")
                    && !lower.contains("photo")
                {
                    continue
                }
                if cue.action == "drag" && token == "onprogresschanged" && !lower.contains("seekbar") { continue }
                if cue.action == "toggle" && token == "switch" && !line.contains("Switch(") { continue }
                if cue.action == "input" && topic == "water" && line.contains("TextFormField") { subject = "water" }
                let key = cue.action + ":" + subject
                let directBoost = direct != nil ? 10 : subject == "control" ? -16 : 0
                let focused =
                    direct != nil && cue.action == "tap" && ["water", "pet", "jar", "task"].contains(subject) ? 24 : 0
                let call = line.contains("(") || line.contains(":") || line.contains("=") ? 6 : -8
                let effect = cue.action == "drag" && token.contains("dragupdate") ? 23 : 0
                let weight = cue.score + priority + directBoost + call + focused + effect
                occurrences[key, default: 0] += 1
                if weight > (evidence[key]?.weight ?? 0) {
                    evidence[key] = .init(
                        action: cue.action, subject: subject, file: file, line: index + 1, weight: weight)
                }
            }
        }
    }
}
