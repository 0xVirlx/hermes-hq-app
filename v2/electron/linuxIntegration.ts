import { execFileSync } from 'node:child_process'
import { existsSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

// Electron's WM_CLASS on X11 and app_id on Wayland. It matches package.json
// desktopName and the installed desktop entry StartupWMClass.
export const LINUX_DESKTOP_NAME = 'com.hqbot.linux'
// Installed desktop filename and the xdg-mime / mimeapps handler identifier.
// Electron 44 accepts this name for setDesktopName and setAsDefaultProtocolClient
// while still exposing com.hqbot.linux as WM_CLASS/app_id.
export const LINUX_DESKTOP_FILE = `${LINUX_DESKTOP_NAME}.desktop`

// Bring only the requested window forward. Electron's app.focus() activates
// the first visible window on Linux, which can belong to another gateway.
export function focusLinuxWindow(window: { moveTop(): void; focus(): void }): void {
  window.moveTop()
  window.focus()
}

// Linux desktop launches pass the clicked URL as argv (first instance or
// second-instance). Only a single hermes:// argument is considered; the
// caller validates it with the same strict link parser as macOS and Windows.
export function linkArgumentFromArgs(args: readonly string[]): string | undefined {
  const links = args.filter((arg) => /^hermes:/i.test(arg))
  return links.length === 1 ? links[0] : undefined
}

export type ProtocolHandlerQuery = { known: boolean; handler?: string }

export function queryProtocolHandler(
  protocol: string,
  env: NodeJS.ProcessEnv = process.env,
): ProtocolHandlerQuery {
  try {
    const output = execFileSync('xdg-mime', ['query', 'default', `x-scheme-handler/${protocol}`], {
      encoding: 'utf8',
      env,
      timeout: 3000,
      stdio: ['ignore', 'pipe', 'ignore'],
    }).trim()
    return { known: true, handler: output || undefined }
  } catch {
    return { known: false }
  }
}

export function linuxDesktopFileExists(
  desktopName: string,
  env: NodeJS.ProcessEnv = process.env,
): boolean {
  const home = env.HOME || homedir()
  const dataHome = env.XDG_DATA_HOME || join(home, '.local', 'share')
  const dirs = [dataHome, ...(env.XDG_DATA_DIRS || '/usr/local/share:/usr/share').split(':')]
  return dirs.some((dir) => dir && existsSync(join(dir, 'applications', desktopName)))
}

// Claim x-scheme-handler/hermes only when no explicit default is set and our
// installed desktop entry advertises the scheme. An app that only advertises
// the scheme in its desktop entry does not count as a default, so installing HQ
// makes HQ the handler; an explicit default (for example the upstream Hermes
// agent) wins and is left untouched. The MimeType line still offers HQ Bot in
// the desktop's "Open with" chooser.
export function registerLinuxProtocolClient(options: {
  protocol?: string
  desktopName?: string
  env?: NodeJS.ProcessEnv
  query?: (protocol: string, env: NodeJS.ProcessEnv) => ProtocolHandlerQuery
  desktopExists?: (desktopName: string, env: NodeJS.ProcessEnv) => boolean
  register: () => boolean
}): boolean {
  const protocol = options.protocol ?? 'hermes'
  const desktopName = options.desktopName ?? LINUX_DESKTOP_FILE
  const env = options.env ?? process.env
  const current = (options.query ?? queryProtocolHandler)(protocol, env)
  if (!current.known || current.handler) return false
  if (!(options.desktopExists ?? linuxDesktopFileExists)(desktopName, env)) return false
  try {
    return options.register()
  } catch {
    return false
  }
}
