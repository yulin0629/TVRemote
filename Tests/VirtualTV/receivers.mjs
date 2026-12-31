import assert from 'node:assert/strict'
import { createHash, randomBytes, randomInt, randomUUID, X509Certificate } from 'node:crypto'
import { readFileSync, writeFileSync } from 'node:fs'
import { createSocket } from 'node:dgram'
import http from 'node:http'
import https from 'node:https'
import tls from 'node:tls'
import { WebSocketServer } from 'ws'

const credentials = { key: readFileSync('cert.key'), cert: readFileSync('cert.pem') }
const events = []
let challenge = ''
const sony = process.argv.includes('--sony')
const bravia = process.argv.includes('--bravia-2015')
let googleOn = true, samsungOn = true
let wakeScenario = ''
let standbyWithSocket = false
let pairedPeer
let inputList = 'fallback'
let registration, pin, activeInput, nextInput, sonyFailure
const grant = 'auth=' + randomBytes(24).toString('hex')
let volume = 12, muted = false
const sessions = { challenges: 0, controls: 0 }
const apps = { 'https://www.youtube.com/watch?v=M7lc1UVf-VE': ['Video', 'com.google.android.youtube.tv'],
  'netflix://': ['Netflix', 'com.netflix.ninja'],
  'https://app.primevideo.com': ['Prime', 'com.amazon.amazonvideo.livingroom'],
  home: ['Home', 'com.google.android.apps.tv.launcherx'] }
let showApp

// Remote v2 uses length-delimited frames. Only wire types 0 and 2 occur here.
const concat = (...parts) => Buffer.concat(parts)
function varint(n) {
  const bytes = []
  while (n >= 128) {
    bytes.push((n & 127) | 128)
    n >>>= 7
  }
  return Buffer.from([...bytes, n])
}
function readInt(buf) {
  let n = 0
  for (let i = 0; i < 5; i++) {
    if (i === buf.length) return null
    n += (buf[i] & 127) * 128 ** i
    if (buf[i] < 128) return [n, i + 1]
  }
  throw Error('invalid varint')
}
const frame = data => concat(varint(data.length), data)
const number = (key, n) => concat(varint(key * 8), varint(n))
const field = (key, data = Buffer.alloc(0)) => concat(varint(key * 8 + 2), frame(data))

function parse(buf) {
  const fields = {}
  while (buf.length) {
    const [tag, i] = readInt(buf)
    const [value, j] = readInt(buf.subarray(i))
    buf = buf.subarray(i + j)
    assert([0, 2].includes(tag % 8) && tag >= 8)
    const id = Math.floor(tag / 8)
    assert(!Object.hasOwn(fields, id), 'duplicate field')
    if (tag % 8 === 0) fields[id] = value
    else {
      assert(value <= buf.length)
      fields[id] = buf.subarray(0, value)
      buf = buf.subarray(value)
    }
  }
  return fields
}

function rsaBytes(cert) {
  const { n, e } = new X509Certificate(cert).publicKey.export({ format: 'jwk' })
  return concat(Buffer.from(n, 'base64url'), Buffer.from(e, 'base64url'))
}

