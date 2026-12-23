import { BusinessError, commonEventManager as events } from '@kit.BasicServicesKit'
import { window, display } from '@kit.ArkUI'
import { common } from '@kit.AbilityKit'
import clock from '@ohos.systemDateTime'
import screenLock from '@ohos.screenLock'
import probe from 'libprobe.so'
function now(): number { return clock.getUptime(clock.TimeType.STARTUP,true)/1000000 }

@Component
export struct InputPanel {
  @Prop @Watch('terminate') stopId: number = 0
  @Prop @Watch('changedPage') visiblePage: boolean = false
  onLog: (step:string,status:string,code:number,delay:number,cost:number)=>void = ()=>{}
  onActive: (active:boolean)=>void = ()=>{}
  @State private companion: boolean = false
  @State private mode: number = 0
  @State private connected: boolean = false
  @State private probing: boolean = false
  private ping: number = -1
  @State private phase: string = 'idle'
  @State private note: string = '请先在本窗口试验单击。'
  @State private hits: number = 0
  @State private confirmed: boolean = false
  @State private observation: boolean = false
  @State private remaining: number = 0
  @State private delta: number = 120
  @State private result: string = ''
  @State private rounds: number = 0
  @State private passed: number = 0
  @State private needsRevoke: boolean = false
  private evidence: boolean = false
  private hover: boolean = false
  private win: window.Window = (this.getUIContext().getHostContext() as common.UIAbilityContext).windowStage.getMainWindowSync()
  private peer?: events.CommonEventSubscriber
  private preparedWindow: number = -1
  private preparedDisplay: number = -1
  private epoch: number = 0
  private ticket: number = -1
  private due: number = 0
  private expiry: number = 0
  private timer: number = -1
  private alive: boolean = true
  private reasons: string[] = ["测试窗取消","测试窗失焦","通信失败","测试窗检查异常","已关闭","准备超时","剪贴板计数不可用","写入剪贴板失败","临时文件准备失败","文本框未聚焦","窗口未在前台","测试内容变化","存在选区","插入点偏移","核对超时","文本区过小","剪贴板发生变化","鼠标未停在白色区域","坐标越界","窗口身份不符","窗口位置变化","正在复位","复位光标失败","读取剪贴板计数失败","查询坐标处窗口失败","等待指令超时","手动取消","尚未准备","确认窗口失败"]
  private outcomes: string[] = ['未确认','点击未改变插入点','末尾追加','内容或位置错误','滚动位置未变','未收到有效粘贴','粘贴后原文未变']
  private names: string[] = ['单击','滚动','英文粘贴','中文粘贴','多行粘贴','移动鼠标','双击','右击','拖动','右方向键','全选','向右选字','行尾','输入 a']
  private hints: string[] = ['看插入点是否移动。','看行号是否滚动。','两竖线间应出现 TestA12。','两竖线间应出现「方案A12，测试完成」。','应插入两行，左右原文保留。','观察指针是否移到中心右侧。','看是否选中一个词。','观察菜单是否打开，完成后手动关闭。','观察文本是否出现选区。','光标应向右移动一位。','观察文字是否全部选中。','应向右选中一个字符。','光标应移至行尾。','请先切换英文输入法，检查 a 是否插入。']
  private eventsPerAction: number[] = [2,3,2,2,2,1,4,2,10,2,4,4,2,2]

