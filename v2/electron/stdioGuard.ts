// Electron's main process writes diagnostics to stdout/stderr. A launcher or
// terminal that exits closes those pipes and the next write raises EPIPE or
// EIO, which Electron reports as a main-process crash. Swallow only EPIPE and
// EIO; hand every other stream error to the reporter so it is not lost.
export function isBrokenPipe(error: unknown): boolean {
  if (typeof error !== 'object' || error === null) return false
  const code = (error as NodeJS.ErrnoException).code
  return code === 'EPIPE' || code === 'EIO'
}

export type StreamErrorReporter = (error: unknown, stream: string) => void

interface ErrorStream {
  on(event: 'error', listener: (error: unknown) => void): unknown
  off?(event: 'error', listener: (error: unknown) => void): unknown
  removeListener?(event: 'error', listener: (error: unknown) => void): unknown
}

export function guardOutputStream(
  stream: ErrorStream,
  name: string,
  report?: StreamErrorReporter,
): () => void {
  const listener = (error: unknown) => {
    if (isBrokenPipe(error)) return
    if (report) report(error, name)
    else throw error
  }
  stream.on('error', listener)
  return () => {
    if (stream.off) stream.off('error', listener)
    else stream.removeListener?.('error', listener)
  }
}
