// Offline simulation of production controllers. Does not open a real picker.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=name=>fs.readFileSync('entry/src/main/ets/'+name+'.ets','utf8').replace(/\r/g,'')
function run(source,ctx){
  const code=source.replace(/^import .*$/gm,'').replace(/^export (default )?/gm,'')
  return vm.runInNewContext(ts.transpile(code,{target:ts.ScriptTarget.ES2022}),ctx)
}
const tick=()=>new Promise(r=>setImmediate(r))
async function capture(){
  let cancel=0,starts=0,stops=0,locked=false,deny=false,fail=false,empty=false,watch,video=[]
  const history=[],changes=[]
  let requests=0,grant=2,period=0
  const probe={prepareInput(){requests++;return 0},query:()=>grant,callback:()=>grant,cancel:()=>0,prepareScreen(w,h,id,prime){
    assert.deepEqual([w,h,id],[3120,2080,1]);starts++
    video=[1,0,0,0,0,0,0,0,0,0,0,0,0,1,1,prime?-1:0,+prime,1,0]
    if(deny)video[1]=2
    return 0
  },holdScreen(paused){
    changes.push(paused);video[16]=+paused;video[15]=paused||empty?-1:0
    return fail?-122:0
  },captureInfo:()=>video,captureStop(){stops++;video[0]=0;return 0}}
  const d={id:1,width:3120,height:2080,rotation:0}
  const context={display:{getDefaultDisplaySync:()=>d,getAllDisplays:async()=>[d]},probe,screenLock:{isScreenLocked:async()=>locked},
    clearInterval:()=>{watch=undefined},setInterval:(f,ms)=>{watch=f;period=ms;return 1},setTimeout}
  const {ScreenLease,HELD,LIVE,NEED}=run(src('pages/DesktopControl')+'\n'+src('pages/ScreenLease')+'\n;({ScreenLease,HELD,LIVE,NEED})',context)
  const lease=new ScreenLease((status,rc)=>history.push([status,rc]),()=>cancel++)
  assert(!lease.readyForReopen())
  const first=lease.request(true)
  assert.equal(first,lease.request(false))
  assert(await first);assert.equal(starts,1);assert.equal(history.at(-1)[0],HELD)
  assert(lease.readyForReopen())
  assert.equal(period,30000)
  const historySize=history.length
  // 24 hours of simulated idle ticks, no real-world power measurement.
  for(let n=0;n<86400000/period;n++)watch()
  assert.equal(history.length,historySize)
  assert.equal(video[4],0);assert.equal(video[5],0)
  assert.equal(starts,1);assert.equal(requests,1)
  assert.deepEqual(changes,[]);assert(!lease.live());assert.equal(stops,0)
  for(let n=0;n<3;n++){
    assert(await lease.request(false));assert(await lease.activate());assert(lease.live())
    assert.equal(period,400)
    assert.equal(history.at(-1)[0],LIVE);lease.pause();assert.equal(history.at(-1)[0],HELD)
    assert.equal(period,30000)
  }
  assert.deepEqual(changes,[false,true,false,true,false,true]);assert.equal(starts,1)
  assert.equal(requests,1)
  grant=0;assert(!lease.readyForReopen());watch();assert.equal(history.at(-1)[0],'采屏暂停 · 需授权桌面控制')
  assert(!await lease.request(false));assert.equal(starts,1)
  grant=2;assert(await lease.request(false));assert.equal(starts,1);assert.equal(requests,3)
  fail=true
  assert(!await lease.activate());assert.equal(history.at(-1)[0],NEED);assert.equal(starts,1)
  fail=false;deny=true
  assert(!await lease.request(false));assert(!await lease.activate());assert.equal(starts,2)
  deny=false
  assert(await lease.request(false));assert(await lease.activate());video[0]=0;watch()
  assert.equal(cancel,1);assert(!lease.live())
  locked=true;assert(!await lease.request(false));assert.equal(starts,3)
  locked=false
  const pending=lease.request(true);lease.release()
  assert(!await pending);assert.equal(starts,3)
  assert(await lease.request(true));empty=true
  const waking=lease.activate();await tick();lease.pause()
  assert(!await waking);assert(!lease.live());assert.equal(history.at(-1)[0],HELD)
  fail=true;empty=false;assert(!await lease.activate())
  assert.equal(history.at(-1)[0],NEED)
  fail=false;locked=undefined
  assert(!await lease.request(true));assert.equal(history.at(-1)[0],NEED)
  locked=false;assert(await lease.request(true));empty=true
  const retired=watch
  const resumed=lease.activate();await tick()
  grant=0;video[15]=0
  assert(!await resumed);assert.equal(history.at(-1)[0],NEED)
  grant=2;empty=false
  const next=lease.request(true)
  retired()
  assert(await next);assert.equal(history.at(-1)[0],HELD)
  assert(await lease.activate());grant=0
  assert(!await lease.request(false));assert(!lease.live());assert.equal(history.at(-1)[0],NEED)
  const getDisplay=context.display.getDefaultDisplaySync
  context.display.getDefaultDisplaySync=()=>{throw Error('temporarily unavailable')}
  assert(!await lease.request(true))
  context.display.getDefaultDisplaySync=getDisplay;grant=2
  assert(await lease.request(true));assert(lease.readyForReopen())
  lease.release()
  console.log('PASS unknown lock state, delayed old observer and revocation before first fresh frame or grant reuse')
  console.log('PASS picker coalescing, idle, reuse, rejection, lock, revocation, cancellation, failure')
}
async function background(){
  const s=src('pages/SkyPanel')
  const desk=run(src('Desktop')+'\ndesk',{setTimeout,clearTimeout})
  const events=[]
  const ctx={abilityInfo:{name:'WorkspaceAbility'},hideAbility:async()=>events.push('hide'),showAbility:async()=>events.push('show'),
    windowStage:{getMainWindowSync:()=>({minimize:async()=>events.push('minimize'),restore:async()=>events.push('restore'),isFocused:()=>true})}}
  desk.attach(ctx,()=>{});desk.ready=true
  const panel=run('class Panel{'+s.slice(s.indexOf('  private setupDesktop('),s.indexOf('  private control('))+'}\nnew Panel()',
    {desk,keys:['ctrl'],HELD:'held',INPUT_NEEDED:'partial',setTimeout,clearTimeout})
  let resolve
  Object.assign(panel,{epoch:1,pane:'home',visible:true,refreshTray(){},onLog(){},
    lease:{request(prime){assert.equal(prime,true);events.push('prime');return new Promise(r=>resolve=r)}}})
  panel.setupDesktop();panel.setupDesktop()
  assert.deepEqual(events,[])
  assert(s.includes('run:()=>this.runInBackground()'))
  const first=panel.runInBackground()
  await panel.runInBackground()
  assert.deepEqual(events,['prime'])
  resolve(false);await first;assert(!desk.hidden && !panel.parking && panel.launchWarning)
  const second=panel.runInBackground();panel.screenState='held';resolve(true);await second
  assert.deepEqual(events,['prime','prime','hide'])
  await desk.front();assert(!desk.hidden)
  const third=panel.runInBackground();panel.pane='settings';resolve(true);await third
  assert(!desk.hidden)
  panel.pane='home';ctx.hideAbility=async()=>{throw Error()}
  const fourth=panel.runInBackground();resolve(true);await fourth
  assert.equal(events.at(-1),'minimize')
  await desk.front();assert.equal(events.at(-1),'restore')
  let released=0;panel.lease.release=()=>released++
  const old=panel.runInBackground(),oldReply=resolve
  panel.cancelParking('cancel');assert(!panel.parking && released===1)
  const latest=panel.runInBackground()
  oldReply(true);await old
  assert(panel.parking && !desk.hidden)
  resolve(false);await latest;assert(!panel.parking)
  console.log('PASS idle startup, explicit standby, double-click, refusal, tray, stay in settings and minimize fallback')
}
async function actions(){
  const calls=[],bindings=[]
  const timers={setTimeout,clearTimeout}
  const desk=run(src('Desktop')+'\ndesk',{...timers,KeyCode:{KEYCODE_SPACE:2050,KEYCODE_Y:2041},inputConsumer:{
    on:(name,opt,cb)=>{assert.equal(opt.isRepeat,false);if(opt.finalKey===2041)throw {code:4200003};bindings.push(cb)},
    off:()=>bindings.pop()
  }})
  desk.command('托盘',false);desk.command('托盘',false)
  assert.equal(desk.pending,'')
  desk.command('托盘',false)
  const s=src('pages/SkyPanel')
  const panel=run('class Panel{'+s.slice(s.indexOf('  private control('),s.indexOf('  private async authorize('))+'}\nnew Panel()',{desk})
  Object.assign(panel,{client:{signedIn:()=>true},showMain(){},onLog(){},login:'in',pane:'home',voiceLaunch(){this.launching=true;calls.push('start')},
    disconnect(){this.launching=this.busy=false;calls.push('stop')}})
  assert(desk.bind((...args)=>panel.control(...args)))
  desk.store={putSync(){},flushSync(){}}
  desk.deliver();desk.deliver()
  desk.command('主界面',true)
  assert.deepEqual(calls,['start'])
  desk.setShortcut(true);desk.choose(1)
  assert.match(desk.warning,/已占用/);assert.equal(bindings.length,1)
  bindings[0]();bindings[0]();panel.busy=true;panel.launching=false
  desk.command('主界面',true)
  desk.click({data:{menuCode:'toggle'}})
  assert.deepEqual(calls,['start','stop','start','stop'])
  console.log('PASS hotkey conflict/hold option, start-only, connecting cancel, tray stop')
}
async function menuRetries(){
  const timers=new Map(),pending=[]
  let id=0
  const desk=run(src('Desktop')+'\ndesk',{
    setTimeout:fn=>{timers.set(++id,fn);return id},clearTimeout:key=>timers.delete(key),
    tray:{updateStatusBarMenu:(ctx,menu,fn)=>pending.push(fn),updateStatusBarHoverTips:async()=>{}}
  })
  desk.attach({},()=>{});desk.ready=true
  const fire=()=>{const fn=timers.get(id);timers.delete(id);fn()}
  desk.update('connecting','cancel');fire()
  desk.update('ready','start')
  pending.shift()({code:1})
  assert.equal(timers.size,1)
  fire();desk.dispose()
  pending.shift()({code:1})
  desk.update('stale','start')
  assert.equal(timers.size,0)
  console.log('PASS late tray replies cannot override a newer update or restart timers after exit')
}
async function singlePackage(){
  const trace=[]
  const desk=run(src('Desktop')+'\ndesk',{setTimeout,clearTimeout})
  const ctx={abilityInfo:{name:'WorkspaceAbility'},hideAbility:async()=>{},showAbility:async()=>trace.push('show')}
  const s=src('pages/SkyPanel')
  const panel=run('class Panel{'+s.slice(s.indexOf('  private setupDesktop('),s.indexOf('  private async authorize('))+'}\nnew Panel()',
    {desk,keys:['ctrl']})
  const param={launchReason:1}
  const home={action:'ohos.want.action.home',parameters:{'ohos.aafwk.param.callerToken':123}}
  const Receiver=run(src('EntryAbility')+'\nEntryAbility',{Workspace:class{},desk,AbilityConstant:{LaunchReason:{START_ABILITY:1}},
    abilityAccessCtrl:{GrantStatus:{PERMISSION_GRANTED:0},createAtManager:()=>({checkAccessTokenSync:t=>t===123?0:-1})}})
  const cold=new Receiver()
  cold.onCreate(home,param);assert(!cold.forwarded)
  desk.attach(ctx,()=>{});desk.ready=true
  let held=false
  Object.assign(panel,{visible:true,pane:'home',login:'in',client:{signedIn:()=>true},lease:{readyForReopen:()=>held},
    onLog(){},refreshTray(){},voiceLaunch(){trace.push('start');this.launching=true}})
  panel.setupDesktop()
  const warm=new Receiver()
  warm.context={terminateSelf:async()=>{}}
  await desk.background()
  warm.onCreate(home,param);await warm.route({})
  assert.deepEqual(trace,['show'])
  held=true
  assert(!desk.onReopen())
  await desk.background()
  for(const want of [{},{...home,uri:'abc'},{...home,deviceId:'remote'},{...home,action:'com.creekcai.friday.SHOW_MAIN'},
    {...home,parameters:{'ohos.aafwk.param.callerToken':42}},
    {...home,parameters:{'ohos.aafwk.param.callerToken':[123]}},
    {...home,parameters:{...home.parameters,'ohos.ability.params.abilityRecoveryRestart':true}},
    {...home,action:'third.party.start'}]){
    warm.onCreate(want,param);assert(!warm.forwarded)
  }
  warm.onCreate(home,{launchReason:4});assert(!warm.forwarded)
  warm.onCreate({...home,parameters:{'ohos.aafwk.param.callerToken':'123'}},param);await warm.route({})
  assert(warm.forwarded && panel.floatingSession)
  warm.onNewWant(home,param);panel.busy=true;panel.launching=false;warm.onNewWant(home,param)
  assert.deepEqual(trace,['show','start'])
  desk.show();await tick();assert.deepEqual(trace,['show','start','show'])
  assert(!desk.parked)
  panel.busy=false;await desk.background();warm.onNewWant(home,param)
  assert.deepEqual(trace,['show','start','show','start'])
  desk.unbind();assert(!desk.onReopen)
  console.log('PASS FRIDAY cold, unready, tray, trusted reopen, duplicate, new want, notification and untrusted sources')
}
capture().then(background).then(actions).then(menuRetries).then(singlePackage).catch(e=>{console.error(e);process.exitCode=1})
