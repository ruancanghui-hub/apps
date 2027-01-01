import Darwin
import Foundation

extension StorePagesPlan {
    // A Pages hostname and repository alone do not identify an application.
    // Validate the complete set before even fetching the first URL.
    fileprivate var hasValidSharedLinks: Bool {
        guard isShared else { return true }
        guard let sharedFolder, site == repositorySite + sharedFolder + "/" else { return false }
        return agreements.count == 6 && Set(agreements.map(\.url)).count == 6
            && agreements.allSatisfy { StorePages.isOwnPage($0, bundleID: bundleID) }
    }
}

extension StorePages {
    static func publish(_ plan: StorePagesPlan, confirmed: Bool) async throws -> StorePagesPlan {
        guard confirmed else { throw PromoFailure("请先确认公开发布协议。") }
        if plan.reusesExisting { return try await verify(plan) }
        guard plan.isShared else { throw PromoFailure("旧站只验证原网址，不重新发布。") }
        // Publish the reviewed files once. A new Pages build may initially serve
        // a 404 or the previous version. Poll only the public URLs after writing.
        try await StorePagesPublisher().deploy(plan, confirmed: confirmed)
        for delay in [0, 4, 8, 12, 18, 24] {
            if delay != 0 { try await Task.sleep(for: .seconds(delay)) }
            do { return try await StorePages.verify(plan) } catch {
                try Task.checkCancellation()
                if delay == 24 { throw PromoFailure("已推送至 GitHub，公开页面仍待验证。\(error.localizedDescription)") }
            }
        }
        throw PromoFailure("GitHub Pages 尚未就绪。")
    }

    static func verify(_ plan: StorePagesPlan) async throws -> StorePagesPlan {
        guard plan.repoURL != nil, plan.issues.isEmpty, plan.hasValidSharedLinks, let site = URL(string: plan.site),
            let host = site.host, host == plan.owner.lowercased() + ".github.io"
        else { throw PromoFailure(plan.issues.first ?? "请核对 GitHub Pages 网址。") }
        do {
            try await PublicPage.resolve(site)
        } catch PublicPage.Blocked.unsafeAddress {
            // Some macOS tunnel clients synthesize 198.18/15 answers. Permit only
            // this specific proxy range for our fixed GitHub Pages host. Never
            // connect to the IP directly or override system TLS trust.
            guard await isProxyDNS(host) else { throw PromoFailure("GitHub Pages 域名解析到非公网地址，已停止验证。") }
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        return try await verify(
            plan,
            fetch: { url in
                let (stream, response) = try await session.bytes(from: url, delegate: PromoDirectRequests())
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
                    http.mimeType == "text/html", http.expectedContentLength <= 2_000_000
                else { throw PromoFailure("页面未公开或发生跳转。") }
                var data = Data()
                for try await byte in stream {
                    guard data.count < 2_000_000 else { throw PromoFailure("页面过大，请手动检查。") }
                    data.append(byte)
                }
                return data
            })
    }

    private static func isProxyDNS(_ host: String) async -> Bool {
        await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_socktype = SOCK_STREAM
            var first: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &first) == 0, let head = first else { return false }
            defer { freeaddrinfo(head) }
            var current = first
            while let entry = current?.pointee {
                guard entry.ai_family == AF_INET, let pointer = entry.ai_addr else { return false }
                let address = pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
                guard address & 0xfffe_0000 == 0xc612_0000 else { return false }
                current = entry.ai_next
            }
            return true
        }.value
    }

    static func verify(_ plan: StorePagesPlan, fetch: @Sendable (URL) async throws -> Data) async throws
        -> StorePagesPlan
    {
        guard plan.repoURL != nil, plan.issues.isEmpty, plan.agreements.count == 6, plan.hasValidSharedLinks else {
            throw PromoFailure(plan.issues.first ?? "请核对双语协议和技术支持网址。")
        }
        var seen = [URL: Data]()
        var result = plan
        for row in plan.agreements {
            guard let url = PublicPage.url(row.url), url.host?.lowercased() == plan.owner.lowercased() + ".github.io",
                url.port == nil, url.query == nil, !url.pathComponents.contains(".."),
                url.pathComponents.dropFirst().first?.lowercased() == plan.repository.lowercased()
            else {
                throw PromoFailure("请核对 \(row.language) \(row.kind) 的 GitHub Pages 网址。")
            }
            try Task.checkCancellation()
            do {
                if seen[url] == nil { seen[url] = try await fetch(url) }
                guard let bytes = seen[url], let text = String(data: bytes, encoding: .utf8),
                    text.range(
                        of: #"<(?:html|body|article|main|section|h1|p)\b"#,
                        options: [.regularExpression, .caseInsensitive]) != nil,
                    plan.reusesExisting || plan.digests[row.sourceFile] == hash(bytes)
                else { throw PromoFailure("页面与本次协议不符。") }
            } catch let error as URLError {
                try Task.checkCancellation()
                throw PromoFailure("\(row.language) \(row.kind) 连接失败（\(error.code.rawValue)）。请检查网络后重试。")
            } catch {
                try Task.checkCancellation()
                throw PromoFailure("\(row.language) \(row.kind) 还未核验通过。请检查公开网址，或等 Pages 构建完成后点「验证」。")
            }
        }
        result.verified = true
        return result
    }
}

