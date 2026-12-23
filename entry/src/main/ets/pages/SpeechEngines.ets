import { audio } from '@kit.AudioKit'
import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import { textToSpeech } from '@kit.CoreSpeechKit'
import { webSocket } from '@kit.NetworkKit'
import { BEIJING, SINGAPORE, SpeechConfig, validWorkspace, validVoice } from './SpeechSettings'

export interface LocalVoice {
  id:string
  name:string
  installed:boolean
  status?:string
}

type Timing = (stage:string)=>void
const cancelled = 'cancelled'

function checkPlayback(text:string, cfg:SpeechConfig):void {
  if (!text.trim() || text.length>2000) throw new Error('朗读内容长度无效')
  if (!(cfg.speed>=0.5 && cfg.speed<=2 && cfg.volume>=0 && cfg.volume<=100)) {
    throw new Error('请检查语速和音量')
  }
}

// One request owns one renderer. Capture remains gated up to drain, including
// the interval between the server's last byte and the end of speaker playback.
class PcmPlayback {
  private rate:audio.AudioSamplingRate
  private renderer?:audio.AudioRenderer
  private chunks:Uint8Array[] = []
  private remaining:number = 0
  private offset:number = 0
  private first:boolean = true
  private delivered:boolean = false
  private sealed:boolean = false
  private stopped:boolean = false
  private draining:boolean = false
  private timeout:number = -1
  private onPlaying:()=>void
  private timing:Timing
  private resolve:()=>void = ()=>{}
  private reject:(reason:Error)=>void = ()=>{}
  readonly done:Promise<void>

  constructor(rate:audio.AudioSamplingRate, playing:()=>void, timing:Timing) {
    this.rate = rate
    this.onPlaying = playing
    this.timing = timing
    this.done = new Promise<void>((resolve,reject)=>{ this.resolve = resolve; this.reject = reject })
    this.watch(12000)
  }

  private watch(ms:number):void {
    clearTimeout(this.timeout)
    this.timeout = setTimeout(()=>this.finish('语音合成或播放超时'),ms)
  }

  push(data:ArrayBuffer):void {
    if (this.sealed || this.stopped || !data.byteLength) return
    // Bounded even if the service or the renderer fails mid-sentence.
    if (this.remaining+data.byteLength > this.rate*2*120 || this.chunks.length>=4096) {
      this.finish('语音缓冲过长')
      return
    }
    this.chunks.push(new Uint8Array(data.slice(0)))
    this.remaining += data.byteLength
    this.watch(12000)
    if (this.first) {
      this.first = false
      this.timing('first')
      this.start()
    }
  }

  end():void {
    if (this.stopped || this.sealed) return
    this.sealed = true
    if (this.first || this.remaining%2!==0) { this.finish('未收到有效的语音数据'); return }
    this.watch(6000+Math.ceil(1000*this.remaining/(2*this.rate)))
    this.tryDrain()
  }

  private async start():Promise<void> {
    try {
      const options:audio.AudioRendererOptions = {
        streamInfo:{samplingRate:this.rate,channels:audio.AudioChannel.CHANNEL_1,
          sampleFormat:audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,encodingType:audio.AudioEncodingType.ENCODING_TYPE_RAW},
        rendererInfo:{usage:audio.StreamUsage.STREAM_USAGE_VOICE_ASSISTANT,rendererFlags:0},
        privacyType:audio.AudioPrivacyType.PRIVACY_TYPE_PRIVATE
      }
      const renderer = await audio.createAudioRenderer(options)
      if (this.stopped) { await renderer.release(); return }
      this.renderer = renderer
      const stream = renderer.getStreamInfoSync()
      if (stream.samplingRate!==this.rate || stream.channels!==options.streamInfo.channels ||
        stream.sampleFormat!==options.streamInfo.sampleFormat || stream.encodingType!==options.streamInfo.encodingType) {
        this.finish('播放设备不支持所需的音频格式')
        return
      }
      renderer.on('audioInterrupt',(event:audio.InterruptEvent)=>{
        if (event.eventType===audio.InterruptType.INTERRUPT_TYPE_BEGIN) this.finish('播报被系统中断')
      })
      renderer.on('writeData',(data:ArrayBuffer)=>this.write(data))
      this.onPlaying()
      if (!this.stopped) await renderer.start()
    } catch { this.finish('无法打开语音播放器') }
  }

