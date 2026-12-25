import test from 'node:test'
import assert from 'node:assert/strict'
import { gatewayBotFacts, remoteName, remoteRoster, type RemoteView } from '../src/shared/gatewayRoster'
import { safePresence, type GatewayBot, type GatewaySection } from '../src/shared/gateways'
import { allowsRead } from '../src/shared/readOnly'
import { DirectoryReader } from '../electron/gatewayDirectory'
import { CloudSleep } from '../electron/cloudSleep'
import { gatewayChildren } from '../electron/gatewayChildren'
import { OwnerReads, type ReadOwner } from '../electron/ownerReads'
import type { SidebarBatch } from '../electron/linkedHistory'
import type { Bot } from '../src/shared/types'

const now = Date.UTC(2026, 0, 20)
const day = 86_400_000
const bot = (profile: string, extra: Partial<GatewayBot> = {}): GatewayBot => ({
  profile,
  name: profile[0].toUpperCase() + profile.slice(1),
  unread: 0,
  working: false,
  ...extra,
})
const section = (id: string, bots: GatewayBot[], hidden?: GatewayBot[], extra = {}): GatewaySection => ({
  id,
  name: id,
  state: 'online',
  bots,
  hidden,
  ...extra,
})
const view = (extra: Partial<RemoteView> = {}): RemoteView => ({
  kind: 'all',
  activity: 'all',
  term: '',
  sort: 'recent',
  now,
  ...extra,
})
const names = [
  { id: 'studio', name: 'Studio' },
  { id: 'claw', name: 'Claw' },
]
const studio = section(
  'studio',
  [
    bot('otto', { lastActive: now - 9 * day }),
    bot('wren', { lastActive: now - day, pinned: true }),
    bot('ivy', { lastActive: now - 2 * day, working: true }),
    bot('room:1', { name: 'Cover team', lastActive: now - day, room: true }),
  ],
  [bot('juno', { lastActive: now - day })],
)
const claw = section(
  'claw',
  [bot('main', { name: 'Herald', lastActive: now, pinned: true }), bot('scout', { name: 'Otto' })],
  undefined,
  { engine: 'openclaw' },
)
const ids = (rows: { bot: GatewayBot }[] = []) => rows.map((r) => r.bot.profile)
const roster = (
  v = view(),
  slots = 6,
  linked = new Set<string>(),
  local = [{ id: 'default', name: 'Hermes' }],
) => remoteRoster([studio, claw], names, local, v, slots, linked)

test('pins from every gateway lead, hidden Bots end the list, and the rest go newest first', () => {
  const r = roster()
  assert.deepEqual(ids(r.tiles), ['wren', 'main'])
  assert.deepEqual(ids(r.groups.get('studio')), ['room:1', 'ivy', 'otto'])
  assert.deepEqual(ids(r.groups.get('claw')), ['scout'])
  assert.deepEqual(ids(r.hidden), ['juno'])
  assert.deepEqual([r.tiles[0], r.hidden[0]].map(remoteName), ['Wren · Studio', 'Juno · Studio'])
  // Two gateways have an Otto, so both say where they are. Ivy does not need to.
  assert.deepEqual([...r.groups.get('studio')!, ...r.groups.get('claw')!].map(remoteName), [
    'Cover team',
    'Ivy',
    'Otto · Studio',
    'Otto · Claw',
  ])
})

test('six faces fit at the top, and a Bot pinned as a link is not drawn twice', () => {
  const r = roster(view(), 1)
  assert.deepEqual([ids(r.tiles), ids(r.pinned)], [['wren'], ['main']])
  assert.deepEqual(ids(roster(view(), -1).pinned), ['wren', 'main'])
  assert.deepEqual(ids(roster(view(), 6, new Set([JSON.stringify(['studio', 'wren'])])).tiles), ['main'])
})

test('search and filters cover every gateway', () => {
  assert.deepEqual(ids(roster(view({ term: 'otto' })).results), ['otto', 'scout'])
  assert.deepEqual(roster(view({ term: 'otto' })).results.map(remoteName), ['Otto · Studio', 'Otto · Claw'])
  assert.equal(roster(view({ term: 'juno' })).results.length, 0)
  // A gateway's own name finds the Bots on it.
  assert.deepEqual(ids(roster(view({ term: 'claw' })).results).sort(), ['main', 'scout'])
  const groups = roster(view({ kind: 'groups' }))
  assert.deepEqual(
    [ids(groups.groups.get('studio')), groups.tiles.length, groups.hidden.length],
    [['room:1'], 0, 0],
  )
  assert.deepEqual(ids(roster(view({ activity: 'active' })).groups.get('studio')), ['ivy'])
  assert.deepEqual(ids(roster(view({ activity: 'older' })).groups.get('studio')), ['otto'])
})

test('a hand-made order stays only under Manual', () => {
  const s = section('studio', [
    bot('otto', { lastActive: 3, order: 1 }),
    bot('ivy', { lastActive: 1, order: 0 }),
    bot('wren', { lastActive: 9 }),
  ])
  const order = (sort: 'manual' | 'recent') =>
    ids(remoteRoster([s], names, [], view({ sort }), 6, new Set()).groups.get('studio'))
  assert.deepEqual(
    [order('manual'), order('recent')],
    [
      ['ivy', 'otto', 'wren'],
      ['wren', 'otto', 'ivy'],
    ],
  )
})

