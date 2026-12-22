import XCTest
@testable import MixduoEngine

final class VocabularyImportTests: XCTestCase {
    private var dir: URL!
    private var file: URL { dir.appendingPathComponent("vocabulary.json") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func write(_ json: String) throws { try Data(json.utf8).write(to: file) }

    private func makeManager() -> CustomPhraseManager {
        let manager = CustomPhraseManager()
        manager.addCustomChinesePhrase(reading: "ㄇㄠㄇㄧˋ", phrase: "貓蜜")
        manager.addCustomChinesePhrase(reading: "ㄇㄠㄇㄧˋ", phrase: "貓密")
        manager.addCustomEnglishWord("zqxmixduo", frequency: 60000, into: EnglishTrie())
        manager.addSnippet(trigger: "~~hi", expansion: "hello")
        return manager
    }

    func testExportThenImportIntoEmptyVocabularyKeepsEverythingInOrder() throws {
        let source = makeManager()
        try Data("old".utf8).write(to: file)  // replacing an existing file, readable by others
        try source.export(to: file)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)

        let target = CustomPhraseManager()
        XCTAssertEqual(try target.importMerging(from: file), .init(added: 4, alreadyPresent: 0, invalid: 0))
        XCTAssertEqual(target.chinesePhrases, source.chinesePhrases)
        XCTAssertEqual(target.englishWords, source.englishWords)
        XCTAssertEqual(target.snippets, source.snippets)
        XCTAssertEqual(try target.importMerging(from: file), .init(added: 0, alreadyPresent: 4, invalid: 0))
    }

    func testImportKeepsTheUsersOwnEntriesFirst() throws {
        let manager = makeManager()
        try write(#"{"chinesePhrases":{"ㄇㄠ ㄇㄧˋ":["貓覓","貓蜜"]},"englishWords":{"ZqxMixduo":1},"snippets":{"hi":"other"}}"#)
        XCTAssertEqual(try manager.importMerging(from: file), .init(added: 1, alreadyPresent: 3, invalid: 0))
        XCTAssertEqual(manager.lookupChinesePhrases(reading: "ㄇㄠㄇㄧˋ"), ["貓密", "貓蜜", "貓覓"])
        XCTAssertEqual(manager.englishWords["zqxmixduo"], 60000)
        XCTAssertEqual(manager.matchSnippet(trigger: "~~hi"), "hello")
    }

    func testInvalidEntriesAreSkipped() throws {
        let long = String(repeating: "長", count: 3000)
        try write("""
        {"chinesePhrases":{"abc":["壞"],"":["壞"],"ㄇㄠ":["","貓\\n","\(long)","貓"]},
         "englishWords":{" ":5,"git;ls":9,"a b":9,"good":-7,"huge":9000000000},"snippets":{"~~":"x","~~run":"ls\\n","~~bidi":"a\\u202Eb","~~ok":"👩‍💻"}}
        """)
        let manager = CustomPhraseManager()
        XCTAssertEqual(try manager.importMerging(from: file), .init(added: 4, alreadyPresent: 0, invalid: 11))
        XCTAssertEqual(manager.chinesePhrases, ["ㄇㄠ": ["貓"]])
        XCTAssertEqual(manager.englishWords, ["good": 1, "huge": 60000])
        XCTAssertEqual(manager.snippets, ["~~ok": "👩‍💻"])
    }

    func testUnreadableFileChangesNothing() throws {
        let manager = makeManager()
        let before = manager.chinesePhrases
        for json in ["not json", "{}", #"{"chinesePhrases":[],"englishWords":{},"snippets":{}}"#] {
            try write(json)
            XCTAssertThrowsError(try manager.importMerging(from: file))
        }
        try Data(count: CustomPhraseManager.maxImportBytes + 1).write(to: file)
        XCTAssertThrowsError(try manager.importMerging(from: file)) { XCTAssertEqual($0 as? CustomPhraseManager.ImportError, .tooLarge) }
        let words = (0...CustomPhraseManager.maxEntries).map { "\"w\($0)\":1" }.joined(separator: ",")
        try write("{\"chinesePhrases\":{},\"englishWords\":{\(words)},\"snippets\":{}}")
        XCTAssertThrowsError(try manager.importMerging(from: file)) { XCTAssertEqual($0 as? CustomPhraseManager.ImportError, .tooManyEntries) }
        XCTAssertEqual(manager.chinesePhrases, before)
        XCTAssertEqual(manager.englishWords.count, 1)
    }

    func testAPhraseOfSeveralSyllablesIsStoredOnceUnderItsReading() {
        let manager = CustomPhraseManager()
        manager.addCustomChinesePhrase(reading: "ㄏㄨㄣˋ ㄉㄚˇ", phrase: "混打")
        XCTAssertEqual(manager.chinesePhrases, ["ㄏㄨㄣˋㄉㄚˇ": ["混打"]])
        manager.addCustomChinesePhrase(reading: "ㄛㄨˇ", phrase: "我")  // one syllable typed out of order
        XCTAssertEqual(manager.lookupChinesePhrases(reading: "ㄨㄛˇ"), ["我"])
    }

    func testAPhraseInOrderIsNotStoredUnderAnotherSyllable() {
        let manager = CustomPhraseManager()
        manager.addCustomChinesePhrase(reading: "ㄧㄉㄠˋ", phrase: "一道")
        XCTAssertEqual(manager.chinesePhrases, ["ㄧㄉㄠˋ": ["一道"]])  // not ㄉㄧㄠˋ, 掉
    }

    func testADamagedFileIsKeptAside() throws {
        try write("{ damaged")
        let manager = makeManager()
        XCTAssertFalse(manager.reloadIfChanged(from: file))
        try manager.save(to: file)
        XCTAssertEqual(try String(contentsOf: file.appendingPathExtension("damaged"), encoding: .utf8), "{ damaged")
        XCTAssertEqual(manager.matchSnippet(trigger: "~~hi"), "hello")
    }

    func testEnterThatExpandsASnippetIsRecognised() {
        let engine = DualTrackEngine(customPhraseManager: makeManager())
        for key in "~~hi" { _ = engine.handleInput(char: key) }
        XCTAssertTrue(engine.enterExpandsSnippet)
        XCTAssertEqual(engine.handleEnter()?.type, .commitText("hello"))
        for key in "claude" { _ = engine.handleInput(char: key) }
        XCTAssertFalse(engine.enterExpandsSnippet)
    }

    /// The Studio and the input method are separate processes sharing one file.
    func testReloadPicksUpEditsFromTheOtherProcess() throws {
        let studio = makeManager(), inputMethod = CustomPhraseManager()
        try studio.save(to: file)
        XCTAssertTrue(inputMethod.reloadIfChanged(from: file))
        XCTAssertFalse(inputMethod.reloadIfChanged(from: file))
        studio.addSnippet(trigger: "~~new", expansion: "added later")
        try studio.save(to: file)
        XCTAssertFalse(studio.reloadIfChanged(from: file))
        XCTAssertTrue(inputMethod.reloadIfChanged(from: file))
        XCTAssertEqual(inputMethod.matchSnippet(trigger: "~~new"), "added later")
    }
}
