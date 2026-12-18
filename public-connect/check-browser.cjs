// Run with Playwright and Chromium. Only synthetic inputs and a loopback relay.
const assert = require('node:assert/strict')
const {createDecipheriv, randomBytes} = require('node:crypto')
const {once} = require('node:events')
const {chromium} = require('playwright')
const {request} = require('node:https')
const {readFileSync} = require('node:fs')
const {setTimeout: delay} = require('node:timers/promises')

const port = 18788
const compose = process.argv.includes('--compose')
const origin = compose ? 'https://connect.localhost:18443' : 'http://127.0.0.1:' + port
const random = () => randomBytes(32).toString('hex')
const profile = 'Test viewer'
const playlist = 'https://playlist.example.test/get.m3u?ticket=TEST-URL-42'
const xtream = {kind: 'x', url: 'https://provider.example.test:443', user: 'test-viewer', pass: ' test-pass-é '}
const debrid = {provider: 'real-debrid', token: 'TEST-TOKEN-42'}

// All simulated phones and TVs share one IP in CI. Space even concurrent
// requests below the proxy's 10 requests/second limit without retrying a POST.
let nextSlot = 0
async function pace() {
  const now = performance.now()
  const start = Math.max(now, nextSlot)
  nextSlot = start + 125
  if (start > now) await delay(start - now)
}

async function tv(path, data, status) {
  if (compose) {
    await pace()
    const req = request(origin + '/v1/' + path, {
      method: 'POST', headers: {'Content-Type': 'application/json'},
      ca: readFileSync(process.env.CONNECT_TEST_CA), rejectUnauthorized: true,
      family: 4, lookup: (_name, _opts, done) => done(null, '127.0.0.1', 4),
      signal: AbortSignal.timeout(6000)
    })
    const response = once(req, 'response')
    req.end(JSON.stringify(data))
    const [res] = await response
    assert.equal(res.statusCode, status)
    let body = ''
    for await (const chunk of res) body += chunk
    return body
  }
  const response = await fetch(origin + '/v1/' + path, {
    method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(data)
  })
  assert.equal(response.status, status)
  return response.text()
}

function decrypt(envelope, key) {
  assert.match(envelope, /^(?:[0-9a-f]{2}){29,12000}$/)
  const bytes = Buffer.from(envelope, 'hex')
  const cipher = createDecipheriv('aes-256-gcm', Buffer.from(key, 'hex'), bytes.subarray(0, 12))
  cipher.setAuthTag(bytes.subarray(-16))
  return JSON.parse(Buffer.concat([cipher.update(bytes.subarray(12, -16)), cipher.final()]))
}

