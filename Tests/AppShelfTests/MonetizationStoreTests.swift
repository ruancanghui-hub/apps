import XCTest

@testable import AppShelf

@MainActor
final class MonetizationStoreTests: XCTestCase {
    private func setupProject() throws -> (URL, Product, MonetizationProject, MonetizationTarget) {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: UUID().uuidString)
        let root = base.appending(path: "Demo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        try Data("platforms: [.macOS(.v14)], targets: [.executableTarget(name: \"Demo\")]".utf8)
            .write(to: root.appending(path: "Package.swift"))
        let bid = "local.appshelf.demo"
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bid], format: .xml, options: 0)
            .write(to: root.appending(path: "Info.plist"))
        let product = Product(name: "Demo", platform: "macOS", bundleID: bid, workspaces: [Workspace(path: root.path)])
        let project = try MonetizationProject.inspect(product)
        return (base, product, project, try XCTUnwrap(MonetizationTarget(product: product, project: project)))
    }

    func testStartWithSavedConfigAndRestoreReportOnlyForThatCheckout() async throws {
        let (base, product, project, target) = try setupProject()
        let result = MonetizationRunner.Report(
            changedFiles: ["Sources/View.swift"], summary: "恢复购买",
            tests: ["swift test"], pending: ["核对商品"], testsPassed: true)
        let model = MonetizationStore(folder: base) { root, prompt, status in
            XCTAssertEqual(root, project.root)
            XCTAssertTrue(prompt.contains("demo.lifetime"))
            XCTAssertFalse(prompt.contains("demo.monthly"))
            XCTAssertTrue(prompt.contains("永久主题"))
            await status("运行测试")
            return result
        }
        let config = MonetizationConfig(
            subscriptionID: "demo.monthly", purchaseID: "demo.lifetime",
            purchaseBenefit: "永久主题")
        try model.configure(config, for: target)
        let task = try model.start(.purchase, product: product, project: project)
        XCTAssertTrue(model.running(product.id))
        XCTAssertThrowsError(try model.start(.subscription, product: product, project: project))
        XCTAssertThrowsError(try model.configure(.init(), for: target))
        var another = product
        another.id = UUID()
        XCTAssertThrowsError(try model.start(.purchase, product: another, project: project))
        await task.value
        let copy = MonetizationStore(folder: base)
        XCTAssertNil(copy.storageError)
        XCTAssertEqual(copy.job(target, .purchase)?.state, .applied)
        XCTAssertEqual(copy.job(target, .purchase)?.report, result)
        XCTAssertNil(copy.job(target, .subscription))
        XCTAssertEqual(copy.config(target), config)
        another.workspaces[0].id = UUID()
        XCTAssertEqual(copy.config(try XCTUnwrap(MonetizationTarget(product: another, project: project))), .init())
        another.id = product.id
        XCTAssertEqual(copy.config(try XCTUnwrap(MonetizationTarget(product: another, project: project))), .init())
    }

    func testCancelAndInterruptedJobsNeverClaimSuccess() async throws {
        let (base, product, project, target) = try setupProject()
        let model = MonetizationStore(folder: base) { _, _, _ in
            try await Task.sleep(for: .seconds(10))
            throw MonetizationRunner.Failure.invalid
        }
        let task = try model.start(.subscription, product: product, project: project)
        let reopened = MonetizationStore(folder: base)
        XCTAssertEqual(reopened.job(target, .subscription)?.state, .interrupted)
        XCTAssertFalse(reopened.running(product.id))
        model.stop(target)
        await task.value
        XCTAssertFalse(model.isBusy(target))
        XCTAssertEqual(model.job(target, .subscription)?.state, .stopped)
        XCTAssertNil(model.job(target, .subscription)?.report)
    }

    func testRejectWrongTargetSensitiveInputAndCorruptFile() async throws {
        let (base, product, project, target) = try setupProject()
        let model = MonetizationStore(folder: base) { _, _, _ in
            XCTFail("Invalid data must never reach the runner")
            throw MonetizationRunner.Failure.invalid
        }
        XCTAssertThrowsError(try model.start(.ads, product: product, project: project))
        XCTAssertThrowsError(try model.configure(.init(adUnitID: "bad"), for: target))
        XCTAssertThrowsError(try model.configure(.init(purchaseBenefit: "password=invalid-example"), for: target))
        XCTAssertThrowsError(try model.configure(.init(subscriptionID: "a", purchaseID: "a"), for: target))
        try model.configure(.init(subscriptionID: "a"), for: target)
        let file = base.appending(path: "Monetization/Projects.json")
        let broken = Data("invalid".utf8)
        try broken.write(to: file)
        XCTAssertThrowsError(try model.start(.subscription, product: product, project: project))
        let reloaded = MonetizationStore(folder: base)
        XCTAssertNotNil(reloaded.storageError)
        XCTAssertThrowsError(try reloaded.configure(.init(), for: target))
        XCTAssertEqual(try Data(contentsOf: file), broken)
    }

    func testNoVerifiedTestsOrRunnerErrorCannotAppearAsIntegration() async throws {
        let (base, product, project, target) = try setupProject()
        let model = MonetizationStore(folder: base) { _, _, _ in
            .init(
                changedFiles: ["Sources/UI.swift"], summary: "需要补测", tests: [], pending: ["检查"],
                testsPassed: false, patchPath: "pending.patch")
        }
        await (try model.start(.purchase, product: product, project: project)).value
        XCTAssertEqual(model.job(target, .purchase)?.state, .unverified)
        let retry = MonetizationStore(folder: base) { _, _, _ in throw MonetizationRunner.Failure.conflict }
        await (try retry.start(.subscription, product: product, project: project)).value
        XCTAssertEqual(retry.job(target, .subscription)?.state, .failed)
        XCTAssertEqual(retry.job(target, .purchase)?.report?.patchPath, "pending.patch")
        XCTAssertFalse(retry.isBusy(target))
    }

    func testRejectSwitchedProjectBeforeLaunch() async throws {
        let (base, product, project, target) = try setupProject()
        let model = MonetizationStore(folder: base) { _, _, _ in
            XCTFail("Should stop before calling Codex")
            throw MonetizationRunner.Failure.invalid
        }
        let task = try model.start(.purchase, product: product, project: project)
        try FileManager.default.removeItem(at: project.root.appending(path: "Info.plist"))
        await task.value
        XCTAssertEqual(model.job(target, .purchase)?.state, .failed)
    }
}
