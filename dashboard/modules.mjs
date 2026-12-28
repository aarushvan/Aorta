import {readFileSync, readdirSync, mkdirSync, writeFileSync, renameSync, existsSync} from 'node:fs'
import {resolve, relative} from 'node:path'
import {createHash} from 'node:crypto'
const root=resolve(import.meta.dirname,'..')
const results=resolve(root,'.blood','dashboard')
function stripComments(text){
 return text.replace(/"(?:\\.|[^"\\])*"|\/\/[^\r\n]*|\/\*[\s\S]*?\*\//g,m=>m[0]==='"'?m:' ')
}
function depsOf(manifestText){
 const clean=stripComments(manifestText)
 const match=/\bdeps\s*:\s*\[/.exec(clean)
 const deps=new Set()
 if(!match)return deps
 let depth=1,i=match.index+match[0].length
 const start=i
 while(i<clean.length&&depth>0){
  const ch=clean[i]
  if(ch==='"'){
   i++
   while(i<clean.length){
    if(clean[i]==='\\')i+=2
    else if(clean[i]==='"'){i++;break}
    else i++
   }
   continue
  }
  if(ch==='[')depth++
  else if(ch===']')depth--
  i++
 }
 const block=clean.slice(start,depth===0?i-1:clean.length)
 for(const m of block.matchAll(/\bDep\s*\{[^}]*\bname\s*:\s*"([^"]+)"/g)){
  deps.add(m[1])
 }
 return deps
}
function num(v){
 const n=Number(v)
 return Number.isFinite(n)?n:0
}
function digest(base,dirs,cache=new Map()){
 if(!Array.isArray(dirs)||dirs.length===0)return null
 try{
  let hash=createHash('sha256')
  let first=true
  for(const dir of dirs){
   if(typeof dir!=='string')return null
   if(first && dir==='core' && cache.has(dir)){
    hash=cache.get(dir).copy()
    first=false
    continue
   }
   const path=resolve(base,dir)
   if(!existsSync(path))return null
   const files=readdirSync(path,{recursive:true,withFileTypes:true})
    .filter(e=>e.isFile()&&e.name.endsWith('.blood'))
    .map(e=>resolve(e.parentPath??path,e.name))
    .sort()
   for(const file of files){
    hash.update(relative(base,file)).update('\0').update(readFileSync(file)).update('\0')
   }
   if(first && dir==='core')cache.set(dir,hash.copy())
   first=false
  }
  return hash.digest('hex')
 }catch{
  return null
 }
}
if(process.argv[1]&&resolve(process.argv[1])===resolve(import.meta.filename)){
 const [ws,name,code,picked,passed,failed]=process.argv.slice(2)
 if(!/^\w+$/.test(name))throw Error('Invalid module')
 const dirs=readdirSync(resolve(ws,'mods'),{withFileTypes:true}).filter(e=>e.isDirectory()).map(e=>'mods/'+e.name)
 if(name==='app')dirs.push('app')
 // Keep core in the fingerprint for direct and transitive core users.
 if(name==='app'||dirs.some(dir=>{
  const pkg=resolve(ws,dir,'package.blood')
  return existsSync(pkg)&&depsOf(readFileSync(pkg,'utf8')).has('aorta')
 }))dirs.unshift('core')
 const record={at:Date.now(),dirs,hash:digest(ws,dirs),picked:num(picked),passed:num(passed),failed:num(failed),code:num(code)}
 mkdirSync(results,{recursive:true})
 const dest=resolve(results,name+'.json'),tmp=dest+'.'+process.pid
 writeFileSync(tmp,JSON.stringify(record))
 renameSync(tmp,dest)
}
export function modules(){
 const cache=new Map()
 let linked=new Set()
 try{
  linked=depsOf(readFileSync(resolve(root,'app/package.blood'),'utf8'))
 }catch{}
 let names=[]
 try{
  names=readdirSync(resolve(root,'mods'),{withFileTypes:true}).filter(e=>e.isDirectory()&&/^\w+$/.test(e.name)).map(e=>e.name)
 }catch{}
 return ['app',...names].map(name=>{
  const row={name,linked:name==='app'||linked.has('aorta.'+name),status:'Pending'}
  const recPath=resolve(results,name+'.json')
  if(!existsSync(recPath))return row
  let r
  try{
   r=JSON.parse(readFileSync(recPath,'utf8'))
   if(!r||typeof r!=='object'||Array.isArray(r))throw Error('Invalid record')
  }catch{
   row.status='Invalid'
   return row
  }
  const picked=num(r.picked),passed=num(r.passed),failed=num(r.failed),code=num(r.code)
  if(Number.isFinite(r.at))row.at=r.at
  row.count=picked>0?passed+'/'+picked:''
  const current=r.hash?digest(root,r.dirs,cache):null
  row.status=current===null||current!==r.hash?'Changed':code||failed?'Failed':picked>0&&passed===picked?'Passed':'Partial'
  return row
 }).sort((a,b)=>(b.at||0)-(a.at||0)||a.name.localeCompare(b.name))
}
