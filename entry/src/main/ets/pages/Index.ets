import { BackButton } from './BackButton'
import { accessibility } from '@kit.AccessibilityKit'
import { common, wantAgent } from '@kit.AbilityKit'
import { BusinessError, commonEventManager as events } from '@kit.BasicServicesKit'
import { fileIo as fs, picker } from '@kit.CoreFileKit'
import { backgroundTaskManager as tasks } from '@kit.BackgroundTasksKit'
import probe from 'libprobe.so'
import { SkyPanel } from './SkyPanel'
import { SkyClient } from './SkyClient'

const forest = '#236FE1'
const ink = '#202932'
const muted = '#606B79'

@Entry
@Component
struct Index {
  @State private logsOpen:boolean=false
  @Provide reducedMotion:boolean=true
  private readonly motionChange=(reduced:boolean):void=>{if(this.alive)this.reducedMotion=reduced}
  private cloud: SkyClient = new SkyClient()
  @State private watched: boolean = false
  @State private capture: boolean = false
  @State private input: boolean = false
  private taskStatus:string=''
  @State private exported: string = ''
  @State private rows: string[] = []
  private ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext
  private lockSub?: events.CommonEventSubscriber
  private session: number = 0
  private lines: string[] = []
  private alive: boolean = true
  private taskId: number = -1
  private recording:boolean=false
  @State private audioWarning:string=''
  private audioId:number=-1
  private recordQueue:Promise<void>=Promise.resolve()
  private taskRequest?:tasks.ContinuousTaskRequest
  private taskEpoch: number = 0
  private content: Scroller = new Scroller()

