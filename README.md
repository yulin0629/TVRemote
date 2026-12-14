# TVRemote 輕觸遙控器

用 iPhone、iPad、Android 手機或平板遙控 Google TV 和支援加密網路遙控的三星 Tizen 電視。支援 iOS 與 iPadOS 17 以上，以及 Android 9 以上。無廣告、訂閱或背景分析。基本遙控只使用區域網路。

TVRemote is an open-source native iOS and Android remote for Google TV and compatible Samsung Tizen TVs. Basic controls use Android TV Remote Service v2 or Samsung’s local encrypted WebSocket service. Optional YouTube settings connect directly to YouTube. No ads, subscriptions or background analytics. Testers can opt to send a previewed diagnostic report to the developer.

[Android 版安裝、操作與建置](Android/README.md) · [iPhone 與 iPad 專案](TVRemote.xcodeproj)

以下操作以 iPhone 和 iPad 為例。電視支援哪些功能，會影響畫面上的按鈕。

## 第一次連線

只需在手機或平板安裝 TVRemote。電視不必安裝額外程式或開啟偵錯。手機和電視要在能互通的區域網路，並允許 App 存取區域網路。

### 三星 Tizen 電視

1. 點左上角「選擇電視」，從「區域網路」點選三星電視。如果電視連到你的個人熱點，也可以從這裡搜尋。系統要允許 App 和熱點上的裝置互通，電視才會出現在清單裡。搜尋不會自動配對。
2. 初次連線時，若電視要求授權，請在電視上允許這次的 TVRemote 請求。成功後 App 會記住電視。若熱點重新分配 IP，請在清單按「重新搜尋」。仍找不到時，可在「手動連線」選 Samsung，輸入電視「網路狀態」顯示的區網 IPv4 位址。
3. 使用圓盤點按、滑動或長按。用音量加減、滑桿或靜音控制聲音，音量以電視顯示為準。「播放」和「暫停」分開送出。「更多」可以切換輸入來源。實際效果取決於機型、商用管理設定與播放器。

目前只支援有加密遙控、權杖授權和四向按鍵的 Tizen 機型。三星模式沒有電源、語音、文字輸入、App 捷徑、播放狀態、分享點播或鎖定畫面控制。Android 操作方式見 [Android 說明](Android/README.md)。

### Google TV

電視或串流裝置須支援 Android TV Remote Service v2。

1. 讓手機或平板和 Chromecast 連上能彼此通訊的同一個區域網路。開啟 App，允許「區域網路」存取。
2. 點「選擇電視」，選取電視名稱。找不到時按「重新搜尋」，或輸入 Chromecast 的 IP 位址。
3. 電視顯示配對碼後，在 App 輸入 6 碼（0–9、A–F），按「確認配對」。每部手機、平板各自配對。
4. 看到綠點後，就可以操作電視。下次啟動優先連回目前網路上最近用過的已配對電視。點電視名稱開啟清單，點鉛筆或「改名」為每台電視取名。留白可恢復原名。名稱只存在本機。

**未連線時**，先確認電視已喚醒、網路沒有隔離裝置，且系統設定允許 App 存取區域網路，再按「重連」。若電視身分變更，先確認選對電視才按「重新配對」。同名電視仍須通過配對時儲存的憑證驗證。手動 IP 和自動搜尋使用不同的識別方式，切換時可能要再配對一次。

**離開家又回來時**，把 App 切回前景，會再嘗試連上附近已配對的電視。離線期間仍會保留配對和自訂名稱。若先前在 App 裡手動中斷連線，切回前景會維持離線，可按「重連」恢復。

## Google TV 操作與限制

| 功能 | 操作方式 |
| --- | --- |
| 首頁與找片 | 輕點圓盤外圈的上、下、左、右移動一格，點中央 OK 確認。長按方向鍵可連續移動。 |
| 滑動選片 | 從圓盤任一處起滑，包含箭頭和 OK。滑動中可轉彎或反向。快速甩動後最多多送兩步，再碰圓盤可停止。開啟系統「減少動態效果」可取消慣性。滑到邊緣按住會持續移動，放手停止長按。實際移動格數由電視端 App 決定。 |
| 播放影片 | 圓盤一直可用。收到播放狀態時，同頁顯示播放控制列。播放中顯示暫停鍵，暫停時顯示播放鍵。Cast 有回傳片名時才顯示。 |
| 影片進度 | 播放器回報可跳轉和片長時，點時間軸或拖曳後放手可跳到指定位置。直播、廣告或部分 App 可能沒有時間軸。 |
| 切換 App | 電視支援開啟連結時，首頁顯示 YouTube 和 Netflix。直接顯示 YouTube 控制時，可從「⋯」切換到 Netflix。綠點標示電視回報的前景 App，避免重複開啟。 |
| YouTube 設定 | 電視上的 YouTube 提供連線時，捷徑會變成「YouTube 設定」。播放影片後點「YouTube 設定 → 直接顯示」，可從底列操作電視回報的字幕、倍速與待播清單。點待播可管理清單和自動播放。收到解析度時會顯示目前畫質，無法指定畫質。 |
| 待播清單 | 在「YouTube 設定」貼上影片連結，點加號加入。點減號移除指定影片。目前播放的影片不提供移除操作。 |
| Netflix | 可用捷徑開啟 Netflix，使用方向鍵、確認及返回。若電視未透過 Cast 提供播放資訊，底列提供「播放或暫停」切換鍵，不推測目前狀態。不提供 Netflix 專用的字幕、進度或切集控制。 |
| 未回報播放狀態 | 保留導覽畫面。Netflix 的播放切換在底列，其他 App 在「⋯」。快轉、倒轉在「⋯」。單靠開啟 App 無法確認影片正在播放。 |
| 語音搜尋（實驗功能） | 電視宣告支援時才會顯示麥克風。首次授權後再點一次，看到「請說話」才開口。說完可等電視自動結束，或點紅鍵停止收音。最長收音 10 秒，結束後請等電視辨識。語音傳給已配對電視的助理，可能由 Google 處理。辨識和能否開啟節目取決於電視、語言、帳號與服務。 |
| 音量與靜音 | 點加減鍵微調、按住連續調整，點喇叭切換靜音。iPhone 和 iPad 可從下方滑桿任意位置左右拖曳，按下時不會跳到該位置。數字和填色跟著電視回報更新。未取得音量範圍時只顯示滑動提示，紅色斜線喇叭表示已靜音。 |
| 鍵盤 | 收到電視的鍵盤要求時自動開啟輸入面板。沒有收到時可手動點鍵盤。部分 App 只接受螢幕鍵盤。 |
| 電源、輸入來源與捷徑 | 「⋯」可切換輸入來源。電源和輸入切換受裝置、待機與 HDMI-CEC 支援限制。YouTube 與 Netflix 由電視端的 App 處理連結。 |

