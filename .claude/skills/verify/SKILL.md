---
name: verify
description: 提交前、發版前或回報完成前，確認 Mixduo 的改動真的能用：跑輸入引擎測試與內建自我檢查，試著弄壞它，並說清楚哪些畫面沒驗證。只改文件時跳過。
---

# 驗證 Mixduo

指令都在專案根目錄執行。任何一步失敗：找出原因、修好、從步驟 1 重來。不放寬測試或時間上限，不重跑到過為止。

## 不能做

- 不執行沒帶 `--self-test` 的 `Mixduo`，也不 `open dist/Mixduo.app`：它會用與已安裝輸入法相同的連線名稱啟動，使用者可能正在用它打字。
- 不碰 `~/Library/Input Methods/` 與 `~/Library/Application Support/Mixduo/`，不結束使用者的 Mixduo。
- 下面指令裡的 `CFFIXED_USER_HOME` 不可拿掉：它讓學習紀錄與自訂詞彙改用暫存資料夾。它擋不住 UserDefaults，但測試只用自己的名稱（`MixduoSettingsTests`、`MixduoToggleKeysTest`），新測試也要照做，不可用 `UserDefaults.standard`。

## 每次提交前

### 1. 建置與測試（平常約 2–3 分鐘；全新資料夾第一次約 5 分鐘）

```sh
/usr/sbin/taskpolicy -c background nice -n 15 timeout 900 swift build --build-tests && CFFIXED_USER_HOME="$(mktemp -d)" /usr/sbin/taskpolicy -c background nice -n 15 timeout 900 swift test --skip-build --skip PerformanceBenchmarkTests
```

要看到 `Executed N tests, with 1 test skipped and 0 failures`，N 目前是 168。略過的那項要另外給語料才會跑。`PerformanceBenchmarkTests` 量時間，低優先權下會假失敗，放在步驟 4。

這些測試就是「弄壞它」：十萬次亂按與中途刪除、每個按鍵在打到一半時按下、漏打與顛倒的注音、學習檔毀損或被另一個程式同時改寫。

### 2. 內建自我檢查（數秒，含重新建置）

```sh
/usr/sbin/taskpolicy -c background nice -n 15 timeout 900 swift build && CFFIXED_USER_HOME="$(mktemp -d)" timeout 60 sandbox-exec -p '(version 1)(allow default)(deny network*)(deny mach-register)' .build/debug/Mixduo --self-test
```

要看到 `self-test PASSED` 且結束碼 0。它真的用引擎打字：Tab 補全、顛倒的注音、習慣預測、數字轉換。訊息裡雖然寫著 Studio GUI，但它沒有開任何視窗。

### 3. 補上這次改動的破壞測試

弄反前先把那個檔 `cp` 到暫存資料夾，還原時複製回來並用 `cmp` 確認相同；不用 `git checkout`、`restore`、`stash` 還原，會丟掉還沒提交的修改。

改到輸入規則，就用虛構句子補一個測試：正常打、打到一半按刪除或 Esc、同一串連打兩次。修 bug 時先看它在修正前失敗。把改動暫時弄反，看到步驟 1 失敗，再還原並重跑步驟 1，要通過；弄反後仍通過，就是沒被測到，要補測試。

## 發版前

先完成上面的步驟。

### 4. 效能（約 10 秒，不含重新建置）

電腦沒有其他重工作時才跑，測試本身不用低優先權：

```sh
/usr/sbin/taskpolicy -c background nice -n 15 timeout 900 swift build --build-tests && CFFIXED_USER_HOME="$(mktemp -d)" timeout 300 swift test --skip-build --filter PerformanceBenchmarkTests
```

要看到 `Executed 4 tests, with 0 failures`。失敗就記下實際毫秒數並回報，不改上限。

### 5. 打包（約 6 分鐘）

在暫存的 clone 裡做：打包腳本會先刪掉 `dist/Mixduo.app`。clone 只含已提交的內容。

```sh
T=$(mktemp -d) && git clone -q . "$T/repo" && (cd "$T/repo" && /usr/sbin/taskpolicy -c background nice -n 15 timeout 900 env -u MIXDUO_SIGN_IDENTITY -u MIXDUO_VERSION -u MIXDUO_BUILD bash Scripts/bundle_app.sh release) && codesign --verify --deep --strict "$T/repo/dist/Mixduo.app" && CFFIXED_USER_HOME="$T" timeout 60 sandbox-exec -p '(version 1)(allow default)(deny network*)(deny mach-register)' "$T/repo/dist/Mixduo.app/Contents/MacOS/Mixduo" --self-test && echo "BUNDLE OK $T"
```

要有 `self-test PASSED` 與 `BUNDLE OK`。這是臨時簽章，不代表 macOS 願意載入它當輸入法；正式簽章未驗證。

## 回報

- 寫明跑了哪些指令、`Executed` 的測試數、自我檢查的結果、弄反了哪裡與怎麼失敗。
- 這些沒有自動檢查，一律明講「畫面未驗證」：候選字視窗、模式提示、設定視窗、選單圖示，以及在真實 App 裡打字、安裝輸入法、自動更新。改到就請使用者安裝後確認。
