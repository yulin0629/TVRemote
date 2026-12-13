import {readFileSync} from 'node:fs'
import {open} from './decrypt.mjs'
import {homedir} from 'node:os'

const folder = homedir() + '/Library/Application Support/TVRemote/'
const privateKey = readFileSync(folder + 'inbox.pem')
const cfg = JSON.parse(readFileSync(folder + 'wrangler.json'))
const {CLOUDFLARE_ACCOUNT_ID: account, TVREMOTE_KV_TOKEN: token} = process.env
const base = 'https://api.cloudflare.com/client/v4/accounts/' + account +
  '/storage/kv/namespaces/' + cfg.kv_namespaces[0].id
const requested = process.argv[2]?.toUpperCase()
const isID = s => /^[0-9A-F]{12}$/.test(s)
if (requested && !isID(requested)) throw new Error('請輸入 12 碼回報編號')
async function api(path) {
  const response = await fetch(base + path, {headers:{authorization:'Bearer ' + token}, redirect:'error'})
  if (!response.ok) throw new Error('無法讀取收件匣 (' + response.status + ')')
  return response.json()
}
let cursor = '', reports = []
do {
  const page = await api('/keys?limit=1000&cursor=' + encodeURIComponent(cursor))
  reports.push(...page.result.filter(r=>isID(r.name) && r.expiration && (!requested || r.name===requested)))
  cursor = page.result_info?.cursor
} while (cursor)
if (!reports.length) console.log('目前沒有符合的回報。新回報可能稍後才會出現。')
for (const {name,expiration} of reports.sort((a,b)=>b.expiration-a.expiration).slice(0,20)) {
  const time = new Date((expiration-14*86400)*1000).toLocaleString('zh-TW',{timeZone:'Asia/Taipei'})
  console.log('\n── ' + time + '  #' + name + ' ──')
  console.log(open(privateKey,name,await api('/values/' + name)))
}
