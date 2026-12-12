# 架構與驗證

## 從按鍵到電視

[主畫面](../TVRemote/TVRemoteApp.swift) 和 [裝置與鍵盤面板](../TVRemote/Sheets.swift) 只透過 [Remote](../TVRemote/Remote.swift) 操作連線。[Discovery](../TVRemote/Discovery.swift) 解析 Bonjour 服務 `_androidtvremote2._tcp`，手動連線接受 IPv4 或 IPv6。[Channel](../TVRemote/Channel.swift) 管理雙向 TLS 與收發，[Wire](../TVRemote/Wire.swift) 處理變長整數、訊息分框、配對證明與控制封包。

App 使用系統框架。測試封包以 [androidtvremote2 0.3.3](https://github.com/tronikos/androidtvremote2)（Apache-2.0）獨立比對，App 未連結此 Python 套件。

| 狀態與事件 | 下一步與必須成立的條件 |
| --- | --- |
| 未連線 → 選取電視 | 有既存身分時驗證電視憑證。只有使用者主動選取或重新配對才啟動新配對，冷啟動不主動要求配對碼。 |
| 配對中 → 取消／重試 | 背景產生 RSA 金鑰。斷線即取消等待中的工作，即使重試同一台，舊結果也不能開連線或中止新嘗試。 |
| 等待配對碼 → 驗證 | 透過 TCP 6467 協商，輸入限時 120 秒。先使用雙方公鑰和配對碼核對證明。電視確認成功後才替換鑰匙圈紀錄。 |
| 連線中 → 已連線 | 控制通道使用 Bonjour 回報的連接埠，手動連線預設 TCP 6466。確認憑證、協商按鍵能力並收到啟動訊息才啟用操作。 |
| 已連線 → 中斷／背景 | 關閉通道、清除控制狀態和靜音顯示。進背景前若已連線或正在連線，回前景時嘗試重連。連線失敗可手動重試。 |

[RemoteIdentity](../TVRemote/Identity.swift) 將私鑰、用戶端憑證與固定的電視憑證存入本機 Keychain，限制本機解鎖後存取。UserDefaults 記錄上次成功連線的電視。診斷時勿保存配對碼、金鑰或使用者輸入內容。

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

[YouTube 設定面板](../TVRemote/YouTubeSheet.swift) 開啟時才透過 [YouTubeLounge](../TVRemote/YouTubeLounge.swift) 建立暫時連線。關閉面板、換 App 或斷線時釋放工作階段。只有電視回報解析度時才顯示畫質。單獨開啟面板時可能收不到既有的畫質。

第 12 版以 iPad 模擬器上的 App 操作實體 Chromecast，由第二條連線核對 1 → 1.5 → 1 倍、英文字幕及自動播放各關閉再開啟。首次輸入連結後未確認新增，獨立重測時輸入後確認欄位內容與加號可用，再點加號及減號，另一條連線核對到清單加入及移除指定影片。鍵盤送出與字幕重開修正後，未重跑整套實機測試。

## Netflix 播放狀態

[電視端 TVRemote](../TVCompanion/README.md) 使用 [MediaSession](https://developer.android.com/reference/android/media/session/MediaSessionManager) 的工作階段清單，只對 Netflix 套件 `com.netflix.ninja` 讀取 [PlaybackState](https://developer.android.com/reference/android/media/session/PlaybackState)。[NetflixSync](../TVRemote/NetflixSync.swift) 只連到已驗證遙控通道的同一台主機。iOS 只在 Netflix 位於前景時使用這項資訊。播放與暫停鍵仍走 Android TV Remote Service v2。電視端 1.1 只使用中繼資料中的片長，不讀取片名、通知文字、字幕內容或音軌。無法區分預覽與正片。

電視端使用 Android Keystore 的獨立金鑰，在 TCP 7961 提供 TLS 1.2。初次配對在加密連線內送出六位數及隨機產生的 32 位元組權杖，採首次信任，無法排除初次配對時的主動攔截。電視保存權杖的 SHA-256 摘要。iOS 收到有效狀態後才把憑證與權杖存入該台電視的 Keychain 紀錄。重連先比對憑證，再送權杖。每次更新狀態都會通知，平時每 2.5 秒重送。8 秒未收到回報即清除狀態，已連線後意外中斷會等 3 秒重試一次。

- [同步通道](../TVCompanion/src/StatusServer.java)模式 1、2 保留舊版配對與重連，回傳單位元組狀態。模式 3、4 使用新版配對與重連，認證失敗回傳 255。舊電視端不認得新模式並關閉連線時，手機使用同一憑證重試舊模式一次。
- [新版狀態](../TVCompanion/src/NowPlaying.java)共 26 位元組，依序為狀態與能力各 1、工作階段及播放更新序號各 4、目前位置及片長各 8。控制訊息共 13 位元組，依序為操作 1、工作階段 4、參數 8。整數使用大端序，時間使用毫秒。
- 電視端執行前重查授權、Netflix 工作階段與可用操作。手機只在有效位置和片長都存在時顯示時間軸，若未回報片長則使用相對時間尺。確認跳轉須更新序號改變、移動方向一致且誤差不超過 4 秒或目標位移的一半，取較小值。暫停時等 2 秒後標示「播放後確認」，不主動恢復播放。播放時等 5 秒仍無法確認就撤掉目標位置。這項比對不能證明位置變化的原因。
- [MediaController](https://developer.android.com/reference/android/media/session/MediaController.TransportControls) 提供跳轉與前後切換。字幕使用 [MediaSessionCompat 字幕指令](https://developer.android.com/reference/android/support/v4/media/session/MediaControllerCompat.TransportControls#setCaptioningEnabled(boolean))。Android 的能力旗標不能保證 Netflix 實際執行指令。

2026-12-13 在一台 Android TV OS 14 的 Chromecast with Google TV 和隔離模擬器分別驗證。前兩項是透過 [ADB](https://developer.android.com/tools/dumpsys) 的唯讀診斷，手機 App 不使用 ADB。

| 驗證 | 結果與限制 |
| --- | --- |
| 手動播放、暫停、繼續 | 一輪約 104 秒、104 次取樣。設定頁的 Netflix 工作階段未啟用，回報停止。開啟正片後依序讀到播放、暫停、播放。暫停時工作階段仍啟用且速度仍為 1，判斷播放圖示須讀取狀態欄位。未驗證首頁預覽。 |
| 與 Cast 同步比對 | 約 7 秒內各查詢 3 次。MediaSession 都回報播放，Cast 都未列出接收端應用程式。讀到位置欄位和跳轉能力旗標，未驗證進度準確度或實際跳轉。 |
| 電視端程式 | 實體 Chromecast 安裝 1.1，確認通知存取權、TLS 交握及拒絕未配對的隨機權杖。iPad 模擬器已與實體電視配對。 |
| 電視端配對畫面 | Google TV 模擬器確認配對成功後隱藏六碼。另測試五次輸錯、離開配對畫面及等待超過兩分鐘，三種情況均拒絕原碼。 |
| 隔離連線測試 | Google TV 模擬器把目標套件換成測試播放器，iPhone 14 模擬器注入 Netflix 前景訊息，以連接埠轉送接通實際 TLS 通道。驗證錯碼後重試、重用舊碼被拒、憑證不符被拒及 Keychain 重連。播放 → 暫停 → 播放 → 停止時檢查手機狀態和按鍵。撤銷再恢復模擬器的通知權限後，手機清除舊狀態並重連成功。未測試實際 Wi-Fi 延遲或 Netflix 收到按鍵的效果。 |

### 第 15 版隔離驗證

Google TV 模擬器以 180 秒的測試播放器替代 Netflix。手機端注入 Netflix 前景事件，經 TLS 連到模擬電視，透過 XCUITest 操作實際時間軸。這些測試不包含真實 Wi-Fi、Netflix 正片、字幕畫面或切集結果。

| 驗證 | 結果 |
| --- | --- |
| iPhone 14 與 iPad Pro 11 吋 | 各跑一輪。測試播放器均從約 49 秒前進 10 秒再退回，長按拖曳到約 140 秒、單點回到約 24 秒，維持暫停。兩者的字幕開啟請求均送達播放器。 |
| iPhone 選單 | 另跑兩輪。第一輪點「關閉字幕」後測試播放器沒有留下回呼紀錄。重測關閉、開啟、關閉均收到回呼。兩輪的「上一個」和「下一個」都收到回呼。手機不推測字幕狀態或切集結果。 |
| 通訊和相容性 | 另以隔離程式驗證前後跳轉、字幕開關和前後切換回呼，拒絕錯誤工作階段及越界位置。模擬電視由 1.0.1 升級至 1.1 後，iPhone 沿用原配對重新連線並顯示進度。 |

### 實體 Netflix 進度驗證

一台 Chromecast、一次全螢幕播放，使用已配對的 iPad 模擬器。第 15 版以 XCUITest 點選前進，另用測試程式呼叫同一個跳轉方法。由獨立的 MediaSession 診斷比對。未讀取片名、未驗證內容類型或實體手機操作。

| 情境 | 觀察 |
| --- | --- |
| 工作階段 | 停止播放時三次取樣均宣告跳轉、前後切換與字幕能力。預覽區也會回報播放中。全螢幕播放時能取得位置，但沒有有效片長。 |
| 暫停時前進 | 一次從 16.414 秒要求前進 10 秒。約 42 秒的測試期間共 79 次取樣，位置沒有變更。之後恢復播放首次讀到 23.647 秒，無法單獨確認延後跳轉的原因。 |
| 播放中前進 | 一次目標 38.494 秒，手機收到 38.564 秒，獨立取樣 38.559 秒。 |
| 播放中倒退 | 第一次目標 32.104 秒，未確認倒退。第二次目標 18.248 秒，回報 14.904 秒。要求回到原位置後，最後確認暫停於 16.932 秒。 |
| 第 16 版 | 已配對的 iPad 模擬器連到同一台電視，顯示暫停及 0:16 的相對時間尺。實機尚未測試長距離跳轉、字幕或前後切換。 |
| 時間尺手勢 | iPhone 14 模擬器用隔離的暫停資料測試一輪。雙擊右、左側，目標由 16 秒變成 26 秒再回到 16 秒。長按拖曳至 136 秒，點左側圖示回到 126 秒。未注入位置回覆時顯示「播放後確認」。這只驗證手勢和手機目標值。 |

## 審查與測試證據

使用 Xcode 27.2 檢查。以下區分專案自帶測試與一次性的隔離測試。

| 範圍 | 結果與邊界 |
| --- | --- |
| 專案測試 | [ProtocolTests](../TVRemoteTests/ProtocolTests.swift) 在 iPhone 14 與 iPad Pro 11 吋模擬器各 14 項通過，涵蓋 Netflix 進度封包與能力限制、配對、長按、媒體鍵、訊息分框、協商、音量、鍵盤、Keychain、時間軸支援度、換 App 時遲到的播放訊息及字幕語言的切換與保留。 |
| 取消配對後重試 | 限定同一台電視、兩次嘗試，舊結果成功或失敗都曾在 4 步內干擾重試。以隔離的 Swift 測試控制完成順序，兩例均先失敗再通過。修正後 TLC 遍歷 16 個狀態，3 項條件通過，3 個指定交錯皆可達。模型到開啟通道為止，不涵蓋網路、配對碼或 Keychain 故障。 |
| 架構與並行 | Remote、Channel 和 CastPlayback 限定 MainActor。App 原始碼通過 Swift 6 嚴格並行型別檢查，專案仍使用 Swift 5 語言模式。 |
| iPhone 介面 | iPhone 14 模擬器用隔離資料檢查深淺色與放大字體。播放時圓盤和時間軸並存，YouTube 為前景 App 時保留可點的 Netflix 捷徑。 |
| 實體 Chromecast | 已配對的 iPad 模擬器可重新連線。確認 YouTube 播放、暫停、雙向跳轉，以及 Google TV 首頁、YouTube 和 Netflix 的前景 App 回報。 |
| 切換到 Netflix | YouTube 設定面板已收起，方向圓盤仍可用。前景 App 名稱只能識別目前使用的 App，不能用來判斷是否正在播放。 |
| 實體行動裝置 | iPhone 開發版曾與 Chromecast 配對、遙控並確認靜音圖示切換。第 16 版已驗證簽署建置及無線安裝，未在實體 iPhone 驗證啟動和 Netflix 配對。實體 iPhone 上的 YouTube 設定與 iPad 實機尚未驗收。 |

## 手勢驗證

iPhone 14 和 iPad Pro 11 吋模擬器各跑一輪隔離的 XCUITest。四向各從圓盤的 16% 滑到 84% 或反向滑動，每次收到 6 個同向事件。從 OK 起滑和快速上滑均未送出確認。輕點四向與 OK 各送一次，長按方向鍵可連發，滑到邊緣按住再放手有成對的按下與放開事件。這只量到 App 產生的事件，電視端的焦點移動格數仍取決於前景 App。

同一輪先點時間軸較晚的位置，再拖回較早的位置，檢查手機顯示的目標時間。隔離資料不會回應跳轉，逾時提示出現後再檢查圓盤位置。實機跳轉須另以接收端回報的位置與播放狀態為準。