/// Write into one app directory of the configured repository or an existing dedicated site.
/// The approval covers precisely seven local HTML files, never a user checkout.
struct StorePagesPublisher {
    typealias JSON = [String: Any]
    typealias API = (_ method: String, _ endpoint: String, _ body: JSON?) async throws -> JSON?
    var api: API = { try await StorePagesCLI.request($0, $1, $2) }

    private func call(_ method: String, _ endpoint: String, _ body: JSON? = nil) async throws -> JSON {
        try Task.checkCancellation()
        guard let response = try await api(method, endpoint, body) else {
            throw PromoFailure("无法访问协议仓库，请核对仓库名称、权限及 GitHub 登录状态。")
        }
        return response
    }

    private func materials(_ plan: StorePagesPlan) throws -> [String: String] {
        guard plan.repoURL != nil, !plan.bundleID.isEmpty, plan.directory.isFileURL,
            Set(plan.digests.keys) == Set(StorePages.pageFiles), plan.agreements.count == 6,
            Set(plan.agreements.map(\.sourceFile)) == Set(StorePages.pageFiles.dropFirst()),
            plan.agreements.allSatisfy({ $0.url == plan.site + $0.sourceFile })
        else { throw PromoFailure("协议目录与上次生成的页面不符，请重新准备。") }
        let folder = plan.directory.standardizedFileURL
        guard folder.resolvingSymlinksInPath().path == folder.path else {
            throw PromoFailure("协议目录已变更，请重新准备。")
        }
        var result = [String: String]()
        for name in StorePages.pageFiles {
            let url = folder.appending(path: name)
            guard let props = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey]),
                props.isRegularFile == true, props.isSymbolicLink == false,
                let size = props.fileSize, size < 1_000_000,
                let bytes = try? Data(contentsOf: url),
                StorePages.hash(bytes) == plan.digests[name],
                let text = String(data: bytes, encoding: .utf8),
                !ToolInstallation.containsSensitiveText(text)
            else {
                throw PromoFailure("\(name) 已变化或包含疑似凭据。请重新生成并核对。")
            }
            result[name] = text
        }
        if !plan.isShared { result[".nojekyll"] = "" }
        return result
    }

    private func string(_ key: String, in json: JSON) throws -> String {
        guard let value = json[key] as? String, !value.isEmpty else {
            throw PromoFailure("GitHub 返回的资料不完整，已停止发布。")
        }
        return value
    }

    private func reference(_ key: String, in json: JSON) throws -> String {
        let value = try string(key, in: json)
        guard value.range(of: #"^[a-f0-9]{40,64}$"#, options: .regularExpression) != nil else {
            throw PromoFailure("GitHub 返回的版本标识无效。")
        }
        return value
    }

    private func assertPages(_ json: JSON, plan: StorePagesPlan, branch: String) throws {
        guard let source = json["source"] as? JSON, source["path"] as? String == "/docs",
            source["branch"] as? String == branch, json["build_type"] as? String == "legacy",
            (json["html_url"] as? String)?.lowercased() == plan.repositorySite.lowercased(),
            json["cname"] as? String == nil
        else {
            throw PromoFailure("Pages 已有其他域名、分支或部署方式，已保留原设置。")
        }
    }

    func deploy(_ plan: StorePagesPlan, confirmed: Bool) async throws {
        guard confirmed else { throw PromoFailure("请确认中英文协议内容及 GitHub 公开范围。") }
        guard plan.hasValidSharedLinks else { throw PromoFailure("协议网址与当前应用的目录不符，请重新生成。") }
        guard !plan.reusesExisting else { return }
        guard plan.issues.isEmpty else { throw PromoFailure(plan.issues[0]) }
        let files = try materials(plan)
        let owner = plan.owner.lowercased()
        let login = try await call("GET", "user")
        guard (login["login"] as? String)?.lowercased() == owner else {
            throw PromoFailure("请用 gh 登录所选 GitHub 账号后重试，未创建仓库。")
        }
        let name = plan.isShared ? StorePages.sharedRepository : plan.repository
        let endpoint = "repos/\(owner)/\(name)"
        let marker = "AppShelf legal pages · " + StorePages.hash(Data((plan.sharedFolder ?? plan.bundleID).utf8))
        var repo = try await api("GET", endpoint, nil)
        if repo == nil, !plan.isShared {
            repo = try await call(
                "POST", "user/repos",
                [
                    "name": name, "private": false, "auto_init": true, "description": marker,
                ])
        }
        guard let repo, (repo["full_name"] as? String)?.lowercased() == "\(owner)/\(name.lowercased())",
            repo["private"] as? Bool == false, repo["archived"] as? Bool != true,
            repo["fork"] as? Bool != true,
            let branch = repo["default_branch"] as? String,
            plan.isShared ? branch == "main" : repo["description"] as? String == marker,
            branch.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,99}$"#, options: .regularExpression) != nil
        else {
            if plan.isShared {
                throw PromoFailure("无法确认共享协议仓库或 main 分支，已停止发布。请核对仓库和访问权限。")
            }
            throw PromoFailure("仓库已存在且无法确认为本应用的专属协议仓库。已保留其内容和可见性，请另取新名称。")
        }

        let pages = try await api("GET", endpoint + "/pages", nil)
        if let pages { try assertPages(pages, plan: plan, branch: branch) }
        if plan.isShared, pages == nil {
            throw PromoFailure("请先启用共享仓库的 GitHub Pages，选择 main 分支的 /docs。")
        }
        let directory = plan.sharedFolder.map { "docs/" + $0 } ?? "docs"
        var snapshot = try await readTree(endpoint, branch: branch)
        // GitHub refuses a non-fast-forward update. Retry once over an unrelated
        // app's commit, but never replay over a change to this app's directory.
        for attempt in 0...1 {
            let folderID: String?
            if plan.isShared {
                folderID = try await checkShared(snapshot, endpoint: endpoint, directory: directory, marker: marker)
            } else {
                try checkDedicated(snapshot, files: files, hasPages: pages != nil, marker: marker)
                folderID = nil
            }
            guard
                let next = try await commit(
                    files, to: directory, endpoint: endpoint, snapshot: snapshot, marker: marker)
            else { break }
            do {
                _ = try await call("PATCH", endpoint + "/git/refs/heads/" + branch, ["sha": next, "force": false])
                break
            } catch {
                try Task.checkCancellation()
                guard attempt == 0, plan.isShared else { throw error }
                let fresh = try await readTree(endpoint, branch: branch)
                if fresh.head == next { break }
                guard fresh.head != snapshot.head else { throw error }
                guard fresh.entries.first(where: { $0["path"] as? String == directory })?["sha"] as? String == folderID
                else { throw PromoFailure("本应用目录在发布期间有更新，已停止覆盖。请重新核对后再发布。") }
                snapshot = fresh
            }
        }
        if pages == nil {
            let result = try await call(
                "POST", endpoint + "/pages",
                [
                    "source": ["branch": branch, "path": "/docs"], "build_type": "legacy",
                ])
            try assertPages(result, plan: plan, branch: branch)
        }
    }

    private struct Snapshot {
        let head: String
        let treeID: String
        let entries: [JSON]
        let message: String
        let initial: Bool
    }

    private func readTree(_ endpoint: String, branch: String) async throws -> Snapshot {
        let latest = try await call("GET", endpoint + "/commits/" + branch)
        let head = try reference("sha", in: latest)
        guard let commit = latest["commit"] as? JSON, let tree = commit["tree"] as? JSON else {
            throw PromoFailure("无法确认远程提交，请重试。")
        }
        let treeID = try reference("sha", in: tree)
        let base = try await call("GET", endpoint + "/git/trees/" + treeID + "?recursive=1")
        guard base["truncated"] as? Bool == false, let entries = base["tree"] as? [JSON] else {
            throw PromoFailure("无法读到完整的远程目录，已停止发布。")
        }
        return Snapshot(
            head: head, treeID: treeID, entries: entries, message: commit["message"] as? String ?? "",
            initial: (latest["parents"] as? [JSON])?.isEmpty == true)
    }

    private func checkDedicated(_ snapshot: Snapshot, files: [String: String], hasPages: Bool, marker: String) throws {
        guard
            snapshot.entries.allSatisfy({ entry in
                guard let path = entry["path"] as? String else { return false }
                if path == "docs" { return entry["type"] as? String == "tree" && entry["mode"] as? String == "040000" }
                return entry["type"] as? String == "blob" && entry["mode"] as? String == "100644"
            })
        else { throw PromoFailure("远程目录包含非协议文件，已停止写入。") }
        let paths = Set(snapshot.entries.compactMap { $0["path"] as? String })
        let expected = Set(files.keys.map { "docs/" + $0 }).union(["README.md", "docs"])
        let initial = paths == ["README.md"] && !hasPages && snapshot.initial
        // GitHub's immutable commit binds this message to the exact tree. Any user edit,
        // including a hand-edited HTML file, changes the tree and stops automated updates.
        guard initial || (paths == expected && snapshot.message == marker + "\n\nTree " + snapshot.treeID) else {
            throw PromoFailure("仓库存在手动提交或其他文件，已停止发布，原页面保持不变。")
        }
    }

    private func checkShared(_ snapshot: Snapshot, endpoint: String, directory: String, marker: String) async throws
        -> String?
    {
        let conflict = PromoFailure("目录 \(directory) 含有手动修改或其它文件，已保留原页面。")
        var hasDocs = false
        var folderID: String?
        var placeholder = false
        var pages = Set<String>()
        for entry in snapshot.entries {
            let path = try string("path", in: entry)
            let lower = path.lowercased()
            if lower == "docs" || lower == directory {
                guard lower == path, entry["type"] as? String == "tree", entry["mode"] as? String == "040000" else {
                    throw conflict
                }
                if path == "docs" { hasDocs = true } else { folderID = try reference("sha", in: entry) }
            } else if lower.hasPrefix(directory + "/") {
                guard path.hasPrefix(directory + "/"), entry["type"] as? String == "blob",
                    entry["mode"] as? String == "100644"
                else { throw conflict }
                let name = String(path.dropFirst(directory.count + 1))
                if name == ".gitkeep" && entry["size"] as? Int == 0 {
                    placeholder = true
                } else {
                    pages.insert(name)
                }
            }
        }
        guard hasDocs else { throw PromoFailure("共享仓库缺少 docs 目录，已停止发布。") }
        if pages.isEmpty, placeholder == (folderID != nil) { return folderID }
        guard let folderID, pages == Set(StorePages.pageFiles) else { throw conflict }
        // The last commit affecting this directory can be older than the branch
        // tip. Pin history to the exact revision used for the candidate tree.
        let history = try await call("GET", endpoint + "/commits?sha=\(snapshot.head)&path=\(directory)&per_page=1")
        guard let item = (history["items"] as? [JSON])?.first, let commit = item["commit"] as? JSON,
            let tree = commit["tree"] as? JSON, let sha = try? reference("sha", in: tree),
            commit["message"] as? String == marker + "\n\nTree " + sha
        else { throw conflict }
        return folderID
    }

    private func commit(
        _ files: [String: String], to directory: String, endpoint: String, snapshot: Snapshot, marker: String
    )
        async throws -> String?
    {
        let changes = files.keys.sorted().map { path -> JSON in
            ["path": directory + "/" + path, "type": "blob", "mode": "100644", "content": files[path]!]
        }
        let created = try await call("POST", endpoint + "/git/trees", ["base_tree": snapshot.treeID, "tree": changes])
        let nextID = try reference("sha", in: created)
        if nextID != snapshot.treeID {
            let revision = try await call(
                "POST", endpoint + "/git/commits",
                [
                    "tree": nextID, "parents": [snapshot.head], "message": marker + "\n\nTree " + nextID,
                ])
            let next = try reference("sha", in: revision)
            return next
        }
        return nil
    }
}
