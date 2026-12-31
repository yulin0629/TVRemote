# 遙控器咧？ WhereMote 隱私權政策

[English](#privacy-policy) · [使用說明與支援](support.md)

生效日 2026 年 12 月 31 日。適用於開發者 yulin0629 提供的 WhereMote（原名 TVRemote），包括 iPhone、iPad、Apple Watch 與 Android 版。聯絡信箱為 [wheremote@yician0629.com](mailto:wheremote@yician0629.com)。

**操作電視不必註冊帳號。** 基本遙控在你的區域網路內運作。我們不刊登廣告、不做跨 App 追蹤、不出售資料，也不在背景上傳使用分析。你可以不送出診斷報告，照常使用遙控器。

## 連上電視時

- **搜尋與配對**　App 使用區域網路尋找相容的電視，讀取名稱、網路位址、裝置識別資訊與可用功能。為了重連，裝置會記住已配對的電視、上次選擇及自訂名稱。配對憑證由 Apple 鑰匙圈或 Android Keystore 保護。我們的伺服器不接收配對碼或憑證。
- **網路喚醒**　iPhone 或 iPad 會在鑰匙圈保留支援喚醒的電視網路位址，供你按下開機時在區域網路內使用。忘記電視時會一併移除。
- **Sony HDMI**　iPhone、iPad 第 43 版起，在你開啟「更多」時，會向已配對的 Sony 電視查詢輸入埠或遙控按鍵清單。若另行啟用「Sony HDMI」，App 會直接向電視取得授權、切換和核對來源。此功能使用未加密的區網 HTTP，請只在信任的網路上啟用。四位數 PIN 不儲存。授權資料只存於這台裝置的鑰匙圈，不納入診斷。在「Sony HDMI」點「中斷連線」或忘記電視可刪除本機授權，不會更動電視已登錄的裝置。
- **掃描配對碼**　iPhone 和 iPad 只有在你點選掃描後，才會要求使用相機。影像在裝置上即時辨識，不儲存、不上傳，也不納入診斷。可以隨時取消並手動輸入。
- **遙控與播放**　按鍵和鍵盤文字送到你選取的電視。電視可能回報音量、執行中的 App、片名和進度，供遙控畫面顯示。iPhone 和 iPad 會在本機計算每台電視開啟常用 App 的次數，用來排列捷徑。不會上傳，忘記電視時刪除。請勿在不信任的裝置上輸入敏感資料。
- **手錶與鎖定畫面**　配對的 iPhone 會和 Apple Watch 交換電視名稱、連線狀態、可用按鍵及音量等資訊。電視憑證留在 iPhone。另行啟用手錶背景遙控或鎖定畫面遙控後，iPhone 的鑰匙圈會另存首次解鎖後可用的授權。手錶背景授權可持續到你取消或換台。鎖定畫面遙控在第 42 版以前最長 8 小時，之後的版本持續到你關閉，改用另一台電視時會停用這份授權。

## 選用其他服務時

- **語音搜尋**　允許麥克風並開始語音搜尋後，App 會將聲音送到已配對電視的語音助理，可能由 Google 處理。可隨時停止。App 不保存錄音。
- **YouTube**　開啟進階控制、啟用直接顯示或加入待播清單時，App 會與 YouTube 交換電視提供的螢幕識別資訊、工作階段資訊和控制指令。查詢標題或操作清單時會傳送影片識別碼。從分享選單點播時，App 只處理你分享的連結或文字，並將影片指令送往選取的裝置或服務。
- 電視、播放器和語音助理可能依你在該服務的設定保留搜尋或觀看紀錄。可在各服務管理或刪除。請參閱 [Google 隱私權政策](https://policies.google.com/privacy?hl=zh-TW)和[我的活動](https://myactivity.google.com/)。

## 回報問題時

1. App 會在記憶體暫存操作事件供你排查問題。預覽僅取最近 60 秒內最多 120 筆。內容包括你選的問題類型、App 與系統版本、連線狀態、按鍵種類、相對時間、音量與靜音狀態等。iPhone 和 iPad 第 45 版起，也包括你選的電視品牌、網路類型（例如 Wi-Fi 或行動網路）、搜尋錯誤碼，以及找到與配對過的電視數量。**不含錄音、片名、鍵盤文字、電視名稱、配對碼、IP 位址或 Wi-Fi 名稱。**
2. 只有按「送出回報」才會透過 HTTPS 傳送預覽內容。Cloudflare Workers 會在收件時處理明文，驗證格式後加密儲存。開發者用私鑰解密以排查問題。收件服務只保存報告密文、隨機回報編號和到期時間，**14 天後自動到期**。網路服務處理連線時會接觸 IP 位址等資訊，這些資訊不寫入報告。
3. **使用紀錄**　iPhone 和 iPad 第 46 版起，可在「更多 → 使用紀錄」自行開啟，預設關閉。開啟後 App 會在本機保留最近 7 天的每日統計，包括各種按鍵、捷徑、鍵盤和播放進度操作的次數，以及連線成功、失敗、取消、逾時、斷線、配對失敗、配對碼錯誤、電視拒絕和傳送失敗的次數與連線所需時間。分享的內容另含 App 與系統版本，以及裝置是 iPhone 或 iPad。不記錄輸入文字、片名、電視名稱、IP 位址或 Wi-Fi 名稱。App 不會自動上傳，只有你用系統分享時才會交給你選的收件人。關閉後立即刪除。這些統計可能包含在你的裝置備份中。
4. 若改用系統分享，收件人由你選擇，保存方式依你選用的服務而定。使用 TestFlight 時，Apple 另依其[測試與隱私權說明](https://testflight.apple.com/)處理測試意見及當機資訊。

## 撤回授權與刪除資料

- 在「選擇電視」中選「忘記此裝置」可清除該台的本機配對與名稱。若還有其他手機或平板，請分別移除。也可在電視端撤銷遙控授權。
- 「更多」可以結束鎖定畫面遙控、關閉手錶背景遙控或收起 YouTube 控制。你可以在系統設定撤銷麥克風及區域網路權限。停用區域網路會影響搜尋和遙控。
- 如需查詢或提前刪除報告，請將回報編號寄到 [wheremote@yician0629.com](mailto:wheremote@yician0629.com)。請勿附密碼或配對碼。沒有回報編號時，我們可能無法識別該筆報告。
- 支援信件會經 Cloudflare 轉交開發者的 Gmail。寄件地址和你主動提供的內容只用於處理來信與後續聯繫，保留至處理所需期間結束。信件與 App 診斷報告的保存時間不同。你也可以來信要求刪除。
- 我們要求代為處理資料的服務提供相應保護。開啟本頁時，GitHub 會處理網頁請求。另見 [Cloudflare](https://www.cloudflare.com/privacypolicy/) 和 [GitHub](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement) 的隱私權說明。若做法有變動，我們會在本頁更新生效日與內容。

---

## Privacy policy

Effective December 31, 2026. This policy covers WhereMote (formerly TVRemote) for iPhone, iPad, Apple Watch and Android, provided by yulin0629. Contact [wheremote@yician0629.com](mailto:wheremote@yician0629.com).

**No account is required.** Basic controls use your local network. We do not sell data, show ads, track you across apps or upload background analytics. Sending a report is optional.

### Connecting to a TV

WhereMote discovers device names, identifiers, network addresses and capabilities. Your device remembers paired TVs, your last selection and custom names. Apple Keychain or Android Keystore protects pairing credentials. Pairing codes and credentials are never sent to our servers.

An iPhone or iPad may keep a paired TV’s network wake address in Keychain to send a local wake request when you tap power. Forgetting the TV removes this address.

When you open More, build 43 and later for iPhone and iPad queries the paired Sony TV for its inputs or remote keys. If you enable Sony HDMI, the app also obtains authorization, selects inputs and checks the reported source directly with the TV. Use this feature only on a trusted network. The local HTTP traffic is unencrypted. The app does not save the four-digit PIN. Authorization is stored only in the local Keychain and excluded from diagnostics. Tap Disconnect under Sony HDMI or forget the TV to remove the local grant. The registration on the TV is unchanged.

On supported iPhones and iPads, scanning a pairing code requests camera access only when you tap Scan. Images are processed on the device, never saved, uploaded or included in diagnostics. You can cancel and enter the code manually.

Commands and typed text go to the TV you select. The remote can display volume, the active app, media titles and playback position reported by the TV. Avoid entering sensitive text on devices you do not trust.

Your paired iPhone exchanges the TV name, connection status, controls and audio state with Apple Watch. TV credentials stay on the phone. Each optional background control grants the phone access to a local Keychain copy after its first unlock. Lock Screen control lasts up to eight hours in build 42 and earlier. In later builds it lasts until you turn it off, and pauses while you use another TV. iPhone and iPad count how often each TV opens a supported app to order shortcuts. The counts never leave the device and are deleted when you forget the TV. Watch background control can remain active until you revoke it or switch TVs.

### Optional services

When you start voice search with microphone permission, audio goes to the paired TV’s assistant and may be processed by Google. You can stop at any time. WhereMote does not save recordings.

YouTube controls, inline controls and queue actions can send screen and session identifiers, commands and video IDs to YouTube. Title lookups use video IDs. The share extension processes the link or text you choose to share and sends video instructions to the selected device or service. Your TV, player and assistant may retain searches or viewing activity under their own settings. Manage these records with the service, including [Google My Activity](https://myactivity.google.com/). See [Google’s privacy policy](https://policies.google.com/privacy).

### Diagnostics and support

WhereMote keeps a temporary event history in memory. The preview shows up to 120 events from the last 60 seconds. A report can contain the issue category, app and OS versions, connection status, button types, relative timing, volume and mute state. From build 45 on iPhone and iPad, it also contains the TV brand you select, the network type (such as Wi-Fi or cellular), a search error code and the number of TVs found and paired. It excludes recordings, titles, typed text, TV names, pairing codes, IP addresses and Wi-Fi names.

From build 46 on iPhone and iPad, you can turn on More → Usage Log. It is off by default. While on, it keeps daily totals for the last 7 days on your device: how often you use each type of button, shortcuts, the keyboard and seeking, how often connections succeed, fail, are canceled, time out or drop, failed pairings, wrong codes, commands the TV declines or the phone cannot send, and how long connecting takes. The text you share also includes the app and OS versions and whether the device is an iPhone or iPad. It never records typed text, titles, TV names, IP addresses or Wi-Fi names. The app does not upload it. It leaves the app only if you share it with a recipient you choose. Turning it off deletes it immediately. Device backups may include these totals.

Only tapping the submit button sends the preview over HTTPS. Cloudflare Workers processes it in plaintext, validates the format and encrypts it for the developer to troubleshoot using a private key. The inbox stores ciphertext, a random report number and an expiration time. **Reports expire after 14 days.** Network services handle connection information such as IP addresses separately from the report. If you use the system share sheet, the recipient and service you choose determine retention. Apple separately handles [TestFlight feedback and crash data](https://testflight.apple.com/).

To request access or early deletion, email [wheremote@yician0629.com](mailto:wheremote@yician0629.com) with your report number. Without that number we may be unable to locate a report. Do not include passwords or pairing codes. Cloudflare forwards support email to the developer’s Gmail. Your email address and message are used only for support and follow-up and kept as long as needed to resolve the request. The 14-day diagnostic expiry does not cover email. You can request email deletion.

### Your choices

Use Forget Device on each phone or tablet to remove a TV’s local pairing and name. You can also revoke access on the TV. Open More to end Lock Screen or Watch background control or hide inline YouTube controls. Revoke microphone and local network access in system settings. Disabling local network access affects discovery and control.

We require service providers processing data on our behalf to provide equivalent protection. GitHub handles web requests for this page. See the [Cloudflare](https://www.cloudflare.com/privacypolicy/) and [GitHub](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement) privacy notices. We will update this page and its effective date if practices change.