function google(pairing) {
  return tls.createServer({ ...credentials, requestCert: true, rejectUnauthorized: false }, socket => {
    const peer = socket.getPeerCertificate()
    assert(peer?.raw)
    const send = data => socket.write(frame(data))
    const reportVolume = () => send(field(50, concat(number(6, 25), number(7, volume), number(8, Number(muted)))))
    const foreground = name => send(field(20, field(1, field(12, Buffer.from(name)))))
    let step = 0, proof, buffer = Buffer.alloc(0)
    if (!pairing) {
      showApp = foreground
      assert.equal(peer.fingerprint256, pairedPeer, 'unpaired Google client')
      sessions.controls++
      const model = bravia ? field(1, Buffer.from('BRAVIA 4K 2015')) : Buffer.alloc(0)
      const vendor = sony ? field(2, concat(model, field(2, Buffer.from('Sony')))) : Buffer.alloc(0)
      send(field(1, concat(number(1, 623), vendor)))
    }
    function handle(message) {
      if (pairing) {
        assert(message[1] === 2 && message[2] === 200 && message[[10, 20, 30, 40][step]])
        if (step === 2) {
          sessions.challenges++
          const nonce = randomBytes(2)
          proof = createHash('sha256').update(rsaBytes(peer.raw))
            .update(rsaBytes(credentials.cert)).update(nonce).digest()
          challenge = concat(proof.subarray(0, 1), nonce).toString('hex').toUpperCase()
        }
        if (step === 3) {
          assert(proof.equals(parse(message[40])[1]), 'invalid proof')
          assert(!pairedPeer, 'unexpected second pairing')
          pairedPeer = peer.fingerprint256
          challenge = ''
        }
        send(concat(number(1, 2), number(2, 200), field([11, 20, 31, 41][step++])))
      } else if (message[10]) {
        const key = parse(message[10])
        events.push(['Google', key[1], key[2]].join(' '))
        if (key[1] >= 243 && key[1] <= 246) {
          assert.equal(key[2], 3)
          assert(bravia && googleOn)
          if (key[1] === 246) {
            // A RemoteError may include the specific rejected RemoteKeyInject.
            send(field(3, concat(number(1, 1), field(2, field(10, message[10])))))
          }
          return
        }
        if (key[1] === 126 || key[1] === 127) updatePlayer?.(key[1])
        if (key[1] === 26 || key[1] === 224) {
          assert.equal(key[2], 3)
          if (bravia) {
            // This panel stays asleep after WAKEUP, even with Remote v2 connected.
            if (key[1] === 224) return
            googleOn = !googleOn
            if (wakeScenario === 'lost-reply') {
              assert(googleOn)
              wakeScenario = ''
              return
            }
            const report = field(40, googleOn ? number(1, 1) : Buffer.alloc(0))
            setTimeout(() => { if (!socket.destroyed) send(report) }, googleOn ? 650 : 1600)
            return
          }
          assert.equal(googleOn, key[1] === 26, 'Do not toggle when asleep or wake an active receiver')
          // A sleeping BRAVIA can leave a control socket open but silent.
          // Ignore the key until the adapter wakes. The next handshake reports power.
          if (sony && key[1] === 26) standbyWithSocket = true
          if (standbyWithSocket && key[1] === 224) return
          googleOn = key[1] === 224
          send(field(40, googleOn ? number(1, 1) : Buffer.alloc(0)))
        }
        if (key[1] === 24) volume = Math.min(25, volume + 1)
        else if (key[1] === 25) volume = Math.max(0, volume - 1)
        else if (key[1] === 164) muted = !muted
        else return
        reportVolume()
      } else if (message[21]) {
        const text = parse(parse(parse(message[21])[3])[2])
        assert.equal(text[1], text[3].toString().length)
        assert.equal(text[2], text[1])
        assert.equal(text[3].toString(), 'test42')
        events.push('Google text')
      } else if (message[90]) {
        const app = apps[parse(message[90])[1].toString()]
        assert(app)
        events.push('Google ' + app[0])
        // Only the foreground package changes. No Cast playback state is available.
        foreground(app[1])
      } else if (message[1]) {
        assert.equal(parse(message[1])[1], 623)
        send(field(2))
      } else if (message[2]) {
        // A report can predate a wake by another remote.
        if (wakeScenario === 'settling') {
          wakeScenario = ''
          send(field(40))
        }
        send(field(40, googleOn ? number(1, 1) : Buffer.alloc(0)))
        reportVolume()
      }
    }
    socket.on('data', chunk => {
      buffer = concat(buffer, chunk)
      while (buffer.length) {
        const header = readInt(buffer)
        if (!header) return
        const [length, offset] = header
        assert(length > 0 && length <= 65536)
        if (buffer.length < length + offset) return
        handle(parse(buffer.subarray(offset, offset + length)))
        buffer = buffer.subarray(offset + length)
      }
    })
  })
}

