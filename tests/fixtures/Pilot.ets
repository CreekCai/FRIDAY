import { commonEventManager as events } from '@kit.BasicServicesKit'
import { window, display } from '@kit.ArkUI'
import clock from '@ohos.systemDateTime'
import screenLock from '@ohos.screenLock'
import probe from 'libprobe.so'
function now():number {return clock.getUptime(clock.TimeType.STARTUP,true)/1000000}
const paper='com.creekcai.freefallpaper'
export class Pilot {
  private peer?:events.CommonEventSubscriber
  private sid:number=0
  private step:number=0
  private state:string=''
  private deadline:number=0
  private expires:number=0
  private due:number=0
  private timer:number=-1
  private target:number=-1
  private screen:number=-1
  private action:number=0
  private modes:number[]=[]
  private names:string[]=['单击','滚动','','中文插入']
  private mode:number=0
  private own:boolean=false
  private validCapture():boolean {
    const info=probe.captureInfo()
    return info[0]===1 && info[1]===0 && info[2]===0
  }
  private win:window.Window
  private js:(operation:string)=>Promise<string>
  private info:(message:string,code:number)=>void
  private exit:(message:string)=>void
  constructor(win:window.Window,js:(operation:string)=>Promise<string>,
    info:(message:string,code:number)=>void,exit:(message:string)=>void){
    this.win=win
    this.js=js
    this.info=info
    this.exit=exit
  }
  private send(data:string):void {
    const sid=this.sid
    events.publish(paper+'.TRIAL',{bundleName:paper,data:data},(err)=>{
      if(this.sid===sid && sid && err && err.code)this.fail('练习纸通信失败')
    })
  }
  stop():void {
    const sid=this.sid
    if(!sid)return
    this.sid=0
    clearInterval(this.timer)
    if(this.own){
      const rc=probe.cancel()
      this.info(rc===0?'已撤销输入授权':'请检查系统授权',rc)
    }
    try {this.send(sid+'|5|0')} catch {}
    try {if(this.peer) events.unsubscribe(this.peer)} catch {}
  }
  private fail(reason:string):void {
    if(!this.sid)return
    if(this.step)this.js('done(false)').catch(()=>{})
    this.stop()
    this.exit(reason)
  }
  async run():Promise<void>{
    this.sid=Math.floor(now()*1000)+1
    try{
      const sub=await events.createSubscriber({events:['com.creekcai.friday.RECEIPT'],publisherBundleName:paper})
      if(!this.sid)return
      this.peer=sub
      events.subscribe(sub,(err,data)=>{
        if(!this.sid)return
        if(err && err.code){this.fail('练习纸连接异常');return}
        this.receive(data.data??'').catch(()=>this.fail('练习纸复核异常'))
      })
      if(!this.validCapture()){this.fail('共享已停止');return}
      const rc=probe.request()
      if(rc!==0){this.info('输入授权申请失败',rc);this.fail('无法获取输入授权');return}
      this.own=true
      this.state='auth'
      this.expires=now()+90000
      this.deadline=now()+22000
      this.info('请在系统弹窗中允许输入',0)
      this.timer=setInterval(()=>{try{this.tick()}catch{this.fail('授权检查异常')}},80)
    }catch{this.fail('输入会话启动失败')}
  }
  private tick():void {
    if(!this.sid)return
    if(now()>=this.expires || now()>=this.deadline){this.fail(this.state==='paper'?'未收到练习纸确认，请打开 0.5.2 版':this.state==='auth'?'系统授权超时':this.state==='idle'?'等待云端指令超时':'操作确认超时');return}
    if(!this.validCapture()){this.fail('共享中断');return}
    const cb=probe.callback()
    if(this.state==='auth'){
      if(cb===-1||cb===1)return
      this.info(cb===2?'系统同意':'系统拒绝',cb)
      if(cb!==2 || probe.query()!==2){this.fail('未授权，已停止');return}
      this.state='paper'
      this.deadline=now()+20000
      this.send(this.sid+'|5|1')
      this.info('请在练习纸同意本轮操作，鼠标停在白色区域',0)
      return
    }
    if(cb!==2 || probe.query()!==2){this.fail('授权已变化');return}
    if(this.state!=='paper' && this.win.isFocused()){this.fail('目标已变');return}
    if(this.state==='wait' && now()>=this.due){
      if(this.target<=0 || now()>this.due+250){this.fail('练习纸未及时准备');return}
      this.state='proof'
      this.send([this.step,2,this.mode,this.due].join('|'))
    }
  }
  async poll():Promise<void>{
    if(!this.sid || this.state!=='idle')return
    this.state='fetch'
    const n=Number(await this.js('take()'))
    if(!this.sid)return
    this.state='idle'
    if(n===0)return
    if(![1,2,3,4].includes(n)){this.fail('云端操作已过期');return}
    this.action=n
    this.mode=n===1?0:n===4?3:1
    if(this.modes.includes(this.mode)){this.fail('重复操作被阻止');return}
    this.modes.push(this.mode)
    this.step=Math.floor(now()*1000)+1
    this.due=now()+1800
    this.deadline=this.due+450
    this.state='wait'
    this.target=-1
    this.info('收到云端指令 · '+this.names[this.mode],0)
    this.send([this.step,1,this.mode,this.due,this.sid].join('|'))
  }
  private async receive(raw:string):Promise<void>{
    const f=raw.split('|').map((v:string)=>Number(v))
    if(f[0]===this.sid && f[1]===5){
      if(f[2]!==1){this.fail('练习纸已停止');return}
      if(this.state!=='paper')return
      this.state='sending'
      if(this.win.isFocused() || !this.validCapture() || probe.query()!==2){this.fail('请保持练习纸在前台');return}
      const ok=await this.js('pilot()')
      if(!this.sid)return
      if(ok!=='yes'){this.fail('云端尚未收到共享画面');return}
      this.state='idle'
      this.deadline=this.expires
      this.info('任务已提交，等待云端决定下一步',0)
      return
    }
    if(!this.step || f[0]!==this.step)return
    if(f[1]===0){this.info('练习纸拒绝执行',f[2]);this.fail('练习纸检查未通过');return}
    if(f[1]===3 && this.state==='wait' && this.target<0){
      this.target=f[2];this.screen=f[3];return
    }
    if(f[1]===2 && f.length===5 && this.state==='result'){
      if(f[2]!==1 || (this.mode===3 && f[3]!==20)){this.info('未匹配 · '+this.names[this.mode],f[4]);this.fail('实际结果未匹配');return}
      this.state='ack'
      this.step=0
      this.info('练习纸核实 · '+this.names[this.mode],1)
      await this.js('done(true)')
      if(!this.sid)return
      if(this.modes.length===3){this.stop();this.exit('三步均已核实');return}
      this.deadline=this.expires
      this.state='idle'
      return
    }
    if(f[1]!==1 || f.length!==7 || this.state!=='proof')return
    this.state='verify'
    const ds=await display.getAllDisplays()
    const locked=await screenLock.isScreenLocked()
    if(!this.sid)return
    const active=await this.js('take()')
    if(!this.sid)return
    const t=now()
    if(Number(active)!==this.action || locked!==false || ds.length!==1 || ds[0].id!==f[3] ||
      f[2]!==this.target || f[3]!==this.screen || f[2]===this.win.getWindowProperties().id ||
      !Number.isSafeInteger(f[2]) || !Number.isSafeInteger(f[4]) || !Number.isSafeInteger(f[5]) ||
      f[4]<=32 || f[4]+32>=ds[0].width || f[5]<=0 || f[5]>=ds[0].height ||
      this.win.isFocused() || !(f[6]>=this.due && f[6]<=t && t-f[6]<=120) ||
      t>=this.deadline || t>=this.expires || !this.validCapture() || probe.callback()!==2 || probe.query()!==2){
      this.fail('执行前目标、授权或时限检查未通过');return
    }
    const r=probe.perform(this.mode,f[4],f[5],f[2],f[3],this.action===2?-120:120,this.due,true)
    let valid=r.length===(this.mode===1?9:6)
    for(let i=0;i<r.length;i+=3){
      if(r[i]!==0)valid=false
      this.info(this.names[this.mode]+' · 输入阶段 '+(1+i/3),r[i])
    }
    if(!valid){this.fail('系统输入失败');return}
    this.state='result'
    this.deadline=now()+2100
  }
}
