// Cue's iPhone app (ios/) shows this web app and listens for a few requests
// (ios/CuePhone/WebApp.swift).
type Handler = { postMessage: (message: Record<string, string>) => void }

function handler(): Handler | undefined {
  return (window as unknown as { webkit?: { messageHandlers?: { cue?: Handler } } }).webkit?.messageHandlers?.cue
}

export function phoneApp(): boolean {
  return handler() !== undefined
}

// The app asks for a server's address again.
export function changeServer() {
  handler()?.postMessage({ changeServer: '1' })
}
