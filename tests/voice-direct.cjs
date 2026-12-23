// Offline test of the production one-click start, permission gates, main window
// lifecycle and fallback. No OS input, network, microphone or clipboard access.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const panel=fs.readFileSync('entry/src/main/ets/pages/SkyPanel.ets','utf8')
const part=(a,b)=>{const i=panel.indexOf(a),j=panel.indexOf(b,i+1);assert(i>=0&&j>i,a);return panel.slice(i,j)}
assert(!/confirmVoice|开启浮窗并申请授权|'confirm'/.test(panel))
assert.match(part('  startButtons(){','  landing(){'),/run:\(\)=>this\.control\('主界面',true\)/)
assert(!part('  voiceRunning(){','  linkRow(').includes('clipChoice()'))
assert(!/textCommand|demoChoice|录制本轮演示|我的录屏|文字指令/.test(panel))
const buttons=part('  startButtons(){','  landing(){')
assert(buttons.indexOf('后台运行')>buttons.indexOf('开始语音控制'))
assert(buttons.includes('this.runInBackground()'))
const code=ts.transpile('class Test{\n'+part('  private control(', '  private overControls(')
  +part('  private async prepareDesktop()', '  @State private login:')
  +part('  private finishStart(', '  private signOut()')
  +part('  private async connect()', '  private share()')
  +part('  private share()', '  @State private videoState')
  +part('  private async push(', '  @Builder\n  emblem()')
  +'}\nnew Test()',{target:ts.ScriptTarget.ES2022})
