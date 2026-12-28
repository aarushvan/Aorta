// Packaging only. Run with the path to the VS Code 1.151.0 checkout.
// Compile include-only rules once, preserving the first occurrence of each
// pattern (Onig resolves equal start positions by scanner order).
import fs from 'node:fs'
import path from 'node:path'
import {fileURLToPath} from 'node:url'
const here = path.dirname(fileURLToPath(import.meta.url))
const base = process.argv[2]
const read = p => fs.readFileSync(path.join(base,p),'utf8').replace(/^\uFEFF/,'')
const sources = {
  go:'go/go', json:'json/JSON', jsonc:'json/JSONC',
  typescript:'typescript-basics/TypeScript', tsx:'typescript-basics/TypeScriptReact',
  javascript:'javascript/JavaScript', jsx:'javascript/JavaScriptReact',
  python:'python/MagicPython', markdown:'markdown-basics/markdown',
  html:'html/html', css:'css/css', regex:'python/MagicRegExp',
  tsdoc:'typescript-basics/jsdoc.ts.injection', jsdoc:'typescript-basics/jsdoc.js.injection',
  c:'cpp/c', cpp:'cpp/cpp', macro:'cpp/cpp.embedded.macro', platform:'cpp/platform',
  csharp:'csharp/csharp', java:'java/java', rust:'rust/rust',
  shell:'shellscript/shell-unix-bash', powershell:'powershell/powershell',
  yaml:'yaml/yaml', sql:'sql/sql', diff:'diff/diff',
  batch:'bat/batchfile', clojure:'clojure/clojure', dart:'dart/dart', dockerfile:'docker/docker',
  fsharp:'fsharp/fsharp', groovy:'groovy/groovy', ini:'ini/ini', julia:'julia/julia',
  latex:'latex/LaTeX', tex:'latex/TeX', less:'less/less', lua:'lua/lua', makefile:'make/make',
  objectivec:'objective-c/objective-c', perl:'perl/perl', php:'php/html', phpcode:'php/php',
  derivative:'html/html-derivative', r:'r/r', ruby:'ruby/ruby', scss:'scss/scss',
  swift:'swift/swift', xml:'xml/xml'
}
for (const name of ['1.0','1.1','1.2','1.3','embedded']) sources['yaml'+name]='yaml/yaml-'+name
const roots = {}, byScope = new Map()
for (const [lang,source] of Object.entries(sources)) {
  const [ext,file] = source.split('/')
  const licenses = JSON.parse(read('extensions/'+ext+'/cgmanifest.json')).registrations
  if (licenses.some(x=>!['MIT','MIT License','TextMate Bundle License','BSD','Apache-2.0'].includes(x.license))) throw Error(ext)
  const g=JSON.parse(read('extensions/'+ext+'/syntaxes/'+file+'.tmLanguage.json'))
  roots[lang]=g
  byScope.set(g.scopeName,g)
}
const pool = [''], strings = new Map([['',0]])
function intern(s='') {
  if (!strings.has(s)) { strings.set(s,pool.length); pool.push(s) }
  return strings.get(s)
}
const lists=[0], offsets=new Map([['',0]])
function list(xs) {
  const key=xs.join(',')
  if(!offsets.has(key)) { offsets.set(key,lists.length); lists.push(...xs,0) }
  return offsets.get(key)
}
const ids=new Map(), rules=[Array(9).fill(0)]
function rule(r,g,repo) {
  if (ids.has(r)) return ids.get(r)
  const id=rules.length
  ids.set(r,id)
  rules.push(null)
  const local=r.repository?Object.assign(Object.create(null),repo,r.repository):repo
  const seen=new Set(), patterns=[]
  function expand(p,owner,env) {
    if(!p || seen.has(p)) return
    seen.add(p)
    if(p.match!=null || p.begin!=null) { patterns.push(rule(p,owner,env)); return }
    const ref=p.include
    if(ref) {
      if(ref==='$self'||ref==='$base') return expand(owner,owner,owner.repository)
      const [scope,key]=ref.split('#')
      if(!scope) return expand(env?.[key],owner,env)
      const target=byScope.get(scope)
      if(target) expand(key?target.repository?.[key]:target,target,target.repository)
      return
    }
    const inner=p.repository?Object.assign(Object.create(null),env,p.repository):env
    for(const child of p.patterns??[]) expand(child,owner,inner)
  }
  for(const child of r.patterns??[]) expand(child,g,local)
  const caps = obj=>list(Object.entries(obj??{}).filter(([k])=>/^\d+$/.test(k))
    .flatMap(([k,c])=>[Number(k)+1,rule(c,g,local)]))
  const end=r.while??r.end??(r.begin!=null?'(?!)':'')
  const rname=r.scopeName??r.name??''
  const content=r.contentName??''
  rules[id]=[intern(r.match??r.begin),intern(end),intern(rname),
    intern(content),list(patterns),caps(r.beginCaptures??r.captures),
    caps(r.whileCaptures??r.endCaptures??r.captures),
    (r.while!=null?1:0)|(r.applyEndPatternLast?2:0)|(/\\\d/.test(end)?4:0)|(/\$/.test(rname)?8:0)|(/\$/.test(content)?16:0),0]
  return id
}
for(const g of byScope.values()) rule(g,g,g.repository)
// vscode-textmate matcher.ts. Encode selectors as expression lists so matching
// never needs to tokenize names, allocate strings or parse at paint time.
function selectors(raw,id) {
  const tokens=raw.match(/[LR]:|[\w.:][\w.:\-]*|[,|\-()]/g)??[]
  let i=0
  function operand() {
    if(tokens[i]==='-') { i++; return list([2,operand()]) }
    if(tokens[i]==='(') {
      i++
      const any=[conjunction()]
      while(tokens[i]==='|'||tokens[i]===',') { i++; any.push(conjunction()) }
      if(tokens[i++]!==')') throw Error(raw)
      return list([4,...any])
    }
    const names=[]
    while(i<tokens.length && /^[\w.:]/.test(tokens[i])) names.push(intern(tokens[i++]))
    if(!names.length) throw Error(raw)
    return list([1,...names])
  }
  function conjunction() {
    const all=[]
    while(i<tokens.length&&![')',',','|'].includes(tokens[i])) all.push(operand())
    return list([3,...all])
  }
  const result=[]
  while(i<tokens.length) {
    const priority=tokens[i]==='L:'?1:tokens[i]==='R:'?3:2
    if(priority!==2) i++
    result.push([conjunction(),id,priority])
    if(tokens[i++]!==',') break
  }
  return result
}
for(const [lang,g] of Object.entries(roots)) {
  const injections=[]
  for(const [sel,p] of Object.entries(g.injections??{})) injections.push(...selectors(sel,rule(p,g,g.repository)))
  const doc=['typescript','tsx'].includes(lang)?roots.tsdoc:['javascript','jsx'].includes(lang)?roots.jsdoc:null
  if(doc) injections.push(...selectors(doc.injectionSelector,ids.get(doc)))
  rules[ids.get(g)][8]=list(injections.sort((a,b)=>a[2]-b[2]).flat())
}
// Translated from vscode-textmate/test-cases/suite1/fixtures/whileLang.plist.
const include=name=>({include:'#'+name})
const nested=[include('alist'),include('blist')]
const fixture={scopeName:'text.whileLang',patterns:nested,repository:{
  number:{match:'[0-9]',name:'number'},letter:{match:'x',name:'letter'},
  alist:{begin:'A',while:'a',name:'alist',patterns:[...nested,include('letter')]},
  blist:{begin:'B',while:'(^|\\G)(b)',name:'blist',whileCaptures:{2:{name:'bstart'}},patterns:[...nested,include('number')]}
}}
const whileId=rule(fixture,fixture,fixture.repository)
const slow={scopeName:'source.slow',patterns:[{match:'(?:a|aa)*(?!a)(?<!a)|b',name:'slow'},{begin:'\\{',end:'\\}',name:'block'}]}
const slowId=rule(slow,slow,{})
// vscode-textmate theme.ts parseTheme / resolveParsedThemeRules / ThemeTrieElement.
// Kept in the packer so the Blood scanner stores only small candidate lists per
// reachable scope name, including parent-scoped selectors in specificity order.
const themeDir='extensions/theme-defaults/themes/'
function themeEntries(file) {
  const raw=read(themeDir+file)
  const data=JSON.parse(raw.replace(/\s+\/\/[^\n]*/g,'').replace(/,(\s*[}\]])/g,'$1'))
  const base=data.include?themeEntries(data.include.replace('./','')):[]
  return base.concat(data.tokenColors??[])
}
function normHex(s) {
  if(typeof s!=='string'||!/^#(?:[0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(s)) return null
  let h=s.slice(1)
  if(h.length<=4) h=[...h].map(c=>c+c).join('')
  return h.slice(0,6).toUpperCase()
}
function strArrCmp(a,b) {
  if(a===b) return 0
  if(a===null) return -1
  if(b===null) return 1
  if(a.length!==b.length) return a.length-b.length
  for(let i=0;i<a.length;i++) if(a[i]!==b[i]) return a[i]<b[i]?-1:1
  return 0
}
function cmpSpecificity(a,b) {
  if(a.depth!==b.depth) return b.depth-a.depth
  let ai=0,bi=0
  while(true) {
    if(a.parents[ai]==='>') ai++
    if(b.parents[bi]==='>') bi++
    if(ai>=a.parents.length||bi>=b.parents.length) break
    const d=b.parents[bi].length-a.parents[ai].length
    if(d) return d
    ai++; bi++
  }
  return b.parents.length-a.parents.length
}
function themeTrie(file) {
  const parsed=[]
  themeEntries(file).forEach((entry,index)=>{
    if(!entry.settings) return
    let scopes
    if(typeof entry.scope==='string') scopes=entry.scope.replace(/^[,]+/,'').replace(/[,]+$/,'').split(',')
    else if(Array.isArray(entry.scope)) scopes=entry.scope
    else scopes=['']
    const fg=normHex(entry.settings.foreground)
    let font=-1
    if(typeof entry.settings.fontStyle==='string') {
      font=0
      for(const seg of entry.settings.fontStyle.split(' ')) {
        if(seg==='italic') font|=1
        else if(seg==='bold') font|=2
        else if(seg==='underline') font|=4
        else if(seg==='strikethrough') font|=8
      }
    }
    for(const raw of scopes) {
      const segments=raw.trim().split(' ')
      const scope=segments[segments.length-1]
      let parents=null
      if(segments.length>1) parents=segments.slice(0,-1).reverse()
      parsed.push({scope,parents,index,fg,font})
    }
  })
  parsed.sort((a,b)=>{
    if(a.scope!==b.scope) return a.scope<b.scope?-1:1
    const r=strArrCmp(a.parents,b.parents)
    return r||a.index-b.index
  })
  let start=0
  while(start<parsed.length&&parsed[start].scope==='') start++
  const node=()=>({main:{depth:0,parents:[],fg:null,font:-1},withParents:[],children:new Map()})
  const root=node()
  function copy(n) {
    return {main:{...n.main},withParents:n.withParents.map(r=>({...r,parents:r.parents.slice()})),children:new Map()}
  }
  function overwrite(rule,depth,fg,font) {
    if(depth>rule.depth) rule.depth=depth
    if(fg!==null) rule.fg=fg
    if(font!==-1) rule.font=font
  }
  function insert(n,depth,scope,parents,fg,font) {
    if(scope==='') {
      if(parents===null) { overwrite(n.main,depth,fg,font); return }
      const same=n.withParents.find(r=>strArrCmp(r.parents,parents)===0)
      if(same) { overwrite(same,depth,fg,font); return }
      n.withParents.push({depth,parents:parents.slice(),fg:fg??n.main.fg,font:font!==-1?font:n.main.font})
      return
    }
    const dot=scope.indexOf('.')
    const head=dot===-1?scope:scope.slice(0,dot)
    const tail=dot===-1?'':scope.slice(dot+1)
    let child=n.children.get(head)
    if(!child) { child=copy(n); n.children.set(head,child) }
    insert(child,depth+1,tail,parents,fg,font)
  }
  function match(n,scope) {
    if(scope!=='') {
      const dot=scope.indexOf('.')
      const head=dot===-1?scope:scope.slice(0,dot)
      const tail=dot===-1?'':scope.slice(dot+1)
      const child=n.children.get(head)
      if(child) return match(child,tail)
    }
    return n.withParents.concat([n.main]).sort(cmpSpecificity)
  }
  for(let i=start;i<parsed.length;i++) {
    const r=parsed[i]
    insert(root,0,r.scope,r.parents,r.fg,r.font)
  }
  return {match:name=>match(root,name)}
}
const tries=['dark','light'].map(k=>themeTrie('2026-'+k+'.json'))
function style(name,which) {
  const values=[]
  for(const rule of tries[which].match(name)) {
    const fg=rule.fg===null?0:parseInt(rule.fg,16)
    const font=rule.font<0?0:1+rule.font
    values.push(((font<<24)|fg)>>>0,list(rule.parents.map(s=>intern(s))))
  }
  return list(values)
}
const names = new Set(rules.flatMap(r=>[r[2],r[3]]))
const styles=[]
for(const id of names) {
  const scopes=pool[id].split(/\s+/).filter(Boolean)
  styles[id]=[list(scopes.map(s=>intern(s))),0,0]
}
for(const id of names) for(const name of pool[id].split(/\s+/).filter(Boolean)) {
  const key=intern(name)
  styles[key]??=[0,0,0]
  for(let i=0;i<2;i++) styles[key][1+i]=style(name,i)
}

// Parse upstream test data as JSON, never execute the TypeScript.
const testsPath=path.join(process.argv[3]??path.join(base,'../vscode-textmate'),'src/tests/matcher.test.ts')
const cases=JSON.parse(fs.readFileSync(testsPath,'utf8').match(/let tests = (\[[\s\S]*?\]);/)[1])
const tests=cases.map(({expression,input,result})=>{
  const keys=input.map(k=>intern(k)+'u32').join(', ')
  const xs=selectors(expression,0).map(([id])=>id+'u32').join(', ')
  return '        // '+expression+'\n        assert matches_any(['+keys+'], ['+xs+']) == '+result
})
fs.writeFileSync(path.join(here,'matcher_tests.blood'),'// Generated by pack.mjs from vscode-textmate/src/tests/matcher.test.ts (Microsoft, MIT).\n'+
  'namespace aorta.textmate\n\npriv fn matches_any(keys: Vec<u32>, selectors: Vec<u32>) -> bool needs { Onig } {\n'+
  '    let scopes: Vec<Scope> = []\n    for name in keys { scopes.push(Scope { name, dark: 0, light: 0 }) }\n'+
  '    for id in selectors { if injected(scopes, id) { return true } }\n    false\n}\n\n'+
  'test "vscode-textmate matcher suite" {\n    provide { Onig } {\n'+tests.join('\n')+'\n    }\n}\n')

const cstring=s=>JSON.stringify(s).replace(/\\u00([a-f0-9]{2})/gi,(_,n)=>'\\'+parseInt(n,16).toString(8).padStart(3,'0')).replaceAll('??','?\\?')
const table=(name,rows)=>'static const uint32_t '+name+'[] = {\n'+rows.map(row=>row.join(',')+',').join('\n')+'\n};\n'
const header='// Generated by pack.mjs from VS Code 1.151.0. See THIRD-PARTY-NOTICES.md.\n'
fs.writeFileSync(path.join(here,'grammar.h'),header+
  'static const char *const strings[] = {\n'+pool.map(cstring).join(',\n')+'\n};\n'+
  table('rules',rules)+table('styles',pool.map((_,i)=>styles[i]??[0,0,0]))+table('lists',Array.from({length:Math.ceil(lists.length/30)},(_,i)=>lists.slice(i*30,i*30+30))))
const registryAliases = {
  bat: 'batch',
  cs: 'csharp',
  fs: 'fsharp',
  js: 'javascript',
  javascriptreact: 'jsx',
  ts: 'typescript',
  typescriptreact: 'tsx',
  md: 'markdown',
  properties: 'ini',
  xsl: 'xml',
  dockercompose: 'yaml',
  yml: 'yaml',
  shellscript: 'shell',
  sh: 'shell',
  bash: 'shell',
  zsh: 'shell',
  ksh: 'shell',
  csh: 'shell',
  ps: 'powershell',
  ps1: 'powershell',
  pwsh: 'powershell',
  make: 'makefile',
  'objective-c': 'objectivec',
  objc: 'objectivec',
  'objective-cpp': 'objectivec',
  tex: 'latex',
  rb: 'ruby',
}
const registryEntries = Object.keys(sources)
  .filter(k=>!['derivative','phpcode','tex','regex','tsdoc','jsdoc','macro','platform'].includes(k)&&!/^yaml./.test(k))
  .flatMap(k=>[k,...Object.entries(registryAliases).filter(([,target])=>target===k).map(([alias])=>alias)].map(name=>'    if lang == "'+name+'" { return '+ids.get(roots[k])+'u32 }\n'))
fs.writeFileSync(path.join(here,'registry.blood'),header+'namespace aorta.textmate\n\npriv const WHILE_FIXTURE: u32 = '+whileId+'u32\npriv const SLOW_FIXTURE: u32 = '+slowId+'u32\n\npub fn grammar(lang: str) -> u32 {\n'+
  registryEntries.join('')+'    0u32\n}\n')
console.log(rules.length,'rules',pool.length,'strings',lists.length,'list entries')
