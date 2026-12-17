// Single process, no persistent data, no household routes or provider logins.
import {createServer} from 'node:http'
import {readFileSync} from 'node:fs'
const read=file=>readFileSync(new URL(file, import.meta.url))
const home=read('index.html'),demo=read('preview.html')
const sessions=new Map()
const port=Number(process.env.PORT||8787)
const origin=new URL(process.env.PUBLIC_ORIGIN||'http://localhost:'+port).origin
const clock=()=>Date.now()
setInterval(()=>{for(const [id,s] of sessions)if(s.until<=clock())sessions.delete(id)},30000).unref()
export const server=createServer(async (req,res)=>{
  res.setHeader('Cache-Control','no-store')
  res.setHeader('Referrer-Policy','no-referrer')
  res.setHeader('X-Content-Type-Options','nosniff')
  res.setHeader('X-Frame-Options','DENY')
  res.setHeader('Content-Security-Policy', "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; media-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
  function reply(status=200,value={ok:true}){
    res.writeHead(status,{'Content-Type':'application/json'})
    res.end(JSON.stringify(value))
  }
  const path=req.url.split('?')[0]
  if(req.method==='GET'){
    const page=path==='/'?home:path==='/preview'||path==='/phone'?demo:null
    if(!page)return reply(404,{})
    res.writeHead(200,{'Content-Type':'text/html;charset=utf-8'})
    return res.end(page)
  }
  if(path!=='/pair'||req.method!=='POST'||req.headers.origin!==origin||
      req.headers['content-type']!=='application/json')return reply(403,{})
  try{
    const chunks=[]
    let size=0
    for await(const chunk of req){
      size+=chunk.length
      if(size>1024)return reply(413,{})
      chunks.push(chunk)
    }
    const body=JSON.parse(Buffer.concat(chunks).toString())
    const {id,action,profile,source}=body
    if(typeof id!=='string'||!/^[a-f0-9]{40}$/.test(id))return reply(400,{})
    // The browser demo never accepts the provider fields used in the TV's local setup.
    const fields=action==='send'?['id','action','profile','source']:['id','action']
    if(Object.keys(body).some(key=>!fields.includes(key)))return reply(400,{})
    if(action==='start'){
      if(sessions.size>=500)return reply(429,{})
      if(sessions.has(id))return reply(409,{})
      sessions.set(id,{until:clock()+300000})
      return reply()
    }
    const session=sessions.get(id)
    if(!session||session.until<=clock())return reply(410,{})
    if(action==='cancel'){sessions.delete(id);return reply()}
    if(action==='check'&&session.data)return reply(410,{})
    if(action==='send'){
      if(session.data)return reply(410,{})
      if(typeof profile!=='string'||!profile.trim()||profile.length>24||
        !['Demo','M3U','Xtream'].includes(source))return reply(400,{})
      session.data={profile,source}
      return reply()
    }
    if(action==='poll'&&session.data){sessions.delete(id);return reply(200,session.data)}
    return action==='poll'||action==='check'?reply():reply(400,{})
  }catch{return reply(400,{})}
})
if(process.argv[1]===new URL(import.meta.url).pathname)server.listen(port,process.env.HOST||'127.0.0.1')