function scenario(c={}){
  const trace=[],logs=[],noop=()=>{}
  const probe={captureStart(){trace.push('share');return c.share||0},captureInfo(){return [1,0,0]},
    readCloudFrame(){return new Uint8Array([1,2])},captureStop(){trace.push('release');return 0}}
  const env={NEED:'need',INPUT_NEEDED:'input',desk:{hidden:!!c.hidden,front:async()=>trace.push('main'),update:noop},setInterval:noop,clearInterval:noop,setTimeout:noop,clearTimeout:noop,probe,
    async allowMic(){trace.push('permission');if(c.error)throw Error('permission');return c.mic??true},
    display:{getAllDisplays:async()=>[],getDefaultDisplaySync:noop},
    ScreenMap:class{issue(){return ''}verified(){return !c.share}},
    DesktopControl:class{
      constructor(w,map,id,share,js,log,end){Object.assign(this,{share,log,end})}
      setPace(){}
      setAlternatePaste(){}
      async start(){
        trace.push('request')
        this.log('desktopRequest','auth',c.request||0)
        if(c.request)this.end('auth unavailable')
      }
      async poll(){}
      stop(){trace.push('cancel')}
    },
    image:{PixelMapFormat:{RGBA_8888:1},createPixelMap:async()=>({release:noop}),createImagePacker:()=>({release:noop,packToData:async()=>[1]})},
    util:{Base64Helper:class{encodeToStringSync(){return 'AQ=='}}}
  }
  const s=vm.runInNewContext(code,env)
  const host={windowStage:{getMainWindowSync:noop}}
  const originalPoll=s.poll
  Object.assign(s,{trace,logs,refreshTray:noop,showMain:()=>trace.push('showMain'),screenState:'held',
    lease:{request:async()=>true,activate:async()=>{trace.push('resume');return true},pause:()=>trace.push('pause'),
      live:()=>true,release:noop},visible:true,pane:'home',login:'in',speech:true,desktop:true,ready:true,epoch:4,
    voiceClipboard:c.voiceClipboard??true,allowClip:false,effortNames:['low'],paceNames:['standard'],effort:0,pace:0,
    mainCtx:()=>host,getUIContext:()=>({getHostContext:()=>host}),options:{interval:()=>0},clearFeedback:noop,
    onInput:noop,onLive:noop,onShare:noop,report:noop,speakStatus:noop,syncBar:noop,readFeedback:noop,
    client:{signedIn:()=>!c.expired,cancel:noop},onLog:(...args)=>logs.push(args),stages:{ready:'ready'},
    poll(id){s.pending=originalPoll.call(s,id)},
    js:async script=>{
      if(script.startsWith('sky.connect(')){trace.push('connect');if(c.offline)throw Error('offline')}
      if(script==='sky.status()')return s.epoch+'|ready'
      if(script.startsWith('sky.piece('))return 'queued'
      return ''
    },
    bar:{excludeFromCapture:()=>c.filtered=true,recenter:async()=>{},open:async()=>{trace.push('open');if(c.inline)throw {code:201};return c.open??'float'},
      fold:async()=>{trace.push('fold');if(c.foldError)throw Error('unsupported');return c.fold??true},
      front:async()=>trace.push('front'),close:async restore=>trace.push(restore===false?'dismiss':'close')},
    bindVoice(){s.voice={active:()=>false,toggle:async value=>trace.push('mic'+value),resume:value=>trace.push('resume'+value),
      poll:async()=>{},stop:noop}},
    start:async()=>{await s.voiceLaunch();await s.pending},
    frame:async()=>{s.driver.share();if(s.sharing)await s.push(s.epoch)}
  })
  return s
}
async function trial(){
  for(const config of [{},{inline:true},{offline:true}]){
    const s=scenario({...config,hidden:true})
    s.control('快捷键',false)
    await new Promise(resolve=>setImmediate(resolve))
    if(s.driver){
      await s.frame()
      s.control('快捷键',false)
    }
    assert.equal(s.trace.at(-1),'dismiss')
    assert(!s.busy && !s.launching && !s.barMode)
    assert(!s.trace.some(t=>['front','main','showMain','fold','close'].includes(t)))
    if(config.inline)assert(!s.trace.includes('connect'))
  }
  const opened=scenario({hidden:true})
  opened.control('重新打开FRIDAY',true)
  await new Promise(resolve=>setImmediate(resolve))
  await opened.frame()
  opened.control('重新打开FRIDAY',true)
  assert.equal(opened.trace.filter(t=>t==='connect').length,1)
  opened.control('快捷键',false)
  assert.equal(opened.trace.at(-1),'dismiss')
  assert(!opened.trace.some(t=>['front','main','showMain','fold','close'].includes(t)))
  const rapid=scenario({hidden:true})
  rapid.control('快捷键',false)
  rapid.control('快捷键',false)
  await new Promise(resolve=>setImmediate(resolve))
  assert(!rapid.busy && !rapid.launching && !rapid.trace.includes('connect'))
  assert(rapid.trace.includes('dismiss'))
  console.log('PASS hotkey start/stop, rapid cancel, no main window, no invisible inline session')
  for(const allowed of [true,false]){
    const s=scenario({voiceClipboard:allowed})
    await s.start()
    assert.deepEqual(s.trace,['permission','open','resume','fold','connect','request'])
    assert.equal(s.allowClip,allowed)
    await s.handleBar('mic');assert(!s.trace.some(t=>t.startsWith('mic')))
    await s.frame();await s.push(s.epoch)
    assert.deepEqual(s.trace,['permission','open','resume','fold','connect','request','mic'+allowed])
    await s.handleBar('mic');await s.push(s.epoch)
    assert.equal(s.trace.filter(v=>v.startsWith('mic')).length,2,'subsequent frames must not reopen a muted microphone')
    await s.handleBar('resume')
    assert.deepEqual(s.trace.slice(-2),['mic'+allowed,'resume'+allowed])
    await s.handleBar('stop')
    assert(!s.allowClip&&!s.busy&&!s.sharing);assert.equal(s.trace.at(-1),'pause')
    await s.handleBar('main');assert.equal(s.trace.at(-1),'front')
    await s.start()
    assert.equal(s.trace.filter(t=>t==='fold').length,2)
    await s.handleBar('closed')
    assert(!s.busy&&!s.allowClip&&!s.barMode)
    s.go('settings');assert(s.pane==='settings' && !s.allowClip)
  }
  for(const cfg of [{expired:true},{mic:false},{error:true}]){
    const s=scenario(cfg)
    await s.start()
    assert(!s.busy&&!s.launching&&!s.allowClip&&!s.trace.includes('open'))
    if(cfg.expired)assert.equal(s.pane,'account')
  }
  for(const key of ['mic','open','fold']){
    let done
    const pending=new Promise(resolve=>done=resolve)
    const s=scenario({[key]:pending})
    const running=s.start()
    await new Promise(resolve=>setImmediate(resolve))
    await s.voiceLaunch()
    assert.equal(s.trace.filter(t=>t==='permission').length,1)
    await s.handleBar('stop')
    done(key==='open'?'float':true)
    await running
    assert(!s.busy&&!s.launching&&!s.allowClip&&!s.trace.includes('connect'))
  }
  const transient={inline:true}
  const fallback=scenario(transient)
  await fallback.start()
  assert(!fallback.trace.includes('fold')&&fallback.busy&&fallback.barMode==='inline')
  await fallback.handleBar('stop')
  transient.inline=false
  await fallback.start()
  assert.equal(fallback.barMode,'float')
  assert.equal(fallback.trace.filter(t=>t==='fold').length,1)
  for(const config of [{fold:false},{foldError:true}]){
    const s=scenario(config);await s.start()
    assert(s.busy&&s.logs.some(l=>l[0]==='voiceFold'&&l[2]===-1))
    await s.handleBar('stop')
    assert(!s.trace.includes('front'))
  }
  for(const config of [{request:3900008},{offline:true},{}]){
    const s=scenario(config);await s.start()
    if(s.driver)s.driver.end('user denied')
    assert(!s.foregroundAuth&&!s.allowClip&&!s.busy)
    assert.equal(s.trace.at(-1),'front')
  }
  for(const config of [{request:201},{share:201}]){
    const s=scenario(config);await s.start()
    if(s.driver)await s.frame()
    assert(s.foregroundAuth&&!s.busy&&!s.allowClip)
    assert.equal(s.trace.at(-1),'front')
    assert.equal(s.trace.filter(t=>t==='request').length,1)
    config.request=config.share=0;s.trace.length=0
    await s.start()
    assert.deepEqual(s.trace,['permission','resume','connect','request'])
    await s.frame();await s.push(s.epoch)
    assert.deepEqual(s.trace,['permission','resume','connect','request','mictrue','fold'])
    await s.handleBar('stop')
    s.trace.length=0
    await s.start();await s.handleBar('main');await s.frame()
    assert(!s.trace.includes('fold'),'honor user opening the main window')
  }
  console.log('PASS direct voice, clipboard isolation, one fold per session, no hidden inline controls, auth fallback, cancellation and no retry')
}
trial().catch(e=>{console.error(e);process.exitCode=1})