test('facts carry placement and never a message', () => {
  const b = {
    id: 'otto',
    name: 'Otto',
    lastActive: 5,
    createdAt: 2,
    pinned: true,
    preview: 'Private words',
    members: undefined,
  } as unknown as Bot
  assert.deepEqual(gatewayBotFacts(b, ['ivy', 'otto']), { lastActive: 5, created: 2, pinned: true, order: 1 })
  assert.deepEqual(gatewayBotFacts({ ...b, id: 'default' }, undefined), { lastActive: 5, created: 2 })
  const clean = safePresence({
    state: 'online',
    bots: [
      { ...bot('otto'), lastActive: Infinity, order: -1, pinned: 'yes', preview: 'Private words' } as never,
    ],
    hidden: [bot('juno')],
  })
  assert.deepEqual(clean, { state: 'online', bots: [bot('otto')], hidden: [bot('juno')] })
  assert.deepEqual(safePresence({ state: 'offline', bots: [], hidden: [bot('juno')] }), {
    state: 'offline',
    bots: [],
  })
})

test('a closed gateway’s directory marks pinned and hidden Bots from its roster alone', async (t) => {
  const calls: string[] = []
  const asked: string[] = []
  const reader = new DirectoryReader(
    () =>
      ({
        start() {},
        drain() {},
        kill() {},
        async request(method: string) {
          calls.push(method)
          return {
            profiles: [
              { name: 'default' },
              { name: 'juno', ui_meta: { 'hermes-bots': { hidden: true } } },
              { name: 'wren', ui_meta: { 'hermes-bots': { pinned: true } } },
            ],
          }
        },
      }) as never,
    undefined,
    undefined,
    () => false,
    { offline() {}, reconnected() {} },
    async (rows) => {
      asked.push(...rows.map((row) => row.id))
      return new Map(rows.map((row) => [row.id, 'data:image/webp;base64,AAAA']))
    },
  )
  t.after(() => reader.close())
  const read = await reader.read(true)
  assert.deepEqual(
    read.bots.map((b) => [b.profile, !!b.pinned]),
    [
      ['default', false],
      ['wren', true],
    ],
  )
  assert.deepEqual(
    read.hidden?.map((b) => b.profile),
    ['juno'],
  )
  // Their time is limited, so a hidden Bot never holds back one in the list.
  assert.deepEqual(asked, ['default', 'wren', 'juno'])
  // Pinned and hidden rows carry their photos too.
  for (const row of [...read.bots, ...read.hidden!])
    assert.equal(row.face?.image, 'data:image/webp;base64,AAAA', row.profile)
  assert.deepEqual(calls, ['profiles.list'])
})

test('chats under another gateway’s Bots come only from an open window that permits them', async () => {
  const chat = (sid: string, time: number) => ({
    sid,
    name: 'Chat ' + sid,
    time,
    pinned: false,
    unread: false,
  })
  const batch = {
    rows: new Map([
      ['otto', [chat('a', 2), chat('b', 1)]],
      ['ivy', []],
    ]),
    partial: false,
  } as unknown as SidebarBatch
  const owner: ReadOwner<SidebarBatch> = {
    id: 'studio',
    incarnation: '1',
    permits: (p) => p === 'otto' || p === 'ivy',
    read: async () => batch,
  }
  const reads = new OwnerReads<SidebarBatch>((id) => (id === 'studio' ? owner : undefined))
  const ask = (choices: unknown, o: typeof owner | null = owner, allowed = () => true) =>
    gatewayChildren(reads, o ?? undefined, 'studio', choices, allowed)
  const mode = 'recent:1'
  const rows = await ask([
    { profile: 'otto', mode },
    { profile: 'ivy', mode },
    { profile: 'secret', mode },
  ])
  assert.deepEqual(
    rows.map((r) => [r.profile, r.shown.map((c) => c.sid), r.more]),
    [['otto', ['a'], 1]],
  )
  assert.deepEqual(await ask([{ profile: 'otto', mode }], null), [])
  await assert.rejects(ask([{ profile: 'otto', mode: 'off' }]), /gateway changed/)
  await assert.rejects(
    ask([
      { profile: 'otto', mode },
      { profile: 'otto', mode },
    ]),
    /gateway changed/,
  )
  await assert.rejects(
    ask([{ profile: 'otto', mode }], owner, () => false),
    /gateway changed/,
  )
  assert.equal(allowsRead('gatewayChildren', {}), true)
})

test('an expired sign-in is told apart from a gateway that is only out of reach', async (t) => {
  for (const [message, expected] of [
    ['Your session expired. Sign in again.', { state: 'offline', bots: [], signedOut: true }],
    ['connect ECONNREFUSED', { state: 'offline', bots: [] }],
  ] as const) {
    const reader = new DirectoryReader(
      () =>
        ({
          start() {},
          drain() {},
          kill() {},
          async request() {
            throw Error(message)
          },
        }) as never,
      undefined,
      undefined,
      () => false,
      { offline() {}, reconnected() {} },
    )
    t.after(() => reader.close())
    assert.deepEqual(await reader.read(true), expected)
  }
  assert.deepEqual(safePresence({ state: 'offline', bots: [], signedOut: 'yes' as never }), {
    state: 'offline',
    bots: [],
  })
  assert.deepEqual(safePresence({ state: 'online', bots: [], signedOut: true }), {
    state: 'online',
    bots: [],
  })
})

test('waking a gateway clears only its own sleep mark, once', () => {
  const changes: [string, boolean][] = []
  const sleep = new CloudSleep((host, asleep) => changes.push([host, asleep]))
  sleep.update([
    { address: 'https://one.example.com', status: 'stopped' },
    { address: 'https://two.example.com', status: 'stopped' },
  ])
  sleep.awake('https://one.example.com/')
  sleep.awake('https://one.example.com')
  sleep.awake(undefined)
  assert.equal(sleep.has('https://one.example.com'), false)
  assert.equal(sleep.has('https://two.example.com'), true)
  assert.deepEqual(changes, [
    ['one.example.com', true],
    ['two.example.com', true],
    ['one.example.com', false],
  ])
})
