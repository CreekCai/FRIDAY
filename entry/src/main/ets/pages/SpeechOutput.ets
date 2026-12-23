import { common } from '@kit.AbilityKit'
import { QwenTtsClient, HarmonyLocalTtsClient } from './SpeechEngines'
import { SpeechKey, SpeechPreferences } from './SpeechSettings'

export interface SpeechLine {
  turn:number
  task:number
  seq:number
  at:number
  final:boolean
  original?:string
  notice?:boolean
  whole?:boolean
  text:string
}
interface Sentence {
  substitute?:boolean
  privateText?:boolean
  task?:number
  text:string
  at:number
  final:boolean
}

function identity(text:string):string {
  return text.replace(/[\s。.!！?？；;，,]+/g,'')
}

// Fail closed for raw excerpts, structured data, identifiers and common secrets.
// Only the short visible text1 summary is eligible in the first place.
export function readable(text:string):boolean {
  if(!text.trim() || text.length>2500)return false
  const compact=text.normalize('NFKC').replace(/[\s\u200b-\u200f\ufeff]/g,'')
  if(/[<>{}\[\]@\/\\\x60|=$%#&“”「」『』"'：:]/.test(compact))return false
  if(/密码|口令|密钥|密文|验证码|校验码|动态码|授权码|令牌|凭据|私钥|助记词|银行卡|支付|身份证|护照|手机号|电话|住址|地址|邮箱|账户|账号|帐号|收款|转账|屏幕上|屏幕内容|原文|剪贴板|输入内容|推理过程|内部参数|隐私|敏感|保密|机密/.test(compact))return false
  if(/password|passcode|credential|passwd|secret|token|auth|api[-_]?key|bearer|sk[-_]|cookie|privatekey|pin码|otp|https?|www\.|\.com\b|computer\.|reasoning|clipboard/i.test(compact))return false
  if(/解锁码|安全码|提取码|识别码|激活码|密保|病历|诊断|病情|病人|患者|健康|财务|工资|薪资|余额|卡号|合同|客户|姓名|联系人|收件人|发件人|人名|个人信息|身份证明|屏幕显示|画面中|屏幕中|聊天记录|邮件正文|短信内容|文档内容|文件内容|付款|收据|发票|订单号|快递单|登录名|用户名|串号|序列号|身份证号/.test(compact))return false
  if(/unlockcode|verificationcode|accesscode|passphrase|patient|diagnosis|medical|contract|customer|accountnumber|bankcard|creditcard|email|address|phone|screenreads|screendisplays|username|private|confidential|内部推理|银行卡号/i.test(compact))return false
  if(/[0-9]{4}|[零一二三四五六七八九〇]{4}/.test(compact.replace(/[.()_-]/g,'')) ||
    /[a-z0-9_-]{20,}/i.test(text.normalize('NFKC')))return false
  return true
}
function parts(text:string,flush:boolean):string[] {
  const out:string[]=[]
  let start=0
  for(let n=0;n<text.length;n++){
    const c=text[n]
    if(!'。！？!?；;\n'.includes(c) && !(c==='.' && (n+1===text.length || /\s/.test(text[n+1]))) &&
      !(n-start>=60 && '，,、 '.includes(c)) && n-start<149)continue
    if(/[\ud800-\udbff]/.test(c))continue
    while(n+1<text.length && '。！？!?…'.includes(text[n+1]))n++
    out.push(text.slice(start,n+1).trim())
    start=n+1
  }
  if(flush && text.slice(start).trim())out.push(text.slice(start).trim())
  return out
}

export class SpeechOutput {
  prefs:SpeechPreferences=new SpeechPreferences()
  playing:boolean=false
  // A drained reply stays collapsed across status ticks and late label updates.
  // Do not reset this when close() releases the final playback session.
  private drained:boolean=false
  replyFinished():boolean{return this.drained}
  muted:boolean=false
  warning:string=''
  changed:()=>void=()=>{}
  echo:(active:boolean)=>void=()=>{}
  metric:(step:string,code:number,ms:number)=>void=()=>{}
  private cloud:QwenTtsClient=new QwenTtsClient()
  private local:HarmonyLocalTtsClient=new HarmonyLocalTtsClient()
  private session:number=-1
  private turn:number=0
  private task:number=0
  private latest:number=0
  private generation:number=0
  private timer:number=-1
  private warningTimer:number=-1
  private queue:Sentence[]=[]
  private sent:Set<string>=new Set()
  // sent includes cancelled and muted sentences. Only successful playback
  // should remove a sentence from a cumulative on-screen reply.
  private played:Set<string>=new Set()
  // The screen snapshot also contains progress that final-only users never
  // hear. Track the result separately as soon as its tagged event arrives.
  private finalReply:string=''
  completed:()=>void=()=>{}
  unread(reply:string):string{
    const display=this.prefs.finalOnly && this.finalReply?this.finalReply:reply
    if(!this.played.size)return display
    const visible:string[]=[]
    for(const line of display.split('\n')){
      let start=0
      let rest=''
      for(const phrase of parts(line,true)){
        if(!phrase)continue
        const end=line.indexOf(phrase,start)+phrase.length
        if(!this.played.has(phrase))rest+=line.slice(start,end)
        start=end
      }
      if(rest.trim())visible.push(rest.trim())
    }
    return visible.join('\n')
  }
  private running:boolean=false
  private previewing:boolean=false
  private result:boolean=false
  private offline:boolean=false
  private fallbackActive:boolean=false
  private failed:boolean=false
  private notified:boolean=false
  private currentStart:number=0
  private since:number=0
  private cold:boolean=true
  private log(step:string,at:number):void {
    // 1/2 = remote/local, negative = first request on a cold engine.
    this.metric(step,(this.offline?2:1)*(this.cold?-1:1),Math.max(0,Date.now()-at))
  }
  private sound(value:boolean):void {
    if(this.playing===value)return
    this.echo(value)
    this.playing=value
    this.changed()
  }
  private failure(message:string,at:number):void{
    const kind=message.includes('超时')?'ttsTimeout':message.includes('受限')?'ttsRateLimit':
      /密钥|鉴权|Key|地域|空间/.test(message)?'ttsConfigError':
      /连接|网络|发送|接收/.test(message)?'ttsNetworkError':
      /音色|本机|离线/.test(message)?'ttsVoiceError':
      /播放|格式|缓冲/.test(message)?'ttsOutputError':'ttsFailed'
    this.log(kind,at)
  }
  private idle:Array<()=>void>=[]
  remainingTurn(id:number):number {
    return this.session===id && !this.muted && !this.failed && this.prefs.enabled?this.turn:0
  }
  whenIdle():Promise<void>{
    if(!this.running && this.timer===-1 && !this.queue.length)return Promise.resolve()
    return new Promise<void>((resolve)=>{this.idle.push(resolve)})
  }
  private settled():void{
    const done=this.idle
    this.idle=[]
    done.forEach((resolve:()=>void)=>resolve())
  }
  private cancel():void {
    this.generation++
    this.previewing=false
    clearTimeout(this.timer)
    this.timer=-1
    this.queue=[]
    if(this.running)this.log('ttsCancel',this.currentStart)
    this.running=false
    this.cloud.stop()
    this.local.stop()
    this.cold=true
    this.sound(false)
    this.settled()
  }
  interrupt():void {
    this.cancel()
    clearTimeout(this.warningTimer)
    this.session=-1
    this.task=0
    this.turn=0
    this.sent.clear()
    this.played.clear()
    this.finalReply=''
    this.warning=''
    this.changed()
  }
  close():void {
    this.interrupt()
    this.muted=false
    this.notified=false
    this.fallbackActive=false
    this.failed=false
    this.latest=0
  }
  startSession(ctx:common.UIAbilityContext):boolean {
    this.close()
    this.drained=false
    return this.prefs.load(ctx)
  }
  toggleMute():void {
    this.muted=!this.muted
    if(this.muted)this.suspend()
    else this.since=Date.now()
    this.changed()
  }
  suspend():void{
    for(const p of this.queue)this.sent.add(identity(p.text))
    this.cancel()
  }
  // In-session controls never display credentials. A switch is always an
  // explicit user action and only applies to lines received after the tap.
  changeEngine():void {
    if(!this.prefs.canSwitch())return
    this.suspend()
    this.since=Date.now()
    this.prefs.local=!this.prefs.local
    this.prefs.verified=this.prefs.profile()
    clearTimeout(this.warningTimer)
    this.warning=''
    this.notified=false
    if(!this.prefs.save()){
      this.alert('切换未保存，请检查本机存储')
      return
    }
    this.fallbackActive=false
    this.offline=this.prefs.local
    this.failed=false
    if(!this.muted && this.session!==-1)this.warm(this.generation)
    this.changed()
  }
  begin(id:number,turn:number):void {
    if(!this.prefs.enabled || !this.prefs.validated() || turn<1)return
    if(this.session===id && this.turn===turn)return
    this.interrupt()
    this.session=id
    this.turn=turn
    this.drained=false
    this.latest=0
    this.result=false
    this.since=0
    this.offline=this.prefs.local || this.fallbackActive
    this.failed=false
    if(this.muted)return
    const gen=this.generation
    this.warm(gen)
  }
  private async warm(gen:number):Promise<void> {
    try{
      if(this.offline)await this.local.warm(this.prefs.config(true))
      else{
        const key=SpeechKey.get(this.prefs.region)
        if(!key)throw new Error('未配置千问密钥')
        await this.cloud.warm(this.prefs.config(false),key)
      }
      if(gen===this.generation)this.cold=false
    }catch{
      // No billing retry loop. A real sentence gets one attempt.
    }
  }
  private alert(message:string):void{
    if(this.notified)return
    this.notified=true
    this.warning=message
    this.changed()
    clearTimeout(this.warningTimer)
    this.warningTimer=setTimeout(()=>{
      this.warning=''
      this.changed()
    },4200)
  }
  private async synthesize(item:Sentence,gen:number):Promise<void>{
    const local=this.offline
    const cfg=this.prefs.config(local)
    const key=local?'':SpeechKey.get(cfg.region)
    if(!local && !key)throw new Error('请先配置本地域的 API Key')
    const playing=():void=>{
      if(gen!==this.generation)return
      this.log('ttsPlaying',item.at)
      this.sound(true)
    }
    const timing=(stage:string):void=>{
      if(gen!==this.generation)return
      if(stage==='request'){
        this.log('ttsRequest',item.at)
        if(!local)this.prefs.recordRequest(item.text.length)
      }
      if(stage==='first')this.log('ttsFirst',item.at)
      if(stage==='write')this.log('ttsWritten',item.at)
    }
    if(local){
      this.local.timing=timing
      await this.local.speak(item.text,cfg,playing)
    }else{
      this.cloud.timing=timing
      await this.cloud.speak(item.text,cfg,playing,key)
    }
  }
  stopPreview():void{
    // A shortcut may already have opened a new session behind the settings page.
    if(this.previewing)this.close()
  }
  async preview():Promise<string> {
    this.close()
    this.previewing=true
    const gen=this.generation
    this.offline=this.prefs.local
    this.currentStart=Date.now()
    this.running=true
    const english=this.offline && this.prefs.localVoice==='8'
    const item:Sentence={text:english?'Hello, this is Friday. Voice test complete.':'你好，我是 Friday。语音测试完成。',at:this.currentStart,final:true}
    this.log('ttsReceived',item.at)
    this.log('ttsQueued',item.at)
    try{
      await this.synthesize(item,gen)
      if(gen!==this.generation)return '已取消试听'
      this.log('ttsDone',item.at)
      this.prefs.verified=this.prefs.profile()
      if(this.prefs.local)this.prefs.testedLocal=this.prefs.verified
      else this.prefs.testedCloud=this.prefs.verified
      return ''
    }catch(e){
      if(gen!==this.generation)return '已取消试听'
      this.failure((e as Error).message,item.at)
      return (e as Error).message
    }finally{
      if(gen===this.generation){this.running=false;this.cancel()}
    }
  }

  accept(id:number,turn:number,events:SpeechLine[]):void {
    if(id!==this.session || turn!==this.turn || !this.prefs.enabled || this.failed)return
    for(const e of events){
      if(!e || e.turn!==turn || !Number.isSafeInteger(e.task) || e.task<1 || e.task<this.task ||
        !Number.isSafeInteger(e.seq) || e.seq<=this.latest || typeof e.final!=='boolean' ||
        typeof e.text!=='string' || !Number.isSafeInteger(e.at))continue
      this.latest=e.seq
      if(e.task>this.task){
        this.task=e.task
        this.drained=false
        this.sent.clear()
        this.played.clear()
        this.finalReply=''
        this.result=false
      }
      const original=typeof e.original==='string'?e.original:''
      const raw=original || e.text
      if(e.at<this.since || raw.length>2500 || this.result && !e.final)continue
      if(this.prefs.finalOnly && e.final && !e.notice && raw.trim()){
        const next=raw.trim()
        if(!this.finalReply || next.startsWith(this.finalReply))this.finalReply=next
        else if(!this.finalReply.endsWith('\n'+next) && this.finalReply!==next){
          this.finalReply=(this.finalReply+'\n'+next).slice(-6000)
        }
      }
      const privateText=!!original || !readable(raw)
      const protect=this.prefs.protectedText(this.offline)
      const message=privateText && protect?(e.notice?'另有内容，请在屏幕上查看。':''):raw
      if(!message.trim())continue
      if(e.final && !e.notice)this.result=true
      if(!e.final && this.prefs.finalOnly)continue
      this.log('ttsReceived',e.at)
      const phrases=parts(message,e.final || e.whole===true)
      if(!phrases.length)continue
      const incoming:Sentence[]=[]
      for(const phrase of phrases){
        const normalized=identity(phrase)
        if(!normalized || this.sent.has(normalized))continue
        if(this.muted){this.sent.add(normalized);continue}
        if(this.queue.some((p:Sentence)=>p.task===e.task && identity(p.text)===normalized) ||
          incoming.some((p:Sentence)=>identity(p.text)===normalized))continue
        incoming.push({task:e.task,substitute:privateText && protect,privateText:privateText && !protect,text:phrase,at:e.at,final:e.final})
      }
      if(!incoming.length)continue
      // A final reply must wait behind every accepted progress sentence.
      this.drained=false
      this.queue.push(...incoming)
      this.log('ttsQueued',e.at)
    }
    if(!this.running && this.queue.length && this.timer===-1){
      const gen=this.generation
      this.timer=setTimeout(()=>{
        if(gen!==this.generation)return
        this.timer=-1
        this.drain(gen)
      },35)
    }
  }
  private async drain(gen:number):Promise<void> {
    this.running=true
    while(gen===this.generation && this.queue.length>0){
      const item=this.queue.shift()
      if(!item || (item.privateText && this.prefs.protectedText(this.offline)))continue
      if(item.task===this.task)this.sent.add(identity(item.text))
      this.currentStart=item.at
      try{
        await this.synthesize(item,gen)
        if(gen!==this.generation)return
        if(item.task===this.task){
          if(!item.substitute)this.played.add(item.text)
          this.drained=this.queue.length===0
          this.completed()
        }
        this.log('ttsDone',item.at)
        this.cold=false
      }catch(e){
        if(gen!==this.generation)return
        this.failure((e as Error).message,item.at)
        if(!this.offline && this.prefs.fallback){
          this.cloud.stop()
          this.offline=true
          this.fallbackActive=true
          this.cold=true
          this.alert('千问不可用，后续改用本地语音')
        }else{
          this.failed=true
          this.alert((e as Error).message+' · 请查看文字')
          this.running=false
          this.cancel()
          return
        }
      }finally{
        if(gen===this.generation)this.sound(false)
      }
    }
    if(gen===this.generation){this.running=false;this.settled()}
  }
}
