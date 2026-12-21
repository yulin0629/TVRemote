import assert from 'node:assert/strict'
import {test} from 'node:test'
import {execFileSync} from 'node:child_process'
import {readFileSync} from 'node:fs'
import {generateKeyPairSync} from 'node:crypto'
import worker, {valid} from './worker.mjs'
import {open} from './decrypt.mjs'

const report = ['TVRemote 問題回報 · 音量或靜音沒反應','TVRemote 1.0 (19) · iOS 27.2',
  '已連線','最近一次電視回報 · 音量 12/25，未靜音','沒有播放狀態','',
  '最近 60 秒（最多 120 筆，由新到舊）','0.2 秒前  手機已送出 · 音量＋'].join('\n')
const post = body => new Request('https://example.org/v1/reports',{method:'POST',
  headers:{'content-type':'text/plain; charset=utf-8','content-length':String(Buffer.byteLength(body))},body})

test('only accept fixed fields, authenticated ciphertext and 14-day expiration',async()=>{
  const {publicKey,privateKey} = generateKeyPairSync('rsa',{modulusLength:2048})
  const records = []
  const env = { PUBLIC_KEY:publicKey.export({type:'spki',format:'der'}).toString('base64'),
    INBOX:{put:async(...args)=>records.push(args)},SUBMISSIONS:{limit:async()=>({success:true})} }
  for (const text of [report+'\nWi-Fi',report.replace('已連線','192.0.2.9'),report.replace('0.2 秒','61.1 秒'),
    report.replace('音量＋','個人文字'),report+'\n0.2 秒前  已連線'.repeat(120)]) {
    assert.equal((await worker.fetch(post(text),env)).status,400)
  }
  assert.equal(records.length,0)
  const res = await worker.fetch(post(report),env)
  assert.equal(res.status,201)
  const [[id,payload,opts]] = records
  assert.equal((await res.json()).id,id)
  assert.equal(opts.expirationTtl,1209600)
  assert.equal(payload.includes('音量'),false)
  assert.equal(open(privateKey,id,JSON.parse(payload)),report)
  assert.throws(()=>open(privateKey,id+'x',JSON.parse(payload)))
  env.SUBMISSIONS.limit=async()=>({success:false})
  assert.equal((await worker.fetch(post(report),env)).status,429)
  assert.equal(records.length,1)
})

test('Android diagnostics use the same restricted fields',()=>{
  const android=report.replace('iOS 27.2','Android 35')
  assert.equal(valid(android),true)
  assert.equal(valid(android.replace('Android 35','Android Private TV')),false)
  assert.equal(valid(android+'\nWiFi'),false)
})

test('Samsung approval accepts only the fixed iOS status, without a device name',()=>{
  const pending = ['TVRemote 問題回報 · 搜尋或配對失敗','TVRemote 1.0 (29) · iOS 27.3',
    '請在三星電視上允許 TVRemote','','最近 60 秒（最多 120 筆，由新到舊）','0.2 秒前  開始配對'].join('\n')
  assert.equal(valid(pending),true)
  assert.equal(valid(pending.replace('三星電視','客廳三星電視')),false)
})

// Run on a Mac with the app's Swift types. The portable checks do not require an Apple SDK.
test('accept every Apple remote key and action', {skip: process.platform !== 'darwin'}, () => {
  const source = ['Wire', 'Events'].map(name =>
    readFileSync(new URL('../TVRemote/' + name + '.swift', import.meta.url), 'utf8')).join('\n')
  const history = execFileSync('xcrun', ['swift', '-'], {encoding: 'utf8', input: source + `
extension TVKey: CaseIterable {}
extension TVKey.Action: CaseIterable {}
let time = ContinuousClock.now
for key in TVKey.allCases {
    var log = Diagnostics()
    for action in TVKey.Action.allCases { log.record(.requested(key, action), at: time) }
    log.record(.sent(key), at: time)
    for row in log.history(at: time) { print(row) }
}
`})
  for (const row of history.trim().split('\n')) {
    assert.ok(valid(report.slice(0, report.lastIndexOf('\n') + 1) + row), row)
  }
})
