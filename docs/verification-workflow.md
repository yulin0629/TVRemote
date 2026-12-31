# WhereMote 驗證流程

先找這次可能壞掉的使用者操作。迭代期間只驗那條路徑，發版前才檢查整個候選版本。虛擬電視可以核對收到什麼、送到哪一台。它無法證明實體電視會開機。

## 何時做哪些檢查

| 時機 | 檢查 | 失敗時的處理 |
| --- | --- | --- |
| 開發時，左移 | `Tests/verify.sh quick --plan` 預覽，再執行 `Tests/verify.sh quick`。看已暫存、未暫存、未追蹤與刪除的路徑。文件只檢查差異，翻譯核對語系和參數，回報服務只跑本機測試。選擇對應的 iPhone、Watch 或 Android 主機測試。 | 先重現最小失敗操作再修正。已提交的改動用 `--base <修改前提交>`，乾淨目錄選不到工作不代表測過產品。 |
| 行為修改，左移 | 對應的虛擬接收端案例，核對封包、次數、目的地和畫面。配對狀態機有改動才加 `lean Tests/Pairing.lean`。重大重構前後各跑一次 `Tests/verify.sh refactor`，含隔離故障注入、變異、各平台和回報服務。 | 錯台、未授權控制、配對或資料外洩等問題必須在發版前排除。若只改過介面，另看受影響的真實比例畫面。 |
| 提交後並行 | GitHub 以推送前版本或 PR 基準比對，未知基準及手動全跑。依相同規則挑平台，Android 資源會另建 APK，Watch 變更也驗 iOS 內嵌。安全掃描和 SonarQube 獨立執行。 | 追蹤受影響的工作，檢查失敗原因。行覆蓋率只供查找線索，不作為驗收門檻。 |
| 發版前 | iOS 按下方順序檢查。Android 用 `Tests/verify.sh android` 跑語系、主機測試與測試簽章 APK，另驗實際要交付的簽章與安裝。 | 不能用另一個平台或舊版結果放行。涉及實體裝置的關鍵行為要實測，缺少的證據須說明。 |
| 發版後，右移 | 查 Apple 收件與審查、更新後實際安裝、長時間待機、不同電視韌體、HDMI-CEC、真實 Wi-Fi 與手錶鎖定。只看測試者主動送出的回饋或診斷。 | 依版本與裝置重現問題，能重播的失敗補回本機案例。禁止把已上傳當作可下載或已安裝。 |

## 單獨驗一條操作

```sh
python3 -B Tests/VirtualTV/run.py --case pairing
python3 -B Tests/VirtualTV/run.py --case google-volume --case samsung-volume
python3 -B Tests/VirtualTV/run.py --case playback
python3 -B Tests/VirtualTV/run.py --case switching
python3 -B Tests/VirtualTV/run.py --case bravia-inputs --case bravia-native
python3 -B Tests/VirtualTV/run.py --case sony-wake --case bravia-power --case bravia-picker --case bravia-legacy
```

可重複指定 `--case`。省略時執行完整的 `baseline` 和 `lifecycle`。每次呼叫共用一個暫時模擬器，各案例獨立啟動接收端。單項適合迭代。`--all` 依序執行全部案例，遇到第一個失敗就停止，發版前的候選流程使用這個模式。只跑兩條時，三個 Sony 案例曾失效超過一週沒人發現。全部跑完約 20 分鐘。執行期間避免在同一台電腦跑其他模擬器測試，負載過高時各案例會明顯變慢，曾同時出現一次三星鎖定畫面案例漏收按鍵，原因未證實。故障注入模式只會先跑 `baseline` 和 `lifecycle`，不能代替 `--all`。

## TestFlight 候選

1. 確認版本號一致並提交。執行 `Tests/verify.sh candidate` 核對多語系、iPhone、iPad、Watch 與全部虛擬流程。任何一條失敗都不能封存。以 `--plan` 預覽，`--fresh` 強制重驗。使用 `TVREMOTE_IOS_DEVICE`、`TVREMOTE_IPAD_DEVICE`、`TVREMOTE_WATCH_DEVICE` 可指定模擬器名稱。
2. 檢視相對於上次發行版的差異、已知限制與結果。**先完成程式碼審查，再封存**。記下審查時的完整提交識別碼。修正後重跑候選和審查。
3. 執行 `Tests/verify.sh archive --reviewed <審查過的完整提交> --archive-path <新路徑.xcarchive>`。封存前後都會比對版本和證據。核對封存中的主程式、手錶、兩個延伸功能的識別碼、版本、顯示名稱與簽章。指令不會自動上傳。
4. 查詢 App Store Connect 的建置版本與上傳紀錄。若已有建置版本、收件時間或處理中的上傳，追蹤原紀錄，避免重傳。若查無建置版本，且沒有上傳紀錄或所有紀錄都是 `AWAITING_UPLOAD` 且 `uploadedDate` 為空，先確認沒有其他上傳正在進行，再驗證封存。若有失敗紀錄，先查明原因。
5. 需要上傳時，先用已登入的 Xcode 帳號驗證封存。自動簽章可使用 [Apple 雲端管理的憑證](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/)，本機憑證清單無法單獨判定能否發佈。用 `xcodebuild -exportArchive`（匯出選項設為 `method=validation`）或 Organizer 驗證，成功後才上傳同一份封存。驗證失敗時先查帳號、鑰匙圈與簽章權限。
6. 保留上傳成功的封存及對應 dSYM。核對 Apple 收件、處理與外部測試狀態。確認 `IN_BETA_TESTING`、原親友群組、繁中測試說明和通知設定。實機是否已安裝新版要另外確認。

正式商店提交不是候選驗證的自動延伸。它還需要公開隱私政策、支援網址、商店資料、素材、資料安全聲明與實體裝置驗收，並需要另外的發布授權。

本機證據存於 Git 工作目錄的私有中繼資料。只有對應來源與測試內容、工具、裝置及本機設定指紋相符的成功步驟能沿用。失敗或中斷須補跑。這是防止拿錯版本的檢查，無法證明審查品質。工具鏈、外部環境或裝置狀態有疑慮時使用 `--fresh`。它不會重建虛擬電視測試的[模擬器範本](verification.md#圓盤手勢與切換電視)，懷疑範本時要另外刪除。回報受測版本、命令、通過項目及未驗範圍，不留配對碼、憑證或使用者內容。

## 參考

- [重構前後驗收](refactor-verification.md)與[協定及實機證據](verification.md)
- [DORA 測試自動化](https://dora.dev/capabilities/test-automation/)與 [GitHub Actions 異動比對](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)
- [Apple 測試版狀態](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-build-status-and-metrics/)與[測試者回饋](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-tester-feedback/)