  private write(data:ArrayBuffer):audio.AudioDataCallbackResult {
    if (this.stopped || !this.remaining || !data.byteLength ||
      (!this.sealed && data.byteLength>this.remaining)) return audio.AudioDataCallbackResult.INVALID
    const target = new Uint8Array(data)
    let pos = 0
    while (pos<target.length && this.remaining>0) {
      const first = this.chunks[0]
      const size = Math.min(first.length-this.offset,target.length-pos)
      target.set(first.subarray(this.offset,this.offset+size),pos)
      this.offset += size
      this.remaining -= size
      pos += size
      if (this.offset===first.length) {
        first.fill(0)
        this.chunks.shift()
        this.offset = 0
      }
    }
    if (pos<target.length) target.fill(0,pos)
    if(!this.delivered){
      this.delivered=true
      setTimeout(()=>{if(!this.stopped)this.timing('write')},0)
    }
    this.tryDrain()
    return audio.AudioDataCallbackResult.VALID
  }

  private tryDrain():void {
    if (!this.sealed || this.remaining || this.stopped || this.draining) return
    this.draining = true
    // AudioKit forbids renderer operations inside writeData.
    setTimeout(()=>{
      if (this.stopped || !this.renderer) return
      try { this.renderer.drain().then(()=>this.finish()).catch(()=>this.finish('语音播放中断')) }
      catch { this.finish('语音播放中断') }
    },0)
  }

  finish(reason:string=''):void {
    if (this.stopped) return
    this.stopped = true
    clearTimeout(this.timeout)
    this.chunks.forEach((chunk:Uint8Array)=>{chunk.fill(0)})
    this.chunks = []
    this.remaining = 0
    const renderer = this.renderer
    this.renderer = undefined
    if (renderer) this.teardown(renderer,reason!=='')
    if (reason) this.reject(new Error(reason))
    else this.resolve()
  }

  private async teardown(renderer:audio.AudioRenderer,abort:boolean):Promise<void> {
    try { renderer.off('writeData') } catch {}
    try { renderer.off('audioInterrupt') } catch {}
    if (abort) {
      try { renderer.setVolume(0).catch(()=>{}) } catch {}
      try { renderer.flush().catch(()=>{}) } catch {}
    }
    try { await renderer.stop() } catch {}
    try { await renderer.release() } catch {}
  }
}

// Alibaba Cloud Qwen-Audio-TTS, sequential duplex tasks. Binary frames have
// no IDs, so sockets are reusable only after a clean task-finished boundary.
interface CloudHeader {
  action:string
  task_id:string
  streaming:string
}
interface CloudParameters {
  text_type:string
  voice:string
  format:string
  sample_rate:number
  volume:number
  rate:number
  pitch:number
  enable_ssml:boolean
}
interface CloudPayload {
  task_group?:string
  task?:string
  function?:string
  model?:string
  parameters?:CloudParameters
  input:Record<string,string>
}
interface CloudCommand {
  header:CloudHeader
  payload:CloudPayload
}
interface CloudEventHeader {
  task_id:string
  event:string
  error_code?:string
}
interface CloudEvent {
  header:CloudEventHeader
}
interface CloudTask {
  id:string
  text:string
  playing:PcmPlayback
  sent:boolean
  finished:boolean
}

function command(action:string,id:string,body:CloudPayload):string {
  const msg:CloudCommand = {header:{action:action,task_id:id,streaming:'duplex'},payload:body}
  return JSON.stringify(msg)
}

