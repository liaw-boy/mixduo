# Mixduo

**中英混打注音輸入法（macOS）**：打注音和英文不用切換輸入法。

給習慣華碩智慧輸入法、受不了在 macOS 上一直按 Caps Lock 切換中英的人。

## 功能

- **中英混打，免切換**：依按鍵自動判斷中文或英文；打 `deve` 按 `Tab` 補完成 `development`。
- **數字與日期直接輸出**：`5/4`、`1930` 不會被當成注音。
- **打錯也能修正**：打反的注音（`ij3` → 我）、鄰鍵錯字、漏打介音都會自動修正。
- **AI 選字修正**：依前後文修正同音字（在／再、的／得、帶／戴），完全在本機運算。
- **記住常用句**：同一句送出 3 次後，打開頭兩個字按 `Tab` 就能接完。
- **自訂詞彙與快捷文字**：打 `~~mail` 之類的觸發詞展開常用內容；打字時 `Shift + ← / →` 圈選後按 `Enter` 直接加詞。
- **Shift 切換純英文**：可選單擊任一 Shift（華碩習慣）或雙擊右 Shift。
- **喵喵守門員**：偵測到貓踩鍵盤時暫時鎖住輸入。

## 安裝

1. 到 [Releases](../../releases/latest) 下載最新的 `Mixduo-vX.Y.Z.zip` 並解壓縮。
2. 打開 `Mixduo.app`，在「一般」頁按「安裝」。
3. 依畫面提示到「系統設定 > 鍵盤 > 輸入方式」加入 **Mixduo**，之後在選單列切換即可。

> 目前的版本沒有經過 Apple 公證。第一次開啟若被擋下，請在 Finder 對 `Mixduo.app` 按右鍵選「打開」。

Mixduo 每天最多檢查一次 GitHub 上有沒有新版本（可在「關於」頁關閉），有新版會在設定視窗與選單列提示下載。

## 隱私

打字內容、自訂詞彙與學習資料都只存在你的 Mac（`~/Library/Application Support/BilingualBopomofo/`）。唯一的網路連線是向 GitHub 查詢最新版本號，不會傳送任何輸入內容。

## 從原始碼建置

需要 macOS 13 以上與 Swift 5.9 以上（Xcode 15+）。

```bash
swift test                              # 執行測試
bash Scripts/bundle_app.sh release      # 產生 .build/Mixduo.app
open .build/Mixduo.app                  # 開啟設定視窗
```

## 發布新版本

推送 `v` 開頭的 tag，GitHub Actions 會自動測試、打包並建立 Release：

```bash
git tag v2.1.0
git push origin v2.1.0
```

版本號取自 tag，已安裝的 Mixduo 會自動偵測到新版。

## 詞庫與授權

- 中文詞庫（約 16 萬筆）由 `Tools/build_lexicon.py` 自動轉換自[小麥注音](https://github.com/openvanilla/McBopomofo)的開放資料（MIT），重跑腳本即可同步更新：`python3 Tools/build_lexicon.py`。
- 打字時會依整句詞頻自動組字；你手動選過的字詞，下次同樣的讀音會優先出現（只存在你的 Mac）。
- Mixduo 以 [MIT License](LICENSE) 釋出；第三方授權見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
