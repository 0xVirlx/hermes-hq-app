import type { Notification as ElectronNotification, NativeImage } from 'electron'
import type {AlertRouteBook} from './notificationRoutes'
import type {DesktopEvent} from '../src/shared/types'
import { notificationPreview } from '../src/shared/notificationPreview'
import {creditKey, noticeKey, matchesNotice, fingerprint, type Notice, type ClearNotices} from '../src/shared/notifications'

type Entry = {route?:string; notice:Notice; window?:ElectronNotification;timer?:NodeJS.Timeout;imageTimer?:NodeJS.Timeout}
export class DesktopAlerts {
  private active=new Map<string,Entry>()
  private seen=new Map<string,{at:number;stamp:string}>()
  constructor(private show:()=>void,private emit:(event:DesktopEvent)=>void,
    private remote:boolean,private routes:AlertRouteBook|undefined,
    private Notification:typeof ElectronNotification,
    private image?:(notice:Notice)=>Promise<NativeImage|undefined>,private imageWait=250){}
  private close(key:string){
    const item=this.active.get(key)
    if(!item)return
    this.active.delete(key)
    clearTimeout(item.timer)
    clearTimeout(item.imageTimer)
    if(item.route)this.routes?.cancel(item.route)
    item.window?.close()
  }
  clear(target:ClearNotices={}){
    this.routes?.clear(target)
    if (target.category === 'billing' && creditKey(target.eventId)) {
      // After a confirmed clear a second depletion can have the same id.
      for (const key of this.seen.keys()) {
        const [profile, , category, eventId] = JSON.parse(key)
        if (profile === target.profile && category === 'billing' && eventId === target.eventId) this.seen.delete(key)
      }
    }
    for(const [key,entry] of this.active)if(matchesNotice(entry.notice,target)){
      this.close(key)
    }
  }
  dispose(){
    for (const [key,entry] of this.active) {
      if(!entry.route || !entry.window){this.close(key);continue}
      clearTimeout(entry.timer)
      clearTimeout(entry.imageTimer)
      this.active.delete(key)
      for(const name of ['click','action','failed','close'])entry.window.removeAllListeners(name)
      if(!this.routes?.keep(entry.window))entry.window.close()
    }
    this.seen.clear()
  }
  send(notice:Notice){
    const Notification=this.Notification
    if(!Notification.isSupported()){
      if(notice.test)throw Error('This computer does not support desktop notifications.')
      return
    }
    // Groups, reminders and inbox deliveries also reach Notification Center.
    // Protect their text before caching it, leaving routing and approvals alone.
    notice={...notice,title:notificationPreview(notice.title,160),detail:notificationPreview(notice.detail,320)}
    const {profile,sid,task,title,detail,delivery,expires}=notice
    const key=noticeKey(notice),now=Date.now(),stamp=fingerprint(notice)
    if(!title||expires && expires<=now){
      this.routes?.withdraw(notice)
      this.close(key)
      this.seen.delete(key)
      return
    }
    // Never let a replay duplicate a dismissed alert. A changed review is new.
    for(const [id,item] of this.seen)if(now-item.at>=300000)this.seen.delete(id)
    if(!notice.test && !task && this.seen.get(key)?.stamp===stamp)return
    this.close(key)
    if(!notice.test && !task)this.seen.set(key,{at:now,stamp})
    while(this.seen.size>512)this.seen.delete(this.seen.keys().next().value!)
    while(this.active.size>=100)this.close(this.active.keys().next().value!)
    const tracked=this.routes?.remember(notice)
    if(tracked===false)return
    // Reserve the alert before any asynchronous artwork. Clear, replacement,
    // expiry and dispose must also cancel a picture that has not arrived yet.
    const entry:Entry={notice,route:tracked}
    this.active.set(key,entry)
    if(expires)entry.timer=setTimeout(()=>this.close(key),Math.min(2147483647,expires-now))
    const live=()=>this.active.get(key)===entry && (!expires||expires>Date.now())
    const release=()=>{
      if(tracked)this.routes?.cancel(tracked)
      if(this.active.get(key)===entry)this.active.delete(key)
      clearTimeout(entry.timer)
      clearTimeout(entry.imageTimer)
    }
    const failed=()=>{
      release()
      this.seen.delete(key)
      this.emit({kind:'noticeError',detail:'Could not deliver an alert. Check notification permissions in System Settings.'})
    }
    const route=()=>{
      this.show()
      if(!notice.test)this.emit({kind:'navigate',action:task?'task':delivery?'delivery':notice.category==='computer'&&!this.remote?'watch':'chat',profile,sid,task})
    }
    const deliver=(icon?:NativeImage)=>{
      if(!live() || entry.window)return
      clearTimeout(entry.imageTimer)
      const n=new Notification({id:tracked,title,body:detail,...(icon?{icon}:{})})
      entry.window=n
      n.once('close',release)
      n.once('failed',failed)
      // Old notification actions also open the current request for review.
      const review=()=>{
        if(!live())return
        release()
        route()
      }
      n.once('click',review)
      n.once('action',review)
      try{n.show()}catch(error){release();this.seen.delete(key);throw error}
    }
    if(!this.image || !profile || notice.test || task || notice.category==='tasks' || notice.category==='billing'){deliver();return}
    // Artwork is optional. Never retry delivery when an image fails or arrives
    // late: a retry could duplicate a perfectly good plain alert.
    const safeDeliver=(icon?:NativeImage)=>{try{deliver(icon)}catch{failed()}}
    entry.imageTimer=setTimeout(()=>safeDeliver(),this.imageWait)
    try{void this.image(notice).then(safeDeliver,()=>safeDeliver())}
    catch{safeDeliver()}
  }
}
