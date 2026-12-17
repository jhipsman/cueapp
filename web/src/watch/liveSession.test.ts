import { test } from 'node:test'
import assert from 'node:assert/strict'
import { followVisibility, joinTimeshift, startLiveSession, visibleTiles } from './liveSession.ts'

class Video extends EventTarget {
  src = ''
  plays = 0
  paused = true
  canPlayType() { return '' }
  hasAttribute() { return !!this.src }
  removeAttribute() { this.src = '' }
  async play() { this.plays++; this.paused = false }
  pause() { this.paused = true }
  load() {}
}

const hls = { kind: 'hls', url: '/test/stream.m3u8' } as const
const ts = { kind: 'ts', url: '/test/stream.ts' } as const
const flush = () => new Promise((resolve) => setImmediate(resolve))

function fixture() {
  const instances: FakeHls[] = []
  class FakeHls {
    static Events = { ERROR: 'error', FRAG_BUFFERED: 'buffered' }
    static ErrorTypes = { MEDIA_ERROR: 'media', NETWORK_ERROR: 'network' }
    static isSupported() { return true }
    source = ''
    destroys = 0
    retries = 0
    options: Record<string, number>
    events = new Map<string, (...args: unknown[]) => void>()
    constructor(options: Record<string, number>) {
      this.options = options
      instances.push(this)
    }
    on(type: string, handler: (...args: unknown[]) => void) { this.events.set(type, handler) }
    once(type: string, handler: (...args: unknown[]) => void) { this.on(type, handler) }
    fail(status = 502) { this.events.get('error')?.('error', { fatal: true, type: 'network', response: { code: status } }) }
    loadSource(url: string) { this.source = url }
    attachMedia(v: Video) { v.src = this.source }
    destroy() { this.destroys++ }
    startLoad() { this.retries++ }
  }
  const video = new Video()
  const messages: string[] = []
  const error = (message: string) => messages.push(message)
  return { FakeHls, instances, video, messages, error }
}

test('a slow import cannot replace the next stream after a startup timeout', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  const { FakeHls, instances, video, messages, error } = fixture()
  const slow = Promise.withResolvers<typeof FakeHls>()
  let imports = 0
  const stop = startLiveSession(video, [hls, { ...hls, url: '/second' }], error, false, {
    hls: async () => ++imports === 1 ? slow.promise : FakeHls,
  })
  t.mock.timers.tick(12_000)
  await flush()
  slow.resolve(FakeHls)
  await flush()
  assert.equal(instances.length, 1)
  assert.equal(video.src, '/second')
  video.dispatchEvent(new Event('playing'))
  t.mock.timers.tick(12_000)
  stop()
  stop()
  assert.equal(instances[0].destroys, 1)
  assert.equal(video.src, '')
  assert.deepEqual(messages, [])
})

test('disposing while the decoder loads cancels its timer and its future attachment', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  const { FakeHls, instances, video, messages, error } = fixture()
  const stop = startLiveSession(video, [hls], error, true, { hls: async () => FakeHls })
  stop()
  await flush()
  t.mock.timers.tick(15_000)
  assert.equal(instances.length, 0)
  assert.equal(video.plays, 0)
  assert.deepEqual(messages, [])
})

test('stale decoder callbacks cannot tear down a replacement or report an old error', async () => {
  const { FakeHls, instances, video, messages, error } = fixture()
  const stop = startLiveSession(video, [hls, { ...hls, url: '/second' }], error, true, { hls: async () => FakeHls })
  await flush()
  instances[0].fail()
  await flush()
  instances[0].fail()
  assert.equal(instances.length, 2)
  assert.equal(instances[0].destroys, 1)
  assert.equal(instances[1].destroys, 0)
  assert.equal(video.src, '/second')
  assert.deepEqual(messages, [])
  stop()
})

test('HLS recovery has one retry and a deadline even if the network stays silent', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  const { FakeHls, instances, video, messages, error } = fixture()
  const stop = startLiveSession(video, [hls], error, true, { hls: async () => FakeHls })
  await flush()
  const player = instances[0]
  assert.equal(player.options.backBufferLength, 10)
  assert.equal(player.options.maxMaxBufferLength, 30)
  video.dispatchEvent(new Event('playing'))
  player.fail()
  assert.equal(player.retries, 1)
  t.mock.timers.tick(12_000)
  player.fail()
  assert.equal(player.destroys, 1)
  assert.equal(player.retries, 1)
  assert.equal(messages.length, 1)
  stop()
})

test('buffered fragments resolve a retry without requiring playback to stall', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  const { FakeHls, instances, video, messages, error } = fixture()
  const stop = startLiveSession(video, [hls], error, false, { hls: async () => FakeHls })
  await flush()
  const player = instances[0]
  assert.equal(player.options.backBufferLength, 30)
  video.dispatchEvent(new Event('playing'))
  player.fail()
  player.events.get('buffered')?.()
  t.mock.timers.tick(12_000)
  assert.deepEqual(messages, [])
  player.fail()
  assert.equal(player.retries, 1)
  assert.equal(player.destroys, 1)
  assert.equal(messages.length, 1)
  stop()
})

