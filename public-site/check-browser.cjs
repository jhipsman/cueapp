// Optional local smoke test. All network traffic stays on the demo origin.
const assert = require('node:assert/strict')
const {once} = require('node:events')
const {chromium} = require('playwright')

async function check() {
  const port = 18787
  const origin = 'http://127.0.0.1:' + port
  process.env.PUBLIC_ORIGIN = origin
  const {server} = await import('./server.mjs')
  server.listen(port,'127.0.0.1')
  await once(server,'listening')
  let browser
  try {
    browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH})
    const context = await browser.newContext()
    context.setDefaultTimeout(8000)
    const errors = []
    const requests = []
    context.on('page', page => page.on('pageerror', error => errors.push(error.message)))
    await context.route('**/*', route => {
      const request = route.request()
      const url = new URL(request.url())
      requests.push(url.pathname + url.search)
      if (url.origin === origin) return route.continue()
      errors.push('Unexpected origin')
      return route.abort()
    })

    const tv = await context.newPage()
    await tv.goto(origin + '/preview')
    await tv.keyboard.press('ArrowUp')
    assert.equal(await tv.locator('button:focus').innerText(),'Set up on this screen')
    await tv.keyboard.press('Enter')
    const profile = tv.getByLabel('Profile name')
    assert.ok(await profile.evaluate(input => input === document.activeElement))
    await tv.keyboard.press('Escape')
    await tv.getByText('Welcome to Cue').waitFor()
    assert.equal(await tv.locator('button:focus').textContent(),'Set up on this screen')
    await tv.keyboard.press('Enter')
    await tv.getByRole('button',{name:'Back'}).click()
    assert.equal(await tv.locator('button:focus').textContent(),'Set up on this screen')

    await tv.keyboard.press('ArrowUp')
    await tv.keyboard.press('Enter')
    await tv.locator('.qr svg').waitFor()
    await tv.keyboard.press('Escape')
    assert.equal(await tv.locator('button:focus').textContent(),'Set up with phone')
    await tv.keyboard.press('Enter')
    await tv.locator('.qr svg').waitFor()
    const opened = context.waitForEvent('page')
    await tv.getByText('Open phone view here').click()
    const phone = await opened
    await phone.setViewportSize({width:360,height:844})
    await phone.getByLabel('Profile name').fill('Test')
    assert.match(phone.url(), /\/phone#[a-f0-9]{40}$/)
    await phone.getByLabel('Source').selectOption('M3U')
    await phone.getByText('Send to TV').click()
    await phone.getByText('Setup sent').waitFor()
    await tv.getByText('Welcome, Test').waitFor()
    await phone.reload()
    await phone.getByText('Let’s reconnect').waitFor()
    await tv.getByText('Play sample').click()
    await tv.waitForFunction(() => document.querySelector('video')?.currentTime > 0)
    await tv.getByText('Start over').click()
    await tv.getByText('Welcome to Cue').waitFor()
    assert.ok(requests.includes('/phone'))
    assert.ok(!requests.some(path=>/[a-f0-9]{40}/.test(path)))
    assert.deepEqual(errors,[])
    console.log('Browser remote navigation, phone transfer, replay rejection and playback passed')
  } finally {
    await browser?.close()
    server.close()
  }
}
check().catch(error=>{console.error(error);process.exitCode=1})
