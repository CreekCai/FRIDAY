// Offline test for VoiceMic. No credentials, hardware, permissions or network.
const assert=require('node:assert/strict')
const fs=require('node:fs')
const vm=require('node:vm')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=fs.readFileSync('entry/src/main/ets/pages/VoiceMic.ets','utf8')
  .replace(/^import .*$/gm,'').replace(/^export /gm,'')
const transpiled=ts.transpile(src,{target:ts.ScriptTarget.ES2021})
const state={async:()=>new Promise(resolve=>setImmediate(resolve)),grant:false,consent:false,prompts:0,
  now:100,options:null,opens:0,active:0,peak:0,devices:[],releases:0,timers:new Set()}
const ctx={applicationInfo:{accessTokenId:42}}
const abilityAccessCtrl={GrantStatus:{PERMISSION_GRANTED:0},createAtManager:()=>({
  checkAccessTokenSync(token,name){
    assert.equal(name,'ohos.permission.MICROPHONE')
    assert.equal(token,42)
    return state.grant?0:-1
  },
  async requestPermissionsFromUser(context,names){
    assert.equal(context,ctx)
    assert.equal(names.length,1)
    assert.equal(names[0],'ohos.permission.MICROPHONE')
    state.prompts++
    state.grant=state.consent
    return {authResults:[state.grant?0:-1]}
  }
})}
const audio={
  AudioSamplingRate:{SAMPLE_RATE_48000:48000},AudioChannel:{CHANNEL_1:1},
  AudioSampleFormat:{SAMPLE_FORMAT_S16LE:1},AudioEncodingType:{ENCODING_TYPE_RAW:0},
  SourceType:{SOURCE_TYPE_MIC:0},InterruptType:{INTERRUPT_TYPE_BEGIN:1},
  AudioState:{STATE_PREPARED:1,STATE_RUNNING:2,STATE_STOPPED:3,STATE_RELEASED:4,STATE_PAUSED:5,STATE_INVALID:-1},
  async createAudioCapturer(options){
    state.options=options
    state.opens++
    if(state.openGate)await state.openGate
    const callbacks={}
    const c={state:1,callbacks,
      on(type,fn){callbacks[type]=fn},
      off(type){delete callbacks[type]},
      data(pcm){callbacks.readData(pcm.buffer)},
      getStreamInfoSync(){return {...options.streamInfo,channels:state.stereo?2:1}},
      async start(){
        if(state.startGate)await state.startGate
        if(state.startError)throw {code:1234,message:'redacted'}
        this.state=2;state.active++;state.peak=Math.max(state.peak,state.active)
      },
      async stop(){this.state=3;state.active--},
      async release(){assert.notEqual(this.state,4);this.state=4;state.releases++}
    }
    state.devices.push(c)
    return c
  }
}
const env={abilityAccessCtrl,audio,clock:{TimeType:{STARTUP:0},getUptime:()=>state.now},
  util:{Base64Helper:class {encodeToStringSync(bytes){return Buffer.from(bytes).toString('base64')}}},
  setInterval(fn){state.timers.add(fn);return fn},clearInterval(fn){state.timers.delete(fn)}}
