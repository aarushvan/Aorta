import {modules} from './modules.mjs'
import http from 'node:http'
import {readFileSync as read,writeFileSync,readdirSync,existsSync,statSync} from 'node:fs'
import {execFileSync as run} from 'node:child_process'
import {createHash} from 'node:crypto'
import {resolve} from 'node:path'
import {fileURLToPath} from 'node:url'
process.chdir(import.meta.dirname)
const cwd=resolve('..')
const opts={cwd,windowsHide:true,encoding:'utf8',timeout:4000}
const git=(...args)=>run('git',args,opts).trim()
const readJsonSafe=(file,fallback=null)=>{
 try{return JSON.parse(read(file,'utf8').trim())}catch{return fallback}
}
// smoke.json is the recorded UI smoke result. If it has no run time, fall back to when the file was written.
const readSmoke=()=>{
 const s=readJsonSafe('smoke.json',null)
 if(!s||typeof s!=='object')return null
 if(Number.isFinite(s.at))return {...s,recordedAt:false}
 try{return {...s,at:statSync('smoke.json').mtimeMs,recordedAt:true}}catch{return {...s,at:null,recordedAt:false}}
}
const sources=(dir,out=[])=>{
  if(!existsSync(dir))return out
  for(const e of readdirSync(dir,{withFileTypes:true}).sort((a,b)=>a.name<b.name?-1:a.name>b.name?1:0)){
    if(e.name==='.blood'||e.name==='.git'||e.name==='node_modules'||e.name==='.blood-src')continue
    const full=resolve(dir,e.name)
    if(e.isDirectory())sources(full,out)
    else if(e.isFile()&&e.name.endsWith('.blood'))out.push(full)
  }
  return out
}
const inputs=()=> {
  const hash=createHash('sha256').update(read(resolve(cwd,'package.blood')))
  for(const dir of ['core','pkg','std'].map(x=>resolve(cwd,x))){
    for(const file of sources(dir)){const rel=file.slice(cwd.length+1).replaceAll('\\','/');hash.update(rel).update('\0').update(read(file)).update('\0')}
  }
  return hash.digest('hex')
}
const native=process.argv.includes('--native')
if(native||process.argv.includes('--test')){
  const fingerprint=inputs()
  let output=''
  try{output=run('powershell.exe',['-NoProfile','-ExecutionPolicy','RemoteSigned','-File',resolve(cwd,'tools/hb.ps1'),'-Lane',native?'dashnative':'dashvm','test','core','--engine',native?'native':'vm'],{...opts,stdio:'pipe',timeout:1100000})}
  catch(e){output=(e.stdout||'')+(e.stderr||'')}
  const result=output.match(/picked=(\d+) executed=(\d+) passed=(\d+) failed=(\d+) skipped=(\d+) refused=(\d+)/)
  if(!result || !Number(result[2]) || fingerprint!==inputs()) throw Error('No stable test result. Run again after edits settle.')
  const [,picked,executed,passed,failed,skipped,refused]=result
  const data={picked,executed,passed,failed,skipped,refused,fingerprint,at:Date.now()}
  console.log(data)
  writeFileSync(native?'native.json':'tests.json',JSON.stringify(data))
  process.exit(Number(failed)?1:0)
}
// Read-only git facts: branch, how far main is from its upstream, and the remote tip.
function repo(){
  const info={branch:null,head:null,remote:null,ahead:null,behind:null,remoteHead:null,remoteSubject:null,remoteAt:null,pushed:null}
  try{
    info.branch=git('rev-parse','--abbrev-ref','HEAD')
    info.head=git('rev-parse','--short','HEAD')
    info.remote=git('rev-parse','--abbrev-ref','--symbolic-full-name','@{u}')
    const [behind,ahead]=git('rev-list','--left-right','--count',`${info.remote}...HEAD`).split(/\s+/).map(Number)
    info.ahead=ahead
    info.behind=behind
    info.pushed=ahead===0
    const [remoteHead,remoteSubject,remoteAt]=git('log','-1','--format=%h%x09%s%x09%ct',info.remote).split('\t')
    info.remoteHead=remoteHead
    info.remoteSubject=remoteSubject
    info.remoteAt=remoteAt?Number(remoteAt)*1000:null
  }catch{}
  return info
}
let last=null,cache=null,expires=0
function state(){
 let checks=last?.checks??[]
 try{
  checks=read('../AORTA-CHECKS.md','utf8').split(/\r?\n/).filter(x=>/^\| [A-Z]\d\d /.test(x)).map(row=>{
   const [,id,description,windows,mac]=row.split('|').map(x=>x.trim())
   const applicable=[windows,mac].filter(x=>!x.startsWith('N/A'))
   return {id,description,windows,mac,pass:applicable.length>0&&applicable.every(x=>/^pass\b/i.test(x))}
  })
 }catch{}
 let history=last?.history??[]
 try{
  history=git('log','-12','--format=%h%x09%s%x09%ct').split(/\r?\n/).filter(Boolean).map(x=>{
   const [hash,subject,at]=x.split('\t')
   return [hash,subject,Number(at)*1000||null]
  })
 }catch{}
 let edits=last?.edits??[]
 try{
  edits=run('git',['status','--porcelain','-uall','--','.',':!pkg',':!std',':!dashboard',':!brand'],opts).split(/\r?\n/).filter(Boolean).map(x=>x.slice(3))
 }catch{}
 const tests=readJsonSafe('tests.json',last?.tests??null)
 const windows=readJsonSafe('native.json',last?.windows??null)
 const smoke=readSmoke()??last?.smoke??null
 const gitInfo=repo()
 let fingerprint=null
 try{fingerprint=inputs()}catch{}
 const progress=readJsonSafe('progress.json',{focus:last?.focus??'',next:last?.next??'',blocker:last?.blocker??'',mac:last?.mac??'—',areas:last?.areas??[],estimate:last?.estimate??0})
 const areas=Array.isArray(progress.areas)?progress.areas:[]
 // The overall percentage comes from the VS Code port ledger in docs/port-ledger.json:
 // ported and alike count 1, partial counts 1/2, missing 0, deliberately left-out parts are excluded.
 const ledgerDoc=readJsonSafe('../docs/port-ledger.json',null)
 let ledgerEstimate=null, portLedger=progress.portLedger??null
 const ledgerStates=ledgerDoc?.totals?.by_state
 if(ledgerStates&&Number.isFinite(Number(ledgerDoc?.totals?.rows))){
  const passing=Number(ledgerStates.ported?.rows)||0, alike=Number(ledgerStates.alike?.rows)||0, partial=Number(ledgerStates.partial?.rows)||0, missing=Number(ledgerStates.missing?.rows)||0, leftOut=Number(ledgerStates.left_out?.rows)||0, total=Number(ledgerDoc.totals.rows)
  const inScope=total-leftOut
  if(inScope>0) ledgerEstimate=Math.max(0,Math.min(100,Math.round(1000*(passing+alike+0.5*partial)/inScope)/10))
  portLedger={passing,total,alike,partial,missing,leftOut,base:ledgerDoc.base_commit??null,asOf:ledgerDoc.as_of??null,note:'Computed live from docs/port-ledger.json; dashboard score = round(100 * (ported + alike + 0.5 * partial) / (total - left_out)).'}
 }
 const estimate=ledgerEstimate!==null?ledgerEstimate:(areas.length?Math.round(areas.reduce((n,a)=>n+(Number(a.weight)||0)*(Number(a.done)||0)/100,0)):(progress.estimate??0))
 const estimateFormula=ledgerEstimate!==null?'port ledger: round(100*(ported+alike+0.5*partial)/(total-left_out))':'areas: round(sum(weight*done/100))'
 const weightTotal=areas.reduce((n,a)=>n+(Number(a.weight)||0),0)
 let modRows=last?.modules??[]
 try{modRows=modules()}catch{}
 const next={
  modules:modRows,
  checks,
  history,
  edits,
  tests,
  windows,
  smoke,
  nativeStale:fingerprint!==null?windows?.fingerprint!==fingerprint:(last?.nativeStale??false),
  stale:fingerprint!==null?tests?.fingerprint!==fingerprint:(last?.stale??false),
  ...progress,
  portLedger,
  shotAt:existsSync('../.blood/dashboard-shot.png')?Math.round(statSync('../.blood/dashboard-shot.png').mtimeMs):null,
  git:gitInfo,
  areas,
  estimate,
  estimateFormula,
  weightTotal,
  generatedAt:Date.now()
 }
 last=next
 return next
}
const emptyStatus=()=>JSON.stringify({modules:[],checks:[],history:[],edits:[],tests:null,windows:null,smoke:null,nativeStale:false,stale:false,focus:'',next:'',blocker:'',mac:'—',areas:[],estimate:0,weightTotal:0,git:null,generatedAt:0})
// The brand files the page uses. Nothing else under brand/ is exposed.
const assets={
 // Newest picture of the app; private to this PC, not in git.
 '/shot.png':['../.blood/dashboard-shot.png','image/png'],
 '/favicon.ico':['../brand/aorta.ico','image/x-icon'],
 '/brand/aorta.svg':['../brand/aorta.svg','image/svg+xml; charset=utf-8'],
 '/brand/aorta-mono.svg':['../brand/aorta-mono.svg','image/svg+xml; charset=utf-8'],
 '/brand/aorta-256.png':['../brand/aorta-256.png','image/png'],
 '/brand/aorta-64.png':['../brand/aorta-64.png','image/png'],
 '/brand/aorta-32.png':['../brand/aorta-32.png','image/png'],
 '/brand/aorta-16.png':['../brand/aorta-16.png','image/png'],
}
const server=http.createServer((req,res)=>{
 res.setHeader('Cache-Control','no-store')
 res.setHeader('X-Content-Type-Options','nosniff')
 res.setHeader('Referrer-Policy','no-referrer')
 res.setHeader('Content-Security-Policy',"default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
 if(req.method!=='GET'||!['127.0.0.1:47136','localhost:47136'].includes(req.headers.host)){
  res.writeHead(403,{'Content-Type':'application/json; charset=utf-8'}).end(JSON.stringify({error:'Forbidden'}))
  return
 }
 let pathname='/'
 try{pathname=new URL(req.url||'/','http://127.0.0.1:47136').pathname}catch{}
 if(pathname==='/status'){
  res.setHeader('Content-Type','application/json; charset=utf-8')
  try{
   if(!cache||Date.now()>expires){cache=JSON.stringify(state());expires=Date.now()+4000}
   res.writeHead(200).end(cache)
  }catch{
   res.writeHead(200).end(cache||emptyStatus())
  }
 }else if(pathname==='/'){
  try{
   res.setHeader('Content-Type','text/html; charset=utf-8')
   res.writeHead(200).end(read('index.html'))
  }catch{
   res.writeHead(500,{'Content-Type':'application/json; charset=utf-8'}).end(JSON.stringify({error:'Failed to load index.html'}))
  }
 }else if(Object.hasOwn(assets,pathname)){
  const [file,type]=assets[pathname]
  try{
   const body=read(resolve(import.meta.dirname,file))
   res.writeHead(200,{'Content-Type':type,'Content-Length':body.length}).end(body)
  }catch{
   res.writeHead(404,{'Content-Type':'application/json; charset=utf-8'}).end(JSON.stringify({error:'Not found'}))
  }
 }else{
  res.writeHead(404,{'Content-Type':'application/json; charset=utf-8'}).end(JSON.stringify({error:'Not found'}))
 }
})
server.on('error',err=>{console.error(err.message);process.exitCode=1})
const isMain=process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)
if(isMain)server.listen(47136,'127.0.0.1')
export {server,state,repo}
