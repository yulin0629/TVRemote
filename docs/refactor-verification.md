# 重構前後的驗證

日常與候選版本先依[驗證流程](verification-workflow.md)選擇層級。只有大型重構或高風險並行變更才執行這裡的完整檢查。重構前後在相同環境執行 [完整檢查](../Tests/verify-before-refactor.sh)。比對接收端收到的按鍵、目的地、配對次數及畫面狀態。測試數量無法代表這些行為的涵蓋率。

```sh
Tests/verify-before-refactor.sh
```

需要 Xcode、iPhone 17 與 iPad (A16) 模擬器、[Android 建置環境](../Android/README.md#建置)（含 ANDROID_HOME）、Node.js、Python 3.9 以上及[虛擬電視環境](verification.md#圓盤手勢與切換電視)。腳本遇到第一個失敗就停下。它會檢查 Git 相對 HEAD 的差異格式、Python 語法，接著執行以下測試。

## 如何比對兩版

先固定原版提交、模擬器型號及系統版本，再以同一個接收端和操作序列測試修改版。比較接收端解出的目的地、按鍵、按下與放開順序，以及重新啟動時的授權次數。若要量測連按節奏，使用接收端的單調時鐘。個別間隔受模擬器排程影響，無法推算實體電視的畫面延遲。

日常調整遙控行為時可單跑 `Tests/VirtualTV/run.py`。重構前後保留相同的操作和接收條件，兩版都必須通過。連按次數受排程影響，只比較方向、次數下限與放開事件。完整檢查才會額外修改暫存副本來注入故障。如果搬移程式碼導致找不到替換位置，先核對正常路徑，再更新故障注入位置。

| 風險 | 測試與通過條件 |
|---|---|
| 取消、換憑證或忘記後意外重連 | [testLifecycle](../Tests/VirtualTV/Flow.swift) 輸錯碼、取消再回前景後，控制連線為零。重試成功後在同位址換憑證，須停用 OK，接收端沒有新增控制連線或按鍵。換回原憑證、回前景及冷啟動後沿用配對。手動中斷後回前景觀察 1.5 秒沒有重連。忘記後重開再選，必須重新取得配對碼。 |
| 按鍵送錯或畫面與回報不同步 | Google TV 滑桿輕點不送鍵，加減鍵與雙向滑動各使音量 12 → 13 → 12，靜音再解除。比對畫面與接收端紀錄。另核對鍵盤文字、Netflix 捷徑及無播放資訊時的切換鍵。兩品牌都驗證返回、首頁、音量、靜音和輸入來源。三星另驗播放、暫停、音量往返及靜音回報。YouTube 在點擊前不得建立連線。確認兒童模式仍可送出播放、暫停和音量鍵，其他拒絕不誤判為兒童模式。重試後恢復進階控制，離開後收起。 |
| 鍵盤送到舊欄位 | [共用封包](../TVRemoteTests/Keyboard.tsv) 每行是電視訊息與輸入 a 的預期回覆，兩欄以 Tab 隔開。Swift 與 Java 各用同一個工作階段依序重播，比對完整回覆。包含連續批次、焦點優先、欄位更新、焦點清空和明確的零值。 |
| 換片後仍顯示原本的倍速 | 兩平台重複送出相同影片，再換片及送出舊影片回報。重複快照保留倍速，換片時清除。事件可能先收到倍速再收到 `nowPlaying`，此時只把同片的待處理值套用到快照；其他影片的回報不能覆蓋當前影片。布林值或不支援的格式不得變成有效倍速。Android 另跑下方模擬器檢查。 |
| 跳轉時套用舊狀態 | [Cast 狀態測試](../TVRemoteTests/ProtocolTests.swift) 注入舊位置、緩衝與到達目標的回報。30 → 31 → 30 秒不能把舊位置當成確認。換片後即使工作階段與片長相同，也要丟棄前一項的復原位置與未完成手勢。[模擬器手勢測試](../Tests/VirtualTV/Flow.swift) 另連本機 Cast 接收端，核對每次放手只送一次跳轉、方向正確且保留播放或暫停狀態。 |
| 提早開放操作 | [testControlOrdering](../TVRemoteTests/ProtocolTests.swift) 直接餵給 Swift 控制工作階段協商、啟動及心跳三種訊息。窮舉長度五的 243 組順序並檢查每個前綴。必須先協商按鍵能力，再收到啟動訊息。另測沒有按鍵能力的回覆。 |
| 舊語音混進下一次搜尋 | 同檔的 testVoiceRetryIgnoresCancelledCapture 讓兩次搜尋使用相同的電視工作階段編號。前一次的音訊與中斷通知都不能影響本次。本次音訊須能送出，中斷後回到閒置。使用合成樣本。 |
| 切台後送錯目的地、按鍵漏送或重複 | [雙接收端流程](verification.md#圓盤手勢與切換電視) 解碼 Google TV 和三星的累計按鍵。七種故障須在指定斷言失敗。原版、延遲慣性但保留取消機制、還原版須通過。 |
| 測試沒攔住程式錯誤 | [變異測試](../Tests/mutation.py) 先跑各平台正常基準。Swift 變更配對碼檢查、按鍵動作、分框上限、滑動死區、語音回呼和啟動順序。Android 變更按鍵動作與慣性。每個變異都須出現指定測試及失敗原因。找不到替換點、建置失敗、未執行測試或變異仍通過，均停止檢查。 |
| 配對資料、播放或手勢回歸 | iPhone 與 iPad 各執行 [Swift 測試](../TVRemoteTests)。[Android 檢查](../Android/test.sh) 先驗證 Java 封包、文字、操作紀錄、轉向、慣性與節奏，再建置完整 APK 並驗證簽章與 classes.dex。 |
| 按鍵回報無法送出 | 在 Mac 執行 `node --test Reports/worker.test.mjs`。用實際的 Swift 按鍵和事件產生每種操作紀錄，逐筆交給本機收件服務的格式檢查。這不會讀取裝置紀錄或連到雲端。 |
| 回報內容外洩 | [回報服務測試](../Reports/worker.test.mjs) 以合成資料核對欄位限制、加密、竄改拒絕、限流及 14 天到期參數。只用本機替身，未送至雲端。 |

## 狀態與證據範圍

| 狀態轉移 | 有效條件與實作 |
|---|---|
| 配對 → 等待輸入 → 驗證 → 控制連線 | [PairingHandshake](../TVRemote/PairingHandshake.swift) 檢查回覆順序。送出證明且收到回覆 41 後，[Remote](../TVRemote/Remote.swift) 才寫入身分。起始連線還要通過[憑證比對](../TVRemote/Channel.swift)及[按鍵協商](../TVRemote/Wire.swift)。 |
| 取消 → 同台重試 | [金鑰產生完成](../TVRemote/Remote.swift)須檢查取消。[通道關閉](../TVRemote/Channel.swift)後不處理舊訊息。 |
| 進背景 → 離線 → 回前景 | [恢復規則](../TVRemote/Remote.swift) 區分連線中、已連線、等待恢復及手動中斷。只用已儲存的身分自動重連。忘記裝置時，Remote 先取消待處理的重連，再由 [PairedDevices](../TVRemote/PairedDevices.swift) 清除該裝置的本機配對。 |
| 拖曳 → 等待回報 → 確認或換片 | [送出前](../TVRemote/CastPlayback.swift)比對工作階段和片長。[處理回報](../TVRemote/CastPlayback.swift)時，舊位置或同片緩衝不能冒充已抵達目標。 |
| 收音 → 停止 → 同編號重開 | [語音輸入](../TVRemote/VoiceSearch.swift)核對本機請求代次及電視工作階段。 |

## 依修改範圍額外執行

- 變更 Google TV 配對時，另執行 `lean Tests/Pairing.lean`（已用 Lean 4.37.1 驗證）。[模型](../Tests/Pairing.lean) 限單一 TLS 連線，假設封包版本、狀態與本機證明已驗證。任意長度的事件序列中，只有依序收到 11、20、31，送出證明，再收到 41 才能完成。取消、重送或亂序都不能完成。Swift 的 `testPairingRefusesEarlyOrReplayedApproval` 對照實作。模型未涵蓋金鑰、非同步取消競爭或 Swift 與 Lean 的等價性。
- 變更 Android 播放或重連時，在專用模擬器執行 [check-speed.sh](../Android/tests/check-speed.sh)。檢查播放工作階段、直播、廣告、換片、重試和舊連線失效。測試直接觸發重試回呼，未量測排程時間。另在隔離的接收端中斷 Cast，保持 Google TV 遙控連線，確認播放資訊能恢復。切台或中斷後，先前的重試不得搶回連線。
- 變更裝置儲存時，使用已配對環境的暫時複本或專用測試裝置。覆蓋安裝後冷啟動兩次，檢查是否無須配對即可讀到電視狀態。刪除一台虛擬裝置後重開，其他配對仍須有效。

[GitHub 工作流程](../.github/workflows/ios.yml) 依異動選擇 Ubuntu 的 Android、驗證工具、語系或診斷服務檢查，以及 macOS 的 iPhone 或 Watch 測試。iPad 留在本機候選驗收。虛擬電視及變異測試留在本機完整檢查。另查當次提交的 CodeQL 結果。

虛擬電視使用本機迴路，未驗證 Bonjour、SSDP、實體觸控、鎖定畫面與分享延伸功能、Android 實機、韌體、Sony 實體 HDMI、音響、長時間資源消耗或 Netflix 原生播放狀態。虛擬接收端可另驗[HDMI 按鍵、Sony 授權與來源回報](verification.md#sony-bravia-的-hdmi-切換)。效能比較須另固定裝置、網路與操作序列。
