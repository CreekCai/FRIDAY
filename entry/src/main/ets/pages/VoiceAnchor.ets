import { FloatHost } from './FloatHost'

// This part of the centre button is a real stop control if the system
// momentarily shows the pinned parent without its transparent child.
@Entry
@Component
struct VoiceAnchor {
  private host?:FloatHost
  aboutToAppear():void{this.host=FloatHost.current}
  build(){
    Button({type:ButtonType.Normal}){
      Rect().width(12).height(12).radius(3).fill('#FF8279')
    }.width('100%').height('100%').padding(0).backgroundColor('#121720')
      .accessibilityText('停止共享、语音和操作').onClick(()=>this.host?.click('stop'))
  }
}
