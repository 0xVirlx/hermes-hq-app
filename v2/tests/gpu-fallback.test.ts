import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import {
  chooseSoftwareRendering,
  hardwareAccelerationEnabled,
  shouldRestartWithoutGpu,
  softwareRenderingPath,
} from '../electron/gpuFallback'

test('choosing software rendering keeps it until hardware acceleration is turned back on', (t) => {
  const root = join(mkdtempSync(join(tmpdir(), 'hq-rendering-')), 'data')
  t.after(() => rmSync(join(root, '..'), { recursive: true, force: true }))
  assert.equal(hardwareAccelerationEnabled(root), true)
  chooseSoftwareRendering(root)
  assert.equal(hardwareAccelerationEnabled(root), false)
  const file = softwareRenderingPath(root)
  assert.ok(existsSync(file))
  assert.equal(readFileSync(file, 'utf8'), '1')
})

test('only a GPU process that could not launch asks for a restart without hardware acceleration', () => {
  const hardware = { hardwareEnabled: true, handled: false }
  assert.equal(shouldRestartWithoutGpu({ type: 'GPU', reason: 'launch-failed' }, hardware), true)
  for (const ended of [
    { type: 'GPU', reason: 'crashed' },
    { type: 'GPU', reason: 'clean-exit' },
    { type: 'GPU', reason: 'killed' },
    { type: 'Renderer', reason: 'launch-failed' },
    { type: 'Utility', reason: 'oom' },
  ]) {
    assert.equal(shouldRestartWithoutGpu(ended, hardware), false)
  }
  assert.equal(
    shouldRestartWithoutGpu({ type: 'GPU', reason: 'launch-failed' }, { hardwareEnabled: false, handled: false }),
    false,
  )
  assert.equal(
    shouldRestartWithoutGpu({ type: 'GPU', reason: 'launch-failed' }, { hardwareEnabled: true, handled: true }),
    false,
  )
})