// Use the existing control connection for play/pause. Cast independently
// reports the session and acknowledges the timestamp requested by the phone.
let updatePlayer
function castReceiver(socket) {
  assert(pairedPeer)
  const media = 'urn:x-cast:com.google.cast.media'
  const mdx = 'urn:x-cast:com.google.youtube.mdx'
  const receiver = 'urn:x-cast:com.google.cast.receiver'
  const transport = 'movie-session'
  let buffer = Buffer.alloc(0), position = 282, playing = false, live = false
  const text = (key, value) => field(key, Buffer.from(value))
  function send(source, namespace, body) {
    const data = concat(number(1, 0), text(2, source), text(3, 'sender-0'),
      text(4, namespace), number(5, 0), text(6, JSON.stringify(body)))
    const size = Buffer.alloc(4)
    size.writeUInt32BE(data.length)
    socket.write(concat(size, data))
  }
  function status() {
    send(transport, media, { type: 'MEDIA_STATUS', status: [{
      mediaSessionId: 73, currentTime: position, playerState: playing ? 'PLAYING' : 'PAUSED',
      supportedMediaCommands: live ? 1 : 3,
      media: { streamType: live ? 'LIVE' : 'BUFFERED', duration: 880, metadata: { title: 'Cast Test' } }
    }] })
  }
  function handle(message) {
    const namespace = message[4].toString(), target = message[3].toString()
    const body = JSON.parse(message[6])
    if (namespace === receiver && body.type === 'GET_STATUS') {
      assert.equal(target, 'receiver-0')
      send(target, receiver, { type: 'RECEIVER_STATUS', status: {
        applications: [{ displayName: 'YouTube', transportId: transport, namespaces: [{ name: media }, { name: mdx }] }]
      } })
    }
    if (namespace === mdx) {
      assert.equal(target, transport)
      assert.equal(body.type, 'getMdxSessionStatus')
      return send(transport, mdx, { type: 'mdxSessionStatus', data: { screenId: 'S'.repeat(64) } })
    }
    if (namespace !== media) return
    assert.equal(target, transport)
    if (body.type === 'SEEK') {
      assert(!live && body.mediaSessionId === 73)
      assert(Number.isFinite(body.currentTime) && body.currentTime >= 0 && body.currentTime <= 880)
      position = body.currentTime
      events.push(['SEEK', Math.round(position), body.resumeState].join(' '))
    } else assert.equal(body.type, 'GET_STATUS')
    status()
  }
  // The fixture changes to a live stream after the final pause.
  function key(code) {
    playing = code === 126
    live = code === 127
    status()
  }
  updatePlayer = key
  socket.on('close', () => { if (updatePlayer === key) updatePlayer = undefined })
  socket.on('data', bytes => {
    buffer = concat(buffer, bytes)
    while (buffer.length >= 4) {
      const size = buffer.readUInt32BE()
      assert(size > 0 && size <= 65536)
      if (buffer.length < size + 4) return
      handle(parse(buffer.subarray(4, 4 + size)))
      buffer = buffer.subarray(4 + size)
    }
  })
}
if (process.argv.includes('--cast')) {
  const cast = tls.createServer({ key: readFileSync('cast.key'), cert: readFileSync('cast.pem') }, castReceiver)
  await new Promise(resolve => cast.listen(8009, '127.0.0.1', resolve))
}

const duid = 'uuid:' + randomUUID()
const samsung = https.createServer(credentials, (req, res) => {
  assert.equal(req.url, '/api/v2/')
  res.end(JSON.stringify({
    device: { OS: 'Tizen', name: 'Samsung Test', duid, TokenAuthSupport: 'true',
      PowerState: samsungOn ? 'on' : 'standby', networkType: 'wireless', wifiMac: '02:11:22:33:44:55' },
    isSupport: JSON.stringify({ remote_available: 'true', remote_fourDirections: 'true' })
  }))
})
let token = null
let level = 11, silent = false, youtube = true
const ws = new WebSocketServer({ server: samsung, path: '/api/v2/channels/samsung.remote.control' })
ws.on('connection', (client, req) => {
  const params = new URL(req.url, 'https://localhost').searchParams
  assert.equal(params.get('name'), Buffer.from('TVRemote').toString('base64'))
  assert(params.get('token') === token, 'unexpected Samsung grant')
  const data = token ? { id: 'test' } : { token: token = String(randomInt(10000000, 100000000)) }
  client.send(JSON.stringify({ event: 'ms.channel.connect', data }))
  client.on('message', raw => {
    const { method, params } = JSON.parse(raw)
    assert.equal(method, 'ms.remote.control')
    assert.equal(params.TypeOfRemote, 'SendRemoteKey')
    assert.equal(params.Option, 'false')
    events.push(['Samsung', params.Cmd, params.DataOfCmd].join(' '))
    if (params.DataOfCmd === 'KEY_POWER') {
      assert.equal(params.Cmd, 'Click')
      assert.equal(samsungOn, true, 'Never use a toggle to wake a sleeping TV')
      samsungOn = false
      client.close()
    }
    if (params.DataOfCmd === 'KEY_VOLUP') level++
    if (params.DataOfCmd === 'KEY_VOLDOWN') level--
    if (params.DataOfCmd === 'KEY_MUTE') silent = !silent
    if (params.DataOfCmd === 'KEY_HOME') youtube = false
  })
})

