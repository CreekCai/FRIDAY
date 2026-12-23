// Read-only meter. See Freefall src/usage.rs and src/bar/usage.rs (MIT).
// Neither the response nor the account identifier is passed to ArkWeb or logs.
import { SkyAuthStore } from './SkyAuthStore'

interface LimitWindow {
  used_percent?:number
  reset_at?:number
  limit_window_seconds?:number
  is_trial?:boolean
}
interface RateLimit {
  primary_window?:LimitWindow
  secondary_window?:LimitWindow
  limit_reached?:boolean
}
interface Credits {balance?:number|string}
interface UsageResponse {
  skydive_rate_limit?:RateLimit
  rate_limit?:RateLimit
  credits?:Credits
}
interface Reading {
  slot:number
  title:string
  used:number
  reset:number
}
interface Cursor {
  slot:number
  reset:number
  levels:number
}
interface Reminders {
  account:string
  enabled:number
  cursors:Cursor[]
  reached:boolean
}

export const alertLevels:number[]=[50,80,95,100]
const minute=60000
const resetTolerance=300
const reachedText='Skydive 用量已达上限，请稍后刷新用量'

function pad(value:number):string{return String(value).padStart(2,'0')}
function stamp(ms:number):string {
  const d=new Date(ms)
  return d.getFullYear()+'-'+pad(d.getMonth()+1)+'-'+pad(d.getDate())+' '+pad(d.getHours())+':'+pad(d.getMinutes())
}
function cycle(seconds:number):string {
  if(seconds<=0 || !Number.isSafeInteger(seconds))return '周期无法读取'
  if(seconds%86400===0)return (seconds/86400)+' 天'
  if(seconds%3600===0)return (seconds/3600)+' 小时'
  if(seconds%60===0)return (seconds/60)+' 分钟'
  return seconds+' 秒'
}
function parseWindow(w:LimitWindow|undefined,slot:number):Reading|undefined {
  const used=w?.used_percent
  if(!w || typeof used!=='number' || !Number.isFinite(used) || used<0)return undefined
  const reset=w.reset_at??0
  return {
    slot:slot,title:(w.is_trial===true?'试用 · ':'')+cycle(w.limit_window_seconds??0),
    used:Math.min(100,used),reset:Number.isSafeInteger(reset) && reset>0 && reset<=253402300799?reset:0
  }
}
function balance(value:number|string|undefined):string {
  if(typeof value==='string' && /^[0-9]+(\.[0-9]+)?$/.test(value.trim()))value=Number(value.trim())
  return typeof value==='number' && Number.isFinite(value) && value>=0?'账户点数余额 '+value:''
}
function validMask(mask:number):boolean {return Number.isInteger(mask) && mask>=0 && mask<=15}

// Only formatted, non-identifying values reach the account page.
export class UsageView {
  status:string='尚未刷新'
  detail:string=''
  checked:string=''
  warning:string=''
  enabled:number=0
  busy:boolean=false
  failed:boolean=false
}

export class SkyUsage {
  private reminders:Reminders
  private current:UsageView=new UsageView()
  private next:number=0
  private holdUntil:number=0
  private slowUntil:number=0
  private checkAfterLogin:boolean=false

  constructor(account:string) {
    this.reminders={account:account,enabled:0,cursors:[],reached:false}
    // An account-less grant can be checked explicitly, but never inherits
    // another sign-in's polling preferences.
    if(!account)return
    try {
      const saved=SkyAuthStore.loadReminders()
      if(!saved)return
      const r=JSON.parse(saved) as Reminders
      if(r.account!==account || !validMask(r.enabled) || !Array.isArray(r.cursors) ||
        r.cursors.length>4 || typeof r.reached!=='boolean')return
      for(const c of r.cursors){
        if(!Number.isInteger(c.slot) || c.slot<0 || c.slot>3 || !Number.isSafeInteger(c.reset) ||
          c.reset<0 || !validMask(c.levels))return
      }
      this.reminders=r
    }catch{this.current.warning='未能读取提醒设置，自动提醒已关闭'}
  }

