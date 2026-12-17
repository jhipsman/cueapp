import {server} from './server.mjs'
import assert from 'node:assert/strict'
import {once} from 'node:events'

server.listen(0,'127.0.0.1')
await once(server,'listening')
const root='http://127.0.0.1:'+server.address().port
const origin=new URL(process.env.PUBLIC_ORIGIN||'http://localhost:'+(process.env.PORT||8787)).origin
const id='a'.repeat(40)
const send=(action,extra={},headers={})=>fetch(root+'/pair',{
  method:'POST',headers:{Origin:origin,'Content-Type':'application/json',...headers},
  body:JSON.stringify({id,action,...extra})
})
const status=async(response,expected)=>assert.equal((await response).status,expected)
try{
  for(const path of ['/','/preview','/phone']){
    const response=await fetch(root+path)
    assert.equal(response.status,200)
    assert.equal(response.headers.get('cache-control'),'no-store')
    assert.equal(response.headers.get('referrer-policy'),'no-referrer')
    assert.equal(response.headers.get('set-cookie'),null)
    assert.match(response.headers.get('content-security-policy'),/connect-src 'self'/)
  }
  for(const path of ['/api/version','/tv.apk','/home.apk','/login','/settings','/pair','/phone/'+id])
    await status(fetch(root+path),404)
  await status(send('start',{},{Origin:'https://different.example'}),403)
  await status(send('start',{}, {'Content-Type':'text/plain'}),403)
  await status(send('start',{id:'short'}),400)
  await status(send('start',{profile:'unexpected'}),400)
  await status(send('start',{extra:'x'.repeat(1024)}),413)
  await status(send('start'),200)
  await status(send('start'),409)
  await status(send('check'),200)
  assert.deepEqual(await (await send('poll')).json(),{ok:true})
  const data={profile:'Test',source:'Demo'}
  for(const invalid of [{profile:' '},{source:'invalid'},{profile:'a'.repeat(25)},
    {source:'M3U',url:'https://provider.example'},{source:'Xtream',user:'demo',pass:'sample'}])
    await status(send('send',{...data,...invalid}),400)
  await status(send('send',data),200)
  await status(send('check'),410)
  await status(send('send',data),410)
  assert.deepEqual(await (await send('poll')).json(),data)
  await status(send('poll'),410)

  for(const source of ['M3U','Xtream']){
    const key={id:source==='M3U'?'b'.repeat(40):'c'.repeat(40)}
    await status(send('start',key),200)
    await status(send('send',{...key,...data,source}),200)
    await status(send('cancel',key),200)
    await status(send('check',key),410)
    await status(send('poll',key),410)
  }
  console.log('Website isolation, demo-only payloads, cancellation and single-use transfer passed')
}finally{server.close()}
