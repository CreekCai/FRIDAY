import { asset } from '@kit.AssetStoreKit'
import { util } from '@kit.ArkTS'
import { preferences } from '@kit.ArkData'
import { common } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'

export interface SpeechConfig {
  region:string
  workspace:string
  voice:string
  speed:number
  volume:number
}

export const BEIJING='cn-beijing'
export const SINGAPORE='ap-southeast-1'
export const defaultVoice='longanhuan_v3.1'

export function validWorkspace(value:string):boolean {
  if(value==='')return true
  return /^[a-z0-9][a-z0-9-]{0,61}[a-z0-9]$/i.test(value) && !/^sk-/i.test(value)
}
export function validVoice(value:string):boolean {
  return /^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$/.test(value) && !/^sk-/i.test(value)
}

// A distinct, device-only asset per region. Never put a key into the settings
// object, WebView, diagnostic data or a query label.
function alias(region:string):asset.AssetMap {
  if(region!==BEIJING && region!==SINGAPORE)throw new Error('地域不支持')
  const q:asset.AssetMap=new Map()
  q.set(asset.Tag.ALIAS,new util.TextEncoder().encodeInto('friday.speech.v1.'+region))
  return q
}
export class SpeechKey {
  static put(region:string,value:string):void {
    if(!/^sk-[A-Za-z0-9._-]{8,500}$/.test(value))throw new Error('请检查 API Key 格式')
    const data=new util.TextEncoder().encodeInto(value)
    try {
      const a=alias(region)
      a.set(asset.Tag.SECRET,data)
      a.set(asset.Tag.ACCESSIBILITY,asset.Accessibility.DEVICE_UNLOCKED)
      a.set(asset.Tag.SYNC_TYPE,asset.SyncType.NEVER)
      a.set(asset.Tag.CONFLICT_RESOLUTION,asset.ConflictResolution.OVERWRITE)
      asset.addSync(a)
    }finally{data.fill(0)}
  }
  static get(region:string):string {
    const q=alias(region)
    q.set(asset.Tag.RETURN_TYPE,asset.ReturnType.ALL)
    try{
      const rows=asset.querySync(q)
      if(!rows.length)return ''
      const data=rows[0].get(asset.Tag.SECRET)
      if(!(data instanceof Uint8Array))return ''
      try{return util.TextDecoder.create('utf-8').decodeToString(data)}
      finally{data.fill(0)}
    }catch(e){
      if((e as BusinessError).code===asset.ErrorCode.NOT_FOUND)return ''
      throw new Error('请解锁设备并检查密钥存储')
    }
  }
  static clear(region:string):void {
    try{asset.removeSync(alias(region))}catch(e){
      if((e as BusinessError).code!==asset.ErrorCode.NOT_FOUND)throw new Error('无法移除密钥')
    }
  }
}

