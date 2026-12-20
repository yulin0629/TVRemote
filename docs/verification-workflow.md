# TVRemote 驗證流程

這份文件是專案的固定參考。驗證結果不能只留在聊天紀錄，必須有可重跑的指令、提交版本、測試結果和限制。命令從專案根目錄執行。

## 驗證階梯

| 層級 | 何時使用 | 內容 | 目標耗時 |
| --- | --- | --- | --- |
| `quick` | 一般程式碼、畫面或單一協定改動 | Git 差異格式、Python 語法、多語系資源、回報服務、Android 主機測試、iPhone 和 Apple Watch 測試 | 約 1 分鐘 |
| `candidate` | TestFlight 或 Firebase 候選版本 | `quick` 加 iPad 和虛擬電視正常流程 | 幾分鐘 |
| `refactor` | 大型重構、並行狀態、配對或輸入協定變更 | 現有完整門檻，包含故障注入、變異測試和所有平台檢查 | 約 10 分鐘以上 |

```sh
Tests/verify.sh quick
Tests/verify.sh candidate
Tests/verify.sh refactor
```

`quick` 是預設思路，但命令仍須明確寫出層級。`candidate` 通過後才建立 Release archive。`refactor` 不應在每次小改動時自動執行，因為它會建立多個暫存模擬器並逐一注入故障。

## GitHub 檢查

iOS 工作流程將 iPhone 測試的行覆蓋率放在執行摘要，僅供查找漏測路徑。測試失敗仍會擋下該工作。配對、按鍵傳送和重連依下表驗收，不能用行覆蓋率代替。

SonarQube Cloud 免費方案的內建規則包含 80% 覆蓋率門檻。本專案用 `sonar.coverage.exclusions` 排除覆蓋率計算，保留原始碼掃描、安全性、可靠性、可維護性、重複程式碼與安全熱點審查。其他品質條件失敗或掃描出錯，SonarQube 工作仍會失敗。

## 依修改選層級

| 修改範圍 | 最低層級 | 另外檢查 |
| --- | --- | --- |
| 純文字、色彩、非功能性版面 | `quick` | 需要時做一次對應畫面截圖 |
| 一般 iOS、iPadOS、Android 或 Watch 功能 | `quick` | 跑受影響平台的完整測試 |
| 方向鍵、觸控、音量、播放狀態 | `candidate` | 虛擬接收端必須核對按鍵順序與狀態回報 |
| 配對、Keychain、重連、背景、WatchConnectivity | `candidate` | 另跑 `refactor`，除非只是文件或測試變更 |
| 大規模重構、非同步所有權、狀態機或協定框架 | `refactor` | 重構前與重構後使用同一個提交基準和同一支腳本 |
| TestFlight 或 Firebase 發佈 | `candidate` | 檢查簽章、版本號、商店狀態和未驗證限制。發佈動作仍是獨立授權關卡 |

## 如何留下證據

每次候選或重構驗證至少留下以下資料，放在 PR、提交正文或 `docs/verification.md` 的結果段落。

1. 受測提交，例如 `ee4de63`。
2. 實際命令，例如 `Tests/verify.sh candidate`。
3. 每個平台的通過數量和執行環境。
4. 虛擬接收端觀察到的關鍵結果，例如電源往返、方向鍵順序或音量回報。
5. 沒有驗到的範圍，例如實體手錶、實體電視、真實 Wi-Fi 或 App Store Connect 上傳。

單元測試數量不能當作涵蓋率。虛擬接收端只能證明 App 發出的協定事件，不能證明電視畫面一定移動。模擬器不能取代實體 Watch 的鎖定、背景喚起、錶冠手感或真實網路。

## TestFlight 候選的固定順序

1. 執行 `Tests/verify.sh candidate`。
2. 確認 `git status --short` 沒有未預期修改，並確認版本號同步。
3. 建立 Release 封存。核對主程式、手錶和兩個延伸功能的識別碼、版本、顯示名稱與簽章。若同版有多份封存，指定受測的完整路徑。
4. 查詢 App Store Connect 的建置版本與上傳紀錄。若已有建置版本、收件時間或處理中的上傳，追蹤原紀錄，避免重傳。若查無建置版本，且沒有上傳紀錄或所有紀錄都是 `AWAITING_UPLOAD` 且 `uploadedDate` 為空，先確認沒有其他上傳正在進行，再驗證封存。若有失敗紀錄，先查明原因。
5. 需要上傳時，先用已登入的 Xcode 帳號驗證封存。自動簽章可使用 [Apple 雲端管理的憑證](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/)，本機憑證清單無法單獨判定能否發佈。用 `xcodebuild -exportArchive`（匯出選項設為 `method=validation`）或 Organizer 驗證，成功後才上傳同一份封存。驗證失敗時先查帳號、鑰匙圈與簽章權限。
6. 保留上傳成功的封存及對應 dSYM。核對 Apple 收件、處理與外部測試狀態。確認 `IN_BETA_TESTING`、原親友群組、繁中測試說明和通知設定。實機是否已安裝新版要另外確認。

正式商店提交不是候選驗證的自動延伸。它還需要公開隱私政策、支援網址、商店資料、素材、資料安全聲明與實體裝置驗收，並需要另外的發布授權。

## 本次流程調整的依據

本專案最近一次 Build 34 驗證中，iPhone、iPad、Watch 測試約 46 秒，完整虛擬故障注入約 541.7 秒，樣本各 1 次。故障注入是高價值的重構證據，但不適合作為每次改動的預設路徑。GitHub CodeQL Swift 工作在本次等待超過 20 分鐘後仍未完成，因而取消。這是本輪觀察，不是所有 CI 執行時間的保證。

因此流程保留三個原則。日常修改要有秒級回饋。候選版本要覆蓋兩種行動平台和虛擬電視。高風險重構才支付完整故障與變異驗證的時間成本。

## 既有測試的來源

- [驗證入口](../Tests/verify.sh)
- [重構前後完整門檻](../Tests/verify-before-refactor.sh)
- [重構驗證細節](refactor-verification.md)
- [協定與實機證據](verification.md)
