import { window, display } from '@kit.ArkUI'
import { common } from '@kit.AbilityKit'
import { BusinessError, commonEventManager as events } from '@kit.BasicServicesKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { pasteboard } from '@kit.BasicServicesKit'
import clock from '@ohos.systemDateTime'

const source = 'com.creekcai.friday'
const action = 'com.creekcai.freefallpaper.TRIAL'
const reply = 'com.creekcai.friday.RECEIPT'
const initial = '左侧原文||右侧原文'
const tokens = ['', '', 'TestA12', '方案A12，测试完成', '第一行 A12\n第二行，测试完成']
function now(): number { return clock.getUptime(clock.TimeType.STARTUP,true)/1000000 }

@Entry
@Component
struct Index {
  @State mode: number = -1
  @State note: string = '请回到 Freefall，按向导开始跨应用测试。'
  @State value: string = ''
  @State pending: boolean = false
  @State active: boolean = false
  private ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext
  private win: window.Window = this.ctx.windowStage.getMainWindowSync()
  private controller: TextAreaController = new TextAreaController()
  private sub?: events.CommonEventSubscriber
  private lockedSub?: events.CommonEventSubscriber
  private available: boolean = false
  private closed: boolean = false
  @State private invitation:number = 0
  @State private armed:boolean = false
  @State private completed:number = 0
  private cutoff:number = 0
  private cloudWindow:number = -1
  private cloudModes:number[] = []
  private lastTicket: number = -1
  private ticket: number = -1
  private due: number = 0
  private original: string = ''
  private caret: number = -1
  private selected: boolean = false
  private positioned: boolean = false
  private failureStage: number = 3
  private reasons: string[] = ["测试窗取消","测试窗失焦","通信失败","测试窗检查异常","已关闭","准备超时","剪贴板计数不可用","写入剪贴板失败","临时文件准备失败","文本框未聚焦","窗口未在前台","测试内容变化","存在选区","插入点偏移","核对超时","文本区过小","剪贴板发生变化","鼠标未停在白色区域","坐标越界","窗口身份不符","窗口位置变化","正在复位","复位光标失败","读取剪贴板计数失败","查询坐标处窗口失败","等待指令超时","手动取消","尚未准备","确认窗口失败"]
  private scrollY: number = 0
  private before: number = 0
  private changed: number = -1
  private hovering: boolean = false
  private focused: boolean = false
  private observing: boolean = false
  private pasted: boolean = false
  private clicked: boolean = false
  private names: string[] = ['点击','滚动','英文插入','中文插入','多行插入','移动','双击','右击','拖动','向右','全选','向右选择','行末','英文键入']
  private hints: string[] = [
    '观察光标位置。','观察首行变化。','检查两个竖线之间的英文。','检查两个竖线之间的中文和全角逗号。',
    '检查两行文字与换行。','观察指针是否移到中心右侧。','观察双击选词。','观察右键菜单。','观察拖动选区。',
    '光标应向右移动一格。','应选中全文。','应选中右侧竖线。','光标应移动到行末。','请先切到英文输入，观察两条竖线之间是否出现 a。'
  ]
  private centerX: number = 0
  private centerY: number = 0
  private leftPress: number = 0
  private leftRelease: number = 0
  private rightPressed: boolean = false
  private rightReleased: boolean = false
  private moved: boolean = false
  private dragStart: boolean = false
  private dragMotion: boolean = false
  private dragEnd: boolean = false
  private selectionStart: number = -1
  private selectionEnd: number = -1
  private usesClipboard(): boolean { return this.mode>=2 && this.mode<=4 }
  private mouseMode(): boolean { return this.mode>=5 && this.mode<=8 }
  private trackMouse(event: MouseEvent): void {
    if (!this.observing || !this.mouseMode()) return
    const x=this.getUIContext().vp2px(event.displayX)-this.centerX
    const y=this.getUIContext().vp2px(event.displayY)-this.centerY
    const right=Math.abs(x-32)<=5 && Math.abs(y)<=5
    if (event.action===MouseAction.Move) {
      if (right) this.moved=true
      if (this.dragStart && this.leftRelease===0 && x>-30) this.dragMotion=true
    }
    if (event.button===MouseButton.Left) {
      if (event.action===MouseAction.Press) {
        this.leftPress++
        this.dragStart=Math.abs(x+32)<=5 && Math.abs(y)<=5
      }
      if (event.action===MouseAction.Release) {
        this.leftRelease++
        this.dragEnd=this.dragStart && right
      }
    }
    if (event.button===MouseButton.Right) {
      if (event.action===MouseAction.Press) this.rightPressed=true
      if (event.action===MouseAction.Release) this.rightReleased=true
    }
  }
  private focusEvent = (event: window.WindowEventType): void => {
    if(event===window.WindowEventType.WINDOW_INACTIVE && this.armed) { this.endCloud();return }
    if (event!==window.WindowEventType.WINDOW_INACTIVE || !this.active) return
    if (this.observing && this.mode===7 && this.rightPressed) {
      this.send([2,2,0,1])
      this.reset('右击后窗口失焦，请核对菜单并返回 Freefall。')
    } else this.abort(1)
  }
  async aboutToAppear(): Promise<void> {
    try {
      this.win.on('windowEvent',this.focusEvent)
      this.lockedSub=await events.createSubscriber({events:['usual.event.SCREEN_OFF','usual.event.SCREEN_LOCKED']})
      if (this.closed) return
      events.subscribe(this.lockedSub,(err,data)=>{
        if (err && err.code) this.available=false
        if ((err && err.code) || data.event==='usual.event.SCREEN_OFF' || data.event==='usual.event.SCREEN_LOCKED') {
          if(this.invitation)this.endCloud()
          if (this.ticket>=0) this.abort(26)
        }
      })
      this.sub = await events.createSubscriber({events:[action], publisherBundleName:source})
      if (this.closed) return
      this.available=true
      events.subscribe(this.sub,(err,data)=>{
        if (!this.available || this.closed) return
        if (err && err.code) { this.abort(2); return }
        const task=this.receive(data.data ?? '')
        const token=this.ticket
        task.catch((error:BusinessError)=>{ if(this.ticket===token) this.abort(this.failureStage,error.code ?? -1) })
      })
    } catch { this.note='无法接收测试，请检查系统支持' }
  }
  aboutToDisappear(): void {
    this.closed=true
    this.available=false
    this.endCloud()
    this.abort(4)
    if (this.lockedSub) events.unsubscribe(this.lockedSub)
    if (this.sub) events.unsubscribe(this.sub)
    this.win.off('windowEvent',this.focusEvent)
  }
  private send(values: number[]): void {
    events.publish(reply,{bundleName:source,data:[this.ticket,...values].join('|')},()=>{})
  }
  private reset(message: string): void {
    this.active=false
    this.pending=false
    this.observing=false
    this.note=message
    this.ticket=-1
  }
  private abort(reason: number, code: number = -1): void {
    if (this.ticket>=0) this.send([0,reason,code])
    this.reset(this.reasons[reason]+'，请回 Freefall')
  }
  private notifyPilot(status:number):void {
    events.publish(reply,{bundleName:source,data:this.invitation+'|5|'+status},()=>{})
  }
  private endCloud():void {
    if(!this.invitation)return
    this.notifyPilot(0)
    this.armed=false
    this.invitation=0
    this.reset('云端已停止 · 已核实 '+this.completed+' 步')
  }
  private arm():void {
    if(!this.invitation || this.armed || !this.win.isFocused() || now()>=this.cutoff)return
    this.cloudWindow=this.win.getWindowProperties().id
    this.armed=true
    this.note='请把鼠标停在下方白色区域，不要点击。等待云端指令。'
    const token=this.invitation
    setTimeout(()=>{if(this.invitation===token && this.armed)this.notifyPilot(1)},1800)
  }
  private expectedCaret(): number {
    if (this.usesClipboard() || this.mode>=9) return 5
    return this.mode===1 ? this.original.indexOf('50    临时') : 0
  }
  private checkSheet(): boolean {
    let error=0
    this.failureStage=28
    if (!this.active) error=27
    else if (!this.positioned) error=21
    else if (!this.win.isFocused() || !this.win.isWindowShowing()) error=10
    else if (!this.focused) error=9
    else if (!this.hovering) error=17
    else if (this.value!==this.original) error=11
    else if (this.selected) error=12
    else if (this.controller.getCaretOffset().index!==this.expectedCaret()) error=13
    else if (now()<this.due || now()>this.due+350) error=14
    else if (this.usesClipboard()) {
      this.failureStage=23
      if (pasteboard.getSystemPasteboard().getChangeCount()!==this.changed) error=16
    }
    if (error!==0) { this.abort(error); return false }
    return true
  }
  private async receive(raw: string): Promise<void> {
    const fields = raw.split('|').map((v:string)=>Number(v))
    const id = fields[0]
    if(fields[1]===5 && fields.length===3 && Number.isSafeInteger(id) && id>0){
      if(fields[2]===0 && id===this.invitation)this.endCloud()
      if(fields[2]===1 && !this.invitation && !this.pending && !this.active && id>this.lastTicket){
        this.lastTicket=id
        this.invitation=id
        this.cutoff=now()+85000
        this.completed=0
        this.mode=-1
        this.value=''
        this.cloudModes=[]
        this.note='Freefall 请求本轮云端操作。请仅在你刚发起测试时同意。'
        setTimeout(()=>{if(this.invitation===id)this.endCloud()},85000)
      }
      return
    }
    if(fields[1]===1 && (this.invitation || fields.length===5)){
      if(!this.armed || fields.length!==5 || fields[4]!==this.invitation || this.pending || this.active ||
        this.cloudModes.length>=3 || this.cloudModes.includes(fields[2]) || ![0,1,3].includes(fields[2]) ||
        !this.win.isFocused() || this.win.getWindowProperties().id!==this.cloudWindow || now()>=this.cutoff) return
    }
    if (fields[1]===4 && fields.length===3 && fields[2]===1 && Number.isSafeInteger(id) && id>0) {
      if (this.available && !this.active && !this.pending) {
        events.publish(reply,{bundleName:source,data:id+'|4|1'},()=>{})
        this.note='已响应本机 Freefall。等待你在主应用中开始单次测试。'
      }
      return
    }
    if (fields[1]===1 && (fields.length===4 || fields.length===5)) {
      if (!this.available || id<=this.lastTicket) return
      if (!Number.isSafeInteger(id) || id<=0 || !Number.isInteger(fields[2]) ||
        fields[2]<0 || fields[2]>13 || !(fields[3]>now() && fields[3]<=now()+8100)) return
      if (this.ticket>0) this.abort(26)
      this.lastTicket=id
      this.reset('请在倒计时结束前点下方按钮。')
      this.ticket=id
      this.mode=fields[2]
      this.due=fields[3]
      this.pending=true
      if(!this.armed)this.hovering=false
      if(!this.armed)this.focused=false
      this.positioned=false
      this.selected=false
      this.selectionStart=-1
      this.selectionEnd=-1
      this.leftPress=0
      this.leftRelease=0
      this.rightPressed=false
      this.rightReleased=false
      this.moved=false
      this.dragStart=false
      this.dragMotion=false
      this.dragEnd=false
      if(this.armed){
        this.cloudModes.push(this.mode)
        this.prepare()
      }
      setTimeout(()=>{ if(this.ticket===id) this.abort(25) },10500)
      return
    }
    if (this.ticket!==id || id<=0) return
    if (fields[1]===0) { this.reset('本轮已结束，请回 Freefall'); return }
    if (fields[1]!==2 || this.observing) return
    if (!this.checkSheet()) return
    this.failureStage=28
    const d=display.getDefaultDisplaySync()
    const area=this.getUIContext().getComponentUtils().getRectangleById('sheet')
    if (area.size.height<60 || area.size.width<120) { this.abort(15); return }
    const x=Math.round(area.screenOffset.x+area.size.width/2)
    const y=Math.round(area.screenOffset.y+area.size.height/2)
    if (x<=32 || y<=0 || x+32>=d.width || y>=d.height) { this.abort(18); return }
    this.failureStage=24
    const own=await window.getWindowsByCoordinate(d.id,1,x,y)
    if (this.ticket!==id || this.observing || !this.checkSheet()) return
    this.failureStage=28
    const current=this.getUIContext().getComponentUtils().getRectangleById('sheet')
    const windowId=this.win.getWindowProperties().id
    if (own.length!==1 || own[0].getWindowProperties().id!==windowId) { this.abort(19); return }
    if (x!==Math.round(current.screenOffset.x+current.size.width/2) ||
        y!==Math.round(current.screenOffset.y+current.size.height/2)) { this.abort(20); return }
    this.centerX=x
    this.centerY=y
    this.before=this.scrollY
    this.observing=true
    this.send([1,windowId,d.id,x,y,now()])
    setTimeout(()=>{if(this.ticket===id && this.observing) this.finish()},1100)
  }
  private prepare(): void {
    if (!this.pending || now()+400>=this.due) { this.abort(5); return }
    try {
      if(!this.armed)this.controller=new TextAreaController()
      this.pending=false
      this.active=true
      this.pasted=false
      this.clicked=false
      this.caret=0
      this.scrollY=0
      this.original=initial
      if (this.mode<2 || this.mouseMode()) {
        this.original=''
        for (let i=1;i<=100;i++) {
          this.original+=this.mouseMode() ? i+'   Freefall  测试选区   Freefall  测试选区   Freefall  测试选区\n' : i+'    临时测试行\n'
        }
      } else if (this.usesClipboard()) {
        this.failureStage=7
        const clip=pasteboard.getSystemPasteboard()
        const data=pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,tokens[this.mode])
        const prop=data.getProperty()
        prop.shareOption=pasteboard.ShareOption.INAPP
        data.setProperty(prop)
        clip.setDataSync(data)
        this.failureStage=23
        this.changed=clip.getChangeCount()
        if (this.changed<=0) { this.abort(6); return }
      }
      this.failureStage=8
      const path=this.ctx.tempDir+'/trial.txt'
      const f=fs.openSync(path,fs.OpenMode.CREATE|fs.OpenMode.TRUNC|fs.OpenMode.WRITE_ONLY)
      try { fs.writeSync(f.fd,this.original) } finally { fs.closeSync(f) }
      this.value=fs.readTextSync(path)
      const id=this.ticket
      this.note='将鼠标移到白色文本区中央，停住，不要点击。'
      this.failureStage=22
      setTimeout(()=>{
        if (!this.active || this.ticket!==id) return
        try {
          this.getUIContext().getFocusController().requestFocus('sheet')
          setTimeout(()=>{
            if (!this.active || this.ticket!==id) return
            try {
              this.controller.caretPosition(this.expectedCaret())
              this.positioned=true
              this.send([3,this.win.getWindowProperties().id,display.getDefaultDisplaySync().id])
            } catch { this.abort(22) }
          },100)
        } catch { this.abort(9) }
      },100)
    } catch (error) { this.abort(this.failureStage,(error as BusinessError).code ?? -1) }
  }
  private finish(): void {
    let match=false
    let failure=1
    if (this.mode===0) match=this.clicked && this.caret>0
    if (this.mode===1) failure=4
    if (this.mode===1) match=Math.abs(this.scrollY-this.before)>0.5
    if (this.usesClipboard()) {
      const token=tokens[this.mode]
      match=this.pasted && this.value==='左侧原文|'+token+'|右侧原文'
      if (!this.pasted) failure=5
      else if (this.value===initial) failure=6
      if (this.value===initial+token) failure=2
      else if (this.value!==initial && this.value!=='左侧原文|'+token+'|右侧原文') failure=3
    }
    let review=false
    if (this.mouseMode()) {
      if (this.mode===5) match=this.moved
      if (this.mode===6) match=this.leftPress===2 && this.leftRelease===2 && this.selected
      if (this.mode===7) match=this.rightPressed && this.rightReleased
      if (this.mode===8) match=this.dragEnd && this.dragMotion && this.selected
      review=!match
    }
    if (this.mode>=9 && this.mode<=12) {
      const index=this.controller.getCaretOffset().index
      if (this.mode===9) match=!this.selected && index===6
      if (this.mode===10) match=this.selectionStart===0 && this.selectionEnd===initial.length
      if (this.mode===11) match=this.selectionStart===5 && this.selectionEnd===6
      if (this.mode===12) match=!this.selected && index===initial.length
      match=match && this.value===initial
    }
    if (this.mode===13) match=this.value==='左侧原文|a|右侧原文'
    const status=match?1:(review?2:0)
    if(this.armed && match)this.completed++
    this.send([2,status,this.usesClipboard()?this.value.length:0,match?0:failure])
    if(this.armed){
      this.reset(match?'已核实 '+this.completed+' 步，请保持悬停。':'操作未匹配，等待停止。')
      return
    }
    this.reset(match?'已检测到预期变化，请核对后返回 Freefall。':
      (review?'无法自动核实，请目视检查后返回 Freefall。':'未检测到预期变化，请返回 Freefall。'))
  }
  build() {
    Column({space:14}) {
      Text('Freefall 练习纸  0.5.2').fontSize(25).fontWeight(FontWeight.Bold)
      if(this.invitation){
        Text('本轮仅操作此练习纸，最多各一次点击、滚动、中文插入。每步复位样例。插入会覆盖剪贴板，内容为「方案A12，测试完成」。').fontSize(14)
        Row({space:8}){
          if(!this.armed){Button('同意操作及覆盖剪贴板').backgroundColor('#205D53').onClick(()=>this.arm())}
          Button('停止云端').backgroundColor('#9D3933').onClick(()=>this.endCloud())
          Text('已核实 '+this.completed+' 步')
        }
      }
      Text(this.mode<0?'等待测试':this.names[this.mode]+'  ·  trial.txt')
      if (this.mode>=0) {
        Text(this.hints[this.mode]).fontSize(15).fontColor('#38534D')
      }
      Text(this.note).height(54).fontColor('#205D53')
      if (this.pending) {
        if (this.usesClipboard()) {
          Text('将覆盖当前剪贴板，仅供本窗口粘贴。测试文字为「'+tokens[this.mode]+'」。')
        }
        Button(this.usesClipboard()?'同意覆盖剪贴板并准备':'准备本轮').backgroundColor('#205D53').onClick(()=>this.prepare())
      }
      if (!this.pending) {
        TextArea({text:this.value,controller:this.controller}).id('sheet').width('95%').height(240)
          .fontSize(18).lineHeight(30).backgroundColor('#FFFFFF').enableKeyboardOnFocus(false)
          .onMouse((e:MouseEvent)=>this.trackMouse(e))
          .onHover((over:boolean)=>{this.hovering=over})
          .onFocus(()=>{this.focused=true})
          .onBlur(()=>{this.focused=false})
          .onTextSelectionChange((a:number,b:number)=>{
            this.selected=a!==b
            this.caret=a===b?a:-1
            this.selectionStart=Math.min(a,b)
            this.selectionEnd=Math.max(a,b)
          })
          .onContentScroll((x:number,y:number)=>{this.scrollY=y})
          .onClick(()=>{if(this.observing)this.clicked=true})
          .onPaste((v:string,e:PasteEvent)=>{
            if(!this.observing || !this.usesClipboard() || pasteboard.getSystemPasteboard().getChangeCount()!==this.changed || v!==tokens[this.mode]) { e.preventDefault?.(); return }
            this.pasted=true
          })
          .onChange((v:string)=>{this.value=v})
      }
      if (!this.invitation && (this.active || this.pending)) {
        Button('取消本轮').backgroundColor('#9D3933').onClick(()=>this.abort(26))
      }
    }.padding(20).width('100%').height('100%').backgroundColor('#F4F7F5')
  }
}
