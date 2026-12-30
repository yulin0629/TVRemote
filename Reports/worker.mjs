// Write only. Keep the accepted vocabulary in sync with Diagnostics.swift.
const title = /^TVRemote 問題回報 · (操作異常|音量或靜音沒反應|搜尋或配對失敗|連線中斷|按鍵或滑動異常|播放或進度異常|其他問題)$/
const version = /^TVRemote \d{1,3}(\.\d{1,3}){1,2} \(\d{1,6}\) · (?:(iOS|iPadOS) \d{1,3}(\.\d{1,3}){1,2}|Android \d{2,3})$/
const status = /^(未連線|連線中|請在三星電視上允許 TVRemote|正在取得配對碼|等待配對碼|驗證中|已連線)$/
const volume = /^電視回報 · 音量 (未知|\d{1,5}\/\d{1,5})(，未?靜音)?$/
const detail = /^(電視未提供音量控制|尚未收到音量回報|沒有播放狀態|有播放狀態|區域網路搜尋失敗|尚未找到電視)$/
// Build 45 and later add these five lines, in this order. Older apps and Android omit them.
const search = [
  /^電視品牌：(未選擇|Sony|Samsung|TCL|Xiaomi|BenQ|Sharp|Panasonic|Philips|Hisense|Google|LG|其他)$/,
  /^網路：(Wi-Fi|個人熱點|沒有網路|有線網路|行動網路，沒有 Wi-Fi|其他網路)$/,
  /^搜尋錯誤碼：(無|-?\d{1,6})$/,
  /^找到：Google TV \d{1,2} 台、Samsung \d{1,2} 台$/,
  /^配對過：\d{1,2} 台$/
]
const key = /^(點按|長按|放開|手機已送出) · (音量＋|音量－|靜音|電源|首頁|返回|上|下|左|右|確認|輸入來源|鍵盤|播放|暫停|播放或暫停|快轉|倒轉)$/
const event = /^(開始連線|開始配對|等待輸入配對碼|驗證配對|配對驗證未通過|已連線|連線結束|連線或配對逾時|連線或配對發生錯誤|電視拒絕操作|使用 App 捷徑|使用鍵盤傳送文字|要求調整播放進度|無法確認播放進度|手機傳送失敗)$/

export function valid(text) {
  const [info, history, ...extra] = text.split('\n\n最近 60 秒（最多 120 筆，由新到舊）\n')
  if (!history || extra.length || /[\r\u2028\u2029]/.test(text)) return false
  const [problem, app, state, ...details] = info.split('\n')
  const added = details.findIndex(s => search[0].test(s))
  if (added >= 0) {
    const lines = details.splice(added)
    if (lines.length !== search.length || !lines.every((s, i) => search[i].test(s))) return false
  }
  if (!title.test(problem) || !version.test(app) || !status.test(state) ||
      details.length > 2 || !details.every(s => detail.test(s) ||
        (s.startsWith('最近一次') && volume.test(s.slice(4))))) return false
  if (history === '這段時間沒有操作紀錄') return true
  const entries = history.split('\n')
  return entries.length <= 120 && entries.every(line => {
    const item = /^(?:[0-5]?\d\.\d|60\.0) 秒前  (.+)$/.exec(line)?.[1]
    return item && (volume.test(item) || key.test(item) || event.test(item))
  })
}

function encode(data) {
  return btoa(String.fromCharCode(...new Uint8Array(data)))
}

async function seal(publicKey, id, body) {
  const rsa = await crypto.subtle.importKey('spki', Uint8Array.from(atob(publicKey), c => c.charCodeAt(0)),
    { name: 'RSA-OAEP', hash: 'SHA-256' }, false, ['wrapKey'])
  const aes = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, true, ['encrypt'])
  const iv = crypto.getRandomValues(new Uint8Array(12))
  const key = await crypto.subtle.wrapKey('raw', aes, rsa, { name: 'RSA-OAEP' })
  const data = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: new TextEncoder().encode(id) }, aes, body)
  return JSON.stringify({key: encode(key), iv: encode(iv), data: encode(data)})
}

export default {
  async fetch(req, env) {
    const { pathname, search } = new URL(req.url)
    const reply = (status, value = {}) => Response.json(value, {status, headers: {'cache-control': 'no-store'}})
    if (pathname === '/health' && req.method === 'GET') return reply(200, {ok: true})
    if (pathname !== '/v1/reports' || search || req.method !== 'POST') return reply(404)
    if (req.headers.get('content-type') !== 'text/plain; charset=utf-8' ||
        req.headers.has('content-encoding')) return reply(415)
    const size = Number(req.headers.get('content-length'))
    if (!size || size > 16384) return reply(413)
    try {
      const { success } = await env.SUBMISSIONS.limit({ key: 'tvremote-v1' })
      if (!success) return reply(429)
      const body = await req.arrayBuffer()
      if (body.byteLength !== size || !valid(new TextDecoder().decode(body))) return reply(400)
      const id = crypto.randomUUID().slice(0, 13).replace('-', '').toUpperCase()
      await env.INBOX.put(id, await seal(env.PUBLIC_KEY, id, body), { expirationTtl: 14 * 86400 })
      return reply(201, {id})
    } catch {
      return reply(503)
    }
  }
}