  async aboutToAppear(): Promise<void> {
    try{
      accessibility.onAnimationReduceStateChange(this.motionChange)
      this.reducedMotion=accessibility.isAnimationReduceEnabledSync()
    }catch{this.reducedMotion=true}
    try {
      const sub=await events.createSubscriber({events:['usual.event.SCREEN_OFF','usual.event.SCREEN_LOCKED','usual.event.ENTER_FORCE_SLEEP']})
      if (!this.alive) {events.unsubscribe(sub);return}
      this.lockSub=sub
      events.subscribe(sub,(err,data)=>{
        if (!this.alive) return
        if (err && err.code) {
          this.watched=false
          this.stopAll('锁屏监听异常')
        } else if (data.event==='usual.event.SCREEN_OFF' || data.event==='usual.event.SCREEN_LOCKED' || data.event==='usual.event.ENTER_FORCE_SLEEP') {
          this.stopAll('锁屏或灭屏')
        }
      })
      this.watched=true
    } catch (error) {
      this.log('guard','锁屏监听未就绪',(error as BusinessError).code ?? -1)
    }
  }
  aboutToDisappear(): void {
    try{accessibility.offAnimationReduceStateChange(this.motionChange)}catch{}
    this.cloud.close()
    this.alive=false
    this.stopAll('退出')
    if(this.lockSub){try{events.unsubscribe(this.lockSub)}catch{}}
  }
  private log(step:string,state:string,code:number,delay:number=-1,cost:number=-1): void {
    if (step==='Skydive' && (state==='正在申请设备码' || state==='正在连接 Skydive')) this.session++
    const stamp=Date.now()
    // Only fixed source and lifecycle values can enter the exported history.
    const safe=(step==='source' && ['主界面','快捷键','托盘','打开FRIDAY','后台运行','重新打开FRIDAY'].includes(state)) ||
      (step==='screen' && ['未就绪 · 需重新授权','已就绪，等待操控 · 暂停','共享中','未就绪 · 等待共享授权','采屏暂停 · 需授权桌面控制','采屏暂停 · 等待桌面控制授权','共享中 · 等待桌面控制授权'].includes(state))
    const allowed=['pasteStatus','voicePermission','desktopRequest','desktopStop','cloudShare','cloudStop','guard','stop','release','accountState','voiceChannel','Skydive',
      'ttsReceived','ttsQueued','ttsRequest','ttsFirst','ttsPlaying','ttsWritten','ttsDone','ttsCancel','ttsFailed',
      'ttsConfigError','ttsNetworkError','ttsRateLimit','ttsOutputError','ttsVoiceError','ttsTimeout',
      'voiceGate','voiceAck','voiceRetry','voicePending','voiceHold','voiceError','voiceMute','voiceMic','recovery','commandBlock','screenCheck']
    // Accept only the fixed counter layout produced by observe(). Do not
    // pass free-form renderer or remote error strings into the CSV.
    const counts=step==='mediaStats'||step==='mediaEnd'?state.match(/传入帧 \d+ 解码帧 -?\d+ 解码失败 -?\d+ 视频流累计帧 -?\d+ 视频字节 -?\d+ 语音提交字节 -?\d+ 音频流字节 -?\d+ 云端指令 -?\d+ 拦截 -?\d+$/):null
    const message=counts?counts[0]:safe?state:allowed.includes(step)?step:step==='connection' &&
      ['连接中','操控中','已断开'].includes(state)?state:''
    if (step==='cloudShare' && code===0 && this.capture) this.beginTask()
    if(!message)return
    if(this.lines.length>=1000)this.lines.splice(0,100)
    this.lines.push([this.session,stamp,step,message,code,delay,cost].join(','))
    if (!this.alive) return
    this.rows=[new Date(stamp).toTimeString().slice(0,8)+'    '+message+(code>1?'    '+code:''),...this.rows.slice(0,39)]
    this.exported=''

  }
  private async beginTask(): Promise<void> {
    const token=++this.taskEpoch
    this.taskStatus='正在申请屏幕共享后台任务'
    try {
      const agent=await wantAgent.getWantAgent({
        wants:[{bundleName:'com.creekcai.friday',abilityName:'EntryAbility',action:'com.creekcai.friday.SHOW_MAIN'}],
        actionType:wantAgent.OperationType.START_ABILITY,
        requestCode:1,
        actionFlags:[wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      })
      if (!this.alive || token!==this.taskEpoch || !this.capture) return
      const req=new tasks.ContinuousTaskRequest()
      req.backgroundTaskModes=[tasks.BackgroundTaskMode.MODE_AV_PLAYBACK_AND_RECORD]
      req.backgroundTaskSubmodes=[tasks.BackgroundTaskSubmode.SUBMODE_SCREEN_RECORD_NORMAL_NOTIFICATION]
      req.wantAgent=agent
      const info=await tasks.startBackgroundRunning(this.ctx,req)
      const id=info.continuousTaskId ?? -1
      if (!this.alive || token!==this.taskEpoch || !this.capture) {
        await this.releaseTask(id)
        return
      }
      this.taskId=id
      this.taskRequest=req
      this.taskStatus='屏幕共享后台任务已获准'
      this.log('background',this.taskStatus,0)
    } catch(error) {
      if (token!==this.taskEpoch) return
      this.taskStatus='后台任务未获准，请保持窗口可见'
      this.log('background',this.taskStatus,(error as BusinessError).code ?? -1)
    }
  }
  private async releaseTask(id:number): Promise<void> {
    try {
      if (id>=0) await tasks.stopBackgroundRunning(this.ctx,id)
      else await tasks.stopBackgroundRunning(this.ctx)
      this.log('background','已释放屏幕共享后台任务',0)
    } catch (error) { this.log('background','后台释放未确认',(error as BusinessError).code ?? -1) }
  }
  private micChanged(recording:boolean):void {
    this.recording=recording
    this.audioWarning=''
    const token=this.taskEpoch
    const agent=this.taskRequest?.wantAgent
    this.recordQueue=this.recordQueue.then(async()=>{
      if(!recording){
        if(this.audioId<0)return
        const previous=this.audioId
        await tasks.stopBackgroundRunning(this.ctx,previous)
        this.audioId=-1
        this.log('voiceBackground','已单独释放录音任务',0)
        return
      }
      if(!this.capture || !this.recording || token!==this.taskEpoch || this.audioId>=0)return
      const req=new tasks.ContinuousTaskRequest()
      req.backgroundTaskModes=[tasks.BackgroundTaskMode.MODE_AV_PLAYBACK_AND_RECORD]
      req.backgroundTaskSubmodes=[tasks.BackgroundTaskSubmode.SUBMODE_AUDIO_RECORD_NORMAL_NOTIFICATION]
      req.wantAgent=agent ?? await wantAgent.getWantAgent({
        wants:[{bundleName:'com.creekcai.friday',abilityName:'EntryAbility',action:'com.creekcai.friday.SHOW_MAIN'}],
        actionType:wantAgent.OperationType.START_ABILITY,requestCode:2,
        actionFlags:[wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      })
      if(!this.recording || token!==this.taskEpoch)return
      const info=await tasks.startBackgroundRunning(this.ctx,req)
      const id=info.continuousTaskId??-1
      if(id<0 || id===this.taskId)throw new Error('invalid audio task')
      this.audioId=id
      this.log('voiceBackground','后台录音任务已单独获准',0)
    }).catch((error:BusinessError)=>{
      const code=error.code??-1
      const msg=recording?'后台录音未获准，请保持主窗口可见':'录音后台任务释放未确认'
      if(token===this.taskEpoch && this.recording===recording)this.audioWarning=msg+'（'+code+'）'
      this.log('voiceBackground',msg,code)
    })
  }
  private captureChanged(active:boolean): void {
    this.capture=active
    if (active) { this.taskStatus='等待屏幕共享授权'; return }
    this.taskEpoch++
    if (this.taskId!==-1 || this.taskStatus==='屏幕共享后台任务已获准') this.releaseTask(this.taskId)
    this.taskId=-1
    this.taskRequest=undefined
    if(this.recording || this.audioId>=0)this.micChanged(false)
    this.taskStatus='采集已停止'
  }
  private stopCloud?:()=>void
  private stopAll(reason:string): void {
    // Revoke the active session even if the log page is in front.
    if(this.stopCloud)this.stopCloud()
    else this.cloud.cancel()
    const q=this.input?probe.cancel():0
    const rc=probe.captureStop()
    this.input=q!==0
    if (this.capture) this.captureChanged(false)
    this.log('stop',reason+(q===0?' · 输入已撤销':' · 请检查系统授权'),q)
    if(rc!==0) this.log('release','请检查共享状态',rc)
  }
  private showLogs(show:boolean): void {
    if (show===this.logsOpen) return
    if (!this.logsOpen) this.cloud.cancel()
    if (!show && this.capture) this.stopAll('进入登录页前停止本机采集')
    if(this.input) {
      this.input=probe.cancel()!==0
    }
    this.logsOpen=show
    try {this.content.scrollTo({xOffset:0,yOffset:0})} catch {}
  }
  private async exportBar():Promise<string>{
    if(this.input || this.capture)return '系统尚未确认停止，请回主窗口检查'
    this.log('voiceExport','从浮窗导出日志',0)
    await this.save()
    return this.exported
  }
  private async save(): Promise<void> {
    if(this.capture || this.input) return
    try {
      const paths=await new picker.DocumentViewPicker(this.ctx).save({newFileNames:['FRIDAY-'+Date.now()+'.csv']})
      if (!paths.length) { this.exported='已取消保存';return }
      const file=fs.openSync(paths[0],fs.OpenMode.CREATE|fs.OpenMode.WRITE_ONLY)
      try {
        if (fs.statSync(file.fd).size>0) {this.exported='文件已有内容，请选新文件名';return}
        const csv='\uFEFFsession,time_ms,step,status,code,delay_ms,cost_ms\n'+this.lines.join('\n')
        fs.writeSync(file.fd,csv)
        this.exported='日志已导出'
      } finally { fs.closeSync(file) }
    } catch {this.exported='保存失败，请换个本地目录'}
  }
  @Builder
  history() {
    Column({space:18}) {
      Row({space:12}){
        Text('操作日志').fontSize(25).fontWeight(FontWeight.Bold).fontColor(ink)
        Blank()
        Button('清空').enabled(!this.input && !this.capture).backgroundColor('#F1F5FA').fontColor(muted)
          .onClick(()=>this.getUIContext().showAlertDialog({title:'清空本次日志？',message:'尚未导出的记录将丢失。',
            primaryButton:{value:'取消',action:()=>{}},
            secondaryButton:{value:'清空',action:()=>{
              this.lines=[];this.rows=[];this.exported='已清空'
            }}
          }))
        Button('导出日志').enabled(!this.input && !this.capture).backgroundColor(forest).onClick(()=>this.save())
      }.width('100%')
      Text(this.exported || (this.input || this.capture?'请先停止操作再导出':'显示最近 40 条，退出前可导出本次完整记录。')).fontColor(muted).fontSize(14)
      ForEach(this.rows,(row:string)=>{
        Row({space:24}){
          Text(row.slice(0,8)).fontSize(14).fontColor(muted).width(72)
          Text(row.slice(12)).fontSize(15).lineHeight(23).fontColor(ink).layoutWeight(1)
        }.width('100%').padding({bottom:14}).border({width:{bottom:1},color:'#EDF0F4'})
      },(row:string,i:number)=>row+i)
    }.alignItems(HorizontalAlign.Start).width('100%').constraintSize({maxWidth:860})
  }

  @Builder
  logPage(){
    Column(){
      Row(){
        BackButton({goBack:()=>this.showLogs(false)})
        Blank()
        if(this.input || this.capture){
          Button('全部停止').backgroundColor('#C33D44').onClick(()=>this.stopAll('手动停止'))
        }
      }.width('100%').height(74).padding({left:24,right:24})
      Scroll(this.content){
        this.history()
      }.width('100%').layoutWeight(1).align(Alignment.Top).padding({left:28,right:28,top:14,bottom:32})
    }.width('100%').height('100%').backgroundColor('#FFFFFF')
  }
  build(){
    Stack(){
      if(this.logsOpen){this.logPage()}
      if(this.watched){
        SkyPanel({showMain:()=>{this.logsOpen=false},onBindStop:(cb? : ()=>void)=>{this.stopCloud=cb},audioWarning:this.audioWarning,client:this.cloud,exportNow:()=>this.exportBar(),onMic:(v:boolean)=>this.micChanged(v),
          showExport:()=>this.showLogs(true),onLog:(step:string,state:string,code:number,ms?:number)=>this.log(step,state,code,ms),
          onShare:(v:boolean)=>{this.captureChanged(v)},onInput:(v:boolean)=>{this.input=v}})
          .visibility(!this.logsOpen?Visibility.Visible:Visibility.None)
      }
      if(!this.watched){
        Column({space:20}){
          Image($r('app.media.ff_mark')).width(50).height(50)
          Text('正在检查锁屏保护，若长时间未就绪请重新打开。').fontColor(muted).fontSize(15)
        }.width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor('#FFFFFF')
      }
    }.width('100%').height('100%').backgroundColor('#FFFFFF')
  }
}