function endpoint(cfg:SpeechConfig,key:string):string {
  if (cfg.region!==BEIJING && cfg.region!==SINGAPORE) throw new Error('请选择北京或新加坡')
  if (!validWorkspace(cfg.workspace)) throw new Error('请填写有效的业务空间 ID')
  if (!validVoice(cfg.voice)) throw new Error('请检查千问音色 ID')
  if (!/^[\x21-\x7e]{1,4096}$/.test(key)) throw new Error('请先配置有效的千问密钥')
  if (!cfg.workspace) return cfg.region===BEIJING ?
    'wss://dashscope.aliyuncs.com/api-ws/v1/inference' :
    'wss://dashscope-intl.aliyuncs.com/api-ws/v1/inference'
  return 'wss://'+cfg.workspace+'.'+cfg.region+'.maas.aliyuncs.com/api-ws/v1/inference'
}

function cloudError(code:string):string {
  if (/throttl|limit|quota|429/i.test(code)) return '千问请求受限，请检查额度或稍后再试'
  if (/auth|key|access|denied|workspace|401|403/i.test(code)) return '千问鉴权失败，请检查密钥、地域和业务空间'
  if (/param|voice|model/i.test(code)) return '千问参数无效，请检查地域和音色'
  return '千问语音服务暂不可用'
}

function closeSocket(ws:webSocket.WebSocket):void {
  try { ws.close().catch(()=>{}) } catch {}
}

export class QwenTtsClient {
  timing:Timing = ()=>{}
  private socket?:webSocket.WebSocket
  private pending?:Promise<void>
  private rejectOpen?:(reason:Error)=>void
  private auth:string = ''
  private url:string = ''
  private timer:number = -1
  private task?:CloudTask

  warm(cfg:SpeechConfig,key:string=''):Promise<void> {
    let url = ''
    try { url = endpoint(cfg,key) } catch (e) { return Promise.reject(e as Error) }
    if (this.socket && this.auth===key && this.url===url && this.pending) return this.pending
    this.stop()
    let ws:webSocket.WebSocket
    try { ws = webSocket.createWebSocket() } catch { return Promise.reject(new Error('无法建立千问连接')) }
    this.socket = ws
    this.auth = key
    this.url = url
    const ready = new Promise<void>((resolve,reject)=>{
      this.rejectOpen = reject
      this.timer = setTimeout(()=>this.lost(ws,'千问连接超时'),8000)
      const reason = '千问连接失败，请检查网络、地域、业务空间和密钥'
      try {
        ws.on('open',(err:BusinessError)=>{
          if (this.socket!==ws) { closeSocket(ws); return }
          if (!this.rejectOpen) return
          if (err) { this.lost(ws,reason); return }
          this.rejectOpen = undefined
          this.idle(ws)
          resolve()
        })
        ws.on('message',(err:BusinessError,data:string|ArrayBuffer)=>{
          if (this.socket!==ws) return
          if (err) { this.lost(ws,'千问语音接收失败'); return }
          try { this.receive(ws,data) } catch { this.lost(ws,'千问返回格式异常') }
        })
        ws.on('error',()=>this.lost(ws,reason))
        ws.on('close',()=>this.lost(ws,'千问连接已断开'))
        const headers:Record<string,string> = { 'Authorization':'Bearer '+key }
        ws.connect(url,{header:headers}).then((ok:boolean)=>{
          if (!ok) this.lost(ws,reason)
        }).catch(()=>this.lost(ws,reason))
      } catch { this.lost(ws,reason) }
    })
    if (this.socket===ws) this.pending = ready
    return ready
  }

  private idle(ws:webSocket.WebSocket):void {
    clearTimeout(this.timer)
    this.timer = setTimeout(()=>this.lost(ws,'千问连接已到期'),45000)
  }

  private lost(ws:webSocket.WebSocket,reason:string):void {
    if (ws!==this.socket) return
    this.socket = undefined
    this.auth = ''
    this.url = ''
    this.pending = undefined
    clearTimeout(this.timer)
    if (this.rejectOpen) this.rejectOpen(new Error(reason))
    this.rejectOpen = undefined
    if (this.task && !this.task.finished) this.task.playing.finish(reason)
    closeSocket(ws)
  }

