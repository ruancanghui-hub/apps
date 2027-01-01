import XCTest

@testable import AppShelf

final class ResumeMenuTests: XCTestCase {
    func testRecencyUsesLatestActivityInTheActiveWorkspaceThenFavorites() {
        let first = Date(timeIntervalSince1970: 10)
        let latest = first.addingTimeInterval(20)
        let base = Workspace(path: "/code/main")
        let inactive = Workspace(path: "/code/legacy", savedAt: latest.addingTimeInterval(10))
        let opened = Product(name: "Opened", lastOpened: latest, workspaces: [base])
        let saved = Product(name: "Saved", workspaces: [Workspace(path: "/test", savedAt: first)])
        let pinned = Product(name: "Pinned", favorite: true, workspaces: [base])
        let earlier = Product(name: "Earlier", workspaces: [inactive, base], selectedWorkspaceID: base.id)
        let apps = [earlier, pinned, opened, saved]
        XCTAssertEqual(ResumeMenuQuery.results(apps, text: "  "), [opened, saved, pinned, earlier])
    }

    func testSearchUsesCurrentWorkspaceAndPrioritizesExactMatches() {
        let space = Workspace(path: "/code/shelf", label: "首页重构", nextStep: "修复动画")
        let inactive = Workspace(path: "/legacy", label: "旧工程", nextStep: "移除过期配置")
        let app = Product(
            name: "应用架", aliases: "AppShelf", bundleID: "local.shelf.mac",
            workspaces: [inactive, space], selectedWorkspaceID: space.id)
        let other = Product(name: "应用架测试", lastOpened: .now, workspaces: [Workspace(path: "/other")])
        for key in ["应用架", " APPSHELF ", "shelf.mac", "首页", "code/shelf", "动画"] {
            XCTAssertEqual(ResumeMenuQuery.results([other, app], text: key).first, app, key)
        }
        for key in ["legacy", "旧工程", "过期"] {
            XCTAssertTrue(ResumeMenuQuery.results([app], text: key).isEmpty)
        }
    }

    func testOmitsUnboundAndArchivedProjectsEvenWhenNamesMatch() {
        let apps = [
            Product(name: "App 1"), Product(name: "App 2", archived: true, workspaces: [Workspace(path: "/test")]),
            Product(name: "App 3", workspaces: [Workspace(path: "")]),
        ]
        for text in ["", "app"] { XCTAssertTrue(ResumeMenuQuery.results(apps, text: text).isEmpty) }
    }

    func testBranchSearchUsesOnlyLiveActiveBranchAndPromotesExactMatch() {
        let active = Workspace(path: "/code/app", savedBranch: "old-task")
        let sibling = Workspace(path: "/code/other")
        let app = Product(name: "应用架", workspaces: [sibling, active], selectedWorkspaceID: active.id)
        let another = Workspace(path: "/code/tools")
        let other = Product(name: "工具", lastOpened: .now, workspaces: [another])
        let apps = [other, app]
        var git = [
            active.id: GitSnapshot(branch: "feature/menu"),
            sibling.id: GitSnapshot(branch: "release"),
            another.id: GitSnapshot(branch: "feature/menu-bar"),
        ]
        XCTAssertEqual(ResumeMenuQuery.results(apps, text: " FEATURE/Menu ", git: git), [app, other])
        XCTAssertEqual(ResumeMenuQuery.results(apps, text: "nu-bar", git: git), [other])
        for term in ["release", "old-task"] {
            XCTAssertTrue(ResumeMenuQuery.results(apps, text: term, git: git).isEmpty)
        }
        git[active.id] = GitSnapshot(branch: "hotfix")
        XCTAssertEqual(ResumeMenuQuery.results(apps, text: "feature/menu", git: git), [other])
        XCTAssertEqual(ResumeMenuQuery.results(apps, text: "hotfix", git: git), [app])
    }

    func testReturnFollowsSelectedProjectAfterRefreshAndStopsIfItDisappears() {
        let chosen = Product(name: "Selected")
        let other = Product(name: "New match")
        XCTAssertEqual(ResumeMenuQuery.selectedIndex(in: [chosen, other], selection: nil), 0)
        XCTAssertEqual(ResumeMenuQuery.selectedIndex(in: [other, chosen], selection: chosen.id), 1)
        XCTAssertNil(ResumeMenuQuery.selectedIndex(in: [other], selection: chosen.id))
        XCTAssertNil(ResumeMenuQuery.selectedIndex(in: [], selection: nil))
    }
}
