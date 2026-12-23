import { FloatHost, BarState } from './FloatHost'
import { NoticeContent } from './NoticeContent'

const INK:string = '#121720'
const RIM:string = '#303948'
const WHITE:string = '#F6F8FB'
const MINT:string = '#16F5A0'
const STOP:string = '#FF8279'

// Same seven strokes and proportions as VoiceIME's SpeakingWave.
@Component
struct LiveWave {
  @Prop level:number = 0
  @Prop compact:boolean = false
  private readonly weights:number[] = [0.42, 0.63, 0.84, 1, 0.82, 0.61, 0.42]

  build(){
    Row({space:this.compact?2:3}){
      ForEach(this.weights,(weight:number)=>{
        Rect().width(this.compact?3:4).height(4+28*this.level*weight).radius(2).fill(MINT)
          .animation({duration:90,curve:Curve.EaseOut})
      },(weight:number)=>weight.toString())
    }.height(32).width(this.compact?34:48).alignItems(VerticalAlign.Center).justifyContent(FlexAlign.Center)
      .accessibilityLevel('no-hide-descendants')
  }
}

@Entry
@Component
struct VoiceBar {
  private owner?:FloatHost
  @State private view:BarState = new BarState()
  @State private more:boolean = false
  @State private inline:boolean = false
  @State private detail:string = ''
  private dismissed:string = ''
  private fadeTimer:number = -1
  private refresh=(s:BarState):void=>{
    this.getUIContext().runScopedTask(()=>{
      this.view=s
      this.present()
    })
  }
  private pick=(name:string):void=>{
    this.getUIContext().runScopedTask(()=>{
      if(name==='inline' || name==='compact'){
        this.inline=name==='inline'
        return
      }
      if(name==='dismiss'){
        this.dismissed=this.detail
        this.present()
        return
      }
      this.act(name)
    })
  }
  aboutToAppear():void {
    this.owner=FloatHost.current
    this.owner?.listen(this.refresh,this.pick)
  }
  aboutToDisappear():void {
    clearTimeout(this.fadeTimer)
    this.owner?.unlisten(this.refresh)
  }
  private act(action:string):void {
    this.more=false
    this.present()
    this.owner?.click(action)
  }
  private available():boolean {
    return this.view.ready || this.view.paused || this.view.active || this.view.mic
  }
  private pending():boolean{
    return !this.available() && this.view.starting
  }
  private label():string {
    if(this.view.speaker==='playing')return '打断朗读并说新任务'
    if(this.view.mic)return '关闭麦克风'
    if(this.view.paused)return '继续'
    if(this.view.active)return '打开麦克风'
    if(this.available())return '开始说话'
    return '主窗口'
  }
  private primary():void{
    if(this.view.paused)this.act('resume')
    else if(this.available())this.act('mic')
    else this.act('main')
  }
  private present():void{
    const status=this.view.status
    const warning=status.includes('失败') || status.includes('请移开') || status.includes('授权已') ||
      status.includes('中断') || status.includes('未能') || status.includes('停滞')
    const text=this.statusVisible()?(warning?status:this.view.feedback || status):''
    if(text!==this.detail){
      this.detail=text
      this.dismissed=''
      clearTimeout(this.fadeTimer)
      // Short local action receipts should not permanently cover the desktop.
      if(!this.view.feedback && text.startsWith('已发送')){
        this.fadeTimer=setTimeout(()=>{
          if(this.detail===text && !this.view.feedback){
            this.dismissed=text
            this.present()
          }
        },2600)
      }
    }
    this.owner?.present(this.dismissed===text?'':text,this.more,this.view.paused)
  }
  private statusVisible():boolean {
    const s=this.view.status
    if(this.view.feedback)return true
    if(!s || s==='等待连接' || s==='正在连接 Skydive' || s==='正在核对显示器' ||
      s==='屏幕共享中' || s==='画面发送中 · 点开始说话' || s==='已停止语音、共享和输入' ||
      s==='已停止操作和共享')return false
    if(s.includes('失败') || s.includes('等待新画面') || s.includes('请移开') || s.includes('停滞') ||
      s.includes('请松开') || s.includes('请检查') || s.includes('已打断'))return true
    if(this.view.mic && s.startsWith('正在听') && s.endsWith(' · 画面发送中'))return false
    return true
  }
  @Builder
  shareHandle(){
    Row({space:5}){
        Circle().width(6).height(6).fill(this.available()?'#FFA862':'#A6B2C3')
        Column({space:1}){
          Text(this.available()?'共享中':this.pending()?'准备中':'已停止').fontSize(12)
            .fontColor(WHITE).maxLines(1)
          if(this.view.speaker==='playing'){
            Text('AI合成').fontSize(12).fontWeight(FontWeight.Medium).fontColor(MINT).maxLines(1)
          }
        }
    }.width(61).height(44).justifyContent(FlexAlign.Center)
      .accessibilityGroup(true).accessibilityText(this.view.status+'，拖动浮窗')
      .onTouch((e:TouchEvent)=>{if(e.type===TouchType.Down)this.owner?.move()})
    Rect().width(1).height(17).radius(0.5).fill(RIM)
  }
  @Builder
  waveform(){
    Button({type:ButtonType.Capsule,stateEffect:false}){
      if(this.view.speaker==='playing'){
        Image($r('app.media.ff_mic')).width(18).height(18).fillColor(MINT)
      }else if(this.view.mic){
        LiveWave({level:this.view.level,compact:!!this.view.speaker})
      }else{
        Row({space:5}){
          if(this.view.paused){
            Image($r('app.media.ff_play')).width(17).height(17).fillColor(MINT)
          }else if(this.view.active){
            Image($r('app.media.ff_mic_off')).width(21).height(21).fillColor(MINT)
          }else if(this.available()){
            Image($r('app.media.ff_mic')).width(18).height(18).fillColor(MINT)
          }
          if(!this.view.active || this.view.paused){
            Text(this.label()).fontSize(14).fontColor(this.pending()?'#CBD4E1':MINT)
              .fontWeight(FontWeight.Medium).maxLines(1)
          }
        }.alignItems(VerticalAlign.Center)
      }
    }.padding(0).layoutWeight(1).height(42).backgroundColor(Color.Transparent)
      .accessibilityText(this.label()).onClick(()=>this.primary())
  }
  @Builder
  speakerButton(){
    Button({type:ButtonType.Circle}){
      Image(this.view.speaker==='muted'?$r('app.media.ff_silent'):$r('app.media.ff_speaker'))
        .width(18).height(18).fillColor(this.view.speaker==='playing'?INK:WHITE)
    }.width(31).height(31).padding(0).backgroundColor(this.view.speaker==='playing'?MINT:Color.Transparent)
      .accessibilityText(this.view.speaker==='muted'?'恢复朗读':this.view.speaker==='playing'?'AI 合成语音播放中，点击静音':'本次操控静音朗读')
      .onClick(()=>this.act('speaker'))
  }
  @Builder
  pauseButton(){
    if(this.view.paused || this.view.mic || this.view.active){
      Button({type:ButtonType.Circle}){
        if(this.view.paused){
          Image($r('app.media.ff_mic')).width(18).height(18).fillColor(WHITE)
        }else{
          Row({space:3}){
            Rect().width(4).height(14).radius(1.5).fill(WHITE)
            Rect().width(4).height(14).radius(1.5).fill(WHITE)
          }
        }
      }.padding(0).width(35).height(35).backgroundColor(Color.Transparent)
        .accessibilityText(this.view.paused?'开始新任务':'打断并关闭麦克风')
        .onClick(()=>this.act(this.view.paused?'mic':'interrupt'))
    }
  }
  @Builder
  moreButton(){
    Button({type:ButtonType.Circle}){
      Row({space:3}){
        Circle().width(3.5).height(3.5).fill('#CFD7E5')
        Circle().width(3.5).height(3.5).fill('#CFD7E5')
        Circle().width(3.5).height(3.5).fill('#CFD7E5')
      }
    }.width(35).height(35).padding(0).backgroundColor(this.more?'#303948':Color.Transparent)
      .accessibilityText(this.more?'收起菜单':'更多操作')
      .onClick(()=>{this.more=!this.more;this.present()})
  }
  @Builder
  stopButton(){
    Button({type:ButtonType.Circle}){
      Rect().width(14).height(14).radius(3).fill(STOP)
    }.width(38).height(38).padding(0).backgroundColor(Color.Transparent)
      .accessibilityText('停止共享、语音和操作').onClick(()=>this.act('stop'))
  }
  build(){
    Column({space:8}){
      if(this.inline){
        Column(){
          NoticeContent({text:this.detail,menu:this.more,choose:this.pick})
        }.layoutWeight(1).width(254)
      }
      Row(){
        this.shareHandle()
        this.waveform()
        if(this.view.speaker){this.speakerButton()}
        this.pauseButton()
        this.moreButton()
        this.stopButton()
      }.padding({left:7,right:7}).height(52).width(254)
        .alignItems(VerticalAlign.Center).backgroundColor(INK)
        .border({width:1,color:'#282F3B',radius:26}).borderRadius(26)
    }.width('100%').height('100%').justifyContent(FlexAlign.End)
      .alignItems(HorizontalAlign.Center).backgroundColor(Color.Transparent)
  }
}
