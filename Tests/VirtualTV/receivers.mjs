import assert from 'node:assert/strict'
import { createHash, randomBytes, randomInt, randomUUID, X509Certificate } from 'node:crypto'
import { readFileSync, writeFileSync } from 'node:fs'
import http from 'node:http'
import https from 'node:https'
import tls from 'node:tls'
import { WebSocketServer } from 'ws'

const credentials = { key: readFileSync('cert.key'), cert: readFileSync('cert.pem') }
const events = []
let challenge = ''
let pairedPeer
let volume = 12, muted = false
const sessions = { challenges: 0, controls: 0 }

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
    let step = 0, proof, buffer = Buffer.alloc(0)
    if (!pairing) {
      assert.equal(peer.fingerprint256, pairedPeer, 'unpaired Google client')
      sessions.controls++
      send(field(1, number(1, 623)))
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
        assert.equal(parse(message[90])[1].toString(), 'netflix://')
        events.push('Google Netflix')
        // Only the foreground package changes. No Cast playback state is available.
        send(field(20, field(1, field(12, Buffer.from('com.netflix.ninja')))))
      } else if (message[1]) {
        assert.equal(parse(message[1])[1], 623)
        send(field(2))
      } else if (message[2]) {
        send(field(40, number(1, 1)))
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

const duid = 'uuid:' + randomUUID()
const samsung = https.createServer(credentials, (req, res) => {
  assert.equal(req.url, '/api/v2/')
  res.end(JSON.stringify({
    device: { OS: 'Tizen', name: 'Samsung Test', duid, TokenAuthSupport: 'true' },
    isSupport: JSON.stringify({ remote_available: 'true', remote_fourDirections: 'true' })
  }))
})
let token = null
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
  })
})

const control = google(false)
// Rotate the server identity for subsequent connections. The journal stays cumulative.
const journal = http.createServer((req, res) => {
  res.setHeader('Cache-Control', 'no-store')
  if (req.method === 'POST' && req.url === '/pin/other') {
    control.setSecureContext({key: readFileSync('other.key'), cert: readFileSync('other.pem')})
    res.end('other')
  } else if (req.method === 'POST' && req.url === '/pin/original') {
    control.setSecureContext(credentials)
    res.end('original')
  } else if (req.url === '/challenge') res.end(challenge)
  else if (req.url === '/sessions') res.end(JSON.stringify(sessions))
  else if (req.url === '/events') res.end(JSON.stringify(events))
  else res.writeHead(404).end()
})
for (const [server, port] of [[google(true), 6467], [control, 6466], [samsung, 8002], [journal, 18217]]) {
  await new Promise(resolve => server.listen(port, '127.0.0.1', resolve))
}
writeFileSync('ready', '')
