import { useEffect, useState, type FormEvent } from 'react'
import { api } from '../api'
import { useAuth } from '../AuthContext'
import { useDarkPage } from '../useDarkPage'
import CueWordmark from '../components/CueWordmark'
import PasswordStrength from '../components/PasswordStrength'
import { titleFor } from '../documentTitle'
import { FieldError, FormProblem, useValidation } from '../useValidation'
import './household.css'
import * as check from '../validate'

// The first run of Cue as a family streaming app: one card, like signing
// in, that creates the owner's account and opens Watch. Everything else
// (Premiumize, Comet, the movie info key, Live TV) is in Settings > Streaming,
// and Watch says what is still missing.
export default function Welcome() {
  const { refresh } = useAuth()
  useDarkPage(true)
  const [name, setName] = useState('')
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [setupCode, setSetupCode] = useState('')
  const [codeRequired, setCodeRequired] = useState(false)
  const [error, setError] = useState('')
  const [stage, setStage] = useState<'intro' | 'account' | 'finish'>('intro')
  const [agreed, setAgreed] = useState(false)
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    document.title = titleFor('Welcome')
    api
      .onboardingStatus()
      .then((s) => setCodeRequired(!!s.setupCodeRequired))
      .catch(() => undefined)
  }, [])

  const v = useValidation({
    name: check.maxLength(name, 100, 'Your name'),
    username: check.firstError(check.required(username, 'Choose a username to sign in with, at least 3 characters.'), check.username(username)),
    password: check.firstError(check.required(password, 'Choose a password of at least 8 characters.'), check.password(password)),
    setupCode: codeRequired && !setupCode.trim() ? 'Enter the setup code from your server.' : null,
  })

  async function onSubmit(e: FormEvent) {
    e.preventDefault()
    if (busy || !agreed || (stage !== 'finish' && !v.attempt())) return
    setError('')
    setBusy(true)
    try {
      if (stage !== 'finish') {
        await api.createAdmin({ username, password, name: name.trim() || undefined, setupCode: setupCode.trim() || undefined })
        setPassword('')
        setSetupCode('')
        setStage('finish')
      }
      await api.putSettings({ legalAcknowledged: true, onboardingDone: true })
      await refresh()
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err))
      setBusy(false)
    }
  }

  if (stage === 'intro') return (
    <main className="auth-page household">
      <section className="auth-card">
        <CueWordmark className="auth-wordmark" />
        <h1>Welcome home</h1>
        <p>Set up your private library. You’ll create the owner account first, then connect your services and invite your household.</p>
        <button type="button" className="primary" onClick={() => setStage('account')}>Get started</button>
      </section>
    </main>
  )
  if (stage === 'finish') return (
    <main className="auth-page household">
      <form className="auth-card" onSubmit={onSubmit}>
        <h1>Your account is ready</h1>
        {error && <p role="alert">Cue couldn’t save the final settings. {error}</p>}
        <button type="submit" className="primary" disabled={busy}>{busy ? 'Opening Cue…' : 'Retry final settings'}</button>
      </form>
    </main>
  )
  return (
    <main className="auth-page household">
      <form className="auth-card" onSubmit={onSubmit}>
        <h1 className="sr-only">Create your Cue account</h1>
        <div className="auth-logo">
          <CueWordmark className="auth-wordmark" />
        </div>
        <p className="auth-sub">Create your account. You&apos;ll be the owner: you add your family and change the settings.</p>
        {error && <p className="error-text">{error}</p>}
        <label>
          Your name
          <input value={name} onChange={(e) => setName(e.target.value)} autoComplete="given-name" autoFocus {...v.bind('name', name, setName)} />
          <FieldError v={v} name="name" />
        </label>
        <label>
          Username
          <input value={username} onChange={(e) => setUsername(e.target.value)} autoComplete="username" autoCapitalize="none" spellCheck={false} {...v.bind('username', username, setUsername)} />
          <FieldError v={v} name="username" />
        </label>
        <label>
          Password
          <input type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="new-password" {...v.bind('password')} />
          <FieldError v={v} name="password" />
          {password && <PasswordStrength password={password} />}
        </label>
        {codeRequired && (
          <label>
            Setup code
            <input
              value={setupCode}
              onChange={(e) => setSetupCode(e.target.value.toUpperCase())}
              autoComplete="off"
              autoCapitalize="characters"
              spellCheck={false}
              placeholder="ABCD-EFGH-JKLM"
              {...v.bind('setupCode', setupCode, setSetupCode)}
            />
            <FieldError v={v} name="setupCode" />
            <small className="field-hint">
              So no one else can claim your server. The installer showed it; or on the server run{' '}
              <code>cd /opt/cue &amp;&amp; docker compose logs cue | grep setup_code</code>
            </small>
          </label>
        )}
        <label className="household-consent">
          <input type="checkbox" checked={agreed} onChange={e => setAgreed(e.target.checked)} required />
          I’ll use Cue only with media and services I’m authorized to access.
        </label>
        <button className="primary" type="submit" disabled={busy || !agreed}>
          {busy ? 'Creating your account…' : 'Create account'}
        </button>
        <FormProblem v={v} verb="create your account" />
        <button type="button" disabled={busy} onClick={() => setStage('intro')}>Back</button>
      </form>
    </main>
  )
}
