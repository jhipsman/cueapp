// Run only against the dedicated Connect origin. Use fresh synthetic data.
import {createCipheriv, randomBytes} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {request} from 'node:https'
import {isIP} from 'node:net'

let step = 'CONNECT_ORIGIN and TLS settings'
function requireCheck(ok) {
  if (!ok) throw new Error('Check failed')
}

function destination() {
  const {CONNECT_ORIGIN: origin, CONNECT_TEST_LOOPBACK: local, CONNECT_TEST_CA: ca} = process.env
  const url = new URL(origin)
  const name = url.hostname
  requireCheck(url.protocol === 'https:' && origin === url.origin && url.port !== '0')
  requireCheck(!isIP(name) && name.length <= 253 && name.includes('.') &&
    name.split('.').every(label => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label)))
  requireCheck(name !== 'cuetv.me' && name !== 'www.cuetv.me')
  requireCheck(process.env.NODE_TLS_REJECT_UNAUTHORIZED !== '0')

  const tls = {servername: name, rejectUnauthorized: true, minVersion: 'TLSv1.2', agent: false}
  const fixture = origin === 'https://connect.localhost:18443'
  if (fixture || local !== undefined || ca !== undefined) {
    requireCheck(fixture && local === '1' && ca)
    tls.ca = readFileSync(ca)
    tls.family = 4
    tls.lookup = (_name, _options, done) => done(null, '127.0.0.1', 4)
  }
  return {url, tls}
}

function submission() {
  const iv = randomBytes(12)
  const cipher = createCipheriv('aes-256-gcm', randomBytes(32), iv)
  const ciphertext = cipher.update('{"profile":"Synthetic check"}')
  return Buffer.concat([iv, ciphertext, cipher.final(), cipher.getAuthTag()]).toString('hex')
}

async function verify() {
  const {url, tls} = destination()
  async function check(path, status, body, origin) {
    const method = body ? 'POST' : 'GET'
    step = method + ' ' + path + ' (expected ' + status + ')'
    const headers = {Host: url.host}
    if (body) headers['Content-Type'] = 'application/json'
    if (origin) headers.Origin = origin
    // Native HTTPS validates the chain and hostname and never follows redirects.
    const response = await new Promise((resolve, reject) => {
      const req = request(url, {...tls, method, path, headers, signal: AbortSignal.timeout(8000)}, resolve)
      req.on('error', reject)
      req.end(body ? JSON.stringify(body) : undefined)
    })
    let text = ''
    response.setEncoding('utf8')
    for await (const chunk of response) {
      requireCheck(text.length + chunk.length <= 65_536)
      text += chunk
    }
    const h = response.headers
    requireCheck(response.statusCode === status && !('location' in h))
    requireCheck(!('set-cookie' in h) && !('access-control-allow-origin' in h))
    requireCheck(h['cache-control'] === 'no-store' && h['referrer-policy'] === 'no-referrer')
    requireCheck(h['x-content-type-options'] === 'nosniff' && h['cross-origin-resource-policy'] === 'same-origin')
    requireCheck(/max-age=[1-9]\d*/i.test(h['strict-transport-security']))
    const csp = h['content-security-policy']
    for (const rule of ["default-src 'none'", "connect-src 'self'", "form-action 'none'", "frame-ancestors 'none'"]) {
      requireCheck(csp?.split(';').some(value => value.trim() === rule))
    }
    requireCheck(!/unsafe-|\*/.test(csp))
    if (status !== 200) requireCheck(text === '')
    return {type: h['content-type']?.split(';')[0], text}
  }

  for (const [path, type, marker] of [
    ['/', 'text/html', '/phone.js'], ['/phone.css', 'text/css', '{'], ['/phone.js', 'text/javascript', '/v1/send']
  ]) {
    const result = await check(path, 200)
    requireCheck(result.type === type && result.text.includes(marker))
  }
  for (const cancel of [false, true]) {
    const reader = {read: randomBytes(32).toString('hex')}
    const open = {...reader, write: randomBytes(32).toString('hex')}
    const message = {write: open.write, envelope: submission()}
    await check('/v1/open', 201, open)
    await check('/v1/take', 204, reader)
    await check('/v1/send', 403, message, 'https://wrong-origin.invalid')
    await check('/v1/send', 204, message, url.origin)
    await check('/v1/send', 410, message, url.origin)
    if (cancel) {
      await check('/v1/cancel', 204, reader)
    } else {
      const result = await check('/v1/take', 200, reader)
      requireCheck(result.type === 'text/plain' && result.text === message.envelope)
    }
    await check('/v1/take', 410, reader)
    await check('/v1/send', 410, message, url.origin)
    await check('/v1/open', 409, open)
  }
}

try {
  await verify()
  console.log('Connect HTTPS, security headers, origin checks, delivery, replay and cancellation passed')
} catch {
  // Never print server responses, configuration values or request details.
  console.error('Connect HTTPS check failed at ' + step)
  process.exitCode = 1
}
