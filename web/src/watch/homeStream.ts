// Only the web Home view opts into snapshots. Native clients, older servers
// and the screensaver continue to use one JSON response.
export async function readSnapshots<T>(response: Response, publish: (value: T) => void): Promise<T> {
  let last: T | undefined
  let pending = ''
  function readLine(line: string) {
    if (!line.trim()) return
    const value: T = JSON.parse(line)
    last = value
    publish(value)
  }
  // Some TV browsers buffer fetch responses instead of exposing a reader.
  if (!response.body?.getReader || typeof TextDecoder === 'undefined') {
    for (const line of (await response.text()).split('\n')) readLine(line)
  } else {
    const reader = response.body.getReader()
    const decoder = new TextDecoder()
    try {
      for (;;) {
        const { done, value } = await reader.read()
        pending += decoder.decode(value, { stream: !done })
        const lines = pending.split('\n')
        pending = lines.pop() ?? ''
        for (const line of lines) readLine(line)
        if (done) break
      }
      readLine(pending)
    } catch (err) {
      await reader.cancel().catch(() => undefined)
      throw err
    } finally {
      reader.releaseLock()
    }
  }
  if (last === undefined) throw new SyntaxError('Empty home response')
  return last
}
