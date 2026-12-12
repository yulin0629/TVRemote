# Google TV 端的 Netflix 播放同步

這是選用的 Android TV 測試版。1.1 版將 Netflix 的播放狀態、進度、片長和可用操作傳給已配對的裝置。配對裝置能在區域網路內要求跳轉、開關字幕或切換上一個、下一個。一般遙控、YouTube 和 Cast 不需要它。未提供商店下載。

## 自行建置和安裝

在 macOS 安裝 JDK 17、Android SDK Platform 35、Build Tools 36.0.0 和 Platform Tools。將 `ANDROID_HOME` 指向 SDK，確認 `java`、`javac`、`jar`、`keytool`、`openssl`、`zip` 和 `adb` 在搜尋路徑。從專案根目錄執行以下指令。

```sh
TVCompanion/build.sh
adb devices
adb -s "電視的裝置識別碼" install -r TVCompanion/build/TVRemote.apk
```

請先依 [Android 偵錯橋接器說明](https://developer.android.com/tools/adb)授權自己的開發機，並將指令中的識別碼換成對應電視。安裝後即可關閉無線偵錯。建置工具將更新用的簽署金鑰和密碼留在本機 `~/.local/share/TVRemote/android/`，請妥善保管，勿加入 Git。

使用同一把金鑰更新 1.0.x 會保留已配對的裝置。這些裝置更新手機 App 後也能使用新控制。若有不再信任的裝置，請先在電視上解除所有手機配對。搭配舊版手機時仍只回傳播放狀態。

## 啟用與停用

依[手機端配對說明](../README.md#netflix-播放同步選用)操作。Android 以[通知存取權](https://developer.android.com/reference/android/media/session/MediaSessionManager#getActiveSessions(android.content.ComponentName))開放媒體工作階段。若系統不提供這項權限，仍可使用基本遙控。程式透過[通知篩選設定](https://developer.android.com/reference/android/service/notification/NotificationListenerService#META_DATA_DEFAULT_FILTER_TYPES)排除所有類別，不處理通知內容。

- 六碼限用一次。離開配對畫面、超過兩分鐘、輸錯五次或已成功配對時，必須再產生新碼。電視接受配對後會隱藏六碼並顯示「已配對」，手機顯示「已連線」才表示同步已建立。
- 手機的「解除此裝置的同步」會移除本機同步憑證，保留原遙控連線。若手機遺失，請在電視端選「解除所有手機配對」，使舊憑證全部失效。
- 在電視的通知存取設定撤銷權限可停止服務。這不會清除已授權的手機。若要移除所有配對，請先執行「解除所有手機配對」。

初次配對採首次信任，僅限可信任的家用網路。請勿將 TCP 7961 轉送至網際網路。詳見[連線方式與實測範圍](../docs/verification.md#netflix-播放狀態)。
