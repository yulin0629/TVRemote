# TVRemote 輕觸遙控器

用 iPhone 或 iPad 在家中 Wi-Fi 操作 Chromecast with Google TV。支援 iOS 與 iPadOS 17 以上，採用 SwiftUI，無廣告、訂閱、分析服務或雲端後端。

TVRemote is an open-source SwiftUI remote for Chromecast with Google TV. Basic controls use Android TV Remote Service v2 on your local network. Optional YouTube settings connect directly to YouTube. No ads, subscriptions, analytics or developer-operated backend.

## 第一次連線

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
| 播放影片 | 圓盤一直可用。收到播放狀態時，同頁顯示播放控制列。播放中顯示暫停鍵，暫停時顯示播放鍵。 |
| Netflix 播放同步 | 選用。與電視端 TVRemote 配對後，Netflix 在前景且有回報狀態時，圓盤下方會出現播放或暫停鍵。支援跳轉時，依片長是否已知顯示完整時間軸或相對時間尺。 |
| 影片進度 | 播放器回報可跳轉和片長時，點時間軸或拖曳後放手可跳到指定位置。直播、廣告或部分 App 可能沒有時間軸。 |
| 切換 App | 電視支援開啟連結時，YouTube 和 Netflix 捷徑在播放期間也會保留。綠點標示電視回報的前景 App，避免重複開啟。 |
| YouTube 設定 | 電視上的 YouTube 提供連線時，捷徑會變成「YouTube 設定」。播放影片後可操作電視回報的倍速、字幕與自動播放。收到解析度時會顯示目前畫質，無法指定畫質。 |
| 待播清單 | 在「YouTube 設定」貼上影片連結，點加號加入。點減號移除指定影片。目前播放的影片不提供移除操作。 |
| 未回報播放狀態 | 保留導覽畫面，「⋯」提供手動播放／暫停、倒轉與快轉。單靠開啟 App 無法確認影片正在播放。 |
| 音量與靜音 | Google TV 有回報音量時，音量鍵下方會出現細線。紅色斜線喇叭表示靜音，聲波表示未靜音，單獨喇叭表示狀態未知。 |
| 鍵盤 | 在電視選取文字欄位後，開啟鍵盤輸入並傳送。部分 App 只接受螢幕鍵盤。 |
| 電源、輸入來源與捷徑 | 「⋯」可切換輸入來源。電源和輸入切換受裝置、待機與 HDMI-CEC 支援限制。YouTube 與 Netflix 由電視端的 App 處理連結。 |

手機不會發送原廠遙控器的紅外線訊號。若實體遙控器直接控制電視或擴大機，Google TV 可能無法得知它們的音量或靜音狀態。可參考 [Google 音量控制說明](https://support.google.com/chromecast/answer/10094150?hl=zh-Hant)。

**YouTube 連線與隱私**　開啟設定面板時，App 會直接向 YouTube 傳送螢幕識別資訊以連線，並用影片識別碼查詢標題及管理清單。關閉面板會中斷連線。基本遙控不依賴這項服務。字幕沿用電視回報的語言，若尚未取得語言，請先在電視選一次。YouTube 的非官方通訊協定可能變動。

## Netflix 播放同步（選用）

基本遙控只需原本的 Google TV 配對。部分電視上的 Netflix 沒有提供 Cast 播放狀態，這時可以另外在電視上安裝 [TVRemote 配套程式](TVCompanion/README.md)。手機直接連到電視，平常使用不用開電腦或啟用無線偵錯。

1. 在 Google TV 打開 TVRemote，允許通知存取權，選「顯示配對碼」。請在可信任的區域網路操作。
2. 在已連線的 iPhone 或 iPad 點上方電視名稱，選「配對電視端 TVRemote」。輸入電視顯示的六位數字，按「確認同步配對」。每部裝置各配對一次。
3. 回到 Netflix。播放時手機顯示暫停鍵，暫停時顯示播放鍵。若沒有狀態，仍可從「⋯」手動控制。

**第 16 版搭配電視端 1.1**　連上舊版電視程式時保留播放與暫停。升級後，控制項依 Netflix 當下回報的能力顯示。

- 有片長時，單點時間軸可跳到指定位置。沒有片長時，左右滑動刻度尺可從目前時間往前或往後調整，短滑微調，滑滿整條最多調整 5 分鐘。點刻度尺兩端的圖示可倒退或前進 10 秒。
- 兩種控制都支援按住拖曳預覽，放開才跳轉。點兩下左半邊倒退 10 秒，右半邊前進 10 秒。
- 暫停時若播放器尚未更新位置，手機會標示「播放後確認」。按播放後仍未確認，會顯示「未確認跳轉」並回到電視回報的進度。跳轉位置可能有數秒誤差。
- 「⋯」可依播放器支援情形要求開關字幕或切到上一個、下一個。字幕沒有狀態回報，請以電視畫面為準。「下一個」不一定會切到下一集。實體 Netflix 已驗證部分進度跳轉。字幕與前後切換只在模擬器的測試播放器驗證。

Android 的通知存取權範圍比這項功能需要的更廣。電視端程式排除所有通知類別，使用 Netflix 的播放狀態、位置、片長和可用操作，不讀取片名或通知內容。可在電視設定取消授權。取消後仍能使用一般遙控。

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

歡迎回報電視型號、Android TV Remote Service 版本、操作步驟和實際結果。請先移除配對碼、IP 位址、憑證、帳號與私人畫面。

本專案採用 [MIT License](LICENSE)。TVRemote 為獨立開發的非官方專案。產品名稱和商標屬於各自的權利人。
