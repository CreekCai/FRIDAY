import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'

// Persist the user's defaults only. No clipboard contents, live permissions
// or replies are saved here.
export class ControlSettings {
  private store?:preferences.Preferences
  private efforts:string[]=['none','xlow','low','medium','high']
  private gaps:number[]=[0,350,700]
  effort:number=2
  pace:number=0
  voiceClipboard:boolean=false
  alternatePaste:boolean=false
  private valid(n:number,count:number):boolean{
    return Number.isInteger(n) && n>=0 && n<count
  }
  load(ctx:common.UIAbilityContext):boolean{
    try{
      this.store=preferences.getPreferencesSync(ctx,{name:'control_settings'})
      this.effort=2
      this.pace=0
      const effort=this.store.getSync('effort',2)
      const pace=this.store.getSync('pace',0)
      this.alternatePaste=this.store.getSync('alternatePaste',false)===true
      this.voiceClipboard=this.store.getSync('voiceClipboard',true)===true
      if(typeof effort==='number' && this.valid(effort,this.efforts.length))this.effort=effort
      if(typeof pace==='number' && this.valid(pace,this.gaps.length))this.pace=pace
      return true
    }catch{
      this.store=undefined
      // An unreadable preference may be a saved opt-out.
      this.alternatePaste=false
      this.voiceClipboard=false
      return false
    }
  }
  private write(effort:number,pace:number,clipboard:boolean,alternate:boolean):void{
    const store=this.store
    if(!store)throw new Error('preferences unavailable')
    store.putSync('effort',effort)
    store.putSync('pace',pace)
    store.putSync('voiceClipboard',clipboard)
    store.putSync('alternatePaste',alternate)
  }
  save(effort:number,pace:number,voiceClipboard:boolean,alternatePaste:boolean):boolean{
    if(!this.store || !this.valid(effort,this.efforts.length) || !this.valid(pace,this.gaps.length))return false
    // Commit one short user edit at a time. A failed flush can still affect
    // readers of the process-wide cache, so restore it before returning.
    try{
      this.write(effort,pace,voiceClipboard,alternatePaste)
      this.store.flushSync()
    }catch{
      try{this.write(this.effort,this.pace,this.voiceClipboard,this.alternatePaste)}
      catch{this.store=undefined}
      return false
    }
    this.effort=effort
    this.pace=pace
    this.voiceClipboard=voiceClipboard
    this.alternatePaste=alternatePaste
    return true
  }
  reasoning():string{return this.efforts[this.effort]??'low'}
  interval():number{return this.gaps[this.pace]??0}
}