  stop():void {
    const task = this.task
    this.task = undefined
    task?.playing.finish(cancelled)
    const ws = this.socket
    if (!ws) return
    if (task && task.sent && !task.finished) {
      try { ws.send(command('finish-task',task.id,{input:{'directive':'cancel'}})).catch(()=>{}) } catch {}
    }
    // Stop locally even if a normal finish has already been sent and the
    // service does not acknowledge cancellation. Never reuse this socket.
    this.lost(ws,cancelled)
  }

  async speak(text:string,cfg:SpeechConfig,onPlaying:()=>void,key:string=''):Promise<void> {
    checkPlayback(text,cfg)
    if (this.task) this.stop()
    const ready = this.warm(cfg,key)
    const ws = this.socket
    await ready
    if (!ws || this.socket!==ws || this.task) throw new Error(cancelled)
    clearTimeout(this.timer)
    let id = ''
    try { id = util.generateRandomUUID() } catch { this.stop(); throw new Error('无法创建语音任务') }
    const task:CloudTask = {id:id,text:text,sent:false,finished:false,
      playing:new PcmPlayback(audio.AudioSamplingRate.SAMPLE_RATE_24000,onPlaying,this.timing)}
    this.task = task
    const body:CloudPayload = {
      input:{},task_group:'audio',task:'tts',function:'SpeechSynthesizer',model:'qwen-audio-3.1-tts-flash',
      parameters:{text_type:'PlainText',voice:cfg.voice,format:'pcm',sample_rate:24000,
        volume:Math.round(cfg.volume),rate:cfg.speed,pitch:1,enable_ssml:false}
    }
    try {
      this.send(ws,task,command('run-task',task.id,body))
      await task.playing.done
    } catch (e) {
      if (this.task===task) this.stop()
      throw new Error((e as Error).message)
    } finally {
      if (this.task===task) this.task = undefined
    }
  }

  private async send(ws:webSocket.WebSocket,task:CloudTask,data:string):Promise<boolean> {
    if (ws!==this.socket || task!==this.task || task.finished) return false
    try { if (await ws.send(data)) return true } catch {}
    if (task===this.task && !task.finished) this.lost(ws,'千问语音发送失败')
    return false
  }

  private async submit(ws:webSocket.WebSocket,task:CloudTask):Promise<void> {
    task.sent = true
    this.timing('request')
    const input:Record<string,string> = {'text':task.text}
    task.text = ''
    if (await this.send(ws,task,command('continue-task',task.id,{input:input}))) {
      await this.send(ws,task,command('finish-task',task.id,{input:{}}))
    }
  }

  private receive(ws:webSocket.WebSocket,data:string|ArrayBuffer):void {
    const task = this.task
    if (!task || task.finished) return
    if (typeof data!=='string') {
      if (task.sent) task.playing.push(data)
      return
    }
    const header = (JSON.parse(data) as CloudEvent).header
    if (!header || header.task_id!==task.id) return
    if (header.event==='task-started' && !task.sent) this.submit(ws,task)
    else if (header.event==='task-failed') this.lost(ws,cloudError(header.error_code??''))
    else if (header.event==='task-finished' && task.sent) {
      task.finished = true
      this.idle(ws)
      task.playing.end()
    }
  }
}

// Core Speech Kit only accepts letters/digits for request IDs.
function localId():string {
  try { return util.generateRandomUUID().replace(/-/g,'') }
  catch { throw new Error('无法创建语音任务') }
}

function localName(info:textToSpeech.VoiceInfo):string {
  if (info.person===13 || info.person===0) return '聆小珊'
  if (info.person===21) return '凌飞哲'
  if (info.person===8) return '劳拉（英语）'
  return info.description || '本地音色 '+info.person.toString()
}

