// Runs in Cue's pages before their own code, only in the iPhone app.
(() => {
  const tell = (m) => window.webkit.messageHandlers.cue.postMessage(m)

  // Full screen. The app already fills the phone, so in a player the button
  // turns the phone sideways (or back), and sideways is what counts as full
  // screen. Without this iOS would open its own player over Cue's.
  const sideways = window.matchMedia('(orientation: landscape)')
  const player = () => /^\/watch\/(play|recording|live\/play)\//.test(location.pathname) ||
    (location.pathname === '/watch/live' && new URLSearchParams(location.search).get('full') === '1')
  const define = (on, name, value) => Object.defineProperty(on, name, { configurable: true, ...value })
  define(Document.prototype, 'fullscreenElement', {
    get() { return player() && sideways.matches ? document.documentElement : null },
  })
  define(Element.prototype, 'requestFullscreen', {
    value() { tell({ turn: 'landscape' }); return Promise.resolve() },
  })
  define(Document.prototype, 'exitFullscreen', {
    value() { tell({ turn: 'portrait' }); return Promise.resolve() },
  })
  sideways.addEventListener('change', () => document.dispatchEvent(new Event('fullscreenchange')))

  document.addEventListener('DOMContentLoaded', () => {
    // Like any app: typing in a box doesn't zoom the page, and holding a
    // poster doesn't offer to copy it.
    const viewport = document.querySelector('meta[name=viewport]')
    if (viewport) viewport.content += ', maximum-scale=1'
    const style = document.createElement('style')
    style.textContent = 'a, img, button { -webkit-touch-callout: none } button, a { -webkit-user-select: none }' +
      // The phone's own buttons set the volume.
      '.vx-volume { display: none !important }'
    document.head.append(style)
  })
})()
