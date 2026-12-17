import assert from 'node:assert/strict'
import {createCipheriv, randomBytes} from 'node:crypto'
import {once} from 'node:events'
import {request} from 'node:http'
import {createRelay} from './server.mjs'

const origin = 'https://connect.example'
for (const invalid of [undefined, '', 'invalid', 'http://connect.example', 'http://127.0.0.1.example',
  'https://*.example', 'https://connect.example:0', 'https://connect.example:65536',
  'https://user@connect.example', origin + '/', origin + '/phone', origin + '?query', origin + '#key']) {
  assert.throws(() => createRelay({origin: invalid}))
}

// Simulate the TLS proxy and the explicit HTTP test origin over loopback.
// No DNS, provider or external service is involved.
let time = 0
const server = createRelay({origin, now: () => time})
const local = createRelay({origin: 'http://127.0.0.1:8788'})
function call(path, {method = 'GET', headers = {}, body, target = server} = {}) {
  return new Promise((resolve, reject) => {
    const proxy = target === server
      ? {host: 'connect.example', 'x-forwarded-proto': 'https'}
      : {host: '127.0.0.1:8788'}
    const req = request({
      host: '127.0.0.1', port: target.address().port, method, path, headers: {...proxy, ...headers}
    }, res => {
      let text = ''
      res.setEncoding('utf8')
      res.on('data', chunk => { text += chunk })
      res.on('end', () => resolve({code: res.statusCode, headers: res.headers, text}))
      res.on('error', reject)
    })
    req.on('error', reject)
    req.end(body)
  })
}
const post = (action, data, extra = {}) => call('/v1/' + action, {
  method: 'POST', headers: {'content-type': 'application/json', ...extra}, body: JSON.stringify(data)
})
const send = (write, envelope) => post('send', {write, envelope}, {origin})
const take = read => post('take', {read})
const cancel = read => post('cancel', {read})
const secret = () => randomBytes(32).toString('hex')
const pair = () => ({read: secret(), write: secret()})
function encrypt(message) {
  const iv = randomBytes(12)
  const cipher = createCipheriv('aes-256-gcm', randomBytes(32), iv)
  return Buffer.concat([iv, cipher.update(message), cipher.final(), cipher.getAuthTag()]).toString('hex')
}
async function expect(response, status, body = '') {
  const {code, headers, text} = await response
  assert.equal(code, status)
  assert.equal(headers['cache-control'], 'no-store')
  assert.equal(headers['referrer-policy'], 'no-referrer')
  assert.equal(headers['set-cookie'], undefined)
  assert.equal(headers['access-control-allow-origin'], undefined)
  assert.equal(headers.location, undefined)
  if (body instanceof RegExp) assert.match(text, body)
  else assert.equal(text, body)
  return headers
}

