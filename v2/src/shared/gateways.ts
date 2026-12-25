import { linkedFace, type LinkedBot } from './linkedBots'

export type AccessToken = {client:string; secret:string}
export type NearbyClaw={name:string;host:string;port:number;address?:string}
export type OpenClawLogin = {
  stayInPicker?: boolean
  management?:boolean
  tlsFingerprint?:string
  /** The person accepted an unencrypted connection to this private address. */
  cleartext?: boolean
  address: string
  name: string
  /** Only an explicit reauthentication may reuse an existing device identity. */
  gateway?: string
  method: 'token' | 'password' | 'setup'
  secret: string
  /** For a gateway behind Cloudflare Access. */
  access?: AccessToken
}
export type GatewayLogin = {
  stayInPicker?: boolean
  address:string
  name:string
  method?:'browser'|'password'
  username?:string
  password?:string
  access?:AccessToken
  /** Nous only: true starts in a fresh window with none of the browser's logins, false returns to the browser. */
  separate?: boolean
  /** Save the sign-in, then update this gateway's older Hermes before its window opens. */
  update?: boolean
}
export type SignInUpdateRequest = { gateway: string } & (
  | { action: 'check' | 'release' }
  | { action: 'start'; review: string }
  | { action: 'status'; run?: { pid?: number; actionId?: string } }
  | { action: 'cancel'; actionId: string }
)
export type SignInUpdate = {
  check?: Awaited<ReturnType<typeof import('../../electron/maintenance').checkUpdate>>
  run?: import('../../electron/maintenance').Run
  status?: Awaited<ReturnType<typeof import('../../electron/maintenance').operationStatus>>
  /** null: Hermes is new enough now. */
  older?: { date: string; canUpdate: boolean } | null
}
export type SignInOptions = {
  /** The normalized HTTPS address that Electron checked. */
  address:string
  version?:string
  browser?:string
  password:boolean
  protected:boolean
  outdated:boolean
  olderRelease?: {date:string; canUpdate:boolean}
  openClaw?:boolean
  /** The next Nous sign-in opens in a fresh HQ window. */
  separate?: boolean
}

export type GatewayBot = {profile:string; name:string; unread:number; working:boolean; attention?:string; face?:LinkedBot['face']
  /** Placement facts for the shared Bots list. Never message words. */
  lastActive?:number; created?:number; pinned?:boolean; room?:boolean
  /** Its place in that gateway's own hand-made order. */
  order?:number
  /** The Bot has a photo that its window has not loaded yet. Only the owner's report carries this. */
  photoPending?:boolean}
/** Chat titles under one Bot of another open gateway. */
export type GatewayChildren = {profile:string; shown:import('./chatPlacement').SidebarChat[]; more:number; partial:boolean}
export type GatewayPresence = {state:'online'|'offline'|'connecting'|'closed'; bots:GatewayBot[]
  /** Kept apart so counts, search and links never treat a hidden Bot as listed. */
  hidden?:GatewayBot[]
  /** Offline because its saved sign-in no longer works. */
  signedOut?:boolean}
export type GatewaySection = GatewayPresence & {id:string; name:string; engine?: 'openclaw'; background?: boolean; sleeping?: boolean}
export type BrowseSection = Omit<GatewaySection, 'bots' | 'hidden'> & {row:string; bots:(GatewayBot & {row:string})[]}
export type BrowseRequest = {view:string; action:'start'|'refresh'|'stop'|'open'; row?:string}
export type BrowseResult = {sections?:BrowseSection[]; local?:{profile:string; sid?:string}}
// Read markers are scoped to their own account in the main process. Never
// include them in a GatewaySection returned to another account's window.
export type GatewayMarker = {profile: string; through: number; mutedUntil: number; unread: boolean}
export type GatewaySnapshot = GatewayPresence & {
  markers: GatewayMarker[]
  alerts?: Pick<import('./notifications').NotificationPrefs, 'notifications' | 'disabledAlerts'> & { showBody?: boolean; outside?: boolean; projectNotify?: {profile:string; session:string}[] }
}

const reauthPattern =
  /sign[ -]?in(?: to [\w ]+)? again|did not accept this sign-in|refused this sign-in|session expired|token expired|unauthoriz|not authorized|invalid credentials|access refused|401\b/i

export function needsReauth(error?: string): boolean {
  return !!error && reauthPattern.test(error)
}

export function safePresence(value:GatewayPresence, drawings=false):GatewayPresence {
  const state=value.state
  if(!['online','offline','connecting','closed'].includes(state) || !Array.isArray(value.bots)) throw Error('Invalid gateway summary.')
  if(state !== 'online') return {state,bots:[],...(state==='offline' && value.signedOut===true ? {signedOut:true} : {})}
  // Photos are small copies. Past this total the rest keep their drawn faces.
  let room=4_000_000
  const fits=(face:NonNullable<GatewayBot['face']>)=>{
    const {image,...drawn}=face
    return !image || (room-=image.length)>=0 ? face : drawn
  }
  const when=(at?:number)=>typeof at==='number' && Number.isFinite(at) && at>0 ? Math.floor(at) : undefined
  const rows=(list:GatewayBot[])=>list.slice(0,500).map(({profile,name,unread,working,attention,face,lastActive,created,pinned,room:group,order})=>{
    if(typeof profile!=='string'||!profile||profile.length>512||typeof name!=='string')throw Error('Invalid Bot summary.')
    return {profile,name:name.slice(0,160),unread:Math.max(0,Math.min(10000,Math.floor(Number(unread)||0))),working:!!working,
      ...(drawings && face ? {face:fits(linkedFace(face,profile))} : {}),
      ...(typeof attention==='string' && attention.length && attention.length<=512?{attention}:{}),
      ...(when(lastActive)?{lastActive:when(lastActive)}:{}),...(when(created)?{created:when(created)}:{}),
      ...(pinned===true?{pinned}:{}),...(group===true?{room:true}:{}),
      ...(Number.isSafeInteger(order) && order!>=0?{order}:{})}
  })
  // Listed Bots come first when the photos run out of room.
  const bots=rows(value.bots)
  const hidden=Array.isArray(value.hidden)?rows(value.hidden):[]
  return {state,bots,...(hidden.length?{hidden}:{})}
}

