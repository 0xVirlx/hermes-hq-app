import { uiText } from '../../shared/localization'
import { createContext, useContext, useEffect, type ReactNode } from 'react'
import { get, selectBot, set, toast, useHQ } from '../../store'
import type { QuickAction } from '../../shared/quickActions'
import { presenceOf, usePresence } from '../../botPresence'
import { Prompt } from '../Prompts'
import { useResource } from '../ui'
import { errorText } from '../../shared/identity'
import { windowHidden } from '../../windowVisibility'
import { activityRows, gatewayHealth, type ActivityRead } from './activityModel'
import { openRequests, otherRequests, unopenedRequests, waitingChats, type OtherRequest } from './requests'
import { safeSummary, savedSession } from './savedSession'

export const reportsActivity = (a: QuickAction) =>
  a.kind === 'gateway-status' || a.kind === 'active-runs' || a.kind === 'needs-you' || a.kind === 'approvals'

async function readActivity(profiles: string[], profile: string) {
  const status = window.hq.call('favoriteStatus', { profile }).catch(() => undefined)
  const reads: ActivityRead[] = []
  for (let i = 0; i < profiles.length; i += 3) {
    reads.push(
      ...(await Promise.all(
        profiles.slice(i, i + 3).map(async (bot) => {
          const [live, delegation, active] = await Promise.all([
            window.hq.call('sessions', { profile: bot, scope: 'live' }).catch(() => undefined),
            window.hq.rpc(bot, 'delegation.status', {}).catch(() => undefined),
            // An older gateway or OpenClaw has no such list. Requests in open chats still show.
            window.hq.rpc(bot, 'session.active_list', {}).catch(() => undefined),
          ])
          const sessions = Array.isArray(live?.sessions) ? live.sessions : undefined
          return {
            profile: bot,
            sessions,
            waiting: waitingChats(bot, active?.sessions, sessions),
            more: !!live?.next_cursor || (live?.sessions?.length || 0) >= 200,
            helpers: Array.isArray(delegation?.active) ? delegation.active : undefined,
          }
        }),
      )),
    )
  }
  return { reads, report: await status }
}

type Snapshot = Awaited<ReturnType<typeof readActivity>>
const Context = createContext<{ snapshot?: Snapshot; loading: boolean; tick: number }>({ loading: false, tick: 0 })

// One bounded read per refresh, shared by every expanded activity card.
export function ActivityProvider({
  profile,
  enabled,
  tick,
  children,
}: {
  profile: string
  enabled: boolean
  tick: number
  children: ReactNode
}) {
  const bots = useHQ((s) => s.bots)
  const online = useHQ((s) => s.status === 'online')
  const gateway = useHQ((s) => s.host?.gatewayId)
  const profiles = bots.filter((b) => !b.hidden && !b.members).map((b) => b.id)
  // A non-default profile query scopes /api/status to that one Bot and can
  // hide a failure on another channel. Use the account report when available.
  const selected = profiles.includes('default')
    ? 'default'
    : profiles.includes(profile)
      ? profile
      : profiles[0]
  const scope = JSON.stringify([gateway, selected, profiles])
  const { value, loading } = useResource(
    async () => {
      if (enabled && online && selected) return { scope, data: await readActivity(profiles, selected) }
    },
    [scope, enabled, online, tick],
    true,
  )
  const snapshot = value?.scope === scope && online ? value.data : undefined
  return <Context.Provider value={{ snapshot, loading, tick }}>{children}</Context.Provider>
}

async function openOwner(profile: string, sid: string) {
  const { workspace, host, prefs } = get()
  try {
    const row = await savedSession(profile, sid)
    const current = get()
    if (
      current.workspace !== workspace ||
      current.prefs.quickPage !== prefs.quickPage ||
      current.host?.gatewayId !== host?.gatewayId
    )
      return
    if (
      row &&
      current.status === 'online' &&
      current.bots.some((b) => b.id === profile && !b.hidden && !b.members)
    )
      return await selectBot(profile, sid, false, row)
  } catch {
    /* A missing owner must never redirect to the Bot's main chat. */
  }
  toast('This conversation is unavailable. Refresh Favorites.')
}

