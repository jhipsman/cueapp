import assert from 'node:assert/strict'
import { getEventListeners } from 'node:events'
import { test, type TestContext } from 'node:test'
import { releaseSignal, signalFor } from './requestSignal.ts'

test('a read with no signal of its own gets the time limit', () => {
  const s = signalFor(undefined, 5000)
  assert.ok(s)
  assert.equal(s.aborted, false)
})

test('a write with no signal of its own gets none', () => {
  assert.equal(signalFor(undefined, undefined), undefined)
  assert.equal(signalFor(null, undefined), undefined)
})

test('the caller\'s signal is used when there is no time limit', () => {
  const own = new AbortController()
  assert.equal(signalFor(own.signal, undefined), own.signal)
})

test('cancelling the caller\'s signal stops a read that also has a time limit', () => {
  const own = new AbortController()
  const s = signalFor(own.signal, 60_000)
  assert.ok(s)
  assert.notEqual(s, own.signal)
  assert.equal(s.aborted, false)
  own.abort()
  assert.equal(s.aborted, true)
})

test('the time limit still stops a read that has a signal of its own', async () => {
  const own = new AbortController()
  const s = signalFor(own.signal, 10)
  assert.ok(s)
  await new Promise((r) => setTimeout(r, 60))
  assert.equal(s.aborted, true)
  assert.equal(own.signal.aborted, false)
})

function without(t: TestContext, method: 'any' | 'timeout') {
  const original = Object.getOwnPropertyDescriptor(AbortSignal, method)!
  Object.defineProperty(AbortSignal, method, { value: undefined })
  t.after(() => Object.defineProperty(AbortSignal, method, original))
  t.mock.timers.enable({ apis: ['setTimeout'] })
}

test('without AbortSignal.any the deadline still fires and releases the caller', (t) => {
  without(t, 'any')
  const own = new AbortController()
  const s = signalFor(own.signal, 50)!
  t.mock.timers.tick(49)
  assert.equal(s.aborted, false)
  t.mock.timers.tick(1)
  assert.equal(s.reason.name, 'TimeoutError')
  assert.equal(own.signal.aborted, false)
  assert.equal(getEventListeners(own.signal, 'abort').length, 0)
})

test('without AbortSignal.any caller cancellation clears the timer and preserves the reason', (t) => {
  without(t, 'any')
  const own = new AbortController()
  const clear = t.mock.method(globalThis, 'clearTimeout')
  const s = signalFor(own.signal, 100)!
  const reason = new Error('changed channels')
  own.abort(reason)
  assert.equal(s.reason, reason)
  assert.equal(clear.mock.callCount(), 1)
  assert.equal(getEventListeners(own.signal, 'abort').length, 0)
  assert.equal(signalFor(own.signal, 100), own.signal)
})

test('without AbortSignal.timeout reads with and without a caller still time out', (t) => {
  without(t, 'timeout')
  const own = new AbortController()
  const simple = signalFor(null, 25)!
  const combined = signalFor(own.signal, 25)!
  t.mock.timers.tick(25)
  assert.equal(simple.reason.name, 'TimeoutError')
  assert.equal(combined.reason.name, 'TimeoutError')
  assert.equal(own.signal.aborted, false)
})

test('finishing a read releases both fallback handlers without cancelling the caller', (t) => {
  without(t, 'any')
  const own = new AbortController()
  const s = signalFor(own.signal, 50)!
  releaseSignal(s)
  releaseSignal(s)
  assert.equal(getEventListeners(own.signal, 'abort').length, 0)
  assert.equal(own.signal.aborted, false)
  t.mock.timers.tick(50)
  assert.equal(s.aborted, false)
})
