import { readFile, writeFile } from 'node:fs/promises'
import { createRequire } from 'node:module'
import { expect, Fixture, jasper, test } from './support/fixture'
import { base, installStudio } from './support/studio'
import { HEAD_KEY, defaultHead, storedHead } from '../src/hq/heads/head'
const {PNG}=createRequire(import.meta.url)('pngjs')
test.use({withWorkspace:true})
const photo=(r:number,g:number,b:number)=>{
  const image=new PNG({width:128,height:128})
  for(let i=0;i<image.data.length;i+=4){image.data[i]=r;image.data[i+1]=g;image.data[i+2]=b;image.data[i+3]=255}
  return 'data:image/png;base64,'+PNG.sync.write(image).toString('base64')
}
const pixels=(url:string)=>PNG.sync.read(Buffer.from(url.slice(22),'base64'))

test('owning renderer rasterizes real photos and saved drawn faces, then removes all temporary roots',async({hq:{app,page,server,resize}},info)=>{
  await jasper(page)
  const quiet=await app.evaluate(({BrowserWindow})=>({version:process.versions.electron,loaded:!!process.env.Q_ELECTRON_QUIET_LOADED,
    windows:BrowserWindow.getAllWindows().map(w=>({opacity:w.getOpacity(),focusable:w.isFocusable(),focused:w.isFocused()}))}))
  const expectedElectron=JSON.parse(await readFile(new URL('../package.json',import.meta.url),'utf8')).devDependencies.electron
  expect(quiet.version).toBe(expectedElectron)
  if(quiet.loaded)expect(quiet.windows).toEqual([{opacity:0,focusable:false,focused:false}])
  console.log('notification-face fixture quiet state',JSON.stringify(quiet))
  const row=server.profiles.find(b=>b.name==='jasper')!
  row.has_avatar=true
  row.ui_meta['hermes-bots'].imageKind='photo'
  server.avatars.set('jasper',photo(12,180,90))
  await page.reload()
  await expect(page.locator('.chat-title img.face')).toBeVisible()
  const picture=await page.evaluate(()=>window.hqNotificationFace!({profile:'jasper',category:'replies'}))
  expect(picture).toBeTruthy()
  const decoded=pixels(picture!)
  expect([decoded.width,decoded.height,...decoded.data.subarray(0,4)]).toEqual([128,128,12,180,90,255])
  await expect(page.locator('[data-notification-face]')).toHaveCount(0)
  row.has_avatar=false
  server.avatars.delete('jasper')
  delete row.ui_meta['hermes-bots'].imageKind
  row.ui_meta[HEAD_KEY]=storedHead({...defaultHead('jasper'),color:'ink'})
  row.ui_meta_revisions[HEAD_KEY]=2
  await page.reload()
  await expect(page.locator('.chat-title svg.face')).toBeVisible()
  await resize(520,500)
  const faces:string[]=[]
  for(const colorScheme of ['light','dark'] as const){
    await page.emulateMedia({colorScheme,reducedMotion:'reduce'})
    await expect(page.locator('html')).toHaveAttribute('data-theme',colorScheme)
    const face=await page.evaluate(()=>window.hqNotificationFace!({profile:'jasper',category:'approvals'}))
    expect(face).toBeTruthy()
    const decoded=pixels(face!)
    expect([...decoded.data].filter((_:number,i:number)=>i%4===3 && decoded.data[i]>0).length).toBeGreaterThan(500)
    const body=decoded.data[(90*128+64)*4]
    if(colorScheme==='light')expect(body).toBeLessThan(128)
    else expect(body).toBeGreaterThan(128)
    faces.push(face!)
    await writeFile(info.outputPath('fictional-drawn-face-'+colorScheme+'.png'),Buffer.from(face!.slice(22),'base64'))
    await expect(page.locator('[data-notification-face]')).toHaveCount(0)
  }
  expect(faces[0]).not.toBe(faces[1])
})

