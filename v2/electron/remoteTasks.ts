import { normalizeTask, normalizeTaskList, serializeTaskFields, type TaskList, type TaskOps } from '../src/shared/tasks'
import { normalizePage, repeatRules, type TaskRef } from '../src/shared/taskActions'
import { GatewayHttpError, type GatewayHttp, type HttpRequest } from './gatewayHttp'
import { taskChange } from './taskChanges'
import type { StoreChatLink } from './taskChat'
import type { StoreDocument } from './taskDocuments'

// Same primary-profile routes as HermesKit's TasksAPI. Only the operations
// in ops are renderer-callable. No IPC-supplied path, method, body or owner.
const plugin = '/api/plugins/hermes-hq-push'
const base = plugin + '/tasks'
const changed = 'Tasks changed in HQ. Refresh and review your changes.'
type Operations = { [K in Exclude<keyof TaskOps, 'taskReminders'>]: (q: TaskOps[K][0]) => Promise<TaskOps[K][1]> }
function segment(value: string) {
  if (typeof value !== 'string' || !/^[a-zA-Z0-9_-]{1,128}$/.test(value)) throw Error(changed)
  return '/' + value
}
function revision(n: number) {
  if (!Number.isSafeInteger(n) || n < 0) throw Error(changed)
  return n
}
function match(list: TaskList, { id, rev }: TaskRef) {
  segment(id)
  const task = list.tasks.find(t => t.id === id)
  if (!task || task.rev !== revision(rev)) throw Error(changed)
  return task
}

