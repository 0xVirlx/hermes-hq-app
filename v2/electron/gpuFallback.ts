import { existsSync, mkdirSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'

/** The marker in the data folder that keeps HQ Bot without hardware acceleration. */
export function softwareRenderingPath(root: string): string {
  return join(root, 'software-rendering')
}

export function hardwareAccelerationEnabled(root: string): boolean {
  return !existsSync(softwareRenderingPath(root))
}

export function chooseSoftwareRendering(root: string): void {
  const file = softwareRenderingPath(root)
  mkdirSync(dirname(file), { recursive: true, mode: 0o700 })
  writeFileSync(file, '1', { mode: 0o600 })
}

type Gone = { type?: string; reason?: string }

/**
 * Chromium tries every GPU fallback mode and then aborts the whole app with
 * "GPU process isn't usable. Goodbye." when its GPU process cannot start. A
 * computer under memory pressure, or without a usable render node, can reject
 * the launch again and again. Restarting with software rendering avoids that
 * fatal abort, but only while this launch still has hardware acceleration on
 * and only once.
 */
export function shouldRestartWithoutGpu(
  ended: Gone,
  options: { hardwareEnabled: boolean; handled: boolean },
): boolean {
  if (options.handled || !options.hardwareEnabled) return false
  return ended.type === 'GPU' && ended.reason === 'launch-failed'
}
