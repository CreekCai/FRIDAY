import { Want, AbilityConstant, contextConstant, abilityAccessCtrl } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { desk } from './Desktop'
import { Workspace } from './WorkspaceAbility'

const main='com.creekcai.friday'

export default class EntryAbility extends Workspace {
  private forwarded:boolean=false
  // A system Home launch can come from the assistant or the desktop icon.
  // Check the OS-provided caller token. Never infer a request from focus.
  private systemOpen(want:Want):boolean{
    if(want.parameters?.['ohos.ability.params.abilityRecoveryRestart']===true)return false
    if(want.action && want.action!=='ohos.want.action.home')return false
    try{
      const value=want.parameters?.['ohos.aafwk.param.callerToken']
      if(typeof value!=='string' && typeof value!=='number')return false
      const token=Number(value)
      if(!Number.isSafeInteger(token) || token<=0)return false
      const manager=abilityAccessCtrl.createAtManager()
      return manager.checkAccessTokenSync(token,'ohos.permission.MANAGE_MISSIONS')===abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED ||
        manager.checkAccessTokenSync(token,'ohos.permission.START_INVISIBLE_ABILITY')===abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED
    }catch{return false}
  }
  private receive(want:Want,reason:AbilityConstant.LaunchReason):void{
    if(this.closing)return
    this.forwarded=false
    if(reason!==AbilityConstant.LaunchReason.START_ABILITY || want.uri || want.deviceId)return
    if(desk.mounted && this.systemOpen(want)){
      this.forwarded=desk.onReopen?.()??false
    }
  }
  onCreate(want:Want,param:AbilityConstant.LaunchParam):void{
    this.receive(want,param.launchReason)
  }
  onNewWant(want:Want,param:AbilityConstant.LaunchParam):void{
    this.receive(want,param.launchReason)
    if(!this.closing && desk.mounted && !this.forwarded)desk.front().catch(()=>{})
  }
  onWindowStageCreate(stage:window.WindowStage):void{
    this.route(stage).catch(()=>this.mount(stage))
  }
  private async route(stage:window.WindowStage):Promise<void>{
    if(desk.mounted){
      if(!this.forwarded)await desk.front().catch(()=>{})
      await this.context.terminateSelf().catch(()=>{})
      return
    }
    await desk.install(this.context,()=>desk.exit())
    if(!desk.ready){this.mount(stage);return}
    desk.finishRoute=()=>{this.context.terminateSelf().catch(()=>{})}
    try{
      await this.context.startAbility({bundleName:main,abilityName:'WorkspaceAbility'},{
        processMode:contextConstant.ProcessMode.ATTACH_TO_STATUS_BAR_ITEM,
        startupVisibility:contextConstant.StartupVisibility.STARTUP_SHOW,withAnimation:false})
    }catch{
      desk.finishRoute=undefined
      this.mount(stage)
    }
  }
}