export function remoteTasks(http: GatewayHttp, known: (profile: string) => boolean,
  scope: (write: boolean) => string | undefined, availability: (enabled: boolean) => void,
  page?: (id: string, current: () => boolean) => Promise<string>) {
  let snapshot: { owner: string; list: TaskList; pages: boolean } | undefined
  let reading: { owner: string; tick: number; result: Promise<TaskList> } | undefined
  let writing = false, generation = 0, access = 0
  let enabled = false
  function publish(available: boolean) {
    if (!available) {
      access++
      snapshot = undefined
    }
    enabled = available
    availability(available)
  }
  function session(profile: string, write = false, probing = false) {
    if (!probing && !enabled) throw Error('Tasks is unavailable on this gateway.')
    const epoch = access
    const lease = scope(write)
    if (!lease || !known(profile)) throw Error('Reconnect to this gateway before opening Tasks.')
    const owner = lease
    const current = () => epoch === access && scope(write) === owner && known(profile)
    function failure(error: unknown, root = false): never {
      if (!current()) throw Error(changed)
      if (error instanceof GatewayHttpError) {
        if (error.status === 401 || error.status === 403 || (root && error.status === 404)) publish(false)
        if (error.status === 409) throw Error(changed)
      }
      throw error
    }
    async function send(method: HttpRequest['method'], path: string, body?: unknown, query?: Record<string, string>) {
      if (!current()) throw Error(changed)
      const answer = await http({ profile: 'default', method, path, body, query, current,
        ...(path.endsWith('/attach') && { timeout: 120000 }) }).catch(error => failure(error, path === base))
      if (!current()) throw Error(changed)
      return answer
    }
    async function list(full = false) {
      const tick = generation
      const prior = !full && snapshot?.owner === owner ? snapshot.list : undefined
      try {
        const answer = await send('GET', base, undefined, prior ? { since: String(prior.rev) } : undefined)
        if (generation !== tick || !current()) throw Error(changed)
        if (answer.unchanged === true) {
          if (!prior || prior.rev !== answer.rev) throw Error(changed)
          return prior
        }
        if (!Number.isSafeInteger(answer.rev) || Number(answer.rev) < 0 || (prior && Number(answer.rev) < prior.rev)) throw Error(changed)
        const data = normalizeTaskList({ repeats: repeatRules, ...answer })
        if (new Set(data.tasks.map(t => t.id)).size !== data.tasks.length) throw Error(changed)
        if (data.enabled === false) {
          publish(false)
          return { rev: data.rev, enabled: false, tasks: [] }
        }
        if (typeof answer.ideas === 'number' && answer.ideas > 0) {
          const page = await send('GET', base + '/ideas')
          data.ideas = normalizeTaskList({ tasks: [], suggestions: page.ideas }).ideas
        } else if (answer.ideas === 0) data.ideas = []
        if (!current() || tick !== generation) throw Error(changed)
        snapshot = { owner, list: data, pages: answer.pages === true }
        publish(true)
        return data
      } catch (error) {
        if (current() && tick === generation) snapshot = undefined
        throw error
      }
    }
    async function patch(ref: TaskRef, fields: object) {
      const saved = normalizeTask(await send('PATCH', base + segment(ref.id), { ...fields, rev: revision(ref.rev) }))
      if (saved.id !== ref.id || saved.rev <= ref.rev) throw Error(changed)
      return saved
    }
    // Tasks and an opened detail can ask for the same primary list in one
    // render. Share only the in-flight GET. Each waiter checks its own grant.
    async function read() {
      const tick = generation
      if (!reading || reading.owner !== owner || reading.tick !== tick) {
        const result = list().finally(() => {
          if (reading?.result === result) reading = undefined
        })
        reading = { owner, tick, result }
      }
      const data = await reading.result
      if (tick !== generation || !current()) throw Error(changed)
      return data
    }
    return { list, read, send, patch, current, failure }
  }
  type Session = ReturnType<typeof session>
  async function write<T>(profile: string, perform: (s: Session) => Promise<T>) {
    if (writing) throw Error('Wait for the current task change to finish.')
    const s = session(profile, true)
    writing = true
    generation++
    snapshot = undefined
    try {
      const result = await perform(s)
      if (!s.current()) throw Error(changed)
      return result
    } finally {
      writing = false
      generation++
    }
  }
  function fields(input: unknown) {
    const value = serializeTaskFields(input)
    if (value.bot && !known(value.bot)) throw Error('Choose an available Bot.')
    return value
  }
  // Match TasksAPI.reconcilePrep: a failed scheduler sync is not a failed
  // task save. In particular, never encourage replaying a completed write.
  async function reconcile(s: Session, bots: Set<string>) {
    for (const bot of bots) {
      if (!known(bot)) continue
      await s.send('POST', base + '/prep-job' + segment(bot)).catch(() => {
        if (!s.current()) throw Error(changed)
      })
    }
  }
  async function change(s: Session, raw: TaskOps['taskChange'][0]['change']) {
    const c = taskChange(raw, known)
    const before = await s.list(true)
    if (!before.enabled) throw Error('Tasks is off.')
    snapshot = undefined
    let committed = false
    const prep = new Set<string>()
    try {
      switch (c.kind) {
        case 'preferences':
          for (const key of Object.keys(c.fields) as (keyof typeof c.fields)[])
            if (before.settings?.[key] !== c.before[key]) throw Error(changed)
          await s.send('PUT', base + '/settings', c.fields)
          break
        case 'section': {
          const rows = before.sections
          if (before.rev !== c.rev || !rows?.some(row => row.id === c.section.id)) throw Error(changed)
          const sections = rows.flatMap(row => row.id !== c.section.id ? [row] : c.remove ? [] : [c.section])
          await s.send('PUT', base + '/sections', { sections })
          break
        }
        case 'goal':
          if (c.task) await s.send('PATCH', plugin + '/goals' + segment(c.task.id), { ...c.fields, rev: c.task.rev })
          else await s.send('POST', plugin + '/goals', c.fields)
          break
        case 'offer':
          await s.send('POST', base + '/offers' + segment(c.id), { action: c.action, list: true })
          break
        case 'idea':
          await s.send('POST', base + '/ideas' + segment(c.id) + (c.action === 'dismiss' ? '/dismiss' : '/add'),
            c.action === 'dismiss' ? undefined : { start: c.action === 'start' })
          break
        case 'prepare': {
          const task = match(before, c.task)
          if (!task.bot || !known(task.bot) || task.who === 'me' || task.status === 'done') throw Error(changed)
          await s.patch(task, { prep: c.enabled })
          prep.add(task.bot)
          break
        }
        case 'promote': {
          const task = match(before, c.task)
          const step = task.steps?.find(row => row.id === c.step && !row.done)
          if (!step || (step.who === 'bot' && (!task.bot || !known(task.bot)))) throw Error(changed)
          await s.send('POST', base, { title: step.title, section: task.section, goal: task.goal,
            milestone: task.milestone, ...(step.who === 'bot' && { who: 'bot', bot: task.bot }) })
          committed = true
          await s.patch(task, { steps: task.steps?.filter(row => row !== step) })
          break
        }
        case 'delete':
        case 'batch': {
          // DELETE and bulk actions have no transactional route. Validate the
          // whole selection first; never replay an already committed prefix.
          for (const item of c.items) {
            const task = match(before, item)
            if (task.prep && task.bot && known(task.bot)) prep.add(task.bot)
          }
          for (const item of c.items) {
            if ('fields' in item) await s.patch(item, item.fields)
            else await s.send('DELETE', base + segment(item.id))
            committed = true
          }
          break
        }
      }
      committed = true
      await reconcile(s, prep)
      return await s.list(true)
    } catch (error) {
      if (committed) throw Error('Some changes were saved. Refresh Tasks before making more changes.')
      throw error
    }
  }
  const ops: Operations = {
    tasks: async q => {
      if (Object.keys(q).some(k => k !== 'profile')) throw Error(changed)
      return session(q.profile).read()
    },
    taskPage: async ({ profile, id }) => {
      segment(id)
      const s = session(profile)
      const list = snapshot && snapshot.owner === scope(false) ? snapshot.list : await s.read()
      const task = list.tasks.find(t => t.id === id)
      if (!task || !s.current()) throw Error(changed)
      const summary = normalizePage(task.page)
      if (!page || !snapshot?.pages) return summary
      const remotePage = await page(id, s.current).catch(error => s.failure(error))
      if (!s.current()) throw Error(changed)
      return { ...summary, remotePage }
    },
    taskCreate: q => write(q.profile, async s => {
      const input = fields(q.fields)
      if (!input.title || input.status || input.keep_open) throw Error('Enter a title for the new task.')
      return normalizeTask(await s.send('POST', base, input))
    }),
    taskUpdate: q => write(q.profile, async s => {
      const input = fields(q.fields)
      segment(q.id)
      revision(q.rev)
      if (!('who' in input || 'bot' in input)) {
        const saved = await s.patch(q, input)
        if (input.status && saved.prep && saved.bot) await reconcile(s, new Set([saved.bot]))
        return saved
      }
      const previous = match(await s.list(true), q)
      snapshot = undefined
      const who = input.who ?? previous.who
      const bot = who === 'me' ? null : 'bot' in input ? input.bot : previous.bot
      const changedOwner = bot !== previous.bot || (who === 'me') !== (previous.who === 'me')
      const saved = await s.patch(q, {
        ...input,
        ...(who === 'me' && { bot: null, prep: false,
          steps: (input.steps ?? previous.steps)?.map(step => ({ ...step, who: 'me' })) }),
        ...(changedOwner && previous.chat && { chat: null }),
      })
      if (previous.prep || saved.prep) {
        const bots = new Set<string>()
        if (previous.bot) bots.add(previous.bot)
        if (saved.bot) bots.add(saved.bot)
        await reconcile(s, bots)
      }
      return saved
    }),
    taskChange: q => write(q.profile, s => change(s, q.change)),
    taskListCreate: q => write(q.profile, async s => {
      if (typeof q.name !== 'string' || !q.name.trim() || q.name.length > 60) throw Error('Name the list.')
      const before = await s.list(true)
      if (!before.enabled || !before.sections || revision(q.rev) !== before.rev) throw Error(changed)
      const sections = [...before.sections, { id: '', name: q.name.trim() }]
      const answer = await s.send('PUT', base + '/sections', { sections })
      snapshot = undefined
      const added = normalizeTaskList({ sections: answer.sections, tasks: [] }).sections?.at(-1)
      if (!added || added.name !== q.name.trim() || before.sections.some(row => row.id === added.id)) throw Error(changed)
      return { id: added.id, name: added.name }
    }),
  }
  return {
    ops,
    // Combined Tasks may inspect a disabled/missing service to show its actual
    // status. This remains an authenticated primary-profile GET, not a grant
    // for any mutation. Available reads share the ordinary Tasks flight.
    readSnapshot: () => enabled ? session('default').read() : session('default', false, true).list(),
    reset() { generation++; publish(false) },
    async probe() {
      const turn = ++generation
      try {
        const s = session('default', false, true)
        const settings = await s.send('GET', base + '/settings')
        if (turn === generation && s.current()) publish(settings.enabled === true)
      } catch { if (turn === generation) publish(false) }
    },
    async attachment(q: TaskRef & { profile: string; item: string }) {
      const s = session(q.profile)
      const task = match(await s.list(true), q)
      const items = task.made?.filter(row => row.id === q.item) ?? []
      const file = items[0]
      const profile = file?.by === 'you' ? 'default' : task.chat?.profile || task.bot || q.profile
      if (!s.current() || items.length !== 1 || file?.kind !== 'file' || !known(profile)) throw Error(changed)
      return { profile, path: file.ref, sid: file.by === 'you' ? '' : task.chat?.session_id ?? '' }
    },
    link: (q: StoreChatLink) => write(q.profile, s => s.patch(q, { chat: { profile: q.bot, session_id: q.session_id } })),
    document: (q: StoreDocument) => write(q.profile, async s => {
      const task = match(await s.list(true), q)
      if (task.status === 'done') throw Error('Reopen the task before changing attachments.')
      const path = base + segment(q.id)
      snapshot = undefined
      if (q.action === 'detach') {
        if (!task.made?.some(row => row.id === q.item)) throw Error(changed)
        await s.send('DELETE', path + '/made' + segment(q.item))
      } else if (q.action === 'file' || q.action === 'link') {
        await s.send('POST', path + '/attach', q.action === 'file'
          ? { kind: 'file', name: q.name, data: q.data } : { kind: 'link', url: q.url, title: q.title })
      } else throw Error(changed)
      return { list: await s.list(true) }
    }),
  }
}