// Another gateway keeps its requests in its own window. The shared Bots list
// already says which of its Bots are waiting, so the card can lead there.
function useOtherRequests(tick: number, only?: string): OtherRequest[] {
  const shared = useHQ((s) => (s.gatewayTabs?.enabled ? s.gatewayTabs : undefined))
  const names = shared?.gateways.filter((g) => g.id !== shared.id) ?? []
  const ids = JSON.stringify(names.map((g) => g.id))
  const on = !!names.length && !only
  const { value, reload } = useResource(
    async () => (on && !windowHidden() ? window.hq.call('gatewayDirectory', { refresh: false }) : []),
    [on, ids, tick],
    true,
  )
  useEffect(() => {
    if (!on) return
    return window.hq.listen((event) => {
      if (event.kind === 'gatewayRosterChanged' && !windowHidden()) reload()
    })
  }, [on, reload])
  return on ? otherRequests(value, names) : []
}

async function openOther({ gateway, profile, sid }: OtherRequest) {
  try {
    await window.hq.call('gatewayUse', { id: gateway, profile, sid })
  } catch (error) {
    if (!errorText(error).includes('Gateway change cancelled')) toast(error)
  }
}

function Requests({ a }: { a: QuickAction }) {
  const { snapshot, tick } = useContext(Context)
  const threads = useHQ((s) => s.threads)
  const bots = useHQ((s) => s.bots).filter((b) => !b.hidden && !b.members)
  const name = (profile: string) => bots.find((b) => b.id === profile)?.name || profile
  const requests = openRequests(
    threads,
    bots.map((b) => b.id),
    a.bot,
  )
  const waiting = unopenedRequests(snapshot?.reads ?? [], Object.values(threads), a.bot)
  const others = useOtherRequests(tick, a.bot)
  const count = requests.length + waiting.length + others.length
  // Say so when only this window's chats could be checked.
  const checked = !!snapshot && snapshot.reads.every((r) => (a.bot && a.bot !== r.profile) || r.waiting)
  if (!count)
    return a.kind === 'approvals' ? (
      <>
        <strong>{uiText('No Approvals Waiting')}</strong>
        <small>{uiText('Tool permissions and bot questions show here for one-tap answers.')}</small>
        {!checked && <small>{uiText('Only open chats were checked.')}</small>}
      </>
    ) : (
      <small>{uiText(checked ? 'No pending requests.' : 'No pending requests in open chats.')}</small>
    )
  return (
    <>
      <small role="status">{uiText('%@ waiting').replace('%@', String(count))}</small>
      {requests.map(({ id, chatKey, thread, question }) => (
        <section className="qa-request" key={id} aria-label={name(thread.profile)}>
          <button className="link" onClick={() => void selectBot(thread.profile, thread.sid)}>
            {uiText('Open')} {name(thread.profile)}
          </button>
          {question.type === 'approval' || question.type === 'clarify' ? (
            <Prompt q={question} t={thread} chatKey={chatKey} />
          ) : (
            <small>{uiText('A reply is needed.')}</small>
          )}
        </section>
      ))}
      {waiting.map((w) => (
        <section className="qa-request" key={'waiting|' + w.profile + '|' + w.sid} aria-label={name(w.profile)}>
          <button className="link" onClick={() => void openOwner(w.profile, w.sid)}>
            {uiText('Open')} {name(w.profile)}
            {w.title && ' · ' + safeSummary(w.title)}
          </button>
          <small>{uiText('Status unconfirmed. Open chat to review.')}</small>
        </section>
      ))}
      {others.map((o) => (
        <section
          className="qa-request"
          key={'other|' + o.gateway + '|' + o.profile}
          aria-label={o.name + ' · ' + o.bot}
        >
          <button className="link" onClick={() => void openOther(o)}>
            {uiText('Open')} {o.name} · {o.bot}
          </button>
          <small>{uiText(o.openClaw ? 'Respond in OpenClaw' : 'Status unconfirmed. Open chat to review.')}</small>
        </section>
      ))}
    </>
  )
}

