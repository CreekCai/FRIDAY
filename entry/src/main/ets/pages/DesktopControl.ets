import { window, display } from '@kit.ArkUI'
import screenLock from '@ohos.screenLock'
import clock from '@ohos.systemDateTime'
import { pasteboard, BusinessError } from '@kit.BasicServicesKit'
import probe from 'libprobe.so'

function now():number { return clock.getUptime(clock.TimeType.STARTUP,true)/1000000 }
interface Operation {
  seq:number
  kind:string
  x:number
  y:number
  x2:number
  y2:number
  delta:number
  count:number
  key:string
  text:string
}

export class ScreenMap {
  id:number
  width:number
  height:number
  rotation:number
  constructor(d:display.Display) {
    this.id=d.id
    this.width=d.width
    this.height=d.height
    this.rotation=d.rotation
  }
  same(d:display.Display):boolean {
    return d.id===this.id && d.width===this.width && d.height===this.height &&
      d.alive!==false && d.rotation===this.rotation
  }
  issue(ds:display.Display[]):string {
    const main=display.getDefaultDisplaySync()
    if(main.id!==this.id || main.alive===false)return '主屏已变化，请重新授权'
    if(main.width!==this.width || main.height!==this.height)return '主屏像素尺寸已变化'
    if(main.rotation!==this.rotation)return '屏幕方向已变化'
    let found=false
    for(const d of ds){
      if(d.id===this.id){
        if(!this.same(d))return '主屏信息不一致'
        found=true
      }else if(d.alive!==false && d.sourceMode!==0 && d.sourceMode!==2){
        return '检测到其他独立屏幕，请使用单屏'
      }
    }
    return found?'':'未找到已授权的主屏'
  }
  // Mode 4 uses SCALE_TO_FILL. Coordinates are pixels on both sides, never vp.
  coord(n:number,horizontal:boolean):number {
    const size=horizontal?1280:720
    if (!Number.isFinite(n) || n<0 || n>=size) return -1
    return Math.floor((Math.floor(n)+0.5)*(horizontal?this.width:this.height)/size)
  }
  verified(v:number[]):boolean {
    return v[0]===1 && v[1]===0 && v[2]===0 && v[13]===1 && v[14]===this.id
  }
}

