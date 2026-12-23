import { SubmitButton } from './ActionControls'
import { SkyClient } from './SkyClient'
import { UsageView, alertLevels } from './SkyUsage'

const ink='#202935'
const blue='#206EDF'
const muted='#586575'
const warning='#A83E32'

@Component
export struct UsageCard {
  client:SkyClient=new SkyClient()
  @State private info:UsageView=new UsageView()
  @State private reminder:string=''
  @State private refreshed:boolean=false
  private request:number=0
  private live:boolean=false
  aboutToAppear():void {
    this.live=true
    this.info=this.client.usage.view()
  }
  aboutToDisappear():void {
    this.live=false
    this.request++
    this.client.cancelUsage()
  }
  private async refresh():Promise<void> {
    if(!this.live || this.info.busy)return
    const ticket=++this.request
    this.refreshed=false
    this.reminder=''
    const meter=this.client.usage
    const result=this.client.refreshUsage(true)
    this.info=meter.view()
    const accepted=this.info.busy
    const message=await result
    if(!this.live || this.request!==ticket || this.client.usage!==meter)return
    this.info=meter.view()
    this.reminder=message
    this.refreshed=accepted && !this.info.busy && !this.info.failed && !!this.info.checked
  }
  private cancelRefresh():void {
    this.request++
    this.client.cancelUsage()
    this.info=this.client.usage.view()
    this.reminder='已取消刷新'
  }
  private selected(index:number):boolean {return (this.info.enabled&(1<<index))!==0}
  private change(index:number):void {
    if(!this.live || !this.client.signedIn())return
    this.reminder=''
    this.client.usage.toggle(index)
    this.info=this.client.usage.view()
  }

  build(){
    Column({space:10}){
      Row({space:8}){
        Text('Skydive 用量').fontSize(17).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
        SubmitButton({label:'刷新用量',widthVp:116,heightVp:36,small:true,
          busy:this.info.busy,success:this.refreshed,run:()=>this.refresh(),cancel:()=>this.cancelRefresh()})
      }.width('100%')
      Text(this.info.status).fontSize(14).fontColor(this.info.failed?warning:ink)
      if(this.info.detail){Text(this.info.detail).fontSize(14).lineHeight(23).fontColor(ink)}
      if(this.info.checked){Text('最近刷新 '+this.info.checked+'（本地时间）').fontSize(13).fontColor(muted)}
      if(this.reminder){Text(this.reminder).fontSize(14).fontColor(warning)}
      Divider().color('#DFE6EF')
      Text('用量提醒').fontSize(15).fontColor(ink).fontWeight(FontWeight.Medium)
      Row({space:6}){
        ForEach(alertLevels,(level:number,index:number)=>{
          Button((this.selected(index)?'✓ ':'')+level+'%').fontSize(14).height(36).layoutWeight(1).padding(0)
            .fontColor(this.selected(index)?'#FFFFFF':ink).backgroundColor(this.selected(index)?blue:'#FFFFFF')
            .accessibilityText('用量达到 '+level+'% 时提醒，'+(this.selected(index)?'已开启':'已关闭'))
            .onClick(()=>this.change(index))
        },(level:number)=>String(level))
      }.width('100%')
      Text(this.info.enabled?'仅在连接期间约每分钟查询一次，每个周期每档提醒一次。':'点选要提醒的比例。全部关闭时仅手动查询。')
        .fontSize(13).lineHeight(19).fontColor(muted)
      if(this.info.warning){Text(this.info.warning).fontSize(13).fontColor(warning)}
    }.width('100%').backgroundColor('#F2F6FC').borderRadius(18).padding(16).alignItems(HorizontalAlign.Start)
  }
}
