import assert from 'node:assert/strict'
import {installTVNavigation,refocusSoon} from '../src/watch/tv.ts'
const keys = {},events={},timers=new Map()
let ticks=0,styles=0,reads=0
globalThis.window={CueTV:{},location:{pathname:'/watch',search:''},innerHeight:1080,
 addEventListener:(k,v)=>keys[k]=v,removeEventListener:k=>delete keys[k],
 setTimeout(f){timers.set(++ticks,f);return ticks},clearTimeout(k){timers.delete(k)}}
globalThis.getComputedStyle=()=>{styles++;return {display:'block',visibility:'visible'}}
let dialog=null
const carousel={querySelectorAll:()=>list.slice(0,50),
 getBoundingClientRect:()=>({left:-100,right:1600}),scrollBy(){}}
class Row {
 constructor(x,y,title){this.title=title; this.x=x;this.y=y;this.tagName='BUTTON'}
 getBoundingClientRect(){reads++;return {width:20,height:20,left:this.x,right:this.x+20,top:this.y,bottom:this.y+20}}
 closest(s){if(s.includes('.wx-row-scroll') && !dialog && this.y===100)return carousel
 return s.includes('aria-modal')&&dialog?.contains(this)?dialog:null}
 matches(){return this.disabled}
 focus(){document.activeElement=this;events.focusin({target:this})}
 getAttribute(k){return k==='title'?this.title:null}
}
globalThis.HTMLElement=Row
const list=Array.from({length:1000},(_,i)=>new Row(25*(i%50),100+25*Math.floor(i/50),'title'+i))
globalThis.document={body:{contains:x=>list.includes(x)},documentElement:{classList:{add(){}}},contains:x=>x===carousel||list.includes(x),querySelectorAll(s){return s.startsWith('dialog')?(dialog?[dialog]:[]):list},querySelector(){return null},addEventListener:(k,v)=>events[k]=v,removeEventListener:k=>delete events[k]}
const dispose=installTVNavigation()
list[0].focus()
let press=key=>keys.keydown({key,preventDefault(){}})
for(let i=0;i<20;i++)press('ArrowRight')
assert.equal(document.activeElement,list[20])
console.log({styles,reads})
assert.ok(reads < 1500, 'movement along one shelf must not measure the full page')
assert.ok(styles < 100, 'skip computed style for noncompetitive targets')
list[21].disabled=true
press('ArrowRight')
assert.equal(document.activeElement,list[22])
list[49].focus()
press('ArrowDown')
assert.equal(document.activeElement,list[99])
dialog=Object.assign(new Row(0,0,'modal'),{contains:e=>[list[1],list[2]].includes(e),querySelectorAll:()=>[list[1],list[2]]})
press('ArrowLeft')
assert.equal(document.activeElement,list[1])
press('ArrowRight')
press('ArrowRight')
assert.equal(document.activeElement,list[2])
dialog=null
list[4].focus()
refocusSoon()
list[5].focus()
for(const f of timers.values())f()
assert.equal(document.activeElement,list[5])
dispose()
assert.equal(keys.keydown,undefined)
console.log('navigation, disabled control, modal, focus preservation and cleanup passed')