async function check() {
  const {createRelay} = await import('./server.mjs')
  const relay = compose ? null : createRelay({origin})
  if (relay) {
    relay.listen(port, '127.0.0.1')
    await once(relay, 'listening')
  }
  let browser
  try {
    browser = await chromium.launch({executablePath: process.env.CHROMIUM_PATH})
    const context = await browser.newContext({viewport: {width: 390, height: 844}, isMobile: true, hasTouch: true})
    context.setDefaultTimeout(5000)
    const errors = [], requests = []
    let redirect = false
    context.on('page', page => page.on('pageerror', error => errors.push(error.message)))
    await context.route('**/*', async route => {
      const request = route.request()
      const url = new URL(request.url())
      const post = request.method() === 'POST'
      const paths = post ? ['/v1/send'] : ['/', '/phone.css', '/phone.js']
      if (url.origin !== origin || url.hash || url.search || !paths.includes(url.pathname)) {
        errors.push('Unexpected request')
        return route.abort()
      }
      if (post) {
        requests.push(request)
        if (redirect) {
          redirect = false
          return route.fulfill({status: 307, headers: {Location: origin + '/unexpected'}})
        }
      }
      if (compose) await pace()
      return route.continue()
    })

    const fresh = async fragment => {
      const page = await context.newPage()
      const response = await page.goto(origin + '/#' + fragment)
      assert.equal(response.status(), 200)
      if (compose) assert.match((await response.securityDetails()).protocol, /^TLS 1\.[23]$/)
      assert.equal(page.url(), origin + '/')
      assert.match(response.headers()['content-security-policy'], /form-action 'none'/)
      return page
    }
    for (const fragment of ['', random(), random() + '.' + 'F'.repeat(64)]) {
      const page = await fresh(fragment)
      await page.getByText('Scan a new code').waitFor()
      assert.equal(await page.locator('form').count(), 0)
      await page.close()
    }

    for (const mode of ['playlist', 'debrid', 'both', 'expired']) {
      const read = random(), write = random(), key = random()
      await tv('open', {read, write}, 201)
      let page
      if (mode === 'both') {
        // A second QR can arrive as a fragment change while the old form is open.
        const oldRead = random(), oldWrite = random()
        await tv('open', {read: oldRead, write: oldWrite}, 201)
        page = await fresh(oldWrite + '.' + random())
        await page.getByLabel('Profile name').fill('Old profile')
        await page.getByRole('switch', {name: 'Debrid'}).check()
        await page.getByLabel('Personal API token', {exact: true}).fill('OLD-TOKEN')
        await page.evaluate(hash => { location.hash = hash }, write + '.' + key)
        await page.waitForFunction(() => !location.hash)
        assert.equal(await page.getByLabel('Profile name').inputValue(), '')
        assert.equal(await page.locator('#token').inputValue(), '')
        await tv('take', {read: oldRead}, 204)
      } else {
        page = await fresh(write + '.' + key)
      }
      const send = page.getByRole('button', {name: 'Send to TV'})
      await send.waitFor()
      assert.equal(await page.locator('#code').innerText(), write.slice(0, 6).toUpperCase())
      assert.ok(await send.isDisabled())
      assert.equal(await page.locator('form').getAttribute('method'), 'post')
      await page.getByLabel('Profile name').fill('  ' + profile + '  ')
      const expected = {profile}
      // A cookie added after loading must not travel with the submission.
      await context.addCookies([{url: origin, name: 'test', value: 'omit-me'}])
      const before = requests.length
      const reject = async (field, value) => {
        await field.fill(value)
        await send.click()
        assert.equal(await field.getAttribute('aria-invalid'), 'true')
        assert.equal(requests.length, before)
      }

      if (mode === 'playlist' || mode === 'both') {
        await page.getByRole('switch', {name: 'IPTV'}).check()
        const url = page.getByLabel('Playlist URL', {exact: true})
        await reject(url, 'http://playlist.example.test/')
        await reject(url, 'https://user:pass@playlist.example.test/')
        await url.fill(playlist)
        expected.iptv = {kind: 'm', url: playlist}
      }
      if (mode === 'both') {
        await page.locator('label[for=xtream]').click()
        const server = page.getByLabel('Server address')
        await reject(server, xtream.url + '?user=no')
        await server.fill(xtream.url)
        await page.getByLabel('Username').fill(xtream.user)
        await page.getByLabel('Password', {exact: true}).fill(xtream.pass)
        expected.iptv = xtream
        redirect = true
      }
      const toggle = page.getByRole('switch', {name: 'Debrid'})
      await toggle.check()
      const token = page.getByLabel('Personal API token', {exact: true})
      await reject(token, 'invalid token')
      await token.fill(debrid.token)
      assert.equal(await token.getAttribute('type'), 'password')
      const link = page.getByRole('link')
      assert.equal(await link.getAttribute('href'), 'https://real-debrid.com/apitoken')
      assert.equal(await link.getAttribute('target'), '_blank')
      assert.equal(await link.getAttribute('rel'), 'noopener noreferrer')
      if (mode === 'playlist') await toggle.uncheck()
      else expected.debrid = debrid

      if (mode === 'expired') await tv('cancel', {read}, 204)
      if (mode === 'both') {
        // Leaving setup to copy a token must not leave credentials revealed.
        const password = page.locator('#pass')
        const showPassword = page.getByRole('button', {name: 'Show password'})
        await showPassword.click()
        assert.equal(await password.getAttribute('type'), 'text')
        await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
        assert.equal(await password.getAttribute('type'), 'password')
        assert.equal(await password.inputValue(), xtream.pass)
        await showPassword.click()
        for (const width of [320, 1100, 390]) {
          await page.setViewportSize({width, height: 844})
          assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
        }
        await send.click()
        await page.getByRole('alert').waitFor()
        assert.equal(await password.getAttribute('type'), 'password')
        assert.equal(await token.inputValue(), debrid.token)
        await tv('take', {read}, 204)
      }
      await send.click()
      await page.getByText(mode === 'expired' ? 'Scan a new code' : 'Setup sent').waitFor()
      assert.equal(await page.locator('input').count(), 0)
      assert.equal(await page.evaluate(() => sessionStorage.length + localStorage.length), 0)
      assert.equal(requests.length - before, mode === 'both' ? 2 : 1)
      const request = requests.at(-1)
      const headers = await request.allHeaders()
      assert.equal(headers.origin, origin)
      assert.equal(headers['content-type'], 'application/json')
      for (const header of ['referer', 'cookie', 'authorization']) assert.ok(!(header in headers))
      for (const secret of [read, key, profile, playlist, xtream.user, xtream.pass, debrid.token]) {
        assert.ok(!request.postData().includes(secret))
      }
      const {envelope} = request.postDataJSON()
      assert.deepEqual(request.postDataJSON(), {write, envelope})
      assert.deepEqual(decrypt(envelope, key), expected)
      if (mode === 'both') assert.notEqual(requests[before].postDataJSON().envelope.slice(0, 24), envelope.slice(0, 24))
      if (mode !== 'expired') assert.equal(await tv('take', {read}, 200), envelope)
      await tv('take', {read}, 410)
      await context.clearCookies()
      await page.reload()
      await page.getByText('Scan a new code').waitFor()
      await page.close()
    }
    const idle = await context.newPage()
    await idle.clock.install()
    await idle.goto(origin + '/#' + random() + '.' + random())
    await idle.getByLabel('Profile name').fill('Idle profile')
    await idle.clock.fastForward(301_000)
    await idle.getByText('Scan a new code').waitFor()
    assert.equal(await idle.locator('input').count(), 0)
    assert.deepEqual(errors, [])
    console.log('Phone pairing passed for IPTV, Real-Debrid, both, retry, encrypted transport and expired codes')
  } finally {
    await browser?.close()
    relay?.close()
  }
}
check().catch(error => {
  console.error(String(error.stack || error).replace(/[0-9a-f]{64}/gi, '[redacted]'))
  process.exitCode = 1
})
