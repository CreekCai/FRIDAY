// Native TTS protocol and playback tests. No device, external connection, or credentials.
const assert=require('node:assert/strict')
const fs=require('node:fs')
const vm=require('node:vm')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=['SpeechSettings','SpeechEngines'].map(name=>
  fs.readFileSync('entry/src/main/ets/pages/'+name+'.ets','utf8')
    .replace(/^import .*$/gm,'').replace(/^export /gm,'')).join('\n')
const js=ts.transpile(src,{target:ts.ScriptTarget.ES2021})
const tick=()=>new Promise(resolve=>setImmediate(resolve))
const secret='mock-authorization-value'
const clocks=new Map()
const sockets=[],renderers=[],engines=[]
let uid=0,capable=true,createGate=null,rendererGate=null
function runTimers(ms){
  for(const [fn,t] of clocks){
    if(t===ms){clocks.delete(fn);fn()}
  }
}
const audio={
  AudioSamplingRate:{SAMPLE_RATE_24000:24000,SAMPLE_RATE_16000:16000},
  AudioChannel:{CHANNEL_1:1},AudioSampleFormat:{SAMPLE_FORMAT_S16LE:1},
  AudioPrivacyType:{PRIVACY_TYPE_PRIVATE:1},
  AudioEncodingType:{ENCODING_TYPE_RAW:0},StreamUsage:{STREAM_USAGE_VOICE_ASSISTANT:3},
  AudioDataCallbackResult:{VALID:0,INVALID:-1},InterruptType:{INTERRUPT_TYPE_BEGIN:1},
  async createAudioRenderer(options){
    if(rendererGate)await rendererGate
    const callbacks={}
    const r={options,callbacks,started:false,stopped:false,released:false,
      on(name,fn){callbacks[name]=fn},off(name){delete callbacks[name]},
      getStreamInfoSync(){return options.streamInfo},async start(){this.started=true},
      async stop(){this.stopped=true},async release(){this.released=true},
      async setVolume(v){this.volume=v},async flush(){this.flushed=true},
      drain(){return new Promise(resolve=>{this.drainDone=resolve})},
      read(size){
        const out=new Uint8Array(size).fill(255)
        const result=callbacks.writeData(out.buffer)
        return result===-1 ? null : [...out]
      }
    }
    renderers.push(r)
    return r
  }
}
const webSocket={
  createWebSocket(){
    const callbacks={}
    const ws={callbacks,commands:[],closed:false,
      on(name,fn){callbacks[name]=fn},
      async connect(url,options){this.url=url;this.headers=options.header;return true},
      async send(raw){
        this.commands.push(JSON.parse(raw))
        return true
      },
      async close(){this.closed=true;return true},
      frame(bytes){callbacks.message(null,Uint8Array.from(bytes).buffer)},
      event(event,task_id=this.commands.at(-1).header.task_id,error_code=''){
        callbacks.message(null,JSON.stringify({header:{event,task_id,error_code,error_message:secret}}))
      }
    }
    sockets.push(ws)
    return ws
  }
}
const voices=[
  {language:'zh-CN',person:13,status:'INSTALLED',style:'interaction-broadcast'},
  {language:'zh-CN',person:21,status:'GA',style:'interaction-broadcast'},
  {language:'en-US',person:8,status:'EOM',style:'interaction-broadcast'}
]
const downloads=[]
const textToSpeech={
  async listVoices(q){assert.equal(q.online,1);return voices},
  downloadVoice(params,cb){
    const events={}
    downloads.push({params,events})
    cb(null,{on(n,fn){events[n]=fn},off(n){delete events[n]}})
  },
  async createEngine(options){
    if(createGate)await createGate
    const engine={options,calls:[],setListener(cb){this.cb=cb},speak(text,params){this.calls.push({text,params})},
      stop(){this.stopped=true},shutdown(){this.released=true}}
    engines.push(engine)
    return engine
  }
}
const env={audio,webSocket,textToSpeech,canIUse:()=>capable,
  util:{generateRandomUUID:()=>('00000000-0000-4000-8000-'+String(++uid).padStart(12,'0'))},
  setTimeout(fn,ms){clocks.set(fn,ms);return fn},clearTimeout(fn){clocks.delete(fn)}}
