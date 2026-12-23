# 架構與驗證

開始任何架構重構前，先執行[重構前驗證門檻](refactor-verification.md)。它會固定目前版本的可觀察行為，重構後必須用同一支腳本重跑比較。

## 程式碼分工

| 行為 | iPhone 與 iPad | Android |
|---|---|---|
| 管理電視與恢復連線 | [PairedDevices](../TVRemote/PairedDevices.swift) 管理配對清單和延伸功能授權。[Remote](../TVRemote/Remote.swift) 同步啟動重連與搜尋。[TVLibrary](../TVRemote/TVLibrary.swift) 比對附近裝置。 | [TVLibrary](../Android/app/src/main/java/tw/yician/tvremote/TVLibrary.java) 讀寫配對索引及名稱。[DevicePicker](../Android/app/src/main/java/tw/yician/tvremote/DevicePicker.java) 負責選單。 |
| 配對與按鍵 | [Remote](../TVRemote/Remote.swift) 管理目前連線和輸入。[PairingHandshake](../TVRemote/PairingHandshake.swift) 判定下一個合法回覆。 | [Remote](../Android/app/src/main/java/tw/yician/tvremote/Remote.java) 管理連線、送出佇列和 Cast 重試。鍵盤計數器由 Wire.Keyboard 同步。 |
| YouTube | [YouTubeLounge](../TVRemote/YouTubeLounge.swift) 維護工作階段，YouTubeSheet 顯示控制項。 | [Lounge](../Android/app/src/main/java/tw/yician/tvremote/Lounge.java) 處理網路和影片狀態。[LoungePanel](../Android/app/src/main/java/tw/yician/tvremote/LoungePanel.java) 更新面板及操作列。 |

[RemoteView](../TVRemote/TVRemoteApp.swift) 只在裝置上保存[介面偏好](../TVRemote/RemoteLayout.swift)。經典與動態共用 Remote、[方向圓盤](../TVRemote/DirectionPad.swift)與[音量手勢](../TVRemote/VolumePanel.swift)。[播放畫面](../TVRemote/PlaybackScene.swift) 在拖曳時保留起點和影片識別。[CastPlayback](../TVRemote/CastPlayback.swift) 核對接收端、工作階段、片長、可用的內容與清單項目識別，以及回報時效。換片、斷線或失去跳轉能力會清除復原位置。

## 語言與配對

用 [資源檢查](../Tests/check-localizations.py) 比對 Apple 和 Android 的語言清單、名稱、鍵值與格式參數。檢查包含區域網路和麥克風用途，會在本機驗證和 GitHub 檢查執行。技術報告沿用伺服器的固定繁體中文詞彙。資源齊全無法保證每一句都通順。

虛擬電視測試會從英文的離線說明與回報預覽切回繁體中文配對，再用阿拉伯文重啟，檢查左右鍵、音量加減的實際位置和接收順序。重連測試另涵蓋改名、連接埠變動、授權鎖定的房間與忘記裝置。只有實際連線通過身分核對後才更新位址。搜尋結果只用來找候選位址。

## Sony BRAVIA 的 HDMI 切換

iPhone 和 iPad 的「更多」共用 [SonyInputs](../TVRemote/SonyInput.swift)。開發時執行 `python3 -B Tests/VirtualTV/run.py --case bravia-inputs --case bravia-native`。這兩條路徑使用隔離接收端，不會在實體電視上切換訊號。

