import assert from 'node:assert/strict'
import { test } from 'node:test'
import { controlVideo, playbackKey, playbackRequests, resumePoint, vodRecovery, watchCheckpoint, watchPlayback } from './vodPlayback.ts'

test('the web and LG remote map separate Play, Pause and Stop keys without toggling', () => {
  for (const [key, code, action] of [
    ['MediaPlay', 415, 'play'],
    ['MediaPause', 19, 'pause'],
    ['MediaStop', 413, 'pause'],
  ] as const) {
    assert.equal(playbackKey(key, 0), action)
    assert.equal(playbackKey('Unidentified', code), action)
  }
  assert.equal(playbackKey('MediaPlayPause', 0), 'toggle')
  assert.equal(playbackKey('ArrowRight', 39), null)
})

test('repeated Play and Pause are idempotent, including while buffering', () => {
  const calls: string[] = []
  const video = {
    paused: true,
    async play() { calls.push('play'); this.paused = false },
    pause() { calls.push('pause'); this.paused = true },
  }
  assert.equal(controlVideo(video, 'play'), 'play')
  assert.equal(controlVideo(video, 'play'), null)
  assert.equal(controlVideo(video, 'pause'), 'pause')
  assert.equal(controlVideo(video, 'pause'), null)
  assert.equal(controlVideo(video, 'toggle'), 'play')
  assert.equal(controlVideo(video, 'toggle'), 'pause')
  assert.deepEqual(calls, ['play', 'pause', 'play', 'pause'])
})

test('only the most recent converted seek may change position even when the URL repeats', async () => {
  const requests = playbackRequests()
  let at = 0
  async function seek(value: Promise<number>) {
    const signal = requests.begin()
    const offset = await value
    if (!signal.aborted) at = offset
  }
  const first = Promise.withResolvers<number>()
  const original = seek(first.promise)
  const earlySignal = requests.signal
  await seek(Promise.resolve(420))
  assert.equal(earlySignal?.aborted, true)
  first.resolve(35)
  await original
  assert.equal(at, 420)
  const pending = seek(Promise.resolve(45))
  requests.cancel()
  await pending
  assert.equal(at, 420)
})

test('changing titles cancels old stream and progress results independently', () => {
  const loads = playbackRequests()
  const progress = playbackRequests()
  const oldTitle = loads.begin()
  const oldProgress = progress.begin()
  const nextVersion = loads.begin()
  assert.equal(oldTitle.aborted, true)
  assert.equal(oldProgress.aborted, false)
  progress.cancel()
  loads.cancel()
  assert.equal(oldProgress.aborted, true)
  assert.equal(nextVersion.aborted, true)
  assert.equal(loads.begin().aborted, false)
})

test('saving a converted title uses the absolute position and the original duration', () => {
  const video = { currentTime: 15.8, duration: Infinity }
  const conversion = { offset: 125.6, duration: 900.8 }
  assert.deepEqual(watchCheckpoint(video, conversion), { position: 141, duration: 900 })
  assert.equal(watchCheckpoint(video, null), null)
  assert.equal(watchCheckpoint({ currentTime: 3, duration: 90 }, null), null)
  assert.equal(watchCheckpoint({ currentTime: NaN, duration: 90 }, null), null)
})

test('a movie in its credits is watched, while episode progress keeps the exact position', () => {
  const video = { currentTime: 860.2, duration: 900 }
  assert.equal(watchCheckpoint(video, null, { creditsStart: 850 })?.position, 900)
  assert.equal(watchCheckpoint(video, null, { creditsFromEnd: 60 })?.position, 900)
  assert.equal(watchCheckpoint(video, null)?.position, 860)
  assert.equal(watchCheckpoint(video, null, { creditsStart: 20 })?.position, 860)
})

test('a hung progress request releases autoplay at three seconds and cannot jump later', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  const title = new AbortController()
  const slow = Promise.withResolvers<{ position: number; finished: boolean }>()
  let request: AbortSignal | undefined
  const point = resumePoint(title.signal, (signal) => {
    request = signal
    return slow.promise
  })
  t.mock.timers.tick(2999)
  assert.equal(request?.aborted, false)
  t.mock.timers.tick(1)
  assert.equal(request?.aborted, true)
  assert.equal(title.signal.aborted, false)
  assert.equal(await point, 0)
  slow.resolve({ position: 500, finished: false })
  assert.equal(await point, 0)
  assert.equal(await resumePoint(title.signal, async () => ({ position: 500, finished: false })), 500)
  assert.equal(await resumePoint(title.signal, async () => ({ position: 500, finished: true })), 0)
})

function playbackFixture() {
  const video = Object.assign(new EventTarget(), { currentTime: 12, paused: false, ended: false, seeking: false, readyState: 4, error: null })
  const page = Object.assign(new EventTarget(), { hidden: false })
  return { video, page }
}

test('a stream can stall after canplay. Only clock progress resets the deadline, and a same-URL retry re-arms it', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setInterval'] })
  const { video, page } = playbackFixture()
  let retries = 0
  const start = () => watchPlayback(video, page, () => false, () => retries++)
  const stop = start()
  t.mock.timers.tick(24_000)
  video.currentTime++
  t.mock.timers.tick(1000)
  video.dispatchEvent(new Event('waiting'))
  t.mock.timers.tick(24_000)
  assert.equal(retries, 0)
  video.dispatchEvent(new Event('canplay'))
  t.mock.timers.tick(1000)
  assert.equal(retries, 1)
  t.mock.timers.tick(60_000)
  assert.equal(retries, 1)
  stop()
  const stopRetry = start()
  t.mock.timers.tick(25_000)
  assert.equal(retries, 2)
  stopRetry()
})

test('a user pause, hidden page, completed video or active seek cannot cause recovery', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setInterval'] })
  const { video, page } = playbackFixture()
  let converting = false
  let retries = 0
  const stop = watchPlayback(video, page, () => converting, () => retries++)
  for (const field of ['paused', 'ended', 'seeking'] as const) {
    video[field] = true
    t.mock.timers.tick(60_000)
    video[field] = false
  }
  converting = true
  t.mock.timers.tick(60_000)
  converting = false
  page.hidden = true
  t.mock.timers.tick(60_000)
  page.hidden = false
  page.dispatchEvent(new Event('visibilitychange'))
  t.mock.timers.tick(24_000)
  assert.equal(retries, 0)
  stop()
  t.mock.timers.tick(60_000)
  assert.equal(retries, 0)
})

test('a fresh attempt with no metadata times out, while browser autoplay waiting for a tap does not', (t) => {
  t.mock.timers.enable({ apis: ['Date', 'setInterval'] })
  const { video, page } = playbackFixture()
  video.currentTime = 0
  video.paused = true
  video.readyState = 0
  let stalls = 0
  const stop = watchPlayback(video, page, () => false, () => stalls++)
  t.mock.timers.tick(25_000)
  assert.equal(stalls, 1)
  stop()
  video.readyState = 3
  const stopReady = watchPlayback(video, page, () => false, () => stalls++)
  t.mock.timers.tick(60_000)
  assert.equal(stalls, 1)
  stopReady()
})

test('an empty original URL does not bypass the settling period and reloads share the two-retry budget', () => {
  const recover = vodRecovery()
  assert.equal(recover(0), 'fallback')
  assert.equal(recover(9.9), 'fallback')
  assert.equal(recover(10), 'retry')
  assert.equal(recover(0), 'retry')
  assert.equal(recover(0), 'exhausted')
  assert.equal(recover(200), 'exhausted')
  assert.equal(vodRecovery()(10), 'retry')
})
