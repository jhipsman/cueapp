// How smoothly each stretch of the TV walk drew, from Android's own frame
// counts (dumpsys gfxinfo, reset at every step: the "CueFrames" log lines
// that tv-walk.sh keeps in tv/frames.txt). Writes tv/frames.json and prints
// one summary line. Given last night's frames.json, it also says which
// stretches got worse, so a stutter shows up as a number in the morning.
//
// The emulator draws in software (SwiftShader), so the numbers are much
// worse than on a real TV: compare them night to night, not with a target.
//
//   node tools/polish/frames.mjs <polish-out> [last night's frames.json]
import fs from 'node:fs'
import path from 'node:path'

const out = process.argv[2]
const beforeFile = process.argv[3]
const txt = path.join(out, 'tv', 'frames.txt')
if (!fs.existsSync(txt)) {
  console.log('tv frames: not recorded')
  process.exit(0)
}

const num = (s, re) => {
  const m = s.match(re)
  return m ? Number(m[1]) : null
}
const stretches = []
const seen = new Set()
for (const line of fs.readFileSync(txt, 'utf8').split('\n')) {
  const m = line.match(/CueFrames: ([^:]+): (.*)$/) || line.match(/^([^:]+): (.*)$/)
  // The walk logs every stretch again in its closing "all:" summary: keep the first.
  if (!m || m[1] === 'all' || seen.has(m[1].trim())) continue
  seen.add(m[1].trim())
  const s = m[2]
  const total = num(s, /Total frames rendered: (\d+)/)
  if (total === null) continue
  stretches.push({
    stretch: m[1].trim(),
    frames: total,
    janky: num(s, /Janky frames: (\d+)/) ?? 0,
    jankyPct: num(s, /Janky frames: \d+ \(([\d.]+)%\)/) ?? 0,
    p50ms: num(s, /50th percentile: (\d+)ms/),
    p90ms: num(s, /90th percentile: (\d+)ms/),
    p99ms: num(s, /99th percentile: (\d+)ms/),
  })
}

// The commit this run recorded (GITHUB_SHA in CI): with the same code as last
// night, any difference is the emulator's own noise, not a change to explain.
const commit = process.env.GITHUB_SHA ?? ''
let before = []
let beforeCommit = ''
try {
  if (beforeFile) {
    const b = JSON.parse(fs.readFileSync(beforeFile, 'utf8'))
    before = b.stretches ?? []
    beforeCommit = b.commit ?? ''
  }
} catch {
  before = []
}
const sameCode = commit !== '' && commit === beforeCommit
const was = Object.fromEntries(before.map((b) => [b.stretch, b]))
for (const s of stretches) {
  const b = was[s.stretch]
  if (b) {
    s.jankyPctBefore = b.jankyPct
    s.p90msBefore = b.p90ms
  }
}

const allFrames = stretches.reduce((n, s) => n + s.frames, 0)
const allJanky = stretches.reduce((n, s) => n + s.janky, 0)
const overall = allFrames ? Math.round((1000 * allJanky) / allFrames) / 10 : 0
// Worse: at least 10 points more janky frames, or the 90th percentile up by
// half and by at least 150 ms (the emulator's frame times come in 50 ms
// steps, so the same code moves 150 to 250 ms from one night to the next),
// on a stretch with enough frames to count, and only when the code changed.
const worse = sameCode
  ? []
  : stretches.filter(
      (s) =>
        s.frames >= 20 &&
        s.jankyPctBefore !== undefined &&
        (s.jankyPct - s.jankyPctBefore >= 10 || (s.p90msBefore && s.p90ms >= s.p90msBefore * 1.5 && s.p90ms - s.p90msBefore >= 150)),
    )
const worst = [...stretches].filter((s) => s.frames >= 20).sort((a, b) => b.jankyPct - a.jankyPct)[0]

fs.writeFileSync(path.join(out, 'tv', 'frames.json'), JSON.stringify({ commit, overallJankyPct: overall, stretches, worse: worse.map((s) => s.stretch) }, null, 2))
console.log(
  `tv frames: ${overall}% janky overall` +
    (worst ? `, worst ${worst.stretch} ${worst.jankyPct}% (90th ${worst.p90ms} ms)` : '') +
    (!before.length
      ? ''
      : sameCode
        ? ', same code as last night (not compared)'
        : worse.length
          ? `, worse than last night: ${worse.map((s) => `${s.stretch} ${s.jankyPctBefore}%→${s.jankyPct}%, 90th ${s.p90msBefore}→${s.p90ms} ms`).join('; ')}`
          : ', none worse than last night'),
)
