// Single process behind a dedicated TLS proxy. Preserve Host, overwrite
// X-Forwarded-Proto and keep the listener off the public network.
import {createHash} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {createServer} from 'node:http'
import {fileURLToPath} from 'node:url'

const lifetime = 5 * 60_000
const capacity = 512
const loopback = new Set(['127.0.0.1', 'localhost', '[::1]', '::1'])
const asset = file => readFileSync(new URL(file, import.meta.url))
const digest = token => createHash('sha256').update(token).digest('hex')
const secret = token => typeof token === 'string' && /^[0-9a-f]{64}$/.test(token)
const policy = "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

function validateOrigin(value) {
  if (!URL.canParse(value)) throw new Error('Set CONNECT_ORIGIN to the exact HTTPS origin')
  const url = new URL(value)
  const test = url.protocol === 'http:' && loopback.has(url.hostname)
  if (value !== url.origin || url.port === '0' || url.hostname.includes('*') ||
      (!test && url.protocol !== 'https:')) {
    throw new Error('Expected a canonical HTTPS origin or explicit HTTP loopback test origin')
  }
  return url
}

// Independent, process-wide budgets per ten seconds. Leave room for every TV
// to poll once per two seconds, even during a burst of new pairings.
function budget(limit) {
  let start = 0, count = 0
  return time => {
    if (time - start >= 10_000) {
      start = time
      count = 0
    }
    return ++count <= limit
  }
}

export function createRelay({origin, now = () => performance.now()}) {
  const {host, protocol} = validateOrigin(origin)
  const secure = protocol === 'https:'
  const files = new Map([
    ['/', ['text/html', asset('index.html')]],
    ['/phone.js', ['text/javascript', asset('phone.js')]],
    ['/phone.css', ['text/css', asset('phone.css')]]
  ])
  const limits = new Map([
    ['/v1/open', budget(32)], ['/v1/send', budget(128)],
    ['/v1/take', budget(4096)], ['/v1/cancel', budget(512)]
  ])
  const sessions = new Map()
  function expire(time) {
    // Entries are inserted in expiration order and polling never extends them.
    for (const [key, session] of sessions) {
      if (session.until > time) break
      sessions.delete(key)
    }
  }

  function exchange(path, body, reply) {
    if (!body || typeof body !== 'object' || Array.isArray(body)) return reply(400)
    const {read, write, envelope} = body
    const sending = path === '/v1/send'
    const fields = Object.keys(body).length
    const time = now()
    expire(time)
    if (path === '/v1/open') {
      if (fields !== 2 || !secret(read) || !secret(write) || read === write) return reply(400)
      const reader = digest(read), writer = digest(write)
      if (sessions.has(reader) || sessions.has(writer)) return reply(409)
      if (sessions.size >= capacity * 2) return reply(429)
      const session = {reader, writer, until: time + lifetime, envelope: null, closed: false}
      sessions.set(reader, session)
      sessions.set(writer, session)
      return reply(201)
    }
    if (sending) {
      if (fields !== 2 || !secret(write) || typeof envelope !== 'string' ||
          envelope.length % 2 || !/^[0-9a-f]{58,24000}$/.test(envelope)) return reply(400)
    } else if (fields !== 1 || !secret(read)) return reply(400)

    const key = digest(sending ? write : read)
    const session = sessions.get(key)
    if (!session || session.closed || key !== (sending ? session.writer : session.reader)) return reply(410)
    if (sending) {
      if (session.envelope) return reply(410)
      session.envelope = envelope
      return reply(204)
    }
    if (path === '/v1/take' && !session.envelope) return reply(204)
    // Commit synchronously before replying. Keep both hashes reserved until
    // expiry so a replayed open cannot reactivate the QR after take or cancel.
    const value = session.envelope
    session.closed = true
    session.envelope = null
    return path === '/v1/take' ? reply(200, value) : reply(204)
  }

  const server = createServer({
    joinDuplicateHeaders: true,
    headersTimeout: 5_000, requestTimeout: 10_000, connectionsCheckingInterval: 1_000
  }, async (req, res) => {
    res.setHeader('Cache-Control', 'no-store')
    res.setHeader('Referrer-Policy', 'no-referrer')
    res.setHeader('X-Content-Type-Options', 'nosniff')
    res.setHeader('X-Frame-Options', 'DENY')
    res.setHeader('Cross-Origin-Resource-Policy', 'same-origin')
    res.setHeader('Cross-Origin-Opener-Policy', 'same-origin')
    res.setHeader('Content-Security-Policy', policy)
    if (secure) res.setHeader('Strict-Transport-Security', 'max-age=31536000')
    function reply(status, body = '', type = 'text/plain') {
      if (!req.complete) res.setHeader('Connection', 'close')
      res.writeHead(status, {'Content-Type': type + '; charset=utf-8'})
      res.end(body)
    }

    const {headers, method, url} = req
    const site = headers['sec-fetch-site']
    if (headers.host !== host || (secure && headers['x-forwarded-proto'] !== 'https') ||
        (!secure && !loopback.has(req.socket.remoteAddress)) ||
        'cookie' in headers || 'authorization' in headers ||
        ('origin' in headers && headers.origin !== origin) ||
        (site && site !== 'same-origin' && !(method === 'GET' && site === 'none'))) return reply(403)
    if (method === 'GET') {
      const file = files.get(url)
      return file ? reply(200, file[1], file[0]) : reply(404)
    }
    if (method !== 'POST' || !limits.has(url)) return reply(404)
    if (url === '/v1/send' && headers.origin !== origin) return reply(403)
    if (!/^application\/json(?:;\s*charset=utf-8)?$/i.test(headers['content-type']) ||
        'content-encoding' in headers) return reply(415)
    if (!limits.get(url)(now())) return reply(429)

    const maxBytes = url === '/v1/send' ? 24_256 : 256
    if (Number(headers['content-length']) > maxBytes) return reply(413)
    const chunks = []
    let size = 0, body
    try {
      for await (const chunk of req.iterator({destroyOnReturn: false})) {
        size += chunk.length
        if (size > maxBytes) return reply(413)
        chunks.push(chunk)
      }
      body = JSON.parse(Buffer.concat(chunks).toString('utf8'))
    } catch {
      return reply(400)
    }
    return exchange(url, body, reply)
  })
  server.maxConnections = 1024
  const cleanup = setInterval(() => expire(now()), 1_000)
  cleanup.unref()
  server.once('close', () => clearInterval(cleanup))
  return server
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const {CONNECT_ORIGIN: origin, HOST: host = '127.0.0.1', PORT: port = '8788'} = process.env
  if (validateOrigin(origin).protocol === 'http:' && !loopback.has(host)) {
    throw new Error('HTTP tests must bind to loopback')
  }
  createRelay({origin}).listen(Number(port), host)
}
