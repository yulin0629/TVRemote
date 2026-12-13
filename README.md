# TVRemote 輕觸遙控器

用 iPhone、iPad、Android 手機或平板遙控 Google TV。支援 iOS 與 iPadOS 17 以上，以及 Android 9 以上。無廣告、訂閱或背景分析。基本遙控只使用區域網路。

TVRemote is an open-source native iOS and Android remote for Chromecast with Google TV. Basic controls use Android TV Remote Service v2 on your local network. Optional YouTube settings connect directly to YouTube. No ads, subscriptions or background analytics. Testers can opt to send a previewed diagnostic report to the developer.

[Android 版安裝、操作與建置](Android/README.md) · [iPhone 與 iPad 專案](TVRemote.xcodeproj)

以下操作以 iPhone 和 iPad 為例。電視支援哪些功能，會影響畫面上的按鈕。

## 第一次連線

只需在手機或平板安裝 TVRemote。電視須支援 Android TV Remote Service v2，無須另外安裝 TVRemote 或開啟偵錯。

1. 讓手機或平板和 Chromecast 連上能彼此通訊的同一個區域網路。開啟 App，允許「區域網路」存取。
2. 點「選擇電視」，選取電視名稱。找不到時按「重新搜尋」，或輸入 Chromecast 的 IP 位址。
3. 電視顯示配對碼後，在 App 輸入 6 碼（0–9、A–F），按「確認配對」。每部手機、平板各自配對。
4. 看到綠點後，就可以操作電視。下次啟動會嘗試連回上次成功連線的裝置。

**未連線時**，先確認電視已喚醒、網路沒有隔離裝置，且系統設定允許 App 存取區域網路，再按「重連」。若電視身分變更，先確認選對電視才按「重新配對」。手動 IP 和自動搜尋使用不同的識別方式，切換時可能要再配對一次。

## 操作與限制

| 功能 | 操作方式 |
| --- | --- |
| 首頁與找片 | 輕點圓盤外圈的上、下、左、右移動一格，點中央 OK 確認。長按方向鍵可連續移動。 |
| 滑動選片 | 從圓盤任一處起滑，包含箭頭和 OK。滑到邊緣按住可持續移動，放手停止。實際移動格數由電視端 App 決定。 |
| 播放影片 | 圓盤一直可用。收到播放狀態時，同頁顯示播放控制列。播放中顯示暫停鍵，暫停時顯示播放鍵。Cast 有回傳片名時才顯示。 |
| 影片進度 | 播放器回報可跳轉和片長時，點時間軸或拖曳後放手可跳到指定位置。直播、廣告或部分 App 可能沒有時間軸。 |
| 切換 App | 電視支援開啟連結時，YouTube 和 Netflix 捷徑在播放期間也會保留。綠點標示電視回報的前景 App，避免重複開啟。 |
| YouTube 設定 | 電視上的 YouTube 提供連線時，捷徑會變成「YouTube 設定」。播放影片後可操作電視回報的倍速、字幕與自動播放。收到解析度時會顯示目前畫質，無法指定畫質。 |
| 待播清單 | 在「YouTube 設定」貼上影片連結，點加號加入。點減號移除指定影片。目前播放的影片不提供移除操作。 |
| Netflix | 可用捷徑開啟 Netflix，使用方向鍵、確認及返回。若電視未透過 Cast 提供播放資訊，請從「⋯」操作播放。不提供 Netflix 專用的字幕、進度或切集控制。 |
| 未回報播放狀態 | 保留導覽畫面，「⋯」提供手動播放／暫停、倒轉與快轉。單靠開啟 App 無法確認影片正在播放。 |
| 語音搜尋（實驗功能） | 電視宣告支援時才會顯示麥克風。首次授權後再點一次，看到「請說話」才開口。說完可等電視自動結束，或點紅鍵停止收音。最長收音 10 秒，結束後請等電視辨識。語音傳給已配對電視的助理，可能由 Google 處理。辨識和能否開啟節目取決於電視、語言、帳號與服務。 |
| 音量與靜音 | 點加減鍵微調，點喇叭切換靜音。iPhone 和 iPad 可從下方滑桿任意位置左右拖曳，按下時不會跳到該位置。數字和填色跟著電視回報更新。未取得音量範圍時只顯示滑動提示，紅色斜線喇叭表示已靜音。 |
| 鍵盤 | 在電視選取文字欄位後，開啟鍵盤輸入並傳送。部分 App 只接受螢幕鍵盤。 |
| 電源、輸入來源與捷徑 | 「⋯」可切換輸入來源。電源和輸入切換受裝置、待機與 HDMI-CEC 支援限制。YouTube 與 Netflix 由電視端的 App 處理連結。 |

