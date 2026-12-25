import test from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { guardOutputStream, isBrokenPipe } from '../electron/stdioGuard'

test('only EPIPE and EIO are swallowed on main-process output streams', () => {
  const out = new EventEmitter()
  const other = new EventEmitter()
  const reported: string[] = []
  const disposeOut = guardOutputStream(out, 'stdout', (error) => {
    reported.push((error as NodeJS.ErrnoException).code || 'unknown')
  })
  const disposeOther = guardOutputStream(other, 'stderr')

  out.emit('error', Object.assign(new Error('broken pipe'), { code: 'EPIPE' }))
  out.emit('error', Object.assign(new Error('terminal closed'), { code: 'EIO' }))
  assert.deepEqual(reported, [])
  out.emit('error', Object.assign(new Error('permission denied'), { code: 'EACCES' }))
  assert.deepEqual(reported, ['EACCES'])
  other.emit('error', Object.assign(new Error('io error'), { code: 'EIO' }))
  assert.throws(
    () => other.emit('error', Object.assign(new Error('io error'), { code: 'ENXIO' })),
    /io error/,
  )

  disposeOut()
  disposeOther()
  // After disposal the listener is gone, so errors are no longer intercepted.
  assert.throws(
    () => other.emit('error', Object.assign(new Error('terminal closed'), { code: 'EIO' })),
    /terminal closed/,
  )
  assert.equal(isBrokenPipe(Object.assign(new Error('broken'), { code: 'EPIPE' })), true)
  assert.equal(isBrokenPipe(Object.assign(new Error('closed'), { code: 'EIO' })), true)
  assert.equal(isBrokenPipe(Object.assign(new Error('denied'), { code: 'EACCES' })), false)
  assert.equal(isBrokenPipe(new Error('EPIPE')), false)
  assert.equal(isBrokenPipe(null), false)
})