export class SpeechPreferences {
  enabled:boolean=false
  local:boolean=false
  fallback:boolean=false
  protectLocal:boolean=true
  protectCloud:boolean=true
  protectedText(local:boolean=this.local):boolean {
    return local?this.protectLocal:this.protectCloud
  }
  finalOnly:boolean=false
  region:string=BEIJING
  workspace:string=''
  cloudVoice:string=defaultVoice
  localVoice:string='13'
  speed:number=1
  volume:number=50
  verified:string=''
  testedCloud:string=''
  testedLocal:string=''
  calls:number=0
  chars:number=0
  private store?:preferences.Preferences
  private unsafeCache:boolean=false
  private value(name:string,otherwise:string):string{
    const v=this.store?.getSync(name,otherwise)
    return typeof v==='string'?v:otherwise
  }
  private count(name:string,otherwise:number,max:number):number{
    const v=this.store?.getSync(name,otherwise)
    return typeof v==='number' && Number.isFinite(v) && v>=0 && v<=max?v:otherwise
  }
  load(ctx:common.UIAbilityContext):boolean {
    this.enabled=false
    if(this.unsafeCache)return this.read()
    try{return this.read(preferences.getPreferencesSync(ctx,{name:'friday_speech_v1'}))}
    catch{return this.read()}
  }
  private read(s?:preferences.Preferences):boolean {
    try{
      this.store=s
      this.local=s?.getSync('local',false)===true
      this.protectLocal=s?.getSync('protectLocal',true)!==false
      this.protectCloud=s?.getSync('protectCloud',true)!==false
      this.finalOnly=s?.getSync('finalOnly',false)===true
      this.fallback=s?.getSync('fallback',false)===true
      this.region=this.value('region',BEIJING)===SINGAPORE?SINGAPORE:BEIJING
      const voice=this.value('cloudVoice',defaultVoice)
      this.cloudVoice=validVoice(voice)?voice:defaultVoice
      const workspace=this.value('workspace','')
      this.workspace=validWorkspace(workspace)?workspace:''
      const local=this.value('localVoice','13')
      this.localVoice=/^\d{1,6}$/.test(local)?local:'13'
      this.speed=Math.max(0.5,this.count('speed',1,2))
      this.volume=Math.max(1,this.count('volume',50,100))
      this.calls=this.count('calls',0,Number.MAX_SAFE_INTEGER)
      this.chars=this.count('chars',0,Number.MAX_SAFE_INTEGER)
      this.verified=this.value('verified','')
      this.testedCloud=this.value('testedCloud','')
      this.testedLocal=this.value('testedLocal','')
      this.enabled=s?.getSync('enabled',false)===true && this.validated()
      return !!s
    }catch{return s?this.read():false}
  }
  config(local:boolean=this.local):SpeechConfig {
    return {region:this.region,workspace:this.workspace,voice:local?this.localVoice:this.cloudVoice,
      speed:this.speed,volume:this.volume}
  }
  profile(local:boolean=this.local):string {
    return local?'local|'+this.localVoice:this.region+'|'+this.workspace+'|'+this.cloudVoice
  }
  canSwitch():boolean {
    return this.enabled && this.validated() && this.testedCloud===this.profile(false) &&
      this.testedLocal===this.profile(true) && validVoice(this.cloudVoice) && validWorkspace(this.workspace)
  }
  validated():boolean {
    return this.verified===this.profile() && (this.local || (validWorkspace(this.workspace) && validVoice(this.cloudVoice)))
  }
  // Reauthorizing a different account must not inherit paid cloud speech
  // or the previous user's choice to send unfiltered text.
  resetCloudConsent():boolean {
    if(!this.store || this.unsafeCache)return false
    if(!this.testedCloud && this.protectCloud && (this.local || (!this.enabled && !this.verified)))return true
    this.testedCloud=''
    this.protectCloud=true
    if(!this.local){
      this.enabled=false
      this.verified=''
    }
    return this.save()
  }
  // Counters do not commit a draft voice, privacy choice or credential change.
  // Never wait for storage on the renderer / real-time audio path.
  async recordRequest(chars:number):Promise<void> {
    this.calls++
    this.chars+=chars
    const s=this.store
    if(!s || this.unsafeCache)return
    try{
      s.putSync('calls',this.calls)
      s.putSync('chars',this.chars)
      await s.flush()
    }catch{} // Local estimates only, never retry a billed request.
  }
  // Commit a single explicit user choice before another click can overtake it.
  // XML preferences share an in-memory cache, so a failed flush must restore
  // that cache as well as the controls, including keys absent before upgrade.
  save():boolean {
    const s=this.store
    if(!s || this.unsafeCache)return this.read()
    const changes=new Map<string,preferences.ValueType|undefined>()
    const put=(name:string,value:preferences.ValueType):void=>{
      const before=s.hasSync(name)?s.getSync(name,value):undefined
      if(before===value)return
      changes.set(name,before)
      s.putSync(name,value)
    }
    try{
      put('local',this.local)
      put('protectLocal',this.protectLocal)
      put('protectCloud',this.protectCloud)
      put('finalOnly',this.finalOnly)
      put('fallback',this.fallback)
      put('region',this.region)
      put('workspace',validWorkspace(this.workspace)?this.workspace:'')
      put('cloudVoice',validVoice(this.cloudVoice)?this.cloudVoice:defaultVoice)
      put('localVoice',this.localVoice)
      put('speed',this.speed)
      put('volume',this.volume)
      put('verified',this.validated()?this.verified:'')
      put('testedCloud',this.testedCloud===this.profile(false)?this.testedCloud:'')
      put('testedLocal',this.testedLocal===this.profile(true)?this.testedLocal:'')
      put('enabled',this.enabled && this.validated())
      if(changes.size)s.flushSync()
      return true
    }catch{
      changes.forEach((before:preferences.ValueType|undefined,name:string)=>{
        try{
          if(before===undefined)s.deleteSync(name)
          else s.putSync(name,before)
        }catch{this.unsafeCache=true}
      })
      this.read(this.unsafeCache?undefined:s)
      return false
    }
  }
}
