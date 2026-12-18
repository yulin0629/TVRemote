# 重構前驗證

重構前後在相同環境執行 [完整檢查](../Tests/verify-before-refactor.sh)。日常修改可單跑受影響的測試。比對接收端收到的按鍵、目的地、配對次數及畫面狀態。測試數量無法代表這些行為的涵蓋率。

```sh
Tests/verify-before-refactor.sh
```

需要 Xcode、iPhone 17 與 iPad (A16) 模擬器、JDK 17、Node.js、Python 3.9 以上及[虛擬電視環境](verification.md#圓盤手勢與切換電視)。腳本遇到第一個失敗就停下。它會檢查 Git 相對 HEAD 的差異格式、Python 語法，接著執行以下測試。

| 風險 | 測試與通過條件 |
|---|---|
| 取消或中斷後意外重連 | [testLifecycle](../Tests/VirtualTV/Flow.swift) 在獨立 iPhone 模擬器輸錯碼、取消再回前景，控制連線仍為零。重試成功、背景恢復、冷啟動後，控制連線累計依序為 1、2、3，取得配對碼的次數保持 2。按 OK 後手動中斷，再回前景觀察 1.5 秒，沒有新連線，累計只收到一次 OK。 |
| 提早開放操作 | [testControlOrdering](../TVRemoteTests/ProtocolTests.swift) 直接餵給 Swift 控制工作階段協商、啟動及心跳三種訊息。窮舉長度五的 243 組順序並檢查每個前綴。必須先協商按鍵能力，再收到啟動訊息。另測沒有按鍵能力的回覆。 |
| 舊語音混進下一次搜尋 | 同檔的 testVoiceRetryIgnoresCancelledCapture 讓兩次搜尋使用相同的電視工作階段編號。前一次的音訊與中斷通知都不能影響本次。本次音訊須能送出，中斷後回到閒置。使用合成樣本。 |
| 切台後送錯目的地、按鍵漏送或重複 | [雙接收端流程](verification.md#圓盤手勢與切換電視) 解碼 Google TV 和三星的累計按鍵。七種故障須在指定斷言失敗。原版、延遲慣性但保留取消機制、還原版須通過。 |
| 測試沒攔住程式錯誤 | [變異測試](../Tests/mutation.py) 先跑各平台正常基準。Swift 變更配對碼檢查、按鍵動作、分框上限、滑動死區、語音回呼和啟動順序。Android 變更按鍵動作與慣性。每個變異都須出現指定測試及失敗原因。找不到替換點、建置失敗、未執行測試或變異仍通過，均停止檢查。 |
| 配對資料、播放或手勢回歸 | iPhone 與 iPad 各執行 [Swift 測試](../TVRemoteTests)，包含 Keychain、舊版資料、三星授權、同名裝置、播放狀態與音量。[Android 主機測試](../Android/test.sh) 驗證 Java 封包、文字、操作紀錄、轉向、慣性與節奏，未建置 APK。 |
| 回報內容外洩 | [回報服務測試](../Reports/worker.test.mjs) 以合成資料核對欄位限制、加密、竄改拒絕、限流及 14 天到期參數。只用本機替身，未送至雲端。 |

## 狀態與證據範圍

| 狀態轉移 | 有效條件與實作 |
|---|---|
| 配對 → 等待輸入 → 驗證 → 控制連線 | [Remote](../TVRemote/Remote.swift#L400) 驗證回覆順序。正確回覆 41 才寫入身分。起始連線還要通過[憑證比對](../TVRemote/Channel.swift#L68)及[按鍵協商](../TVRemote/Wire.swift#L206)。 |
| 取消 → 同台重試 | [金鑰產生完成](../TVRemote/Remote.swift#L324)須檢查取消。[通道關閉](../TVRemote/Channel.swift#L112)後不處理舊訊息。 |
| 進背景 → 離線 → 回前景 | [恢復規則](../TVRemote/Remote.swift#L217)區分連線中、已連線、等待恢復及手動中斷。只用已儲存的身分自動重連。 |
| 收音 → 停止 → 同編號重開 | [語音輸入](../TVRemote/VoiceSearch.swift#L83)核對本機請求代次及電視工作階段。 |

完整腳本不執行 Lean。單台 Google TV 模型把金鑰及通道取消抽象成遞增的代次，把握手和儲存成功視為事件前提。形式證明只涵蓋模型，未證明 Swift 與模型等價、網路最終恢復、跨裝置選擇或實際 Keychain 寫入。若修改上述條件，須重新對照實作。

[GitHub 工作流程](../.github/workflows/ios.yml) 只跑兩種模擬器的專案測試。另查當次提交的 CodeQL 結果。虛擬電視使用本機迴路，未驗證 Bonjour、SSDP、實體觸控、鎖定畫面與分享延伸功能、Android 實機、韌體、HDMI、音響、長時間資源消耗或 Netflix 原生播放狀態。效能比較須另固定裝置、網路與操作序列。