export class DesktopControl {
  private win:window.Window
  private screen:ScreenMap
  private clipboard:boolean=false
  private alternatePaste:boolean=false
  private pasteUntil:number=0
  setAlternatePaste(enabled:boolean):void{this.alternatePaste=enabled}
  private share:()=>void
  private run:(code:string)=>Promise<string>
  private log:(step:string,status:string,rc:number)=>void
  private end:(reason:string)=>void
  private id:number
  private state:string='new'
  private voice=false
  private round=0
  private gateStart:number=0
  private lastGate:string=''
  gateReason(code:number):string{
    const reasons:string[]=['通道检查通过','会话已变化','会话尚未确认','数据通道未打开','正在安全检查','上个任务尚未结束',
      '音频轨道未就绪','音频引擎已关闭','音频发送器不可用','当前只能接收声音','音频通道未启用','未确认音频发送方向',
      '远端未开启音频接收','音频引擎暂停中','上次暂停状态不一致','未收到云端任务确认','语音提交未成功']
    return reasons[code]??'无法确认语音状态'
  }
  retryVoice(code:number):void{
    this.pauseVoice()
    this.log('voiceRetry',this.gateReason(code)+' · 已关麦，仍在共享，点开始说话重试',code)
  }
  private generation=0
  private continuing=false
  private pausePending:Promise<boolean>=Promise.resolve(true)
  private overBar:(x:number,y:number)=>boolean=()=>false
  private interruption:()=>void=()=>{}
  voiceTurn():number{return this.round}
  voiceActive():boolean{return this.voice && this.state==='active' && this.round>0}
  holdForRecovery():boolean{
    if(!this.granted || !this.voice || !this.round || (this.state!=='active' && this.state!=='paused'))return false
    // Invalidate pending clipboard writes, delayed text and partial gestures
    // before awaiting screen, lock or channel checks. The web peer has a
    // separate barrier and will require a new spoken turn after recovery.
    this.generation++
    this.state='paused'
    this.blocked=''
    this.avoidX=-1
    this.frameIssue=''
    this.continuing=false
    this.log('voicePause','连接恢复中',0)
    return true
  }
  private passPointer?: (send:(ready:()=>boolean)=>Promise<number>)=>Promise<number>
  configureVoice(contains:(x:number,y:number)=>boolean,onPause:()=>void,
    passPointer?:(send:(ready:()=>boolean)=>Promise<number>)=>Promise<number>):void{
    this.passPointer=passPointer
    this.voice=true
    this.overBar=contains
    this.interruption=onPause
  }
  beginVoice(clipboard:boolean,continuing:boolean):boolean{
    if(!this.voice || (this.state!=='preview' && this.state!=='paused') ||
       !this.screen.verified(probe.captureInfo()) || (continuing && !this.round))return false
    this.generation++
    this.clipboard=clipboard
    this.continuing=continuing
    this.countdown=-1
    this.gateStart=now()
    this.lastGate=''
    this.state='listen'
    this.log('voiceScope','整屏操作 · 浮窗重叠时检查穿透条件',0)
    this.blocked=''
    this.log('voiceSwitch',continuing?'正在请求继续':'正在接入语音，无需倒计时',0)
    return true
  }
  pauseVoice():void{
    if(!this.voice || (this.state!=='active' && this.state!=='listen'))return
    this.generation++
    this.state='paused'
    this.log('voicePause','已在本机打断，清空待执行指令',0)
    if(this.round>0){
      this.pausePending=this.run('sky.pause('+this.id+','+this.round+')').then((value:string):boolean=>value==='yes').catch(():boolean=>false)
      this.pausePending.then((ok:boolean)=>{if(!ok)this.fail('云端暂停未确认，已停止')})
    }
    this.interruption()
  }
  private blocked:string=''
  private barrier:Promise<string>=Promise.resolve('yes')
  private blockedAt:number=0
  private avoidX:number=-1
  private avoidY:number=-1
  private waitFor(why:string):void{
    if(!this.voice || this.state!=='active' || this.blocked===why)return
    this.blocked=why
    this.blockedAt=now()
    this.generation++
    this.log('voiceWait',why,0)
    if(this.round>0)this.barrier=this.run('sky.target('+this.id+','+this.round+',false)').catch(():string=>'no')
  }
  private frameIssue:string=''
  markFrame(reason:string):void{this.frameIssue=reason}
  private lastScreen:string=''
  private screenIssue(ds:display.Display[]):string{
    const why=this.screen.issue(ds)
    const main=display.getDefaultDisplaySync()
    const detail=(why || '主屏匹配')+' · '+main.width+'×'+main.height+' 缩放'+main.densityPixels.toFixed(3)+
      ' 方向'+main.rotation+' 项数'+ds.length+' 模式'+ds.map((d:display.Display):string=>
      (d.id===this.screen.id?'主':'副')+(d.sourceMode??-1)+(d.alive===false?'关':'开')).join('/')
    if(detail!==this.lastScreen){
      this.lastScreen=detail
      this.log('screenCheck',detail,why?-1:0)
    }
    return why
  }
  private async targetReason():Promise<string>{
    if(this.avoidX>=0){
      if(this.overBar(this.avoidX,this.avoidY))return '请移开语音浮窗'
      this.avoidX=-1
    }
    const info=probe.captureInfo()
    if(!this.screen.verified(info))return '等待系统确认整屏共享'
    if(info[15]<0 || info[15]>1400)return '等待新画面，请移动鼠标'
    const ds=await display.getAllDisplays()
    const issue=this.screenIssue(ds)
    if(issue)return issue
    if(this.frameIssue)return this.frameIssue
    if((await screenLock.isScreenLocked())!==false)return '锁屏状态未通过'
    return ''
  }
  private timer:number=-1
  private due:number=0
  private until:number=0
  private heartbeat:number=0
  private lastSeq:number=-1
  private actionGapMs:number=0
  private lastActionAt:number=-1
  private countdown:number=-1
  private granted:boolean=false
  private owns:boolean=false
  private stopKey:boolean=false
  private goal:string=''
  private failure:string=''
  private labels:Record<string,string>={
    'move':'移动','click':'单击','double':'双击','right':'右击','drag':'拖动',
    'scroll':'纵向滚动','hscroll':'横向滚动','key':'键盘操作','text':'文字输入'
  }

