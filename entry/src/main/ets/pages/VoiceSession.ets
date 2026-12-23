import { common } from '@kit.AbilityKit'
import { DesktopControl } from './DesktopControl'
import { VoiceMic } from './VoiceMic'

// The UI, native recorder and remote audio channel each have a separate lifetime.
export class VoiceSession {
  private mic:VoiceMic=new VoiceMic()
  suppressForPlayback(value:boolean):void {this.mic.suppress(value)}
  private ctx:common.UIAbilityContext
  private driver:DesktopControl
  private id:number
  private run:(script:string)=>Promise<string>
  private note:(step:string,msg:string,rc:number)=>void
  private recording:(value:boolean)=>void
  private fail:(msg:string)=>void
  private serial:number=0
  private ready:boolean=false
  private disposed:boolean=false
  private switching:boolean=false
  private acknowledged:boolean=false
  private audioSent:boolean=false
  private sound:boolean=false
  private waitingSince:number=0
  private lastTurn:number=0
  private audioIssue:number=0
  confirmed():boolean{return this.ready && this.enabled}
  private enabled:boolean=false
  private started:boolean=false
  private paused:boolean=false
  private continuing:boolean=false

  constructor(ctx:common.UIAbilityContext,driver:DesktopControl,id:number,
    run:(script:string)=>Promise<string>,note:(step:string,msg:string,rc:number)=>void,
    recording:(value:boolean)=>void,fail:(msg:string)=>void){
    this.ctx=ctx
    this.driver=driver
    this.id=id
    this.run=run
    this.note=note
    this.recording=recording
    this.fail=fail
  }
  active():boolean{return this.started}
  isPaused():boolean{return this.paused}
  listening():boolean{return this.enabled}
  level():number{return this.enabled?this.mic.level()/100:0}
  canContinue():boolean{return this.paused && this.driver.voiceTurn()>0 && this.audioSent && this.sound}
  private live(n:number):boolean{return !this.disposed && n===this.serial}
  private closeMic():void{
    this.serial++
    this.ready=false
    this.audioIssue=0
    this.switching=false
    this.mic.stop()
    if(this.enabled){
      this.enabled=false
      this.recording(false)
    }
  }
  stop():void {
    if(this.disposed)return
    this.disposed=true
    this.closeMic()
    this.started=false
    this.paused=false
    this.note('voiceClose','已关闭语音',0)
  }
  interrupted():void {
    if(this.disposed)return
    this.paused=true
    this.closeMic()
    this.note('voiceHold',this.canContinue()?'已打断 · 继续或点麦克风换任务':'已打断 · 点麦克风重新开始',0)
  }
  interrupt():void {
    if(this.disposed)return
    this.driver.pauseVoice()
  }
  holdForRecovery():boolean{
    if(this.disposed || !this.driver.holdForRecovery())return false
    this.sound=false
    this.audioSent=false
    this.acknowledged=false
    this.continuing=false
    this.interrupted()
    return true
  }
  resume(clip:boolean):void{
    if(this.disposed || !this.canContinue() || this.switching)return
    if(!this.driver.beginVoice(clip,true)){this.fail('无法继续，请检查共享');return}
    this.paused=false
    this.continuing=true
    this.acknowledged=false
    this.ready=false
    this.waitingSince=0
    this.note('voiceResume','将继续上次任务 · 麦克风关闭',0)
  }
  private async send(serial:number,pcm:string):Promise<void>{
    if(!this.live(serial) || !this.ready || !this.enabled || !this.driver.voiceActive())return
    const turn=this.driver.voiceTurn()
    const status=await this.run('sky.mic('+this.id+','+turn+',"'+pcm+'")')
    if(!this.live(serial) || turn!==this.driver.voiceTurn())return
    if(status==='wait')return
    if(status!=='yes')throw new Error('audio')
    if(!this.audioSent){
      this.audioSent=true
      this.note('voiceAudio','音频已交给实时通道',0)
    }
    if(!this.sound && this.mic.level()>0){
      this.sound=true
      this.note('voiceLevel','检测到麦克风声音',0)
    }
  }
  async toggle(clip:boolean):Promise<void> {
    if(this.disposed || this.switching)return
    if(this.enabled){
      if(!this.driver.voiceActive() || !this.ready){this.interrupt();return}
      this.closeMic()
      const stamp=this.serial
      this.switching=true
      const muted=await this.run('sky.mute('+this.id+','+this.driver.voiceTurn()+')')
      if(!this.live(stamp))return
      this.switching=false
      if(muted!=='yes'){this.fail('未能确认静音，已断开');return}
      this.note('voiceMute','麦克风关闭 · 任务仍可执行',0)
      return
    }
    const fresh=!this.started || this.paused
    if(!fresh && (!this.driver.voiceActive() || !this.acknowledged))return
    this.switching=true
    const stamp=++this.serial
    this.ready=false
    if(fresh){
      this.sound=false
      this.acknowledged=false
      this.continuing=false
      this.waitingSince=0
      if(!this.driver.beginVoice(clip,false)){this.fail('桌面尚未就绪');return}
      this.started=true
      this.paused=false
      this.audioSent=false
    }else{
      const opened=await this.run('sky.unmute('+this.id+','+this.driver.voiceTurn()+')')
      if(!this.live(stamp))return
      if(opened!=='yes'){this.fail('无法恢复收音');return}
      this.ready=true
    }
    this.note('voiceStart','正在打开麦克风',0)
    const ok=await this.mic.start(this.ctx,(b64:string)=>this.send(stamp,b64),
      (why:string,rc:number)=>{
        if(this.live(stamp)){
          this.note('voiceError',why,rc)
          if(!this.acknowledged && rc!==201 && rc!==-2104 && rc!==-2109){
            this.driver.pauseVoice()
            this.note('voiceRetry',why+' · 仍在共享，点开始说话重试',rc)
          }else this.fail(why)
        }
      })
    if(!this.live(stamp))return
    this.switching=false
    if(!ok){this.driver.pauseVoice();this.note('voiceRetry','麦克风未能启动 · 仍在共享，可重试',-2105);return}
    this.enabled=true
    this.recording(true)
    this.note('voiceMic',this.ready?'正在听 · 请说话':'麦克风已开 · 等待任务通道',0)
  }
  async poll():Promise<void> {
    if(this.disposed || this.paused || !this.driver.voiceActive())return
    const turn=this.driver.voiceTurn()
    if(turn!==this.lastTurn){
      this.lastTurn=turn
      this.waitingSince=Date.now()
    }
    const stamp=this.serial
    const state=await this.run('sky.voice('+this.id+','+turn+')')
    if(!this.live(stamp) || this.driver.voiceTurn()!==turn || this.paused)return
    if(state==='error' || state==='paused'){this.fail('实时语音通道不可用');return}
    if(state==='wait'){
      if(this.acknowledged){this.acknowledged=false;this.ready=false;this.waitingSince=Date.now()}
      const reason=Number(await this.run('sky.audioReason('+this.id+','+turn+')'))
      if(!this.live(stamp) || this.driver.voiceTurn()!==turn || this.paused)return
      if(reason!==this.audioIssue){
        this.audioIssue=reason
        this.note('voicePending',this.driver.gateReason(reason)+' · 等待中',reason)
      }
      if(Date.now()-this.waitingSince>30000)this.driver.retryVoice(reason)
      return
    }
    if(!this.acknowledged && (state==='ready' || (this.continuing && state==='muted'))){
      this.audioIssue=0
      this.acknowledged=true
      this.ready=state==='ready'
      this.note('voiceAck',this.continuing?'已请求继续 · 麦克风关闭':this.enabled?'正在听 · 请说话':'等待麦克风开启',0)
    }
  }
}
