'use strict'

// Run in the head, before the form is parsed. Never put the QR data in storage.
function readLink() {
  const fragment = location.hash
  history.replaceState(null, '', location.pathname)
  const match = /^#([a-f0-9]{64})\.([a-f0-9]{64})$/.exec(fragment)
  if (!match || match[1] === match[2]) return null
  return {
    write: match[1],
    key: Uint8Array.from(match[2].match(/../g), byte => parseInt(byte, 16))
  }
}

function setup(link) {
  const byId = id => document.getElementById(id)
  const pane = byId('setup')
  const form = document.querySelector('form')
  const controls = byId('controls')
  const send = byId('send')
  const error = byId('error')
  const secrets = form.querySelectorAll('.secret button')
  let key, activeRequest, expiry

  function clear() {
    window.removeEventListener('pagehide', expired)
    document.removeEventListener('visibilitychange', maskSecrets)
    clearTimeout(expiry)
    activeRequest?.abort()
    key = null
    link?.key.fill(0)
    link = null
    form.reset()
    pane.remove()
  }

  function finish(title, detail, success = false) {
    clear()
    const result = byId('result')
    const heading = result.querySelector('h1')
    heading.textContent = title
    result.querySelector('p').textContent = detail
    byId('check').toggleAttribute('hidden', !success)
    byId('alert').toggleAttribute('hidden', success)
    result.hidden = false
    heading.focus()
  }

  const expired = () => finish('Scan a new code', 'This code expired or was already used. Get a new QR code in Cue on your TV.')
  if (!link) return finish('Scan a new code', 'Open phone setup in Cue on your TV. Scan the QR code with your phone’s camera.')
  if (!window.isSecureContext || !crypto.subtle) {
    return finish('Open a secure browser', 'Scan the code again and open the HTTPS link in an up-to-date browser.')
  }
  window.addEventListener('pagehide', expired)
  // This bounds the life of the form. The relay enforces expiry from TV setup.
  expiry = setTimeout(expired, 5 * 60_000)

  function reveal(button, show) {
    const field = byId(button.getAttribute('aria-controls'))
    field.type = show ? 'text' : 'password'
    button.textContent = show ? 'Hide' : 'Show'
    button.setAttribute('aria-label', button.textContent + ' ' + field.labels[0].textContent.toLowerCase())
  }
  function maskSecrets() {
    for (const button of secrets) reveal(button, false)
  }
  // Opening a provider's token page can background this form without pagehide.
  document.addEventListener('visibilitychange', maskSecrets)
  for (const button of secrets) {
    button.addEventListener('click', () => reveal(button, button.textContent === 'Show'))
  }

  function enable(id, enabled) {
    const fields = byId(id)
    fields.hidden = fields.disabled = !enabled
  }
  function update() {
    const iptv = byId('iptv').checked
    const debrid = byId('debrid').checked
    enable('iptv-fields', iptv)
    enable('m3u-fields', byId('m3u').checked)
    enable('xtream-fields', byId('xtream').checked)
    enable('debrid-fields', debrid)
    send.disabled = !iptv && !debrid
    maskSecrets()
  }
  form.addEventListener('input', event => {
    error.textContent = ''
    event.target.setCustomValidity('')
    event.target.removeAttribute('aria-invalid')
    if (event.target.matches('[type=checkbox], [type=radio]')) update()
  })

  function validAddress(value, xtream) {
    if (!/^https:\/\/[^/?#@]+(?:[/?#]|$)/i.test(value) ||
        /[\s\\<>"{}|^\x60]|%(?![\da-f]{2})/i.test(value) || (xtream && /[?#]/.test(value))) return false
    try {
      const url = new URL(value)
      return url.hostname && !url.username && !url.password
    } catch {
      return false
    }
  }

  function payload() {
    for (const field of form.querySelectorAll('input[required]:enabled')) {
      const value = field.value.trim()
      let message = ''
      if (!value || field.value.length > field.maxLength || /[\x00-\x1f\x7f-\x9f]/.test(field.value)) {
        message = 'Enter a valid ' + field.labels[0].textContent.toLowerCase() + '.'
      } else if (field.id === 'url' && !validAddress(value, false)) {
        message = 'Enter the full HTTPS playlist URL.'
      } else if (field.id === 'server' && !validAddress(value, true)) {
        message = 'Enter the HTTPS server address without login details or query parameters.'
      } else if (field.id === 'token' && !/^[!-~]+$/.test(value)) {
        message = 'Paste your personal API token without spaces.'
      }
      if (message) {
        field.setAttribute('aria-invalid', 'true')
        field.setCustomValidity(message)
        field.reportValidity()
        return null
      }
    }
    const value = id => byId(id).value.trim()
    const data = {profile: value('profile')}
    if (byId('iptv').checked) {
      data.iptv = byId('xtream').checked
        ? {kind: 'x', url: value('server'), user: value('user'), pass: byId('pass').value}
        : {kind: 'm', url: value('url')}
    }
    if (byId('debrid').checked) data.debrid = {provider: 'real-debrid', token: value('token')}
    return data.iptv || data.debrid ? data : null
  }

  async function encrypt(data) {
    const iv = crypto.getRandomValues(new Uint8Array(12))
    const bytes = new TextEncoder().encode(JSON.stringify(data))
    const hex = array => Array.from(array, byte => byte.toString(16).padStart(2, '0')).join('')
    try {
      const sealed = await crypto.subtle.encrypt({name: 'AES-GCM', iv, tagLength: 128}, key, bytes)
      return hex(iv) + hex(new Uint8Array(sealed))
    } finally {
      bytes.fill(0)
    }
  }

  form.addEventListener('submit', async event => {
    event.preventDefault()
    if (!link || activeRequest || !key) return
    const data = payload()
    if (!data) return
    maskSecrets()
    controls.disabled = true
    send.firstElementChild.textContent = 'Sending…'
    error.textContent = ''
    activeRequest = new AbortController()
    const timeout = setTimeout(() => activeRequest.abort(), 15_000)
    try {
      const envelope = await encrypt(data)
      if (!link) return
      const response = await fetch('/v1/send', {
        method: 'POST', credentials: 'omit', cache: 'no-store', redirect: 'error',
        referrerPolicy: 'no-referrer', signal: activeRequest.signal,
        headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({write: link.write, envelope})
      })
      if (!link) return
      if (response.status === 204) return finish('Setup sent', 'Review and confirm your setup in Cue on your TV. You can close this tab.', true)
      if (response.status === 410) return expired()
      error.textContent = 'Couldn’t send your setup. Wait a moment and try again.'
    } catch {
      if (link) error.textContent = 'Check your TV for the setup. If it hasn’t arrived, check your connection and try again.'
    } finally {
      clearTimeout(timeout)
      activeRequest = null
      controls.disabled = false
      send.firstElementChild.textContent = 'Send to TV'
    }
  })

  async function start() {
    try {
      const imported = await crypto.subtle.importKey('raw', link.key, 'AES-GCM', false, ['encrypt'])
      if (!link) return
      key = imported
      link.key.fill(0)
      byId('code').textContent = link.write.slice(0, 6).toUpperCase()
      controls.disabled = false
      update()
      byId('setup').hidden = false
    } catch {
      if (link) finish('Try another browser', 'Your browser couldn’t start encryption. Open the QR code in an up-to-date browser.')
    }
  }
  start()
  return clear
}

function init(first) {
  document.addEventListener('DOMContentLoaded', () => {
    const empty = document.getElementById('setup').cloneNode(true)
    const result = document.getElementById('result')
    let clear = setup(first)
    first = null
    // A rescan in the same tab can replace just the fragment, without a reload.
    window.addEventListener('hashchange', () => {
      const next = readLink()
      clear?.()
      result.hidden = true
      result.before(empty.cloneNode(true))
      clear = setup(next)
    })
  }, {once: true})
}
init(readLink())