  constructor(win:window.Window,screen:ScreenMap,id:number,share:()=>void,
    run:(code:string)=>Promise<string>,log:(step:string,status:string,rc:number)=>void,
    end:(reason:string)=>void) {
    this.win=win
    this.screen=screen
    this.id=id
    this.share=share
    this.run=run
    this.log=log
    this.end=end
  }
  public setPace(gapMs:number):void{
    if(gapMs===0 || gapMs===350 || gapMs===700)this.actionGapMs=gapMs
  }
  private focus=(event:window.WindowEventType):void=>{
    if(!this.voice && this.state==='active' && event===window.WindowEventType.WINDOW_ACTIVE)this.fail('已切回FRIDAY，停止操作')
  }
  private stopped():boolean {return this.state==='off'}
  stop():void {
    if(this.stopped())return
    this.state='off'
    this.generation++
    this.goal=''
    clearInterval(this.timer)
    try {this.win.off('windowEvent',this.focus)} catch {}
    if(this.owns) {
      this.owns=false
      const rc=probe.parkInput()
      this.log('desktopStop',rc===0?'本轮输入已关闭':'输入关闭未确认，请检查系统授权',rc)
    }
  }
  private fail(reason:string):void {
    if(this.stopped())return
    this.stop()
    this.end(reason)
  }
  arm(goal:string,clipboard:boolean):void{
    if(this.state!=='preview' || !goal.trim() || !this.screen.verified(probe.captureInfo()))return
    this.clipboard=clipboard
    this.goal=goal.trim()
    this.state='switch'
    this.due=now()+7000
    this.log('desktopStart',clipboard?'用户同意本轮使用本机剪贴板':'本轮不使用剪贴板',0)
  }
  async start():Promise<void>{
    if(this.state!=='new')return
    this.state='checking'
    try{
      const ds=await display.getAllDisplays()
      if(this.stopped())return
      if(this.screenIssue(ds)){
        this.fail('未核实整屏共享，请重新连接');return
      }
      this.win.on('windowEvent',this.focus)
      const rc=probe.requestDesktop(this.screen.id,this.screen.width,this.screen.height)
      if(rc!==0){
        this.log('desktopRequest','桌面授权申请失败',rc)
        this.fail(rc===3900008?'其他应用已占用输入授权':'系统无法受理输入授权（'+rc+'）')
        return
      }
      this.owns=true
      this.state='auth'
      this.heartbeat=now()
      this.until=now()+600000
      this.due=now()+60000
      this.log('desktopRequest','已复用桌面控制授权',0)
      this.timer=setInterval(()=>{try{this.watch()}catch{this.fail('桌面状态检查异常')}},100)
    } catch(error){
      this.log('desktopError','启动检查失败',(error as BusinessError).code ?? -1)
      this.fail('无法开始桌面操作')
    }
  }
  private watch():void{
    if(this.stopped())return
    const t=now()
    if(t>=this.until || t-this.heartbeat>9000){this.fail('会话过期或画面处理暂停');return}
    if(this.state!=='auth' && this.state!=='preview'){
      const info=probe.captureInfo()
      if(!this.screen.verified(info)){
        const rc=info[2]||info[1]||-1
        this.log('screenStop','整屏共享已中止',rc)
        this.fail(rc===-119?'遇到系统隐私保护，已中止共享':'整屏共享结束或切换（'+rc+'）');return
      }
    }
    const hot=probe.desktopStopCode()
    if(hot===1){this.fail('快捷键已停止操作');return}
    const cb=probe.callback()
    if(this.state==='auth'){
      if(t>=this.due){this.fail('等待授权超时');return}
      if(cb===1 || cb===-1)return
      const grant=cb===2?probe.query():cb
      this.log('desktopGrant',grant===2?'用户允许桌面输入':'用户拒绝或未授权',grant)
      if(grant!==2){this.fail('未获得授权，未执行输入');return}
      this.granted=true
      this.stopKey=hot===0
      this.log('desktopKey',this.stopKey?'左 Ctrl + 左 Shift + Q 可急停':'快捷键不可用，请点停止',hot)
      this.state='preview'
      this.share()
      return
    }
    if(this.granted){
      const code=probe.query()
      if(cb!==2 || code!==2){
        this.log('voiceGuard',cb!==2?'系统授权回调变化':'输入授权查询未通过',cb!==2?cb:code)
        this.fail('输入授权已变化，已停止');return
      }
    }
    if(!this.voice && !this.screen.same(display.getDefaultDisplaySync())){this.fail('屏幕配置已变化');return}
    if(this.state==='switch'){
      const left=Math.ceil((this.due-t)/1000)
      if(left!==this.countdown && left>0){
        this.countdown=left
        this.log('desktopSwitch','请切到目标应用 · '+left+' 秒后开始'+(this.stopKey?'':' · 快捷键不可用，切回中止'),0)
      }
    }
    if(!this.voice && this.state==='active' && this.win.isFocused())this.fail('已切回FRIDAY，停止操作')
  }
  private safe():boolean{
    if(this.blocked || this.state!=='active' || now()>=this.until || (!this.voice && this.win.isFocused()) || probe.desktopStopCode()===1 ||
        probe.callback()!==2 || probe.query()!==2 || !this.screen.same(display.getDefaultDisplaySync()))return false
    const v=probe.captureInfo()
    return this.screen.verified(v) && v[15]>=0 && v[15]<1500
  }
  private async check():Promise<boolean>{
    const ds=await display.getAllDisplays()
    if(this.stopped() || this.screenIssue(ds)!=="")return false
    return (await screenLock.isScreenLocked())===false && this.safe()
  }
  private async typeText(text:string):Promise<number>{
    if(typeof text!=='string' || !text.length || text.length>2048 || /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(text))return -1003
    if(this.clipboard){
      const stamp=this.generation
      const seq=this.lastSeq
      try {
        const board=pasteboard.getSystemPasteboard()
        const data=pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,text)
        const props=data.getProperty()
        props.shareOption=pasteboard.ShareOption.LOCALDEVICE
        data.setProperty(props)
        const before=board.getChangeCount()
        if(!this.safe())return -1006
        board.setDataSync(data)
        const after=board.getChangeCount()
        if(before<0 || after!==before+1)return -1011
        // Give the OS a chance to publish the clipboard before the chord.
        await new Promise<void>((resolve)=>{setTimeout(()=>resolve(),60)})
        if(stamp!==this.generation || seq!==this.lastSeq || !(await this.check()) ||
           stamp!==this.generation || await this.run('sky.valid('+this.id+','+seq+')')!=='yes' ||
           stamp!==this.generation || seq!==this.lastSeq || !this.safe())return -1006
        if(board.getChangeCount()!==after)return -1011
        // Injection only acknowledges delivery to the OS. Never follow with
        // another paste automatically. Allow the receiver time to consume it.
        const rc=probe.desktop(this.alternatePaste?'pasteAlt':'paste',0,0,0,0,0,'')
        if(rc===0)this.pasteUntil=now()+300
        return rc
      }catch(error){
        this.log('desktopClip','系统未允许写入本机剪贴板',(error as BusinessError).code ?? -1)
        return -1011
      }
    }
    if(!/^[ -~]+$/.test(text))return -1012
    const stamp=this.generation
    for(let i=0;i<text.length;i++){
      if(i%12===0 && i>0){
        await new Promise<void>((resolve)=>{setTimeout(()=>resolve(),12)})
        if(!(await this.check()) || await this.run('sky.valid('+this.id+','+this.lastSeq+')')!=='yes')return -1006
      }
      if(stamp!==this.generation || !this.safe())return -1006
      const rc=probe.desktop('char',0,0,0,0,0,text.charAt(i))
      if(rc!==0)return rc
    }
    return 0
  }
  private async dispatch(op:Operation):Promise<number>{
    if(!this.safe())return -1006
    if(op.kind==='text')return this.typeText(op.text)
    if(op.kind==='key'){
      if(typeof op.key!=='string' || op.key.length>40)return -1003
      return probe.desktop('key',0,0,0,0,0,op.key)
    }
    if(!['move','click','right','drag','scroll','hscroll'].includes(op.kind))return -1003
    const x=this.screen.coord(op.x,true), y=this.screen.coord(op.y,false)
    const x2=op.kind==='drag'?this.screen.coord(op.x2,true):0
    const y2=op.kind==='drag'?this.screen.coord(op.y2,false):0
    if(x<0 || y<0 || x2<0 || y2<0)return -1013
    const kind=op.kind==='click' && op.count===2?'double':op.kind
    let delta=0
    if(kind==='scroll' || kind==='hscroll'){
      if(!Number.isFinite(op.delta) || op.delta===0)return -1003
      delta=Math.sign(op.delta)*Math.min(1200,Math.max(1,Math.round(Math.abs(op.delta))))
    }
    if(this.voice){
      // Match all eight integer coordinates emitted by desktopPointer in probe.cpp.
      const steps=op.kind==='drag'?8:0
      for(let i=0;i<=steps;i++){
        const dx=x+Math.trunc((x2-x)*i/8)
        const dy=y+Math.trunc((y2-y)*i/8)
        if(!this.overBar(dx,dy))continue
        const stamp=this.generation
        const pass=this.passPointer
        let rc=-1014
        if(pass && this.stopKey && probe.desktopStopCode()===0){
          rc=await pass(async(ready:()=>boolean):Promise<number>=>{
            if(stamp!==this.generation || !await this.check() || stamp!==this.generation ||
              await this.run('sky.valid('+this.id+','+op.seq+')')!=='yes')return -1006
            if(stamp!==this.generation || !this.safe() || this.lastSeq!==op.seq)return -1006
            if(probe.desktopStopCode()!==0 || !ready())return -1014
            return probe.desktop(kind,x,y,x2,y2,delta,'')
          })
        }
        if(rc===-1014 && stamp===this.generation){this.avoidX=dx;this.avoidY=dy}
        return rc
      }
    }
    return probe.desktop(kind,x,y,x2,y2,delta,'')
  }
  private reason(rc:number):string {
    if(rc===-1016)return '鼠标操作结果未确认，已停止，请检查目标应用'
    if(rc===-1015)return '浮窗未能恢复点击，已停止操控'
    if(rc===-1014)return '操作位置与语音浮窗重叠，移开浮窗后再试'
    if(rc===-1011)return '剪贴板写入受限或内容已变，未粘贴'
    if(rc===-1012)return '中文或多行输入需先同意使用剪贴板'
    if(rc===-1013)return '动作超出共享范围'
    if(rc===-1006)return '画面、授权或焦点已变化'
    if(rc===-1007)return '检测到修饰键被按住，已停止'
    if(rc===-1005)return '已通过快捷键停止'
    if(rc===-1003)return '暂不支持这项操作'
    return '系统输入失败（'+rc+'）'
  }
  async poll():Promise<void>{
    if(this.stopped())return
    const t=now()
    if(this.heartbeat && t-this.heartbeat>9000){this.fail('后台暂停过久，已取消');return}
    this.heartbeat=t
    const current=this.generation
    if(this.state==='listen'){
      const cleared=await this.pausePending
      if(current!==this.generation)return
      if(!cleared){this.fail('无法确认暂停状态，已停止');return}
      const why=await this.targetReason()
      if(current!==this.generation)return
      if(why==='锁屏状态未通过'){this.fail(why);return}
      const check=await this.run('sky.gate('+this.id+','+(this.round+1)+')')
      if(current!==this.generation)return
      const parts=check.split('|')
      const code=Number(parts[0])
      if(parts.length!==3 || !Number.isInteger(code) || code<0 || code>14){
        this.fail('语音状态读取失败，已停止');return
      }
      if(check!==this.lastGate){
        this.lastGate=check
        const dirs:string[]=['未报告','双向','可发送','仅接收','停用']
        const frames:string[]=['待首帧','最新','已过期']
        this.log('voiceGate',this.gateReason(code)+' · '+(dirs[Number(parts[1])+1]??'未知')+
          ' · 画面'+(frames[Number(parts[2])]??'未知')+' · '+Math.round(now()-this.gateStart)+' ms',code)
      }
      if(code===1 || code===5 || code===14){this.fail(this.gateReason(code)+'，请重新连接');return}
      if(code!==0){
        if(now()-this.gateStart>=12000)this.retryVoice(code)
        return
      }
      const hold=why || (parts[2]!=='1'?'等待共享画面更新':'')
      const prompt='DESKTOP TASK. Listen to live user speech now. Start from the current desktop. Open requested apps yourself from the dock, launcher or visible icons. Click the intended field before typing. Avoid the voice bar. '+(this.clipboard?'Chinese text enabled.':'Printable ASCII only.')
      const turn=++this.round
      const approved=await this.run(turn===1?'sky.desktop('+this.id+','+JSON.stringify(prompt)+',true,'+(hold?'true':'false')+')':
        'sky.resume('+this.id+','+turn+','+(this.continuing?'true':'false')+','+(hold?'true':'false')+')')
      if(current!==this.generation)return
      if(approved!=='yes' && approved!=='held'){
        this.round--
        this.retryVoice(16)
        return
      }
      this.state='active'
      this.log('voiceSubmit',this.continuing?'已请求继续上次任务':'等待云端语音确认',0)
      if(hold || approved==='held')this.waitFor(hold || '等待共享画面更新')
      return
    }
    if(this.state==='switch' && t>=this.due){
      if(this.win.isFocused() || t>this.due+1800){this.fail('未及时切换到目标应用');return}
      this.state='active'
      const ready=await this.check()
      if(this.generation!==current)return
      if(!ready){this.fail('启动时屏幕或输入状态无效');return}
      const prompt='DESKTOP TASK. '+(this.clipboard?'Text including Chinese is enabled. ':'Send printable ASCII text only. ')+this.goal
      const ok=await this.run('sky.desktop('+this.id+','+JSON.stringify(prompt)+')')
      this.goal=''
      if(this.stopped())return
      if(ok!=='yes'){this.fail('实时通道或最新画面尚未就绪');return}
      this.log('desktopTask','已发送桌面任务，等待云端指令',0)
      return
    }
    if(this.state!=='active')return
    if(this.voice){
      const why=await this.targetReason()
      if(current!==this.generation)return
      if(why==='锁屏状态未通过'){this.fail(why);return}
      if(why){this.waitFor(why);this.blockedAt=now();return}
      if(this.blocked){
        const info=probe.captureInfo()
        if(now()-this.blockedAt<300 || now()-info[15]<=this.blockedAt)return
        const paused=await this.barrier
        if(current!==this.generation)return
        if(paused!=='yes'){this.fail('暂停执行未确认');return}
        const resumed=await this.run('sky.target('+this.id+','+this.round+',true)')
        if(current!==this.generation || resumed==='wait')return
        if(resumed!=='yes'){this.fail('云端执行状态未确认');return}
        this.blocked=''
        this.log('voiceReady','桌面已就绪，可执行操作',0)
        return
      }
    }
    // Leave the next action in the channel so it can still expire or be cancelled.
    if(now()<this.pasteUntil)return
    if(this.actionGapMs>0 && this.lastActionAt>=0 && now()-this.lastActionAt<this.actionGapMs)return
    const raw=await this.run('sky.next('+this.id+')')
    if(!raw || this.stopped() || current!==this.generation)return
    if(raw==='stop'){this.fail('云端已停止或指令已过期');return}
    const op=JSON.parse(raw) as Operation
    if(!Number.isSafeInteger(op.seq) || op.seq<=this.lastSeq){this.fail('指令序号异常');return}
    this.lastSeq=op.seq
    if(op.kind==='confirm'){
      this.run('sky.finish('+this.id+','+op.seq+',false)').catch(()=>{})
      this.fail('云端需要人工确认，已停止。请自行核对目标应用。');return
    }
    if(!await this.check() || current!==this.generation || await this.run('sky.valid('+this.id+','+op.seq+')')!=='yes' || !this.safe()){
      if(current===this.generation){
        if(this.voice)this.waitFor('指令或画面已过期，等待重新确认')
        else this.fail('指令、画面或授权已失效')
      }
      return
    }
    if(current!==this.generation)return
    const rc=await this.dispatch(op)
    if(this.stopped() || current!==this.generation)return
    if(rc===0)this.lastActionAt=now()
    const label=op.kind==='click' && op.count===2?'双击':this.labels[op.kind] ?? '其他操作'
    if(op.kind==='text' && this.clipboard)this.log('pasteStatus',rc===0?'已请求粘贴':'粘贴未完成',rc)
    this.log('desktopAction',label+(rc===0?' · 已调用':' · 失败'),rc)
    this.failure=rc===0?'':this.reason(rc)
    if(this.voice && (rc===-1006 || rc===-1014 || rc===-1007)){
      this.waitFor(rc===-1014?'请移开语音浮窗':rc===-1007?'请松开修饰键':'等待新的共享画面')
      return
    }
    const ack=await this.run('sky.finish('+this.id+','+op.seq+','+(rc===0?'true':'false')+')')
    if(this.stopped() || current!==this.generation)return
    if(rc!==0){this.fail(this.failure);return}
    if(ack!=='yes'){this.fail('动作结果未能回传');return}
  }
}
