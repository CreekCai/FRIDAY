import { UIAbility, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { FloatHost } from './pages/FloatHost'

export default class VoiceBarAbility extends UIAbility {
  private token:string=''
  private host?:FloatHost
  onCreate(want:Want):void {
    const token=want.parameters?.['barToken']
    if(typeof token==='string')this.token=token
  }
  onWindowStageCreate(stage:window.WindowStage):void {
    this.host=FloatHost.preparing??FloatHost.current
    if(!this.host || !this.token){
      this.context.terminateSelf().catch(()=>{})
      return
    }
    this.host.attach(stage,this.context,this.token).catch(()=>{})
  }
  onWindowStageDestroy():void {
    this.host?.lost(this.context)
    this.host=undefined
  }
}
