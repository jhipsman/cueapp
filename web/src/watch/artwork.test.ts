import { test } from 'node:test'
import assert from 'node:assert/strict'
import { setImmediate } from 'node:timers/promises'
import { ArtworkCache, tvArtwork } from './artwork.ts'

const logo = { logo: 'new', colour: '123,45,67' }

test('the banner and card share a lookup until the final viewer leaves', async () => {
  const cache = new ArtworkCache()
  const request = Promise.withResolvers<typeof logo>()
  const seen: string[] = []
  let signal: AbortSignal | undefined
  const leave = cache.subscribe('movie-1', (s) => {
    signal = s
    return request.promise
  }, () => seen.push('card'))
  cache.subscribe('movie-1', () => assert.fail('duplicate lookup'), () => seen.push('banner'))
  leave?.()
  assert.equal(signal?.aborted, false)
  request.resolve(logo)
  await setImmediate()
  assert.deepEqual(seen, ['banner'])
  assert.deepEqual(cache.peek('movie-1'), logo)
  cache.subscribe('movie-1', () => assert.fail('missed cache hit'), () => seen.push('cached'))
  assert.deepEqual(seen, ['banner', 'cached'])
})

test('a cancelled response cannot replace a newer request for the same title', async () => {
  const cache = new ArtworkCache()
  const stale = Promise.withResolvers<typeof logo>()
  const current = Promise.withResolvers<typeof logo>()
  const seen: string[] = []
  let signal: AbortSignal | undefined
  const leave = cache.subscribe('tv-1', (s) => {
    signal = s
    return stale.promise
  }, () => seen.push('stale'))
  leave?.()
  assert.equal(signal?.aborted, true)
  cache.subscribe('tv-1', () => current.promise, () => seen.push('current'))
  stale.resolve({ ...logo, logo: 'old' })
  await setImmediate()
  assert.equal(cache.peek('tv-1'), undefined)
  current.resolve(logo)
  await setImmediate()
  assert.deepEqual(seen, ['current'])
  assert.deepEqual(cache.peek('tv-1'), logo)
})

test('at most three artwork requests run at once and skipped titles leave the queue', async () => {
  const cache = new ArtworkCache()
  const requests = Promise.withResolvers<typeof logo>()
  const started: string[] = []
  const view = (key: string) => cache.subscribe(key, () => {
    started.push(key)
    return requests.promise
  }, () => {})
  view('1')
  view('2')
  view('3')
  const skipped = view('4')
  view('5')
  assert.deepEqual(started, ['1', '2', '3'])
  skipped?.()
  requests.resolve(logo)
  await setImmediate()
  assert.deepEqual(started, ['1', '2', '3', '5'])
  assert.equal(cache.peek('4'), undefined)
  assert.deepEqual(cache.peek('5'), logo)
})

test('temporary failures allow retries and long sessions evict old artwork', async () => {
  const cache = new ArtworkCache()
  const failed = await new Promise((done) => cache.subscribe('0', () => Promise.reject(new Error('offline')), done))
  assert.equal(failed, null)
  assert.equal(cache.peek('0'), undefined)
  for (let i = 0; i <= 256; i++) {
    const value = await new Promise((done) => cache.subscribe(String(i), () => Promise.resolve(logo), done))
    assert.deepEqual(value, logo)
  }
  assert.equal(cache.peek('0'), undefined)
  assert.deepEqual(cache.peek('256'), logo)
})

test('only TMDB poster and backdrop URLs are resized for TV cards', () => {
  const base = 'https://image.tmdb.org/t/p/'
  assert.equal(tvArtwork(base + 'w500/a.jpg'), base + 'w342/a.jpg')
  assert.equal(tvArtwork(base + 'w1280/b.jpg'), base + 'w780/b.jpg')
  for (const url of [base + 'w185/tiny.jpg', 'https://other.invalid/t/p/w1280/a', '/images?url=' + base + 'w500/a']) {
    assert.equal(tvArtwork(url), url)
  }
})
