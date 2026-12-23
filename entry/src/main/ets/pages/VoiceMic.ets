import { abilityAccessCtrl, common } from '@kit.AbilityKit'
import { audio } from '@kit.AudioKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import clock from '@ohos.systemDateTime'

const samples = 1920 // 40 ms of 48 kHz mono PCM
const bytes = 2 * samples
const maxPackets = 6
const noDataLimit = 1800
const permission = 'ohos.permission.MICROPHONE'

function now(): number { return clock.getUptime(clock.TimeType.STARTUP) }

function granted(ctx:common.UIAbilityContext):boolean {
  return abilityAccessCtrl.createAtManager().checkAccessTokenSync(ctx.applicationInfo.accessTokenId,
    permission) === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED
}

// Only the user's explicit microphone request may open a permission prompt.
export async function allowMic(ctx:common.UIAbilityContext):Promise<boolean> {
  try {
    if (granted(ctx)) return true
    const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(ctx, [permission])
    return result.authResults.length === 1 && result.authResults[0] === 0 && granted(ctx)
  } catch { return false }
}

interface Packet {
  data:Uint8Array
  at:number
}
type Sender = (pcm:string)=>Promise<void>
type Failure = (reason:string,code:number)=>void

export class VoiceMic {
  private epoch:number = 0
  private serial:Promise<void> = Promise.resolve()
  private capture?:audio.AudioCapturer
  private encoding:util.Base64Helper = new util.Base64Helper()
  private running:boolean = false
  private sending:boolean = false
  private block:Uint8Array = new Uint8Array(bytes)
  private filled:number = 0
  private queue:Packet[] = []
  private meter:number = 0
  private lastRead:number = 0
  private timer:number = -1
  private suppressed:boolean = false
  private ignoreUntil:number = 0

  // Avoid passing a single mixed PCM packet across a playback boundary.
  // This never changes the user's actual microphone or mute preference.
  suppress(value:boolean):void {
    if(this.suppressed===value)return
    this.suppressed=value
    this.ignoreUntil=value?0:now()+120
    this.discardAudio()
  }

  private discardAudio():void {
    this.block.fill(0)
    this.filled=0
    this.queue.forEach((packet:Packet)=>{packet.data.fill(0)})
    this.queue=[]
    this.meter=0
  }

  level():number { return this.meter }

  start(ctx:common.UIAbilityContext, send:Sender, failure:Failure):Promise<boolean> {
    const closed = this.stop()
    const id = this.epoch
    const opening = this.open(closed,id,ctx,send,failure)
    this.serial = opening.then(()=>{}).catch(()=>{})
    return opening
  }

  // Invalidate callbacks and discard unsent PCM immediately, including on a
  // stop that races an in-flight create/start. Only device teardown is async.
  stop():Promise<void> {
    ++this.epoch
    this.running = false
    this.sending = false
    clearInterval(this.timer)
    this.timer = -1
    this.discardAudio()
    this.serial = this.releaseAfter(this.serial)
    return this.serial
  }

  private async releaseAfter(prior:Promise<void>):Promise<void> {
    await prior
    const c = this.capture
    this.capture = undefined
    if (!c) return
    try { c.off('readData') } catch {}
    try { c.off('audioInterrupt') } catch {}
    try { c.off('stateChange') } catch {}
    try { if (c.state === audio.AudioState.STATE_RUNNING) await c.stop() } catch {}
    try { await c.release() } catch {}
  }

  private fail(id:number, failure:Failure, message:string, code:number):void {
    if (id !== this.epoch) return
    this.stop()
    failure(message,code)
  }

