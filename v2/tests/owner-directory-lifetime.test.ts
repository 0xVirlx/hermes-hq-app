import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { test } from 'node:test'
import { DirectoryReader } from '../electron/gatewayDirectory'
import { GatewaySourceBroker } from '../electron/gatewaySourceBroker'
import type { GatewayClient } from '../vendor/hermes/node/gateway-client'

test('closed owner session-change hints coalesce and cannot refresh after the reader retires',async t=>{
  t.mock.timers.enable({apis:['setTimeout']})
  class Client extends EventEmitter {
    start(){} drain(){} kill(){}
    async request(){return {profiles:[{name:'jasper'}]}}
  }
  const client=new Client()
  let changed=0
  const reader=new DirectoryReader(()=>client as unknown as GatewayClient,undefined,undefined,
    {offline(){},reconnected(){},changed(){changed++}})
  await reader.read(true)
  client.emit('event',{type:'sessions.changed'});client.emit('event',{type:'sessions.changed'})
  t.mock.timers.tick(150)
  assert.equal(changed,1)
  reader.close();client.emit('event',{type:'sessions.changed'});t.mock.timers.tick(150)
  assert.equal(changed,1)
})
test('a retained linked owner refreshes its changed incarnation without a Browse window',async()=>{
  let reads=0
  let source={id:'B',name:'Gateway B',generation:'1',permissions:'read',
    read:async()=>{reads++;return {state:'online' as const,bots:[{profile:'jasper',name:'Jasper',unread:reads,working:false}]}},close(){}}
  const broker=new GatewaySourceBroker(()=>[source])
  const release=broker.retain('B')
  await broker.read('B')
  source={...source,generation:'2'};broker.changed('B')
  await new Promise<void>(r=>setImmediate(r))
  assert.equal(reads,2);assert.equal(broker.sections()[0].bots[0].unread,2)
  release();assert.deepEqual(broker.sections()[0].bots,[])
})
