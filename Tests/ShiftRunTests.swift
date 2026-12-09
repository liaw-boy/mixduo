import XCTest
@testable import MixduoEngine

/// A run started with a Shift capital is English; it ends in Chinese only through a mixed word or a tone key.
final class ShiftRunTests: XCTestCase {
    private func run(_ keys: String) -> String { AdversarialEvalTests.run(keys) }

    func testCapitalsAndTheKeysAfterThemAreNeverDropped() {
        XCTAssertEqual(run("Ui "), "Ui ")
        XCTAssertEqual(run("Pm "), "Pm ")
        XCTAssertEqual(run("Win7 "), "Win7 ")
        XCTAssertEqual(run("CP5 "), "CP5 ")  // ㄓ (first tone) is not the 值 of CP值
    }

    func testMixedWords() {
        XCTAssertEqual(run("CP56"), "CP值")
        XCTAssertEqual(run("Kgj "), "K書")
        XCTAssertEqual(run("SIMd83 "), "SIM卡 ")
        XCTAssertEqual(run("ji3Kgj "), "我 K書")  // the auto space stays outside the word
        XCTAssertEqual(run("Kgj"), "Kgj")       // Enter commits the run as typed
    }

    func testToneKeyEndsTheRunWithASyllable() {
        XCTAssertEqual(run("Kgj4"), "K 數")  // K + ㄕㄨˋ is no mixed word: English then Chinese
    }

    func testSpacerKeepsMixedWordsTogether() {
        XCTAssertEqual(ChineseEnglishAutoSpacer.format("這個CP值很高"), "這個 CP值很高")
    }
}
