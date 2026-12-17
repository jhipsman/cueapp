import { useLayoutEffect, useRef, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { backKey, tvRemote } from './tv'

// The TV web view handles hardware Back by going back in browser history.
// Give an open popup one entry there so Back closes just that popup. Picking
// an item replaces the entry, so returning from its page never reopens it.
export function useWatchMenu(name: 'more' | 'profile' | 'sheet') {
  const location = useLocation()
  const navigate = useNavigate()
  const tv = tvRemote()
  const [localKey, setLocalKey] = useState<string | null>(null)
  if (localKey && localKey !== location.key) setLocalKey(null)
  const open = tv ? location.state?.watchMenu === name : localKey === location.key
  const trigger = useRef<HTMLButtonElement>(null)
  const panel = useRef<HTMLDivElement>(null)
  const opener = useRef<string | null>(null)

  function close() {
    if (tv) navigate(-1)
    else setLocalKey(null)
  }
  function toggle() {
    if (open) return close()
    if (tv) {
      const { pathname, search, hash } = location
      navigate({ pathname, search, hash }, { state: { watchMenu: name, opener: location.key } })
    } else setLocalKey(location.key)
  }
  function go(to: string) {
    if (to === location.pathname && !location.search) return close()
    setLocalKey(null)
    navigate(to, { replace: tv })
  }

  useLayoutEffect(() => {
    if (open) {
      opener.current = location.state?.opener ?? location.key
      if (tv || trigger.current?.matches(':focus-visible')) {
        const current = panel.current?.querySelector<HTMLElement>('[aria-current="page"]:not(:disabled)')
        const target = current ?? panel.current?.querySelector<HTMLElement>('button:not(:disabled)')
        target?.focus({ preventScroll: true })
      }
    } else {
      if (tv && opener.current === location.key) trigger.current?.focus({ preventScroll: true })
      opener.current = null
    }
  }, [open, tv, location])

  // Handle Back as soon as focus enters the popup. A fast remote can
  // deliver the next key before passive effects run after the first paint.
  useLayoutEffect(() => {
    if (!open) return
    const onKey = (e: KeyboardEvent) => {
      if (e.defaultPrevented || e.isComposing || !backKey(e)) return
      e.preventDefault()
      if (e.repeat) return
      if (tv) navigate(-1)
      else {
        setLocalKey(null)
        trigger.current?.focus({ preventScroll: true })
      }
    }
    const onDown = (e: PointerEvent) => {
      if (panel.current?.contains(e.target as Node) || trigger.current?.contains(e.target as Node)) return
      if (tv) navigate(-1)
      else setLocalKey(null)
    }
    document.addEventListener('keydown', onKey)
    document.addEventListener('pointerdown', onDown)
    return () => {
      document.removeEventListener('keydown', onKey)
      document.removeEventListener('pointerdown', onDown)
    }
  }, [open, tv, navigate])

  return { trigger, panel, open, toggle, go }
}