// Switching TVs can cancel a status request while its body is still in flight.
async function requestBody(req) {
  let body = ''
  try {
    for await (const bytes of req) body += bytes
  } catch (error) {
    if (error.code === 'ECONNRESET' && !req.complete) return null
    throw error
  }
  return body
}

// A Samsung can return local status without accepting unpaired remote commands.
const rendering = http.createServer(async (req, res) => {
  assert(token)
  if (req.url === '/RenderingControl_1.xml') {
    return res.end('<scpd><serviceStateTable><stateVariable><name>Volume</name><allowedValueRange><minimum>0</minimum><maximum>100</maximum><step>1</step></allowedValueRange></stateVariable></serviceStateTable></scpd>')
  }
  assert.equal(req.method, 'POST')
  assert.equal(req.url, '/upnp/control/RenderingControl1')
  const ns = 'urn:schemas-upnp-org:service:RenderingControl:1'
  const action = req.headers.soapaction
  const field = action === `"${ns}#GetVolume"` ? 'Volume' : 'Mute'
  assert.equal(action, `"${ns}#Get${field}"`)
  const body = await requestBody(req)
  if (body === null) return
  assert(body.includes(`<u:Get${field} xmlns:u="${ns}"><InstanceID>0</InstanceID><Channel>Master</Channel>`))
  const value = field === 'Volume' ? level : Number(silent)
  res.end(`<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:Get${field}Response xmlns:u="${ns}"><Current${field}>${value}</Current${field}></u:Get${field}Response></s:Body></s:Envelope>`)
})
const dial = http.createServer((req, res) => {
  assert(token)
  assert.equal(req.method, 'GET')
  assert.equal(req.url, '/ws/app/YouTube')
  res.end(`<service xmlns="urn:dial-multiscreen-org:schemas:dial"><name>YouTube</name><state>${youtube ? 'running' : 'stopped'}</state><additionalData><screenId>${'S'.repeat(64)}</screenId></additionalData></service>`)
})

let loungeOpens = 0
async function lounge(req, res, url) {
  assert((token || (pairedPeer && updatePlayer)) && youtube)
  const body = await requestBody(req)
  if (body === null) return
  const form = new URLSearchParams(body)
  const frame = (...events) => {
    const data = JSON.stringify(events)
    return res.end(Buffer.byteLength(data) + '\n' + data)
  }
  if (url.pathname === '/api/lounge/pairing/get_lounge_token_batch') {
    const screenId = form.get('screen_ids')
    assert.equal(screenId, 'S'.repeat(64))
    return res.end(JSON.stringify({ screens: [{ screenId, loungeToken: 'fixture' }] }))
  }
  assert.equal(url.pathname, '/api/lounge/bc/bind')
  if (form.get('device') === 'REMOTE_CONTROL') {
    assert.equal(form.get('loungeIdToken'), 'fixture')
    assert(loungeOpens < 3, 'Lounge should only open after explicit interaction')
    loungeOpens++
    const sessions = [[0, ['c', 'session']], [1, ['S', 'test']]]
    if (token && loungeOpens === 1) {
      const devices = [{ type: 'LOUNGE_SCREEN', deviceInfo: JSON.stringify({ clientName: 'TVHTML5_FOR_KIDS' }) }]
      sessions.push([2, ['loungeStatus', { devices: JSON.stringify(devices) }]])
    }
    return frame(...sessions)
  }
  assert.equal(url.searchParams.get('SID'), 'session')
  if (req.method === 'GET') {
    if (token && loungeOpens <= 2) return frame([3, ['loungeScreenDisconnected', { reason: 'crayolaUnsupported' }]])
    const videoId = 'abcdefghijk'
    return frame([2, ['nowPlaying', { videoId, mdxExpandedReceiverVideoIdList: videoId + ',lmnopqrstuv' }]],
                 [3, ['onPlaybackSpeedChanged', { playbackSpeed: '1' }]],
                 [4, ['onAutoplayModeChanged', { autoplayMode: 'ENABLED' }]],
                 [5, ['onSubtitlesTrackChanged', { videoId, languageCode: 'zh-TW' }]])
  }
  assert(form.get('req0__sc') === 'getNowPlaying' || form.get('TYPE') === 'terminate')
  res.end('OK')
}

