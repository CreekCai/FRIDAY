// Execute the shipped desktop controller and channel parser together.
// Only the HarmonyOS, frame source and remote peer are simulated.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const source=fs.readFileSync('entry/src/main/ets/pages/DesktopControl.ets','utf8').replace(/^import .*$/gm,'').replace(/^export /gm,'')
const web=fs.readFileSync('entry/src/main/resources/rawfile/cloud.html','utf8').split('<script nonce="freefall">')[1].split('</script>')[0]
const code=ts.transpile(source+'\n'+fs.readFileSync('entry/src/main/ets/pages/VoiceSession.ets','utf8').replace(/^import .*$/gm,'').replace(/^export /gm,''),{target:ts.ScriptTarget.ES2021})
async function session(cb=2,clip=false,stay=false){
  const s={time:1000,cb,key:0,locked:false,focused:true,calls:[],logs:[],exit:'',granted:false,profile:[0,0,0],changes:0,clip:'',cancel:0}
  const d={width:3120,height:2080,rotation:0,id:2,densityPixels:1.9}
  s.displays=[d]
  const win={isFocused:()=>s.focused,on(k,v){s.handler=v},off(){}}
  const canvas={getContext:()=>new Proxy({},{get:()=>()=>{}})}
  const page=vm.createContext({document:{querySelector:()=>canvas},window:{addEventListener(){}},performance:{now:()=>s.time},
    Date:{now:()=>s.time},crypto:{},atob,clearInterval,clearTimeout,feed:[]})
  s.web=script=>vm.runInContext(script,page)
  s.web(web)
  s.web('var sky=window.sky;live={start:0,created:true,tracks:[],sharing:true,frameAt:performance.now(),frameWall:Date.now(),seen:new Map(),blocked:new Set(),channel:{readyState:"open",send(v){feed.push(JSON.parse(v))}}};sequence=2')
  const env=vm.createContext({
    Date:{now:()=>s.time},VoiceMic:class{async start(ctx,sender){s.sender=sender;return true}stop(){}level(){return 60}},
    display:{getDefaultDisplaySync:()=>d,getAllDisplays:async()=>s.displays},window:{WindowEventType:{WINDOW_ACTIVE:1}},
    screenLock:{isScreenLocked:async()=>s.locked},clock:{TimeType:{},getUptime:()=>s.time*1e6},setInterval(){},clearInterval(){},setTimeout,
    pasteboard:{createData:(mime,text)=>({text,getProperty:()=>({}),setProperty(p){assert.equal(p.shareOption,1)}}),ShareOption:{LOCALDEVICE:1},
      getSystemPasteboard:()=>({getChangeCount:()=>s.changes,setDataSync:obj=>{s.changes+=s.race?2:1;s.clip=obj.text}})},
    probe:{captureInfo:()=>s.profile,requestDesktop:()=>0,callback:()=>s.cb,query:()=>s.cb,desktopStopCode:()=>s.key,parkInput:()=>{s.cancel++;return 0},
      desktop:(...args)=>{assert(s.granted&&!s.locked&&s.cb===2&&s.cancel===0);s.calls.push(args);return s.rc||0}}
  })
  const {DesktopControl,ScreenMap,VoiceSession}=vm.runInContext(code+'\n;({DesktopControl,ScreenMap,VoiceSession})',env)
  const m=new ScreenMap(d)
  assert.equal(m.coord(1279,true),3118);assert.equal(m.coord(720,false),-1)
  const c=s.controller=new DesktopControl(win,m,2,()=>{
    s.granted=true;s.profile=[1,0,0,0,0,0,0,0,0,0,0,0,0,1,2,15]
  },async script=>s.web(script),(...args)=>s.logs.push(args),msg=>s.exit=msg)
  let idx=0; s.batch=(...commands)=>{
    page.ops=commands.map((command,i)=>({op:'ready',command_id:'cmd'+(++idx),command}))
    s.web("receive(live,JSON.stringify({type:'computer.commands',updates:ops}))")
  }
  s.frame=async()=>{s.time+=350;s.web('live.frameAt=live.frameWall=performance.now()');c.watch();await c.poll()}
  await c.start()
  assert(!s.granted);c.watch();await c.poll()
  assert(!s.calls.length)
  if(!s.granted)return s
  const v=s.v=new VoiceSession({},c,2,async script=>s.web(script),(...args)=>s.logs.push(args),m=>s.recording=m,m=>s.exit=m)
  c.configureVoice((x,y)=>x>3000,()=>v.interrupted())
  s.web("live.opus={currentDirection:'sendrecv'};live.outAudio={readyState:'live'};live.audio={state:'running',currentTime:0,createBuffer:(n,len)=>({duration:len/48000,getChannelData:()=>new Float32Array(len)}),createBufferSource:()=>({connect(){},start(){},stop(){},disconnect(){}})}")
  s.ack=async()=>{
    s.web("receive(live,JSON.stringify({type:'input.accepted',client_event_id:live.pending}))")
    await v.poll()
  }
  s.next=async()=>{
    s.focused=false
    s.time+=4000
    await s.frame()
    await s.ack()
  }
  s.sample=async()=>{
    await s.sender(Buffer.alloc(3840,66).toString('base64'))
    s.web('live.audio.currentTime+=.12')
  }
  return s
}
async function test(){
  const click={type:'computer.click',x:500,y:300}
  for(const alt of [false,true]){
    const s=await session()
    s.controller.setAlternatePaste(alt)
    await s.v.toggle(true)
    await s.next();await s.sample()
    s.batch(click,{type:'computer.text',text:'你好，FRIDAY！A12\n第二行'})
    for(let i=0;i<9;i++)await s.frame()
    assert.deepEqual(s.calls.map(a=>a[0]),['click',alt?'pasteAlt':'paste'])
    assert.equal(s.changes,1)
    assert.equal(s.clip,'你好，FRIDAY！A12\n第二行')
    assert(!JSON.stringify(s.logs).includes('第二行'))
  }
  let s=await session()
  s.web("live.opus.currentDirection='recvonly'")
  await s.v.toggle(false)
  for(let i=0;i<36;i++)await s.frame()
  assert(s.logs.some(r=>r[0]==='voiceRetry'&&r[2]===9))
  assert(!s.recording&&!s.exit&&!s.cancel&&!s.controller.voiceTurn()&&!s.calls.length)
  assert(!s.web('live.desk'))
  s.web("live.opus.currentDirection='sendonly'")
  await s.v.toggle(false)
  await s.frame();await s.ack();await s.sample()
  assert(s.v.confirmed()&&s.recording&&!s.cancel)
  assert.equal(s.web('feed.length'),1)
  s=await session()
  s.web("live.opus={sender:{track:live.outAudio},mid:'1'}")
  assert.equal(s.web('sky.gate(2,1)'),'11|-1|1')
  s.web("live.pc={signalingState:'stable',currentRemoteDescription:{sdp:'v=0\\r\\nm=audio 9 RTP/AVP 111\\r\\na=mid:1\\r\\na=sendonly\\r\\n'}}")
  assert.equal(s.web('sky.gate(2,1)'),'12|-1|1')
  s.web("live.pc.currentRemoteDescription.sdp=live.pc.currentRemoteDescription.sdp.replace('sendonly','recvonly');live.sharing=false")
  await s.v.toggle(false);await s.frame();await s.ack();await s.sample()
  assert(s.v.confirmed()&&s.web('live.desk.waiting'))
  s.batch(click);await s.frame()
  assert(!s.calls.length)
  s.web('live.sharing=true')
  await s.frame();await s.ack();await s.frame()
  assert(!s.calls.length&&!s.exit)
  s.batch(click);await s.frame();assert.equal(s.calls.length,1)
  s=await session();await s.v.toggle(false);await s.frame()
  const old=s.web('live.pending')
  for(let i=0;i<90;i++){await s.frame();await s.v.poll()}
  assert(s.logs.some(r=>r[0]==='voiceRetry'&&r[2]===15))
  assert(!s.recording&&!s.exit&&!s.cancel)
  await s.v.toggle(false);await s.frame()
  s.web("receive(live,JSON.stringify({type:'input.accepted',client_event_id:'"+old+"'}))")
  await s.v.poll();assert(!s.v.confirmed())
  await s.ack();assert(s.v.confirmed())
  s=await session()
  s.web("live.audio.state='suspended'")
  await s.v.toggle(false);await s.frame()
  assert(!s.web('live.desk')&&s.recording)
  s.web("live.audio.state='running'")
  await s.frame();await s.ack();assert(s.v.confirmed())
  console.log('PASS delayed audio, direction fallback, screen hold, timeout, same-session retry, late ACK isolation')
  s=await session()
  const d=s.displays[0]
  s.displays=[{id:4,sourceMode:2},{id:5,alive:false},{...d,densityPixels:1.90000001}]
  await s.v.toggle(false);await s.frame();await s.ack();await s.sample()
  s.batch(click);await s.frame()
  assert.equal(s.calls.length,1)
  s.displays.push({id:6,sourceMode:3,alive:true})
  s.batch(click);await s.frame()
  assert(s.web('live.desk.waiting')&&s.calls.length===1)
  s.displays=[{...d,width:1920}]
  await s.frame();assert(s.web('live.desk.waiting'))
  s.displays=[d];s.controller.markFrame('等待首帧解码')
  await s.frame();assert(s.web('live.desk.waiting'))
  s.controller.markFrame('');await s.frame();await s.ack();await s.frame()
  assert.equal(s.calls.length,1)
  console.log('PASS mirrored, inactive and scaled displays, extension, changed dimensions, decoder hold and no replay')
  s=await session()
  const v=s.v
  await v.toggle(false)
  await s.sample()
  assert.equal(s.web('live.voice'),undefined)
  await s.next()
  await s.sample()
  s.batch(click,click,click)
  await s.frame()
  assert.equal(s.calls.length,1)
  v.interrupt()
  assert(!s.recording && v.canContinue())
  const retired=s.sender
  await s.frame()
  assert.equal(s.calls.length,1)
  v.resume(false)
  await s.next()
  await s.frame()
  assert.equal(s.calls.length,1)
  assert(!v.listening())
  s.batch(click)
  await s.frame()
  assert.equal(s.calls.length,2)
  await v.toggle(false)
  await s.sample()
  assert(v.listening())
  await v.toggle(false)
  assert(!v.listening() && !v.isPaused())
  v.interrupt()
  await v.toggle(false)
  await s.next()
  await retired('not current audio')
  assert(!s.web('live.voice.spoke'))
  await s.sample()
  s.batch(click)
  await s.frame()
  assert.equal(s.calls.length,3)
  s.focused=true;s.handler(1)
  assert(s.recording && !v.isPaused())
  await s.frame()
  s.batch(click);await s.frame()
  assert.equal(s.calls.length,4)
  assert.equal(s.exit,'')
  assert(!JSON.stringify(s.logs).includes('QkJCQ'))
  v.stop();s.controller.stop()
  assert.equal(s.cancel,1)
  s=await session()
  await s.v.toggle(false)
  s.v.interrupt()
  await s.frame()
  assert(!s.v.canContinue()&&!s.recording)
  await s.v.toggle(false)
  await s.next();await s.sample()
  s.batch({...click,x:1279})
  await s.frame();assert(!s.calls.length);assert(s.recording && !s.exit && s.logs.some(l=>l[1].includes('浮窗')))
  s=await session()
  await s.v.toggle(false)
  await s.next();await s.sample()
  s.batch(click)
  const pending=s.frame()
  s.v.interrupt()
  await pending
  assert.equal(s.calls.length,0)
  assert.equal(s.exit,'')
  s=await session()
  await s.v.toggle(false)
  await s.frame();await s.ack()
  await s.sample()
  assert(s.focused)
  s.batch(click,{type:'computer.press',key:'home'},{type:'computer.text',text:'7'})
  for(let i=0;i<36;i++){await s.frame();await s.v.poll()}
  assert(s.recording && !s.exit && s.web('live.voice.spoke'))
  assert.deepEqual(s.calls.map(a=>a[0]),['click','key','char'])
  assert(!s.logs.some(r=>r[0]==='voiceWait'))
  s.calls.length=0
  s.profile[15]=3000
  for(let i=0;i<10;i++){s.batch(click);await s.frame()}
  assert(s.recording && !s.exit && !s.calls.length)
  s.profile[15]=20
  await s.frame();await s.ack();await s.frame()
  assert.equal(s.calls.length,0)
  s.batch(click);await s.frame()
  assert.equal(s.calls.length,1)
  s.profile[13]=-1;s.profile[2]=-119
  await s.frame()
  assert(s.exit.includes('隐私保护') && s.cancel===1)
  for(const op of [{type:'computer.scroll',x:1279,y:100,dy:120},{type:'computer.drag',from:{x:1200,y:60},to:{x:1279,y:200}},{type:'computer.move',x:1279,y:12}]){
    s=await session();await s.v.toggle(false);await s.frame();await s.ack();await s.sample()
    s.batch(op);await s.frame()
    assert(!s.calls.length && s.recording && s.logs.some(r=>r[1].includes('浮窗')))
  }
  // Run actual pointer dispatch, channel validity and the three-layer host.
  const hostSrc=fs.readFileSync('entry/src/main/ets/pages/FloatHost.ets','utf8')
    .replace(/^import .*$/gm,'').replace(/^export /gm,'')
  const Host=vm.runInNewContext(ts.transpile(hostSrc+'\nFloatHost',{target:ts.ScriptTarget.ES2021}),
    {setTimeout,clearTimeout,probe:{excludeFloatWindows:()=>0}})
  async function through(mode='',op={type:'computer.click',x:1279,y:100}){
    const t=await session()
    await t.v.toggle(false);await t.frame();await t.ack();await t.sample()
    const host=Host.current=new Host(),events=[]
    host.visible=true
    const layers=[1,2,3].map(id=>({
      touchable:true,
      getGlobalRect:()=>({left:3001,top:0,width:119,height:2080}),
      getWindowProperties(){return {id,touchable:this.touchable}},
      async setWindowTouchable(value){
        events.push([id,value])
        if(id===2 && !value && mode==='deny')throw Error('denied')
        if(id===2 && !value && mode==='ignored')return
        if(id===2 && value && mode==='restore')throw Error('restore failed')
        this.touchable=value
        if(id===1 && !value && mode==='hotkey')t.key=1
        if(id===1 && !value && mode==='pause')t.controller.pauseVoice()
        if(id===1 && !value && mode==='lock')t.locked=true
      }
    }))
    ;[host.anchor,host.panel,host.popup]=layers
    host.closed=()=>{host.visible=false}
    if(mode!=='unfiltered')host.excludeFromCapture()
    if(mode==='menu')host.notice.menu=true
    if(mode==='nokey')t.key=-2
    if(mode==='inputFailure')t.rc=-1007
    t.controller.configureVoice((x,y)=>host.contains(x,y),()=>t.v.interrupted(),send=>
      host.passPointer(async ready=>{
        assert(layers.every(layer=>!layer.touchable))
        if(mode==='uncertain')throw Error('unknown input state')
        return send(ready)
      }))
    t.batch(op);await t.frame()
    if(mode!=='restore')assert(layers.every(layer=>layer.touchable),mode)
    else assert(!host.visible)
    if(mode==='hotkey'){t.controller.watch();assert.equal(t.cancel,1)}
    if(mode==='uncertain')assert(t.exit.includes('结果未确认') && t.cancel===1)
    if(['uncertain','deny','ignored','menu','hotkey','pause','lock','nokey','unfiltered'].includes(mode)){
      assert.equal(t.calls.length,0,mode)
    }else assert.equal(t.calls.length,1,mode)
    if(['menu','nokey','unfiltered','outside'].includes(mode))assert(!events.length)
    if(!mode)assert.deepEqual(events,[[3,false],[2,false],[1,false],[1,true],[2,true],[3,true]])
  }
  await through()
  await through('outside',click)
  await through('',{type:'computer.drag',from:{x:1100,y:60},to:{x:1279,y:200}})
  await through('',{type:'computer.scroll',x:1279,y:100,dy:120})
  await through('',{type:'computer.move',x:1279,y:12})
  for(const mode of ['deny','ignored','menu','hotkey','pause','lock','nokey','unfiltered','inputFailure','restore','uncertain'])await through(mode)
  console.log('PASS one-action passthrough, layers restored, hotkey, pause, lock, refusal, menu and input failure')
  console.log('PASS voice from focused main, reactivation, overlay click/move/drag/scroll guards')
  console.log('PASS speak first for 12s, stale frame wait, fresh command only, protected display stops')
  console.log('PASS voice integration: mic gate, mute/unmute, interrupt race, explicit continue without mic, replacement, focus, overlay exclusion, stale audio and privacy')
}
test().catch(e=>{console.error(e);process.exitCode=1})
