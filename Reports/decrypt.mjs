import {privateDecrypt,createDecipheriv} from 'node:crypto'
import {valid} from './worker.mjs'

export function open(privateKey, id, envelope) {
  const bytes = s => Buffer.from(s, 'base64')
  const key = privateDecrypt({key:privateKey, oaepHash:'sha256'},bytes(envelope.key))
  const data = bytes(envelope.data)
  const cipher = createDecipheriv('aes-256-gcm',key,bytes(envelope.iv))
  cipher.setAAD(Buffer.from(id))
  cipher.setAuthTag(data.subarray(-16))
  const text = Buffer.concat([cipher.update(data.subarray(0,-16)),cipher.final()]).toString()
  if (!valid(text)) throw new Error('無法辨識回報格式')
  return text
}
