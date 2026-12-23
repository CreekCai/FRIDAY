import { bundleManager, common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { Segments } from './ActionControls'

const sourceUrl='https://github.com/CreekCai/FRIDAY'
const upstream='https://github.com/colonelpanic8/freefall'
const ink='#202935'
const muted='#586575'
const blue='#206EDF'
const soft='#F2F6FC'

@Component
export struct About {
  @State private version:string='FRIDAY'
  @State private buildInfo:string=''
  @State private warning:string=''
  openPrivacy:()=>void=()=>{}
  openLicenses:()=>void=()=>{}
  aboutToAppear():void{
    try{
      const info=bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
      this.version='FRIDAY '+(info.versionName==='1.0.0'?'1.0':info.versionName)
      this.buildInfo='构建 '+info.versionCode+' · HarmonyOS'
    }catch{this.buildInfo='无法读取版本信息'}
  }
  private async project(url:string):Promise<void>{
    this.warning=''
    try{
      const ctx=this.getUIContext().getHostContext() as common.UIAbilityContext
      await ctx.startAbility({action:'ohos.want.action.viewData',uri:url})
    }catch{this.warning=url}
  }
  build(){
    Column({space:18}){
      Image($r('app.media.ff_mark')).width(58).height(58)
      Text(this.version).fontSize(26).fontWeight(FontWeight.Bold).fontColor(ink)
      Text(this.buildInfo).fontSize(14).fontColor(muted)
      Button({type:ButtonType.Normal}){
        Column({space:5}){
          Text('FRIDAY 源码 · GitHub').fontSize(15).fontWeight(FontWeight.Medium).fontColor(ink)
          Text(sourceUrl).fontSize(14).fontColor(blue).textAlign(TextAlign.Center)
        }.padding(12)
      }.backgroundColor(soft).borderRadius(14).width('100%')
        .accessibilityText('在 GitHub 打开 FRIDAY 私有源码仓库').onClick(()=>this.project(sourceUrl))
      Text('独立开发的非官方客户端，未获相关服务商背书。Skydive 接入及公开分发授权尚未确认。')
        .fontSize(14).lineHeight(22).fontColor(muted).textAlign(TextAlign.Center)
      Button('隐私政策与服务说明').fontColor(blue).backgroundColor(soft).onClick(()=>this.openPrivacy())
      Text('开源项目与许可证').fontSize(17).fontWeight(FontWeight.Medium).fontColor(ink).margin({top:12})
      Text('FRIDAY 基于开源项目 Freefall 的技术实现，针对 HarmonyOS 进行了适配与开发。')
        .fontSize(15).fontColor(ink).textAlign(TextAlign.Center)
      Text('FRIDAY © 2026 CreekCai · MIT License').fontSize(14).fontColor(muted)
      Text('Freefall © 2026 Ivan Malison · MIT License').fontSize(14).fontColor(muted)
      Flex({wrap:FlexWrap.Wrap,justifyContent:FlexAlign.Center}){
        Button('原项目 Freefall').fontSize(14).fontColor(blue).backgroundColor(Color.Transparent).onClick(()=>this.project(upstream))
        Button('查看开源许可证').fontSize(14).fontColor(blue).backgroundColor(soft).onClick(()=>this.openLicenses())
      }
      if(this.warning){Text(this.warning).copyOption(CopyOptions.InApp).fontSize(14).fontColor(muted)}
    }.width('100%').constraintSize({maxWidth:520}).padding({top:20,bottom:30})
  }
}

@Component
export struct Licenses {
  @State private selected:number=0
  @State private paragraphs:string[]=[]
  private labels:string[]=['Freefall','Lucide','LLVM']
  private files:string[]=['Freefall-MIT.txt','Lucide-LICENSE.txt','LLVM-NOTICE.txt']
  aboutToAppear():void{this.read(0)}
  private read(index:number):void{
    this.selected=index
    try{
      const manager=this.getUIContext().getHostContext()!.resourceManager
      const bytes=manager.getRawFileContentSync('licenses/'+this.files[index])
      const content=util.TextDecoder.create('utf-8').decodeToString(bytes)
      // Bound each text node on narrow windows, including the long SDK notice.
      const parts:string[]=[]
      let start=0
      while(start<content.length){
        let end=Math.min(start+4000,content.length)
        if(end<content.length){
          const next=content.lastIndexOf('\n',end-1)
          if(next>start)end=next+1
        }
        parts.push(content.slice(start,end))
        start=end
      }
      this.paragraphs=parts
    }catch{this.paragraphs=['读取本地许可证失败，请重试。']}
  }
  build(){
    Column({space:16}){
      Text('开源许可证').fontSize(24).fontWeight(FontWeight.Bold).fontColor(ink)
      Segments({title:'开源许可证',labels:this.labels,selected:this.selected,choose:(i:number)=>this.read(i)})
      ForEach(this.paragraphs,(part:string)=>{
        Text(part).width('100%').fontSize(15).fontColor(ink).copyOption(CopyOptions.InApp)
      },(part:string,i:number)=>this.selected+'-'+i+'-'+part.length)
    }.width('100%').constraintSize({maxWidth:720}).alignItems(HorizontalAlign.Start).padding({top:12,bottom:32})
  }
}

@Component
export struct PrivacyPolicy {
  @State private sections:string[]=[]
  aboutToAppear():void{
    try{
      const manager=this.getUIContext().getHostContext()!.resourceManager
      const data=manager.getRawFileContentSync('privacy.txt')
      this.sections=util.TextDecoder.create('utf-8').decodeToString(data).trim().split('\n\n')
    }catch{
      this.sections=['无法读取隐私政策，请返回并重试。请先不要登录、开始操控或开启云端朗读。']
    }
  }
  build(){
    Column({space:18}){
      Text('隐私政策与服务说明').fontSize(24).fontWeight(FontWeight.Bold).fontColor(ink)
      ForEach(this.sections,(part:string)=>{
        Column({space:6}){
          Text(part.split('\n')[0]).fontSize(16).fontColor(ink).fontWeight(FontWeight.Medium)
          if(part.includes('\n')){
            Text(part.slice(part.indexOf('\n')+1)).fontSize(15).lineHeight(24)
              .fontColor(muted).copyOption(CopyOptions.LocalDevice).width('100%')
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      })
    }.width('100%').constraintSize({maxWidth:620}).padding({top:20,bottom:32})
  }
}
