import { app, BrowserWindow, dialog, systemPreferences } from 'electron'
import { execFile } from 'node:child_process'
import { join } from 'node:path'

function canAuthenticate(){
  // macOS exposes Touch ID. Tests and other supported biometrics can mock the
  // pair; Linux production has no Electron Touch ID bridge and uses the
  // explicit native confirmation below.
  try{return typeof systemPreferences.canPromptTouchID === 'function' && systemPreferences.canPromptTouchID()}
  catch{return false}
}

const linuxApproval: Record<keyof typeof reasons, [string, string, string]> = {
  terminal: ['Allow Terminal on this computer?', 'Anyone who can open Terminal can run commands, read files and make changes as the user running Hermes. This permission only applies to this computer.', 'Allow Terminal'],
  reveal: ['Reveal a saved value?', 'Show the saved value in HQ Bot after you confirm.', 'Reveal'],
  deviceAccess: ['Allow Device Access?', 'Bots on this gateway can use the selected services after you confirm.', 'Allow Device Access'],
  vault: ['Allow access to the saved passwords?', 'HQ Bot can read and update the vault after you confirm.', 'Allow Vault Access'],
  phone: ['Approve the phone service change?', 'The change applies to the selected phone service after you confirm.', 'Approve'],
  management: ['Allow OpenClaw management access?', 'OpenClaw can manage this connection after you confirm.', 'Allow'],
  gatewayEdit: ['Approve this OpenClaw change?', 'The selected change applies to the gateway after you confirm.', 'Approve'],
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
export async function approveDevice(scope: keyof typeof reasons) {
  const unavailable = 'Unlock isn’t available. Check device sign-in in System Settings.'
  const refused = scope === 'terminal' ? 'Terminal stayed locked.' : 'Device approval cancelled.'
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
  if (canAuthenticate()) {
    try {
      await systemPreferences.promptTouchID(reasons[scope])
    } catch {
      throw Error(refused)
    }
    return
  }
  if (process.platform === 'linux') {
    const win = BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows().find(win => !win.isDestroyed() && win.isVisible())
    if (!win || win.isDestroyed()) throw Error('Return to HQ Bot and try again.')
    const [message, detail, button] = linuxApproval[scope]
    const approved = dialog.showMessageBoxSync(win, {
      type: 'warning', message, detail, buttons: ['Cancel', button], cancelId: 0, defaultId: 0, noLink: true,
    }) === 1
    if (!approved) throw Error(refused)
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
        buttons: ['Hide'],
        noLink: true,
        signal,
        cancelId: 0,
      })
    },
  }
}
