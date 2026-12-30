<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Mixduo icon">
</p>

<h1 align="center">Mixduo</h1>

<p align="center">
  A Bopomofo (Zhuyin) input method for macOS.<br>
  Type Traditional Chinese and English without switching.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#features">Features</a> ·
  <a href="#updates-and-going-back">Updates and going back</a> ·
  <a href="README.md">繁體中文</a>
</p>

<p align="center">
  <img src="docs/images/try.png" alt="The try-it page of the Mixduo settings window: a sentence mixing Chinese and the word iPhone, with a candidate window listing words that sound the same" width="618">
</p>

> **There is no release yet.** Nothing can be downloaded, so [build it from source](#install).

The interface and the [manual](docs/USER_MANUAL.md) are in Traditional Chinese.

## Install

You need macOS 13 or later and Swift 5.9 or later (Xcode 15 or later).

> **macOS 27 does not load input methods with an ad-hoc signature.** Sign the build with your own development certificate, which you can create after signing in to Xcode with an Apple ID.

1. Get the source:

   ```bash
   git clone https://github.com/liaw-boy/mixduo && cd mixduo
   ```
2. Build it and open the settings window.

   macOS 27:

   ```bash
   MIXDUO_SIGN_IDENTITY="Apple Development" bash Scripts/bundle_app.sh release
   open dist/Mixduo.app
   ```

   macOS 13 to 26:

   ```bash
   bash Scripts/bundle_app.sh release
   open dist/Mixduo.app
   ```
3. On the first page (一般), press 安裝 (Install). The app is copied to `~/Library/Input Methods/`.
4. Add **Mixduo** in System Settings > Keyboard > Input Sources, then pick it from the menu bar.

You can also type on the 試打 (try it) page without installing anything.

## Features

**Mixing Chinese and English**

- The keys you press decide whether the text is Chinese or English. Type `deve` and press `Tab` to get `development`.
- About 60,000 English words are built in. Type the word and press Space.
- Brand names get their usual capitals: `iphone` becomes iPhone. If you use Shift yourself, your capitals stay.
- If the guess is wrong, Shift + Space sends exactly the keys you typed.
- Numbers and dates such as `5/4` or `3.5` are not read as Bopomofo.
- One Shift, or two presses of the right Shift, switches to English only.

**Fixing mistakes and choosing words**

- Swapped keys, neighbouring keys and a missing medial are corrected.
- Words that sound the same are chosen by frequency and context, on your Mac. You can turn this off.
- `↓` opens the candidate window. `Enter` or `1` to `9` picks a word, `Esc` cancels.

**Learning your habits**

- A sentence of six characters or more is remembered after you send it three times. Type its first two characters and press `Tab`.
- Words you picked before are chosen again in the same context.
- Your own words and text shortcuts (such as `~~mail`) can be exported and imported.

<p align="center">
  <img src="docs/images/studio_settings.jpg" alt="The general page of the settings window, with the choice of Shift key and switches for typing behaviour" width="618">
</p>

## Updates and going back

- To update, run `git pull` and build again. The install button is hidden once Mixduo is installed, so first move `Mixduo.app` from `~/Library/Input Methods/` to the Trash, then open the new `dist/Mixduo.app` and press 安裝.
- Once there are releases, Mixduo checks GitHub at most once a day and tells you about a new version. It does not install it by itself. You can turn the check off on the 關於 (About) page.
- Every change is in the [commit history](https://github.com/liaw-boy/mixduo/commits/main). To go back, find the commit with `git log --oneline`, run `git checkout COMMIT`, then build and install as above. `git checkout main` returns to the latest code.
- Export your words on the 詞彙 (Vocabulary) page first. To keep the learned data too, copy `~/Library/Application Support/Mixduo/`.

## Privacy

What you type, your own words and the learned data stay on your Mac in `~/Library/Application Support/Mixduo/`, readable only by you. The only network connection asks GitHub for the latest version number. You can clear the learned data on the 學習 (Learning) page.

## Known limits

- Only the DaQian keyboard layout is supported (called Standard in Apple's Zhuyin input).
- macOS 27 needs a build signed with your own development certificate.
- The guess between Chinese and English can be wrong. Shift + Space sends the keys as typed.

## Development

```bash
swift test                       # run the tests
swift run Mixduo --self-test     # check the engine without opening a window
```

## Licence

[MIT](LICENSE). The word lists come from McBopomofo (MIT), SCOWL, Taiwanese government open data, Mozilla Common Voice (CC0) and BopoMola (CC0). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