test('a rejected module import falls back to TS and always releases its decoder', async (t) => {
  Object.defineProperty(globalThis, 'window', { value: { location: { href: 'https://example.invalid' } }, configurable: true })
  t.after(() => Reflect.deleteProperty(globalThis, 'window'))
  const { video, messages, error } = fixture()
  let destroys = 0
  const stop = startLiveSession(video, [hls, ts], error, true, {
    hls: async () => { throw new Error('failed chunk') },
    ts: async () => ({
      isSupported: () => true,
      Events: { ERROR: 'error' },
      createPlayer: (_source, config) => {
        assert.equal(config.autoCleanupSourceBuffer, true)
        return {
          on() {},
          attachMediaElement(v: Video) { v.src = ts.url },
          load() {},
          play() { return video.play() },
          destroy() { destroys++ },
        }
      },
    }),
  })
  await flush()
  assert.equal(video.src, ts.url)
  video.dispatchEvent(new Event('playing'))
  stop()
  assert.equal(destroys, 1)
  assert.deepEqual(messages, [])
})

test('native HLS errors after playback release the video and do not restart a show', () => {
  const { video, messages, error } = fixture()
  video.canPlayType = () => 'probably'
  const stop = startLiveSession(video, [hls, hls], error, false)
  video.dispatchEvent(new Event('playing'))
  video.dispatchEvent(new Event('error'))
  video.dispatchEvent(new Event('error'))
  assert.equal(video.plays, 1)
  assert.equal(video.paused, true)
  assert.equal(video.src, '')
  assert.equal(messages.length, 1)
  stop()
})

test('a late timeshift join leaves only its own viewer and cannot steal the current channel', async () => {
  const late = Promise.withResolvers<{ url: string }>()
  const joined: string[] = []
  const signals: AbortSignal[] = []
  const left: string[] = []
  const ready: string[] = []
  const api = {
    async liveTimeshift(path: string, viewer: string, signal: AbortSignal) {
      signals.push(signal)
      joined.push(viewer)
      return path === 'old' ? late.promise : { url: '/new' }
    },
    async leaveTimeshift(viewer: string) { left.push(viewer) },
  }
  const old = joinTimeshift(api, 'old', (url) => ready.push(url))
  old()
  const current = joinTimeshift(api, 'new', (url) => ready.push(url))
  late.resolve({ url: '/old' })
  await flush()
  assert.deepEqual(signals.map((signal) => signal.aborted), [true, false])
  assert.notEqual(joined[0], joined[1])
  assert.deepEqual(ready, ['/new'])
  assert.deepEqual(left, [joined[0], joined[0]])
  current()
  assert.equal(left.at(-1), joined[1])
})

test('slow timeshift keepalives never overlap and are aborted on exit', async (t) => {
  t.mock.timers.enable({ apis: ['setInterval'] })
  const signals: AbortSignal[] = []
  t.mock.method(globalThis, 'fetch', (_url, options) => {
    signals.push(options.signal)
    return new Promise((_resolve, reject) => options.signal.addEventListener('abort', () => reject(new Error('aborted'))))
  })
  const stop = joinTimeshift({
    async liveTimeshift() { return { url: '/copy' } },
    async leaveTimeshift() {},
  }, 'test', () => {})
  await flush()
  t.mock.timers.tick(90_000)
  assert.equal(signals.length, 1)
  stop()
  assert.equal(signals[0].aborted, true)
  await flush()
  t.mock.timers.tick(60_000)
  assert.equal(signals.length, 1)
})

test('Light mode limits active tiles and sound always follows an occupied visible tile', () => {
  const slots = ['', 'b', 'c', 'd']
  assert.deepEqual(visibleTiles(slots, 4, true, 3), { size: 2, visible: ['', 'b'], audible: 1 })
  assert.equal(visibleTiles(slots, 2, false, 3).audible, 1)
  assert.deepEqual(visibleTiles(slots, 4, false, 3), { size: 4, visible: slots, audible: 3 })
  assert.equal(visibleTiles(['', ''], 2, false, 0).audible, -1)
})

test('background Multiview releases its player, except for picture in picture', () => {
  const video = new Video()
  const page = Object.assign(new EventTarget(), { hidden: true, pictureInPictureElement: null })
  let starts = 0
  let stops = 0
  const dispose = followVisibility(video, true, () => {
    starts++
    return () => stops++
  }, page)
  assert.equal(starts, 0)
  page.hidden = false
  page.dispatchEvent(new Event('visibilitychange'))
  assert.equal(starts, 1)
  page.pictureInPictureElement = video
  page.hidden = true
  page.dispatchEvent(new Event('visibilitychange'))
  assert.equal(stops, 0)
  page.pictureInPictureElement = null
  video.dispatchEvent(new Event('leavepictureinpicture'))
  assert.equal(stops, 1)
  page.hidden = false
  page.dispatchEvent(new Event('visibilitychange'))
  dispose()
  page.dispatchEvent(new Event('visibilitychange'))
  assert.equal(starts, 2)
  assert.equal(stops, 2)
})

test('the guide only resumes video it paused itself', async () => {
  const video = new Video()
  const page = Object.assign(new EventTarget(), { hidden: false })
  const dispose = followVisibility(video, false, () => () => {}, page)
  const background = (hidden: boolean) => {
    page.hidden = hidden
    page.dispatchEvent(new Event('visibilitychange'))
  }
  background(true)
  background(false)
  assert.equal(video.plays, 0)
  await video.play()
  background(true)
  assert.equal(video.paused, true)
  background(false)
  assert.equal(video.plays, 2)
  assert.equal(video.paused, false)
  dispose()
  background(true)
  assert.equal(video.paused, false)
})