若看到「電視未回報音量」，點提示查看設定。Chromecast with Google TV 可在「設定 → 遙控器與配件 → 設定遙控器按鈕 → 音量控制」選擇 Chromecast。這也會讓實體遙控器改為控制 Chromecast 的輸出音量。其他型號的選項可能不同。

手機不會發送原廠遙控器的紅外線訊號。若實體遙控器直接控制電視或擴大機，Google TV 可能無法得知它們的音量或靜音狀態。可參考 [Google 音量控制說明](https://support.google.com/chromecast/answer/10094150?hl=zh-Hant)。

## Google TV 在 iPhone、iPad 的系統操作

- 在 YouTube 影片點「分享」，從系統分享選單選 TVRemote。首次使用可能要點「更多」。確認目標電視後，選「立即播放」或「加入待播清單」。立即播放會送出這部影片的標準連結，實際開啟由電視決定。待播需要電視正在播放 YouTube，收到清單回報才顯示成功。升級後請先在主程式連線一次。
- 連線後點「⋯ → 鎖定畫面遙控」。即時動態提供播放／暫停和支援的音量鍵。iOS、iPadOS 18 以上可到控制中心新增 TVRemote 按鈕。開啟後，能拿到手機的人可能也能操作這台電視。系統和鎖定設定仍可能要求驗證。每次最多 8 小時，切換電視、重新配對或手動中斷會結束。也可以從「⋯」提早結束。沒有背景常駐連線。
- 一般配對保留在裝置解鎖時可讀的鑰匙圈。只有主動開啟鎖定畫面遙控時，才另存目前電視的配對資料，允許重開機後首次解鎖至下次重新啟動之間的背景存取。遙控指令會核對即時動態與期限。App 觀察到結束或下次回前景檢查時清除副本。
- 離開電視所在的網路後，鎖定畫面卡片可能暫時保留。App 回到前景並確認重連失敗後，會結束這台電視的鎖定畫面遙控。回家後如需使用，請重新啟用這項功能。

**YouTube 連線與隱私**　開啟設定面板、同意直接顯示控制後在 App 中操作播放中的 YouTube，或從分享選單加入待播時，App 會向 YouTube 傳送螢幕識別資訊以連線。設定面板可以用影片識別碼查詢標題及管理清單。預設關閉面板會中斷連線。選擇直接顯示後，播放期間保留連線，可從「⋯」收起。基本遙控不依賴這項服務。字幕沿用電視回報的語言，若尚未取得語言，請先在電視選一次。YouTube 的非官方通訊協定可能變動。

## 建置與測試

用 Xcode 開啟 [TVRemote.xcodeproj](TVRemote.xcodeproj)，選取 TVRemote 和 iPhone 或 iPad 模擬器即可執行。專案已包含共用 Scheme，正常建置不需要先安裝 XcodeGen。

若要裝到自己的裝置，請在 Xcode 登入 Apple 開發者帳號，並在專案內建立 `Config/Local.xcconfig`。將下列範例換成自己的開發團隊 ID 和唯一的 App 識別碼，再選取裝置執行。

```xcconfig
DEVELOPMENT_TEAM = YOURTEAMID
TVREMOTE_BUNDLE_ID = com.example.yourname.TVRemote
```

[Config/Signing.xcconfig](Config/Signing.xcconfig) 會自動載入本機覆寫值。Git 已忽略 `Config/Local.xcconfig`。為了沿用配對資料，更新時請維持相同的開發團隊與 App 識別碼。專案另有 SendVideo 與 QuickRemote 兩個延伸功能，需以相同團隊簽署。分享延伸功能透過 Keychain Access Groups 讀取主程式的配對資訊。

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
