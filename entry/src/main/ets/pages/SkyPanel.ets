import { BackButton } from './BackButton'
import { About, Licenses, PrivacyPolicy } from './About'
import { Segments, SubmitButton } from './ActionControls'
import { ScreenLease, NEED, HELD, INPUT_NEEDED } from './ScreenLease'
import { desk, keys } from '../Desktop'
import { ControlSettings } from './ControlSettings'
import { FloatHost } from './FloatHost'
import { VoiceSession } from './VoiceSession'
import { SpeechOutput, SpeechLine } from './SpeechOutput'
import { SpeechPanel } from './SpeechPanel'
import { allowMic } from './VoiceMic'
import { DesktopControl, ScreenMap } from './DesktopControl'
import { display } from '@kit.ArkUI'
import { webview } from '@kit.ArkWeb'
import { common } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import { image } from '@kit.ImageKit'
import { SkyClient, verificationPage } from './SkyClient'
import { UsageCard } from './UsageCard'
import probe from 'libprobe.so'

const green='#206EDF'
const ink='#202935'
const muted='#586575'
const soft='#F2F6FC'
const red='#A83E32'

interface CloudFeedback {
  speech?:SpeechLine[]
  more?:boolean
  revision:number
  label:string
  reply:string
  safety:string
}

@Component
export struct SkyPanel {
  client: SkyClient = new SkyClient()
  onLog: (step:string,state:string,code:number,ms?:number)=>void = ()=>{}
  onShare: (value:boolean)=>void = ()=>{}
  showMain:()=>void=()=>{}
  showExport:()=>void=()=>{}
  onInput:(value:boolean)=>void=()=>{}
  onBindStop?:(cb?:()=>void)=>void
  @State private desktop:boolean=true
  @State private preparing:boolean=false
  @State private running:boolean=false
  @State private allowClip:boolean=false
  @State private tally:number=0
  @State private finished:boolean=false
  @State private emergency:string=''
  exportNow:()=>Promise<string>=()=>Promise.resolve('请到记录页导出')
  @Prop audioWarning:string=''
  @State private waitingFor:string=''
  @State private feedback:string=''
  private floatingReply:string=''
  private feedbackKind:string=''
  private feedbackRevision:number=-1
  private feedbackGeneration:number=0
  private feedbackFailed:boolean=false
  private options:ControlSettings=new ControlSettings()
  @State private finishingSpeech:boolean=false
  private dismissAfterSpeech:boolean=false
  private output:SpeechOutput=new SpeechOutput()
  @State private speaker:string=''
  @State private switchVoice:string=''
  @State private speakerNotice:string=''
  private prepareOutput():void{
    if(!this.output.prefs.load(this.mainCtx()))this.speakerNotice='未能读取语音设置，本次关闭朗读'
    this.output.metric=(step:string,code:number,ms:number)=>this.onLog(step,'',code,ms)
    this.output.echo=(active:boolean)=>this.voice?.suppressForPlayback(active)
    this.output.completed=()=>{
      if(this.feedbackKind==='reply'){
        this.floatingReply=this.output.replyFinished()?'':this.output.unread(this.feedback)
      }
      this.syncBar()
    }
    this.output.changed=()=>{
      if(!this.visible)return
      this.speakerNotice=this.output.warning
      this.syncBar()
    }
  }
  @State private effort:number=2
  @State private pace:number=0
  @State private voiceClipboard:boolean=false
  @State private alternatePaste:boolean=false
  @State private prefWarning:string=''
  private effortNames:string[]=['最快','快速','均衡','细致','深入']
  private paceNames:string[]=['原速','舒缓','慢速']
  private restorePreferences():void{
    this.prefWarning=this.options.load(this.mainCtx())?'':'暂时无法读取偏好，语音控制不使用剪贴板'
    this.reflectPreferences()
  }
  private reflectPreferences():void{
    this.effort=this.options.effort
    this.pace=this.options.pace
    this.voiceClipboard=this.options.voiceClipboard
    this.alternatePaste=this.options.alternatePaste
  }
  private savePreferences(effort:number,pace:number,clipboard:boolean,alternate:boolean):void{
    if(this.busy || this.launching)return
    const ok=this.options.save(effort,pace,clipboard,alternate)
    this.reflectPreferences()
    this.prefWarning=ok?'':'设置未能保存，已保留原选择'
  }
  private chooseAlternatePaste(value:boolean):void{
    if(this.alternatePaste!==value)this.savePreferences(this.effort,this.pace,this.voiceClipboard,value)
  }
  private chooseVoiceClipboard(value:boolean):void{
    if(this.voiceClipboard!==value)this.savePreferences(this.effort,this.pace,value,this.alternatePaste)
  }
  private chooseSpeed(cloud:boolean,index:number):void{
    this.savePreferences(cloud?index:this.effort,cloud?this.pace:index,this.voiceClipboard,this.alternatePaste)
  }
  private clearFeedback():void{
    this.output?.interrupt()
    this.feedbackGeneration++
    this.feedback=''
    this.floatingReply=''
    this.feedbackKind=''
  }
  // Never pass a received string to diagnostics, a URL or an executable script.
  private async readFeedback(id:number,closing:boolean=false,lastTurn:number=0):Promise<void>{
    const generation=this.feedbackGeneration
    try{
      // Closing reads and releases the previous session atomically. A hangup
      // inside sky.next() can close the media before the next regular poll.
      const script=closing?'sky.closeFeedback('+(id-1)+','+this.feedbackRevision+(lastTurn>0?','+lastTurn:'')+')':
        'sky.feedback('+id+','+this.feedbackRevision+(this.output?.prefs.enabled?',true':'')+')'
      const raw=await this.js(script)
      if(!this.visible || id!==this.epoch || generation!==this.feedbackGeneration || !raw || raw.length>160000)return
      const item=JSON.parse(raw) as CloudFeedback
      if(!Number.isSafeInteger(item.revision) || item.revision<this.feedbackRevision ||
        typeof item.safety!=='string' || typeof item.reply!=='string' || typeof item.label!=='string')return
      if(this.voice?.isPaused())return
      if(closing && lastTurn>0 && !item.safety && Array.isArray(item.speech)){
        this.output.accept(id-1,lastTurn,item.speech)
        if(item.more===true){await this.readFeedback(id,true,lastTurn);return}
      }
      if(!closing && !this.recovering && this.driver?.voiceActive() && this.output.prefs.enabled){
        if(item.safety)this.output.suspend()
        else if(Array.isArray(item.speech)){
          const turn=this.driver.voiceTurn()
          this.output.begin(id,turn)
          this.output.accept(id,turn,item.speech)
        }
      }
      // Identical text can belong to another spoken request. Audio events
      // can advance the task even when the display revision stays the same.
      if(item.revision===this.feedbackRevision){
        if(item.speech?.length && this.feedbackKind==='reply'){
          this.floatingReply=this.output.unread(this.feedback)
          this.syncBar()
        }
        return
      }
      this.feedbackRevision=item.revision
      const kind=item.safety?'safety':item.reply?'reply':item.label?'label':''
      this.feedbackKind=kind
      this.feedback=(item.safety||item.reply||item.label).trim().slice(-6000)
      // Keep the full main-window reply, but never reintroduce audio that
      // finished before this cumulative snapshot arrived.
      this.floatingReply=kind==='reply'?(this.output?.unread(this.feedback)??this.feedback):''
      if(kind)this.onLog('cloudFeedback',kind==='safety'?'收到安全状态':kind==='reply'?'收到文字回复':'收到操作进度',0)
      this.syncBar()
    }catch{
      if(closing){
        // If fetching the final message failed, still close that exact peer.
        if(id===this.epoch){
          try{await this.js('sky.stopIfCurrent('+(id-1)+')')}catch{}
        }
        return
      }
      if(id!==this.epoch || this.feedbackFailed)return
      this.feedbackFailed=true
      this.onLog('cloudFeedback','本轮文字反馈读取异常',-1)
    }
  }
  private bubble():string{
    if(this.speakerNotice && !this.held && !this.recovering && this.feedbackKind!=='safety')return this.speakerNotice
    if(this.usageBanner && !this.recovering && !this.held && !this.waitingFor && this.feedbackKind!=='safety')return this.usageBanner
    if(!this.feedback || this.held || this.exporting || (this.waitingFor && this.feedbackKind!=='safety'))return ''
    if(this.feedbackKind!=='safety' && this.output?.replyFinished())return ''
    const text=this.feedbackKind==='reply'?this.floatingReply:this.feedback.trim()
    return text?'Skydive · '+text:''
  }
  private barSummary(status:string):string{
    // VoiceBar otherwise displays the last status in place of empty feedback.
    // Keep actionable warnings, paused controls and recovery messages visible.
    if(!this.output.replyFinished() || this.held || this.recovering || this.exporting ||
      this.audioWarning || this.speakerNotice || this.feedbackKind==='safety' ||
      /失败|错误|请移开|授权已|中断|未能|停滞|请松开|请检查|已打断|等待新画面|拒绝|受限/.test(status))return status
    return ''
  }
  private summary():string{
    if(this.finishingSpeech)return '操控已结束，正在朗读 · 点停止可打断'
    if(this.recovering)return '连接恢复中'
    if(this.speakerNotice && !this.held)return this.speakerNotice
    if(this.speaker==='playing')return '正在朗读 · 点麦克风打断并说新任务'
    const status=this.waitingFor && !this.held && this.running?(this.isMuted?'静音':this.voice?.confirmed()?'正在听':'语音中')+' · '+this.waitingFor:this.voiceNote
    const stage=this.published && this.running && !this.held && !this.waitingFor?' · '+this.videoState:''
    return status+stage+(this.audioWarning?' · '+this.audioWarning:'')
  }
  onMic:(active:boolean)=>void=()=>{}
  @State private speech:boolean=true
  @State private launching:boolean=false
  @State private starting:boolean=false
  @State private startOK:boolean=false
  private startTimer:number=-1
  @State private voiceNote:string='登录后点「开始语音控制」'
  @State private isMuted:boolean=true
  @State private held:boolean=false
  @State private barMode:string=''
  @State private meter:number=0
  @State private exporting:boolean=false
  private voice?:VoiceSession
  private bar:FloatHost=new FloatHost()
  private pulse:number=-1
  private autoVoice:boolean=false
  private floatingSession:boolean=false
  private foldQueued:boolean=false
  private autoFolded:boolean=false
  private foregroundAuth:boolean=false
  private mainCtx():common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }
  private syncBar():void {
    if(!this.visible || !this.speech)return
    const active=this.voice?.active()??false
    const paused=this.voice?.isPaused()??false
    const recording=this.voice?.listening()??false
    this.isMuted=!recording
    this.held=paused
    this.running=active
    this.speaker=this.finishingSpeech?'playing':active && !paused && this.output.prefs.enabled?
      (this.output.muted?'muted':this.output.playing?'playing':'on'):''
    this.switchVoice=paused && !this.recovering && this.output.prefs.canSwitch()?
      (this.output.prefs.local?'切换到千问（发送文字并计费）':'切换到鸿蒙离线'):''
    this.meter=this.voice?.level()??0
    if(this.barMode){
      this.bar.update(this.barSummary(this.summary()),recording,this.voice?.canContinue()??false,
        active && !paused,this.meter,this.connected && this.published && !!this.voice && !this.exporting && !this.recovering,this.bubble(),this.busy || this.launching,this.speaker)
    }
  }
  private speakStatus(msg:string):void{
    this.voiceNote=msg
    this.syncBar()
  }
  @State private screenState:string='未开启屏幕共享'
  @State private recovering:boolean=false
  private recoveryLimit:number=-1
  @State private parking:boolean=false
  private parkTimer:number=-1
  @State private shortcutEnabled:boolean=false
  @State private shortcut:string=''
  @State private shortcutIndex:number=0
  @State private shortcutWarning:string=''
  @State private trayReady:boolean=false
  private lease:ScreenLease=new ScreenLease((state:string,rc:number,ms:number)=>{
    this.screenState=state
    if(state===HELD && this.visible && desk.ready && !this.launching && !this.busy){
      try{this.bar.prepare(this.mainCtx())}catch{}
    }
    this.onLog('screen',state,rc,ms)
    this.refreshTray()
  },()=>this.disconnect('共享已失效，需重新授权'))
  private refreshTray():void{
    const working=this.launching || this.busy
    const active=this.connected && this.published
    const status=this.recovering?'连接恢复中':active?'操控中 · 共享中':working?'连接中 · '+this.screenState:this.screenState
    desk.update(status,active?'断开操控':working?'取消连接':'开始操控')
  }
  private setupDesktop():void{
    desk.onUpdate=()=>{
      this.shortcutEnabled=desk.enabled
      this.shortcutIndex=desk.index
      this.shortcut=keys[desk.index]
      this.shortcutWarning=desk.warning
      this.trayReady=desk.ready
    }
    desk.onUpdate()
    desk.onReopen=()=>{
      if(!this.visible)return false
      if(this.busy || this.launching)return true
      if(!desk.parked || this.parking || this.exporting ||
         this.login!=='in' || !this.client.signedIn() || !this.lease.readyForReopen())return false
      this.control('重新打开FRIDAY',true)
      return true
    }
    desk.onStop=()=>{
      this.bar.dispose()
      this.disconnect('退出FRIDAY')
      this.lease.release()
      this.releaseBar()
    }
    const first=desk.bind((source:string,startOnly:boolean)=>this.control(source,startOnly))
    if(first)this.onLog('source','打开FRIDAY',0)
    this.refreshTray()
    desk.deliver()
  }
  private cancelParking(message:string):void{
    if(!this.parking)return
    this.parking=false
    ++this.epoch
    clearTimeout(this.parkTimer)
    this.lease.release()
    this.launchWarning=message
  }
  private async runInBackground():Promise<void>{
    if(this.parking || !this.visible || this.pane!=='home' || this.busy || this.launching ||
       this.exporting || this.login==='pending')return
    this.parking=true
    this.launchWarning=''
    const id=++this.epoch
    this.parkTimer=setTimeout(()=>{
      if(this.epoch===id)this.cancelParking('后台授权超时，请重试')
    },90000)
    this.onLog('source','后台运行',0)
    try{
      const ok=await this.lease.request(true)
      if(!this.visible || this.epoch!==id || this.pane!=='home' || this.busy || this.launching)return
      if(!ok || this.screenState!==HELD){
        this.launchWarning=this.screenState===INPUT_NEEDED?'桌面控制未获授权，请点「后台运行」重试':'未完成共享授权，未进入后台'
        return
      }
      const hidden=await desk.background()
      if(!hidden && this.epoch===id)this.launchWarning='已就绪，窗口未能收起，请手动最小化'
    }catch{
      if(this.visible && this.epoch===id)this.launchWarning='后台运行未完成，请重试'
    }finally{
      if(this.epoch===id){clearTimeout(this.parkTimer);this.parking=false}
    }
  }
  private control(source:string,startOnly:boolean):void{
    const floating=source==='快捷键' || source==='重新打开FRIDAY'
    this.onLog('source',source,0)
    if(this.busy || this.launching || this.finishingSpeech){
      if(!startOnly){
        if(floating)this.floatingSession=true
        this.disconnect(this.starting?'已取消连接':'已停止操控')
      }
      return
    }
    if(this.login==='pending' || this.exporting || this.parking)return
    if(floating && (this.login!=='in' || !this.client.signedIn())){
      desk.update('请先打开FRIDAY登录','开始操控')
      return
    }
    this.floatingSession=floating
    if(!floating)this.showMain()
    if(this.pane!=='home')this.go('home')
    if(this.login!=='in')desk.front().catch(()=>{})
    this.voiceLaunch()
  }
  private async authorize(id:number):Promise<boolean>{
    if(!this.floatingSession && (this.screenState==='未开启屏幕共享' || this.screenState===NEED || this.screenState===INPUT_NEEDED || desk.hidden)){
      await desk.front().catch(()=>{})
      if(id!==this.epoch)return false
    }
    const approved=await this.lease.request(false)
    if(!approved || id!==this.epoch)return false
    for(let i=0;!this.ready && id===this.epoch && i<100;i++){
      await new Promise<void>((done)=>setTimeout(done,100))
    }
    return this.ready && this.visible && id===this.epoch
  }
  private async releaseBar(restoreMain:boolean=true):Promise<void>{
    this.foldQueued=false
    this.autoFolded=false
    clearInterval(this.pulse)
    this.pulse=-1
    this.barMode=''
    try{await this.bar.close(restoreMain)}catch{}
  }
  // Only the independent bar can keep the stop button reachable when folded.
  private async foldVoiceWindow(id:number):Promise<void>{
    if(!this.foldQueued || this.barMode!=='float' || !this.visible || id!==this.epoch)return
    this.foldQueued=false
    this.autoFolded=true
    let folded=false
    try{folded=await this.bar.fold()}catch{}
    if(!this.visible || this.barMode!=='float' || id!==this.epoch || !this.autoFolded)return
    this.autoFolded=folded
    this.onLog('voiceFold',folded?'已自动收起主窗口':'未能自动收起，保留主窗口',folded?0:-1)
  }
  private foregroundForAuthorization():void{
    // A rejected API call (not a user denial) may require a foreground window.
    // No second request here. Keep the main window for the next manual launch.
    if(!this.autoFolded || !this.speech || this.published || this.foregroundAuth)return
    this.foregroundAuth=true
    this.onLog('voiceFold','授权请求未受理，下次共享就绪后收起主窗口',0)
  }
  private async voiceLaunch():Promise<void>{
    if(!this.visible || this.pane!=='home' || this.busy || this.launching || this.parking || this.exporting)return
    if(this.login!=='in' || !this.client.signedIn()){
      if(this.login==='in')this.login='out'
      this.go('account')
      return
    }
    if(this.client.usageHold){
      this.launchWarning=this.client.usageHold
      if(this.floatingSession)desk.update(this.launchWarning,'开始操控')
      this.floatingSession=false
      return
    }
    this.speech=true
    this.desktop=true
    this.finishingSpeech=false
    this.dismissAfterSpeech=false
    this.launching=true
    this.starting=true
    this.startOK=false
    this.refreshTray()
    this.clearFeedback()
    // Apply the saved clipboard preference to this voice session.
    this.allowClip=this.voiceClipboard
    this.foldQueued=!this.floatingSession
    this.autoFolded=false
    this.launchWarning=''
    const id=this.epoch
    this.finished=false
    // connect() advances epoch once. A cancelled attempt cannot end its successor.
    const deadline=setTimeout(()=>{
      if(this.startTimer===deadline && this.starting && (id===this.epoch || id+1===this.epoch)){
        this.disconnect('语音控制连接超时，请重试',0,true)
      }
    },90000)
    this.startTimer=deadline
    try{
      if(!await this.authorize(id)){
        if(id===this.epoch)this.disconnect(this.screenState===INPUT_NEEDED?'桌面控制未获授权，采屏仍暂停':this.ready?'未取得共享授权，需重新授权':'实时通道未就绪')
        return
      }
      this.speakStatus('请先允许本次使用麦克风')
      const granted=await allowMic(this.mainCtx())
      if(!this.visible || id!==this.epoch)return
      this.onLog('voicePermission',granted?'麦克风权限已确认':'麦克风未获授权',granted?0:201)
      if(!granted){this.launchWarning='麦克风未获授权，未启动操控';this.disconnect(this.launchWarning);return}
      if(this.barMode==='float')await this.bar.recenter()
      if(id!==this.epoch || !this.visible)return
      if(this.barMode!=='float'){
        try{
          const mode=await this.bar.open(this.mainCtx(),(action:string)=>this.barAction(action),(step:string,status:string,rc:number)=>this.onLog(step,status,rc))
          if(!this.visible || id!==this.epoch)return
          this.barMode=mode
          this.onLog('voiceBar','已开启置顶浮窗',0)
        }catch(error){
          if(!this.visible || id!==this.epoch)return
          if(this.floatingSession){
            this.disconnect('浮窗未能显示，本次未连接')
            desk.update('浮窗未能显示，请打开FRIDAY','开始操控')
            return
          }
          this.barMode='inline'
          this.onLog('voiceBar','系统未允许独立浮窗，使用主窗口控制条',(error as BusinessError).code??-1)
        }
      }
      clearInterval(this.pulse)
      this.pulse=setInterval(()=>this.syncBar(),150)
      if(!this.visible || id!==this.epoch)return
      if(this.barMode==='float')this.bar.excludeFromCapture()
      if(!await this.lease.activate() || id!==this.epoch){
        if(id===this.epoch)this.disconnect('共享无法恢复，需重新授权')
        return
      }
      if(this.barMode==='float')this.bar.excludeFromCapture()
      this.speakStatus('正在连接 Skydive')
      if(this.barMode!=='float')this.foldQueued=false
      if(!this.foregroundAuth)await this.foldVoiceWindow(id)
      if(!this.visible || id!==this.epoch)return
      this.autoVoice=true
      await this.connect()
    }catch{
      if(this.visible && id===this.epoch){
        this.launchWarning='无法开启语音，请检查麦克风权限'
        this.disconnect(this.launchWarning)
      }
    }finally{
      if(id!==this.epoch && id+1!==this.epoch)return
      if(id!==this.epoch && !this.busy)return
      this.launching=false
      this.refreshTray()
      if(!this.busy){
        this.lease.pause()
        this.allowClip=false
        this.autoVoice=false
        this.foldQueued=false
        if(this.pane!=='home' && this.barMode)this.releaseBar()
      }
    }
  }
  private barAction(action:string):void {
    this.handleBar(action).catch(()=>{
      if(this.busy)this.disconnect('浮窗或语音操作失败')
      else this.speakStatus('浮窗操作失败，请回主窗口')
    })
  }
  private async handleBar(action:string):Promise<void>{
    if(!this.visible || !this.speech)return
    if(action==='closed'){
      this.autoFolded=false
      this.disconnect('语音浮窗已关闭')
      await this.releaseBar()
      return
    }
    if(action==='stop' || (this.finishingSpeech && (action==='speaker' || action==='mic' || action==='interrupt'))){
      this.disconnect('已停止语音、共享和输入')
      return
    }
    if(action==='main'){
      this.foldQueued=false
      this.autoFolded=false
      if(this.floatingSession && desk.hidden)await desk.front()
      else await this.bar.front()
      return
    }
    if(this.exporting)return
    if(action==='export'){
      this.exporting=true
      try{
        this.disconnect('导出前已停止语音、共享和输入')
        this.speakStatus('请选择日志保存位置')
        if(this.barMode==='float'){
          try{await this.bar.front()}catch{}
        }
        const msg=await this.exportNow()
        if(this.visible)this.speakStatus(msg)
      }finally{this.exporting=false}
      return
    }
    if(action==='fold'){
      this.foldQueued=false
      if(!await this.bar.fold())this.speakStatus('请保留主窗口，可直接说出任务')
      return
    }
    const voice=this.voice
    if(!voice || !this.published || !this.connected || this.recovering)return
    if(action==='speaker' && this.output.prefs.enabled)this.output.toggleMute()
    if(action==='mic' && this.output?.playing){
      this.output.interrupt()
      voice.interrupt()
    }
    if(action==='interrupt')voice.interrupt()
    if(action==='resume')voice.resume(this.allowClip)
    if(action==='mic')await voice.toggle(this.allowClip)
    this.syncBar()
  }
  private overControls(x:number,y:number):boolean{
    if(this.barMode!=='inline')return this.bar.contains(x,y)
    try{
      const rect=this.getUIContext().getComponentUtils().getRectangleById('voiceControls')
      const left=rect.screenOffset.x
      const top=rect.screenOffset.y
      return x>=left-4 && x<=left+rect.size.width+4 && y>=top-4 && y<=top+rect.size.height+4
    }catch{return true}
  }
  private bindVoice(driver:DesktopControl,id:number):void{
    this.voice=new VoiceSession(this.mainCtx(),driver,id,
      (script:string):Promise<string>=>id===this.epoch?this.js(script):Promise.resolve('no'),
      (step:string,msg:string,code:number)=>{
        if(id!==this.epoch)return
        this.onLog(step,msg,code)
        if(step==='voiceHold')this.clearFeedback()
        if(step==='voiceAck' && !this.recovering){
          // The service must have acknowledged the current microphone turn.
          if(this.starting && this.voice?.confirmed() && this.connected && this.published && driver.voiceActive()){
            if(!this.lease.live()){this.disconnect('共享或输入授权已失效，需重新授权',0,true);return}
            this.finishStart(true)
          }
          this.output.begin(id,driver.voiceTurn())
        }
        if(step==='voiceHold' || step==='voiceRetry' || step==='voiceMute'){
          this.finishStart(false)
        }
        if(step==='voiceLevel')this.speakStatus('正在听 · 已拾音，等待指令')
        else if(step!=='voiceAudio')this.speakStatus(msg)
      },(value:boolean)=>{if(id===this.epoch)this.onMic(value)},
      (msg:string)=>{if(id===this.epoch)this.disconnect(msg,0,true,msg.startsWith('云端已停止') || msg==='实时语音通道不可用')})
    driver.configureVoice((x:number,y:number)=>this.overControls(x,y),()=>this.voice?.interrupted(),
      (send:(ready:()=>boolean)=>Promise<number>):Promise<number>=>{
        if(id!==this.epoch || this.barMode!=='float' || !this.visible)return Promise.resolve(-1014)
        return this.bar.passPointer(send)
      })
  }
  private map?:ScreenMap
  private driver?:DesktopControl
  private async prepareDesktop():Promise<void>{
    if(!this.connected || !this.desktop || this.preparing || this.sharing)return
    const id=this.epoch
    this.preparing=true
    this.emergency=''
    this.tally=0
    try{
      const ds=await display.getAllDisplays()
      if(id!==this.epoch)return
      this.map=new ScreenMap(display.getDefaultDisplaySync())
      const issue=this.map.issue(ds)
      if(issue){this.disconnect(issue);return}
      const ctx=this.getUIContext().getHostContext() as common.UIAbilityContext
      this.driver=new DesktopControl(ctx.windowStage.getMainWindowSync(),this.map,id,()=>{
        if(id===this.epoch)this.share()
      },(script:string):Promise<string>=>id===this.epoch?this.js(script):Promise.resolve('no'),
      (step:string,msg:string,rc:number)=>{
        if(id!==this.epoch)return
        if(step==='desktopRequest' && rc===0)this.onInput(true)
        if(step==='desktopRequest' && rc!==0 && rc!==3900008)this.foregroundForAuthorization()
        if(step==='desktopStop')this.onInput(rc!==0)
        if(step==='desktopKey')this.emergency=msg
        if(step==='desktopAction' && rc===0)this.tally++
        if(step==='voiceSwitch' || step==='voicePause')this.clearFeedback()
        if(step==='voiceWait')this.waitingFor=msg
        if(step==='voiceReady' || step==='voicePause' || step==='voiceSwitch')this.waitingFor=''
        if(this.speech && step!=='desktopStop'){
          if(step==='desktopAction' && rc===0)this.speakStatus('已发送'+msg.split(' · ')[0]+' · 第 '+this.tally+' 步'+(this.isMuted?' · 已静音':' · 正在听'))
          else if(step!=='desktopKey' && step!=='voiceWait' && step!=='screenCheck')this.speakStatus(step==='voiceReady' && (this.voice?.confirmed()??false)?'正在听 · 桌面已就绪':step==='voiceReady'?'桌面已就绪 · 等待语音确认':msg)
        }
        this.onLog(step,msg,rc)
      },(msg:string)=>{if(id===this.epoch)this.disconnect(msg,0,true,msg.startsWith('云端已停止') || msg.includes('语音通道已关闭'))})
      this.driver.setPace(this.options.interval())
      this.driver.setAlternatePaste(this.alternatePaste)
      if(this.speech)this.bindVoice(this.driver,id)
      await this.driver.start()
    }catch(error){if(id===this.epoch)this.disconnect('桌面初始化失败',(error as BusinessError).code??-1)}
  }
  @State private login: string = 'out'
  @State private code: string = ''
  @State private busy: boolean = false
  @State private connected: boolean = false
  @State private sharing: boolean = false
  @State private note: string = '请在浏览器里完成一次性授权。'
  @State private ready: boolean = false
  private controller: webview.WebviewController = new webview.WebviewController()
  private epoch: number = 0
  private timeout: number = -1
  private limit: number = -1
  private previous: string = ''
  private frameTime: number = 0
  @State private published: boolean = false
  private visible: boolean = true
  private stages: Record<string,string> = {
    'gathering':'正在建立音视频通道','handshake':'已收到云端应答，等待会话确认',
    'ready':'Skydive 会话已建立，请发送问题','sent':'已发送，等待云端确认',
    'accepted':'云端已接收问题，等待回答','reply':'收到云端标注，查看下方画面与文字',
    'restricted':'已拦截未获准的操作','server':'云端拒绝或中断了会话',
    'lost':'实时连接中断','closed':'云端已关闭会话','answer':'无法应用云端连接参数',
    'recoveryTimeout':'连接恢复超时，需重新授权',
    'unverified':'无法确认指令来自新画面，已停止，请重新开始',
    'engine':'浏览器引擎无法启动实时传输','codec':'缺少 H.264 或 Opus 编码支持',
    'timeout':'实时连接超时','ice':'本机未获得可用网络地址','protocol':'云端事件解析失败',
    'blocked':'云端安全检查中止了任务','frame':'共享画面解码失败'
  }
  @State private launchWarning:string=''
  private beforePrivacy:string='home'
  @State private pane:string='home'
  @State private notice:string=''
  @State private usageBanner:string=''
  private usageUntil:number=0
  @State private compact:boolean=false
  @State private shortView:boolean=false
  aboutToAppear(): void {
    this.visible=true
    if(this.output)this.prepareOutput()
    this.onBindStop?.(()=>{
      this.disconnect('锁屏或灭屏')
      this.lease.release()
      this.releaseBar()
    })
    this.restorePreferences()
    this.client.restore()
    this.notice=this.client.authNotice
    if (this.client.signedIn()) {
      this.login='in'
      this.note='已登录'
      this.voiceNote='点「开始语音控制」连接'
    }
    this.onLog('accountState',this.login==='in'?'登录可用':this.notice?'登录存储待检查':'等待登录',0)
    if(this.notice)this.onLog('accountNotice',this.notice,0)
    this.setupDesktop()
  
  }
  aboutToDisappear(): void {
    this.visible=false
    this.bar.dispose()
    this.onBindStop?.(undefined)
    this.releaseBar()
    this.disconnect('离开云端页面')
    this.lease.release()
    desk.unbind()
  }
  private report(status:string,code:number=0):void {
    if(this.speech && !this.running)this.speakStatus(status+(code!==0?'（'+code+'）':''))
    this.note=status+(code!==0?'（'+code+'）':'')
    this.onLog('Skydive',status,code)
  }
  private errorText(status:number):string {
    if(status===401) return '登录已失效，请重新授权'
    if(status===403) return '服务拒绝本次请求，请核对账号权限'
    if(status===404) return '服务入口不可用'
    if(status===410) return '设备码已过期，请重新登录'
    if(status===429) return this.client.usageHold || '请求频繁或用量已达上限'
    if(status>=300 && status<400) return '已阻止重定向'
    if(status>=400) return '服务返回错误'
    if(status>=200) return '服务响应格式不兼容'
    return '网络或系统连接异常'
  }
  private async signIn():Promise<void> {
    if(this.login!=='out' || this.busy) return
    // Also covers a previous grant that expired without an explicit sign-out.
    if(!this.output.prefs.load(this.mainCtx()) || !this.output.prefs.resetCloudConsent()){
      this.notice='未能重置上次的云端朗读授权，请检查本机存储后再登录'
      return
    }
    this.notice=''
    const id=++this.epoch
    this.login='pending'
    this.report('正在申请设备码')
    try {
      const code=await this.client.begin()
      if(id!==this.epoch)return
      this.code=code
      this.report('已取得设备码。请在下方打开登录页，核对网址后输入。')
      this.timeout=setTimeout(()=>this.check(id),this.client.interval*1000)
    } catch (error) {
      if(id===this.epoch) this.loginFailure(error as BusinessError)
    }
  }
  private async browser():Promise<void> {
    const ctx=this.getUIContext().getHostContext() as common.UIAbilityContext
    const id=this.epoch
    try { await ctx.startAbility({action:'ohos.want.action.viewData',uri:verificationPage}) }
    catch { if(id===this.epoch && this.login==='pending')this.note='无法打开浏览器，请手动访问上方网址。' }
  }
  private loginFailure(error:BusinessError):void {
    const status=this.client.status
    this.client.cancel()
    this.code=''
    this.login='out'
    this.report('登录失败 · '+this.errorText(status),status || error.code || -1)
  }
  private async check(id:number):Promise<void> {
    if (this.epoch!==id)return
    try {
      const done=await this.client.check()
      if (this.epoch!==id)return
      if (!done) {
        this.timeout=setTimeout(()=>this.check(id),this.client.interval*1000)
        return
      }
      this.login='in'
      this.code=''
      this.notice=this.client.authNotice
      this.report('ChatGPT 已登录')
      if(this.notice)this.onLog('accountNotice',this.notice,0)
      this.pane='home'
    } catch (error) {if (this.epoch===id) this.loginFailure(error as BusinessError)}
  }
  private finishStart(ok:boolean):void{
    clearTimeout(this.startTimer)
    this.startTimer=-1
    this.starting=false
    this.startOK=ok && !this.floatingSession
  }
  private disconnect(message:string,status:number=0,release:boolean=false,automatic:boolean=false):void {
    const turn=automatic && this.busy && this.visible && this.desktop && !this.recovering &&
      !this.exporting && this.speech && this.output?this.output.remainingTurn(this.epoch):0
    this.finishingSpeech=turn>0
    if(!turn)this.output?.close()
    this.usageBanner=''
    if(this.starting || (release && this.desktop && this.published))this.launchWarning=message
    this.finishStart(false)
    if(this.parking){clearTimeout(this.parkTimer);this.parking=false}
    if(this.desktop && this.preparing){
      this.finished=true
    }
    if(this.sharing && this.lastSample)this.onLog('mediaEnd',this.lastSample,0)
    this.launching=false
    this.autoVoice=false
    this.foldQueued=false
    const dismiss=(this.floatingSession || this.dismissAfterSpeech) && !this.exporting
    this.dismissAfterSpeech=turn>0 && dismiss
    this.floatingSession=false
    const restore=!dismiss && this.autoFolded && !this.published && this.visible && !this.exporting && this.barMode==='float'
    this.autoFolded=false
    if(!turn && (this.feedbackKind==='label' || (this.feedbackKind==='safety' && this.feedback==='正在进行安全检查')))this.clearFeedback()
    this.waitingFor=''
    this.driver?.stop()
    this.voice?.stop()
    this.voice=undefined
    this.driver=undefined
    this.map=undefined
    this.running=false
    this.allowClip=false
    this.preparing=false
    ++this.epoch
    clearTimeout(this.timeout)
    clearTimeout(this.limit)
    clearInterval(this.pulse)
    this.pulse=-1
    const wasBusy=this.busy
    if(wasBusy)this.onLog('connection','已断开',status)
    this.client.cancel()
    const wasSharing=this.sharing
    this.sharing=false
    this.code=''
    this.login=this.client.signedIn()?'in':'out'
    this.connected=false
    this.published=false
    this.busy=false
    if (wasBusy) {
      if(turn)this.finishSpeech(this.epoch,turn)
      else if(this.desktop && this.visible && !this.exporting)this.readFeedback(this.epoch,true)
      else try {this.controller.runJavaScript('sky.stop()').catch(()=>{})} catch {}
    }
    clearTimeout(this.recoveryLimit)
    if(this.desktop){
      if(this.recovering || release)this.lease.release()
      else this.lease.pause()
    }
    else if(wasSharing)probe.captureStop()
    this.recovering=false
    if(wasSharing)this.onShare(false)
    this.refreshTray()
    if(this.visible || wasBusy)this.report(message,status)
    if(dismiss && !turn)this.releaseBar(false)
    else if(restore)this.bar.front().catch(()=>{})
  }
  private async finishSpeech(id:number,turn:number):Promise<void>{
    await this.readFeedback(id,true,turn)
    if(id!==this.epoch || !this.finishingSpeech)return
    await this.output.whenIdle()
    if(id!==this.epoch || !this.finishingSpeech)return
    this.finishingSpeech=false
    const dismiss=this.dismissAfterSpeech
    this.dismissAfterSpeech=false
    this.output.close()
    this.syncBar()
    if(dismiss)this.releaseBar(false)
  }
  private signOut():void {
    this.clearFeedback()
    this.releaseBar()
    const pending=this.login==='pending'
    const clearedSpeech=pending || !this.output || this.output.prefs.resetCloudConsent()
    const cleared=pending?true:this.client.logout()
    this.disconnect(pending?'登录已取消':cleared?'已退出登录':'未能清除本机登录，请重试',0,!pending)
    this.notice=this.client.authNotice || (clearedSpeech?'':'未保存云端朗读设置，重新登录前将再次检查')
    this.pane='account'
  }
  private async js(script:string):Promise<string> {
    const result=await this.controller.runJavaScript(script)
    return result.startsWith('"')?JSON.parse(result) as string:result
  }
  private async connect():Promise<void> {
    if(this.busy || !this.visible)return
    if(!this.ready){this.disconnect('实时通道未就绪，请重试',0,true);return}
    if(!this.client.signedIn()){this.disconnect('登录已失效，请重新登录',0,true);this.login='out';this.pane='account';return}
    if(this.client.usageHold){this.disconnect(this.client.usageHold);return}
    if(this.desktop && !this.lease.live()){this.disconnect('共享已失效，需重新授权',0,true);return}
    const id=++this.epoch
    this.previous=''
    this.clearFeedback()
    this.feedbackRevision=-1
    this.feedbackFailed=false
    if(this.speech && this.output && !this.output.startSession(this.mainCtx())){
      this.speakerNotice='未能读取语音设置，本次关闭朗读'
    }
    this.client.spokenSummaries=this.speech && !!this.output?.prefs.enabled
    this.onLog('controlSpeed',this.effortNames[this.effort]+' · '+this.paceNames[this.pace],0)
    this.finished=false
    this.busy=true
    this.onLog('connection','连接中',0)
    this.launching=false
    this.refreshTray()
    this.report('正在连接 Skydive')
    this.limit=setTimeout(()=>{if(id===this.epoch)this.disconnect('会话已到 10 分钟，需重新授权',0,true)},600000)
    try {
      await this.js('sky.connect('+id+(this.client.spokenSummaries?',true':'')+')')
      if(id===this.epoch)this.poll(id)
    } catch {if(id===this.epoch)this.disconnect('无法启动实时引擎',0,true)}
  }
  private async checkUsage(id:number):Promise<void> {
    try {
      const message=await this.client.refreshUsage(false)
      if(message && id===this.epoch && this.connected && this.visible){
        this.usageBanner=message
        this.usageUntil=Date.now()+12000
      }
    }catch{}
  }
  private async recover(id:number):Promise<void>{
    if(id!==this.epoch)return
    if(!this.recovering){
      this.finishStart(false)
      this.recovering=true
      this.output?.interrupt()
      this.clearFeedback()
      if(!this.connected || !this.published || !this.sharing || !this.voice?.holdForRecovery()){
        this.disconnect('连接已中断，需重新授权')
        return
      }
      this.recoveryLimit=setTimeout(()=>{
        if(id===this.epoch && this.recovering)this.disconnect('连接恢复超时，需重新授权')
      },10000)
      this.onLog('recovery','连接恢复中',0)
      this.refreshTray()
      this.speakStatus('连接恢复中')
      const paused=await this.js('sky.freeze('+id+')')
      if(id!==this.epoch)return
      if(paused!=='yes'){this.disconnect('原会话已结束，需重新授权');return}
    }
    // No automatic capture or session restart. Both grants must belong to
    // the original screen and the display configuration must still match.
    const allowed=await this.lease.recoveryAllowed()
    if(id!==this.epoch)return
    if(!allowed){this.disconnect('屏幕或授权已变化，需重新授权');return}
    const stage=await this.js('sky.recover('+id+')')
    if(id!==this.epoch)return
    if(stage==='wait')return
    if(stage==='ok'){
      const v=probe.captureInfo()
      if(!this.lease.live() || !(v[15]>=0 && v[15]<1500 && v[23]>=0 && v[23]<1500)){
        this.disconnect('无法确认最新共享画面，需重新授权')
        return
      }
      clearTimeout(this.recoveryLimit)
      this.recovering=false
      this.previous='ready'
      this.sendingAt=Date.now()
      this.waitingFor=''
      this.refreshTray()
      this.onLog('recovery','已恢复原会话，旧任务已清除',0)
      this.speakStatus('连接已恢复 · 点麦克风说新任务')
      return
    }
    const pair=stage.split('|')
    const ticket=Number(pair[1])
    if(pair[0]!=='frame' || pair.length!==2 || !Number.isSafeInteger(ticket) || ticket<=0){
      this.disconnect('无法恢复原会话，需重新授权')
      return
    }
    await this.push(id,ticket)
  }
  private async poll(id:number):Promise<void> {
    if(id!==this.epoch)return
    try {
      const parts=(await this.js('sky.status()')).split('|')
      if(id!==this.epoch)return
      if(Number(parts[0])!==id || parts.length!==2){this.disconnect('实时页面已重置',0,true);return}
      const phase=parts[1]
      if(phase==='recovering'){
        await this.recover(id)
        if(id===this.epoch && this.driver)await this.driver.poll()
        if(id===this.epoch)this.timeout=setTimeout(()=>this.poll(id),150)
        return
      }
      if(this.desktop && (this.connected || phase==='blocked' || phase==='completed' || phase==='reply')){
        await this.readFeedback(id)
        if(id!==this.epoch)return
      }
      if(phase==='offer'){
        const offer=await this.js('sky.offer()')
        if(id!==this.epoch)return
        this.report('正在请求 Skydive 云会话')
        let answer=''
        try {answer=await this.client.answer(offer,this.desktop,this.speech,this.options.reasoning())}
        catch (error) {
          if(id!==this.epoch)return
          const status=this.client.status
          this.notice=this.client.authNotice
          if(status===429)this.launchWarning=this.client.usageHold || '请求频繁或用量已达上限，请稍后到「账户」刷新用量'
          this.disconnect('云端连接失败 · '+this.errorText(status),status || (error as BusinessError).code || -1,true)
          if(this.login==='out')this.pane='account'
          return
        }
        if(id!==this.epoch)return
        this.notice=this.client.authNotice
        if(this.notice)this.onLog('accountNotice',this.notice,0)
        await this.js('sky.answer('+id+','+JSON.stringify(answer)+')')
      } else if(phase!==this.previous) {
        if(phase==='completed'){this.disconnect('云端结束了任务，请核对实际结果',0,false,true);return}
        if(phase==='quota'){
          this.client.usage.refused()
          this.launchWarning='Skydive 用量已达上限，请稍后到「账户」刷新用量'
          this.disconnect(this.launchWarning,429,true)
          return
        }
        const msg=this.stages[phase] ?? '连接状态未知'
        if(['ready','sent','accepted','reply','restricted'].includes(phase)){
          if(!this.connected && phase!=='ready') this.report(this.stages['ready'])
          this.connected=true
        } else if(!['gathering','handshake'].includes(phase)){
          this.disconnect(msg,0,true,phase==='closed'||phase==='lost');return
        }
        if(this.speech && phase==='ready' && this.preparing)this.onLog('voiceChannel','实时通道已就绪',0)
        else if(this.speech && phase==='accepted')this.report('云端已收到语音控制请求')
        else if(this.desktop && phase==='accepted')this.report('云端已接收桌面任务')
        else if(this.desktop && phase==='ready')this.report('Skydive 会话已建立，正在核对桌面控制权限')
        else if(this.desktop && phase==='reply')this.report('已收到云端反馈')
        else if(this.desktop && phase==='sent')this.report('任务已发送，等待云端接收')
        else this.report(msg)
      }
      if(id!==this.epoch)return
      this.previous=phase
      if(this.usageBanner && Date.now()>=this.usageUntil)this.usageBanner=''
      if(this.connected && this.client.usage?.due())this.checkUsage(id)
      if(this.connected && this.autoVoice && this.speech){this.autoVoice=false;await this.prepareDesktop()}
      if(this.sharing) await this.push(id)
      if(id===this.epoch && this.sharing && this.published && !this.recovering)await this.observe(id)
      if(id===this.epoch && this.driver)await this.driver.poll()
      if(id===this.epoch && this.voice)await this.voice.poll()
      if(id===this.epoch)this.timeout=setTimeout(()=>this.poll(id),this.preparing?110:250)
    } catch (error) {if(id===this.epoch)this.disconnect('实时引擎或画面处理失败',(error as BusinessError).code ?? -1,true)}
  }
  private share():void {
    if(!this.connected || this.sharing)return
    if(!this.lease.live() || !this.map?.verified(probe.captureInfo())){
      this.foregroundForAuthorization()
      this.disconnect('无法启动整屏共享',-121,true)
      return
    }
    this.published=false
    this.frameTime=0
    this.nextLog=0
    this.lastMedia=''
    this.lastSample=''
    this.videoState='等待画面'
    this.framesIn=0
    this.lastDropped=0
    this.sendingAt=0
    this.lastSent=-1
    this.sharing=true
    this.onShare(true)
    this.report('共享中 · 等待画面')
  }
  @State private videoState:string='等待画面'
  private framesIn:number=0
  private nextLog:number=0
  private lastSample:string=''
  private lastMedia:string=''
  private lastDropped:number=0
  private sendingAt:number=0
  private lastSent:number=-1
  private async observe(id:number):Promise<void>{
    const raw=await this.js('sky.metrics('+id+')')
    if(id!==this.epoch)return
    const m=raw.split('|').map((x:string):number=>Number(x))
    if(m.length!==11 || m.some((x:number):boolean=>!Number.isFinite(x))){
      const state=await this.js('sky.status()')
      if(id===this.epoch)this.disconnect(state===id+'|unverified'?this.stages['unverified']:'未能确认传输状态',0,true)
      return
    }
    const t=Date.now()
    if(m[5]!==this.lastSent || !this.sendingAt){
      this.sendingAt=t
      this.lastSent=m[5]
    }
    const stalled=m[5]>=0 && t-this.sendingAt>5000
    if(this.desktop && this.voice && (m[2]===2 || stalled || (m[2]===0 && t-this.frameTime>2500))){
      await this.recover(id)
      return
    }
    const why=m[2]===0?(m[1]?'画面解码失败':'等待首帧解码'):m[2]===2?'画面过期，请移动鼠标':
      stalled?'画面发送停滞':''
    this.driver?.markFrame(why)
    const label=why || (m[10]===1?'画面发送中':m[5]<0?'画面已解码 · 发送量未知':'等待画面发送')
    if(this.videoState!==label){
      this.videoState=label
      if(this.speech && !this.running && !this.held)this.speakStatus(label)
    }
    const reason:string[]=['无','旧画面指令','安全检查','画面未就绪','已打断','任务未确认','旧指令','会话已结束','未检测到有效语音','动作不支持或执行失败']
    if(m[8]>this.lastDropped){
      this.lastDropped=m[8]
      this.onLog('commandBlock','累计拦截 '+m[8]+' · 最近原因 '+(reason[m[9]]??'未知'),m[9])
    }
    this.lastSample=label+' · 传入帧 '+this.framesIn+' 解码帧 '+m[0]+' 解码失败 '+m[1]+
      ' 视频流累计帧 '+m[6]+' 视频字节 '+m[5]+' 语音提交字节 '+m[3]+' 音频流字节 '+m[4]+
      ' 云端指令 '+m[7]+' 拦截 '+m[8]
    if(t>=this.nextLog || label!==this.lastMedia){
      this.nextLog=t+3000
      this.lastMedia=label
      this.onLog('mediaStats',this.lastSample,why?-1:0)
    }
  }
  private async push(id:number,ticket:number=0):Promise<void> {
    if(id!==this.epoch || !this.sharing || (this.recovering && !ticket))return
    const stats=probe.captureInfo()
    if(stats[2]!==0 || stats[1]>0 || !stats[0]) {
      const rc=stats[2]||stats[1]
      let why='共享已取消、结束或画面不受支持'
      if(rc===-114 || rc===-115 || rc===-117)why='未能核实当前屏幕，请检查整屏共享'
      if(rc===-116)why='共享来源已变化'
      if(rc===-118 || rc===-119)why='共享被系统保护中止，请关闭敏感窗口后重新授权'
      if(rc===-112)why='当前设备的画面尺寸或格式不兼容'
      this.disconnect(why,rc,true);return
    }
    if(stats[1]!==0)return
    if(this.desktop && (!this.map || !this.map.verified(stats))){
      if(!this.frameTime)this.frameTime=Date.now()
      if(this.published || stats[13]===-1 || Date.now()-this.frameTime>6000)this.disconnect('未核实整屏共享，已停止',0,true)
      return
    }
    if(this.desktop && this.published && (stats[15]<0 || stats[15]>1400)){
      if(!ticket)await this.recover(id)
      return
    }
    if(!this.published && !this.frameTime)this.frameTime=Date.now()
    const readAt=Date.now()
    const bytes=probe.readCloudFrame()
    if(!bytes.byteLength) {
      if(!this.published && Date.now()-this.frameTime>8000)this.disconnect('共享未收到画面',0,true)
      return
    }
    const pixel=await image.createPixelMap(bytes,{size:{width:1280,height:720},pixelFormat:image.PixelMapFormat.RGBA_8888})
    const encoder=image.createImagePacker()
    try {
      if(id!==this.epoch)return
      const jpeg=await encoder.packToData(pixel,{format:'image/jpeg',quality:78})
      if(id!==this.epoch || !this.sharing)return
      const current=probe.captureInfo()
      if(this.desktop && !this.map?.verified(current))return
      if(current[1]!==0 || !current[0] || current[2]!==0)return
      const b64=new util.Base64Helper().encodeToStringSync(new Uint8Array(jpeg))
      const length=49152
      for(let n=0;n*length<b64.length;n++){
        if(id!==this.epoch || !this.sharing)return
        const last=(n+1)*length>=b64.length
        if(this.desktop && (n===0 || last) && !this.lease.live()){
          this.disconnect('共享或输入授权已失效，需重新授权',0,true)
          return
        }
        const part=b64.slice(n*length,(n+1)*length)
        const age=Math.max(0,Date.now()-readAt)+Math.max(0,stats[15]??0)
        if(age>=1500){this.onLog('frameLate','画面传入耗时过长，已丢弃',-1);return}
        const reply=await this.js('sky.piece('+id+','+n+',"'+part+'",'+(last?'true':'false')+','+age+','+ticket+')')
        if(id!==this.epoch)return
        if(reply==='busy')return
        if(reply!==(last?'queued':'more')){
          this.onLog('frameBridge','画面分片未确认 · 第'+(n+1)+'片',-1)
          this.disconnect('画面传入失败，请导出日志',0,true);return
        }
      }
      this.framesIn++
      if (id===this.epoch && !this.published) {
        this.published=true
        if(this.desktop)this.onLog('connection','操控中',0)
        this.refreshTray()
        this.onLog('cloudShare','整屏已采集，等待解码',0)
        this.report('正在接入语音')
        // Publish once per session. Only this edge may automatically start
        // listening. Subsequent frames, activation and manual mute never do.
        if(this.speech && this.voice && this.connected && !this.voice.active()){
          await this.voice.toggle(this.allowClip)
          if(id!==this.epoch)return
          this.syncBar()
        }
        if(this.foregroundAuth && this.speech)await this.foldVoiceWindow(id)
      }
    } finally {
      await pixel.release()
      await encoder.release()
    }
  }
  private go(next:string):void{
    if(this.busy || this.launching || this.exporting || this.parking || this.login==='pending')return
    if(!['home','account','settings','speech','reply','about','licenses','privacy'].includes(next))return
    if(next==='privacy' && this.pane!=='privacy')this.beforePrivacy=this.pane
    this.launchWarning=''
    if(next!=='home' && this.barMode)this.releaseBar()
    this.pane=next
    this.allowClip=false
  }

  @Builder
  emblem(){
    Row({space:9}){
      Image($r('app.media.ff_mark')).width(32).height(32)
      Text('FRIDAY').fontSize(23).fontColor('#202124').letterSpacing(1).fontWeight(FontWeight.Bold)
    }
  }

  @Builder
  top(){
    Row({space:16}){
      if(this.pane==='home'){
        this.emblem()
        if(!this.busy && !this.launching && !this.finishingSpeech && !this.parking && !this.exporting){
          Button('隐私政策').fontSize(14).fontColor(green).backgroundColor(Color.Transparent)
            .onClick(()=>this.go('privacy'))
        }
      }else{
        BackButton({available:!this.busy && this.login!=='pending' && !this.launching && !this.exporting,
          goBack:()=>this.go(this.pane==='privacy'?this.beforePrivacy:this.pane==='licenses'?'about':this.pane==='speech' || this.pane==='about'?'settings':'home')})
      }
      Blank()
      if(this.busy || this.launching || this.finishingSpeech){
        if(!this.compact && !this.starting && !this.finishingSpeech){
          Text(this.recovering?'连接恢复中':this.desktop?this.screenState:this.sharing?'正在共享屏幕':this.connected?'Skydive 已连接':'正在连接').fontSize(14).fontColor(muted)
        }
        Button(){
          Row({space:8}){
            Image($r('app.media.ff_stop')).width(15).height(15).fillColor('#FFFFFF')
            Text('停止').fontSize(15).fontColor('#FFFFFF')
          }
        }.height(39).padding({left:19,right:19}).backgroundColor('#C33C44').onClick(()=>{
          this.control('主界面',false)
        })
      }else if(this.pane==='home'){
        Button({type:ButtonType.Circle}){
          Image($r('app.media.ff_account')).width(22).height(22)
        }.width(42).height(42).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('ChatGPT 账户').onClick(()=>this.go('account'))
      }
    }.width('100%').height(this.shortView?56:74).padding({left:this.compact?16:30,right:this.compact?16:27})
  }
  @Builder
  toolButton(icon:Resource,label:string,where:string){
    Button(){
      Row({space:8}){
        Image(icon).width(19).height(19)
        if(!this.compact){Text(label).fontSize(15).fontColor('#455366')}
      }
    }.height(40).padding({left:12,right:12}).backgroundColor(Color.Transparent)
      .accessibilityText(label).onClick(()=>{
        if(where==='logs')this.showExport()
        else this.go(where)
      })
  }

  @Builder
  footer(){
    Row({space:8}){
      Button(){
        Row({space:10}){
          Circle().width(8).height(8).fill(this.connected?'#16B77B':this.login==='in'?'#3589FA':'#98A2B1')
          Text(this.connected?'Skydive 已连接':this.login==='in'?'ChatGPT 已登录':'登录 ChatGPT')
            .fontSize(14).fontColor(muted)
        }
      }.height(40).padding({left:10,right:8}).backgroundColor(Color.Transparent)
        .enabled(!this.busy && !this.launching && !this.parking).onClick(()=>this.go('account'))
      Blank()
      if(!this.busy && !this.launching && !this.parking){
        this.toolButton($r('app.media.ff_logs'),'日志','logs')
        this.toolButton($r('app.media.ff_gear'),'设置','settings')
      }else if(!this.parking){
        Button('导出并停止').backgroundColor(soft).fontColor(green).fontSize(14)
          .enabled(!this.exporting && !this.launching).onClick(()=>this.barAction('export'))
      }
    }.height(this.shortView?54:74).width('100%').padding({left:this.compact?6:26,right:this.compact?6:26})
  }
  @Builder
  startButtons(){
    Row({space:this.compact?14:22}){
      SubmitButton({label:'开始语音控制',mic:true,widthVp:this.compact?156:188,heightVp:this.compact?46:52,
        busy:this.starting,success:this.startOK,available:this.ready && !this.exporting && !this.parking && !this.busy && !this.launching,
        run:()=>this.control('主界面',true),cancel:()=>this.control('主界面',false),settled:()=>{this.startOK=false}})
      SubmitButton({label:'后台运行',secondary:true,widthVp:this.compact?130:150,heightVp:this.compact?46:52,
        busy:this.parking,available:!this.busy && !this.launching && !this.exporting && this.login!=='pending',
        run:()=>this.runInBackground(),cancel:()=>this.cancelParking('已取消后台授权')})
    }.width('100%').justifyContent(FlexAlign.Center)
  }
  @Builder
  landing(){
    Column(){
      Blank().layoutWeight(1)
      Image($r('app.media.ff_wave')).width('100%').height(this.shortView?'30%':'44%')
        .constraintSize({maxHeight:440}).flexShrink(1).objectFit(ImageFit.Fill).interpolation(ImageInterpolation.High)
        .accessibilityLevel('no')
      Blank().layoutWeight(0.4)
      Text(this.startOK?'已连接 · 正在听':this.starting && !this.launching?this.voiceNote:this.screenState+(this.trayReady?'':' · 托盘未就绪')).fontSize(14)
        .fontColor(this.screenState===HELD?green:muted).maxLines(2).textAlign(TextAlign.Center)
        .margin({top:this.shortView?8:18,bottom:this.shortView?16:26})
      this.startButtons()
      if(this.published && this.barMode==='inline' && (this.starting || this.startOK)){
        this.voiceActions()
      }else if(this.shortcutEnabled){
        Text(this.shortcut+'  开始 / 断开').fontSize(13).fontColor(muted).margin({top:this.shortView?15:22})
      }
      Text('连接后自动开麦，整屏和语音将发送至 OpenAI，可能跨境处理'+(this.voiceClipboard?' · 输入可能覆盖剪贴板':'')+'\n后台就绪时，小艺或桌面图标可能直接开始操控。请全程监督 AI 操作。')
        .fontColor(muted).fontSize(13).lineHeight(20).textAlign(TextAlign.Center)
        .padding({left:16,right:16}).margin({top:this.shortView?18:32})
      Row({space:12}){
        if(!this.starting && !this.startOK && (this.launchWarning || this.notice || !this.ready || this.finished || this.barMode || this.feedback)){
          Text(this.launchWarning || this.notice || (!this.ready?'正在准备实时通道':this.voiceNote))
            .fontColor(this.notice || this.launchWarning?red:muted).fontSize(14).maxLines(2)
            .textOverflow({overflow:TextOverflow.Ellipsis}).constraintSize({maxWidth:'65%'})
          if(this.feedback){
            Button('查看回复').fontSize(14).fontColor(green).backgroundColor(soft)
              .onClick(()=>this.go('reply'))
          }
        }
      }.constraintSize({minHeight:this.shortView?20:32}).margin({top:12}).justifyContent(FlexAlign.Center).width('100%')
      Blank().layoutWeight(2.5)
    }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
  }

  @Builder
  responseText(){
    Column({space:7}){
      Text('Skydive').fontColor(green).fontSize(13).fontWeight(FontWeight.Medium)
      Text(this.feedback).fontSize(16).lineHeight(25).fontColor(ink).width('100%')
    }.alignItems(HorizontalAlign.Start).width('100%').padding({top:15,bottom:16,left:20,right:20})
      .borderRadius(18).backgroundColor('#F3F7FE').constraintSize({maxWidth:560})
  }
  @Builder
  voiceActions(){
    Flex({justifyContent:FlexAlign.Center,wrap:FlexWrap.Wrap}){
      Button(!this.published?'正在准备':this.speaker==='playing'?'打断并说话':this.isMuted?'打开麦克风':'关闭麦克风').height(44).margin(5).backgroundColor(green)
        .enabled(this.published && !this.recovering).onClick(()=>this.barAction('mic'))
      if(this.speaker){
        Button(this.speaker==='muted'?'恢复朗读':'静音朗读').height(44).margin(5).fontColor(ink).backgroundColor(soft)
          .onClick(()=>this.barAction('speaker'))
      }
      if(this.held && this.switchVoice){
        Button(this.switchVoice).height(44).margin(5).fontColor(ink).backgroundColor(soft)
          .onClick(()=>{
            if(this.voice?.isPaused() && !this.recovering)this.output.changeEngine()
          })
      }
      Button(this.held?'继续':'打断').height(44).margin(5).fontColor(ink).backgroundColor(soft)
        .enabled(this.held?(this.voice?.canContinue()??false):this.running)
        .onClick(()=>this.barAction(this.held?'resume':'interrupt'))
      if(this.barMode==='float'){
        Button('收起主窗口').height(44).margin(5).backgroundColor(soft).fontColor(ink)
          .enabled(this.published).onClick(()=>this.barAction('fold'))
      }
    }.id('voiceControls')
  }
  @Builder
  voiceRunning(){
    Column({space:19}){
      if(this.usageBanner){Text(this.usageBanner).fontSize(14).fontColor(red)}
      if(!this.shortView && !this.feedback){
        Image($r('app.media.ff_wave')).height(126).width('100%').objectFit(ImageFit.Fill)
      }
      Text(this.summary()).fontSize(19).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center).fontColor(ink)

      if(this.barMode==='inline'){Text('系统未允许置顶，请使用下方控制条。').fontColor(red)}
      this.voiceActions()
      if(this.emergency){Text(this.emergency).fontSize(14).fontColor(muted)}
      if(this.feedback){this.responseText()}
    }.width('100%').constraintSize({maxWidth:670}).padding({bottom:16})
  }
  @Builder
  linkRow(symbol:Resource,label:string,where:string){
    Button({type:ButtonType.Normal}){
      Row({space:15}){
        Image(symbol).width(21).height(21)
        Text(label).fontSize(16).fontColor(ink)
        Blank()
        Image($r('app.media.ff_enter')).width(17).height(17).opacity(0.65)
      }.width('100%').height(62).padding({left:12,right:10})
    }.width('100%').height(62).padding(0).backgroundColor(Color.Transparent)
      .border({width:{bottom:1},color:'#EDF0F5'})
      .onClick(()=>{
        if(where==='logs')this.showExport()
        else this.go(where)
      })
  }
  @Builder
  speedSelector(title:string,options:string[],cloud:boolean){
    Column({space:10}){
      Text(title).fontSize(14).fontColor(muted).margin({left:3})
      Segments({title:title,labels:options,selected:cloud?this.effort:this.pace,
        choose:(index:number)=>this.chooseSpeed(cloud,index)})
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder
  settings(){
    Column({space:4}){
      Text('设置').fontSize(26).fontWeight(FontWeight.Bold).fontColor(ink).margin({bottom:23,left:10})
      this.linkRow($r('app.media.ff_account'),'ChatGPT 账户','account')
      this.linkRow($r('app.media.ff_speaker'),'语音输出','speech')
      this.linkRow($r('app.media.ff_logs'),'操作日志','logs')
      Row({space:12}){
        Column({space:5}){
          Text('全局快捷键').fontSize(16).fontColor(ink)
          Text('在其他应用中开始或断开操控。').fontSize(13).lineHeight(19).fontColor(muted)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({type:ToggleType.Switch,isOn:this.shortcutEnabled}).selectedColor(green)
          .accessibilityText('启用全局快捷键')
          .onChange((value:boolean)=>desk.setShortcut(value))
      }.width('100%').padding({left:12,right:10,top:17,bottom:5})
      Row(){
        Text('按键组合').fontSize(14).fontColor(muted)
        Blank()
        Select([{value:keys[0]},{value:keys[1]},{value:keys[2]},{value:keys[3]},{value:keys[4]}])
          .selected(this.shortcutIndex).value(this.shortcut).onSelect((i:number)=>desk.choose(i))
      }.width('100%').padding(12)
      if(this.shortcutWarning){Text(this.shortcutWarning).fontSize(13).fontColor(red)}
      Row({space:12}){
        Column({space:5}){
          Text('语音控制时允许覆盖剪贴板').fontSize(16).fontColor(ink)
          Text('用于中文或多行输入，不读取或恢复原内容。').fontSize(13).lineHeight(19).fontColor(muted)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({type:ToggleType.Switch,isOn:this.voiceClipboard}).selectedColor(green)
          .accessibilityText('语音控制时允许覆盖剪贴板')
          .onChange((value:boolean)=>this.chooseVoiceClipboard(value))
      }.width('100%').padding({left:12,right:10,top:17,bottom:17}).border({width:{bottom:1},color:'#EDF0F5'})
      Row({space:12}){
        Column({space:5}){
          Text('兼容粘贴').fontSize(16).fontColor(ink)
          Text('Ctrl + V 无效时，开启并重连，改用 Shift + Insert。').fontSize(13).lineHeight(19).fontColor(muted)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({type:ToggleType.Switch,isOn:this.alternatePaste}).selectedColor(green)
          .accessibilityText('兼容粘贴').enabled(!this.busy && !this.launching)
          .onChange((value:boolean)=>this.chooseAlternatePaste(value))
      }.width('100%').padding({left:12,right:10,top:14,bottom:14}).border({width:{bottom:1},color:'#EDF0F5'})
      Column({space:18}){
        Row(){
          Text('操作速度').fontSize(17).fontWeight(FontWeight.Medium).fontColor(ink)
          Blank()
          Text('下次连接生效').fontSize(13).fontColor(muted)
        }.width('100%')
        this.speedSelector('思考速度',this.effortNames,true)
        this.speedSelector('连续操作',this.paceNames,false)
        if(this.prefWarning){Text(this.prefWarning).fontSize(13).fontColor(red)}
      }.width('100%').alignItems(HorizontalAlign.Start).padding({top:24,left:10,right:10,bottom:2})
      Row(){
        Button(){
          Row({space:8}){
            Image($r('app.media.ff_mark')).width(20).height(20)
            Text('关于 FRIDAY').fontSize(15).fontColor(muted)
          }
        }.height(44).backgroundColor(Color.Transparent).accessibilityText('关于 FRIDAY')
          .onClick(()=>this.go('about'))
      }.width('100%').justifyContent(FlexAlign.Center).margin({top:20})
    }.alignItems(HorizontalAlign.Start).width('100%').constraintSize({maxWidth:540}).padding({top:12,bottom:26})
  }
  @Builder
  account(){
    Column({space:21}){
      Image($r('app.media.ff_mark')).width(56).height(56)
      Text(this.login==='in'?'ChatGPT 已登录':this.login==='pending'?'连接 ChatGPT':'登录 ChatGPT')
        .fontSize(26).fontColor(ink).fontWeight(FontWeight.Bold)
      if(this.notice){Text(this.notice).fontColor(red).fontSize(15).lineHeight(24)}
      if(this.login!=='pending'){
        Text('FRIDAY 使用非官方 Skydive 接口，接入授权尚未确认。请仅使用服务支持地区的本人账号。连接会消耗额度，服务或账号可能受限。')
          .fontColor(muted).fontSize(14).lineHeight(22).textAlign(TextAlign.Center)
        Button('隐私政策与服务说明').fontColor(green).backgroundColor(soft).onClick(()=>this.go('privacy'))
      }
      if(this.login==='out' || (this.login==='pending' && !this.code)){
        SubmitButton({label:'使用 ChatGPT 登录',heightVp:48,busy:this.login==='pending',
          run:()=>this.signIn(),cancel:()=>this.signOut()})
      }
      if(this.login==='pending'){
        if(this.code){
          Text(this.code).fontSize(30).letterSpacing(3).fontWeight(FontWeight.Bold).fontColor(ink)
          Text(verificationPage).fontSize(15).fontColor(muted).copyOption(CopyOptions.InApp)
          Button('打开 OpenAI 登录页').height(46).backgroundColor(green).onClick(()=>this.browser())
          Text(this.note.startsWith('无法打开浏览器')?this.note:'只在上述网址输入一次性设备码，授权后回到这里。请勿将设备码发给他人。')
            .fontSize(14).lineHeight(23).fontColor(muted)
        }else{
          Text(this.note).fontColor(muted)
        }
        if(this.code){Button('取消登录').fontColor(muted).backgroundColor(soft).onClick(()=>this.signOut())}
      }else if(this.login==='out'){
        Text('授权页可能显示 Codex。登录信息保存在本机安全存储中。')
          .fontColor(muted).textAlign(TextAlign.Center).lineHeight(24)
        if(this.note && this.note!=='请在浏览器里完成一次性授权。'){
          Text(this.note).fontSize(14).lineHeight(22).fontColor(muted)
        }
        if(this.notice){
          Button('清除本机登录').fontColor(red).backgroundColor(soft).onClick(()=>this.signOut())
        }
      }else{
        UsageCard({client:this.client})
        Text('登录用于连接 Skydive 和查询用量。后台就绪后，小艺或桌面图标可能直接启动共享和收音。')
          .fontColor(muted).textAlign(TextAlign.Center).lineHeight(24)
        Button('退出登录').fontColor(red).backgroundColor('#FFF0F0').height(44).onClick(()=>this.signOut())
      }
    }.padding({top:20,bottom:24}).width('100%').constraintSize({maxWidth:452})
  }

  build(){
    Column(){
      this.top()
      if(this.pane==='home' && ((!this.busy && !this.launching) || this.starting || this.startOK)){
        this.landing()
      }else{
        Scroll(){
          Column(){
            if(this.pane==='account'){this.account()}
            else if(this.pane==='settings'){this.settings()}
            else if(this.pane==='about'){About({openLicenses:()=>this.go('licenses'),openPrivacy:()=>this.go('privacy')})}
            else if(this.pane==='privacy'){PrivacyPolicy()}
            else if(this.pane==='licenses'){Licenses()}
            else if(this.pane==='speech'){SpeechPanel({output:this.output})}
            else if(this.pane==='reply'){this.responseText()}
            else{this.voiceRunning()}
          }.width('100%').padding({left:this.compact?18:40,right:this.compact?18:40,bottom:18})
        }.width('100%').layoutWeight(1).align(Alignment.Center)
      }
      if(this.pane==='home'){this.footer()}
      Web({src:$rawfile('cloud.html'),controller:this.controller})
        .width('100%').height(1).opacity(0).javaScriptAccess(true).mediaPlayGestureAccess(false).fileAccess(false)
        .onlineImageAccess(false).domStorageAccess(false).allowWindowOpenMethod(false)
        .onPageEnd(()=>{this.ready=true})
        .onRenderExited(()=>{this.ready=false;this.disconnect('实时引擎已退出',0,true)})
    }.width('100%').height('100%').backgroundColor('#FFFFFF')
      .onAreaChange((oldArea:Area,area:Area)=>{
        this.compact=Number(area.width)<560
        this.shortView=Number(area.height)<510
      })
  }
}
