import {test,expect,jasper,otherChats} from './support/fixture'
// A chat compacted in place, as a real gateway reports it: the list says
// 'local' and 92 messages, the snapshot says 'gui' and counts 62 archived rows.
for(const archived of [62,0])test('Sessions changes a chat whose snapshot differs from its list row'+(archived?' by archived rows':' by source')+', and Try again uses the fresh row',async({hq:{page,server}})=>{
 server.threads.set('jasper-long',[{role:'assistant',text:'A fictional long review.',row_id:1}]);server.titles.set('jasper-long','Long review')
 server.pinnedSessions.add('jasper-long')
 let count=92
 const answer=server.answer.bind(server)
 server.answer=(profile,method,params)=>{
  const result=answer(profile,method,params)
  if(method==='session.list')return {...result as object,sessions:(result as {sessions:{id:string}[]}).sessions.map(row=>row.id==='jasper-long'?{...row,source:'local',message_count:count}:row)}
  if(method==='session.resume'&&params.session_id==='jasper-long'){
   const snap=result as {info:object}
   const messages=Array.from({length:count+archived},(_,i)=>({role:'assistant',text:'Fictional row.',row_id:i+1,archived:i<archived}))
   return {...snap,info:{...snap.info,source:'gui'},message_count:count+archived,messages:archived?messages:[]}
  }
  return result
 }
 await jasper(page)
 await page.locator('.chat-tabs-all').click()
 const panel=otherChats(page),actions=panel.locator('.session-pair').filter({hasText:'Long review'}).getByRole('button',{name:'Session actions'})
 await actions.click()
 await page.getByRole('menuitem',{name:'Unpin chat',exact:true}).click()
 await expect.poll(()=>server.pinnedSessions.has('jasper-long')).toBe(false)
 await expect(panel.getByRole('alert')).toHaveCount(0)
 // A real change since the list was read still stops an archive. Try again reads the new row.
 await expect(actions).toBeEnabled()
 count=95
 await actions.click()
 await page.getByRole('menuitem',{name:/^Archive/}).click()
 await expect(panel.getByRole('alert')).toContainText('The conversation changed')
 expect(server.archivedSessions.has('jasper-long')).toBe(false)
 await panel.getByRole('alert').getByRole('button',{name:'Try again'}).click()
 await expect.poll(()=>server.archivedSessions.has('jasper-long')).toBe(true)
})