try {
  for (const relay of [server, local]) {
    relay.listen(0, '127.0.0.1')
    await once(relay, 'listening')
  }
  await expect(call('/', {target: local}), 200, /<html/i)
  for (const [path, type] of [['/', 'text/html'], ['/phone.css', 'text/css'], ['/phone.js', 'text/javascript']]) {
    const headers = await expect(call(path), 200, /\S/)
    assert.equal(headers['content-type'], type + '; charset=utf-8')
    assert.equal(headers['cross-origin-resource-policy'], 'same-origin')
    assert.ok(headers['strict-transport-security'])
    const csp = headers['content-security-policy']
    for (const rule of ["default-src 'none'", "connect-src 'self'", "frame-ancestors 'none'", "form-action 'none'"]) {
      assert.ok(csp.includes(rule))
    }
    assert.doesNotMatch(csp, /unsafe-|https?:|\*/)
  }
  for (const path of ['/index.html', '/?key=sample', '/phone.js?test', '/server.mjs', '/check.mjs',
    '/Dockerfile', '/.env', '/../README.md', '/api/version', '/pair', '/preview', '/v1/take']) {
    await expect(call(path), 404)
  }
  await expect(call('/v1/send', {method: 'OPTIONS'}), 404)
  await expect(post('open?key=sample', pair()), 404)
  for (const headers of [{host: 'wrong.example'}, {'x-forwarded-proto': 'http'}, {cookie: 'test=1'},
    {authorization: 'Bearer sample'}, {origin: 'null'}, {origin: origin + '.example'}, {'sec-fetch-site': 'cross-site'}]) {
    await expect(call('/', {headers}), 403)
    await expect(post('open', pair(), headers), 403)
  }
  await expect(post('open', pair(), {'content-type': 'text/plain'}), 415)
  await expect(post('open', pair(), {'content-encoding': 'gzip'}), 415)
  await expect(call('/v1/open', {method: 'POST', headers: {'content-type': 'application/json'}, body: '{'}), 400)
  await expect(post('open', {extra: 'x'.repeat(256)}), 413)
  await expect(post('send', {extra: 'x'.repeat(25_000)}, {origin, 'transfer-encoding': 'chunked'}), 413)

  const {read, write} = pair()
  const envelope = encrypt('synthetic offline demo')
  for (const invalid of [null, [], {}, {read}, {read, write: read}, {read, write: [write]},
    {read: 'A'.repeat(64), write}, {read, write: write.slice(2)}, {read, write, key: secret()}]) {
    await expect(post('open', invalid), 400)
  }
  await expect(send(write, envelope), 410)
  await expect(take(read), 410)
  await expect(cancel(read), 410)
  await expect(post('open', {read, write}, {'content-type': 'application/json; charset=utf-8'}), 201)
  for (const conflict of [{read, write}, {read, write: secret()}, {read: secret(), write}, {read: write, write: secret()}]) {
    await expect(post('open', conflict), 409)
  }
  await expect(take(write), 410)
  await expect(cancel(write), 410)
  await expect(send(read, envelope), 410)
  await expect(post('take', {read, write}), 400)
  await expect(post('cancel', {read, write}), 400)
  await expect(post('send', {write, envelope}), 403)
  await expect(post('send', {write, envelope}, {origin: 'https://other.example'}), 403)
  await expect(post('send', {write, envelope, source: 'demo'}, {origin}), 400)
  for (const invalid of [null, [envelope], '0'.repeat(56), 'a'.repeat(59), 'f'.repeat(24_002), 'Z'.repeat(58)]) {
    await expect(send(write, invalid), 400)
  }
  await expect(take(read), 204)
  const other = pair()
  await expect(post('open', other), 201)
  const submissions = await Promise.all([send(write, envelope), send(write, envelope)])
  assert.deepEqual(submissions.map(r => r.code).sort(), [204, 410])
  await expect(take(other.read), 204)
  const polls = await Promise.all([take(read), take(read)])
  const result = await expect(polls.find(r => r.code === 200), 200, envelope)
  assert.match(result['content-type'], /^text\/plain/)
  await expect(polls.find(r => r.code === 410), 410)
  await expect(post('open', {read, write}), 409)
  await expect(send(write, envelope), 410)
  await expect(cancel(read), 410)
  await expect(cancel(other.read), 204)
  await expect(send(other.write, envelope), 410)
  await expect(take(other.read), 410)

  const discarded = pair()
  await expect(post('open', discarded), 201)
  await expect(send(discarded.write, encrypt('x')), 204)
  await expect(cancel(discarded.read), 204)
  await expect(take(discarded.read), 410)
  const expiring = pair()
  await expect(post('open', expiring), 201)
  time += 299_999
  await expect(take(expiring.read), 204)
  await expect(send(expiring.write, 'c'.repeat(24_000)), 204)
  time++
  await expect(take(expiring.read), 410)
  await expect(send(expiring.write, envelope), 410)

  // Exhaust a ten-second budget and the independent five-minute session cap.
  for (let batch = 0; batch < 16; batch++) {
    time += 10_000
    const sessions = Array.from({length: 32}, pair)
    await Promise.all(sessions.map(data => expect(post('open', data), 201)))
    await expect(post('open', pair()), 429)
    await expect(take(sessions[0].read), 204)
  }
  time += 10_000
  await expect(post('open', pair()), 429)
  time += 300_000
  await expect(post('open', pair()), 201)
  console.log('Connect origin, static isolation, one-use delivery, replay, cancellation, expiry and limits passed')
} finally {
  server.close()
  local.close()
}
