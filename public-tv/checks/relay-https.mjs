// Local phone and TLS proxy for RelayHttpsTest. No external hosts or account calls.
import {execFileSync} from 'node:child_process'
import {randomBytes, X509Certificate} from 'node:crypto'
import {EventEmitter, once} from 'node:events'
import {mkdtempSync, readFileSync, rmSync} from 'node:fs'
import http from 'node:http'
import https from 'node:https'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {createInterface} from 'node:readline'
import {createRelay} from '../../public-connect/server.mjs'

const host = '127.0.0.1'

function certificate() {
  const dir = mkdtempSync(join(tmpdir(), 'cue-relay-test-'))
  const store = join(dir, 'fixture.p12')
  const passphrase = randomBytes(24).toString('hex')
  const tool = join(process.argv[2], 'bin', process.platform === 'win32' ? 'keytool.exe' : 'keytool')
  function keytool(...args) {
    return execFileSync(tool, [...args, '-alias', 'loopback', '-keystore', store,
      '-storetype', 'PKCS12', '-storepass:env', 'TEMP_TLS_PASSWORD'], {
      env: {...process.env, TEMP_TLS_PASSWORD: passphrase}, timeout: 10_000, stdio: ['ignore', 'pipe', 'pipe']
    })
  }
  try {
    keytool('-genkeypair', '-keyalg', 'EC', '-groupname', 'secp256r1', '-validity', '1',
      '-dname', 'CN=loopback', '-ext', 'SAN=IP:' + host)
    const cert = new X509Certificate(keytool('-exportcert'))
    return {pfx: readFileSync(store), passphrase, cert}
  } finally {
    rmSync(dir, {recursive: true, force: true})
  }
}

async function run() {
  const {pfx, passphrase, cert} = certificate()
  const events = new EventEmitter()
  let relay
  const proxy = https.createServer({pfx, passphrase}, (req, res) => {
    const upstream = http.request({
      host, port: relay.address().port, agent: false, method: req.method, path: req.url,
      headers: {...req.headers, 'x-forwarded-proto': 'https'}
    }, response => {
      res.writeHead(response.statusCode, response.headers)
      response.pipe(res)
      if (req.url === '/v1/cancel') events.emit('cancel', response.statusCode)
    })
    req.pipe(upstream)
  })
  proxy.listen(0, host)
  await once(proxy, 'listening')
  const port = proxy.address().port
  const origin = 'https://' + host + ':' + port
  relay = createRelay({origin})
  relay.listen(0, host)
  await once(relay, 'listening')

  const lines = createInterface({input: process.stdin})
  const scans = lines[Symbol.asyncIterator]()
  async function scan() {
    const {value} = await scans.next()
    const [write, secret] = value.split('.')
    const key = await crypto.subtle.importKey('raw', Buffer.from(secret, 'hex'), 'AES-GCM', false, ['encrypt'])
    const iv = randomBytes(12)
    const data = Buffer.from(JSON.stringify({
      profile: 'Test TV',
      iptv: {kind: 'x', url: 'https://example.test', user: 'fixture', pass: ' a+b '},
      debrid: {provider: 'real-debrid', token: 'synthetic-token'}
    }))
    const sealed = await crypto.subtle.encrypt({name: 'AES-GCM', iv, tagLength: 128}, key, data)
    const envelope = Buffer.concat([iv, Buffer.from(sealed)]).toString('hex')
    return JSON.stringify({write, envelope})
  }

  async function send(body, expected) {
    const request = https.request({
      host, port, agent: false, ca: cert.toString(), rejectUnauthorized: true,
      path: '/v1/send', method: 'POST',
      headers: {origin, 'Content-Type': 'application/json'}
    })
    const response = once(request, 'response')
    request.end(body)
    const [result] = await response
    result.resume()
    if (result.statusCode !== expected) throw Error()
  }

  try {
    const taken = once(events, 'cancel')
    process.stdout.write(port + '\n' + cert.raw.toString('base64') + '\n')
    const first = await scan()
    await send(first, 204)
    await send(first, 410)
    process.stdout.write('sent\n')
    // The TV always cancels on exit. A taken record is already gone.
    if ((await taken)[0] !== 410) throw Error()
    await send(first, 410)

    const revoked = once(events, 'cancel')
    process.stdout.write('consumed\n')
    const second = await scan()
    if ((await revoked)[0] !== 204) throw Error()
    await send(second, 410)
    process.stdout.write('revoked\n')
  } finally {
    lines.close()
    process.stdin.destroy()
    proxy.close()
    relay.close()
  }
}

// Bound pipe and network waits. Never print a fragment, envelope or exception details.
setTimeout(() => process.exit(1), 35_000).unref()
run().catch(() => process.exit(1))
