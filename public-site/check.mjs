import {server} from './server.mjs'
import assert from 'node:assert/strict'
import {once} from 'node:events'
server.listen(0,'127.0.0.1')
await once(server,'listening')
const root='http://127.0.0.1:'+server.address().port
const send=(action,extra={})=>fetch(root+'/pair',{method:'POST',headers:{Origin:'http://localhost:8787','Content-Type':'application/json'},body:JSON.stringify({id:'a'.repeat(40),action,...extra})})
try{
 for(const p of ['/','/preview','/phone/'+'a'.repeat(40)])assert.equal((await fetch(root+p)).status,200)
 for(const p of ['/api/version','/tv.apk','/login','/settings'])assert.equal((await fetch(root+p)).status,404)
 assert.equal((await send('start')).status,200)
 assert.equal((await send('send',{profile:'Test',source:'invalid'})).status,400)
 const data={profile:'Test',source:'Demo'}
 assert.equal((await send('send',data)).status,200)
 assert.equal((await send('send',data)).status,410)
 assert.deepEqual(await (await send('poll')).json(),data)
 assert.equal((await send('poll')).status,410)
 console.log('Website routes, household isolation and single-use demo transfer passed')
}finally{server.close()}
