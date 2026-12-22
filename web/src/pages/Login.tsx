import { useEffect, useState, type FormEvent } from 'react'
import { Link } from 'react-router-dom'
import { api } from '../api'
import { useAuth } from '../AuthContext'
import { useDarkPage } from '../useDarkPage'
import CueWordmark from '../components/CueWordmark'
import { DOCS_URL } from '../docs'
import { titleFor } from '../documentTitle'
import './household.css'
import { required } from '../validate'
import { FieldError, FormProblem, useValidation } from '../useValidation'
import { changeServer, phoneApp } from '../phoneApp'

export default function Login() {
  const { refresh, streamingOnly } = useAuth()
  useDarkPage(streamingOnly)
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [ticket, setTicket] = useState('') // two-step sign-in: the password was right, now the code
  const [code, setCode] = useState('')
  const [canJoin, setCanJoin] = useState(false) // a family code is set: "Create an account"
  useEffect(() => {
    document.title = titleFor('Sign in')
    api
      .familyCodeOpen()
      .then((o) => setCanJoin(o.open))
      .catch(() => undefined)
  }, [])

  // Sign-in only checks that both boxes are filled in. The username format is
  // never checked here, so an older account with an unusual name can still get in.
  const v = useValidation({
    username: required(username, 'Enter your username.'),
    password: required(password, 'Enter your password.'),
  })

  async function onSubmit(e: FormEvent) {
    e.preventDefault()
    if (busy || (!ticket && !v.attempt())) return
    setError('')
    setBusy(true)
    try {
      if (ticket) {
        await api.loginCode(ticket, code)
      } else {
        const r = await api.login(username, password)
        if (r.twoStep && r.ticket) {
          setTicket(r.ticket)
          return
        }
      }
      await refresh()
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err)
      setError(msg)
      if (ticket && /again/i.test(msg) && /sign in/i.test(msg)) {
        setTicket('') // the ticket ran out: back to the password
        setCode('')
      }
    } finally {
      setBusy(false)
    }
  }

  return (
    <main className={streamingOnly ? 'auth-page household' : 'auth-page'}>
      <form className="auth-card" onSubmit={onSubmit}>
        <h1 className="sr-only">Sign in to Cue</h1>
        <div className="auth-logo">
          <CueWordmark className="auth-wordmark" />
        </div>
        <p className="auth-sub">{ticket ? 'Verify this device' : streamingOnly ? 'Welcome back to your household' : 'Sign in to continue'}</p>
        {error && <p className="error-text">{error}</p>}
        {ticket ? (
          <>
            <label>
              Code from your authenticator app
              <input
                value={code}
                onChange={(e) => setCode(e.target.value)}
                autoFocus
                inputMode="numeric"
                autoComplete="one-time-code"
                placeholder="123456"
                maxLength={20}
              />
            </label>
            <p className="auth-sub" style={{ margin: 0 }}>
              Lost your phone? Type one of your backup codes instead.
            </p>
            <button className="primary" type="submit" disabled={busy || code.trim().length < 6}>
              {busy ? 'Checking…' : 'Sign in'}
            </button>
            <button
              type="button"
              className="link-button"
              onClick={() => {
                setTicket('')
                setCode('')
                setError('')
              }}
            >
              Back
            </button>
          </>
        ) : (
          <>
            <label>
              Username
              <input
                value={username}
                onChange={(e) => setUsername(e.target.value)}
                autoFocus
                autoComplete="username"
                {...v.bind('username', username, setUsername)}
              />
              <FieldError v={v} name="username" />
            </label>
            <label>
              Password
              <input type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="current-password" {...v.bind('password')} />
              <FieldError v={v} name="password" />
            </label>
            <button className="primary" type="submit" disabled={busy}>
              {busy ? 'Signing in…' : 'Sign in'}
            </button>
          </>
        )}
        <FormProblem v={v} verb="sign in" />
        {canJoin && (
          <p className="auth-sub auth-join">
            New here? <Link to="/join">Create an account</Link>
          </p>
        )}
        {phoneApp() && !ticket && (
          <button type="button" className="link-button" onClick={changeServer}>
            {window.location.host} · Change server
          </button>
        )}
        <details className="forgot">
          <summary>Forgot your password?</summary>
          <p>
            Cue can&apos;t send reset emails. Ask an administrator to set a new password in Settings &gt; Accounts. If you&apos;re the owner, run this on the
            server that runs Cue:
          </p>
          <code className="forgot-cmd">cd /opt/cue &amp;&amp; docker compose exec -u 1000:1000 cue /app/app reset-password &lt;username&gt;</code>
          <p>
            It asks for a new password and signs that account out everywhere. Not using Docker? See{' '}
            <a href={`${DOCS_URL}/accounts.md`} target="_blank" rel="noreferrer">
              the accounts page
            </a>
            .
          </p>
        </details>
      </form>
    </main>
  )
}
