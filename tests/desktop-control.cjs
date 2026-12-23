// Execute the shipped desktop controller and channel parser together.
// Only the HarmonyOS, frame source and remote peer are simulated.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const source=fs.readFileSync('entry/src/main/ets/pages/DesktopControl.ets','utf8').replace(/^import .*$/gm,'').replace(/^export /gm,'')
const web=fs.readFileSync('entry/src/main/resources/rawfile/cloud.html','utf8').split('<script nonce="freefall">')[1].split('</script>')[0]
const code=ts.transpile(source,{target:ts.ScriptTarget.ES2021})
async function session(cb=2,clip=false,stay=false,grant){
  const s={time:1000,cb,key:0,locked:false,focused:true,calls:[],logs:[],exit:'',granted:false,profile:[0,0,0],changes:0,clip:'',cancel:0}
  const d={width:3120,height:2080,rotation:0,id:2,densityPixels:1.9}
  s.displays=[d]
  const win={isFocused:()=>s.focused,on(k,v){s.handler=v},off(){}}
  const canvas={getContext:()=>new Proxy({},{get:()=>()=>{}})}
  const page=vm.createContext({document:{querySelector:()=>canvas},window:{addEventListener(){}},performance:{now:()=>s.time},
    Date:{now:()=>s.time},crypto:{},clearInterval,clearTimeout,feed:[]})
  s.web=script=>vm.runInContext(script,page)
  s.web(web)
  s.web('var sky=window.sky;live={start:0,created:true,tracks:[],sharing:true,frameAt:performance.now(),frameWall:Date.now(),seen:new Map(),blocked:new Set(),channel:{readyState:"open",send(v){feed.push(JSON.parse(v))}}};sequence=2')
  const env=vm.createContext({
    display:{getDefaultDisplaySync:()=>d,getAllDisplays:async()=>s.displays},window:{WindowEventType:{WINDOW_ACTIVE:1}},
    screenLock:{isScreenLocked:async()=>s.locked},clock:{TimeType:{},getUptime:()=>s.time*1e6},setInterval(){},clearInterval(){},setTimeout,
    pasteboard:{createData:(mime,text)=>({text,getProperty:()=>({}),setProperty(p){assert.equal(p.shareOption,1)}}),ShareOption:{LOCALDEVICE:1},
      getSystemPasteboard:()=>({getChangeCount:()=>s.changes,setDataSync:obj=>{s.changes+=s.race?2:1;s.clip=obj.text}})},
    probe:{captureInfo:()=>s.profile,requestDesktop:()=>0,callback:()=>s.cb,query:()=>grant??s.cb,desktopStopCode:()=>s.key,parkInput:()=>{s.cancel++;return 0},
      desktop:(...args)=>{assert(s.granted&&!s.focused&&!s.locked&&s.cb===2&&s.cancel===0);s.calls.push(args);return s.rc||0}}
  })
  const {DesktopControl,ScreenMap}=vm.runInContext(code+'\n;({DesktopControl,ScreenMap})',env)
  const m=new ScreenMap(d)
  assert.equal(m.coord(1279,true),3118);assert.equal(m.coord(720,false),-1)
  const c=s.controller=new DesktopControl(win,m,2,()=>{
    s.granted=true;s.profile=[1,0,0,0,0,0,0,0,0,0,0,0,0,1,2,15]
  },async script=>s.web(script),(...args)=>s.logs.push(args),msg=>s.exit=msg)
  s.batch=(...commands)=>{
    page.ops=commands.map((command,i)=>({op:'ready',command_id:'cmd'+i,command}))
    s.web("receive(live,JSON.stringify({type:'computer.commands',updates:ops}))")
  }
  s.frame=async()=>{s.time+=350;s.web('live.frameAt=live.frameWall=performance.now()');c.watch();await c.poll()}
  await c.start()
  assert(!s.granted);c.watch();await c.poll()
  assert(!s.calls.length)
  if(!s.granted)return s
  c.arm('user secret task',clip)
  s.time+=6000
  await s.frame();assert.equal(page.feed.length,0)
  s.focused=stay;s.time+=650;await s.frame()
  if(!stay){
    assert.equal(page.feed[0].type,'input.text.append')
    s.web("receive(live,JSON.stringify({type:'input.accepted',client_event_id:live.pending}))")
  }
  return s
}
async function main(){
  const revoked=await session(2,false,false,0)
  assert(!revoked.granted && revoked.exit && !revoked.calls.length && revoked.cancel===1)
  const native=fs.readFileSync('entry/src/main/cpp/probe.cpp','utf8')
  assert.match(native,/action == "paste".*Chord\{KEYCODE_V,true\}/)
  assert.match(native,/sendPaste\(keys\[0\], keys\[1\], emit/)
  assert.match(native,/action == "pasteAlt".*Chord\{KEYCODE_INSERT,false,true\}/)
  for(const fail of [true,false]){
    const s=await session(2,true)
    if(fail)s.rc=401
    s.batch({type:'computer.text',text:'第一段'},{type:'computer.text',text:'下一段'})
    await s.frame()
    assert.equal(s.clip,'第一段')
    s.time+=50;s.web('live.frameAt=live.frameWall=performance.now()')
    await s.controller.poll()
    assert.equal(s.changes,1)
    await s.frame();await s.frame()
    assert.deepEqual(s.calls.map(a=>a[0]),fail?['paste']:['paste','paste'])
    assert.equal(s.clip,fail?'第一段':'下一段')
  }
  for(const fault of ['stop','lock','revoked','clipboard','expired']){
    const s=await session(2,true)
    s.batch({type:'computer.text',text:'你好A12'})
    const pending=s.frame()
    await new Promise(resolve=>setImmediate(resolve))
    assert.equal(s.changes,1)
    if(fault==='stop')s.controller.stop()
    if(fault==='lock')s.locked=true
    if(fault==='revoked')s.cb=0
    if(fault==='clipboard')s.changes++
    if(fault==='expired')s.time+=60000
    await pending
    assert.equal(s.calls.length,0,fault)
    assert(!JSON.stringify(s.logs).includes('你好A12'))
  }
  const click={type:'computer.click',x:640,y:360}
  let s=await session(2,true)
  s.batch({type:'computer.move',x:300,y:400},click,{type:'computer.scroll',dy:-160},
    {type:'computer.press',key:'end'},{type:'computer.text',text:'方案A12，测试完成'},
    {type:'computer.drag',from:{x:30,y:12},to:{x:200,y:40}},{...click,count:2},{...click,button:'right'},
    {type:'computer.hotkey',keys:['ctrl','a']},{type:'computer.text',text:'final example'})
  for(let i=0;i<10;i++)await s.frame()
  assert.deepEqual(s.calls.map(a=>a[0]),['move','click','scroll','key','paste','drag','double','right','key','paste'])
  assert.deepEqual(s.calls[1].slice(1,3),[1561,1041]);assert.equal(s.clip,'final example')
  assert.equal(s.web('feed.length'),11)
  assert(!/example|方案|secret|ctrl\+a/.test(JSON.stringify(s.logs)))
  s.controller.stop();assert.equal(s.cancel,1)
  s=await session()
  s.batch({type:'computer.text',text:'TestA12!'})
  await s.frame()
  assert.equal(s.calls.map(v=>v[6]).join(''),'TestA12!');assert.equal(s.changes,0)
  for(const kind of ['deny','focus','return','stop','revoke','lock','stale','selection','monitor','cancel','modifier','clipboard','chinese','confirm','freeze']){
    s=await session(kind==='deny'?0:2,kind==='clipboard',kind==='focus')
    if(kind==='deny'||kind==='focus'){assert(s.exit && !s.calls.length);continue}
    s.batch(kind==='clipboard'||kind==='chinese'?{type:'computer.text',text:'中文'}:kind==='confirm'?{type:'computer.confirm'}:click)
    if(kind==='return')s.handler(1)
    if(kind==='stop')s.key=1
    if(kind==='revoke')s.cb=0
    if(kind==='lock')s.locked=true
    if(kind==='stale')s.profile[15]=4000
    if(kind==='selection')s.profile[14]=12
    if(kind==='monitor')s.displays.push({})
    if(kind==='cancel')s.controller.stop()
    if(kind==='modifier')s.rc=-1007
    if(kind==='clipboard')s.race=true
    if(kind==='freeze')s.time+=10000
    await s.frame();await s.frame()
    assert.equal(s.calls.length,kind==='modifier'?1:0,kind)
    assert.equal(s.cancel,1,kind)
  }
  console.log('PASS desktop bridge: 10 operations, coordinate conversion, text paths, private logs and 15 negative cases')
}
main().catch(e=>{console.error(e);process.exitCode=1})
