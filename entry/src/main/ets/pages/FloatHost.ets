import probe from 'libprobe.so'
import { window, display } from '@kit.ArkUI'
import { BusinessError } from '@kit.BasicServicesKit'
import { common, contextConstant } from '@kit.AbilityKit'

// Bar and controller are non-exported peers in one Stage process. Only display
// values and the button callbacks cross this boundary. No audio or task data.
export class BarState {
  speaker:string=''
  feedback:string = ''
  status:string = '等待连接'
  mic:boolean = false
  paused:boolean = false
  active:boolean = false
  level:number = 0
  ready:boolean = false
  starting:boolean = true
}

export class NoticeState {
  text:string=''
  menu:boolean=false
  paused:boolean=false
}

export class FloatHost {
  static current?:FloatHost
  static preparing?:FloatHost
  private parked?:common.UIAbilityContext
  private parkedStage?:window.WindowStage
  private pendingWarm?:Promise<void>
  private finishWarm?:()=>void
  private closing?:Promise<void>
  private disposed:boolean=false
  private warmToken:string=''

  // A hidden, empty tray window can be shown by the hotkey even if the OS
  // disallows launching an ability from a background application.
  prepare(ctx:common.UIAbilityContext):void{
    if(this.disposed || this.parked || this.pendingWarm || this.child || FloatHost.current || FloatHost.preparing)return
    const r=this.center(this.bounds())
    this.warmToken='tray-'+(++FloatHost.next)
    FloatHost.preparing=this
    this.pendingWarm=new Promise<void>((resolve)=>{
      const end=():void=>{
        if(this.finishWarm!==end)return
        clearTimeout(timer)
        if(FloatHost.preparing===this)FloatHost.preparing=undefined
        this.finishWarm=undefined
        resolve()
      }
      const timer=setTimeout(end,4000)
      this.finishWarm=end
      try{
        ctx.startAbility({bundleName:ctx.abilityInfo.bundleName,abilityName:'VoiceBarAbility',
          parameters:{barToken:this.warmToken}},
          {processMode:contextConstant.ProcessMode.ATTACH_TO_STATUS_BAR_ITEM,
            startupVisibility:contextConstant.StartupVisibility.STARTUP_HIDE,hideStartWindow:true,
            windowLeft:r.left,windowTop:r.top,windowWidth:r.width,windowHeight:r.height,withAnimation:false})
          .catch(()=>end())
      }catch{end()}
    }).finally(()=>{this.pendingWarm=undefined})
  }
  dispose():void{
    this.disposed=true
    this.finishWarm?.()
    const ctx=this.parked
    this.parked=undefined
    this.parkedStage=undefined
    if(ctx && ctx!==this.child)ctx.terminateSelf().catch(()=>{})
  }
  private parent?:common.UIAbilityContext
  private child?:common.UIAbilityContext
  private panel?:window.Window
  // Only the small main window can be pinned. The borderless child carries
  // the controls and is always above it, even when another app has focus.
  private anchor?:window.Window
  private stripStage?:window.WindowStage
  private popup?:window.Window
  private nextPopup:number=0
  private inBar:boolean=false
  private expanded:boolean=false
  private notice:NoticeState=new NoticeState()
  private showNotice?:(state:NoticeState)=>void
  private handleNotice?:(action:string)=>void
  private layoutQueue:Promise<void>=Promise.resolve()
  private notify?:(action:string)=>void
  private listener?:(state:BarState)=>void
  private state:BarState = new BarState()
  private settle?: (pinned:boolean)=>void
  private token:string = ''
  private serial:number = 0
  private folded:boolean = false
  private visible:boolean = false
  private static next:number = 0

