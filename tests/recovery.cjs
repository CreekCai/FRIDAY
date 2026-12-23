// Deterministic simulated capture, OS grants, clock and PC. This runs the
// shipped voice, screen, input, ArkUI coordination and browser recovery code.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const read=n=>fs.readFileSync('entry/src/main/ets/pages/'+n+'.ets','utf8').replace(/^import .*$/gm,'').replace(/^export /gm,'')
const panel=read('SkyPanel')
const part=(a,b)=>panel.slice(panel.indexOf(a),panel.indexOf(b,panel.indexOf(a)+1))
const host=ts.transpile(['DesktopControl','VoiceSession','ScreenLease'].map(read).join('\n')+
  '\nclass Panel{'+part('  private async recover(','  private share(')+
  part('  private finishStart(','  private signOut(')+part('  private async push(','  private go(')+
  '}\n;({DesktopControl,VoiceSession,ScreenMap,ScreenLease,Panel})',{target:ts.ScriptTarget.ES2022})
const web=fs.readFileSync('entry/src/main/resources/rawfile/cloud.html','utf8').split('<script nonce="freefall">')[1].split('</script>')[0]
async function scenario(){
  const s={tick:10000,grant:2,key:0,started:0,stops:0,revokes:0,frames:0,sent:[],actions:[],delayed:[],
    screen:[1,0,0,0,0,0,0,0,0,0,0,0,0,1,2,10,0,1,0,21,3,1920,1080,15],timers:new Map(),serial:0}
  const noop=()=>{},clock={now:()=>s.tick}
  const timers={setInterval:noop,clearInterval:noop,setTimeout(f,ms){s.timers.set(++s.serial,{f,ms});return s.serial},clearTimeout:i=>s.timers.delete(i)}
  const canvas={getContext:()=>new Proxy({drawImage(){s.frames++}},{get:(o,p)=>o[p]||noop})}
  const page=vm.createContext({...timers,document:{querySelector:()=>canvas},window:{addEventListener:noop},
    performance:clock,Date:clock,crypto:{},atob,s,Image:class{
      width=1280;height=720
      set src(v){if(s.delay)s.delayed.push(()=>this.onload());else this.onload()}
    }})
  const run=s.run=code=>vm.runInContext(code,page)
  run(web)
  run(`var sky=window.sky;sequence=4;
    live={start:0,created:true,tracks:[],sharing:true,frameAt:performance.now(),frameWall:Date.now(),
      seen:new Map(),blocked:new Set(),channel:{readyState:'open',send(m){s.sent.push(JSON.parse(m))}},
      pc:{connectionState:'connected',iceConnectionState:'completed',close(){}},
      video:{readyState:'live',enabled:true},outAudio:{readyState:'live'},opus:{currentDirection:'sendrecv'},
      audio:{state:'running',currentTime:10,close:async()=>{},createBuffer:(n,length)=>({duration:length/48000,getChannelData:()=>new Float32Array(length)}),
        createBufferSource:()=>({connect(){},start(){},disconnect(){},stop(){}})}}`)
  const display=s.display={id:2,width:1920,height:1080,densityPixels:1,rotation:0}
  const probe={captureInfo:()=>s.screen.slice(),query:()=>s.grant,callback:()=>s.grant,prepareScreen(){s.started++;return 0},
    prepareInput:()=>0,requestDesktop:()=>0,parkInput:()=>0,desktopStopCode:()=>s.key,
    readCloudFrame:()=>new Uint8Array([1]),captureStop(){s.stops++;s.screen[0]=0;return 0},
    cancel(){s.revokes++;return 0},desktop(...args){s.actions.push(args);return 0}}
  const env=vm.createContext({...timers,probe,Date:clock,clock:{getUptime:()=>s.tick*1e6,TimeType:{}},
    display:{getDefaultDisplaySync:()=>display,getAllDisplays:async()=>s.monitors||[display]},
    screenLock:{isScreenLocked:async()=>!!s.locked},VoiceMic:class{async start(ctx,send){s.send=send;return true}stop(){}level(){return 15}},
    image:{PixelMapFormat:{RGBA_8888:0},createPixelMap:async()=>({release:noop}),createImagePacker:()=>({release:noop,packToData:async()=>[1]})},
    util:{Base64Helper:class{encodeToStringSync(){return 'AQ=='}}}})
  const {DesktopControl,VoiceSession,ScreenMap,ScreenLease,Panel}=vm.runInContext(host,env)
  const context=s.panel=new Panel()
  const lease=s.lease=new ScreenLease(noop,()=>context.disconnect('revoked'))
  assert(await lease.request(false));assert(await lease.activate())
  const map=new ScreenMap(display),js=async code=>run(code)
  const fail=msg=>context.disconnect(msg,0,true)
  const driver=s.driver=new DesktopControl({on:noop,off:noop},map,4,noop,js,noop,fail)
  const voice=s.voice=new VoiceSession({},driver,4,js,noop,on=>s.mic=on,fail)
  driver.configureVoice(()=>false,()=>voice.interrupted())
  const output=new Proxy({interrupt(){s.speechOff=true}},{get:(o,k)=>o[k]||noop})
  Object.assign(context,{desktop:true,speech:true,busy:true,epoch:4,connected:true,published:true,sharing:true,visible:true,
    map,driver,voice,lease,js,output,refreshTray:noop,clearFeedback:noop,onLog:noop,onLive:noop,onShare:noop,
    speakStatus:msg=>s.status=msg,client:{signedIn:()=>true,cancel:noop},report:msg=>s.report=msg,
    stages:{lost:'中断',blocked:'安全阻止',recoveryTimeout:'超时',unverified:'请重新开始'},readFeedback:async(id,close)=>{if(close)run('sky.stopIfCurrent('+(id-1)+')')}})
  await driver.start();driver.watch()
  s.ack=async()=>{run("receive(live,JSON.stringify({type:'input.accepted',client_event_id:live.pending}))");await voice.poll()}
  s.speak=async()=>{await s.send(Buffer.alloc(3840,52).toString('base64'));run('live.audio.currentTime+=1')}
  s.cmd=(id,capture,op='ready')=>{
    page.update={op,command_id:id,input_video_capture_ntp_ms:capture,command:{type:'computer.click',x:30,y:30}}
    run("receive(live,JSON.stringify({type:'computer.commands',updates:[update]}))")
  }
  s.net=state=>run("live.pc.connectionState='"+state+"';transportChanged(live)")
  s.poll=async(ms=150)=>{s.tick+=ms;await context.poll(4)}
  await voice.toggle(false);await driver.poll();await s.ack();await s.speak()
  s.tick+=40;run('live.frameAt=live.frameWall=performance.now()')
  assert(s.mic&&voice.confirmed()&&run('canAct(live)'))
  return s
}

