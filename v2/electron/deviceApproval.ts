import { say } from './dialogText'
import { app, BrowserWindow, dialog, systemPreferences } from 'electron'
import { execFile } from 'node:child_process'
import { join } from 'node:path'
import { approveWithHello } from './windowsApproval'
import { approveWithPolkit, LinuxApprovalError, polkitScope, type PolkitRun } from './linuxApproval'

function canAuthenticate(){
  try{return systemPreferences.canPromptTouchID()}
  catch{return false}
}

const reasons = {
  terminal: 'unlock Terminal',
  reveal: 'reveal a saved value',
  deviceAccess: 'allow Bots on this gateway to use the selected Mac services',
  vault: 'change access to saved passwords',
  phone: 'approve a phone service change',
  management:'approve OpenClaw management access',
  gatewayEdit:'approve a sensitive OpenClaw change',
}

const linuxApproval: Partial<Record<keyof typeof reasons, [string, string, string]>> = {
  terminal: ['Allow Terminal on this computer?', 'Anyone who can open Terminal can run commands, read files and make changes as the user running Hermes. This permission only applies to this computer.', 'Allow Terminal'],
  deviceAccess: ['Allow Device Access?', 'Bots on this gateway can use the selected services after you confirm.', 'Allow Device Access'],
  phone: ['Approve the phone service change?', 'The change applies to the selected phone service after you confirm.', 'Approve'],
  management: ['Allow OpenClaw management access?', 'OpenClaw can manage this connection after you confirm.', 'Allow'],
  gatewayEdit: ['Approve this OpenClaw change?', 'The selected change applies to the gateway after you confirm.', 'Approve'],
}
export async function approveDevice(scope: keyof typeof reasons, polkitRun?: PolkitRun) {
  const unavailable = 'Unlock isn’t available. Check device sign-in in System Settings.'
  const refused = scope === 'terminal' ? 'Terminal stayed locked.' : 'Device approval cancelled.'
  if (app.isPackaged && process.platform === 'win32') {
    const win = BrowserWindow.getFocusedWindow()
    if (!win) throw Error('Return to this window and try again.')
    return approveWithHello(scope, win.getNativeWindowHandle(), refused, process.resourcesPath)
  }
  if (app.isPackaged && process.platform === 'darwin') {
    return new Promise<void>((resolve, reject) => {
      execFile(
        join(process.resourcesPath, 'HQTerminalUnlock'),
        scope === 'terminal' ? [] : [scope],
        { timeout: 90_000 },
        (err) => {
          if (!err) return resolve()
          reject(Error(err.code === 1 ? refused : unavailable))
        },
      )
    })
  }
  if (process.platform === 'linux') {
    // Reveal and vault need a real system unlock. A click in a dialog is not enough.
    if (polkitScope(scope)) {
      try {
        await approveWithPolkit(scope, polkitRun)
      } catch (error) {
        if (error instanceof LinuxApprovalError && error.outcome === 'cancelled') throw Error(refused)
        throw Error(unavailable)
      }
      return
    }
    const win = BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows().find(win => !win.isDestroyed() && win.isVisible())
    if (!win || win.isDestroyed()) throw Error('Return to HQ Bot and try again.')
    const prompt = linuxApproval[scope]
    if (!prompt) throw Error(unavailable)
    const [message, detail, button] = prompt
    const approved = dialog.showMessageBoxSync(win, {
      type: 'warning', message, detail, buttons: ['Cancel', button], cancelId: 0, defaultId: 0, noLink: true,
    }) === 1
    if (!approved) throw Error(refused)
    return
  }
  if (canAuthenticate()) {
    try {
      await systemPreferences.promptTouchID(reasons[scope])
    } catch {
      throw Error(refused)
    }
    return
  }
  throw Error(unavailable)
}

// The privileged app renderer only receives completion. The value is shown
// in a native sheet, never in a renderer DOM, preload event or clipboard.
export function deviceSheet(owns: (win: BrowserWindow) => boolean) {
  const win = BrowserWindow.getFocusedWindow()
  const focused = () => !!win && !win.isDestroyed() && win.isFocused() && win.isVisible() && owns(win)
  if (!win || !focused()) throw Error('Return to this Bot before continuing.')
  return {
    focused,
    async approve() {
      await approveDevice('reveal')
      for (let i = 0; i < 15 && !focused(); i++) await new Promise((resolve) => setTimeout(resolve, 40))
    },
    hideOnBlur(hide: () => void) {
      win.once('blur', hide)
      win.once('closed', hide)
      return () => {
        win.off('blur', hide)
        win.off('closed', hide)
      }
    },
    async display(label: string, value: string, signal: AbortSignal) {
      if (signal.aborted || !focused()) return
      await dialog.showMessageBox(win, {
        type: 'none',
        message: label,
        detail: value,
        buttons: [say('Hide')],
        noLink: true,
        signal,
        cancelId: 0,
      })
    },
  }
}