// A standing problem, such as a provider that needs signing in again.
function Problems({ a }: { a: QuickAction }) {
  const presence = usePresence()
  const bots = useHQ((s) => s.bots).filter((b) => !b.hidden && !b.members && (!a.bot || a.bot === b.id))
  return bots.map((bot) => {
    const { attention } = presenceOf(presence, bot)
    return (
      attention && (
        <section className="qa-request" key={bot.id} aria-label={bot.name}>
          <button className="link" onClick={() => void selectBot(bot.id)}>
            {uiText('Open')} {bot.name}
          </button>
          <small className="qa-late">{attention}</small>
        </section>
      )
    )
  })
}

export function Activity({ a }: { a: QuickAction }) {
  const { snapshot, loading } = useContext(Context)
  const threads = useHQ((s) => s.threads)
  const bots = useHQ((s) => s.bots).filter((b) => !b.hidden && !b.members)
  const online = useHQ((s) => s.status === 'online')
  const name = (profile: string) => bots.find((b) => b.id === profile)?.name || profile
  const { chats, helpers, partial } = activityRows(
    (snapshot?.reads ?? bots.map((b) => ({ profile: b.id }))).filter((r) => !a.bot || r.profile === a.bot),
    Object.values(threads),
  )
  const health = gatewayHealth(snapshot?.report)
  const aggregate = !a.bot ? snapshot?.report?.active : undefined
  const total = Math.max(chats.length, aggregate || 0)
  const warning = !online
    ? 'Offline · Activity may be stale.'
    : !snapshot && loading
      ? 'Checking activity…'
      : [
          health.stale && 'Stale gateway report',
          (partial || health.partial || total > chats.length) && 'Partial report',
        ]
          .filter(Boolean)
          .join(' · ')
  const totals =
    total +
    (total === 1 ? ' active chat' : ' active chats') +
    ' · ' +
    helpers.length +
    (helpers.length === 1 ? ' helper' : ' helpers')
  if (a.kind === 'gateway-status')
    return (
      <>
        <strong>
          {!online ? uiText("Offline") : !snapshot && loading ? 'Checking gateway…' : health.label}
          {!!health.outages.length && ' · ' + health.outages.length + ' down'}
        </strong>
        {warning && <small role="status">{warning}</small>}
        {online && snapshot && <small>{totals}</small>}
        {health.outages.slice(0, 4).map((p) => (
          <small className="qa-late" key={p.label}>
            {p.label} · {p.state}
          </small>
        ))}
        <button className="link" onClick={() => set({ gatewayOpen: true })}>
          {uiText("Gateways")}
        </button>
      </>
    )
  return (
    <>
      {a.kind !== 'active-runs' && <Requests a={a} />}
      {a.kind === 'needs-you' && <Problems a={a} />}
      {a.kind !== 'approvals' && (
        <>
          {warning && <small role="status">{warning}</small>}
          {online && (snapshot || chats.length + helpers.length > 0) && (
            <>
              <small>
                {total} running · {helpers.length} {helpers.length === 1 ? 'helper' : 'helpers'}
              </small>
              {chats.map((c) => (
                <button
                  className="link"
                  key={c.profile + '|' + c.sid}
                  onClick={() => void openOwner(c.profile, c.sid)}
                >
                  {name(c.profile)} · {safeSummary(c.title)}
                </button>
              ))}
              {helpers.map((h) => (
                <button
                  className="link"
                  key={'helper|' + h.profile + '|' + h.id}
                  disabled={!h.owner}
                  onClick={() => void openOwner(h.profile, h.owner)}
                >
                  Helper · {name(h.profile)} · {safeSummary(h.goal)}
                  {!h.owner && ' · Owner unavailable'}
                </button>
              ))}
            </>
          )}
        </>
      )}
    </>
  )
}
