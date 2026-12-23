import { curves } from '@kit.ArkUI'

const blue='#206EDF'
const soft='#F2F6FC'
const ink='#202935'
const glide=curves.cubicBezierCurve(0.77,0,0.175,1)
const press=curves.cubicBezierCurve(0.23,1,0.32,1)

// The parent owns the request. Only the highlight lifetime belongs to this view.
@Component
export struct SubmitButton {
  @Prop label:string=''
  @Prop @Watch('reflect') busy:boolean=false
  @Prop @Watch('reflect') success:boolean=false
  @Prop available:boolean=true
  @Prop widthVp:number=188
  @Prop heightVp:number=52
  small:boolean=false
  mic:boolean=false
  secondary:boolean=false
  run:()=>void=()=>{}
  cancel:()=>void=()=>{}
  settled:()=>void=()=>{}
  @Consume reducedMotion:boolean
  @State private pressed:boolean=false
  @State private checked:boolean=false
  private timer:number=-1
  private reflect():void {
    clearTimeout(this.timer)
    this.pressed=false
    this.checked=this.success && !this.busy
    if(this.checked){
      this.timer=setTimeout(()=>{
        if(!this.checked || this.busy || !this.success)return
        this.checked=false
        this.settled()
      },480)
    }
  }
  aboutToDisappear():void{clearTimeout(this.timer)}
  private compacted():boolean{return this.busy || this.checked}
  build(){
    Stack({alignContent:Alignment.Center}){
      // Only the inner surface contracts. Neighbours and the focus box stay fixed.
      Row()
        .width(!this.reducedMotion && this.compacted()?this.heightVp:this.widthVp)
        .height(this.heightVp).borderRadius(this.heightVp/2)
        .border({width:this.secondary?1:0,color:'#D7E1EE',radius:this.heightVp/2})
        .linearGradient({angle:180,colors:this.checked?[['#188457',0],['#188457',1]]:
          this.secondary?[['#FFFFFF',0],['#FFFFFF',1]]:this.small?[[soft,0],[soft,1]]:[['#489CFB',0],['#1D70E9',1]]})
        .shadow({radius:this.small || this.secondary?0:14,color:'#302078EC',offsetY:6})
        .animation({duration:this.reducedMotion?0:180,curve:glide})
        .accessibilityLevel('no')
      Button({type:ButtonType.Capsule,stateEffect:false}){
        if(this.checked){
          Text('✓').fontSize(this.small?19:24).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
        }else if(this.busy){
          if(this.reducedMotion){
            Text('处理中').margin({right:this.small || this.secondary?26:0}).fontSize(13).fontColor(this.small || this.secondary?blue:'#FFFFFF')
          }else{
            LoadingProgress().width(this.small?22:30).height(this.small?22:30).color(this.small || this.secondary?blue:'#FFFFFF')
          }
        }else{
          Row({space:9}){
            if(this.mic){Image($r('app.media.ff_mic')).width(21).height(21).fillColor('#FFFFFF')}
            if(this.secondary){Image($r('app.media.ff_background')).width(21).height(21)}
            Text(this.label).fontColor(this.secondary?ink:this.small?blue:'#FFFFFF').fontWeight(FontWeight.Medium)
              .fontSize(this.small?14:this.heightVp<48?15:16).maxLines(1).minFontSize(12).maxFontSize(this.small?14:16)
          }
        }
      }.padding(0).width(this.widthVp).height(this.heightVp).backgroundColor(Color.Transparent)
        .enabled(this.available || this.busy || this.checked)
        .accessibilityText(this.label+(this.busy?'，处理中':this.checked?'，已完成':this.secondary?'，授权后暂停共享并收起窗口':''))
        .onTouch((event:TouchEvent)=>{
          if(event.type===TouchType.Down)this.pressed=!this.compacted()
          if(event.type===TouchType.Up || event.type===TouchType.Cancel)this.pressed=false
        })
        .onClick(()=>{if(this.available && !this.compacted())this.run()})
      if(this.busy){
        Row(){
          Blank()
          Button('取消').height(this.heightVp).fontSize(13).padding(0)
            .width((this.widthVp-this.heightVp)/2).backgroundColor(Color.Transparent)
            .fontColor(this.reducedMotion && !this.small && !this.secondary?'#FFFFFF':blue)
            .accessibilityText('取消'+this.label).onClick(()=>this.cancel())
        }.width(this.widthVp).hitTestBehavior(HitTestMode.Transparent)
      }
    }.width(this.widthVp).height(this.heightVp)
      .opacity(this.available || this.busy || this.checked?1:0.5)
      .scale({x:this.pressed && !this.reducedMotion?0.97:1,y:this.pressed && !this.reducedMotion?0.97:1})
      .animation({duration:this.reducedMotion?0:100,curve:press})
  }
}

@Component
export struct Segments {
  @Prop labels:string[]=[]
  @Prop selected:number=0
  @Prop title:string=''
  @Consume reducedMotion:boolean
  choose:(index:number)=>void=()=>{}
  build(){
    Stack({alignContent:Alignment.Start}){
      Row().width((100/this.labels.length)+'%').height(36)
        .backgroundColor(blue).borderRadius(18)
        .translate({x:(100*this.selected)+'%'})
        .animation({duration:this.reducedMotion?0:180,curve:glide})
        .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      Row(){
        ForEach(this.labels,(label:string,index:number)=>{
          Button(label,{type:ButtonType.Capsule}).layoutWeight(1).height(36).padding(0)
            .fontSize(14).fontWeight(this.selected===index?FontWeight.Medium:FontWeight.Regular)
            .fontColor(this.selected===index?'#FFFFFF':ink).backgroundColor(Color.Transparent)
            .accessibilityText((this.title?this.title+'，':'')+label+(this.selected===index?'，已选择':'，未选择'))
            .onClick(()=>{if(index!==this.selected)this.choose(index)})
        },(label:string)=>label)
      }.width('100%')
    }.width('100%').padding(4).backgroundColor(soft).borderRadius(24)
  }
}