若看到「電視未回報音量」，點提示查看設定。Chromecast with Google TV 可在「設定 → 遙控器與配件 → 設定遙控器按鈕 → 音量控制」選擇 Chromecast。這也會讓實體遙控器改為控制 Chromecast 的輸出音量。其他型號的選項可能不同。

手機不會發送原廠遙控器的紅外線訊號。若實體遙控器直接控制電視或擴大機，Google TV 可能無法得知它們的音量或靜音狀態。可參考 [Google 音量控制說明](https://support.google.com/chromecast/answer/10094150?hl=zh-Hant)。

**YouTube 連線與隱私**　開啟設定面板時，App 會直接向 YouTube 傳送螢幕識別資訊以連線，並用影片識別碼查詢標題及管理清單。關閉面板會中斷連線。基本遙控不依賴這項服務。字幕沿用電視回報的語言，若尚未取得語言，請先在電視選一次。YouTube 的非官方通訊協定可能變動。

## 建置與測試

用 Xcode 開啟 [TVRemote.xcodeproj](TVRemote.xcodeproj)，選取 TVRemote 和 iPhone 或 iPad 模擬器即可執行。專案已包含共用 Scheme，正常建置不需要先安裝 XcodeGen。

若要裝到自己的裝置，請在 Xcode 登入 Apple 開發者帳號，並在專案內建立 `Config/Local.xcconfig`。將下列範例換成自己的開發團隊 ID 和唯一的 App 識別碼，再選取裝置執行。

```xcconfig
DEVELOPMENT_TEAM = YOURTEAMID
TVREMOTE_BUNDLE_ID = com.example.yourname.TVRemote
```

[Config/Signing.xcconfig](Config/Signing.xcconfig) 會自動載入本機覆寫值。Git 已忽略 `Config/Local.xcconfig`。為了沿用配對資料，更新時請維持相同的開發團隊與 App 識別碼。

在專案根目錄執行以下指令。這組指令使用 Xcode 27.2 與 iOS 27.2 模擬器，其他環境請改成已安裝的模擬器名稱。

```sh
xcodebuild -project TVRemote.xcodeproj -scheme TVRemote -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO test
```

修改建置設定、來源清單或 Info.plist 時，先編輯 [project.yml](project.yml)，再以 XcodeGen 2.49.1 執行 `xcodegen generate`，一併檢查產生的專案與 plist 差異。

[架構、狀態轉移與驗證範圍](docs/verification.md) 包含通訊協定、配對安全、效能量測與實機驗收重點。

## 回報問題與授權

遇到問題後，請在一分鐘內點「⋯ → 回報問題」。連不上時也可以從「選擇電視」頁面進入。選取問題類型、確認預覽，點「送出回報」。看到回報編號就表示已收件。若未收到確認，可稍後再試或用「分享診斷紀錄」自行選收件人。若要透過 TestFlight 回饋，可在分享選單拷貝，再貼到回饋欄位。

TVRemote 不保存錄音，語音和 Cast 片名都不會加入診斷。開啟回報頁時，App 會擷取最近 60 秒內最多 120 筆事件。預覽包含版本、連線狀態、相對時間、按鍵種類和電視回報的音量等資訊。「手機已送出」只表示手機完成傳送，無法證明喇叭音量有改變。回報音量問題時，請在訊息中補充聲音是從電視還是外接音響播放。

本機事件只存在記憶體，重新啟動 App 後清空。報告不含裝置名稱、IP、Wi-Fi 名稱、配對碼、輸入文字或影片資訊。只有按「送出回報」才會透過 HTTPS 將預覽文字交給 Cloudflare Workers 處理。連線會涉及 IP 等網路資訊，收件服務不將這些資訊寫入報告。報告加密存入 KV，14 天後到期，開發者在自己的 Mac 解密。若改用系統分享，由你選擇的服務處理，保存期限依該服務而定。

公開原始碼建置預設只提供分享。自行架設請見[診斷收件服務](Reports/README.md)。

歡迎回報電視型號、Android TV Remote Service 版本、操作步驟和實際結果。請先移除配對碼、IP 位址、憑證、帳號與私人畫面。

本專案採用 [MIT License](LICENSE)。TVRemote 為獨立開發的非官方專案。產品名稱和商標屬於各自的權利人。