const control = google(false)
// Rotate the server identity for subsequent connections. The journal stays cumulative.
const journal = http.createServer(async (req, res) => {
  res.setHeader('Cache-Control', 'no-store')
  const url = new URL(req.url, 'http://localhost')
  if (bravia && req.method === 'POST' && ['/pin/ports', '/pin/no-ports'].includes(url.pathname)) {
    inputList = url.pathname.slice(5)
    return res.end(inputList)
  }
  if (bravia && req.method === 'POST' && ['/pin/expired', '/pin/redirect'].includes(req.url)) {
    sonyFailure = req.url.slice(5)
    return res.end(sonyFailure)
  }
  assert.notEqual(req.url, '/unexpected', 'the receiver must not be able to redirect a local command')
  if (bravia && req.url === '/sony-pin') return res.end(pin || '')
  if (url.pathname.startsWith('/sony/')) {
    assert(sony && pairedPeer && googleOn)
    // Opening More asks any Sony for its inputs. One without this API must not stop the remote.
    if (!bravia) return res.writeHead(404).end()
    assert.equal(req.method, 'POST')
    const body = await requestBody(req)
    if (body === null) return
    const request = JSON.parse(body)
    assert.equal(request.version, '1.0')
    const reply = result => res.end(JSON.stringify({ id: request.id, result }))
    if (url.pathname === '/sony/accessControl') {
      assert.equal(req.headers.cookie, undefined)
      assert.equal(request.method, 'actRegister')
      assert.equal(request.params[0].level, 'private')
      assert(request.params[0].clientid && request.params[0].nickname)
      assert.deepEqual(request.params[1], [{ function: 'WOL', value: 'no' }])
      if (!req.headers.authorization) {
        registration = request.params
        pin = String(randomInt(10000)).padStart(4, '0')
        events.push('Sony PIN')
      } else {
        assert.deepEqual(request.params, registration)
        assert(pin)
        const valid = req.headers.authorization === 'Basic ' + Buffer.from(':' + pin).toString('base64')
        pin = undefined
        events.push(valid ? 'Sony paired' : 'Sony rejected')
        if (valid) {
          res.setHeader('Set-Cookie', grant + '; Path=/sony/; Max-Age=3600; HttpOnly')
          return reply([])
        }
      }
      return res.writeHead(401, { 'WWW-Authenticate': 'Basic realm="BRAVIA"' }).end()
    }
    assert.equal(req.headers.authorization, undefined)
    if (['setPlayContent', 'getPlayingContentInfo'].includes(request.method)) {
      assert.equal(url.pathname, '/sony/avContent')
      assert(req.headers.cookie === grant)
      if (request.method === 'setPlayContent') {
        const uri = request.params[0].uri
        assert.deepEqual(request.params, [{ uri }])
        assert.match(uri, /^extInput:hdmi\?port=[24]$/)
        events.push('Sony ' + uri)
        if (sonyFailure === 'redirect') {
          sonyFailure = undefined
          return res.writeHead(307, { Location: '/unexpected' }).end()
        }
        if (sonyFailure === 'expired') {
          sonyFailure = undefined
          return res.end(JSON.stringify({ id: request.id, error: [401, 'Unauthorized'] }))
        }
        if (uri.endsWith('2')) nextInput = uri
        // A 200 for HDMI 4 without a change must never mark it selected.
        return reply([])
      }
      assert.deepEqual(request.params, [])
      const current = activeInput || 'tv:dvbt?trip=1'
      if (nextInput) {
        activeInput = nextInput
        nextInput = undefined
        // Some sets have no reportable input during a transition.
        return res.end(JSON.stringify({ id: request.id, error: [7, 'Illegal State'] }))
      }
      return reply([{ uri: current }])
    }
    assert.equal(req.headers.cookie, undefined)
    assert.deepEqual(request.params, [])
    if (url.pathname === '/sony/avContent') {
      assert.equal(request.method, 'getCurrentExternalInputsStatus')
      if (inputList === 'ports') {
        const ports = [3, 2, 1, 4].map(port => ({ uri: 'extInput:hdmi?port=' + port, connection: port === 2 }))
        return res.end(JSON.stringify({ id: request.id, result: [ports] }))
      }
      // A KD-65X8500D returned 500 while still serving its controller key list.
      return res.writeHead(500).end(JSON.stringify({ error: [500, 'Internal Server Error'] }))
    }
    assert.equal(request.method, 'getRemoteControllerInfo')
    if (inputList === 'no-ports') return res.writeHead(403).end()
    const names = ['Input', 'Hdmi4', 'Hdmi2', 'Hdmi4', 'Hdmi10', 'Hdmi02', 'PowerOff']
    return res.end(JSON.stringify({ id: request.id, result: [{ type: 'IR_REMOTE' }, names.map(name => ({ name }))] }))
  }
  // Someone picks an app with another remote.
  if (req.method === 'POST' && ['/pin/home', '/pin/prime'].includes(req.url)) {
    showApp((req.url === '/pin/home' ? apps.home : apps['https://app.primevideo.com'])[1])
    return res.end(req.url.slice(5))
  }
  if (url.pathname.startsWith('/api/lounge/')) return lounge(req, res, url)
  // Another app sharing a video. Nothing is loaded from YouTube.
  if (url.pathname === '/share') {
    res.setHeader('Content-Type', 'text/html')
    return res.end(`<meta name=viewport content="width=device-width"><button style="font-size:40px;padding:60px"
      onclick="navigator.share({ url: 'https://youtu.be/M7lc1UVf-VE' })">Send</button>`)
  }
  if (url.pathname === '/oembed') return res.end(JSON.stringify({ title: 'Test video' }))
  const scenarios = ['/pin/already-on', '/pin/already-off', '/pin/settling', '/pin/lost-reply']
  if (bravia && req.method === 'POST' && scenarios.includes(req.url)) {
    wakeScenario = req.url.slice(5)
    // A separate remote can change power without updating the original socket.
    if (wakeScenario !== 'lost-reply') googleOn = wakeScenario !== 'already-off'
    res.end(wakeScenario)
  } else if (sony && req.method === 'POST' && req.url === '/pin/sleep') {
    googleOn = false
    if (bravia) wakeScenario = 'lost-datagram'
    control.close(() => res.end('sleep'))
  } else if (bravia && req.method === 'POST' && req.url === '/pin/manual-on') {
    googleOn = true
    wakeScenario = ''
    control.listen(6466, '127.0.0.1', () => res.end('manual-on'))
  } else if (req.method === 'POST' && req.url === '/pin/samsung-off') {
    samsung.close(() => res.end('samsung-off'))
    samsung.closeAllConnections()
  } else if (req.method === 'POST' && req.url === '/pin/other') {
    control.setSecureContext({key: readFileSync('other.key'), cert: readFileSync('other.pem')})
    res.end('other')
  } else if (req.method === 'POST' && req.url === '/pin/original') {
    control.setSecureContext(credentials)
    res.end('original')
  } else if (req.url === '/challenge') res.end(challenge)
  else if (req.url === '/lounge-opens') res.end(String(loungeOpens))
  else if (req.url === '/sessions') res.end(JSON.stringify(sessions))
  else if (req.url === '/events') res.end(JSON.stringify(events))
  else res.writeHead(404).end()
})
for (const [server, port] of [[google(true), 6467], [control, 6466], [samsung, 8002], [rendering, 9197], [dial, 8080], [journal, 18217]]) {
  await new Promise(resolve => server.listen(port, '127.0.0.1', resolve))
}
// The disposable simulator build redirects wake datagrams
// to an unprivileged port on loopback. Never broadcast from a test.
const wake = createSocket('udp4')
wake.on('message', data => {
  if (sony) {
    assert.equal(data.toString('hex'), 'ff'.repeat(6) + '001122334455'.repeat(16))
    if (!bravia) assert.equal(googleOn, false)
    events.push('Sony wake')
    if (wakeScenario === 'lost-datagram') {
      wakeScenario = ''
      return
    }
    if (bravia && control.listening) return
    if (standbyWithSocket) {
      standbyWithSocket = false
      googleOn = true
      return
    }
    assert.equal(control.listening, false)
    setTimeout(() => control.listen(6466, '127.0.0.1'), 650)
    return
  }
  assert.equal(data.toString('hex'), 'ff'.repeat(6) + '021122334455'.repeat(16))
  assert.equal(samsungOn, false)
  events.push('Samsung wake')
  samsungOn = true
})
await new Promise(resolve => wake.bind(18218, '127.0.0.1', resolve))
writeFileSync('ready', '')