  private focusHandler = (event: window.WindowEventType): void => {
    if (event===window.WindowEventType.WINDOW_INACTIVE && !this.companion &&
      (this.phase==='local' || this.phase==='checking')) this.stop('已失焦，取消本窗口操作')
    if (event===window.WindowEventType.WINDOW_ACTIVE && this.companion &&
      (this.phase==='verify' || this.phase==='proof')) this.stop('焦点已变')
  }
  async aboutToAppear(): Promise<void> {
    try {
      this.win.on('windowEvent',this.focusHandler)
      const peer=await events.createSubscriber({events:['com.creekcai.friday.RECEIPT'],publisherBundleName:'com.creekcai.freefallpaper'})
      if (!this.alive) return
      this.peer=peer
      events.subscribe(peer,(err,data)=>{
        if (err && err.code) { if (this.ticket>0) this.stop('测试窗通信异常'); return }
        this.receipt(data.data ?? '')
      })
    } catch { this.note='练习纸通信不可用，仍可测试本窗口' }
  }
  aboutToDisappear(): void {
    this.alive=false
    this.terminate()
    try {
      this.win.off('windowEvent',this.focusHandler)
      if (this.peer) events.unsubscribe(this.peer)
    } catch {}
  }
  private changedPage(): void {
    if (!this.visiblePage) {
      this.ping=-1
      this.probing=false
    }
    if (!this.visiblePage && this.phase!=='idle') this.stop('离开输入页')
  }
  private terminate(): void {
    this.ping=-1
    this.probing=false
    this.connected=false
    if (this.phase!=='idle' || this.needsRevoke) this.stop('已停止')
    this.companion=false
    this.mode=0
    this.observation=false
    this.evidence=false
    this.result=''
    this.rounds=0
    this.passed=0
    this.note='已停止，可重新授权'
  }
  private log(step:string,status:string,code:number=-1,delay:number=-1,cost:number=-1): void {
    this.onLog(step,status,code,delay,cost)
  }
  private textMode(): boolean { return this.mode>=2 && this.mode<=4 }
  private stop(reason:string): void {
    this.epoch++
    clearInterval(this.timer)
    this.phase='idle'
    this.remaining=0
    const q=probe.cancel()
    if (this.ticket>0) {
      try { this.signal(0) } catch {}
      this.ticket=-1
    }
    this.needsRevoke=q!==0
    if (this.needsRevoke) this.observation=false
    this.log('cancel',reason,q)
    this.onActive(this.needsRevoke)
    this.note=reason+(q===0?' · 已撤销':' · 撤销未确认，请检查系统授权')
  }
  private request(): void {
    if (this.phase!=='idle' || this.needsRevoke || !this.visiblePage || this.probing) return
    this.evidence=false
    this.observation=false
    this.result=''
    const rc=probe.request()
    this.log('request',(this.companion?'练习纸':'本窗口')+' · '+this.names[this.mode],rc)
    if (rc===3900008 || rc===3900005) {
      this.note=rc===3900008?'其他应用已占用授权':'系统正在处理授权'
      return
    }
    if (rc!==0) { this.stop(rc===801?'系统不支持':'未获得新授权 '+rc); return }
    this.phase='pending'
    this.note='请在系统弹窗选择允许或拒绝'
    this.onActive(true)
    this.expiry=now()+60000
    this.timer=setInterval(()=>{try { this.tick() } catch {this.stop('检查异常')}},80)
  }
  private tick(): void {
    if (now()>=this.expiry) { this.stop('授权会话已过期'); return }
    const cb=probe.callback()
    if (this.phase==='pending') {
      if (cb===-1 || cb===1) return
      this.log('callback',cb===2?'同意':'拒绝或未授权',cb)
      if (cb!==2) { this.stop('系统未授权'); return }
      this.phase='ready'
      this.note='授权已确认，请点「开始一次」'
    }
    const q=probe.query()
    if (cb!==2 || q!==2) { this.stop('授权已变化'); return }
    if (this.phase==='cross' && now()>=this.due) {
      let focused = true
      try { focused=this.win.isFocused() } catch { this.stop('无法检查焦点');return }
      this.log('timer',focused?'有焦点':'失焦',q,now()-this.due)
      if (focused || now()>this.due+250) { this.stop('未切换或触发超时'); return }
      if (this.preparedWindow<=0) { this.stop('未收到准备确认，请在练习纸点准备'); return }
      this.phase='proof'
      this.signal(2)
      return
    }
    if (this.phase==='cross') this.remaining=Math.ceil((this.due-now())/1000)
    if ((this.phase==='proof' || this.phase==='verify') && now()>this.due+450) {
      this.stop('未及时确认测试窗，请确认两个应用已打开'); return
    }
    if (this.phase==='result' && now()>this.due+2200) { this.stop('未收到测试窗结果'); return }
    if (this.phase === 'checking' && now()>this.due+250) { this.stop('检查超时'); return }

    if (this.phase!=='local') return
    this.remaining=Math.max(0,Math.ceil((this.due-now())/1000))
    if (now()<this.due) return
    this.phase='checking'
    this.log('timer','本窗口',q,now()-this.due)
    this.fire(this.epoch)
  }
  private start(): void {
    if (this.phase!=='ready') { this.note='请先请求授权'; this.log('blocked','未授权'); return }
    if (!this.visiblePage || now()+11000>=this.expiry || probe.query()!==2) {this.stop('授权已变或即将过期');return}
    if (this.companion) {
      if (!this.connected || !this.confirmed || !this.peer) {this.stop('请先通过单击并打开练习纸');return}
      this.ticket=Math.floor(now()*1000)+1
      this.preparedWindow=-1
      this.preparedDisplay=-1
      this.phase='cross'
      this.remaining=8
      this.due=now()+8000
      this.note='请在练习纸点准备，并悬停白色区域'
      try { this.signal(1) } catch { this.stop('无法通知练习纸') }
    } else {
      this.phase='local'
      this.remaining=3
      this.due=now()+3000
      this.note='移入下方绿色测试区，保持不动'
    }
  }
  private invoke(x:number,y:number,id:number,screen:number): boolean {
    const data=probe.perform(this.mode,x,y,id,screen,this.delta,this.due)
    let ok=data.length===3*this.eventsPerAction[this.mode]
    for(let i=0;i<data.length;i+=3) {
      this.log('input',this.names[this.mode]+' · 阶段'+(i/3+1),data[i],data[i+1],data[i+2])
      if (data[i]!==0) ok=false
    }
    if (!ok) this.stop('调用未完成，请检查日志')
    return ok
  }
  private signal(type: number): void {
    const token = this.epoch
    const message = [this.ticket,type,this.mode,this.due].join('|')
    events.publish('com.creekcai.freefallpaper.TRIAL',{bundleName:'com.creekcai.freefallpaper',data:message},(err)=>{
      if (type!==0 && token===this.epoch && err && err.code) this.stop('发送测试通知失败')
    })
  }
  private async receipt(raw: string): Promise<void> {
    const fields = raw.split('|').map((v:string)=>Number(v))
    if (this.probing && this.ping>0 && fields[0]===this.ping && fields[1]===4 && fields[2]===1) {
      this.probing=false
      this.ping=-1
      this.connected=true
      this.choose(true,0)
      this.note='练习纸已响应，请选一个动作'
      return
    }
    if (!this.companion || this.ticket<=0 || this.ticket!==fields[0]) return
    const token=this.epoch
    let stage='准备确认'
    try {
      if (fields[1]===3 && fields.length===4 && this.phase==='cross' && this.preparedWindow===-1) {
        this.preparedWindow=fields[2]
        this.preparedDisplay=fields[3]
        this.log('peer','已准备')
        this.note='请把鼠标停在练习纸白色文本区中央'
        return
      }
      if (fields[1]===0) {
        const reason=this.reasons[fields[2]] ?? '测试窗取消或版本不匹配'
        this.log('peerFailure',reason,Number.isInteger(fields[3])?fields[3]:-1)
        this.stop(reason)
        return
      }
      if (fields[1]===2 && this.phase==='result' && fields.length===5) {
        const count=fields[3]
        if (!Number.isSafeInteger(count) || count<0) { this.stop('结果无效'); return }
        const lengths=[17,20,'左侧原文|第一行 A12\n第二行，测试完成|右侧原文'.length]
        this.evidence=fields[2]===1 && (!this.textMode() || count===lengths[this.mode-2])
        const outcome=this.evidence?'已匹配':fields[2]===2?'请目视确认':(this.outcomes[fields[4]] ?? '结果异常')
        const summary=outcome+(this.textMode()?' · '+count+' 字符':'')
        this.log('target',summary)
        this.observation=fields[2]===2 || this.evidence
        this.stop(summary+'，请核对测试窗')
        return
      }
      if (fields[1]!==1 || this.phase!=='proof' || fields.length!==7) return
      this.phase='verify'
      const id=fields[2]
      const screen=fields[3]
      const x=fields[4]
      const y=fields[5]
      const stamp=fields[6]
      stage='读取显示器'
      const displays=await display.getAllDisplays()
      if (this.epoch!==token) return
      if (displays.length!==1 || displays[0].id!==screen || !Number.isSafeInteger(id) ||
        id<=0 || id===this.win.getWindowProperties().id || !Number.isSafeInteger(x) ||
        !Number.isSafeInteger(y) || x<=32 || y<=0 || x+32>=displays[0].width || y>=displays[0].height) {
        this.stop('屏幕或测试区域不匹配'); return
      }
      stage='锁屏查询'
      const locked=await screenLock.isScreenLocked()
      if (this.epoch!==token) return
      if (locked!==false) { this.stop('锁屏状态异常'); return }
      // Coordinate lookup is app-scoped. The peer checks its own TextArea before replying.
      stage='窗口复查'
      if (id!==this.preparedWindow) { this.stop('窗口身份已变'); return }
      if (screen!==this.preparedDisplay) { this.stop('屏幕已变'); return }
      if (this.win.isFocused()) { this.stop('FRIDAY重新获得焦点'); return }
      const time=now()
      if (!(stamp>=this.due && stamp<=time && time-stamp<=120)) { this.stop('窗口确认已过期'); return }
      if (time-this.due>450 || time>=this.expiry) { this.stop('执行时限已过'); return }
      if (probe.callback()!==2 || probe.query()!==2) { this.stop('执行前授权变化'); return }
      stage='执行输入'
      if (!this.invoke(x,y,id,screen)) return
      this.phase='result'
      this.note='已调用，等待测试窗核对结果'
    } catch (error) {
      if (this.epoch===token) {
        this.log('verification',stage+'异常',(error as BusinessError).code ?? -1)
        this.stop(stage+'异常，已停止')
      }
    }
  }
  private async fire(token: number): Promise<void> {
    try {
      let ds = await display.getAllDisplays()
      if (token !== this.epoch) return
      if (ds.length !== 1 || !this.hover) { this.stop('非单屏或未悬停'); return }
      let d = ds[0]
      this.log('display',d.width+'x'+d.height+'@'+d.densityPixels)
      let rect = this.getUIContext().getComponentUtils().getRectangleById('pad')
      let x = Math.round(rect.screenOffset.x + rect.size.width/2)
      let y = Math.round(rect.screenOffset.y + rect.size.height/2)
      if (x<=32 || y<=0 || x+32>=d.width || y>=d.height) { this.stop('坐标越界'); return }
      let locked = await screenLock.isScreenLocked()
      if (token !== this.epoch) return
      if (locked !== false) { this.stop('锁屏状态异常'); return }
      let targets = await window.getWindowsByCoordinate(d.id,1,x,y)
      if (token !== this.epoch) return
      let current = this.getUIContext().getComponentUtils().getRectangleById('pad')
      let w = this.win.getWindowProperties()
      if (targets.length!==1 || targets[0].getWindowProperties().id!==w.id ||
        !this.win.isFocused() || !this.win.isWindowShowing() || !this.hover ||
        x!==Math.round(current.screenOffset.x+current.size.width/2) ||
        y!==Math.round(current.screenOffset.y+current.size.height/2) ||
        now()>this.due+250 || now()>=this.expiry || probe.query()!==2) {
        this.stop('目标、时限或授权检查未通过'); return
      }
      if (!this.invoke(x,y,w.id,d.id)) return
      this.phase='observe'
      this.note='等待按钮响应'
      setTimeout(()=>{if (token===this.epoch) this.stop('未收到按钮点击')},1000)
    } catch { if(token===this.epoch) this.stop('无法确认测试区或锁屏状态') }
  }
  private clicked(): void {
    if(this.phase!=='observe' || this.companion) return
    this.hits++
    this.evidence=true
    this.observation=true
    this.log('event','本地点击')
    this.stop('按钮收到点击，请核对计数')
  }
  private record(pass:boolean): void {
    if(this.phase!=='idle' || this.result.length>0 || (pass && !this.observation)) return
    if(!this.companion && pass && this.evidence) this.confirmed=true
    const state=pass?(this.evidence?'匹配且目视通过':'仅目视通过'):'与预期不符'
    this.log('observe',(this.companion?'练习纸':'本窗口')+' · '+this.names[this.mode]+' · '+state,pass?1:0)
    this.rounds++
    if(pass) this.passed++
    this.result=state
    this.observation=false
    this.evidence=false
    this.note=(!this.companion && this.confirmed)?'现在可连接练习纸测试跨应用动作':'可再测一轮，或切换项目'
  }
  private connect(): void {
    if (!this.peer || this.probing || this.phase!=='idle' || !this.confirmed) return
    if (this.companion) {
      this.connected=false
      this.choose(false,0)
      return
    }
    const id=Math.floor(now()*1000)+1
    this.ping=id
    this.probing=true
    this.note='等待本机练习纸响应'
    try {
      events.publish('com.creekcai.freefallpaper.TRIAL',
        {bundleName:'com.creekcai.freefallpaper',data:id+'|4|1'},()=>{})
    } catch { this.probing=false }
    setTimeout(()=>{
      if (id!==this.ping || !this.alive) return
      this.probing=false
      this.ping=-1
      this.note='未连接。请先打开 Freefall 练习纸，再点连接。'
      this.log('partner','未收到练习纸响应',-1)
    },2200)
  }
  private choose(external:boolean,mode:number): void {
    if (this.phase!=='idle' || this.needsRevoke) return
    if (!external) this.connected=false
    if (external!==this.companion) this.log('partner',external?'允许本次连接练习纸':'结束练习纸连接')
    this.companion=external
    this.mode=mode
    this.result=''
    this.evidence=false
    this.observation=false
    this.rounds=0
    this.passed=0
    this.note='请请求授权'
  }
  build() {
    Column({space:14}) {
      Text('输入与授权').fontSize(22).fontWeight(FontWeight.Bold)
      Row({space:10}) {
        Button('本窗口单击').backgroundColor(this.companion?'#60736E':'#205D53')
          .enabled(this.phase==='idle').onClick(()=>this.choose(false,0))
        Button(this.companion?'断开练习纸':'连接练习纸').enabled(this.confirmed && !this.probing && this.phase==='idle')
          .backgroundColor('#205D53').onClick(()=>this.connect())
      }
      if (this.companion) {
        Select([{value:'单击'},{value:'滚动'},{value:'英文粘贴'},{value:'中文粘贴'},{value:'多行粘贴'},{value:'移动鼠标'},{value:'双击'},{value:'右击'},{value:'拖动'},{value:'右方向键'},{value:'全选'},{value:'向右选字'},{value:'行尾'},{value:'输入 a'}])
          .selected(this.mode).value(this.names[this.mode]).enabled(this.phase==='idle')
          .onSelect((i:number)=>this.choose(true,i))
        Text('打开独立的「Freefall 练习纸」，两窗并排。允许授权后开始，在 8 秒内到练习纸点准备，鼠标悬停白色文本区。'+this.hints[this.mode])
          .lineHeight(24)
        if (this.textMode()) {
          Text('此轮会在练习纸征得同意后覆盖剪贴板。').fontColor('#935116')
        }
        if (this.mode===1) {
          Button(this.delta===120?'方向 +120 · 点此反向':'方向 −120 · 点此反向')
            .enabled(this.phase==='idle').onClick(()=>{this.delta=-this.delta})
        }
      } else {
        Text('选择允许，再点「开始一次」。3 秒内将鼠标移到绿色区域，松手观察计数。通过后可连接同一台电脑上的练习纸。').lineHeight(24)
      }
      Row({space:10}) {
        Button('请求授权').backgroundColor('#205D53').enabled(!this.probing && this.phase==='idle' && !this.needsRevoke)
          .onClick(()=>this.request())
        Button('开始一次').enabled(this.phase==='ready').backgroundColor('#205D53').onClick(()=>this.start())
        Button('停止并撤销').backgroundColor('#A83E32').onClick(()=>this.stop('手动停止'))
      }
      Text(this.note+(this.remaining>0?' · '+this.remaining+' 秒':'')).fontWeight(FontWeight.Medium)
        .fontColor('#205D53').height(46)
      if (!this.companion) {
        Button('点击测试区     '+this.hits).id('pad').width('100%').height(108).borderRadius(16)
          .backgroundColor('#123F39').onHover((over:boolean)=>{this.hover=over}).onClick(()=>this.clicked())
      }
      if (this.phase==='idle') {
        Row({space:10}) {
          Button('符合预期').enabled(this.observation).backgroundColor('#205D53').onClick(()=>this.record(true))
          Button('记录异常').enabled(this.result.length===0).backgroundColor('#EDF3EF').fontColor('#205D53').onClick(()=>this.record(false))
          Text(this.result+'  '+this.passed+' / '+this.rounds)
        }
      }
      Text('取消试验可在倒计时点停止。拒绝试验请在授权弹窗点拒绝，确认开始按钮保持灰色。')
        .fontSize(14).lineHeight(21).fontColor('#526862')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