async function recovery(){
  const s=await scenario(),run=s.run
  s.cmd('uncertain');s.cmd('queued');s.cmd('split',undefined,'begin')
  const old=JSON.parse(run('sky.next(4)'))
  assert.equal(run('sky.valid(4,'+old.seq+')'),'yes')
  s.delay=true
  assert.equal(run("sky.piece(4,0,'AQ==',true,0)"),'queued')
  s.net('disconnected')
  assert.equal(run('sky.status()'),'4|recovering')
  assert.equal(run("sky.mic(4,1,'AQ==')"),'wait')
  assert.equal(run('sky.next(4)'),'')
  assert.equal(run('sky.valid(4,'+old.seq+')'),'no')
  assert.equal(run('sky.finish(4,'+old.seq+',true)'),'no')
  assert(!run('live.outAudio.enabled||live.video.enabled'))
  assert.equal(run('sky.recover(3)'),'stop')
  s.delayed[0]();s.delay=false
  assert.equal(s.frames,0)
  s.cmd('interrupted')
  await s.poll()
  assert(s.panel.recovering&&s.speechOff&&!s.mic&&!s.voice.canContinue()&&s.voice.isPaused())
  assert.equal(s.status,'连接恢复中')
  s.net('connected');await s.poll()
  const prior=run('live.recovery.ticket')
  assert(prior>0)
  s.net('disconnected');s.net('connected');await s.poll()
  assert(prior<run('live.recovery.ticket'))
  assert.equal(run("sky.piece(4,0,'AQ==',true,0,"+prior+")"),'busy')
  assert.equal(run("sky.piece(4,0,'AQ==',true,1000,live.recovery.ticket)"),'busy')
  assert.equal(s.frames,0)
  await s.poll();assert.equal(s.frames,1)
  const stats=()=>run("live.statsAt=performance.now();live.framesSent=(live.framesSent||0)+1")
  await s.poll();stats();await s.poll();assert(s.panel.recovering)
  stats();await s.poll()
  assert(!s.panel.recovering&&s.panel.connected&&!s.mic&&s.status.includes('新任务'))
  assert.equal(s.started,1);assert.equal(s.revokes,0)
  assert.equal(run('sky.resume(4,2,true)'),'no')
  await s.voice.toggle(false);await s.driver.poll()
  s.cmd('unacknowledged')
  await s.ack();s.cmd('silence')
  await s.speak()
  s.tick+=30;run('live.frameAt=live.frameWall=performance.now()')
  for(const id of ['uncertain','queued','split','interrupted','unacknowledged','silence'])s.cmd(id)
  s.cmd('stale',2208988800000+s.tick-10000)
  assert.equal(run('sky.next(4)'),'')
  assert(!s.sent.flatMap(e=>e.results||[]).some(r=>r.command_id==='uncertain'))
  s.cmd('fresh',2208988800000+s.tick)
  await s.driver.poll()
  assert.equal(s.actions.length,1)
  assert.equal(s.actions[0][0],'click')
  assert.equal(s.sent.at(-1).results[0].command_id,'fresh')
  s.cmd('unknown-late-without-timestamp')
  assert.equal(run('sky.status()'),'4|unverified')
  await s.poll()
  assert.equal(s.actions.length,1)
  assert.equal(s.panel.launchWarning,'请重新开始')
  assert.equal(s.revokes,1);assert.equal(s.stops,1)
  console.log('PASS same peer, repeated network loss, late frames, unknown action outcomes, new turn and no replay')
}
async function guards(){
  for(const end of ['lost','blocked','grant']){
    const s=await scenario()
    if(end==='lost')s.net('failed')
    if(end==='blocked')s.run("receive(live,JSON.stringify({type:'computer.safety.finished',outcome:'blocked'}))")
    if(end==='grant'){s.grant=0;s.driver.watch()}
    if(s.panel.busy)await s.poll()
    assert(!s.panel.busy&&!s.mic&&!s.frames&&!s.actions.length,end)
    assert.equal(s.stops,1,end);assert.equal(s.revokes,1,end)
  }
  console.log('PASS permanent peer failure, safety block and revoked grant immediately release the live session')
  for(const fault of ['lock','grant','hidden','system','screen','mirror','capture','cycle','size','display','failure','stop','expired','wait']){
    const s=await scenario()
    s.screen[15]=1700
    await s.panel.push(4)
    assert(s.panel.recovering&&s.voice.isPaused()&&!s.mic)
    if(fault==='lock')s.locked=true
    if(fault==='grant')s.grant=0
    if(fault==='hidden')s.screen[2]=-119
    if(fault==='system')s.screen[0]=0
    if(fault==='screen')s.display.id++
    if(fault==='mirror')s.monitors=[s.display,{id:7,sourceMode:3}]
    if(fault==='capture')s.screen[19]++
    if(fault==='cycle')s.screen[20]++
    if(fault==='size')s.screen[21]++
    if(fault==='display')s.display.width++
    if(fault==='failure')s.net('failed')
    if(fault==='expired'){
      for(let i=0;i<49;i++)await s.poll(200)
      s.net('disconnected');s.net('connected')
      await s.poll(100)
      assert(s.panel.recovering)
    }
    if(fault==='wait')s.timers.get(s.panel.recoveryLimit).f()
    if(fault==='stop')s.panel.disconnect('手动停止')
    if(s.panel.busy)await s.poll()
    assert(!s.panel.busy&&!s.panel.recovering&&!s.mic,fault)
    assert.equal(s.stops,1,fault);assert.equal(s.revokes,1,fault)
    assert.equal(s.started,1,fault);assert.equal(s.actions.length,0,fault)
    assert.equal(s.run('live'),null,fault)
  }
  const s=await scenario()
  s.net('disconnected');await s.poll()
  s.net('connected')
  let resume
  s.lease.recoveryAllowed=()=>new Promise(done=>resume=done)
  const pending=s.poll()
  await new Promise(done=>setImmediate(done))
  s.panel.disconnect('手动停止');resume(true);await pending
  assert(!s.panel.busy&&!s.frames&&!s.mic&&s.stops===1&&s.revokes===1)
  console.log('PASS bounded timeout, delayed check, stop, lock, privacy, input revocation, session and display changes')
}
recovery().then(guards).catch(e=>{console.error(e);process.exitCode=1})
