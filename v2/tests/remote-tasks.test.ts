import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import test from 'node:test'
import { GatewayHttpError, type GatewayHttp, type HttpRequest } from '../electron/gatewayHttp'
import { remoteTasks } from '../electron/remoteTasks'
import { taskDocuments } from '../electron/taskDocuments'
import { workRoute } from '../src/shared/gatewayActions'
import { railAvailable, saveRail, visibleRail } from '../src/shared/rail'
import type { HostInfo } from '../src/shared/types'

// Exercise the public fixture's own route, including the unchanged shortcut.
const [first, unchanged, created, edited, completed, sections, assigned, finished] = JSON.parse(execFileSync('python3', ['-B', '-c', `
import json, os, pathlib, runpy, shutil, tempfile
with tempfile.TemporaryDirectory() as root:
    os.environ['HQN_REF'] = root
    shutil.copytree('../windows/ci/fixtures', pathlib.Path(root, 'scripts'), ignore=shutil.ignore_patterns('__pycache__'))
    fx = runpy.run_path('../scripts/pages-fixture-gateway.py')
    fx['seed_tasks'].__globals__.update(TASK_LISTS=True, T0=1800000000)
    fx['seed_tasks']()
    def send(method, path='', query={}, body={}):
        status, result = fx['tasks_route'](method, fx['TASKS_ROUTE'] + path, query, body)
        assert status == 200
        return result
    first = send('GET')
    unchanged = send('GET', query={'since': [str(first['rev'])]})
    added = send('POST', body={'title': 'Check proof'})
    path = '/' + added['id']
    edited = send('PATCH', path, body={'rev': added['rev'], 'title': 'Final proof'})
    done = send('PATCH', path, body={'rev': edited['rev'], 'status': 'done'})
    sections = send('PUT', '/sections', body={'sections': first['sections'] + [{'id': '', 'name': 'Printing'}]})
    assigned = send('POST', body={'title': 'Coordinate prints', 'who': 'bot', 'bot': 'jasper', 'prep': True})
    finished = send('PATCH', '/' + assigned['id'], body={'rev': assigned['rev'], 'status': 'done'})
    print(json.dumps([first, unchanged, added, edited, done, sections, assigned, finished]))
`], { encoding: 'utf8' }))
const base = '/api/plugins/hermes-hq-push/tasks'
const profile = 'jasper'
const api = (http: GatewayHttp, scope = () => 'first', availability = (_: boolean) => {}) =>
  remoteTasks(http, p => p === 'default' || p === profile, scope, availability)

test('remote Tasks pin and restored position follow this gateway’s settings, including missing and disabled', async () => {
  const pins = saveRail({ order: ['bots', 'tasks', 'jobs'], hidden: [] })
  for (const enabled of [true, false, undefined]) {
    const host = { platform: 'darwin', gatewayName: 'Archive' } as HostInfo
    const service = api(async q => {
      assert.equal(q.path, base + '/settings')
      if (enabled === undefined) throw new GatewayHttpError(404)
      return { enabled }
    }, undefined, available => { host.remoteTasks = available })
    assert.equal(railAvailable('tasks', host), false)
    await service.probe()
    assert.deepEqual(workRoute(host, 'tasks'), enabled ? { page: 'tasks' } : undefined)
    assert.equal(railAvailable('tasks', host), !!enabled)
    assert.deepEqual(visibleRail(pins, host), enabled ? ['bots', 'tasks', 'jobs'] : ['bots', 'jobs'])
    assert.equal(railAvailable('tasks', { ...host, engine: 'openclaw' }), false)
  }
})

async function connected(http: GatewayHttp, scope?: () => string) {
  const service = api(async q => q.path === base + '/settings' ? { enabled: true } : http(q), scope)
  await service.probe()
  return service
}

