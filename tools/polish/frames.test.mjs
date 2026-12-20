import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

function run(t, lines, stretches = [], commit = 'prior') {
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'cue-frames-'))
  t.after(() => fs.rmSync(out, { recursive: true, force: true }))
  fs.mkdirSync(path.join(out, 'tv'))
  fs.writeFileSync(path.join(out, 'tv/frames.txt'), lines.join('\n'))
  const prior = path.join(out, 'prior.json')
  fs.writeFileSync(prior, JSON.stringify({commit, stretches}))
  const summary = execFileSync(process.execPath, [fileURLToPath(new URL('./frames.mjs', import.meta.url)), out, prior],
    { env: { ...process.env, GITHUB_SHA: 'current' }, encoding: 'utf8' })
  return { summary, ...JSON.parse(fs.readFileSync(path.join(out, 'tv/frames.json'))) }
}

function sample(name, frames, janky, p90) {
  return `I CueFrames: ${name}: Total frames rendered: ${frames}; Janky frames: ${janky}; 90th percentile: ${p90}ms; Number Slow UI thread: 7; Number Slow bitmap uploads: 3; Number Frame deadline missed: 8`
}

test('zero-frame and incomplete stats cannot report smooth playback', t => {
  const report = run(t, [sample('rail', 0, 0, 4950), 'home: Total frames rendered: 42'])
  assert.equal(report.overallJankyPct, null)
  assert.deepEqual(report.skipped, ['rail', 'home'])
  assert.deepEqual(report.stretches, [])
  assert.match(report.summary, /no usable samples/)
})

test('requires sufficient frames on both sides, breaks ties by p90 and deduplicates the closing summary', t => {
  const rows = [sample('home', 20, 20, 150), sample('search', 44, 44, 300), sample('short', 19, 19, 600)]
  const report = run(t, [...rows, ...rows], [
    {stretch: 'home', frames: 0, jankyPct: 0, p90ms: 4950},
    {stretch: 'search', frames: 21, jankyPct: 100, p90ms: 150},
    {stretch: 'short', frames: 30, jankyPct: 0},
  ])
  assert.deepEqual(report.compared, ['search'])
  assert.deepEqual(report.worse, ['search'])
  assert.equal(report.stretches.length, 3)
  assert.equal(report.stretches[1].slowUploads, 3)
  assert.match(report.summary, /worst search/)
})

test('a ten-point increase requires a known code change', t => {
  const old = [{stretch: 'list', frames: 20, jankyPct: 10}]
  const rows = [sample('list', 20, 4, 100)]
  assert.deepEqual(run(t, rows, old).worse, ['list'])
  for (const sha of ['', 'current']) assert.deepEqual(run(t, rows, old, sha).compared, [])
})
