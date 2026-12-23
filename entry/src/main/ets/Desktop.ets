import { common } from '@kit.AbilityKit'
import { BusinessError, emitter } from '@kit.BasicServicesKit'
import { statusBarManager as tray } from '@kit.StatusBarExtensionKit'
import { image } from '@kit.ImageKit'
import { inputConsumer, KeyCode } from '@kit.InputKit'
import { preferences } from '@kit.ArkData'

export const keys:string[]=['Ctrl + Alt + Space','Ctrl + Alt + Y','Ctrl + Shift + Space','Ctrl + Shift + F8','Alt + Shift + G']
function binding(i:number):inputConsumer.HotkeyOptions{
  const ctrl=KeyCode.KEYCODE_CTRL_LEFT
  const alt=KeyCode.KEYCODE_ALT_LEFT
  const shift=KeyCode.KEYCODE_SHIFT_LEFT
  const finalKeys=[KeyCode.KEYCODE_SPACE,KeyCode.KEYCODE_Y,KeyCode.KEYCODE_SPACE,KeyCode.KEYCODE_F8,KeyCode.KEYCODE_G]
  return {preKeys:i<2?[ctrl,alt]:[i===4?alt:ctrl,shift],finalKey:finalKeys[i],isRepeat:false}
}

type Control=(source:string,startOnly:boolean)=>void
class Desktop {
  private ctx?:common.UIAbilityContext
  private invoke?:Control
  private quit?:()=>void
  private pending:string=''
  private first:boolean=true
  private store?:preferences.Preferences
  private option?:inputConsumer.HotkeyOptions
  private icons?:tray.StatusBarIcon
  private status:string='未就绪'
  private button:string='开始操控'
  private timer:number=-1
  private generation:number=0
  private registeredIndex:number=-1
  private hot?:()=>void
  enabled:boolean=false
  private readonly show=():void=>{this.front().catch(()=>{})}
  private readonly click=(event:emitter.EventData):void=>{
    const code=event.data?.['menuCode'] as string
    if(code==='show' || code==='showMain')this.show()
    if(code==='toggle')this.command('托盘',false)
    if(code==='quit')this.quit?.()
  }
  mounted:boolean=false
  hidden:boolean=false
  parked:boolean=false
  onReopen?:()=>boolean
  finishRoute?:()=>void
  private cleanup?:()=>void
  attach(ctx:common.UIAbilityContext,cleanup:()=>void):void{
    this.mounted=true
    this.ctx=ctx
    this.cleanup=cleanup
  }
  exit():void{
    const ctx=this.ctx
    this.finishRoute?.()
    this.cleanup?.()
    ctx?.terminateSelf().catch(()=>{})
  }
  ready:boolean=false
  index:number=0
  warning:string=''
  onUpdate?:()=>void
  command(source:string,startOnly:boolean):void{
    if(this.invoke)this.invoke(source,startOnly)
    else if(this.first)this.pending=startOnly || !this.pending?source:''
    else this.show()
  }
  bind(control:Control):boolean{
    this.invoke=control
    const prime=this.first
    this.first=false
    return prime
  }
  deliver():void{
    if(!this.pending)return
    const source=this.pending
    this.pending=''
    this.command(source,true)
  }
  onStop?:()=>void
  stop():void{
    this.pending=''
    this.onStop?.()
  }
  unbind():void{
    this.onReopen=undefined
    this.onStop=undefined
    this.pending=''
    this.invoke=undefined
    this.onUpdate=undefined
  }
  async background():Promise<boolean>{
    const ctx=this.ctx
    if(!ctx)return false
    if(this.hidden)return true
    if(this.ready && ctx.abilityInfo.name==='WorkspaceAbility'){
      try{
        await ctx.hideAbility()
        this.hidden=true
        this.parked=true
        return true
      }catch{}
    }
    try{await ctx.windowStage.getMainWindowSync().minimize();this.parked=true;return true}catch{return false}
  }
  async front():Promise<void>{
    this.parked=false
    if(!this.ctx)return
    if(this.hidden){
      await this.ctx.showAbility()
      this.hidden=false
      return
    }
    const win=this.ctx.windowStage.getMainWindowSync()
    try{await win.restore()}catch{}
    if(!win.isFocused())await win.showWindow()
  }
  private writeShortcut(enabled:boolean,index:number):void{
    if(!this.store)throw new Error()
    this.store.putSync('enabled',enabled)
    this.store.putSync('key',index)
    this.store.flushSync()
  }
  private saveShortcut(enabled:boolean,index:number):boolean{
    try{
      this.writeShortcut(enabled,index)
      return true
    }catch{
      // A failed flush may still have changed the in-memory preference.
      this.warning='快捷键设置未保存，已保留原设置'
      try{this.writeShortcut(this.enabled,this.index)}
      catch{this.warning='快捷键未能保存，请检查存储空间并重试'}
      return false
    }
  }
  private register(i:number,restore:boolean=false):boolean{
    if(this.option && this.registeredIndex===i)return restore || this.saveShortcut(true,i)
    const next=binding(i)
    const callback=():void=>{
      if(this.enabled && this.option===next)this.command('快捷键',false)
    }
    try{
      inputConsumer.on('hotkeyChange',next,callback)
      // The new callback stays inert until both registration and persistence
      // succeed. Keep the original key working if either step fails.
      if(!restore && !this.saveShortcut(true,i)){
        inputConsumer.off('hotkeyChange',next,callback)
        return false
      }
      if(this.option && this.hot){
        try{inputConsumer.off('hotkeyChange',this.option,this.hot)}
        catch{
          this.warning='未能更换快捷键，仍使用原按键'
          this.saveShortcut(this.enabled,this.index)
          inputConsumer.off('hotkeyChange',next,callback)
          return false
        }
      }
      this.registeredIndex=i
      this.option=next
      this.hot=callback
      return true
    }catch(error){
      const code=(error as BusinessError).code
      this.warning=keys[i]+(code===4200002 || code===4200003?' 已占用，请换键':' 注册失败，请换键')+
        (this.option?'，原快捷键保留':'')
      return false
    }
  }
  setShortcut(enabled:boolean):void{
    if(enabled===this.enabled)return
    this.warning=''
    if(enabled){
      if(this.register(this.index))this.enabled=true
    }else if(this.saveShortcut(false,this.index)){
      this.enabled=false
      if(this.pending==='快捷键')this.pending=''
      try{
        if(this.option && this.hot)inputConsumer.off('hotkeyChange',this.option,this.hot)
        this.option=undefined
        this.hot=undefined
      }catch{this.warning='已停用，系统未确认释放按键，请退出 FRIDAY 后重开'}
    }
    this.onUpdate?.()
  }
  choose(i:number):void{
    if(!Number.isInteger(i) || i<0 || i>=keys.length || this.index===i)return
    this.warning=''
    if(this.enabled?this.register(i):this.saveShortcut(false,i))this.index=i
    this.onUpdate?.()
  }
  private item(title:string,code:string):tray.StatusBarMenuItem{
    return {title,menuAction:{abilityName:'EntryAbility',moduleName:'entry',notifyOnly:true,menuCode:code}}
  }
  private menu():tray.StatusBarGroupMenu[]{
    return [[this.item(this.status,'show'),this.item(this.button,'toggle'),this.item('显示FRIDAY','showMain'),this.item('退出FRIDAY','quit')]]
  }
  update(status:string,button:string):void{
    this.status=status
    this.button=button
    if(!this.ready)return
    clearTimeout(this.timer)
    this.timer=setTimeout(()=>this.refresh(1),160)
  }
  private refresh(retry:number):void{
    if(!this.ready || !this.ctx)return
    const id=this.generation
    const current=this.timer
    try{
      tray.updateStatusBarMenu(this.ctx,this.menu(),(err)=>{
        if(err && err.code && retry && id===this.generation && current===this.timer){
          this.timer=setTimeout(()=>this.refresh(0),1100)
        }
      })
      tray.updateStatusBarHoverTips(this.ctx,this.status).catch(()=>{})
    }catch{}
  }
  private async icon(ctx:common.UIAbilityContext,name:string):Promise<image.PixelMap>{
    const raw=ctx.resourceManager.getRawFileContentSync(name)
    const source=image.createImageSource(raw.buffer)
    try{return await source.createPixelMap()}finally{await source.release()}
  }
  async install(ctx:common.UIAbilityContext,quit:()=>void):Promise<void>{
    this.ctx=ctx
    this.quit=quit
    const id=++this.generation
    try{
      this.store=preferences.getPreferencesSync(ctx,{name:'desktop_shortcut'})
      const saved=this.store.getSync('key',0)
      if(typeof saved==='number' && Number.isInteger(saved) && saved>=0 && saved<keys.length)this.index=saved
      // Older builds stored only the key. Never infer consent from it.
      if(this.store.getSync('enabled',false)===true)this.enabled=this.register(this.index,true)
    }catch{this.enabled=false}
    let white:image.PixelMap|undefined
    let black:image.PixelMap|undefined
    try{
      white=await this.icon(ctx,'tray-white.svg')
      black=await this.icon(ctx,'tray-black.svg')
      if(id!==this.generation)return
      const icons:tray.StatusBarIcon={white,black}
      const item:tray.StatusBarItem={icons,quickOperation:{title:'FRIDAY',height:24,abilityName:''},
        statusBarGroupMenu:this.menu(),hoverTips:this.status}
      tray.on('statusBarIconClick',this.show)
      tray.on('rightMenuClick',this.click)
      const ok=await new Promise<boolean>((done)=>tray.addToStatusBar(ctx,item,(err)=>done(!err || !err.code)))
      if(!ok || id!==this.generation){
        if(ok)tray.removeFromStatusBar(ctx)
        return
      }
      this.ready=true
      this.icons=icons
      this.update(this.status,this.button)
    }catch{}finally{
      if(!this.ready || id!==this.generation){
        if(id===this.generation){
          try{tray.off('statusBarIconClick',this.show)}catch{}
          try{tray.off('rightMenuClick',this.click)}catch{}
        }
        white?.release().catch(()=>{})
        black?.release().catch(()=>{})
      }
      if(id===this.generation)this.onUpdate?.()
    }
  }
  dispose():void{
    ++this.generation
    this.unbind()
    this.first=true
    this.hidden=false
    this.parked=false
    this.mounted=false
    this.cleanup=undefined
    this.finishRoute=undefined
    clearTimeout(this.timer)
    this.enabled=false
    this.store=undefined
    this.warning=''
    try{if(this.option && this.hot)inputConsumer.off('hotkeyChange',this.option,this.hot)}catch{}
    this.option=undefined
    this.hot=undefined
    try{tray.off('statusBarIconClick',this.show)}catch{}
    try{tray.off('rightMenuClick',this.click)}catch{}
    try{if(this.ready && this.ctx)tray.removeFromStatusBar(this.ctx)}catch{}
    this.icons?.white.release().catch(()=>{})
    this.icons?.black.release().catch(()=>{})
    this.icons=undefined
    this.ready=false
    this.ctx=undefined
    this.quit=undefined
  }
}
export const desk=new Desktop()
