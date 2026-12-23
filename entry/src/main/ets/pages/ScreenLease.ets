import { display } from '@kit.ArkUI'
import screenLock from '@ohos.screenLock'
import probe from 'libprobe.so'
import { ScreenMap } from './DesktopControl'

export const NEED='未就绪 · 需重新授权'
export const HELD='已就绪，等待操控 · 暂停'
export const LIVE='共享中'
export const INPUT_NEEDED='采屏暂停 · 需授权桌面控制'
export const INPUT_WAIT='采屏暂停 · 等待桌面控制授权'
export const ASK='未就绪 · 等待共享授权'

// One owner, including while the OS picker is on screen. Never retry a denied
// request from a timer. A failed resume requires a new explicit start.
export class ScreenLease {
  private consent:boolean=false
  private source?:ScreenMap
  private captureId:number=-1
  private cycle:number=-1
  private width:number=0
  private height:number=0
  private generation:number=0
  private pending?:Promise<boolean>
  private timer:number=-1
  private phase:string=NEED
  private update:(s:string,rc:number,ms:number)=>void
  private interrupted:()=>void
  constructor(update:(s:string,rc:number,ms:number)=>void,interrupted:()=>void){
    this.update=update
    this.interrupted=interrupted
  }
  private set(s:string,rc:number=0,ms:number=0):void{
    this.phase=s
    this.update(s,rc,ms)
  }
  private wait():Promise<void>{return new Promise<void>((done)=>setTimeout(done,80))}
  private verified(v:number[],paused:boolean):boolean{
    return !!this.source && this.source.verified(v) && v[17]===1 && v[18]===0 &&
      v[16]===(paused?1:0) && this.source.same(display.getDefaultDisplaySync())
  }
  private observe():void{
    clearInterval(this.timer)
    const id=this.generation
    this.timer=setInterval(()=>{
      if(id!==this.generation)return
      try{
        const v=probe.captureInfo()
        if(this.verified(v,this.phase!==LIVE) && (this.phase!==LIVE || this.allowed())){
          if(this.phase===HELD && !this.allowed()){
            this.dropInput()
            this.set(INPUT_NEEDED,-135)
          }
          return
        }
      }catch{}
      const active=this.phase===LIVE
      this.release(-127)
      if(active)this.interrupted()
    },this.phase===LIVE?400:30000)
  }
  release(rc:number=0):void{
    ++this.generation
    clearInterval(this.timer)
    this.pending=undefined
    this.captureId=-1
    this.cycle=-1
    this.dropInput()
    const cleanup=this.source?probe.captureStop():0
    this.source=undefined
    this.set(NEED,rc||cleanup)
  }
  private allowed():boolean{
    return this.consent && probe.callback()===2 && probe.query()===2
  }
  private dropInput():void{
    if(this.consent)probe.cancel()
    this.consent=false
  }
  private async prepareInput(paused:boolean,id:number,then:number):Promise<boolean>{
    clearInterval(this.timer)
    let rc=-135
    try{
      if(id!==this.generation)return false
      if(this.allowed())return true
      this.dropInput()
      this.set(paused?INPUT_WAIT:'共享中 · 等待桌面控制授权')
      rc=probe.prepareInput()
      if(rc===0){
        this.consent=true
        const until=Date.now()+60000
        while(id===this.generation && Date.now()<until){
          const v=probe.captureInfo()
          if(!this.verified(v,paused)){this.release(v[2]||v[1]||-127);return false}
          if(this.allowed()){
            this.set(paused?HELD:LIVE,0,Date.now()-then)
            this.observe()
            return true
          }
          if(probe.callback()===0){rc=-136;break}
          await this.wait()
        }
      }
    }catch{rc=-135}
    if(id!==this.generation)return false
    this.dropInput()
    if(!paused){
      const stopped=probe.holdScreen(true)
      if(stopped){this.release(stopped);return false}
    }
    this.set(INPUT_NEEDED,rc||-137,Date.now()-then)
    this.observe()
    return false
  }
  private async open(prime:boolean,id:number):Promise<boolean>{
    const then=Date.now()
    try{
      const map=new ScreenMap(display.getDefaultDisplaySync())
      const ds=await display.getAllDisplays()
      if((await screenLock.isScreenLocked())!==false || map.issue(ds)){
        if(id===this.generation)this.release(-128)
        return false
      }
      if(id!==this.generation)return false
      this.source=map
      const rc=probe.prepareScreen(map.width,map.height,map.id,prime)
      if(rc){this.release(rc);return false}
      while(id===this.generation && Date.now()-then<65000){
        const v=probe.captureInfo()
        if(!v[0] || v[2] || v[1]>0 || v[13]===-1){this.release(v[2]||v[1]||-129);return false}
        if(this.verified(v,prime)){
          return await this.prepareInput(prime,id,then)
        }
        await this.wait()
      }
    }catch{}
    if(id===this.generation)this.release(-130)
    return false
  }
  request(prime:boolean):Promise<boolean>{
    if(this.pending)return this.pending
    const retained=this.phase===HELD || this.phase===INPUT_NEEDED
    if(retained || this.phase===LIVE){
      try{
        if(!this.verified(probe.captureInfo(),retained)){this.release(-127);return Promise.resolve(false)}
        if(this.allowed())return Promise.resolve(true)
        if(!retained){this.release(-135);return Promise.resolve(false)}
      }catch{this.release(-127);return Promise.resolve(false)}
    }
    if(!retained)this.set(ASK)
    const id=++this.generation
    const operation=(retained?this.prepareInput(true,id,Date.now()):this.open(prime,id)).finally(()=>{
      if(id===this.generation)this.pending=undefined
    })
    // A native check can fail and release the lease before its first await.
    // Never retain that rejected attempt as the next explicit request.
    if(id===this.generation)this.pending=operation
    return operation
  }
  async activate():Promise<boolean>{
    if(this.phase!==HELD && this.phase!==LIVE)return false
    const id=this.generation
    const then=Date.now()
    try{
      const locked=await screenLock.isScreenLocked()
      if(id!==this.generation)return false
      if(locked!==false){this.release(-128);return false}
      if(!this.allowed()){this.dropInput();if(this.phase===HELD)this.set(INPUT_NEEDED,-135);else this.release(-135);return false}
      if(this.phase===HELD){
        if(!this.verified(probe.captureInfo(),true)){this.release(-131);return false}
        clearInterval(this.timer)
        const rc=probe.holdScreen(false)
        if(rc){this.release(rc);return false}
        this.set(LIVE,0,Date.now()-then)
      }
      // Require a new, verified sample before opening the network session.
      while(id===this.generation && Date.now()-then<7000){
        const v=probe.captureInfo()
        if(!this.verified(v,false))break
        // Input can be revoked while waiting for the first new video frame.
        if(!this.allowed()){this.release(-135);return false}
        if(v[15]>=0 && v[15]<1500){
          this.captureId=v[19]
          this.cycle=v[20]
          this.width=v[21]
          this.height=v[22]
          this.observe()
          return true
        }
        await this.wait()
      }
    }catch{}
    if(id===this.generation)this.release(-132)
    return false
  }
  pause():void{
    if(this.phase===INPUT_WAIT){
      ++this.generation
      this.pending=undefined
      this.dropInput()
      this.set(INPUT_NEEDED,-138)
      this.observe()
      return
    }
    if(this.phase===ASK || this.phase==='共享中 · 等待桌面控制授权'){this.release();return}
    if(this.phase!==LIVE){
      if(this.phase===HELD){
        ++this.generation
        this.pending=undefined
        this.observe()
      }
      return
    }
    ++this.generation
    this.pending=undefined
    clearInterval(this.timer)
    const then=Date.now()
    try{
      const rc=probe.holdScreen(true)
      if(!rc && this.verified(probe.captureInfo(),true)){
        const ready=this.allowed()
        if(!ready)this.dropInput()
        this.set(ready?HELD:INPUT_NEEDED,ready?0:-135,Date.now()-then)
        this.observe()
        return
      }
      this.release(rc||-133)
    }catch{this.release(-134)}
  }
  readyForReopen():boolean{
    try{
      return this.phase===HELD && !this.pending && this.allowed() && this.verified(probe.captureInfo(),true)
    }catch{return false}
  }
  live():boolean{
    return this.phase===LIVE && this.allowed() && this.verified(probe.captureInfo(),false)
  }
  // Recovery is read-only. Never open a picker, resume a held capture,
  // request input or accept a replacement capture on the same display.
  async recoveryAllowed():Promise<boolean>{
    const stamp=this.generation
    try{
      if(!this.live() || !(this.captureId>0 && this.width>0 && this.height>0))return false
      const displays=await display.getAllDisplays()
      if((await screenLock.isScreenLocked())!==false || stamp!==this.generation)return false
      const v=probe.captureInfo()
      return this.phase===LIVE && this.allowed() && this.verified(v,false) &&
        !!this.source && !this.source.issue(displays) && v[19]===this.captureId &&
        v[20]===this.cycle && v[21]===this.width && v[22]===this.height
    }catch{return false}
  }
}
