// The real controller and command queue run against a simulated clock and desktop.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const source=fs.readFileSync('entry/src/main/ets/pages/DesktopControl.ets','utf8').replace(/^import .*$/gm,'').replace(/^export /gm,'')
const code=ts.transpile(source,{target:ts.ScriptTarget.ES2021})
const web=fs.readFileSync('entry/src/main/resources/rawfile/cloud.html','utf8').split('<script nonce="freefall">')[1].split('</script>')[0]

async function session(gap){
  const s={time:100,wall:100,age:0,locked:false,grant:2,hot:0,next:0,calls:[],exit:''}
  const canvas={getContext:()=>new Proxy({},{get:()=>()=>{}})}
  const page=vm.createContext({document:{querySelector:()=>canvas},window:{addEventListener(){}},
    performance:{now:()=>s.time},Date:{now:()=>s.wall},crypto:{},clearInterval,clearTimeout})
  const run=script=>vm.runInContext(script,page)
  run(web)
  run(`var sky=window.sky; sequence=2;
    live={start:0,created:true,tracks:[],sharing:true,frameAt:performance.now(),frameWall:Date.now(),
      seen:new Map(),blocked:new Set(),channel:{readyState:'open',send(){}},
      opus:{currentDirection:'sendrecv'},outAudio:{readyState:'live'},audio:{state:'running',currentTime:1}}`)
  const d={id:2,width:1920,height:1080,densityPixels:1,rotation:0}
  const env=vm.createContext({
    display:{getDefaultDisplaySync:()=>d,getAllDisplays:async()=>[d]},
    screenLock:{isScreenLocked:async()=>s.locked},clock:{TimeType:{},getUptime:()=>s.time*1e6},
    setInterval(){},clearInterval(){},
    probe:{captureInfo:()=>[1,0,0,0,0,0,0,0,0,0,0,0,0,1,2,s.age],requestDesktop:()=>0,
      callback:()=>s.grant,query:()=>s.grant,desktopStopCode:()=>s.hot,parkInput:()=>0,
      desktop:()=>{s.calls.push(s.time);return 0}}
  })
  const {DesktopControl,ScreenMap}=vm.runInContext(code+'\n;({DesktopControl,ScreenMap})',env)
  const c=s.control=new DesktopControl({on(){},off(){}},new ScreenMap(d),2,()=>{},
    async script=>{if(script.startsWith('sky.next('))s.next++;return run(script)},()=>{},reason=>s.exit=reason)
  if(gap!==undefined)c.setPace(gap)
  c.configureVoice(()=>false,()=>{})
  await c.start();c.watch()
  assert(c.beginVoice(false,false))
  await c.poll()
  run(`receive(live,JSON.stringify({type:'input.accepted',client_event_id:live.pending}))
    live.voice.spoke=true
    receive(live,JSON.stringify({type:'computer.commands',updates:[1,2,3,4].map(i=>
      ({op:'ready',command_id:'c'+i,command:{type:'computer.click',x:120,y:160}}))}))`)
  s.tick=async(ms,frame=true)=>{
    s.time+=ms;s.wall+=ms
    if(frame)run('live.frameAt=performance.now();live.frameWall=Date.now()')
    c.watch();await c.poll()
  }
  await s.tick(1)
  assert.deepEqual(s.calls,[101],'first action is immediate')
  return s
}

async function main(){
  for(const gap of [undefined,0,350,700]){
    const s=await session(gap)
    if(gap){
      s.wall+=1000
      await s.tick(gap-1)
      assert.equal(s.next,1,'no command claimed early')
    }
    await s.tick(1)
    assert.deepEqual(s.calls,[101,101+(gap||1)])
    await s.tick(700,false)
    assert.equal(s.calls.length,2,'still requires a new frame')
  }
  const s=await session()
  s.control.setPace(700)
  for(const bad of [-1,NaN,200])s.control.setPace(bad)
  await s.tick(350);assert.equal(s.next,1)
  s.control.setPace(350)
  await s.tick(0);assert.equal(s.calls.length,2)
  s.control.setPace(0)
  await s.tick(1);assert.equal(s.calls.length,3)
  for(const action of ['pause','stop','hotkey','revoke','lock','stale','expired']){
    const t=await session(700)
    if(action==='pause')t.control.pauseVoice()
    if(action==='stop')t.control.stop()
    if(action==='hotkey')t.hot=1
    if(action==='revoke')t.grant=0
    if(action==='lock')t.locked=true
    if(action==='stale')t.age=2000
    if(action==='expired')t.wall+=12000
    await t.tick(100)
    assert.equal(t.next,1,action)
    if(['hotkey','revoke','lock'].includes(action))assert(t.exit,action)
    t.age=0
    await t.tick(600);await t.tick(800)
    assert.deepEqual(t.calls,[101],action)
    if(action==='expired')assert(t.exit.includes('过期'))
  }
  console.log('PASS action pacing, live changes, fresh frames, pause/stop, emergency key, grant, lock and expiry')
}
main().catch(e=>{console.error(e);process.exitCode=1})
