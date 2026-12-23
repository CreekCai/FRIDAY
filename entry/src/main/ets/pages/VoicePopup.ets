import { FloatHost, NoticeState } from './FloatHost'
import { NoticeContent } from './NoticeContent'

@Entry
@Component
struct VoicePopup {
  private owner?:FloatHost
  @State private current:NoticeState = new NoticeState()
  private update=(s:NoticeState):void=>{
    this.getUIContext().runScopedTask(()=>{this.current=s})
  }
  aboutToAppear():void{
    this.owner=FloatHost.current
    this.owner?.listenNotice(this.update)
  }
  aboutToDisappear():void{
    this.owner?.unlistenNotice(this.update)
  }
  build(){
    Column(){
      NoticeContent({text:this.current.text,menu:this.current.menu,choose:(name:string)=>this.owner?.pick(name)})
    }.width('100%').height('100%').backgroundColor(Color.Transparent)
      .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
  }
}