  private async open(closed:Promise<void>, id:number, ctx:common.UIAbilityContext,
    send:Sender, failure:Failure):Promise<boolean> {
    await closed
    if (id !== this.epoch) return false
    try {
      if (!granted(ctx)) {
        this.fail(id,failure,'未获得麦克风权限',201)
        return false
      }
      const options:audio.AudioCapturerOptions = {
        streamInfo:{
          samplingRate:audio.AudioSamplingRate.SAMPLE_RATE_48000,
          channels:audio.AudioChannel.CHANNEL_1,
          sampleFormat:audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType:audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo:{source:audio.SourceType.SOURCE_TYPE_MIC,capturerFlags:0}
      }
      const c = await audio.createAudioCapturer(options)
      this.capture = c
      if (id !== this.epoch) return false
      const stream = c.getStreamInfoSync()
      if (stream.samplingRate !== options.streamInfo.samplingRate || stream.channels !== options.streamInfo.channels ||
        stream.sampleFormat !== options.streamInfo.sampleFormat || stream.encodingType !== options.streamInfo.encodingType) {
        this.fail(id,failure,'麦克风不支持当前音频格式',-2101)
        return false
      }
      c.on('audioInterrupt',(event:audio.InterruptEvent)=>{
        if (event.eventType === audio.InterruptType.INTERRUPT_TYPE_BEGIN) {
          this.fail(id,failure,'麦克风被系统中断',event.hintType)
        }
      })
      c.on('stateChange',(state:audio.AudioState)=>{
        if (state === audio.AudioState.STATE_STOPPED || state === audio.AudioState.STATE_RELEASED ||
          state === audio.AudioState.STATE_PAUSED || state === audio.AudioState.STATE_INVALID) {
          this.fail(id,failure,'麦克风已停止',state)
        }
      })
      c.on('readData',(data:ArrayBuffer)=>{
        if (id !== this.epoch || !this.running) return
        try { this.read(id,data,ctx,send,failure) }
        catch (error) { this.fail(id,failure,'麦克风数据异常',(error as BusinessError).code ?? -2102) }
      })
      await c.start()
      if (id !== this.epoch) return false
      this.lastRead = now()
      this.running = true
      this.timer = setInterval(()=>{
        if (id !== this.epoch) return
        try {
          if (!granted(ctx)) this.fail(id,failure,'麦克风权限已撤销',201)
          else if (now()-this.lastRead > noDataLimit) this.fail(id,failure,'麦克风未返回音频',-2103)
        } catch { this.fail(id,failure,'无法确认麦克风状态',-2104) }
      },300)
      return true
    } catch (error) {
      this.fail(id,failure,'无法启动麦克风，请检查权限及音频设备',(error as BusinessError).code ?? -2105)
      return false
    }
  }

  private read(id:number, data:ArrayBuffer, ctx:common.UIAbilityContext, send:Sender, failure:Failure):void {
    if (data.byteLength === 0) return
    const t = now()
    if (data.byteLength % 2 !== 0 || data.byteLength > maxPackets*bytes || t-this.lastRead > noDataLimit) {
      this.fail(id,failure,'音频采集异常或延迟过长',-2106)
      return
    }
    this.lastRead = t
    if(this.suppressed || t<this.ignoreUntil)return
    // The source buffer belongs to AudioKit. Copy it before returning.
    const input = new Uint8Array(data)
    let offset = 0
    while (offset < input.length) {
      const count = Math.min(bytes-this.filled,input.length-offset)
      this.block.set(input.subarray(offset,offset+count),this.filled)
      offset += count
      this.filled += count
      if (this.filled !== bytes) continue
      if (this.queue.length >= maxPackets) {
        this.fail(id,failure,'语音发送积压，已停止',-2107)
        return
      }
      const pcm = new Int16Array(this.block.buffer)
      let sum = 0
      for (let n=0;n<samples;n++) sum += pcm[n]*pcm[n]
      this.meter = Math.min(100,Math.round(Math.sqrt(sum/samples)*100/8192))
      const packet:Packet = {data:this.block,at:t}
      this.queue.push(packet)
      this.filled = 0
      this.block = new Uint8Array(bytes)
    }
    if (!this.sending && this.queue.length>0) this.flush(id,ctx,send,failure)
  }

  private async flush(id:number, ctx:common.UIAbilityContext, send:Sender, failure:Failure):Promise<void> {
    this.sending = true
    try {
      while (id===this.epoch && this.running && this.queue.length>0) {
        if (!granted(ctx)) {this.fail(id,failure,'麦克风权限已撤销',201);return}
        const packet = this.queue[0]
        if (now()-packet.at > maxPackets*40) {
          this.fail(id,failure,'语音数据已过期，已停止',-2108)
          return
        }
        const encoded = this.encoding.encodeToStringSync(packet.data)
        packet.data.fill(0)
        this.queue.shift()
        await send(encoded)
      }
    } catch (error) {
      this.fail(id,failure,'语音发送中断',(error as BusinessError).code ?? -2109)
    } finally {
      if (id===this.epoch) this.sending = false
    }
  }
}
