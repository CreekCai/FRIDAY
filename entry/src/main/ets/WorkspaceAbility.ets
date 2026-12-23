import { UIAbility } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { desk } from './Desktop'
import probe from 'libprobe.so'

export class Workspace extends UIAbility {
  protected closing:boolean=false
  private owner:boolean=false
  protected mount(stage:window.WindowStage):void{
    this.owner=true
    desk.attach(this.context,()=>this.release())
    try{
      const win=stage.getMainWindowSync()
      win.on('windowWillClose',async():Promise<boolean>=>{
        if(this.closing || !desk.ready)return false
        return desk.background()
      })
    }catch{}
    stage.loadContent('pages/Index').then(()=>{
      desk.finishRoute?.()
      desk.finishRoute=undefined
    }).catch(()=>desk.exit())
  }
  onForeground():void{if(this.owner){desk.hidden=false;desk.parked=false}}
  private release():void{
    if(this.closing || !this.owner)return
    this.closing=true
    desk.stop()
    probe.cancel()
    probe.captureStop()
    desk.dispose()
  }
  onWindowStageDestroy():void{this.release()}
  onDestroy():void{this.release()}
}
export default class WorkspaceAbility extends Workspace {
  onWindowStageCreate(stage:window.WindowStage):void{this.mount(stage)}
}
