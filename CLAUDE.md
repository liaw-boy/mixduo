# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
swift build                                   # debug build
swift test                                    # all tests (XCTest, target MixduoTests)
swift test --filter DualTrackEngineTests      # one test class
swift test --filter DualTrackEngineTests/testName   # one test method
swift run Mixduo --self-test       # quick smoke test of engine (Tab completion, inverted bopomofo, habits, macros)
bash Scripts/bundle_app.sh release            # assembles dist/Mixduo.app (copies Resources/Info.plist, icns, vocab.json)
open dist/Mixduo.app                        # launches the Studio GUI (no args)
MIXDUO_VERSION=v2.1.0 MIXDUO_BUILD=7 bash Scripts/bundle_app.sh release   # stamp version (CI does this from the tag)
```

Release: push a `v*` tag → `.github/workflows/release.yml` runs tests, bundles with the tag as version, zips and creates a GitHub Release. Installed apps poll `MixduoUpdateFeedURL` (Info.plist, GitHub `releases/latest` API) at most daily via `MixduoSettings.autoCheckIfDue`; `UpdateChecker.evaluate` accepts both that GitHub JSON and a simple `{version,url,notes}` feed. Builds are ad-hoc signed, not notarized.

Install as input method: copy the `.app` to `~/Library/Input Methods/` (the Studio's install tab does this too). There is no linter configured. Platform: macOS 13+, Swift 5.9, no external dependencies.

Lexicon: `python3 Tools/build_lexicon.py` regenerates `Sources/Engine/Resources/lexicon.tsv` (~160k entries, `reading<TAB>word<TAB>log10 score`, sorted by reading bytes) from a pinned McBopomofo commit (MIT, see THIRD_PARTY_NOTICES.md); `--data DIR` reuses downloaded files. `LexiconStore` memory-maps it and binary-searches (≈7 MB resident, ms load); `SentenceComposer` does Viterbi whole-sentence composition. `DualTrackEngine.applyPhraseCollocation` recomposes every run of non-manually-picked segments, boosting user phrases and the user's past picks (`chinesePreferenceCounts`, keyed by space-joined readings for phrases); the old `BuiltinTaiwanLexicon` tables only fill gaps. Never use `Bundle.module` for the lexicon (its accessor crashes when missing); `--self-test` fails if the lexicon did not load. Scoring mirrors McBopomofo's own pipeline (length weight 2.7^(n-1), exclusion.txt, heterophony1/2/3, Postprocess.txt promotions; its assertions must pass or the build stops). Phrases listed only with the sandhi reading of 不/一 also get the citation-tone reading people type. Phrases upstream lacks (充電線) go in `Tools/data/supplement_phrases.txt`, scored just above the best composition without them; the build fails on duplicates. `SentenceCompositionTests` measures accuracy on `Tests/Fixtures/composition_eval.tsv` (fictional sentences with hand-reviewed readings, per-homophone tags; regenerate from `composition_eval_sentences.txt` with `Tools/make_eval_readings.py --data DIR`, then re-review). `MixedTypingEvalTests` tracks ideal mixed-typing behaviour and `AdversarialEvalTests` (`Tests/Fixtures/adversarial_eval.tsv`, per-category inputs built to trip one rule each) reports pass rates by category; raise their `baseline` when a gap is fixed.

Word-pair context: `Sources/Engine/Resources/bigram.tsv` (`previous<TAB>word<TAB>log10 lift`, sorted like the lexicon) adds `min(1.5, 0.5·lift)` to a word after a known previous word in `SentenceComposer` (bonus only; without the file composition is unchanged), and is skipped for readings the user has learned picks for. Rebuild it with `python3 -I Tools/build_bigram.py TEXT...` from government open data (OGDL 1.0: law/order/press releases, Legislative Yuan committee speech via `Tools/corpus/extract_ly_speech.py`) plus the training half of the Common Voice CC0 clauses (see THIRD_PARTY_NOTICES.md); `Tools/corpus/` fetches and extracts those texts into `~/Library/Caches/Mixduo-corpus`. Judge a rebuild with `Tools/corpus/make_corpus_eval.py` (pinned Common Voice CC0 sentences), `Tools/corpus/split_cv.py` (train half goes into the bigram, judge only on the eval half) and `CORPUS_TSV=EVAL.tsv swift test --filter CorpusEvalTests`, comparing the `.miss` file it writes against a `CORPUS_NO_BIGRAM=1` run: count clauses fixed and broken, not just the net.

`Tools/` also holds older offline data generators (`build_taiwan_lexicon.swift`, `build_ane_mlmodel.py`); they are not part of the SwiftPM build. `Resources/Models/vocab.json` is the exported vocab.

## Architecture

Three SwiftPM targets with a strict one-way dependency: `Engine` ← `IMKApp` ← `Executable`.

- **`Sources/Engine` (`MixduoEngine`)** — pure logic, no UI, unit-testable. `DualTrackEngine` is the core: it feeds each keystroke to an English trie (`EnglishTrie`) and a Dandanqian (大千) bopomofo parser (`BopomofoParser`) in parallel, and returns `EngineAction`s (e.g. `.commitText`) when a tone key (space/3/4/6/7) or Tab resolves a track. Helpers it composes: `InvertedBopomofoSorter` / `BopomofoTypoRecovery` (fix swapped or omitted keys), `LocalHabitLearner` (on-device sentence/word-frequency learning, persisted as JSON in Application Support), `SmartMacroConverter` (dates, numbers, units), `CustomPhraseManager`, `ChineseEnglishAutoSpacer`, `PunctuationAndSymbolTable`, `BuiltinTaiwanLexicon`. Homophone correction (在/再, 的/得/地 …) goes through `ANEHomophoneReranker` behind the `HomophoneScoringBackend` protocol (CoreML/ANE backend + rule-based `ContextualGrammarScorer`), gated by `ConfidenceGate` and `RerankerLRUCache`, with lifecycle/memory release in `ANERerankerLifecycleManager` and `ResourceMonitor`.
- **`Sources/IMKApp` (`MixduoIMK`)** — AppKit/InputMethodKit/SwiftUI layer: `MixduoInputController` (the `IMKInputController` that translates key events to engine calls and marked text), `FloatingCandidatePanel`/`FloatingCandidateViewModel` (HUD candidate window), `ShiftTapDetector` (single-Shift vs double-right-Shift mode toggle), and `MixduoStudioWindow` (`StudioViewModel` + window controller) and `MixduoSettingsView` (the branded settings UI: 一般/詞彙/學習/試打/關於; flat solid colors, no gradients per product owner).
- **`Sources/Executable`** — `main.swift`: handles `--self-test`, otherwise starts the IMK server (connection name `com.mixduo.inputmethod.Mixduo_Connection`, must match `Resources/Info.plist`) or the Studio app.

Engine types are `@unchecked Sendable` classes, so keep new mutable state inside them thread-safe. Keep logic in Engine (testable with temp dirs and fake data) rather than in IMKApp.

## Notes

- Input-method registration gotchas (all required for the source to appear in the system input menu): `Info.plist` needs a bundle ID containing `.inputmethod.` followed by another component (`com.mixduo.inputmethod.Mixduo`; `com.mixduo.inputmethod` or `com.mixduo.ime` silently fail to register), `ComponentInputModeDict` with a mode ID prefixed by the bundle ID, `TISInputSourceID`, script codes like `Hant` (not `zh-Hant`), and `smUnicode`. Display names come from `Resources/*.lproj/InfoPlist.strings` keyed by the mode ID. After copying to `~/Library/Input Methods/`, call `TISRegisterInputSource` + `TISEnableInputSource` (the Studio install button does this) or the user must log out. macOS then shows its own consent prompt.
- Preferences live in `MixduoSettings` (UserDefaults JSON). The settings window saves on every change; the input controller re-applies them in `activateServer` and saves learned habits (`LocalHabitLearner.defaultStorageURL()`) in `deactivateServer`.
- TIS quirks: filtering `TISCreateInputSourceList` by input-source ID sometimes returns nothing (scan all and match instead, see `StudioViewModel.findInputSource`), the per-source IsEnabled property can report true while the source is NOT in the input menu (declined consent), so readiness = membership in `TISCreateInputSourceList(nil, false)`; the view also re-checks after a delay and on app activation.
- `open dist/Mixduo.app --args --tab=<general|vocabulary|learning|tryIt|about>` opens a specific settings page (useful for screenshots).
- App icon is generated by `swift Scripts/generate_icon.swift` (overwrites `Resources/Mixduo.icns`): two overlapping keycaps ㄅ + A on solid indigo.
- Input-menu icon: `swift Scripts/generate_menu_icon.swift` overwrites `Resources/MenuIcon.tiff` (16/32px template, full-bleed rounded square, 混 knocked out in PingFang TC Regular), matching Apple's `TCIM_Extension.appex/.../zhuyin.tiff`. The text capsule in the input menu is drawn by macOS from `TISIconLabels` (`Primary` = 混).
- User vocabulary lives in `CustomPhraseManager.defaultFileURL` (Application Support). Studio saves to it on every edit; the input controller reloads it in `activateServer`, since the IME and the Studio each own a separate `DualTrackEngine`.
- `README.md` (Traditional Chinese) is the user-facing install/feature guide for the public repo.
- Chinese display name is **混注打英** (renamed from 混打注音 on 2026-11-15; the input-menu icon label stays 混) (zh_TW/zh-Hant `InfoPlist.strings`, shown by Finder and the input menu on Chinese systems); English stays Mixduo. Everything else is named **Mixduo**: product, bundle, executable, Swift package/modules (`MixduoEngine`, `MixduoIMK`), and the data folder `~/Library/Application Support/Mixduo/`.
