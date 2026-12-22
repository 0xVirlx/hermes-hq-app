import { createRoot } from 'react-dom/client'
import { flushSync } from 'react-dom'
import { Face } from './components/Face'
import type { Bot } from './shared/types'
import type { Notice } from './shared/notifications'
import { get, sessionDirectoryScope } from './store'
import { notificationBot, notificationFaceSize as size } from './shared/notificationFace'

declare global {
  interface Window { hqNotificationFace?: (notice: Pick<Notice, 'profile' | 'category' | 'sender' | 'test'>) => Promise<string | undefined> }
}
export function installNotificationFaces() {
  window.hqNotificationFace = async notice => {
    const bot = notificationBot(get().bots, notice)
    if (!bot) return
    // An advertised portrait still being read is not “no photo”. Keep the
    // alert plain rather than briefly substituting a drawing for that person.
    if (!bot.image && (bot.hasAvatar || bot.photo) && !bot.avatarChecked) return
    const scope = sessionDirectoryScope(bot.id)
    const png = await renderNotificationFace(bot)
    if (sessionDirectoryScope(bot.id) !== scope) return
    return png
  }
}

let active = 0
// Run only in the owning gateway window. Reuse the app's Face, including its
// theme, default-main-Bot dot, saved design and photo precedence. No face cache.
export async function renderNotificationFace(bot: Bot): Promise<string | undefined> {
  if (active >= 2) return
  active++
  const host = document.createElement('div')
  host.setAttribute('aria-hidden', 'true')
  host.dataset.notificationFace = ''
  host.style.cssText = 'position:fixed;left:-10000px;top:0;width:128px;height:128px;pointer-events:none;contain:strict'
  document.body.append(host)
  const root = createRoot(host)
  let image: HTMLImageElement | undefined
  let timer: ReturnType<typeof setTimeout> | undefined
  let objectURL: string | undefined
  try {
    let source = bot.image
    // Profile photos are already read through this window's authenticated
    // gateway. Never turn arbitrary network/file URLs into notification reads.
    if (source && (!/^data:image\/(png|jpeg|webp|gif);base64,/.test(source) || source.length > 3 * 1024 * 1024)) return
    if (!source) {
      flushSync(() => root.render(<Face bot={bot} size={size} still />))
      const svg = host.querySelector('svg')
      if (!svg) return
      const clone = svg.cloneNode(true) as SVGSVGElement
      const originals = [svg, ...svg.querySelectorAll('*')]
      const copies = [clone, ...clone.querySelectorAll('*')]
      // Resolve inherited app colors before the SVG leaves the document.
      const properties = ['fill','fill-opacity','stroke','stroke-width','stroke-opacity','stroke-linecap','stroke-linejoin',
        'stop-color','stop-opacity','color','color-scheme','opacity','transform','transform-origin','transform-box','filter','clip-path',
        'display','visibility','font-family','font-size','font-weight','letter-spacing','text-anchor','dominant-baseline']
      originals.forEach((element, index) => {
        const style = getComputedStyle(element)
        const target = copies[index] as SVGElement
        for (const property of properties) {
          const value = style.getPropertyValue(property).replace(/url\(["']?[^)"']*#([^\s)"']+)["']?\)/g, 'url(#$1)')
          if (value) target.style.setProperty(property, value)
        }
        target.style.animation = 'none'
      })
      clone.setAttribute('xmlns', 'http://www.w3.org/2000/svg')
      objectURL = URL.createObjectURL(new Blob([new XMLSerializer().serializeToString(clone)], {type:'image/svg+xml'}))
      source = objectURL
    }
    image = new Image()
    image.src = source
    const decoded = await Promise.race([
      image.decode().then(() => true, () => false),
      new Promise<false>(resolve => { timer = setTimeout(() => resolve(false), 180) }),
    ])
    if (!decoded || !image.naturalWidth || !image.naturalHeight) return
    const canvas = document.createElement('canvas')
    canvas.width = canvas.height = size
    const context = canvas.getContext('2d')
    if (!context) return
    const side = Math.min(image.naturalWidth,image.naturalHeight)
    context.drawImage(image,(image.naturalWidth-side)/2,(image.naturalHeight-side)/2,side,side,0,0,size,size)
    return canvas.toDataURL('image/png')
  } catch { return }
  finally {
    clearTimeout(timer)
    if (image) image.src = ''
    if (objectURL) URL.revokeObjectURL(objectURL)
    root.unmount()
    host.remove()
    active--
  }
}