async function listLocal():Promise<textToSpeech.VoiceInfo[]> {
  if (!canIUse('SystemCapability.AI.TextToSpeech')) throw new Error('设备不支持鸿蒙离线朗读')
  return new Promise<textToSpeech.VoiceInfo[]>((resolve,reject)=>{
    const timer = setTimeout(()=>reject(new Error('查询本机音色超时')),6000)
    const fail = ():void=>{ clearTimeout(timer); reject(new Error('无法查询本机音色')) }
    try {
      textToSpeech.listVoices({requestId:localId(),online:1}).then((items:textToSpeech.VoiceInfo[])=>{
        clearTimeout(timer)
        resolve(items.filter((v:textToSpeech.VoiceInfo)=>
          (v.language.replace('_','-')==='zh-CN' || (v.language.replace('_','-')==='en-US' && v.person===8))))
      }).catch(fail)
    } catch { fail() }
  })
}

async function findVoice(id:string):Promise<textToSpeech.VoiceInfo> {
  const voices = await listLocal()
  let chosen = voices.find((v:textToSpeech.VoiceInfo)=>v.person.toString()===id)
  if (!chosen && (id==='13' || id==='0')) {
    chosen = voices.find((v:textToSpeech.VoiceInfo)=>v.person===13 || v.person===0)
  }
  if (!chosen || chosen.status==='EOM') throw new Error('设备不支持所选本地音色')
  return chosen
}

export class HarmonyLocalTtsClient {
  timing:Timing = ()=>{}
  private engine?:textToSpeech.TextToSpeechEngine
  private voice:string = ''
  private language:string = 'zh-CN'
  private generation:number = 0
  private pending?:Promise<void>
  private abortOpen?:(reason:Error)=>void
  private finishPlayback?:(reason:string)=>void
  private request:string = ''

  static async voices():Promise<LocalVoice[]> {
    const items = await listLocal()
    return items.map((v:textToSpeech.VoiceInfo):LocalVoice=>{
      const voice:LocalVoice = {id:v.person.toString(),name:localName(v),installed:v.status==='INSTALLED',status:v.status}
      return voice
    })
  }

  // Called only after an explicit download action. The OS owns the consent
  // dialog and network transfer. A progress event is never treated as success.
  static async download(id:string,listen?:(detach:()=>void)=>boolean):Promise<void> {
    const info = await findVoice(id)
    if (info.status==='INSTALLED') return
    if (info.status!=='GA') throw new Error('此音色当前无法下载')
    const params:textToSpeech.VoiceDownload = {
      requestId:localId(),language:info.language,person:info.person,style:info.style
    }
    await new Promise<void>((resolve,reject)=>{
      let response:textToSpeech.DownloadResponse|undefined = undefined
      let done = false
      let timer = -1
      const finish = (reason:string):void=>{
        if (done) return
        done = true
        clearTimeout(timer)
        if (response) {
          try { response.off('complete') } catch {}
          try { response.off('cancel') } catch {}
          try { response.off('error') } catch {}
        }
        if (reason) reject(new Error(reason))
        else resolve()
      }
      const failed = ():void=>finish('本机音色下载失败，请检查设备支持和网络')
      if (listen && !listen(()=>finish(cancelled))) { finish(cancelled); return }
      timer = setTimeout(()=>finish('下载超时，请重新查询本机音色'),180000)
      try {
        textToSpeech.downloadVoice(params,(err:BusinessError,value:textToSpeech.DownloadResponse)=>{
          if (done) return
          if (err || !value) { failed(); return }
          response = value
          try {
            value.on('error',failed)
            value.on('cancel',()=>finish('已取消音色下载'))
            value.on('complete',()=>finish(''))
          } catch { failed() }
        })
      } catch { failed() }
    })
    const installed = await findVoice(id)
    if (installed.status!=='INSTALLED') throw new Error('尚未确认安装，请重新查询本机音色')
  }

  stop():void {
    ++this.generation
    this.request = ''
    this.finishPlayback?.(cancelled)
    this.finishPlayback = undefined
    if (this.abortOpen) this.abortOpen(new Error(cancelled))
    this.abortOpen = undefined
    this.pending = undefined
    const engine = this.engine
    this.engine = undefined
    if (engine) {
      try { engine.stop() } catch {}
      try { engine.shutdown() } catch {}
    }
  }