test('primary Tasks list and native create, edit and complete agree with the public pages fixture', async () => {
  const calls: HttpRequest[] = []
  const responses = [first, { ...unchanged }, created, { task: edited }, completed]
  const { ops } = await connected(async q => { calls.push(q); return responses.shift() })
  const list = await ops.tasks({ profile })
  assert.equal(list.tasks.length, first.tasks.length)
  assert.equal(list.sections?.find(s => s.id === 'sec_work')?.name, 'Work')
  const budget = list.tasks.find(t => t.id === 't_w_budget')!
  assert.equal(budget.sourceProfile, 'default')
  assert.equal(budget.offer?.by, 'default')
  assert.equal(budget.position, 2)
  assert.ok(list.tasks.find(t => t.id === 't_lunch')?.page?.next)
  assert.equal(await ops.tasks({ profile }), list)
  const added = await ops.taskCreate({ profile, fields: { title: 'Check proof' } })
  const update = await ops.taskUpdate({ profile, id: added.id, rev: added.rev, fields: { title: 'Final proof' } })
  const done = await ops.taskUpdate({ profile, id: added.id, rev: update.rev, fields: { status: 'done' } })
  assert.equal(done.status, 'done')
  assert.equal(done.title, 'Final proof')
  assert.deepEqual(calls.map(q => [q.method, q.path, q.profile, q.query, q.body]), [
    ['GET', base, 'default', undefined, undefined], ['GET', base, 'default', { since: String(first.rev) }, undefined],
    ['POST', base, 'default', undefined, { title: 'Check proof' }],
    ['PATCH', base + '/' + added.id, 'default', undefined, { rev: added.rev, title: 'Final proof' }],
    ['PATCH', base + '/' + added.id, 'default', undefined, { rev: update.rev, status: 'done' }],
  ])
})

test('declines arbitrary routes, wrong profiles, stale writes and late replies', async () => {
  let calls = 0, owner = 'first'
  const { ops } = await connected(async () => { calls++; owner = 'other'; return first }, () => owner)
  for (const id of ['../settings', '..', '%2f', 'foo?bar', 'a/b'])
    await assert.rejects(ops.taskUpdate({ profile, id, rev: 1, fields: { status: 'done' } }))
  await assert.rejects(ops.tasks({ profile: 'unknown' }))
  await assert.rejects(ops.tasks({ profile, ...{ path: '/other', method: 'PUT' } }))
  await assert.rejects(ops.taskUpdate({ profile, id: 'one', rev: -1, fields: { status: 'done' } }))
  assert.equal(calls, 0)
  await assert.rejects(ops.tasks({ profile }))
  assert.equal(calls, 1)
})

test('one list for a concurrent detail; a retired account cannot publish into a later login', async () => {
  let requests = 0
  let release!: (value: typeof first) => void
  const deferred = new Promise<typeof first>(resolve => { release = resolve })
  const service = await connected(async () => { requests++; return deferred })
  const a = service.ops.tasks({ profile })
  const b = service.ops.taskPage({ profile: 'default', id: 't_lunch' })
  assert.equal(requests, 1)
  service.reset()
  await service.probe()
  release(first)
  await Promise.all([assert.rejects(a), assert.rejects(b)])
  assert.equal((await service.ops.tasks({ profile })).rev, first.rev)
  assert.equal(requests, 2)
})

test('access failure retires the pin and every cached task; reconnect needs an unconditional read', async () => {
  for (const status of [401, 403, 404, 'disabled']) {
    let visible = false, lost = false
    const service = api(async q => {
      if (q.path === base + '/settings') return { enabled: true }
      if (lost) {
        if (typeof status === 'number') throw new GatewayHttpError(status)
        return { ...first, settings: { enabled: false } }
      }
      assert.equal(q.query, undefined)
      return first
    }, undefined, enabled => { visible = enabled })
    await service.probe()
    await service.ops.tasks({ profile })
    assert.ok(visible)
    lost = true
    await assert.rejects(service.ops.tasks({ profile }))
    assert.equal(visible, false)
    await assert.rejects(service.ops.taskPage({ profile, id: 't_lunch' }))
    await assert.rejects(service.ops.taskCreate({ profile, fields: { title: 'Private draft' } }))
    lost = false
    await service.probe()
    assert.equal((await service.ops.tasks({ profile })).rev, first.rev)
  }
})

test('validate the full selection before deleting; a partial write never replays the prefix', async () => {
  const sent: string[] = []
  const { ops } = await connected(async q => {
    if (q.method === 'GET') return first
    sent.push(q.method + ' ' + q.path)
    if (sent.length === 2) throw new GatewayHttpError(409)
    return {}
  })
  const items = [{ id: 't_lunch', rev: 3 }, { id: 't_w_budget', rev: 1 }]
  await assert.rejects(ops.taskChange({ profile, change: { kind: 'delete', items } }))
  assert.deepEqual(sent, [])
  items[1].rev = 2
  await assert.rejects(ops.taskChange({ profile, change: { kind: 'delete', items } }), /Some changes were saved/)
  assert.deepEqual(sent, ['DELETE ' + base + '/t_lunch', 'DELETE ' + base + '/t_w_budget'])
})

