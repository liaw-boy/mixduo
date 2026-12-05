import XCTest
@testable import MixduoEngine

final class UpdateCheckerTests: XCTestCase {
    func testVersionComparison() {
        XCTAssertTrue(UpdateChecker.isNewer("2.10.0", than: "2.9.1"))
        XCTAssertTrue(UpdateChecker.isNewer("2.0.1", than: "2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("2.0.0", than: "2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.9", than: "2.0.0"))
    }

    func testFeedURLMustBeHTTPS() {
        XCTAssertNil(UpdateChecker.validatedFeedURL("http://example.com/feed.json"))
        XCTAssertNil(UpdateChecker.validatedFeedURL("file:///etc/passwd"))
        XCTAssertNotNil(UpdateChecker.validatedFeedURL("https://example.com/feed.json"))
    }

    func testEvaluateFeed() {
        let feed = #"{"version":"3.0.0","url":"https://github.com/example/mixduo/releases/tag/v","notes":"n"}"#.data(using: .utf8)!
        guard case .available(let info) = UpdateChecker.evaluate(feedData: feed, currentVersion: "2.0.0") else {
            return XCTFail("expected update")
        }
        XCTAssertEqual(info.version, "3.0.0")
        XCTAssertEqual(UpdateChecker.evaluate(feedData: feed, currentVersion: "3.0.0"), .upToDate)
        let bad = #"{"version":"3.0.0","url":"javascript:alert(1)"}"#.data(using: .utf8)!
        XCTAssertEqual(UpdateChecker.evaluate(feedData: bad, currentVersion: "1.0"), .failed("更新資訊格式不正確"))
    }

    func testDownloadLinkMustBeOnGitHub() {
        let evil = #"{"tag_name":"v9.0.0","html_url":"https://evil.example/mixduo.zip"}"#.data(using: .utf8)!
        XCTAssertEqual(UpdateChecker.evaluate(feedData: evil, currentVersion: "1.0"), .failed("更新資訊格式不正確"))
    }

    func testGitHubReleaseFormat() {
        let release = #"{"tag_name":"v2.1.0","html_url":"https://github.com/example/mixduo/releases/tag/v2.1.0","body":"fixes"}"#.data(using: .utf8)!
        guard case .available(let info) = UpdateChecker.evaluate(feedData: release, currentVersion: "2.0.0") else {
            return XCTFail("expected update")
        }
        XCTAssertEqual(info.version, "2.1.0")
        XCTAssertEqual(info.notes, "fixes")
        XCTAssertEqual(UpdateChecker.evaluate(feedData: release, currentVersion: "2.1.0"), .upToDate)
    }

    func testAutoCheckThrottle() {
        let now = Date()
        XCTAssertTrue(UpdateChecker.isAutoCheckDue(last: nil, now: now))
        XCTAssertFalse(UpdateChecker.isAutoCheckDue(last: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(UpdateChecker.isAutoCheckDue(last: now.addingTimeInterval(-25 * 3600), now: now))
    }

    func testCheckUsesLoader() async {
        let feed = #"{"version":"9.0.0","url":"https://github.com/example/mixduo/releases/tag/v"}"#.data(using: .utf8)!
        let result = await UpdateChecker.check(feedURLText: "https://example.com/f.json", currentVersion: "2.0.0") { _ in feed }
        if case .available = result {} else { XCTFail("expected update") }
        let bad = await UpdateChecker.check(feedURLText: "ftp://x", currentVersion: "2.0.0")
        XCTAssertEqual(bad, .failed("請輸入有效的 https 更新網址"))
    }
}

final class CustomPhrasePersistenceTests: XCTestCase {
    func testSaveThenLoadIfPresentRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("nested/phrases.json")

        let a = CustomPhraseManager()
        a.addSnippet(trigger: "~~hi", expansion: "hello")
        try a.save(to: url) // creates intermediate directories

        let b = CustomPhraseManager()
        XCTAssertTrue(b.loadIfPresent(from: url))
        XCTAssertEqual(b.matchSnippet(trigger: "~~hi"), "hello")
        XCTAssertFalse(CustomPhraseManager().loadIfPresent(from: dir.appendingPathComponent("missing.json")))
    }

    func testRegisterEnglishWordsIntoAnotherEngineTrie() {
        let manager = CustomPhraseManager()
        manager.addCustomEnglishWord("zqxmixduo", frequency: 90000, into: EnglishTrie())
        let trie = EnglishTrie()
        manager.registerEnglishWords(into: trie)
        XCTAssertTrue(trie.predict(prefix: "zqxmix").contains { $0.word == "zqxmixduo" })
    }
}

final class UpdateVersionValidationTests: XCTestCase {
    func testNonNumericVersionIsRejected() {
        let feed = #"{"version":"9.0.0 FREE UPGRADE click here","url":"https://github.com/example/mixduo/releases/tag/v"}"#.data(using: .utf8)!
        if case .available = UpdateChecker.evaluate(feedData: feed, currentVersion: "2.0.0") { XCTFail("accepted junk version") }
    }
}
