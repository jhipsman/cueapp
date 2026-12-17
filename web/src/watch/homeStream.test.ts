import assert from 'node:assert/strict'
import { test } from 'node:test'
import { readSnapshots } from './homeStream.ts'

const encode = (text: string) => new TextEncoder().encode(text)

test('publish the first row before EOF and handle split UTF-8, CRLF and a final line without LF', async () => {
  const first = Promise.withResolvers<void>()
  const seen: unknown[] = []
  let send!: ReadableStreamDefaultController<Uint8Array>
  const response = new Response(new ReadableStream({ start(controller) { send = controller } }))
  const result = readSnapshots(response, (value) => {
    seen.push(value)
    first.resolve()
  })
  for (const byte of encode('\n{"name":"Café 🎞","partial":true}\r\n')) send.enqueue(Uint8Array.of(byte))
  await first.promise
  assert.deepEqual(seen, [{ name: 'Café 🎞', partial: true }])
  send.enqueue(encode('{"name":"Final"}'))
  send.close()
  assert.deepEqual(await result, { name: 'Final' })
  assert.equal(seen.length, 2)
  assert.equal(response.body?.locked, false)
})

test('older TV browsers can read a buffered feed or just a final snapshot', async () => {
  for (const text of ['{"rows":[]}\n', '{"partial":true}\n{"rows":[]}']) {
    const response = { body: null, text: async () => text } as Response
    const seen: unknown[] = []
    assert.deepEqual(await readSnapshots(response, value => seen.push(value)), { rows: [] })
    assert.equal(seen.length, text.trim().split('\n').length)
  }
})

test('truncated or empty responses fail without dropping a previously published row', async () => {
  const seen: unknown[] = []
  for (const text of [' \n', '{"partial":true}\n{"rows":']) {
    const response = new Response(text)
    await assert.rejects(readSnapshots(response, value => seen.push(value)), SyntaxError)
    assert.equal(response.body?.locked, false)
  }
  assert.deepEqual(seen, [{ partial: true }])
})

test('a broken record immediately cancels an open reader', async () => {
  let cancelled = false
  const response = new Response(new ReadableStream({
    start(controller) { controller.enqueue(encode('bad json\n')) },
    cancel() { cancelled = true },
  }))
  await assert.rejects(readSnapshots(response, () => assert.fail()), SyntaxError)
  assert(cancelled)
  assert.equal(response.body?.locked, false)
})