  private watcher?:display.Display
  private manual=false
  private lastArea?:display.Rect
  private note:(step:string,status:string,rc:number)=>void = ()=>{}
  private changed=(area:display.Rect):void=>{
    const w=this.panel
    if(!w || !this.watcher)return
    this.lastArea=area
    this.reposition(w)
  }
  private failed(step:string,error:BusinessError):void {
    this.note('barWindow',step,error.code??-1)
  }
  // A 254 × 52 vp control is the entire idle window. Keep its centre at the
  // previous height above the dock. The message above it has its own surface.
  private bounds(real?:window.Rect):window.Rect {
    const d=display.getDefaultDisplaySync()
    const density=d.densityPixels
    const a=this.lastArea
    const usable=!!a && a.width>0 && a.height>0 && a.left>=0 && a.top>=0 &&
      a.left+a.width<=d.width+1 && a.top+a.height<=d.height+1
    const margin=Math.round(14*density)
    const left=usable && a?a.left:0
    const right=usable && a?a.left+a.width:d.width
    const top=(usable && a?a.top:0)+margin+Math.round((this.expanded?0:60)*density)
    const bottom=Math.min((usable && a?a.top+a.height:d.height)-margin-Math.round(38*density),d.height-Math.round(150*density))
    const width=real && real.width>0?real.width:Math.min(d.width,Math.round(254*density))
    const height=real && real.height>0?real.height:Math.min(d.height,Math.round(52*density))
    const x=this.manual && real?real.left:Math.round((d.width-width)/2)
    const y=this.manual && real?real.top:bottom-height
    return {width:width,height:height,
      left:Math.max(left,Math.min(x,right-width)),
      top:Math.max(top,Math.min(y,bottom-height))}
  }
  // Anchor to the lower row even if the system only allows one window.
  // The opaque part of the main window must fit fully inside the mic capsule.
  private center(r:window.Rect,size?:window.Rect):window.Rect{
    const density=display.getDefaultDisplaySync().densityPixels
    const width=size?size.width:Math.round(48*density)
    const height=size?size.height:Math.ceil(40*density)
    return {width:width,height:height,left:Math.round(r.left+(r.width-width)/2),
      top:Math.round(r.top+r.height-26*density-height/2)}
  }
  private messageRect(r:window.Rect,inline:boolean=false):window.Rect{
    const d=display.getDefaultDisplaySync()
    const dp=d.densityPixels
    const a=this.lastArea
    const margin=Math.round(10*dp)
    const left=(a?.left??0)+margin
    const right=Math.min(d.width,(a?.left??0)+(a?.width??d.width))-margin
    const top=(a?.top??0)+margin
    const bottom=Math.min(d.height,(a?.top??0)+(a?.height??d.height))-margin
    const gap=Math.round(8*dp)
    const text=this.notice.menu?'':this.notice.text.replace(/^Skydive · /,'')
    const lines=text.split('\n')
    let longest=0
    for(const line of lines)longest=Math.max(longest,line.length)
    const target=inline?r.width:Math.round(Math.min(440,Math.max(254,88+longest*14))*dp)
    const width=Math.min(target,Math.max(1,right-left))
    const columns=Math.max(1,Math.floor((width/dp-88)/14))
    let rows=0
    for(const line of lines)rows+=Math.max(1,Math.ceil(line.length/columns))
    const wanted=Math.round(Math.max(52,24+rows*19)*dp)
    const above=r.top-gap-top
    const below=bottom-r.top-r.height-gap
    const limit=Math.min(Math.round((bottom-top)*0.45),Math.round(420*dp))
    const up=inline || above>=Math.min(wanted,limit) || above>=below
    const space=inline?r.top+r.height-Math.round(60*dp)-top:up?above:below
    const height=Math.min(wanted,Math.max(Math.round(52*dp),Math.min(space,limit)))
    const x=Math.round(r.left+(r.width-width)/2)
    return {width:width,height:height,left:Math.max(left,Math.min(x,right-width)),
      top:Math.max(top,Math.min(up?r.top-height-gap:r.top+r.height+gap,bottom-height))}
  }
  private async align(w:window.Window):Promise<void>{
    if(this.panel!==w)return
    const r=w.getWindowProperties().windowRect
    const a=this.anchor
    if(a){
      const actual=a.getWindowProperties().windowRect
      const target=this.center(r,actual)
      if(actual.left!==target.left || actual.top!==target.top)await a.moveWindowTo(target.left,target.top)
    }
    const popup=this.popup
    if(this.panel!==w || !popup)return
    const dest=this.messageRect(w.getWindowProperties().windowRect)
    const at=popup.getWindowProperties().windowRect
    if(at.width!==dest.width || at.height!==dest.height){
      await popup.resize(dest.width,dest.height)
      if(this.popup!==popup)return
    }
    if(at.left!==dest.left || at.top!==dest.top)await popup.moveWindowTo(dest.left,dest.top)
  }
  private async area():Promise<void>{
    this.lastArea=undefined
    try{this.lastArea=await display.getDefaultDisplaySync().getAvailableArea()}
    catch(error){this.failed('读取可用区域失败，已预留底部空间',error as BusinessError)}
  }
  async recenter():Promise<void>{
    this.manual=false
    const w=this.panel
    if(!w)return
    await this.area()
    await this.reposition(w)
  }
  private async reposition(w:window.Window):Promise<void>{
    if(this.panel!==w)return
    try{
      const actual=w.getWindowProperties().windowRect
      const goal=this.bounds(actual)
      if(actual.left!==goal.left || actual.top!==goal.top)await w.moveWindowTo(goal.left,goal.top)
      await this.align(w)
      if(this.manual || this.panel!==w)return
      // Some systems apply an offset to the child after the anchor moves.
      const global=w.getGlobalRect()
      const local=w.getWindowProperties().windowRect
      const correction=this.bounds(global).left-global.left
      if(Math.abs(correction)>1 && global.width>0){
        await w.moveWindowTo(local.left+correction,local.top)
        if(this.popup)await this.align(w)
      }
    }catch(error){this.failed('位置校正失败',error as BusinessError)}
  }
  private enabled(id:number):boolean {
    return this.serial===id && FloatHost.current===this
  }
  listen(listener:(state:BarState)=>void,handle?:(action:string)=>void):void {
    this.handleNotice=handle
    this.listener=listener
    listener(this.state)
  }
  unlisten(listener:(state:BarState)=>void):void {
    if(this.listener===listener){
      this.listener=undefined
      this.handleNotice=undefined
    }
  }
  update(status:string,mic:boolean,paused:boolean,active:boolean,level:number,ready:boolean,feedback:string='',starting:boolean=false,speaker:string=''):void {
    const s=new BarState()
    s.speaker=speaker
    s.status=status
    s.feedback=feedback
    s.mic=mic
    s.paused=paused
    s.active=active
    s.level=Number.isFinite(level)?Math.min(1,Math.max(0,level)):0
    s.ready=ready
    s.starting=starting
    this.state=s
    try{this.listener?.(s)}catch{}
  }
  click(name:string):void {
    if(!this.visible || FloatHost.current!==this)return
    if(name==='closed'){
      this.closed()
      return
    }
    this.send(name)
  }
  private send(name:string):void {
    const sink=this.notify
    if(!sink)return
    let invoked=false
    try {
      const ctx=this.parent?.windowStage.getMainWindowSync().getUIContext()
      if(ctx){
        ctx.runScopedTask(()=>{invoked=true;sink(name)})
        return
      }
    }catch{}
    if(!invoked)sink(name)
  }
  move():void {
    // Invoked synchronously within onTouch Down on the handle.
    this.manual=true
    try {this.panel?.startMoving().catch(()=>{})}catch{}
  }
  focused():boolean {
    if(!this.panel)return false
    try{return this.panel.isFocused() || (this.anchor?.isFocused()??false)}catch{return true}
  }
  contains(x:number,y:number):boolean {
    if(!this.panel)return false
    try{
      const extra=this.popup?.getGlobalRect()
      if(extra && (extra.width<=0 || extra.height<=0 ||
        (x>=extra.left-4 && x<extra.left+extra.width+4 && y>=extra.top-4 && y<extra.top+extra.height+4)))return true
      const a=this.anchor?.getGlobalRect()
      if(a && x>=a.left-4 && x<a.left+a.width+4 && y>=a.top-4 && y<a.top+a.height+4)return true
      const r=this.panel.getGlobalRect()
      if(r.width<=0 || r.height<=0)return true
      return x>=r.left-4 && x<r.left+r.width+4 && y>=r.top-4 && y<r.top+r.height+4
    }catch{return true}
  }
  listenNotice(sink:(state:NoticeState)=>void):void{
    this.showNotice=sink
    sink(this.notice)
  }
  unlistenNotice(sink:(state:NoticeState)=>void):void{
    if(this.showNotice===sink)this.showNotice=undefined
  }
  pick(action:string):void{
    if(this.visible && FloatHost.current===this)this.handleNotice?.(action)
  }
  present(text:string,menu:boolean,paused:boolean):void{
    if(FloatHost.current!==this || !this.panel)return
    if(text===this.notice.text && menu===this.notice.menu && paused===this.notice.paused)return
    const next=new NoticeState()
    next.text=text
    next.menu=menu
    next.paused=paused
    this.notice=next
    const w=this.panel
    this.layoutQueue=this.layoutQueue.then(async()=>{
      if(this.panel!==w || this.notice!==next)return
      await this.layoutNotice(w)
    }).catch((e:BusinessError)=>{if(this.panel===w)this.failed('调整提示失败',e)})
  }
  // Only when subwindows are unavailable, temporarily grow upward. Shrink
  // from the same bottom edge when the message or menu is dismissed.
  private async inlineNotice(w:window.Window,show:boolean):Promise<void>{
    if(this.panel!==w)return
    const dp=display.getDefaultDisplaySync().densityPixels
    const r=w.getWindowProperties().windowRect
    const height=show?Math.round(60*dp)+this.messageRect(r,true).height:Math.round(52*dp)
    if(show===this.expanded && height===r.height)return
    const bottom=r.top+r.height
    await w.resize(r.width,height)
    if(this.panel!==w)return
    this.expanded=show
    this.handleNotice?.(show?'inline':'compact')
    const actual=w.getWindowProperties().windowRect
    await w.moveWindowTo(r.left,bottom-actual.height)
    await this.reposition(w)
    this.note('barNotice',show?'条内提示':'收回提示',0)
  }
  private filtered:boolean=false
  private passing:boolean=false

