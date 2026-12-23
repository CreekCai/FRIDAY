@Component
export struct BackButton {
  @Prop available:boolean=true
  goBack:()=>void=()=>{}
  build(){
    Button(){
      Row({space:6}){
        Image($r('app.media.ff_back')).width(20).height(20)
        Text('返回').fontSize(15).fontColor('#202935')
      }
    }.height(38).padding({left:10,right:16}).backgroundColor('#F2F6FC')
      .accessibilityText('返回').enabled(this.available).onClick(()=>this.goBack())
  }
}