| 操作 | 可驗證的行為 |
| --- | --- |
| 展開「更多」 | 只在已配對的 Remote v2 回報 Sony 且能核對私人 IPv4 時查詢。若主連線是 IPv6，先在對應的 IPv4 核對同一張電視憑證。拿不到輸入埠清單時，改查電視支援的遙控鍵。只列出明確回報的 HDMI 1–4，纜線連接狀態不當成目前來源。 |
| 未另行啟用 Sony HDMI | 每次點號碼只送一次 [Android TV 直選鍵](https://developer.android.com/reference/android/view/KeyEvent#KEYCODE_TV_INPUT_HDMI_2)（243–246）。選單鍵維持 178，三星維持 KEY_SOURCE。未回報輸入埠或直選鍵時只顯示選單。 |
| 首次啟用 | 使用者確認後才向電視送出 `actRegister`。按取消不註冊。輸錯 PIN 不重送，每次重新申請都等電視顯示新碼。四位數 PIN 不寫入鑰匙圈。授權綁定目前這份手機與電視配對，和 Google TV 的六碼配對分開。 |
| 已啟用 | 點號碼只送一次 [setPlayContent](https://pro-bravia.sony.net/remote-display-control/rest-api/guide/)，再讀 [getPlayingContentInfo](https://pro-bravia.sony.net/remote-display-control/rest-api/reference/)。僅用明確的 HDMI URI 標記來源。當下沒有來源時可重查，回覆不同來源就保留實際回報並提示未確認。拒絕重新導向，授權失效不自動改送按鍵。關閉面板、待機或離線會中止該次工作。 |

**實機邊界**　KD-65X8500D 在開機時曾對輸入埠查詢回覆 HTTP 500，仍列出 Hdmi1–4 遙控鍵。這只能確認電視公布這些鍵。現場驗收需用已配對的手機選 HDMI 2，核對實際畫面及可取得的來源回報。只看到送出成功、已連線或偵測到 HDMI 2 的線材，都不能判定通過。

## 已配對 Sony 的網路開機

執行 `python3 -B Tests/VirtualTV/run.py --case sony-wake --case bravia-power --case bravia-picker --case bravia-legacy`。測試用合成網路介面和虛擬接收端，核對電源操作的連線次數與完整指令順序。

- 既有配對只取得 IPv4 時，App 不猜測網卡位址或遠端啟動設定。開機逾時後，用電視電源鍵開機並點「重連」。重新取得完整位址且憑證相符後，即使清單顯示「目前未搜尋到」，下一次仍能喚醒虛擬電視。全程只有一次配對。
- 保留搜尋結果，關閉遙控服務。已配對的 Sony 在一般連線逾時前後都要能從清單按「開機」。點名稱、打開清單和逾時都不會送喚醒封包。回報已開機時收起開機鍵，回報待機時可從同一列再開機。未配對的電視不顯示開機鍵。
- 離線時，自動重連不應喚醒電視。手動按開機後，接收端收到正確的單播封包才恢復服務。首次握手若回報待機，App 送一次開機鍵。重開 App 不重送。
- 一般 Sony 已連線且回報待機時，App 先送一次開機鍵。接收端保持連線但不回覆。App 不應在 0.85 秒就報錯，等 2.5 秒仍無回覆才嘗試單播並重連。接收端在新連線回報開機後，遙控器才恢復操作。重連不補送按鍵。
- BRAVIA 4K 2015 的虛擬接收端會丟棄第一個單播封包，也會忽略開機鍵（224）。若 3 秒後仍未驗證連線，App 可再送一次單播，使用前次連線時確認的區網位址連回原裝置。這個位址只用於連線，接收端仍須通過原本的憑證核對。App 按下「開機」後另建已配對連線，在新連線確認廠牌、型號、電源能力和待機回報，等 200 毫秒接收可能緊接而來的狀態更新。仍在待機才送一次電源切換鍵（26）。電視已開、回報在等待時變成開機、無法確認電源或取消操作時，都不能送切換鍵。
- 同一機型按關機時也會先查詢，不會送網路喚醒封包。若另一支遙控器已關機或接收端更換憑證，不送電源鍵。
- 虛擬接收端開機後刻意不回報。App 等 5 秒仍無回報，須提示尚未確認。使用者再按開機，App 應先重新讀取。新連線若回報電視已開，原按鍵不能重送。

正式版只在已驗證的 Remote v2 連線上，比對同一台電視的 Bonjour 位址。若只有一個區域網路 IPv4 和一個能還原的 [Modified EUI-64](https://www.rfc-editor.org/rfc/rfc4291#appendix-A) 網卡位址，才記下單播目標。它與原本的伺服器憑證綁定。送出時在直接相連的私人子網內檢查目標，沿用現有 /24 至 /30 的範圍。不從電視名稱猜網卡位址。只有經驗證的 Sony 回報機型為 BRAVIA 4K 2015 時才使用上述例外。其他機型保留原本的開機鍵。無法辨識的非空電源回報不得視為待機。

此測試無法證明特定韌體支援單播、路由器仍保有位址對應或實體螢幕已亮。確認 [Sony 遠端啟動設定](https://www.sony.com.tw/zh/electronics/support/articles/00032613) 後，須在同一個網路實測待機及回報。開機前後要核對同一台電視，連線成功不能單獨證明電源狀態。短待機時保留 App 的連線。長待機時先關閉 App，避免持續查詢喚醒網路。兩種情境均須比對實際畫面和電源回報。若其他遙控器在最後一次回報後剛好切換電源，協定無法保證兩次操作互斥。

## 圓盤手勢與切換電視

在 Mac 上準備 Xcode、iPhone 16 模擬器執行環境、Python 3、Node.js 與 npm。已驗證的組合為 Xcode 27.3、iOS 27.3、Python 3.14 和 Node.js 26。從專案根目錄執行以下指令。

```sh
Tests/VirtualTV/run.py
```

改動手勢、送鍵或測試本身時，可執行 `Tests/VirtualTV/run.py --verify-faults`。它在暫存副本逐一注入 OK 漏送、重送、送錯台、短按重送、滑動誤送 OK、長按漏放和慣性跨台。只有 Xcode 在預期的按鍵檢查回報對應差異才算抓到故障。正常版本與還原後的版本都必須通過。完整重構前門檻另會執行 `python3 Tests/mutation.py`，確認測試能殺掉關鍵協定與手勢的故意錯誤。

[執行腳本](../Tests/VirtualTV/run.py) 在暫存目錄使用 XcodeGen 產生測試專案。找不到 XcodeGen 時，腳本會下載 2.49.1 並核對 SHA-256。npm 依鎖定版本安裝 ws。請預留本機 6466、6467、8002、8009、8080、9197、18217 七個 TCP 連接埠及 UDP 18218。每次執行會從範本複製專用模擬器，測完移除。範本 `virtual-tv-template-*` 會保留，已跑完首次開機的背景工作，從未安裝 App。Xcode、模擬器執行環境、機型或範本步驟改變時自動重建，約多花五分鐘。懷疑範本狀態時，用 `xcrun simctl delete <範本名稱>` 刪除，下次執行會重建。各案例使用不同的 App 識別碼。正常路徑另跑一次[配對與背景恢復測試](refactor-verification.md)，讀取模擬電視的配對碼發出次數及控制連線次數。測試副本將搜尋範圍限於本機，略過 Bonjour、SSDP 和區域網路位址限制。YouTube 連線及標題查詢也限定在測試副本的本機接收端，測試用識別資訊不會送到 YouTube。

| [畫面操作](../Tests/VirtualTV/Flow.swift) | [接收端](../Tests/VirtualTV/receivers.mjs)應觀察到的結果 |
|---|---|
| 首次配對 Google TV | 驗證六碼配對證明及控制連線的客戶端憑證，沒有按鍵 |
| 從經典切到動態再切回 | 離線重啟保留偏好。連線中切換不新增配對、連線或按鍵。輕點播放中央不送鍵。「方向鍵」切到圓盤後，點右和 OK 各送一次。切回播放器後，切換鍵、播放與音量位置不變。切回經典版的按鍵位置也不變。 |
| Google TV 重新連線後拖曳影片進度 | 透過本機 Cast TLS 接收端驗證時間尺雙向微調、復原和進度條大幅跳轉。每次放手只收到一筆對應的 `SEEK`，保留播放狀態和音量。切到不可跳轉的直播後收起時間尺與復原鍵，恢復圓盤。 |
| YouTube 播放中直接操作 | 選「直接顯示」前不建立 Lounge 工作階段。選擇後讀回測試用的字幕語言、倍速與待播數量。 |
| 切到 Samsung，按一次 OK | 首次核發權杖，只新增一筆 `Samsung Click KEY_ENTER` |
| 切回 Google TV，按一次 OK | 沿用原憑證，只新增一筆 `Google 23 3` |
| 再切到 Samsung，按一次 OK | 帶回原權杖，只新增一筆 `Samsung Click KEY_ENTER` |
| Samsung 音量加減和靜音切換 | 模擬電視只在收到相符的按鍵後更新音量。畫面讀回 11 → 12 → 11、靜音、取消靜音。切回 Google TV 時只顯示其 12／25。 |
| Samsung 開啟 YouTube 設定 | 點擊前沒有連向 Lounge。兒童模式下不顯示倍速或待播清單。面板送出暫停、播放、音量減和音量加，確認接收順序與音量 11 → 10 → 11。關閉再開啟時，只有拒絕訊息則顯示一般說明。手動重試後顯示倍速及自動播放。按首頁離開 YouTube 時收起入口。 |

每次等到目標名稱正確且 OK 可用，檢查兩台累計收到的按鍵，再點一下 OK。一秒後及 App 結束後核對紀錄。首次連上 Samsung 及切回 Google TV 時，各做以下操作，再切到另一台。

| [圓盤操作](../TVRemote/DirectionPad.swift) | 接收條件 |
|---|---|
| 依序短按上、下、左、右 | 每次只新增一筆同方向短按 |
| 原地按住左鍵再放開 | 至少兩筆向左短按，放手後停止 |
| 從 OK 起滑向上 | 至少一筆向上短按，不能混入 OK 或其他按鍵 |
| 從 OK 滑到底部邊緣，停住再放開 | 向下短按後，恰好一組同方向的按下和放開。Samsung 為 `Press`、`Release`，Google TV 為動作 1、2 |
| 從 OK 向右甩動後切台 | 只允許原電視收到向右短按，下一台按 OK 前不得收到方向鍵 |

[慣性](../TVRemote/Remote.swift#L26) 可能在選單開啟前就結束。故障驗證另用兩個相同時序的副本，讓一步向右的慣性等到另一台連線。[開啟選單](../TVRemote/TVRemoteApp.swift) 或[中斷連線](../TVRemote/Remote.swift#L215) 應取消這一步。`queued` 保留取消機制，必須通過。`leak` 故意略過取消，必須抓到另一台收到向右指令。故障副本把慣性延遲到 1.5 秒，兩者都在切台完成後觀察 550 毫秒再按 OK，避免 OK 本身取消慣性。

狀態轉移的所有權集中在 [RemoteInputCoordinator](../TVRemote/Remote.swift#L5)：

| 狀態 | 事件 | 必須成立的條件 |
|---|---|---|
| 閒置 | `tap` | 只送一個 `.tap`，不建立背景工作 |
| 慣性執行 | `coast` | 最多送兩個方向短按，下一步前仍須在線 |
| 長按中 | `beginHold` | 先送 `.longStart`，同一方向不可重入 |
| 長按中 | `endHold` 或六秒逾時 | 取消計時器並送恰好一個 `.longEnd` |
| 任一輸入狀態 | `stopDrift` | 取消慣性任務，之後不能再送慣性按鍵 |

`Remote` 只負責連線狀態、目前電視和協定傳送。協調器只透過「是否在線」、「導航間隔」和「送出按鍵」三個閉包接觸它，沒有持有電視、通道或 UI 狀態。這個邊界讓切台、斷線和手勢可以分開驗證，也避免長按計時器留在連線管理邏輯裡。

測試限定主畫面到本機接收端。方向鍵沒有逐格回報，無法確認電視焦點實際移動幾格。範圍不含觀察期外的延遲、鎖定畫面、Android、實際搜尋、電視韌體和 HDMI。重構搜尋或送鍵時，須核對腳本的替換位置。

## 選擇電視

iOS 第 29 版以實際連線決定第一列和勾號。重新搜尋會清空附近裝置，仍連線的電視不會變成離線或重複出現。未搜尋到的配對紀錄留在清單下方。

- iPhone 14 Pro 與 iPad Pro 11 吋模擬器各通過 35 項測試，並各跑一輪雙接收端操作。驗證連線協助、搜尋、配對、切換、取消重新配對、改名、左滑與忘記裝置，重開後確認權杖重用與移除結果。
- iPhone 模擬器另跑一輪無搜尋結果的情境。從「手動輸入 IP」連線，重新搜尋仍顯示「已連線」。中斷後顯示「目前未搜尋到」，點選可重連並送出 OK。
- 操作測試使用本機隔離的 Google TV 和三星 TLS 接收端。未測試實體手機、電視或個人熱點。

## 忘記已配對的電視

以儲存的裝置識別碼區分配對，不依自訂名稱刪除。iOS 更新本機清單、分享目的地和鑰匙圈，清掉舊版的 lastTV，並結束該台電視的鎖定畫面遙控。Android 移除該筆 Google TV 的 Keystore 金鑰或三星的加密權杖，保留供其他三星裝置使用的共用加密金鑰。兩平台皆保留附近裝置的搜尋結果。

- iOS 第 28 版在 iPhone 14 Pro 與 iPad Pro 11 吋模擬器各通過 34 項測試。兩台各以隔離的 Google TV 和三星 TLS 接收端跑一輪配對管理。驗證改名、左滑取消、忘記另一台後繼續送出 OK、忘記使用中的電視、重開保持離線。再選取時，Google TV 重新要求配對碼，三星收到未附舊權杖的授權要求。
- iPhone 模擬器另在測試副本啟用鎖定畫面遙控，忘記電視時檢查鑰匙圈憑證、鎖定畫面授權和分享目的地均已清除。
- Android 第 5 版以已簽署的 APK 在 Android 15 手機模擬器跑一輪雙接收端測試，涵蓋未搜尋到的裝置、改名、左滑取消、刪除、重啟、重連和重新配對。以上測試未操作實體電視，也未驗證實體手機的鎖定畫面。

## 三星 Tizen 的連線與驗證

[Swift 實作](../TVRemote/Samsung.swift) 與 [Android 實作](../Android/app/src/main/java/tw/yician/tvremote/Samsung.java) 共用既有遙控操作，按鍵改走三星的本機 WebSocket 服務。協定參考 [SamsungTVWS](https://github.com/xchwarze/samsung-tv-ws-api)。App 不需要在電視端安裝配套程式。

- iOS 保留 Bonjour 的三星 AirPlay 廣播。尚未配對、上次的電視未及時回應、開啟電視清單或點「重新搜尋」時，[SamsungSearch](../TVRemote/SamsungSearch.swift) 也會尋找未廣播 AirPlay 的機型。需允許[區域網路存取](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)。手機提供熱點時，系統須讓 App 看見該介面且允許與連入的裝置通訊。
- 額外搜尋限定直接連接的私人 IPv4 子網，排除本機、網路位址、廣播、點對點及迴路介面。優先使用小型子網，每次最多兩個介面。/28 到 /30 的網段直接查詢三星 HTTPS 遙控能力，每個介面最多 13 個其他位址，同時最多 4 個請求，單次要求的逾時設定為 1.5 秒。/24 到 /27 的網段以 [UPnP 單播 M-SEARCH](https://upnp.org/specs/arch/UPnP-arch-DeviceArchitecture-v1.1.pdf#page=32) 查詢 MediaRenderer 與 DIAL，僅接受已詢問的位址和符合三星與服務類型的標頭。忽略回覆內的網址，只查回覆來源，最多 8 台。同一台電視只顯示一次。
- 搜尋不會傳送授權資料或按鍵。已在進行的搜尋會供清單共用。App 進入背景時取消搜尋。兩平台皆可手動輸入區網 IPv4。
- [Android 的三星搜尋](../Android/app/src/main/java/tw/yician/tvremote/Discovery.java) 每輪以 SSDP 群播查詢 MediaRenderer 和 DIAL，共兩輪。只接受區網來源、三星伺服器標頭與相符的服務類型。忽略回覆內的網址，同一位址只做一次 HTTPS 裝置辨識。
- Android 15 模擬器以測試副本將 SSDP 目的地指向本機虛擬電視。原先遇到只回 DIAL 的電視時，選單沒有這台電視。修正後只回 DIAL、只回 MediaRenderer、兩項都重複回覆三種情境各顯示一台，接收端各收到一次辨識請求。非三星回覆未觸發辨識。這四種情境各測一次，沒有驗證實體 Wi-Fi 群播或真機連線。
- 使用 HTTPS 的 8002 連接埠讀取裝置識別碼和遙控能力。首次授權須在電視上允許。只在收到有效的連線回覆後儲存權杖與憑證，日後先比對裝置識別碼和憑證再送出權杖。iOS 存於本機鑰匙圈，Android 使用 Android Keystore 保護的 AES-GCM 金鑰加密。權杖不放進診斷、分享或 Google TV 配對資料。
- [三星狀態讀取](../TVRemote/SamsungStatus.swift)只在加密遙控完成授權後啟動。對同一私人 IPv4 位址的 9197 連接埠讀取 UPnP RenderingControl 範圍、音量與靜音，對 8080 讀取 DIAL 的 YouTube 狀態。這些區網 HTTP 查詢不含遙控權杖，不接受重新導向，不改動電視。音量操作仍使用已授權的 WebSocket。每份 XML 上限 64 KiB，超出範圍的數值和不完整的回覆不作為有效狀態。斷線或切換電視時取消查詢。
- 在一台 Samsung 7 Series 55 吋實機上，iPhone 第 29 版已連線。Mac 以新版的 Swift 讀取程式取得音量上限 100、目前音量及靜音狀態。另在同一台電視用 DIAL 提供的識別資訊連到 YouTube，曾讀到倍速、字幕、自動播放與待播清單，另一次在 YouTube Kids 收到拒絕。第 32 版的 Swift 程式在 Mac 上連到同一台電視，辨識出兒童模式。未變更帳戶或播放內容，未驗證該機型能否接受所有控制指令。
- iOS 只在同一連線的唯一 `LOUNGE_SCREEN` 回報 `TVHTML5_FOR_KIDS`，且 `loungeScreenDisconnected` 原因為 `crayolaUnsupported` 時顯示兒童模式。其他遙控器的標記、多個螢幕或只有拒絕原因，都不能用來判定。重新偵測時清除上次的狀態。
- iOS 第 25 版與 Android 第 4 版。iPhone 14 Pro、iPad Pro 11 吋和 Android 15 模擬器各用隔離的 TLS 接收端完成手動配對、15 種按鍵及重啟重連。iPhone 和 Android 換成相同識別碼、不同憑證的接收端後，均在 WebSocket 交握前停止。iPhone 另測拒絕授權，重啟未自行配對。iPhone 與 iPad 各通過 30 項專案測試。
- 實體 QB65C 在個人熱點曾回覆 Mac 的 MediaRenderer 查詢，另一次連續 5 輪查詢 MediaRenderer、DIAL 和 RenderingControl 都只收到 DIAL。即使 Mac 收到 DIAL，同一網路的 iPhone 模擬器也可能收不到單播回覆。此時直接查詢三星 HTTPS 服務仍可讀取型號與遙控能力。
- 第 27 版使用與專案相同的搜尋和連線程式碼，iPhone 14 Pro 與 iPad Pro 11 吋模擬器從空白清單開始，不預填 IP，也不模擬 Bonjour 廣播。兩者都自動找到一台實體 QB65C，重新搜尋仍只有一筆。點選後電視顯示授權提示。這次未在期限內完成電視授權，無法確認實機按鍵效果。提供熱點的實體 iPhone 曾在第 25 版手動連線成功，尚未驗證第 27 版的熱點主機端自動搜尋。
- 第 27 版在上述兩台模擬器各通過 33 項專案測試。隔離測試另外讓接收端只回覆 DIAL，同時提供非三星及重複的三星紀錄。驗證開啟清單、重新搜尋、同一台電視去重、點選後配對、15 種按鍵及重啟後重連。測試使用本機迴路，不能代表所有實體網路或機型。

## Google TV 從按鍵到電視

[主畫面](../TVRemote/TVRemoteApp.swift) 和 [裝置與鍵盤面板](../TVRemote/Sheets.swift) 只透過 [Remote](../TVRemote/Remote.swift) 操作連線。[Discovery](../TVRemote/Discovery.swift) 解析 Bonjour 服務 `_androidtvremote2._tcp`，手動連線接受 IPv4 或 IPv6。[Channel](../TVRemote/Channel.swift) 管理雙向 TLS 與收發，[Wire](../TVRemote/Wire.swift) 處理變長整數、訊息分框、配對證明與控制封包。

iOS App 使用系統框架。測試封包以 [androidtvremote2 0.3.3](https://github.com/tronikos/androidtvremote2)（Apache-2.0）獨立比對，App 未連結此 Python 套件。

| 狀態與事件 | 下一步與必須成立的條件 |
| --- | --- |
| 未連線 → 選取電視 | 有既存身分時驗證電視憑證。只有使用者主動選取或重新配對才啟動新配對，冷啟動不主動要求配對碼。 |
| 配對中 → 取消／重試 | 背景產生 RSA 金鑰。斷線即取消等待中的工作，即使重試同一台，舊結果也不能開連線或中止新嘗試。 |
| 等待配對碼 → 驗證 | 透過 TCP 6467 協商，輸入限時 120 秒。先使用雙方公鑰和配對碼核對證明。電視確認成功後才替換鑰匙圈紀錄。 |
| 連線中 → 已連線 | 控制通道使用 Bonjour 回報的連接埠，手動連線預設 TCP 6466。確認憑證、協商按鍵能力並收到啟動訊息才啟用操作。 |
| 已連線 → 中斷／背景 | 關閉通道、清除控制狀態和靜音顯示。進背景前若已連線或正在連線，回前景時嘗試重連。連線失敗可手動重試。 |
| 已配對電視 → 連線失敗 → 再次回到前景 | 再次優先尋找附近已配對的電視。使用者主動中斷或取消時不自動重試。重連失敗只收起目標電視的鎖定畫面卡片，授權和控制中心按鈕保留。 |

[RemoteIdentity](../TVRemote/Identity.swift) 將私鑰、用戶端憑證與固定的電視憑證存入本機 Keychain，限制本機解鎖後存取。[TVLibrary](../TVRemote/TVLibrary.swift) 從舊的 lastTV 匯入最近一台，之後記錄連線成功的電視和本機別名。依附近的搜尋結果排序，不讀 Wi-Fi 名稱。iOS 優先比對已知的主機。若沒有符合的主機，只有儲存紀錄和 Bonjour 結果各有一台同名電視時，才嘗試用原有配對連到新位址。通過憑證核對並收到開始訊息才更新位址。原有鑰匙圈識別碼與別名不變。診斷時勿保存配對碼、金鑰或使用者輸入內容。

## 鎖定畫面與分享

[QuickAccess](../TVRemote/QuickAccess.swift) 只在使用者對這台電視啟用後建立本機鑰匙圈副本，保護類別為 [AfterFirstUnlockThisDeviceOnly](https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly)。即時動態只保存顯示名稱、按鍵能力、工作階段識別及到期時間，沒有配對金鑰或片名。使用 [LiveActivityIntent](https://developer.apple.com/documentation/appintents/liveactivityintent) 在主程式處理按鍵，送出前再確認授權未變。

| 事件 | 必須成立的條件 |
| --- | --- |
| 啟用 | 同意綁定單一電視，持續到使用者關閉、重新配對或忘記。第 42 版以前的 8 小時授權不延長，回到前景時清除。 |
| App 連上已同意的電視 | 核對憑證後才寫入副本並放上即時動態。剩不到 7 小時的卡片換成新的。 |
| 連到另一台 | 對方連線成功後才刪除原本的副本和卡片。沒連上時，原本那台仍可控制。連回已同意的電視就恢復，不再詢問。 |
| 手動中斷 | 立即刪除副本和卡片。 |
| 刪除 App 後重裝 | 鑰匙圈可能留下副本，同意紀錄不會。沒有同意紀錄的副本不能送出按鍵，回到前景時清除。 |
| 即時動態結束 | 只收起卡片。控制中心的按鈕仍可用，因為授權不依附卡片。 |
| 連按 | 最多排 6 個，共用一條連線依序送出。前一個失敗時，後面排隊的全部取消，不補送。授權結束時立即放棄等待中的按鍵，不影響下一台。 |

執行 `python3 -B Tests/VirtualTV/run.py --case lock-screen --case lock-consent --case shortcuts --case share`。`lock-screen` 在模擬器真正鎖屏後操作即時動態，核對接收端依序收到暫停、播放和四連按音量，並驗證換台、重開與關閉。模擬器沒有密碼，無法證明實機鎖定時免驗證。`lock-consent` 核對切換失敗時原本那台仍可控制，並以清空的同意紀錄模擬重裝後連線。沒有真的刪除 App。連線前的按鍵由單元測試核對。`shortcuts` 核對常用 App 只在電視回報開過後的下次連線出現，並依電視分開記錄。`share` 從 Safari 分享影片，核對上次的電視不在時改選附近那台並送達。

[分享延伸功能](../Share/ShareViewController.swift) 透過主程式的預設鑰匙圈群組取得已配對目的地。只接受單一 YouTube 影片，重建標準網址，捨棄其他文字、追蹤與清單參數。使用 [PairedCommand](../TVRemote/PairedCommand.swift) 建立單次雙向 TLS 連線。不能在延伸功能配對或切換至另一台重試。播放使用 Remote 的 App Link，加入清單使用既有 Cast／Lounge 工作階段。

## 播放狀態與時間軸

[CastPlayback](../TVRemote/CastPlayback.swift) 只在遙控連線驗證成功後使用。Discovery 比對兩個 Bonjour 服務的位址。若 Remote 使用區域連結 IPv6，Cast 可能只公布其他位址，這時以兩份位址清單的交集配對。連線仍使用已配對遙控通道的實際對端位址與 TCP 8009，檢查 Cast 自簽憑證名稱是否符合服務宣告的 UUID。這項比對不能取代完整的 Cast 裝置憑證鏈驗證，請在可信任的區域網路使用。

Cast 連線不啟動投放，也不傳送媒體網址。透過 [Cast 媒體訊息](https://developers.google.com/cast/docs/media/messages) 追蹤既有工作階段。電視回報播放中或已暫停才顯示對應操作。時間軸還需要可跳轉的非直播內容、有效片長與目前位置。拖曳只預覽，放手才送出跳轉，並要求保留播放或暫停狀態。未收到位置確認時會撤掉目標值。前景 App 改變時清除舊狀態，忽略與已知前景 App 不符的回報。

## YouTube 設定實測

2026-12-12 用獨立測試工具連到一台 Chromecast with Google TV，使用 YouTube 的 [MDX 連線](https://github.com/home-assistant-libs/pychromecast/blob/master/pychromecast/controllers/youtube.py)及 [Lounge 通訊協定](https://github.com/FabioGNR/pyytlounge)。當時 YouTube 已在電視上執行，透過 Cast 取得螢幕識別資訊，未要求額外配對碼。Lounge 會連到 YouTube 的網路服務，協定可能變動。下表為獨立工具的測試結果。

| 項目 | 實測結果與限制 |
| --- | --- |
| 播放速度 | 同一支測試片依序設定 1、1.5、1 倍。每段用獨立 Cast 連線讀取 5 次進度，首尾相隔 4.01–4.10 秒。影片進度除以經過時間分別為 0.99、1.50、1.00 倍。 |
| 字幕與自動播放 | 英文字幕、自動播放各關閉再開啟一次。收到同一支影片的字幕軌回報與自動播放設定回報。未目視字幕，也未等到片尾驗證接播。 |
| 待播清單 | 原有一支測試片。加入第二支後，查到兩支影片且順序正確。移除第二支後，只剩原來的影片。 |
| 畫質 | 可讀取目前畫質與可用解析度。同一支 1080p 測試片要求改成 720p 三次，分別等待約 3 秒、連續觀察約 22 秒、跳到已載入區間外再觀察約 13 秒。均未收到 720p 回報。HTTP 成功不能證明畫質已切換。 |

重測時先確認無播放中的影片及待播項目。測試結束後另開連線，確認已退出影片、待播清單為空、速度為 1 倍、自動播放已開啟、未選取字幕。畫質回報只代表解析度，無法分辨原本是自動選擇或指定 1080p。

[YouTube 設定面板](../TVRemote/YouTubeSheet.swift) 預設開啟時透過 [YouTubeLounge](../TVRemote/YouTubeLounge.swift) 建立暫時連線。啟用底列操作後，播放期間與面板共用工作階段。切換 App 或斷線會釋放連線。只有電視回報解析度時才顯示畫質。單獨開啟面板時可能收不到既有的畫質。

第 12 版以 iPad 模擬器上的 App 操作實體 Chromecast，由第二條連線核對 1 → 1.5 → 1 倍、英文字幕及自動播放各關閉再開啟。首次輸入連結後未確認新增，獨立重測時輸入後確認欄位內容與加號可用，再點加號及減號，另一條連線核對到清單加入及移除指定影片。鍵盤送出與字幕重開修正後，未重跑整套實機測試。

## Netflix 與播放控制的界線

第 17 版對 Netflix 只使用 Google TV 內建遙控服務與既有的 Cast 工作階段，移除了需要在電視另外安裝程式的 Netflix 同步。保留開啟 Netflix 的捷徑、前景辨識、方向鍵及手動播放控制。切換 App 時清除前一個播放器的進度，避免把 YouTube 的時間軸顯示在 Netflix 畫面。

在一台 Android TV OS 14 的 Chromecast with Google TV 上，Netflix 播放期間約 7 秒內三次查詢 Cast 都沒有取得接收端 App。只憑前景套件名稱不能推斷播放狀態。手機不再要求第二組配對或連接額外的電視服務。升級時沿用原本的 Google TV 憑證，解碼時忽略已移除功能的欄位。

## 審查與測試證據

使用 Xcode 27.2 檢查。以下區分專案自帶測試與一次性的隔離測試。

| 範圍 | 結果與邊界 |
| --- | --- |
| 專案測試 | [ProtocolTests](../TVRemoteTests/ProtocolTests.swift) 和 [ContextTests](../TVRemoteTests/ContextTests.swift) 在 iPhone 14 Pro 與 iPad Pro 11 吋模擬器各 26 項通過，涵蓋舊版配對資料相容性、配對、長按、媒體鍵、訊息分框、協商、音量、鍵盤、Keychain、時間軸支援度、換 App 時遲到的播放訊息及字幕語言的切換與保留。 |
| 取消配對後重試 | 限定同一台電視、兩次嘗試，舊結果成功或失敗都曾在 4 步內干擾重試。以隔離的 Swift 測試控制完成順序，兩例均先失敗再通過。修正後 TLC 遍歷 16 個狀態，3 項條件通過，3 個指定交錯皆可達。模型到開啟通道為止，不涵蓋網路、配對碼或 Keychain 故障。 |
| 架構與並行 | Remote、Channel 和 CastPlayback 限定 MainActor。舊版原始碼曾通過 Swift 6 嚴格並行型別檢查，專案仍使用 Swift 5 語言模式。 |
| iPhone 介面 | iPhone 14 模擬器用隔離資料檢查深淺色與放大字體。播放時圓盤和時間軸並存。第 23 版選擇直接顯示 YouTube 控制時，Netflix 捷徑移至「⋯」。 |
| 實體 Chromecast | 已配對的 iPad 模擬器可重新連線。確認 YouTube 播放、暫停、雙向跳轉，以及 Google TV 首頁、YouTube 和 Netflix 的前景 App 回報。 |
| 切換到 Netflix | YouTube 設定面板已收起，方向圓盤仍可用。前景 App 名稱只能識別目前使用的 App，不能用來判斷是否正在播放。 |
| 實體行動裝置 | iPhone 開發版曾與 Chromecast 配對、遙控並確認靜音圖示切換。第 17 版已簽署並無線安裝至 iPhone，已讀回版本號。本次未在實體裝置啟動或操作電視。實體 iPhone 上的 YouTube 設定與 iPad 實機尚未驗收。 |

## iOS 第 24 版驗證

iPhone 14 Pro 和 iPad Pro 11 吋模擬器各通過 27 項測試，並各完成一輪 Release 操作測試。隔離的接收端核對配對、重連、方向鍵、音量、播放與時間軸。另以 iPhone 測試兩台已配對的接收端，最近使用的接收端消失後能改連另一台。同名但憑證不同的接收端沒有收到配對要求或按鍵。

在 iPhone 14 Pro 模擬器讓 App 進入背景，移除本機接收端的兩個 Bonjour 服務並關閉遙控、配對與 Cast 連接埠。回到前景後等待「連線中」轉為「未連線」，再讓接收端恢復。修正前仍可見舊卡片，切回 App 須手動重連。修正後卡片收起，再次切回 App 能沿用原配對。手動中斷後切回前景，仍維持離線。測試只改變本機服務的可用性，未切換實體 Wi-Fi。

在 iPhone 模擬器從通知中心按音量加、減及播放切換，接收端依序收到三個按鍵。另以相同的即時動態按鍵實作測試降低音量。接收端立即斷線或回覆錯誤時，卡片顯示「傳送失敗」。若接收端靜默忽略按鍵，或等連線關閉後才發出錯誤，卡片無法判斷結果。即時動態沒有持續監看電視。模擬器的通知中心操作不代表有密碼的實機能免解鎖操作。

## 第 23 版驗證

iPhone 14 Pro 與 iPad Pro 11 吋模擬器各通過 27 項測試。保留舊配對的 iPad 模擬器連接一台實體 Chromecast，原 Bonjour 主機已無法解析。修正後連到新主機並收到音量狀態，重啟後可再次連線。這項實機測試沒有送出遙控按鍵。

以兩個不同憑證的本機接收端測試，隱藏最近使用的接收端後，iPhone 優先連到仍可見的已配對裝置。另一輪讓第二個接收端使用相同名稱，驗證 App 提示身分變更、未自動配對也未發出按鍵。原接收端改用新主機名稱後，重新連線及再啟動均可接收按鍵。

兩台模擬器各跑一輪 Release XCUITest。本機 TLS 接收端驗證配對、重連、四向與 OK、靜音、音量往返及長按、輸入要求、重新命名及重新啟動。以隔離的 Cast 與 Lounge 服務確認跳轉、1.25 → 1.5 倍、關閉字幕、切換到 Netflix 收起先前內容並送出播放切換鍵。網路、測試入口及測試影片皆限定於暫存副本。

iPhone 模擬器從另一個測試 App 分別分享 YouTube 網址及含標題的純文字，兩種輸入各確認標準播放連結和待播回報從兩部變成三部。將 App 退到背景，從通知中心的即時動態點音量加、減和播放切換，接收端依序收到 24、25、85。iPad 模擬器從控制中心加入並操作三鍵，接收端收到 85、25、24。這些操作以隔離接收端驗證，未測有密碼的實機、真實 YouTube 分享來源或實體電視對這些按鍵的反應。[Apple 說明](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)指出鎖定時可能須先驗證。

[滑動處理](../TVRemote/Motion.swift) 使用速度、轉向門檻和有上限的慣性。方向鍵協定沒有焦點逐格確認，發送間隔只參考傳輸往返時間。音量另參考同方向的音量回報。此處不代表實際電視的焦點速度已有量測。

## Android 第 3 版驗證

Android 15 模擬器用原簽章從第 2 版覆蓋安裝第 3 版並啟動。使用獨立測試套件將探索與 YouTube 指向本機，第二台接收端另用測試連接埠。各配對一次後，驗證切換電視、自訂名稱、重啟與最近一台不可見時的自動選擇。測試接收端收到上下文對應的播放切換、文字、滑動和長按音量、靜音、字幕及倍速指令。另測試連續相同狀態下開啟待播清單。方向鍵依初始連線協商耗時和滑動速度調整間隔，音量另採用實際回報時間。沒有量測電視焦點延遲。

同一模擬器檢查直向手機、小螢幕及橫向平板尺寸。未驗證 Android 實機、真實 YouTube 服務或不同廠牌電視。測試副本的網路替換不包含在發佈用 APK 中。

## 歷史手勢驗證

iPhone 14 和 iPad Pro 11 吋模擬器各跑一輪隔離的 XCUITest。四向各從圓盤的 16% 滑到 84% 或反向滑動，每次收到 6 個同向事件。從 OK 起滑和快速上滑均未送出確認。輕點四向與 OK 各送一次，長按方向鍵可連發，滑到邊緣按住再放手有成對的按下與放開事件。這只量到 App 產生的事件，電視端的焦點移動格數仍取決於前景 App。

同一輪先點時間軸較晚的位置，再拖回較早的位置，檢查手機顯示的目標時間。隔離資料不會回應跳轉，逾時提示出現後再檢查圓盤位置。實機跳轉須另以接收端回報的位置與播放狀態為準。

### 音量滑桿

用本機 TLS 接收端在 iPhone 14 Pro 深色與 iPad Pro 11 吋淺色模擬器各跑一輪。直向滑桿的觸控區分別為 333 × 58 pt 與 734 × 58 pt。輕點滑桿不送按鍵，從不同位置往返拖曳，接收端回報 12 → 17 → 12，再微調 12 → 13 → 12。只有點喇叭才送出靜音鍵。另模擬固定輸出與未回覆按鍵的狀況。這些測試涵蓋手勢與傳輸，未量測實體喇叭音量。

## 手機語音搜尋與媒體資訊

[VoiceSearch](../TVRemote/VoiceSearch.swift) 只在配對通道協商到語音能力、使用者已允許麥克風並主動按鍵後，才向電視送出搜尋鍵。等待回應最多 5 秒。只有電視在等待期間要求開始時才啟用音訊輸入。錄音期間手動結束、切到背景、斷線、收到相符的結束訊息或達 10 秒時停止。音訊採單聲道 8 kHz、16 位元 PCM。每段 20,480 位元組，手動停止時先關閉麥克風，尾段補零。接著最多補三段靜音。收到同一工作階段的空白語音訊息後停止送音，保留最多 3 秒讓電視辨識。沒有另設語音辨識後端。參考 [androidtvremote2 的語音相容性討論](https://github.com/tronikos/androidtvremote2/issues/49)。

| 驗證範圍 | 結果與限制 |
| --- | --- |
| 一台 Chromecast with Google TV | 同一段「現在幾點」用 8,192 位元組分段時未觀察到辨識結果。改用 20,480 位元組並等待電視回應後，電視顯示正確文字。這是單機相容性測試，不能推論其他型號的最小分段。 |
| 麥克風到電視 | iPad 模擬器透過 Mac 麥克風收錄喇叭播放的兩句合成語音。Gemini 回答「現在幾點」，第二次說「打開 YouTube」後自動結束並開啟 YouTube。曾有一次模擬器音訊初始化逾時中止，後續成功。未測實體手機的麥克風或真人語音。 |
| 實機音量 | 同一版程式在「自動」模式收不到音量範圍或靜音狀態。將音量控制改為 Chromecast 後，設定頁與 YouTube 均回報 25 → 24 → 25，靜音後可恢復。沒有量測聲壓，也未驗證外接音響。 |
| iOS 第 22 版 | iPhone 14 Pro 與 iPad Pro 11 吋模擬器各 20 項測試，含固定音量、尾段補零、遲到的語音訊息、44.1 與 48 kHz 轉換及清除片名。兩者各跑一次隔離的 XCUITest，以本機 TLS 接收端驗證配對、重連、文字、播放、雙向滑動音量、固定音量提示和恢復。 |
| Android 第 2 版 | Android 15 模擬器覆蓋安裝後沿用配對。本機 TLS 接收端驗證固定音量提示、音量加減、語音分段、收到結束訊號及未收到訊號時的逾時行為。此測試不含實機辨識。 |

片名取自目前 Cast 工作階段，不查詢節目表，也不寫入回報。

## 問題回報

[Diagnostics](../TVRemote/Diagnostics.swift) 只接受固定事件、按鍵列舉和音量狀態，不接收原始封包、錯誤字串或自由輸入。使用單調時鐘限制回報時間範圍。開啟時固定預覽，分享期間不會加進新的操作。關閉再重開會取得新紀錄。

驗證時讓測試接收端先回報音量，再忽略相同的按鍵。比對接收端、手機的傳送完成事件和電視回報三者。測試配對、鍵盤、斷線與重新啟動後的預覽。確認系統分享選單可開啟，分享的文字與預覽一致，且沒有測試用裝置名稱、網路位址與輸入內容。測試雲端送出時只使用合成資料，核對回報編號、到期時間與解密後的完整預覽。未設定收件主機時只提供系統分享。

## Android 手機與平板

Android 15 ARM64 模擬器以手機和橫向平板尺寸檢查控制項，區域網路搜尋找到兩台實體裝置。測試用 TLS 接收端驗證配對、憑證重連、重新配對、四向鍵、確認、按鍵與滑動音量、靜音、鍵盤文字、捷徑和語音開始／音訊／結束。錄音使用模擬器，未驗證真人語音辨識。Cast 測試另指定本機測試接收端，確認播放和暫停、雙向跳轉、切換到 Netflix 後收起時間軸。正式 APK 從區網探索接收端。以一筆合成資料確認收件匣解密後與 Android 預覽相同。尚未驗證 Android 實機或實際 YouTube Lounge 控制。

另以已配對的 iPad 模擬器測試程式連接一台 Sony BRAVIA。接收端要求開始語音工作階段後，前景變為 Google 語音助理。兩次合成語音未觀察到開啟 YouTube。後續重連曾收到 TLS 憑證遭對端拒絕。另一台機上盒可被搜尋到，配對未完成。這些結果不能推論所有型號或語言都能直接點播。

## Apple Watch

第 34 版使用 [iPhone 轉送按鍵](watch-architecture.md)。手機與手錶須一起更新。以下是本機驗證的範圍。

| 情境 | 驗證方式與結果 |
| --- | --- |
| 合約與狀態 | Xcode 的 iPhone、iPad 模擬器各通過同一組 48 項測試，手錶模擬器通過 11 項。涵蓋無授權、回覆順序、遲到、未標時間及未來時間的按鍵。 |
| 單頁操作 | 40 mm 和 42 mm 手錶模擬器各配對 iPhone 模擬器。上下滑動前後，OK 座標不變，音量鍵仍可點，接收端收到 0 個按鍵。 |
| 前景與背景 | 隔離的 XCUITest 透過 WatchConnectivity 和虛擬電視，逐筆比對操作順序。40 mm 與 42 mm 模擬器分別驗證三星 14 鍵、Google TV 13 鍵。另驗證 Google／三星電源關機、待機、喚醒各一輪，接收端各收到一筆。三星將播放和暫停分開。錶冠來回各一次，接收端依序收到加、減音量。 |
| 重新啟動與換台 | 結束手機模擬器中的 App 後，啟用背景遙控的手錶按一次音量減，兩種接收端分別收到一次。專案內的 [虛擬電視測試](../Tests/VirtualTV/Flow.swift) 檢查重開後仍選原三星電視、關閉授權及切到另一台後取消授權。 |
| 過期與連按 | 在隔離副本將手錶按鍵時間設為 69 秒前，畫面顯示逾時，重試後接收端仍為 0 筆。恢復正常時間後連按右、OK、音量減、音量加，依序收到 4 筆。關閉授權或更換 Google TV 憑證時無按鍵送達。 |
| 有界狀態驗證 | 本機 TLC 模型限制為兩次按鍵、一次撤銷、一次重新授權和一次手腕放下再抬起，允許失敗和回覆逆序。舊策略在 2–3 步重現電源與一般按鍵重疊，修正版模型 250 個狀態通過，且五個交錯 canary 可達。模型不涵蓋實際網路時間、WatchConnectivity 或電視回覆。 |

模擬器驗證了主動查詢與背景喚起。實體 iPhone 鎖定後的鑰匙圈存取、系統喚起、手錶錶冠手感和實際電視反應仍須合併實測。模擬器終止 App 與使用者在實機強制結束 App 的行為可能不同。實機驗收時請先用 iPhone 授權，再鎖定手機，分別確認手錶音量加減、錶冠、靜音與方向鍵。最後取消授權並確認背景操作已停用。
