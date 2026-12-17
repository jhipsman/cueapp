import { test } from 'node:test'
import assert from 'node:assert/strict'
import { liteAuto, liteChoice, liteOn, setLite } from './lite.ts'

// A browser to try liteAuto in: its name, memory and cores.
function device(ua: string, memory?: number, cores?: number) {
  Object.defineProperty(globalThis, 'navigator', { value: { userAgent: ua, deviceMemory: memory, hardwareConcurrency: cores }, configurable: true })
  Object.defineProperty(globalThis, 'location', { value: { search: '' }, configurable: true })
  Object.defineProperty(globalThis, 'window', { value: {}, configurable: true })
  Object.defineProperty(globalThis, 'sessionStorage', { value: { getItem: () => null }, configurable: true })
}

test('Light mode is on by itself on TV browsers', () => {
  device('Mozilla/5.0 (Web0S; Linux/SmartTV) AppleWebKit/537.36 Chrome/94', 4, 4)
  assert.equal(liteAuto(), true)
  device('Mozilla/5.0 (SMART-TV; Linux; Tizen 6.0) AppleWebKit/537.36', 8, 4)
  assert.equal(liteAuto(), true)
  device('Mozilla/5.0 (Linux; Android 9; AFTMM Build/PS7633) AppleWebKit/537.36 Chrome/120', 2, 4)
  assert.equal(liteAuto(), true)
})

test('Light mode is on by itself with little memory or two cores', () => {
  device('Mozilla/5.0 (X11; CrOS x86_64) Chrome/120', 2, 4)
  assert.equal(liteAuto(), true)
  device('Mozilla/5.0 (Linux; Android 12) Chrome/120 Mobile', 4, 2)
  assert.equal(liteAuto(), true)
})

test('Light mode stays off on an ordinary computer or phone', () => {
  device('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Safari/605.1.15', undefined, 8)
  assert.equal(liteAuto(), false)
  device('Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/120', 8, 8)
  assert.equal(liteAuto(), false)
  device('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148')
  assert.equal(liteAuto(), false)
  device('Mozilla/5.0 (Linux; Android 14; TCL 50) Mobile', 4, 8)
  assert.equal(liteAuto(), false)
})

test('Google TV and the Cue WebView use Light mode even with four cores and plenty of memory', () => {
  for (const ua of ['TCL Google TV', 'TCL SMART TV', 'AndroidTV', 'Android 12; wv) Chrome/125 CueTV/1']) {
    device(ua, 4, 4)
    assert.equal(liteAuto(), true, ua)
  }
  device('Android; wv', 4, 4)
  Object.assign(window, { CueTV: {} })
  assert.equal(liteAuto(), true)
})

test('the webOS launch hint still works when session storage is blocked', () => {
  device('Linux Chrome', 4, 4)
  location.search = '?device=webos'
  Object.defineProperty(globalThis, 'sessionStorage', { get() { throw new Error('blocked') }, configurable: true })
  assert.equal(liteAuto(), true)
})

test('manual choices control both the page and motion checks, including with read-only storage', () => {
  device('Google TV', 4, 4)
  let pageLite = false
  Object.defineProperty(globalThis, 'document', { value: { documentElement: { classList: {
    toggle(name: string, value: boolean) {
      assert.equal(name, 'lite')
      pageLite = value
    },
  } } }, configurable: true })
  const storage = new Map<string, string>()
  Object.defineProperty(globalThis, 'localStorage', { value: {
    getItem: (key: string) => storage.get(key),
    setItem: (key: string, value: string) => storage.set(key, value),
    removeItem: (key: string) => storage.delete(key),
  }, configurable: true })
  setLite('off')
  assert.equal(storage.get('cue-lite'), 'off')
  assert.equal(liteOn(), false)
  assert.equal(pageLite, false)
  localStorage.setItem = localStorage.removeItem = () => { throw new Error('read only') }
  setLite('on')
  assert.equal(liteChoice(), 'on')
  assert.equal(pageLite, true)
  setLite('off')
  assert.equal(liteOn(), false)
  assert.equal(pageLite, false)
  setLite('auto')
  assert.equal(liteChoice(), 'auto')
  assert.equal(liteOn(), true)
  assert.equal(pageLite, true)
})
