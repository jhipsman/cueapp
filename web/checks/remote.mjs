import assert from 'node:assert/strict'
import { backKey, installTVNavigation, refocusSoon } from '../src/watch/tv.ts'

const keys = {}, events = {}, timers = new Map()
let ticks = 0, styles = 0, reads = 0
let dialog = null, pending = false, playing = false, motion = null

globalThis.window = {
  CueTV: {}, location: { pathname: '/watch', search: '' }, history: { state: { key: 'home' } }, innerHeight: 1080,
  addEventListener: (k, v) => keys[k] = v, removeEventListener: k => delete keys[k],
  setTimeout(f) { timers.set(++ticks, f); return ticks },
  clearTimeout(k) { timers.delete(k) },
}
globalThis.getComputedStyle = () => { styles++; return { display: 'block', visibility: 'visible' } }
const carousel = {
  querySelectorAll: () => list.slice(0, 50),
  getBoundingClientRect: () => ({ left: -100, right: 1600 }),
  scrollBy() {},
}
class Row {
  constructor(x, y, title) { this.title = title; this.x = x; this.y = y; this.tagName = 'BUTTON' }
  getBoundingClientRect() {
    reads++
    return { width: 20, height: 20, left: this.x, right: this.x + 20, top: this.y, bottom: this.y + 20 }
  }
  closest(s) {
    if (s.includes('.wx-row-scroll') && !dialog && this.y === 100) return carousel
    if (s === '[data-tv-row]') return { getAttribute: () => String(this.y) }
    return s.includes('aria-modal') && dialog?.contains(this) ? dialog : null
  }
  matches(s) {
    if (s.startsWith(':disabled')) return this.disabled
    if (s.startsWith('a[href]')) return !this.disabled
    if (s.includes('.vx-bar')) return this.slider || this.tagName === 'INPUT'
    return false
  }
  focus() { document.activeElement = this; events.focusin({ target: this }) }
  scrollIntoView(options) { motion = options.behavior }
  getAttribute(k) { return k === 'title' ? this.title : k === 'data-tv-focus' ? this.id : null }
}
globalThis.HTMLElement = Row
const list = Array.from({ length: 1000 }, (_, i) => new Row(25 * (i % 50), 100 + 25 * Math.floor(i / 50), 'title' + i))
let rendered = list
globalThis.document = {
  body: { contains: x => rendered.includes(x), closest: () => null },
  documentElement: { classList: { add() {}, remove() {}, contains: name => name === 'lite' } },
  contains: x => x === carousel || rendered.includes(x),
  querySelectorAll: s => s.startsWith('dialog') ? (dialog ? [dialog] : []) : rendered,
  querySelector(s) {
    if (s.includes('data-tv-pending') && pending) return {}
    if ((s === '.vx' || s === '.wx-live-preview.is-full') && playing) return {}
    return null
  },
  addEventListener: (k, v) => events[k] = v,
  removeEventListener: k => delete events[k],
}

function press(key, extra = {}) {
  let prevented = false
  keys.keydown({ key, preventDefault() { prevented = true }, ...extra })
  return prevented
}
function tick() {
  for (const [key, fn] of [...timers]) {
    timers.delete(key)
    fn()
  }
}

const dispose = installTVNavigation()
list[0].focus()
for (let i = 0; i < 20; i++) press('ArrowRight')
assert.equal(document.activeElement, list[20])
console.log({ styles, reads })
assert.ok(reads < 1500, 'movement along one shelf must not measure the full page')
assert.ok(styles < 100, 'skip computed style for noncompetitive targets')
list[21].disabled = true
press('ArrowRight')
assert.equal(document.activeElement, list[22])
list[49].focus()
press('ArrowDown')
assert.equal(document.activeElement, list[99])

dialog = Object.assign(new Row(0, 0, 'modal'), {
  contains: e => [list[1], list[2]].includes(e),
  querySelectorAll: () => [list[1], list[2]],
})
press('ArrowLeft')
assert.equal(document.activeElement, list[1])
press('ArrowRight')
press('ArrowRight')
assert.equal(document.activeElement, list[2])
assert.equal(motion, 'instant', 'Light mode avoids smooth scrolling')
dialog = null
list[4].focus()
refocusSoon()
list[5].focus()
tick()
assert.equal(document.activeElement, list[5])

// Restore the same title in the same service row after a slow Back, even
// if the user has already seen two identically named films.
list[1].title = list[2].title = list[52].title = 'Remake'
list[1].id = '/watch/movie/1'
list[2].id = list[52].id = '/watch/movie/2'
list[52].focus()
window.history.state.key = 'title'
list[0].focus()
window.history.state.key = 'home'
document.activeElement = document.body
rendered = list.slice(0, 50)
pending = true
refocusSoon(true)
for (let i = 0; i < 8; i++) tick()
assert.equal(document.activeElement, document.body)
rendered = list
pending = false
tick()
assert.equal(document.activeElement, list[52])

// A stale page request cannot steal focus after another navigation.
document.activeElement = document.body
refocusSoon()
window.history.state.key = 'title'
tick()
assert.equal(document.activeElement, document.body)
list[6].focus()
assert.equal(press('ArrowRight', { isComposing: true }), false)
assert.equal(press('ArrowLeft', { altKey: true }), false)
assert.equal(press('ArrowLeft', { defaultPrevented: true }), false)
list[6].tagName = 'INPUT'
assert.equal(press('ArrowLeft'), false)
list[6].tagName = 'BUTTON'
list[6].slider = true
playing = true
assert.equal(press('ArrowRight'), false, 'leave seeking to the player')
assert.equal(press('ArrowDown'), false, 'leave live zapping to the player')
assert.equal(press('MediaPlay', { keyCode: 415 }), false)
assert.equal(backKey({ keyCode: 461 }), true)
playing = false
dispose()
assert.equal(keys.keydown, undefined)
assert.equal(events.focusin, undefined)

// Browsers keep native keys. Only keyboard navigation restores a card.
delete window.CueTV
const stop = installTVNavigation()
assert.equal(press('Tab'), false)
list[42].focus()
assert.equal(press('ArrowRight'), false)
document.activeElement = document.body
refocusSoon(true)
tick()
assert.equal(document.activeElement, list[42])
events.pointerdown()
document.activeElement = document.body
refocusSoon(true)
tick()
assert.equal(document.activeElement, document.body)
stop()
assert.equal(timers.size, 0)
console.log('TV and keyboard focus, menus, playback keys, slow restoration, Light mode and cleanup passed')
