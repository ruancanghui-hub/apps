import Foundation
import XCTest

@testable import AppShelf

final class ProjectHintsTests: XCTestCase {
    private func temporaryProject(files: [String] = [], directories: [String] = []) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("测试 " + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for name in directories {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for name in files {
            try Data("example".utf8).write(to: root.appendingPathComponent(name))
        }
        return root
    }

    func testNestedFlutterUsesTargetRelativeDocumentsAndProjectChecks() async throws {
        let root = try temporaryProject(
            files: ["AGENTS.md", "Package.swift", "README.md", "项目 A/pubspec.yaml", "项目 A/README.md"],
            directories: ["Tests", "项目 A/ios", "项目 A/test"])
        let hints = await ProjectHints.inspect(projectPath: root.path + "/项目 A", targetPath: root.path)
        XCTAssertEqual(hints.stack, "Flutter")
        XCTAssertEqual(hints.documents, ["AGENTS.md", "README.md", "项目 A/README.md"])
        XCTAssertEqual(hints.checks, ["flutter analyze", "flutter test"])
    }

    func testSwiftProjectDoesNotDuplicateDocumentsOrAssumeTests() async throws {
        let root = try temporaryProject(files: ["Package.swift", "README.md", "secret.md"])
        let initial = await ProjectHints.inspect(projectPath: root.path, targetPath: root.path)
        XCTAssertEqual(initial, ProjectHints(stack: "SwiftPM", documents: ["README.md"], checks: ["swift build"]))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Tests"), withIntermediateDirectories: false)
        let updated = await ProjectHints.inspect(projectPath: root.path, targetPath: root.path)
        XCTAssertEqual(updated.checks, ["swift test"])
    }

    func testXcodePackageIsTopLevelDirectoryAndDoesNotInventScheme() async throws {
        let root = try temporaryProject(files: ["Alias.xcodeproj"], directories: ["child/A.xcworkspace"])
        let none = await ProjectHints.inspect(projectPath: root.path, targetPath: root.path)
        XCTAssertEqual(none, ProjectHints())
        for package in ["应用.xcodeproj", "应用.xcworkspace"] {
            let url = root.appendingPathComponent(package)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            let hints = await ProjectHints.inspect(projectPath: root.path, targetPath: root.path)
            XCTAssertEqual(hints, ProjectHints(stack: "Xcode"))
            try FileManager.default.removeItem(at: url)
        }
    }

    func testUncertainPubspecOrJavaScriptDoesNotGuessScripts() async throws {
        for file in ["pubspec.yaml", "package.json"] {
            let root = try temporaryProject(files: [file], directories: ["test"])
            let hints = await ProjectHints.inspect(projectPath: root.path, targetPath: root.path)
            XCTAssertFalse(hints.stack.isEmpty)
            XCTAssertTrue(hints.checks.isEmpty)
        }
    }

    func testRejectsLinksForMarkersDocumentsAndAncestorDirectories() async throws {
        let root = try temporaryProject()
        let other = try temporaryProject(files: ["Package.swift", "AGENTS.md", "app/README.md"], directories: ["app"])
        for name in ["Package.swift", "AGENTS.md"] {
            try FileManager.default.createSymbolicLink(
                at: root.appendingPathComponent(name), withDestinationURL: other.appendingPathComponent(name))
        }
        for name in ["linked", "A.xcodeproj"] {
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(name), withDestinationURL: other)
        }
        for path in [root.path, root.path + "/linked", root.path + "/linked/app"] {
            let hints = await ProjectHints.inspect(projectPath: path, targetPath: root.path)
            XCTAssertEqual(hints, ProjectHints())
        }
        let targetLink = await ProjectHints.inspect(
            projectPath: root.path + "/linked/app", targetPath: root.path + "/linked")
        XCTAssertEqual(targetLink, ProjectHints())
    }

    func testDoesNotInspectParentOrSiblingOrMalformedPaths() async throws {
        let root = try temporaryProject(files: ["AGENTS.md", "App2/README.md"], directories: ["App", "App2"])
        let app = root.path + "/App"
        for path in [root.path, app + "2", app + "/../App2", app + "\0bad", "relative"] {
            let hints = await ProjectHints.inspect(projectPath: path, targetPath: app)
            XCTAssertEqual(hints, ProjectHints())
        }
        let invalid = await ProjectHints.inspect(projectPath: root.path, targetPath: "/")
        XCTAssertEqual(invalid, ProjectHints())
    }
}