  warm(cfg:SpeechConfig,key:string=''):Promise<void> {
    if (this.pending && this.voice===cfg.voice) return this.pending
    this.stop()
    this.voice = cfg.voice
    const epoch = this.generation
    const ready = new Promise<void>((resolve,reject)=>{
      const timer = setTimeout(()=>reject(new Error('离线语音初始化超时')),10000)
      this.abortOpen = (error:Error)=>{ clearTimeout(timer); reject(error) }
      this.open(epoch,cfg.voice).then(()=>{
        clearTimeout(timer)
        if (epoch===this.generation) this.abortOpen = undefined
        resolve()
      }).catch((error:Error)=>{ clearTimeout(timer); reject(error) })
    })
    this.pending = ready.catch((error:Error)=>{
      if (epoch===this.generation) this.stop()
      throw error
    })
    return this.pending
  }

  private async open(epoch:number,id:string):Promise<void> {
    const voice = await findVoice(id)
    if (epoch!==this.generation) throw new Error(cancelled)
    if (voice.status==='GA') throw new Error('请先下载所选本地音色')
    if (voice.status!=='INSTALLED' && voice.person!==13 && voice.person!==0) {
      throw new Error('无法确认本地音色已安装')
    }
    this.language = voice.language.replace('_','-')
    const extras:Record<string,Object> = {'name':'FridaySpeech','isBackStage':true}
    const options:textToSpeech.CreateEngineParams = {
      language:this.language,person:voice.person,online:1,extraParams:extras
    }
    try {
      const engine = await textToSpeech.createEngine(options)
      if (epoch!==this.generation) {
        if (engine!==this.engine) engine.shutdown()
        return
      }
      this.engine = engine
      const listener:textToSpeech.SpeakListener = {
        onStart:()=>{},
        onData:()=>{},
        onComplete:(rid:string,response:textToSpeech.CompleteResponse)=>{
          // Synthesis (0) can finish before playback (1).
          if (rid===this.request && response.type===1) this.finishPlayback?.('')
        },
        onError:(rid:string)=>{
          if (rid===this.request) this.finishPlayback?.('本机合成失败，请检查离线音色')
        },
        onStop:(rid:string)=>{
          if (rid===this.request) this.finishPlayback?.('本机语音已被中断')
        }
      }
      engine.setListener(listener)
    } catch { throw new Error('无法启动本机离线朗读，请检查音色和系统支持') }
  }

  async speak(text:string,cfg:SpeechConfig,onPlaying:()=>void,key:string=''):Promise<void> {
    checkPlayback(text,cfg)
    if (this.finishPlayback) this.stop()
    const ready = this.warm(cfg)
    const epoch = this.generation
    await ready
    const engine = this.engine
    if (epoch!==this.generation || !engine || this.finishPlayback) throw new Error(cancelled)
    this.request = localId()
    const extras:Record<string,Object> = {'playType':1,'speed':cfg.speed,'volume':cfg.volume/50,
      'pitch':1,'languageContext':this.language}
    try {
      await new Promise<void>((resolve,reject)=>{
        const timer=setTimeout(()=>this.finishPlayback?.('本机朗读超时，请重试'),60000)
        this.finishPlayback=(reason:string):void=>{
          clearTimeout(timer)
          this.finishPlayback=undefined
          if(reason) reject(new Error(reason))
          else resolve()
        }
        try {
          this.timing('request')
          onPlaying()
          if (epoch!==this.generation || engine!==this.engine || !this.request) return
          engine.speak(text,{requestId:this.request,extraParams:extras})
        } catch { this.finishPlayback?.('无法启动本机语音合成') }
      })
    } catch (e) {
      if (epoch===this.generation) this.stop()
      throw new Error((e as Error).message)
    } finally {
      if (epoch===this.generation) {
        this.finishPlayback = undefined
        this.request = ''
      }
    }
  }
}