const {VoiceMic,allowMic}=vm.runInNewContext(transpiled+'\n;({VoiceMic,allowMic})',env)
function chunk(size=1920,value=1600){return new Int16Array(size).fill(value)}
async function test(){
  const mic=new VoiceMic()
  const sent=[],errors=[]
  const send=async data=>{sent.push(data)}
  const failed=(reason,code)=>errors.push([reason,code])
  const start=(sender=send)=>mic.start(ctx,sender,failed)
  const latest=()=>state.devices.at(-1)
  assert.equal(await allowMic(ctx),false)
  assert.equal(await start(),false)
  assert.equal(state.prompts,1)
  assert.equal(state.opens,0)
  assert.equal(errors.pop()[1],201)
  state.consent=true
  assert(await allowMic(ctx))
  assert(await allowMic(ctx))
  assert.equal(state.prompts,2)
  assert(await start())
  assert.equal(state.options.capturerInfo.source,0)
  assert.deepEqual({...state.options.streamInfo},{samplingRate:48000,channels:1,sampleFormat:1,encodingType:0})
  const a=chunk(950,4096),b=chunk(970,-4096)
  const expected=Buffer.concat([Buffer.from(a.buffer),Buffer.from(b.buffer)])
  latest().data(a);a.fill(0)
  assert.equal(sent.length,0)
  latest().data(b)
  await state.async()
  assert.deepEqual(Buffer.from(sent.pop(),'base64'),expected)
  assert.equal(mic.level(),50)
  latest().data(chunk(960))
  mic.suppress(true)
  state.now+=300
  latest().data(chunk(1920*3))
  assert.equal(sent.length,0)
  assert.equal(mic.level(),0)
  mic.suppress(false)
  state.now+=90
  latest().data(chunk())
  assert.equal(sent.length,0)
  state.now+=40
  latest().data(chunk(960))
  assert.equal(sent.length,0,'pre-playback partial packet must not survive')
  latest().data(chunk(960))
  await state.async()
  assert.equal(sent.length,1)
  sent.length=0
  latest().data(chunk(1920*3))
  await state.async()
  assert.equal(sent.length,3)
  sent.length=0
  const late=latest().callbacks.readData
  latest().data(chunk(960))
  const stopped=mic.stop()
  late(chunk().buffer)
  assert.equal(mic.level(),0)
  await stopped
  assert.equal(sent.length,0)
  assert.equal(state.active,0)
  assert(await start())
  late(chunk().buffer)
  latest().data(chunk(960))
  assert.equal(sent.length,0)
  latest().callbacks.audioInterrupt({eventType:1,hintType:2})
  await state.async()
  assert.equal(errors.pop()[1],2)
  assert.equal(state.active,0)
  assert(await start())
  latest().callbacks.stateChange(3)
  await state.async()
  assert.equal(errors.pop()[1],3)
  assert(await start())
  state.grant=false
  latest().data(chunk())
  await state.async()
  assert.equal(errors.pop()[1],201)
  assert.equal(sent.length,0)
  state.grant=true
  assert(await start())
  state.now+=2000
  for(const tick of state.timers)tick()
  await state.async()
  assert.equal(errors.pop()[1],-2103)
  let resolveGate
  state.openGate=new Promise(resolve=>{resolveGate=resolve})
  let pending=start()
  await state.async()
  const closing=mic.stop()
  state.openGate=null;resolveGate()
  assert.equal(await pending,false)
  await closing
  assert.equal(state.active,0)
  state.startGate=new Promise(resolve=>{resolveGate=resolve})
  pending=start()
  await state.async()
  const restarted=start()
  state.startGate=null;resolveGate()
  assert.equal(await pending,false)
  assert.equal(await restarted,true)
  assert.equal(state.active,1)
  assert.equal(state.peak,1)
  const slowSender=()=>new Promise(resolve=>{resolveGate=resolve})
  assert(await start(slowSender))
  for(let i=0;i<8;i++)latest().data(chunk())
  await state.async()
  assert.equal(errors.pop()[1],-2107)
  assert(await start())
  resolveGate()
  await state.async()
  latest().data(chunk())
  await state.async()
  assert.equal(sent.length,1)
  assert(await start(slowSender))
  latest().data(chunk())
  latest().data(chunk())
  state.now+=300
  resolveGate()
  await state.async()
  assert.equal(errors.pop()[1],-2108)
  assert(await start(async()=>{throw Error('secret')}))
  latest().data(chunk())
  await state.async()
  const error=errors.pop()
  assert.equal(error[1],-2109)
  assert(!JSON.stringify(error).includes('secret'))
  state.stereo=true
  assert.equal(await start(),false)
  state.stereo=false
  assert.equal(errors.pop()[1],-2101)
  state.startError=true
  assert.equal(await start(),false)
  assert.equal(errors.pop()[1],1234)
  state.startError=false
  await mic.stop()
  assert.equal(errors.length,0)
  assert.equal(state.active,0)
  assert.equal(state.opens,state.releases)
  assert.equal(state.timers.size,0)
  assert.equal(state.prompts,2)
  console.log('PASS mic gate, 48kHz PCM, metering, cancellation races, bounded queue, interruptions and privacy')
}
test().catch(e=>{console.error(e);process.exitCode=1})
