@Component
export struct NoticeContent {
  @Prop @Watch('changed') text:string=''
  private scroll:Scroller=new Scroller()
  private follow:boolean=true
  private changed():void{
    if(!this.follow || this.menu)return
    setTimeout(()=>{
      if(this.follow && !this.menu){
        try{this.scroll.scrollEdge(Edge.Bottom)}catch{}
      }
    },32)
  }
  @Prop menu:boolean=false
  choose:(name:string)=>void=()=>{}
  @Builder
  item(title:string,action:string){
    Button(title).fontSize(12).height(36).layoutWeight(1).padding(0)
      .fontColor(action==='closed'?'#FF8279':'#F6F8FB').backgroundColor(Color.Transparent)
      .accessibilityText(action==='export'?'停止并导出日志':action==='closed'?'停止并关闭浮窗':title)
      .onClick(()=>this.choose(action))
  }
  build(){
    Row({space:this.menu?0:7}){
      if(this.menu){
        this.item('主窗口','main')
        this.item('收起主窗','fold')
        this.item('导出日志','export')
        this.item('关闭浮窗','closed')
      }else{
        Image($r('app.media.ff_mark')).width(19).height(19)
        Scroll(this.scroll){
          Text(this.text.replace(/^Skydive · /,'')).width('100%').fontColor('#F6F8FB')
            .fontSize(13).lineHeight(19).wordBreak(WordBreak.BREAK_ALL)
            .accessibilityText(this.text+'，打开主窗口').onClick(()=>this.choose('main'))
        }.layoutWeight(1).height('100%').scrollBar(BarState.Auto).scrollable(ScrollDirection.Vertical)
          .onScrollStop(()=>{this.follow=this.scroll.isAtEnd()})
        Button({type:ButtonType.Circle}){
          Image($r('app.media.ff_close')).width(16).height(16).fillColor('#B5C1D2')
        }.height(32).width(32).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('收起这条提示').onClick(()=>this.choose('dismiss'))
      }
    }.height('100%').width('100%').padding({left:this.menu?7:15,right:7,top:8,bottom:8})
      .backgroundColor('#121720').borderRadius(26).border({width:1,color:'#282F3B',radius:26})
  }
}