test('remote attachments come only from the verified task and cannot name a local file', async () => {
  const { attachment } = await connected(async () => first)
  const q = { profile, id: 't_dentist', rev: 3, item: 'm2' }
  assert.deepEqual(await attachment(q), { path: '/home/hermes/documents/insurance-card.pdf', profile: 'default', sid: '' })
  await assert.rejects(attachment({ ...q, rev: 1 }))
  await assert.rejects(attachment({ ...q, item: 'm1' }))
})

test('adding a link keeps normalized ownership and never accepts picker paths from the renderer', async () => {
  const writes: HttpRequest[] = []
  const service = await connected(async q => {
    if (q.method === 'GET') return first
    writes.push(q)
    return {}
  })
  const never = async (): Promise<never> => { throw Error('Unexpected local file access') }
  const run = taskDocuments({ available: () => true, scope: () => 'current', store: service.document,
    files: { inspect: never, inspectTile: never }, pick: never })
  const target = { profile, id: 't_w_budget', rev: 2 }
  const { list } = await run({ ...target, action: 'link', url: 'https://example.org/review', title: 'Review' })
  assert.equal(writes.length, 1)
  assert.equal(writes[0].path, base + '/t_w_budget/attach')
  assert.deepEqual(writes[0].body, { kind: 'link', url: 'https://example.org/review', title: 'Review' })
  assert.equal(list?.tasks.find(t => t.id === target.id)?.sourceProfile, 'default')
  await assert.rejects(run({ ...target, action: 'file', ...{ path: '/private', data: 'bytes' } }), /Unexpected local file access/)
  assert.equal(writes.length, 1)
})

test('adding a list preserves existing order and accepts only the new server id', async () => {
  const { ops } = await connected(async q => {
    if (q.method === 'GET') return first
    assert.equal(q.method, 'PUT')
    assert.equal(q.path, base + '/sections')
    const { sections: rows } = q.body as { sections: { id: string }[] }
    assert.deepEqual(rows.slice(0, -1).map(row => row.id), first.sections.map((row: { id: string }) => row.id))
    assert.deepEqual(rows.at(-1), { id: '', name: 'Printing' })
    return sections
  })
  const request = { profile, rev: first.rev, name: 'Printing' }
  await assert.rejects(ops.taskListCreate({ ...request, rev: first.rev + 1 }))
  assert.deepEqual(await ops.taskListCreate(request), sections.sections.at(-1))
})

test('completing a prepared task reconciles only its assigned Bot; never trust IPC chat or prep fields', async () => {
  const calls: string[] = []
  const { ops } = await connected(async q => {
    calls.push(`${q.method} ${q.path}`)
    if (q.method === 'PATCH') {
      assert.deepEqual(q.body, { rev: assigned.rev, status: 'done' })
      return finished
    }
    return { ok: true }
  })
  const fields = { status: 'done' as const, chat: { profile: 'other' }, prep: false }
  const saved = await ops.taskUpdate({ profile, id: assigned.id, rev: assigned.rev, fields })
  assert.equal(saved.status, 'done')
  assert.deepEqual(calls, [`PATCH ${base}/${assigned.id}`, `POST ${base}/prep-job/jasper`])
})

test('a rejected Task Page also retires access and cached rows', async () => {
  let available = false
  const service = remoteTasks(async q => q.path.endsWith('/settings') ? { enabled: true } : first,
    () => true, () => 'owner', enabled => { available = enabled }, async () => { throw new GatewayHttpError(403) })
  await service.probe()
  await assert.rejects(service.ops.taskPage({ profile, id: 't_lunch' }))
  assert.equal(available, false)
  await assert.rejects(service.ops.tasks({ profile }))
})

test('read-only authority cannot mutate, even with a visible pin', async () => {
  const store = remoteTasks(async q => {
    if (q.path === base + '/settings') return { enabled: true }
    assert.equal(q.method, 'GET')
    return first
  }, () => true, write => write ? undefined : 'read-only', () => {})
  await store.probe()
  assert.ok((await store.ops.tasks({ profile })).tasks.length)
  await assert.rejects(store.ops.taskCreate({ profile, fields: { title: 'New' } }))
})
