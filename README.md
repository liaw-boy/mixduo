# Mixduo 混注打英

**中英混打注音輸入法（macOS）**：打注音和英文不用切換輸入法。

給習慣華碩智慧輸入法、受不了在 macOS 上一直按 Caps Lock 切換中英的人。

*Mixduo is a Bopomofo (Zhuyin) input method for macOS that lets you type Traditional Chinese and English without switching. It runs entirely on your Mac. Requires macOS 13 or later; not released yet, so build it from source. The interface is in Traditional Chinese.*

<img src="docs/images/try.png" alt="Mixduo 設定視窗的「試打」頁：不切換輸入法打出「我用 iPhone 拍照」，下方選字窗列出「拍照」與同音的單字" width="618">

需求：macOS 13 以上。

> **尚未發佈正式版本。** 目前沒有可下載的安裝檔，請先[從原始碼建置](#安裝)。

## 安裝

目前要自己建置，需要 Swift 5.9 以上（Xcode 15+）。

> **macOS 27 不會載入 ad-hoc 簽章的輸入法**，建置時要用你自己的開發憑證簽章（在 Xcode 登入 Apple ID 後可以建立）。請依系統版本選下面其中一種指令。

1. 下載原始碼：

   ```bash
   git clone https://github.com/liaw-boy/mixduo && cd mixduo
   ```
2. 建置，會產生 `dist/Mixduo.app`，再打開它的設定視窗。

   macOS 27：

   ```bash
   MIXDUO_SIGN_IDENTITY="Apple Development" bash Scripts/bundle_app.sh release
   open dist/Mixduo.app
   ```

   macOS 13 到 26：

   ```bash
   bash Scripts/bundle_app.sh release
   open dist/Mixduo.app
   ```
3. 在「一般」頁按「安裝」，會放進 `~/Library/Input Methods/`。
4. 依畫面提示到「系統設定 > 鍵盤 > 輸入方式」加入 **Mixduo**，之後在選單列切換即可。

想先試試看，不用安裝也能在設定視窗的「試打」頁直接打字。

Mixduo 每天最多檢查一次 GitHub 上有沒有新版本（可在「關於」頁關閉），有新版會在設定視窗與選單列提示下載，不會自動安裝。

## 功能

- **中英混打，免切換**：依按鍵自動判斷中文或英文；打 `deve` 按 `Tab` 補完成 `development`。
- **英文單字按空白送出**：內建約 6 萬字英文詞表，`iphone`、`docker` 這類單字打完按空白即可；拼不出注音的純字母會整串當英文。
- **品牌名自動大小寫**：全小寫打 `iphone`、`youtube`、`macos` 會送出 iPhone、YouTube、macOS；自己用 Shift 打的大小寫照原樣。
- **判斷錯了按 Shift + 空白**：目前打的按鍵原樣送出加一個空白（例如 `up` 不會變成「因」）。
- **數字與日期直接輸出**：`5/4`、`1930`、`3.5` 不會被當成注音；但 `284ru8` 這種數字後面接完整注音會判為中文（大家）。
- **打錯也能修正**：打反的注音（`ij3` → 我）、鄰鍵錯字、漏打介音都會自動修正；打太快聲調鍵比韻母先按（現在打成「系安在」）也會依前後文修回。
- **依前後文選字**：用詞頻與前後文修正同音字（在／再、的／得、帶／戴），完全在本機運算；可在「一般」頁關閉「同音字修正」，關閉後仍會依常見詞組組句。
- **記住常用句**：6 個字以上的同一句（一個英文單字算一個字）送出 3 次後，打開頭兩個字按 `Tab` 就能接完。
- **記住你的選字**：在同一個字後面選過的同音字，下次自動選好；只選過一次的記憶約一週後減半，不會一直卡著。
- **自訂詞彙與快捷文字**：打 `~~mail` 之類的觸發詞展開常用內容；打字時 `Shift + ← / →` 圈選後按 `Shift + Enter` 直接加詞。設定的「詞彙」頁可以匯出備份，換電腦時再匯入（合併，不會蓋掉原有內容）。
- **組字中按 → / ←**：游標在組字區尾端時接受英文補完或不動作，不會讓 App 游標亂跑；`Shift + Enter` 原樣送出按鍵；`Control + Enter` 改送注音（我愛 → ㄨㄛˇ ㄞˋ，`1qa` → ㄅㄆㄇ）。
- **選字窗（同 Apple 注音）**：`↓` 開啟並反白目前的字詞；方向鍵移動反白，空白鍵與 PageDown 翻到下一頁、PageUp 翻回上一頁；按 `Enter` 或 `1`–`9` 才換字，`Esc` 取消不改字。整個詞排在單字前面。也可以用滑鼠點選；文字大小與橫排／直排可以調整。
- **符號選單**：按 `` ` `` 開啟常用符號，再按一次換類別（標點、括號、數學與單位、箭頭與圖形、注音、表情）；標點可改用半形。
- **打鍵組合成符號**：`->` 變成 →、`<=` 變成 ≤、`...` 變成 ……，按 `↓` 換回原本的按鍵，也可以整個關閉。
- **Enter 一律送出**：注音還沒打完就按 `Enter`，殘留的注音會丟掉，不會變成英文字母；英文與數字照常送出。
- **Shift 切換純英文**：可選單擊任一 Shift（華碩習慣）或雙擊右 Shift；切換時游標旁會短暫顯示目前是中文或英文。
- **每個 App 的中英模式**：可記住你在各個 App 上次用的模式，或指定某些 App（例如終端機）一開始就用純英文；預設關閉。
- **輸出簡體中文**：送出時轉成簡體，候選字與學習仍是繁體；預設關閉。
- **輸入法選單**：從選單列切換純英文與簡體輸出、開啟設定與詞彙、檢查更新。

## 隱私

打字內容、自訂詞彙與學習資料都只存在你的 Mac（`~/Library/Application Support/Mixduo/`）。唯一的網路連線是向 GitHub 查詢最新版本號，不會傳送任何輸入內容。學習資料只留必要的：尚未升格的常用句候補 14 天過期、最多 200 句，選字與英文用字計數有上限，資料檔權限僅限本人讀寫；可在「學習」頁個別清除。若開啟「記住每個 App 的中英模式」或指定先用純英文的 App，這些 App 的代號與模式會存在本機的偏好設定，同樣不會上傳。

## 開發

```bash
swift test                       # 執行測試
swift run Mixduo --self-test     # 引擎自我檢查，不開視窗
```

### 發布新版本

推送 `v` 開頭的 tag，GitHub Actions 會自動測試、打包並建立 Release：

```bash
git tag v2.1.0
git push origin v2.1.0
```

版本號取自 tag，已安裝的 Mixduo 會自動偵測到新版。CI 產生的安裝檔是 ad-hoc 簽章，在 macOS 27 上無法載入。

## 詞庫與授權

- 中文詞庫（約 16 萬筆）由 `Tools/build_lexicon.py` 自動轉換自[小麥注音](https://github.com/openvanilla/McBopomofo)的開放資料（MIT），重跑腳本即可同步更新：`python3 Tools/build_lexicon.py`。
- 英文詞表（約 6 萬字）由 `Tools/build_english_words.py` 轉換自 SCOWL。
- 前後文詞頻取自臺灣政府開放資料（政府資料開放授權條款 1.0）與 Mozilla Common Voice（CC0），中英混用詞與品牌大小寫參考 BopoMola（CC0）。
- Mixduo 以 [MIT License](LICENSE) 釋出；第三方授權見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