test('same-named Bots on two gateways produce only their own window photos through the alert bridge',async({hq:{app,page,server}})=>{
  test.skip(process.platform!=='darwin','Mac notification attachments')
  await app.evaluate(({Notification})=>{
    Notification.isSupported=()=>true
    Notification.prototype.show=function(){}
    Notification.prototype.close=function(){this.emit('close')}
  })
  const studio=new Fixture()
  try{
    await jasper(page)
    for(const [fixture,image] of [[server,photo(220,20,30)],[studio,photo(20,40,220)]] as const){
      const row=fixture.profiles.find(b=>b.name==='jasper')!
      row.has_avatar=true
      row.ui_meta['hermes-bots'].imageKind='photo'
      fixture.avatars.set('jasper',image)
    }
    await page.reload()
    await expect(page.locator('.chat-title img.face')).toBeVisible()
    await installStudio(app,studio)
    await app.evaluate(()=>{(globalThis as any).studioAttempts=1})
    await page.evaluate(address=>window.hq.call('gatewayAdd',{address,name:'Studio'}),base)
    await expect.poll(()=>app.windows().length).toBe(2)
    const remote=app.windows().find(w=>w!==page)!
    await jasper(remote)
    await expect(remote.locator('.chat-title img.face')).toBeVisible()
    const local=await page.evaluate(()=>window.hqNotificationFace!({profile:'jasper',category:'replies'}))
    const other=await remote.evaluate(()=>window.hqNotificationFace!({profile:'jasper',category:'replies'}))
    expect([...pixels(local!).data.subarray(0,4)]).toEqual([220,20,30,255])
    expect([...pixels(other!).data.subarray(0,4)]).toEqual([20,40,220,255])
    const captures=await app.evaluateHandle(({nativeImage})=>{
      const images:string[]=[]
      const decode=nativeImage.createFromBuffer.bind(nativeImage)
      nativeImage.createFromBuffer=(buffer,...args)=>{images.push(buffer.toString('base64'));return decode(buffer,...args)}
      return images
    })
    await page.evaluate(()=>window.hq.call('notify',{profile:'jasper',category:'replies',eventId:'fictional-local',title:'Jasper',detail:'New reply'}))
    await expect.poll(()=>captures.evaluate(images=>images.length)).toBe(1)
    await remote.evaluate(()=>window.hq.call('notify',{profile:'jasper',category:'replies',eventId:'fictional-remote',title:'Jasper',detail:'New reply'}))
    await expect.poll(()=>captures.evaluate(images=>images.length)).toBe(2)
    const images=await captures.jsonValue()
    expect([...pixels('data:image/png;base64,'+images[0]).data.subarray(0,4)]).toEqual([220,20,30,255])
    expect([...pixels('data:image/png;base64,'+images[1]).data.subarray(0,4)]).toEqual([20,40,220,255])
    await page.evaluate(()=>window.hq.call('clearNotices',{}))
    await remote.evaluate(()=>window.hq.call('clearNotices',{}))
    await captures.dispose()
  }finally{
    for(const socket of studio.gateway.clients)socket.terminate()
    studio.gateway.close()
  }
})

test('a group message attaches its exact sender photo while the preview stays hidden',async({hq:{app,page,server}})=>{
  await jasper(page)
  const row=server.profiles.find(b=>b.name==='jasper')!
  row.has_avatar=true
  row.ui_meta['hermes-bots'].imageKind='photo'
  server.avatars.set('jasper',photo(160,70,200))
  await page.reload()
  await expect(page.locator('.chat-title img.face')).toBeVisible()
  const capture=await app.evaluateHandle(({Notification,nativeImage})=>{
    const state={images:[] as string[],bodies:[] as string[]}
    Notification.isSupported=()=>true
    Notification.prototype.show=function(){state.bodies.push(this.body)}
    Notification.prototype.close=function(){this.emit('close')}
    const decode=nativeImage.createFromBuffer.bind(nativeImage)
    nativeImage.createFromBuffer=(buffer,...args)=>{state.images.push(buffer.toString('base64'));return decode(buffer,...args)}
    return state
  })
  const room_id='fictional-book-club'
  const room={room_id,name:'Book club',revision:1,latest_seq:0,updated_at:Date.now()/1000-40,
    members:[{profile:'jasper',member_id:'seat-one',display_name:'Jasper'},{profile:'scout',member_id:'seat-two',display_name:'Scout'}]}
  server.rooms.push(room)
  server.roomLogs.set(room_id,[])
  server.roomDrivers.set(room_id,{routing_modes:['everyone'],pending_actions:[],working:false,blocked:false})
  const refresh=()=>server.send('default','','groups.changed',{room_ids:[room_id]})
  refresh()
  await expect(page.getByTitle('Book club',{exact:true})).toBeVisible()
  server.roomLogs.get(room_id)!.push({kind:'message.member',seq:++room.latest_seq,event_id:'fictional-group-message',
    actor:{kind:'member',id:'seat-one',profile:'jasper'},payload:{text:'A fictional agenda is ready.'},created_at:Date.now()/1000})
  refresh()
  await expect.poll(()=>capture.evaluate(state=>state.bodies)).toEqual(['New group message'])
  const state=await capture.jsonValue()
  expect(state.images).toHaveLength(1)
  expect([...pixels('data:image/png;base64,'+state.images[0]).data.subarray(0,4)]).toEqual([160,70,200,255])
  await page.evaluate(()=>window.hq.call('clearNotices',{}))
  await capture.dispose()
})

test('corrupt and stalled photo decodes leave no image, roots or object URLs behind',async({hq:{page,server}})=>{
  await jasper(page)
  const row=server.profiles.find(b=>b.name==='jasper')!
  row.has_avatar=true
  row.ui_meta['hermes-bots'].imageKind='photo'
  server.avatars.set('jasper','data:image/png;base64,AAAA')
  await page.reload()
  await expect(page.locator('.chat-title img.face')).toHaveCount(1)
  expect(await page.evaluate(()=>window.hqNotificationFace!({profile:'jasper',category:'replies'}))).toBeUndefined()
  await expect(page.locator('[data-notification-face]')).toHaveCount(0)
  const elapsed=await page.evaluate(async()=>{
    const decode=HTMLImageElement.prototype.decode
    HTMLImageElement.prototype.decode=()=>new Promise(()=>{})
    const start=performance.now()
    try{
      const result=await window.hqNotificationFace!({profile:'jasper',category:'replies'})
      return {elapsed:performance.now()-start,empty:result===undefined,roots:document.querySelectorAll('[data-notification-face]').length}
    }finally{HTMLImageElement.prototype.decode=decode}
  })
  expect(elapsed.empty).toBe(true)
  expect(elapsed.roots).toBe(0)
  expect(elapsed.elapsed).toBeLessThan(1500)
})
