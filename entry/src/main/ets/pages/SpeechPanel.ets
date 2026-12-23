import { SubmitButton, Segments } from './ActionControls'
import { SpeechOutput } from './SpeechOutput'
import { HarmonyLocalTtsClient, LocalVoice } from './SpeechEngines'
import { BEIJING, SINGAPORE, SpeechKey, SpeechPreferences, defaultVoice, validVoice, validWorkspace } from './SpeechSettings'

const blue='#206EDF'
const ink='#202935'
const muted='#586575'
const soft='#F2F6FC'
const errorColor='#A83E32'
const saveFailed='未能保存，请检查本机存储后重试'
const voiceNames:string[]=['龙安欢','龙安灵心','龙安风悦','许南川']
const voiceCodes:string[]=[defaultVoice,'longanlingxin_v3.1','longanfengyue_v3.1','xunanchuan_v3.1']

@Component
export struct SpeechPanel {
  output:SpeechOutput=new SpeechOutput()
  @State private p:SpeechPreferences=new SpeechPreferences()
  @State private keyDraft:string=''
  @State private configured:boolean=false
  @State private confirmOriginal:boolean=false
  @State private advanced:boolean=false
  @State private space:string=''
  @State private custom:boolean=false
  @State private code:string=''
  @State private voices:LocalVoice[]=[]
  @State private voiceHint:string=''
  @State private error:string=''
  @State private note:string=''
  @State private testing:boolean=false
  @State private verified:boolean=false
  @State private previewOK:boolean=false
  private previewLimit:number=-1
  @State private stats:string=''
  private stamp:number=0
  private lookup:number=0
  private detachDownload?:()=>void
  private alive:boolean=false
  aboutToAppear():void {
    this.alive=true
    this.p=this.output.prefs
    this.syncSettings()
    this.syncCount()
    if(this.p.local)this.refresh()
    else this.checkKey()
  }
  aboutToDisappear():void{
    this.alive=false
    this.nextLookup()
    this.keyDraft=''
    if(this.testing)this.stopTest()
    if(!this.p.local)this.commitSpace()
  }
  private syncSettings():void{
    this.space=this.p.workspace
    this.advanced=!!this.space
    this.code=this.p.cloudVoice
    this.custom=!voiceCodes.includes(this.code)
    this.verified=this.p.validated()
  }
  private syncCount():void{
    this.stats='本机累计估算约 '+this.p.chars+' 个字符，'+this.p.calls+' 次云端请求。含试听，实际费用以阿里云账单为准。'
  }
  private checkKey():void {
    this.configured=false
    try{this.configured=SpeechKey.get(this.p.region).length>0}
    catch{this.error='无法读取密钥，请解锁设备后重试'}
  }
  private persist():boolean{
    if(this.p.save()){
      if(this.error===saveFailed)this.error=''
      return true
    }
    this.syncSettings()
    this.previewOK=false
    this.note=''
    this.error=saveFailed
    return false
  }
  private stopTest():void {
    this.stamp++
    clearTimeout(this.previewLimit)
    if(this.testing)this.output.stopPreview()
    else this.output.close()
    this.testing=false
    this.previewOK=false
  }
  private invalidate():void{
    this.stopTest()
    this.p.enabled=false
    this.verified=false
    this.p.verified=''
    this.error=''
    this.note=''
  }
  private editSpace(value:string):void{
    if(this.space===value.trim())return
    const revoke=this.p.enabled || this.verified
    this.invalidate()
    this.space=value.trim()
    if(revoke)this.persist()
  }
  private commitSpace():boolean{
    if(this.p.local || this.space===this.p.workspace)return true
    if(!validWorkspace(this.space)){
      this.error='请检查业务空间 ID，不能填写网址或密钥'
      return false
    }
    this.p.workspace=this.space
    return this.persist()
  }
  private changeEngine(local:boolean):void{
    if(this.p.local===local)return
    this.invalidate()
    this.confirmOriginal=false
    this.p.local=local
    if(!this.persist())return
    this.nextLookup()
    this.note='已切换方案，请打开右上角开关启用'
    this.keyDraft=''
    if(local)this.refresh()
    else this.checkKey()
  }
  private changeRegion(value:string):void{
    if(this.p.region===value)return
    this.invalidate()
    this.confirmOriginal=false
    this.p.region=value
    this.p.workspace=''
    this.p.cloudVoice=defaultVoice
    if(!this.persist())return
    this.keyDraft=''
    this.syncSettings()
    this.checkKey()
  }
  private updateKey(remove:boolean):void{
    const region=this.p.region
    this.p.testedCloud=''
    this.invalidate()
    const draft=this.keyDraft.trim()
    this.keyDraft=''
    // The old profile must be disabled on disk before replacing its credential.
    const saved=this.persist()
    if(!saved && !remove)return
    try{
      if(remove)SpeechKey.clear(region)
      else SpeechKey.put(region,draft)
      if(saved)this.note=remove?'已清除此地域的密钥':'密钥已保存，可开启语音输出'
      else{
        this.p.enabled=false
        this.p.testedCloud=''
        this.p.verified=''
        this.verified=false
        this.error='密钥已清除，但无法保存语音设置'
      }
    }catch{this.error=remove?'清除失败，请解锁设备后重试':'无法保存，请检查密钥格式及设备解锁状态'}
    this.checkKey()
  }
  private nextLookup():number{
    this.detachDownload?.()
    this.detachDownload=undefined
    return ++this.lookup
  }
  private async refresh():Promise<void> {
    const n=this.nextLookup()
    this.voices=[]
    this.voiceHint='正在查询本机音色…'
    try{
      const items=await HarmonyLocalTtsClient.voices()
      if(!this.alive || n!==this.lookup)return
      this.voices=items
      this.voiceHint=items.length?'':'设备未返回可用的本地音色'
      if(this.p.localVoice==='13' && !items.some((v:LocalVoice)=>v.id==='13') &&
        items.some((v:LocalVoice)=>v.id==='0' && v.installed)){
        this.p.localVoice='0'
        if(this.verified)this.p.verified=this.p.profile()
        this.persist()
      }
    }catch(e){if(n===this.lookup)this.voiceHint=(e as Error).message}
  }
  private async install(voice:LocalVoice):Promise<void>{
    if(voice.status!=='GA' || !this.voices.length)return
    const n=this.nextLookup()
    this.voices=[]
    this.voiceHint='已请求系统下载，请等待安装完成'
    try{
      await HarmonyLocalTtsClient.download(voice.id,(detach:()=>void)=>{
        if(!this.alive || n!==this.lookup)return false
        this.detachDownload=detach
        return true
      })
      if(n===this.lookup)this.refresh()
    }catch(e){if(n===this.lookup)this.voiceHint=(e as Error).message}
    finally{if(n===this.lookup)this.detachDownload=undefined}
  }
  private chooseCloud(index:number):void{
    if(index<0 || index>voiceCodes.length || (!this.custom && voiceCodes[index]===this.code))return
    this.invalidate()
    this.custom=index===voiceCodes.length
    this.code=this.custom?'':voiceCodes[index]
    if(!this.custom)this.p.cloudVoice=this.code
    this.persist()
  }
  private requirement():string{
    if(this.p.local)return ''
    if(this.keyDraft || !this.configured)return '请先保存当前地域的 API Key'
    if(!validWorkspace(this.space.trim()))return '请检查高级设置中的业务空间 ID'
    if(this.custom && (!this.verified || !this.p.validated()))return '手动输入的音色需先试听成功'
    return ''
  }
  private toggle(value:boolean):void{
    if(value && !this.commitSpace())return
    if(value && this.requirement()){this.error=this.requirement();return}
    if(!value)this.stopTest()
    else this.p.verified=this.p.profile()
    this.p.enabled=value
    this.note=value?'下次开始语音控制时生效':'已关闭语音输出'
    this.error=''
    this.persist()
  }
  private async preview():Promise<void>{
    if(this.testing || !this.alive)return
    this.previewOK=false
    this.error=''
    this.note=''
    if(!this.p.local){
      if(this.keyDraft || !this.configured){this.error='请先保存当前地域的 API Key';return}
      if(!this.commitSpace())return
      if(!validVoice(this.code.trim())){this.error='请填入有效的千问音色 ID';return}
      this.p.cloudVoice=this.code.trim()
    }
    const n=++this.stamp
    this.testing=true
    // Bound the entire paid preview, including a service that keeps sending
    // fragments and therefore never reaches the per-packet timeout.
    this.previewLimit=setTimeout(()=>{
      if(!this.alive || this.stamp!==n)return
      this.stopTest()
      this.error='试听超时，请重试'
      this.syncCount()
    },45000)
    let reason=''
    try{reason=await this.output.preview()}
    catch{reason='试听失败，请稍后重试'}
    if(!this.alive || this.stamp!==n)return
    clearTimeout(this.previewLimit)
    this.testing=false
    this.syncCount()
    if(reason==='已取消试听'){this.note=reason;return}
    if(reason){
      this.invalidate()
      if(this.persist())this.error=reason
    }else if(this.persist()){
      this.verified=true
      this.previewOK=true
      this.note=this.p.enabled?'试听完成':'试听完成，确认满意后请打开语音输出'
    }
  }
  @Builder
  audition(){
    SubmitButton({label:this.p.local?'试听':'试听（计费）',busy:this.testing,success:this.previewOK,
      run:()=>this.preview(),cancel:()=>{
        this.stopTest()
        this.syncCount()
        this.note='已停止试听'
      },widthVp:112,heightVp:34,small:true,available:true})
  }
  @Builder
  cloudSettings(){
    Column({space:12}){
      Segments({title:'千问服务地域',labels:['北京','新加坡'],selected:this.p.region===SINGAPORE?1:0,
        choose:(i:number)=>this.changeRegion(i===1?SINGAPORE:BEIJING)})
      Text(this.configured?'API Key  ·  ••••••••  已配置':'API Key  ·  本地域尚未配置').fontSize(14).fontColor(muted)
      TextInput({placeholder:this.configured?'输入新密钥以替换':'输入本地域的 API Key',text:this.keyDraft})
        .type(InputType.Password).showPasswordIcon(false).enableAutoFill(false).maxLength(504)
        .copyOption(CopyOptions.None).fontSize(15).onChange((s:string)=>{
          if(this.testing || this.previewOK)this.stopTest()
          this.note=''
          this.keyDraft=s
        })
      Row({space:10}){
        Button(this.configured?'替换密钥':'保存密钥').height(36).fontSize(14).backgroundColor(soft).fontColor(blue)
          .enabled(!!this.keyDraft.trim()).onClick(()=>this.updateKey(false))
        if(this.configured){
          Button('清除密钥').height(36).fontSize(14).backgroundColor(Color.Transparent).fontColor(errorColor)
            .onClick(()=>this.updateKey(true))
        }
      }
      Button(this.advanced?'收起高级设置':'高级设置',{type:ButtonType.Capsule}).height(30)
        .backgroundColor(Color.Transparent).fontColor(blue).fontSize(14).padding(0)
        .onClick(()=>{this.advanced=!this.advanced})
      if(this.advanced){
        TextInput({placeholder:'业务空间 ID（可选，默认留空）',text:this.space}).fontSize(15).maxLength(64)
          .enableAutoFill(false).onChange((v:string)=>this.editSpace(v))
          .onBlur(()=>{this.commitSpace()}).onSubmit(()=>{this.commitSpace()})
      }
      Divider().color('#DFE6EF')
      Row({space:10}){
        Text('千问音色').fontSize(16).fontColor(ink)
        Blank()
        Select([{value:voiceNames[0]},{value:voiceNames[1]},{value:voiceNames[2]},{value:voiceNames[3]},{value:'手动输入'}])
          .selected(this.custom?4:voiceCodes.indexOf(this.code)).value(this.custom?'手动输入':voiceNames[voiceCodes.indexOf(this.code)])
          .onSelect((i:number)=>this.chooseCloud(i))
        this.audition()
      }.width('100%')
      if(this.custom){
        TextInput({placeholder:'本地域支持的 Flash 音色 ID',text:this.code}).fontSize(15).maxLength(128)
          .enableAutoFill(false).onChange((s:string)=>{
            if(s===this.code)return
            const revoke=this.p.enabled || this.verified
            this.invalidate()
            this.code=s
            if(revoke)this.persist()
          })
      }
      Row({space:10}){
        Text('千问不可用时，后续语句用本地语音').fontColor(ink).fontSize(15).layoutWeight(1)
        Toggle({type:ToggleType.Switch,isOn:this.p.fallback}).selectedColor(blue)
          .accessibilityText('千问不可用时，后续语句用本地语音')
          .onChange((v:boolean)=>{this.p.fallback=v;this.persist()})
      }.width('100%')
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
  @Builder
  localSettings(){
    Column({space:10}){
      Row(){
        Text('本机音色').fontSize(16).fontColor(ink)
        Blank()
        this.audition()
        Button('刷新').height(34).fontSize(14).backgroundColor(soft).fontColor(blue).onClick(()=>this.refresh())
      }.width('100%')
      if(this.voiceHint){Text(this.voiceHint).fontSize(14).fontColor(muted)}
      ForEach(this.voices,(voice:LocalVoice)=>{
        Row({space:8}){
          Text(voice.name).fontColor(ink).fontSize(15).layoutWeight(1)
          if(voice.installed){
            Text('已安装').fontColor(muted).fontSize(13)
            Button(this.p.localVoice===voice.id?'已选':'选择').fontSize(14).height(34)
              .backgroundColor(this.p.localVoice===voice.id?blue:soft)
              .fontColor(this.p.localVoice===voice.id?'#FFFFFF':blue)
              .onClick(()=>{if(voice.id!==this.p.localVoice){this.stopTest();this.error='';this.note='';this.p.localVoice=voice.id
                this.verified=this.p.testedLocal===this.p.profile()
                this.p.verified=this.p.enabled || this.verified?this.p.profile():''
                this.persist()}})
          }else if(voice.status==='GA'){
            Button('联网下载').height(34).fontSize(14).backgroundColor(soft).fontColor(blue).onClick(()=>this.install(voice))
          }else{Text('暂不可用').fontSize(14).fontColor(muted)}
        }.width('100%')
      },(v:LocalVoice)=>v.id+'-'+v.status)
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
  build(){
    Column({space:14}){
      Row(){
        Text('语音输出').fontSize(26).fontWeight(FontWeight.Bold).fontColor(ink)
        Blank()
        if(this.p.enabled || !this.requirement()){
          Toggle({type:ToggleType.Switch,isOn:this.p.enabled}).selectedColor(blue)
            .accessibilityText('语音输出').onChange((v:boolean)=>this.toggle(v))
        }else{
          Stack(){
            Toggle({type:ToggleType.Switch,isOn:false}).hitTestBehavior(HitTestMode.None).focusable(false)
          }.focusable(true).accessibilityText('开启语音输出，'+this.requirement()).onClick(()=>this.toggle(true))
        }
      }.width('100%')
      Text(this.error || (this.testing?'正在试听，可点击取消':this.note))
        .fontSize(14).constraintSize({minHeight:20}).fontColor(this.error?errorColor:blue)
      Segments({title:'语音引擎',labels:['千问云端','鸿蒙离线'],selected:this.p.local?1:0,
        choose:(i:number)=>this.changeEngine(i===1)})
      Text(this.p.local?'AI 合成语音 · 本机朗读无需联网，下载音色需联网。桌面操控仍需联网。':'AI 合成语音 · 试听发送固定短句，开启后将待朗读文字发送至所选地域的阿里云，可能跨境处理。试听和朗读均按账号计费。')
        .fontSize(13).lineHeight(20).fontColor(muted)
      if(this.p.local){this.localSettings()}else{this.cloudSettings()}
      Divider().color('#DFE6EF')
      Text('朗读内容').fontSize(16).fontColor(ink).fontWeight(FontWeight.Medium)
      Segments({title:'朗读内容',labels:['全部朗读','仅最终结果'],selected:this.p.finalOnly?1:0,
        choose:(i:number)=>{this.p.finalOnly=i===1;this.persist()}})
      Divider().color('#DFE6EF')
      Row({space:12}){
        Column({space:5}){
          Text('保护隐私内容').fontSize(16).fontColor(ink)
          Text(this.p.local?'关闭后，鸿蒙会在本机朗读回复原文，包括隐私内容。':
            '关闭后，回复原文可能包含个人信息，将发送到阿里云合成语音并计费。')
            .fontSize(13).lineHeight(19).fontColor(muted)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if(!this.p.local && this.p.protectCloud){
          Stack(){
            Toggle({type:ToggleType.Switch,isOn:true}).selectedColor(blue).hitTestBehavior(HitTestMode.None).focusable(false)
          }.focusable(true).accessibilityText('保护隐私内容，已开启，点击申请关闭').onClick(()=>{this.confirmOriginal=!this.confirmOriginal})
        }else{
          Toggle({type:ToggleType.Switch,isOn:this.p.protectedText()}).selectedColor(blue)
            .accessibilityText('保护隐私内容').onChange((v:boolean)=>{
              if(this.p.local)this.p.protectLocal=v
              else this.p.protectCloud=v
              this.persist()
            })
        }
      }.width('100%')
      if(this.confirmOriginal && !this.p.local && this.p.protectCloud){
        Row({space:10}){
          Button('取消').height(36).fontSize(14).backgroundColor(soft).fontColor(ink)
            .onClick(()=>{this.confirmOriginal=false})
          Button('同意将原文发送到阿里云').height(36).fontSize(14).backgroundColor(blue)
            .onClick(()=>{this.p.protectCloud=false;this.confirmOriginal=false;this.persist()})
        }
      }
      Divider().color('#DFE6EF')
      Row({space:8}){
        Text('语速').fontSize(15).fontColor(ink)
        Slider({value:this.p.speed,min:0.5,max:2,step:0.1}).layoutWeight(1).selectedColor(blue)
          .onChange((v:number,mode:SliderChangeMode)=>{this.p.speed=v;if(mode!==SliderChangeMode.Moving && mode!==SliderChangeMode.Begin)this.persist()})
        Text(this.p.speed.toFixed(1)+'×').fontColor(muted).width(50)
      }.width('100%')
      Row({space:8}){
        Text('音量').fontSize(15).fontColor(ink)
        Slider({value:this.p.volume,min:1,max:100,step:1}).layoutWeight(1).selectedColor(blue)
          .onChange((v:number,mode:SliderChangeMode)=>{this.p.volume=v;if(mode!==SliderChangeMode.Moving && mode!==SliderChangeMode.Begin)this.persist()})
        Text(String(this.p.volume)+'%').fontColor(muted).width(50)
      }.width('100%')
      if(!this.p.local){Text(this.stats).fontSize(13).lineHeight(20).fontColor(muted)}
    }.width('100%').constraintSize({maxWidth:540}).alignItems(HorizontalAlign.Start).padding({top:12,bottom:32,left:10,right:10})
  }
}