const {QwenTtsClient,HarmonyLocalTtsClient}=vm.runInNewContext(js+'\n;({QwenTtsClient,HarmonyLocalTtsClient})',env)
const cfg={region:'cn-beijing',workspace:'ws-test',voice:'longanhuan_v3.1',speed:1,volume:50}
const local={...cfg,voice:'13'}
async function cloud(){
  const q=new QwenTtsClient()
  for(const invalid of [{workspace:'a.bad.site'},{workspace:'ws@other'},{region:'example.org'},{voice:'../x'}]){
    await assert.rejects(q.warm({...cfg,...invalid},secret))
  }
  await assert.rejects(q.warm(cfg,'bad\nheader'))
  await assert.rejects(q.warm(cfg))
  assert.equal(sockets.length,0)
  let stages=[]
  q.timing=s=>stages.push(s)
  const playing=()=>stages.push('play')
  const ready=q.warm(cfg,secret)
  const first=q.speak('第一句。',cfg,playing,secret)
  const ws=sockets[0]
  assert.equal(sockets.length,1)
  assert.equal(ws.url,'wss://ws-test.cn-beijing.maas.aliyuncs.com/api-ws/v1/inference')
  assert.equal(ws.headers.Authorization,'Bearer '+secret)
  assert.equal(ws.commands.length,0)
  ws.callbacks.open(null,{})
  await ready
  await tick()
  const run=ws.commands[0]
  assert.equal(run.header.action,'run-task')
  assert.equal(run.payload.model,'qwen-audio-3.1-tts-flash')
  assert.equal(run.payload.parameters.format,'pcm')
  assert.equal(run.payload.parameters.sample_rate,24000)
  assert.equal(run.payload.parameters.enable_ssml,false)
  assert.deepEqual(run.payload.input,{})
  ws.event('task-started','old')
  ws.frame([33,44])
  assert.equal(renderers.length,0)
  assert.equal(ws.commands.length,1)
  ws.event('task-started')
  ws.event('task-started')
  ws.callbacks.open(null,{})
  assert(![...clocks.values()].includes(45000))
  await tick()
  assert.deepEqual(ws.commands.map(c=>c.header.action),['run-task','continue-task','finish-task'])
  assert.deepEqual(ws.commands[1].payload.input,{text:'第一句。'})
  assert.ok(ws.commands.every(c=>c.header.task_id===run.header.task_id))
  assert.ok(!JSON.stringify(ws.commands).includes(secret))
  ws.frame([1,2,3])
  await tick()
  const r=renderers[0]
  assert.equal(r.options.streamInfo.samplingRate,24000)
  assert.equal(r.options.privacyType,1)
  assert.equal(r.started,true)
  assert.equal(r.read(4),null)
  ws.frame([4,5,6])
  assert.deepEqual(r.read(4),[1,2,3,4])
  ws.event('task-finished')
  ws.frame([77,88])
  assert.deepEqual(r.read(4),[5,6,0,0])
  assert.deepEqual(stages,['request','first','play'])
  runTimers(0)
  assert.deepEqual(stages,['request','first','play','write'])
  assert.equal(r.stopped,false)
  r.drainDone()
  await first
  assert.equal(r.released,true)
  assert.equal(ws.closed,false)
  const second=q.speak('第二句。',cfg,playing,secret)
  await tick()
  assert.equal(sockets.length,1)
  assert.notEqual(ws.commands.at(-1).header.task_id,run.header.task_id)
  ws.event('task-started')
  ws.frame([1,2])
  await tick()
  const oldWrite=renderers[1].callbacks.writeData
  q.stop()
  await assert.rejects(second,/cancelled/)
  assert.equal(renderers[1].flushed,true)
  assert.equal(renderers[1].volume,0)
  assert.equal(oldWrite(new ArrayBuffer(4)),-1)
  assert.equal(ws.closed,true)
  assert.deepEqual(ws.commands.at(-1).payload.input,{directive:'cancel'})
  const third=q.speak('第三句。',{...cfg,region:'ap-southeast-1'},playing,secret)
  const sg=sockets.at(-1)
  assert.equal(sg.url,'wss://ws-test.ap-southeast-1.maas.aliyuncs.com/api-ws/v1/inference')
  sg.callbacks.open(null,{})
  await tick()
  ws.frame([55,66])
  assert.equal(renderers.length,2)
  sg.event('task-failed',undefined,'Throttling')
  await assert.rejects(third,e=>e.message.includes('受限') && !e.message.includes(secret))
  assert.equal(sg.closed,true)
  const timeout=q.warm(cfg,secret)
  runTimers(8000)
  await assert.rejects(timeout,/超时/)
  const old=sockets.at(-1)
  old.callbacks.open(null,{})
  assert.equal(old.commands.length,0)
  const fail=q.speak('短句',cfg,playing,secret)
  sockets.at(-1).callbacks.error(new Error(secret))
  await assert.rejects(fail,e=>!e.message.includes(secret))
  const stopEarly=q.speak('短句',cfg,playing,secret)
  q.stop()
  await assert.rejects(stopEarly,/cancelled/)
  const prior=q.warm(cfg,secret)
  const replaced=sockets.at(-1)
  const active=q.warm(cfg,'different-auth')
  await assert.rejects(prior,/cancelled/)
  assert.equal(replaced.closed,true)
  replaced.callbacks.open(null,{})
  const current=sockets.at(-1)
  current.callbacks.open(null,{})
  await active
  assert.equal(current.headers.Authorization,'Bearer different-auth')
  const waiting=q.speak('尚未发送',cfg,playing,'different-auth')
  await tick()
  runTimers(12000)
  await assert.rejects(waiting,/超时/)
  current.event('task-started')
  await tick()
  assert.equal(current.commands.length,1)
  assert.equal(current.closed,true)
  const malformed=q.speak('格式错误',cfg,playing,secret)
  const bad=sockets.at(-1)
  bad.callbacks.open(null,{})
  await tick()
  bad.event('task-started')
  bad.frame([1,2,3])
  bad.event('task-finished')
  await assert.rejects(malformed,/有效/)
  assert.equal(bad.closed,true)
  for(const [region,host] of [['cn-beijing','dashscope'],['ap-southeast-1','dashscope-intl']]){
    const opening=q.warm({...cfg,region,workspace:''},secret)
    const socket=sockets.at(-1)
    assert.equal(socket.url,'wss://'+host+'.aliyuncs.com/api-ws/v1/inference')
    assert.equal(socket.headers.Authorization,'Bearer '+secret)
    socket.callbacks.open(null,{})
    await opening
    q.stop()
  }
  assert.equal(clocks.size,0)
}
async function offline(){
  const initial=sockets.length
  const h=new HarmonyLocalTtsClient()
  capable=false
  await assert.rejects(h.warm(local),/不支持/)
  capable=true
  const list=await HarmonyLocalTtsClient.voices()
  assert.equal(list[0].installed,true)
  assert.equal(list[1].installed,false)
  assert.equal(list[2].status,'EOM')
  await assert.rejects(h.warm({...local,voice:'21'}),/下载/)
  await assert.rejects(h.warm({...local,voice:'8'}),/不支持/)
  await assert.rejects(HarmonyLocalTtsClient.download('21',()=>false),/cancelled/)
  assert.equal(downloads.length,0)
  let detach
  const interrupted=HarmonyLocalTtsClient.download('21',f=>{detach=f;return true})
  await tick()
  const pendingEvents=downloads.pop().events
  assert(pendingEvents.complete)
  detach()
  await assert.rejects(interrupted,/cancelled/)
  assert.equal(Object.keys(pendingEvents).length,0)
  const install=HarmonyLocalTtsClient.download('21')
  await tick()
  assert.equal(downloads[0].params.person,21)
  assert.equal((await HarmonyLocalTtsClient.voices())[1].installed,false)
  voices[1].status='INSTALLED'
  downloads[0].events.complete(voices[1])
  await install
  assert.equal((await HarmonyLocalTtsClient.voices())[1].installed,true)
  await h.warm(local)
  const engine=engines[0]
  assert.equal(engine.options.online,1)
  assert.equal(engine.options.language,'zh-CN')
  assert.equal(engine.options.person,13)
  let stages=[]
  h.timing=s=>stages.push(s)
  const count=renderers.length
  const speaking=h.speak('离线',local,()=>stages.push('play'))
  await tick()
  const {params}=engine.calls[0]
  assert.match(params.requestId,/^[a-zA-Z0-9]+$/)
  assert.equal(params.extraParams.playType,1)
  assert.equal(params.extraParams.volume,1)
  const format={audioType:'PCM',sampleRate:24000,sampleBit:16,audioChannel:2}
  engine.cb.onStart(params.requestId,format)
  engine.cb.onData(params.requestId,new ArrayBuffer(4),format)
  engine.cb.onComplete(params.requestId,{type:0})
  let completed=false
  speaking.then(()=>completed=true)
  await tick()
  assert(!completed)
  assert.equal(renderers.length,count)
  engine.cb.onComplete(params.requestId,{type:1})
  await speaking
  assert.deepEqual(stages,['request','play'])
  const next=h.speak('下一句',local,()=>{})
  await tick()
  assert.equal(engines.length,1)
  assert.equal(engine.calls.length,2)
  assert.notEqual(engine.calls[1].params.requestId,params.requestId)
  engine.cb.onError(params.requestId,0,secret)
  h.stop()
  await assert.rejects(next,/cancelled/)
  assert.equal(engine.stopped,true)
  assert.equal(engine.released,true)
  let resume
  createGate=new Promise(resolve=>{resume=resolve})
  const pending=h.speak('停止',local,()=>assert.fail('late playback'))
  await tick()
  h.stop()
  await assert.rejects(pending,/cancelled/)
  resume()
  await tick()
  assert.equal(engines.at(-1).released,true)
  assert.equal(engines.at(-1).calls.length,0)
  createGate=null
  const delayed=h.speak('迟到',local,()=>{})
  await tick()
  engine.cb.onComplete(params.requestId,{type:1})
  runTimers(60000)
  await assert.rejects(delayed,/超时/)
  assert(engines.at(-1).released)
  const compat=h.speak('旧版音色',{...local,voice:'0'},()=>{})
  await tick()
  const oldEngine=engines.at(-1)
  assert.equal(oldEngine.options.person,13)
  oldEngine.cb.onError(oldEngine.calls[0].params.requestId,401,secret)
  await assert.rejects(compat,e=>e.message.includes('合成')&&!e.message.includes(secret))
  await assert.rejects(h.speak('打断',local,()=>h.stop()),/cancelled/)
  assert.equal(engines.at(-1).calls.length,0)
  assert.equal(sockets.length,initial)
  assert.equal(clocks.size,0)
}
let settled=false
process.once('beforeExit',()=>{if(!settled)throw new Error('Audio test stopped before completion')})
cloud().then(offline).then(()=>console.log('speech-engines ok (simulated)')).catch(err=>{
  console.error(err)
  process.exitCode=1
}).finally(()=>{settled=true})