  view():UsageView {
    const v=new UsageView()
    v.status=this.current.status
    v.detail=this.current.detail
    v.checked=this.current.checked
    v.warning=this.current.warning
    v.enabled=this.reminders.enabled
    v.busy=this.current.busy
    v.failed=this.current.failed
    return v
  }
  private save():boolean {
    try {
      if(!this.reminders.account)throw new Error('identity')
      SkyAuthStore.saveReminders(JSON.stringify(this.reminders))
      this.current.warning=''
      return true
    }catch{this.current.warning='提醒设置未能保存，请解锁设备后重试';return false}
  }
  toggle(index:number):void {
    if(!Number.isInteger(index) || index<0 || index>=alertLevels.length)return
    const previous=this.reminders.enabled
    this.reminders.enabled^=1<<index
    if(!this.save())this.reminders.enabled=previous
  }
  hold():string{return Date.now()<this.holdUntil?reachedText:''}
  refused():void {
    this.holdUntil=Date.now()+minute
    this.current.status=reachedText
    this.current.failed=true
    this.current.detail=''
    this.current.checked=''
    this.checkAfterLogin=true
    this.next=Number.MAX_SAFE_INTEGER
  }
  // Only a new, successful user-initiated handshake can clear this state.
  connected():void {
    if(!this.checkAfterLogin)return
    this.holdUntil=0
    this.checkAfterLogin=false
    this.current.status='已连接，请刷新用量'
    this.current.failed=false
    this.current.detail=''
    this.next=Date.now()
  }
  due():boolean {
    return this.reminders.enabled!==0 && !this.current.busy && Date.now()>=this.next
  }
  begin(manual:boolean):boolean {
    if(this.current.busy || (!manual && !this.due()) || Date.now()<this.slowUntil)return false
    this.current.busy=true
    return true
  }
  cancel():void {this.current.busy=false}
  // No automatic retry on a refused, malformed or failed check. The account
  // page can still request another reading. A usage GET never logs the user out.
  fail(status:number):string {
    this.current.busy=false
    this.current.failed=true
    this.current.checked=stamp(Date.now())
    this.current.detail=''
    this.current.status='无法读取'+(status===401?' · 登录凭据已过期，请连接后再试':
      status===403?' · 账户未获允许':status===429?' · 请求频繁，请稍后刷新':
      status===200?' · 服务未报告用量':' · 请检查网络或稍后重试')
    this.next=Number.MAX_SAFE_INTEGER
    this.checkAfterLogin=status===401
    if(status===429)this.slowUntil=Date.now()+minute
    return ''
  }
  private observe(readings:Reading[],reached:boolean,shared:boolean):string {
    const r=this.reminders
    if(!r.enabled)return ''
    const before=JSON.stringify(r)
    let notice=''
    let highest=0
    for(const w of readings){
      let c=r.cursors.find((old:Cursor)=>old.slot===w.slot)
      if(!c){
        c={slot:w.slot,reset:w.reset,levels:0}
        r.cursors.push(c)
      }
      // Keep one cursor per service window. A missing date, a small correction
      // to the reset time, or a reconnect must not rearm prior notifications.
      if(w.reset && (!c.reset || w.reset>c.reset+resetTolerance)){
        if(c.reset)c.levels=0
        c.reset=w.reset
      }
      if(!w.reset && c.reset && Date.now()>=c.reset*1000){c.reset=0;c.levels=0}
      if(!w.reset && !c.reset && w.used===0)c.levels=0
      for(let i=0;i<alertLevels.length;i++){
        const bit=1<<i
        if(w.used<alertLevels[i] || !(r.enabled&bit) || (c.levels&bit))continue
        c.levels|=bit
        if(alertLevels[i]>highest){
          highest=alertLevels[i]
          notice=(shared?'账户通用额度':'Skydive')+' · '+w.title+' · 已用 '+w.used+'%'
        }
      }
    }
    if(reached && !r.reached && (r.enabled&8))notice=shared?'账户通用额度已达上限':reachedText
    // A window can hit 100 before limit_reached arrives in the next poll.
    if(r.reached && reached)notice=''
    r.reached=reached || readings.some((w:Reading)=>w.used===100)
    if(before!==JSON.stringify(r))this.save()
    return notice
  }
  finish(raw:string):string {
    let data:UsageResponse
    try {data=JSON.parse(raw) as UsageResponse}catch{return this.fail(200)}
    const own=data?.skydive_rate_limit
    const limits=own??data?.rate_limit
    if(!limits)return this.fail(200)
    const shared=own===undefined || own===null
    const start=shared?2:0
    const a=parseWindow(limits.primary_window,start)
    const b=parseWindow(limits.secondary_window,start+1)
    const readings:Reading[]=[]
    if(a)readings.push(a)
    if(b)readings.push(b)
    const reached=limits.limit_reached===true
    if(!readings.length && !reached)return this.fail(200)
    const now=Date.now()
    this.current.busy=false
    this.current.failed=reached
    this.current.checked=stamp(now)
    this.current.status=(shared?'账户通用额度（未单列 Skydive）':'Skydive 额度')+(reached?' · 已达上限':'')
    const parts:string[]=[]
    let until=now+minute
    for(const w of readings){
      const remaining=Number((100-w.used).toFixed(8))
      parts.push(w.title+' · 已用 '+w.used+'% · 剩余 '+remaining+'%\n重置时间 '+(w.reset?stamp(w.reset*1000):'无法读取'))
      if(w.reset)until=Math.min(until,w.reset*1000)
    }
    if(!readings.length){
      parts.push('使用比例无法读取')
      for(const w of [limits.primary_window,limits.secondary_window]){
        const reset=w?.reset_at??0
        if(Number.isSafeInteger(reset) && reset>0 && reset<=253402300799){
          parts.push(cycle(w?.limit_window_seconds??0)+' · 重置时间 '+stamp(reset*1000))
          until=Math.min(until,reset*1000)
        }
      }
      if(parts.length===1)parts.push('重置时间无法读取')
    }
    const credits=balance(data.credits?.balance)
    if(credits)parts.push(credits)
    this.current.detail=parts.join('\n')
    // A short-lived block only for an explicit, current Skydive refusal.
    // Shared quotas or rounded percentages cannot prove access was denied.
    this.holdUntil=reached && !shared?until:0
    this.checkAfterLogin=reached
    this.next=reached?Number.MAX_SAFE_INTEGER:now+minute
    return this.observe(readings,reached,shared)
  }
}
