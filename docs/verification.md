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

[RemoteIdentity](../TVRemote/Identity.swift) 將私鑰、用戶端憑證與固定的電視憑證存入本機 Keychain，限制本機解鎖後存取。[TVLibrary](../TVRemote/TVLibrary.swift) 從舊的 lastTV 匯入最近一台，之後記錄連線成功的電視和本機別名。只用 Bonjour 搜尋結果排序，不讀 Wi-Fi 名稱。相同顯示名稱不會合併，仍以原始主機識別碼及電視憑證核對。診斷時勿保存配對碼、金鑰或使用者輸入內容。

## 鎖定畫面與分享

[QuickAccess](../TVRemote/QuickAccess.swift) 只在使用者啟用後建立暫時的本機鑰匙圈副本，保護類別為 [AfterFirstUnlockThisDeviceOnly](https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly)。即時動態只保存顯示名稱、按鍵能力、工作階段識別及到期時間，沒有配對金鑰或片名。使用 [LiveActivityIntent](https://developer.apple.com/documentation/appintents/liveactivityintent) 在主程式處理單次動作，送出前再確認工作階段仍有效。收到結束事件或回前景時清理失效授權。系統可能暫停 App，無法保證到期當下就刪除副本。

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

## 第 23 版隔離驗證

兩台模擬器各跑一輪 Release XCUITest。本機 TLS 接收端驗證配對、重連、四向與 OK、靜音、音量往返及長按、輸入要求、重新命名及重新啟動。以隔離的 Cast 與 Lounge 服務確認跳轉、1.25 → 1.5 倍、關閉字幕、切換到 Netflix 收起先前內容並送出播放切換鍵。網路、測試入口及測試影片皆限定於暫存副本。

iPhone 模擬器從另一個測試 App 分享一個 YouTube 網址，分別確認標準播放連結和待播回報從兩部變成三部。將 App 退到背景，從通知中心的即時動態點音量加、減和播放切換，接收端依序收到 24、25、85。iPad 模擬器從控制中心加入並操作三鍵，接收端收到 85、25、24。每條路徑各一次，未測有密碼的實機、真實 YouTube 分享來源或電視實際反應。[Apple 說明](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)指出鎖定時可能須先驗證。

[滑動處理](../TVRemote/Motion.swift) 使用速度、轉向門檻和有上限的慣性。方向鍵協定沒有焦點逐格確認，發送間隔只參考傳輸往返時間。音量另參考同方向的音量回報。此處不代表實際電視的焦點速度已有量測。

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