  // Serialize with creation/removal of the separate reply window. No other
  // pointer operation may borrow this interval, even during cancellation.
  passPointer(send:(ready:()=>boolean)=>Promise<number>):Promise<number>{
    if(!this.visible || this.passing || !this.filtered || this.notice.menu)return Promise.resolve(-1014)
    const id=this.serial
    const start=Date.now()
    const action=this.layoutQueue.then(()=>this.passOnce(id,start,send))
    this.layoutQueue=action.then(()=>{}).catch(()=>{})
    return action
  }
  private async passOnce(id:number,start:number,send:(ready:()=>boolean)=>Promise<number>):Promise<number>{
    const strip=this.panel
    if(!strip || !this.enabled(id) || !this.visible || !this.filtered || this.notice.menu ||
      Date.now()-start>150 || this.passing)return -1014
    const popup=this.popup
    const pin=this.anchor
    const layers:window.Window[]=[]
    if(popup)layers.push(popup)
    layers.push(strip)
    if(pin)layers.push(pin)
    const changed:window.Window[]=[]
    const current=():boolean=>this.enabled(id) && this.visible && this.panel===strip &&
      this.popup===popup && this.anchor===pin && this.filtered && !this.notice.menu
    const ready=():boolean=>{
      if(!current() || Date.now()-start>250)return false
      for(const layer of layers){
        if(layer.getWindowProperties().touchable!==false)return false
      }
      return true
    }
    let rc=-1014
    let restored=true
    this.passing=true
    // A stalled system call must not leave an unclickable pinned window.
    const watchdog=setTimeout(()=>{
      if(this.enabled(id) && this.panel===strip)this.closed()
    },600)
    try{
      for(const layer of layers){
        const rect=layer.getGlobalRect()
        if(!current() || rect.width<=0 || rect.height<=0 || Date.now()-start>200)throw new Error('stale')
        if(layer.getWindowProperties().touchable===false)continue
        changed.push(layer)
        await layer.setWindowTouchable(false)
      }
      if(ready()){
        // Let the window manager apply the hit-test change before injecting.
        await new Promise<void>((resolve)=>{setTimeout(()=>resolve(),16)})
        if(ready()){
          // If dispatch throws we cannot assume no input reached the target.
          // Stop instead of retrying a gesture with an unknown outcome.
          rc=-1016
          rc=await send(ready)
        }
      }
    }catch(error){
      this.failed('浮窗穿透未确认',error as BusinessError)
    }finally{
      for(let i=changed.length-1;i>=0;i--){
        const layer=changed[i]
        try{
          if(layer.getWindowProperties().touchable!==true)await layer.setWindowTouchable(true)
          if(layer.getWindowProperties().touchable!==true)restored=false
        }catch{
          try{await layer.setWindowTouchable(true)
            if(layer.getWindowProperties().touchable!==true)restored=false
          }catch{restored=false}
        }
      }
      clearTimeout(watchdog)
      // Discard, rather than park, an anchor whose hit testing is uncertain.
      if(!restored && this.enabled(id) && this.panel===strip)this.closed()
      this.passing=false
    }
    return restored?rc:-1015
  }
  excludeFromCapture():void {
    this.filtered=false
    if(!this.panel)return
    try{
      const ids:number[]=[this.panel.getWindowProperties().id]
      if(this.anchor)ids.push(this.anchor.getWindowProperties().id)
      if(this.popup)ids.push(this.popup.getWindowProperties().id)
      const rc=probe.excludeFloatWindows(ids)
      this.filtered=rc===0
      this.note('barFilter',rc===0?'系统已受理浮窗排除请求':'共享画面可能包含浮窗',rc)
    }catch(error){this.failed('排除浮窗失败',error as BusinessError)}
  }
  private async layoutNotice(w:window.Window):Promise<void>{
    const stage=this.stripStage
    if(this.panel!==w || !stage)return
    const show=!!this.notice.text || this.notice.menu
    if(this.inBar){
      await this.inlineNotice(w,show)
      return
    }
    if(!show){
      const old=this.popup
      if(old){
        await old.destroyWindow()
        if(this.popup===old){this.popup=undefined;this.excludeFromCapture()}
      }
      return
    }
    if(this.popup){
      await this.align(w)
      this.showNotice?.(this.notice)
      return
    }
    const r=this.messageRect(w.getWindowProperties().windowRect)
    let extra:window.Window|undefined=undefined
    try{
      const surface=await stage.createSubWindowWithOptions('reply-'+this.token+'-'+(++this.nextPopup),{
        title:'FRIDAY',decorEnabled:false,outlineEnabled:false,isModal:false,windowRect:r})
      extra=surface
      if(this.panel!==w)throw new Error('Cancelled')
      this.popup=surface
      await surface.setWindowFocusable(false)
      await this.shape(surface,r)
      const dp=display.getDefaultDisplaySync().densityPixels
      try{await surface.setWindowLimits({minWidth:Math.min(r.width,Math.round(254*dp)),minHeight:Math.round(52*dp)},true)}catch{}
      if(this.panel!==w)throw new Error('Cancelled')
      await surface.setUIContent('pages/VoicePopup')
      await this.clearSurface(surface)
      if(this.panel!==w)throw new Error('Cancelled')
      if(!this.notice.menu && !this.notice.text){
        await surface.destroyWindow()
        if(this.popup===surface)this.popup=undefined
        return
      }
      this.excludeFromCapture()
      await surface.showWindow({focusOnShow:false})
      if(this.panel!==w)throw new Error('Cancelled')
      await this.clearSurface(surface)
      try{await surface.setResizeByDragEnabled(false)}catch{}
      await this.align(w)
      if(this.panel===w){
        this.showNotice?.(this.notice)
        this.note('barNotice','独立提示',0)
      }
    }catch(error){
      if(extra){
        try{await extra.destroyWindow()}catch{}
        if(this.popup===extra){this.popup=undefined;this.excludeFromCapture()}
      }
      if(this.panel!==w)return
      this.failed('独立提示不可用',error as BusinessError)
      this.inBar=true
      await this.inlineNotice(w,!!this.notice.text || this.notice.menu)
    }
  }
  async fold():Promise<boolean>{
    const ctx=this.parent
    const strip=this.panel
    if(!this.child || !ctx || !strip || !this.visible)return false
    const id=this.serial
    try{
      const main=ctx.windowStage.getMainWindowSync()
      if(!strip.isWindowShowing()){
        await new Promise<void>((resolve)=>{setTimeout(()=>resolve(),120)})
        if(!this.enabled(id) || this.panel!==strip || !this.visible || !strip.isWindowShowing())return false
      }
      if(this.folded && main.getWindowStatus()===window.WindowStatusType.MINIMIZE)return true
      await main.minimize()
      if(this.enabled(id) && this.panel===strip && this.visible && strip.isWindowShowing()){
        this.folded=true
        return true
      }
      await main.restore()
    }catch(error){
      this.failed('主窗口收起未确认',error as BusinessError)
      if(this.parent===ctx){
        try{await ctx.windowStage.getMainWindowSync().restore()}catch{}
      }
    }
    this.folded=false
    return false
  }
  async front():Promise<void>{
    const ctx=this.parent
    if(!ctx)return
    const main=ctx.windowStage.getMainWindowSync()
    try {
      if(this.folded || main.getWindowStatus()===window.WindowStatusType.MINIMIZE)await main.restore()
    }catch{}
    this.folded=false
    if(!main.isFocused()){
      await (this.child??ctx).startAbility({bundleName:ctx.abilityInfo.bundleName,abilityName:ctx.abilityInfo.name})
    }
  }
  private closed():void {
    if(!this.visible)return
    this.visible=false
    this.send('closed')
    this.close().catch(()=>{})
  }
  lost(ctx:common.UIAbilityContext):void {
    if(ctx===this.parked){this.parked=undefined;this.parkedStage=undefined}
    if(this.child===ctx)this.closed()
  }
  private async appearance(w:window.Window):Promise<void>{
    // Stage window chrome is created by loadContent. Apply these only afterwards.
    try{w.setWindowDecorVisible(false)}catch(error){this.failed('隐藏标题栏失败',error as BusinessError)}
    try{w.setWindowTitleButtonVisible(false,false,false)}catch(error){this.failed('隐藏标题按钮失败',error as BusinessError)}
    try{await w.setTitleAndDockHoverShown(false,true)}catch(error){this.failed('隐藏悬浮标题失败',error as BusinessError)}
    if(this.panel!==w && this.anchor!==w)return
    try{w.setWindowBackgroundColor('#00000000')}catch(error){this.failed('透明内容背景失败',error as BusinessError)}
    try{
      w.setWindowContainerColor('#00000000','#00000000')
    }catch(error){
      this.failed('系统限制失焦透明',error as BusinessError)
      try{w.setWindowContainerColor('#00000000','#FF121720')}catch(e){this.failed('设置容器背景失败',e as BusinessError)}
    }
    try{await w.setWindowShadowEnabled(false)}catch(error){this.failed('关闭阴影失败',error as BusinessError)}
  }
  private async clearSurface(w:window.Window):Promise<void>{
    w.setWindowBackgroundColor('#00000000')
    try{w.setWindowShadowRadius(0)}catch(error){this.failed('关闭子窗口阴影失败',error as BusinessError)}
    try{await w.setWindowShadowEnabled(false)}catch{}
  }
  private async shape(w:window.Window,r:window.Rect):Promise<void>{
    // Window APIs operate in pixels, except the radius measured in vp.
    try{await w.setWindowLimits({minWidth:r.width,minHeight:r.height},true)}catch{}
    await w.resize(r.width,r.height)
    await w.moveWindowTo(r.left,r.top)
    try{await w.setWindowCornerRadius(26)}catch{}
  }
  private async split(pin:window.Window,stage:window.WindowStage,rect:window.Rect):Promise<void>{
    const core=this.center(rect)
    await stage.loadContent('pages/VoiceAnchor')
    if(this.panel!==pin)return
    await this.appearance(pin)
    if(this.panel!==pin)return
    // Apply the px limits after the stage has created and hidden its chrome.
    await pin.setWindowLimits({minWidth:core.width,minHeight:core.height},true)
    await pin.resize(core.width,core.height)
    await pin.moveWindowTo(core.left,core.top)
    const actual=pin.getWindowProperties().windowRect
    const dp=display.getDefaultDisplaySync().densityPixels
    if(actual.width<=0 || actual.height<=0 || actual.width>Math.round(200*dp) || actual.height>Math.round(50*dp)){
      this.note('barWindow','主窗最小尺寸 '+actual.width+' × '+actual.height+' px',-1)
      throw new Error('Minimum size')
    }
    if(this.panel!==pin)return
    const w=await stage.createSubWindowWithOptions('voice-'+this.token,{
      title:'FRIDAY',decorEnabled:false,outlineEnabled:false,isModal:false,windowRect:rect})
    try{
      if(this.panel!==pin)throw new Error('Cancelled')
      await w.setWindowFocusable(false)
      await this.shape(w,rect)
      await w.setUIContent('pages/VoiceBar')
      await this.clearSurface(w)
      if(this.panel!==pin)throw new Error('Cancelled')
      await w.showWindow({focusOnShow:false})
      if(this.panel!==pin)throw new Error('Cancelled')
      await w.setWindowFocusable(false)
      await this.clearSurface(w)
      try{await w.setResizeByDragEnabled(false)}catch{}
      if(this.panel!==pin)throw new Error('Cancelled')
      this.anchor=pin
      this.panel=w
    }catch(error){
      try{await w.destroyWindow()}catch{}
      throw error as Error
    }
  }
  private async configure(pin:window.Window,stage:window.WindowStage):Promise<void>{
    this.stripStage=stage
    const rect=this.bounds()
    await pin.setWindowFocusable(false)
    try{
      await this.split(pin,stage,rect)
    }catch(error){
      if(this.panel!==pin)return
      this.failed('透明子窗不可用，回退单窗',error as BusinessError)
      await stage.loadContent('pages/VoiceBar')
      if(this.panel!==pin)return
      await this.appearance(pin)
      if(this.panel!==pin)return
      try{await pin.setWindowLimits({minWidth:rect.width,minHeight:rect.height},true)}catch(e){
        this.failed('设置紧凑窗口限制失败',e as BusinessError)
      }
      await pin.resize(rect.width,rect.height)
      await pin.moveWindowTo(rect.left,rect.top)
    }
    const w=this.panel
    if(!w || (w!==pin && this.anchor!==pin))return
    await pin.setWindowFocusable(false)
    try{await pin.setResizeByDragEnabled(false)}catch{}
    if(this.panel!==w)return
    await pin.setWindowTopmost(true)
    if(this.panel!==w)return
    if(this.anchor){
      pin.on('windowEvent',(event:window.WindowEventType)=>{
        if(this.anchor!==pin)return
        if(event===window.WindowEventType.WINDOW_HIDDEN || event===window.WindowEventType.WINDOW_DESTROYED)this.closed()
        else if(event===window.WindowEventType.WINDOW_SHOWN)this.reassert(w)
      })
    }
    try{
      this.watcher=display.getDefaultDisplaySync()
      this.watcher.on('availableAreaChange',this.changed)
    }catch(error){this.failed('监听工作区变化失败',error as BusinessError)}
    try{
      w.on('windowRectChange',(event:window.RectChangeOptions)=>{
        if(this.panel!==w)return
        if(event.reason===window.RectChangeReason.DRAG_END){
          this.manual=true
          this.reposition(w)
        }else if(this.anchor || this.popup){
          this.align(w).catch(()=>{})
        }
      })
    }catch(error){this.failed('监听拖动结束失败',error as BusinessError)}
    w.on('windowEvent',(event:window.WindowEventType)=>{
      if(this.panel!==w)return
      if(event===window.WindowEventType.WINDOW_DESTROYED || event===window.WindowEventType.WINDOW_HIDDEN){
        this.closed()
      }else if(event===window.WindowEventType.WINDOW_SHOWN){
        this.reassert(w)
      }
    })
    await this.reposition(w)
    if(this.panel!==w)return
    try{
      const props=w.getWindowProperties()
      const visible=(this.anchor??w).getWindowDecorVisible()
      const anchor=this.anchor?.getWindowProperties().windowRect
      if(anchor){
        const target=this.center(props.windowRect,anchor)
        this.note('barLayout','中心 '+anchor.width+' × '+anchor.height+' px · 偏差 '+
          (anchor.left-target.left)+' / '+(anchor.top-target.top)+' px',0)
      }
      this.note('barSize','控制条 '+props.windowRect.width+' × '+props.windowRect.height+' px',0)
      const bottom=display.getDefaultDisplaySync().height-props.windowRect.height-props.windowRect.top
      this.note('barWindow',(this.anchor?'透明子窗':'单窗')+' · 置顶已受理 · 标题'+(visible?'可见':'隐藏')+
        ' · 内容透明标志'+(props.isTransparent?'开':'关')+' · 底距 '+bottom+' px',visible?-1:0)
    }catch(error){this.failed('读取浮窗状态失败',error as BusinessError)}
  }
  private async reassert(w:window.Window):Promise<void>{
    if(this.panel!==w)return
    const pin=this.anchor??w
    try{
      await this.appearance(pin)
      if(this.panel!==w)return
      if(this.anchor)await this.clearSurface(w)
      await this.reposition(w)
      if(this.panel!==w)return
      await pin.setWindowTopmost(true)
    }catch(error){
      this.failed('置顶未恢复，请使用主窗口',error as BusinessError)
      if(this.panel===w)this.closed()
    }
  }
  // Called only by VoiceBarAbility.onWindowStageCreate. A restored/orphaned
  // ability never gets a live controller and immediately terminates.
  async attach(stage:window.WindowStage,ctx:common.UIAbilityContext,token:string):Promise<void>{
    if(this.finishWarm && token===this.warmToken && FloatHost.preparing===this){
      this.parked=ctx
      this.parkedStage=stage
      this.finishWarm()
      return
    }
    const done=this.settle
    if(!done || token!==this.token || this.child || FloatHost.current!==this){
      await ctx.terminateSelf()
      return
    }
    this.child=ctx
    try{
      const w=stage.getMainWindowSync()
      this.panel=w
      if(ctx===this.parked){
        await w.setWindowFocusable(false)
        await ctx.showAbility()
        if(this.child!==ctx || this.settle!==done){
          if(!this.child && this.parked===ctx)await ctx.hideAbility().catch(()=>{})
          return
        }
      }
      await this.configure(w,stage)
      if(this.settle!==done || this.child!==ctx)return
      done(true)
    }catch(error){
      this.failed('开启置顶控制条失败',error as BusinessError)
      if(this.settle===done)done(false)
    }
  }
  private async discard():Promise<void>{
    this.filtered=false
    const w=this.panel
    const pin=this.anchor
    this.anchor=undefined
    const ctx=this.child
    const popup=this.popup
    this.popup=undefined
    this.showNotice=undefined
    this.handleNotice=undefined
    this.notice=new NoticeState()
    this.inBar=false
    this.expanded=false
    this.stripStage=undefined
    this.state=new BarState()
    try{this.watcher?.off('availableAreaChange',this.changed)}catch{}
    this.watcher=undefined
    this.panel=undefined
    this.child=undefined
    this.listener=undefined
    if(popup){try{await popup.destroyWindow()}catch{}}
    if(ctx){
      if(pin && w){try{await w.destroyWindow()}catch{}}
      try{await (pin??w)?.setWindowTopmost(false)}catch{}
      if(ctx===this.parked && pin && !this.passing){
        try{pin.off('windowEvent')}catch{}
        try{await ctx.hideAbility();return}catch{}
      }
      if(ctx===this.parked){this.parked=undefined;this.parkedStage=undefined}
      try{await ctx.terminateSelf()}catch{}
    }else if(w){
      try{await w.destroyWindow()}catch{}
    }
  }
  close(restoreMain:boolean=true):Promise<void>{
    if(this.closing){++this.serial;return this.closing}
    this.closing=this.dismiss(restoreMain).finally(()=>{this.closing=undefined})
    return this.closing
  }
  private async dismiss(restoreMain:boolean):Promise<void>{
    this.serial++
    this.visible=false
    this.settle?.(false)
    this.settle=undefined
    this.notify=undefined
    if(FloatHost.current===this)FloatHost.current=undefined
    const parent=this.parent
    this.parent=undefined
    const restore=restoreMain && this.folded
    this.folded=false
    await this.discard()
    if(parent && restore){
      try{await parent.windowStage.getMainWindowSync().restore()}catch{}
    }
  }
  async open(ctx:common.UIAbilityContext,action:(name:string)=>void,log:(step:string,status:string,rc:number)=>void):Promise<string>{
    const prior=this.serial
    if(this.closing)await this.closing
    if(this.pendingWarm)await this.pendingWarm
    if(this.disposed || this.serial!==prior)throw new Error('Cancelled')
    this.note=log
    if(this.visible && this.panel){
      this.notify=action
      await (this.anchor??this.panel).setWindowTopmost(true)
      return 'float'
    }
    if(FloatHost.current)throw new Error('Bar is already opening')
    FloatHost.current=this
    const id=++this.serial
    this.parent=ctx
    this.notify=action
    this.token=Date.now().toString()+'-'+(++FloatHost.next)
    try{
      this.manual=false
      await this.area()
      if(!this.enabled(id))throw new Error('Cancelled')
      const rect=this.center(this.bounds())
      const pinned=await new Promise<boolean>((resolve)=>{
        const timeout=setTimeout(()=>{if(this.enabled(id))this.settle?.(false)},5500)
        this.settle=(ok:boolean):void=>{
          clearTimeout(timeout)
          this.settle=undefined
          resolve(ok)
        }
        try{
          if(this.parked && this.parkedStage){
            this.attach(this.parkedStage,this.parked,this.token).catch(()=>{if(this.enabled(id))this.settle?.(false)})
            return
          }
          ctx.startAbility({bundleName:ctx.abilityInfo.bundleName,abilityName:'VoiceBarAbility',
            parameters:{barToken:this.token}},
            {windowLeft:rect.left,windowTop:rect.top,windowWidth:rect.width,windowHeight:rect.height,withAnimation:false,hideStartWindow:true})
            .catch(()=>{if(this.enabled(id))this.settle?.(false)})
        }catch{this.settle?.(false)}
      })
      if(!this.enabled(id))throw new Error('Cancelled')
      if(!pinned)throw new Error('Topmost unavailable')
      this.visible=true
      const panel=this.panel
      // Check the settled position once after the window manager has applied
      // scaling and decoration. A manual drag always wins.
      setTimeout(()=>{
        if(panel && this.enabled(id) && !this.manual)this.reposition(panel)
      },350)
      return 'float'
    }catch(error){
      if(this.enabled(id))await this.close()
      throw error as Error
    }
  }
}
