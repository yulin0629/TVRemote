# TVRemote 診斷收件服務

App 只在使用者點「送出回報」時 POST 預覽文字至 HTTPS 的 `/v1/reports`。版本欄位接受 iOS、iPadOS 系統版本或 Android API 等級。Worker 會看到明文，依固定格式檢查後，以 AES-256-GCM 加密並用 RSA-OAEP SHA-256 包裝每份報告的金鑰。KV 只保存密文、隨機回報編號與 14 天到期時間。服務不提供讀取 API。編號只供查詢，不是密碼。

在已設定收件環境的 Mac 執行 `node read.mjs`，可讀最近 20 份回報。傳入完整編號可以查單筆。KV 索引同步可能稍有延遲。預設不另存解密結果。不要將真實報告、私鑰、帳號設定或存取權杖提交到 Git。

## 自行架設

1. 使用獨立的 Workers KV 命名空間。在本機以 OpenSSL 產生 RSA 私鑰，放在 `~/Library/Application Support/TVRemote/inbox.pem`，只允許目前使用者存取。私鑰遺失後將無法讀取之前的回報。
2. 把 `wrangler.example.json` 複製到上述資料夾的 `wrangler.json`。設定自己的 Worker 名稱、主程式絕對路徑、未使用的限流編號、KV 識別碼與 Base64 編碼的 SPKI 公鑰。私鑰不部署。查閱端需要環境變數 `CLOUDFLARE_ACCOUNT_ID` 及 `TVREMOTE_KV_TOKEN`，限定為所需的 KV 讀取權限即可。使用自己的環境時，可直接在 Reports 目錄執行 `node read.mjs`。
3. 執行 `node --test worker.test.mjs`。先用 Wrangler 本機測試，確認 GET `/health` 回傳 200、非法資料遭拒、合成報告可解密，再部署。服務限制每筆 16 KiB，每個 Cloudflare 節點每分鐘約 6 次提交。這是抑制濫用的措施，不能當成全球帳務上限。任何人都能提交合乎格式的事件，報告不是裝置身分證明。
4. 在本機 `Config/Local.xcconfig` 設定 `TVREMOTE_REPORT_HOST` 為自己的 HTTPS 主機名稱，不含協定或路徑。更改預覽格式時同步檢查收件端和讀取端的相容性，並**先部署收件服務，再發行 App**。第 45 版新增的五行（品牌、網路、錯誤碼、找到與配對數量）會被舊版服務退回。新版服務仍接受舊版 App 和 Android 的格式。
