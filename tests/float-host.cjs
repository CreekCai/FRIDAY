// Exercise the production ArkTS bar controller with a window manager double.
const assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=fs.readFileSync('entry/src/main/ets/pages/FloatHost.ets','utf8').replace(/^import .*$/gm,'').replace(/^export /gm,'')
const js=ts.transpile(src,{target:ts.ScriptTarget.ES2021})
async function trial(config={}){
 const handlers={},logs=[],calls=[],out=[]
 const d={width:3120,height:2080,densityPixels:1.9,getAvailableArea:async()=>{
   if(config.noArea)throw {code:801}
   return config.area||{left:0,top:64,width:3120,height:1890}
 },on(k,f){handlers[k]=f},off(k,f){assert.equal(handlers[k],f);delete handlers[k]}}
 const display={getDefaultDisplaySync:()=>d}
 const window={WindowEventType:{WINDOW_SHOWN:1,WINDOW_ACTIVE:2,WINDOW_INACTIVE:3,WINDOW_HIDDEN:4,WINDOW_DESTROYED:5},RectChangeReason:{DRAG_END:6}}
 const filters=[]
 const probe={excludeFloatWindows(ids){filters.push(Array.from(ids));return config.solid?801:0}}
 const Host=vm.runInNewContext(js+'\nFloatHost',{window,display,probe,setTimeout,clearTimeout,contextConstant:{ProcessMode:{ATTACH_TO_STATUS_BAR_ITEM:3},StartupVisibility:{STARTUP_HIDE:0}}})
 let rect={left:0,top:0,width:0,height:0},decor=true,closed=0
 const w={
  getWindowProperties(){return {id:7,windowRect:{...rect},isTransparent:true}},
  getGlobalRect(){return {...rect}},on(k,f){handlers[k]=f},
  setWindowFocusable:async v=>{assert.equal(v,false)},
  setWindowLimits:async(limits,force)=>{if(force){if(limits.minHeight===76){assert.equal(limits.minWidth,Math.round(48*1.9));calls.push('pxLimits')}else{assert.equal(limits.minWidth,Math.round(254*1.9));assert.equal(limits.minHeight,99);calls.push('compact')}}},setResizeByDragEnabled:async()=>{},
  resize:async(width,height)=>{rect.width=width;rect.height=height},
  moveWindowTo:async(x,y)=>{rect.left=x;rect.top=y},
  setWindowDecorVisible(v){calls.push('decor');assert(calls.includes('load'));decor=v},
  getWindowDecorVisible:()=>decor,setWindowTitleButtonVisible(){},setTitleAndDockHoverShown:async()=>{},
  setWindowBackgroundColor(color){assert.equal(color,'#00000000');calls.push('contents')},
  setWindowContainerColor(a,b){assert.equal(a,'#00000000');if(config.solid&&b==='#00000000')throw {code:401};calls.push('container'+b)},
  setWindowShadowEnabled:async flag=>{assert(!flag);calls.push('shadow')},
  setWindowTopmost:async flag=>{if(config.denied&&flag)throw {code:201};calls.push('pin'+flag)}
 }
 const mainRect=rect
 let foreground,removed=0,checkFold=0,detail=null,dismissed=0,hidden=false
 const stage={getMainWindowSync:()=>w,loadContent:async()=>{calls.push('load');rect.height+=config.extra||0}}
 if(config.split){
   stage.createSubWindowWithOptions=async(name,opt)=>{
     assert.equal(opt.decorEnabled,false)
     assert.equal(opt.isModal,false)
     assert.equal(opt.outlineEnabled,false)
     assert.equal(opt.title,'FRIDAY')
     if(name.startsWith('reply-')){
       if(config.failTip)throw {code:801}
       detail={...opt.windowRect}
       return {
         getWindowProperties:()=>({id:11+dismissed,windowRect:{...detail}}),getGlobalRect:()=>({...detail}),
         setWindowFocusable:async v=>assert(!v),
         resize:async(width,height)=>Object.assign(detail,{width,height}),
         moveWindowTo:async(left,top)=>Object.assign(detail,{left,top}),
         setWindowCornerRadius:async v=>assert.equal(v,26),
         setUIContent:async path=>assert.equal(path,'pages/VoicePopup'),
         setWindowBackgroundColor:v=>assert.equal(v,'#00000000'),setWindowShadowRadius:()=>{},
         showWindow:async opt=>{assert.equal(opt.focusOnShow,false);assert(filters.at(-1).includes(11+dismissed))},
         destroyWindow:async()=>{dismissed++;detail=null}
       }
     }
     foreground={...opt.windowRect}
     const child={
       getWindowProperties:()=>({id:9,windowRect:{...foreground},isTransparent:true}),
       getGlobalRect:()=>({...foreground}),
       resize:async(width,height)=>Object.assign(foreground,{width,height}),
       moveWindowTo:async(left,top)=>Object.assign(foreground,{left,top}),
       setWindowFocusable:async flag=>{assert(!flag)},
       setUIContent:async path=>{assert.equal(path,'pages/VoiceBar');calls.push('child')},
       setWindowBackgroundColor(color){assert.equal(color,'#00000000');calls.push('clear')},
       setWindowShadowRadius(v){assert.equal(v,0);calls.push('noshadow')},
       showWindow:async opt=>{assert.equal(opt.focusOnShow,false);if(config.fail)throw {code:801};calls.push('show')},
       on(key,cb){handlers[key]=cb},isWindowShowing(){return !hidden},destroyWindow:async()=>removed++
     }
     return child
   }
 }
 w.isWindowShowing=()=>!hidden
 w.minimize=async()=>{checkFold++;if(config.lostOnFold)hidden=true}
 w.getWindowStatus=()=>checkFold?1:0
 window.WindowStatusType={MINIMIZE:1}
 w.restore=async()=>{checkFold=0;hidden=false}
 const ctx={abilityInfo:{bundleName:'app'},windowStage:stage,terminateSelf:async()=>closed++,
   startAbility:async want=>host.attach(stage,ctx,want.parameters.barToken)}
 const host=new Host()
 if(config.warm){
   const state=[]
   ctx.showAbility=async()=>state.push('show')
   ctx.hideAbility=async()=>state.push('hide')
   const launch=ctx.startAbility
   ctx.startAbility=async(want,opt)=>{
     assert.equal(opt.startupVisibility,0)
     state.push('warm')
     return launch(want)
   }
   host.prepare(ctx)
   await host.pendingWarm
   assert.deepEqual(state,['warm'])
   for(let n=0;n<2;n++){
     assert.equal(await host.open(ctx,()=>{},()=>{}),'float')
     assert(host.visible)
     await host.close(false)
     assert(!host.visible && !host.panel && !Host.current && !checkFold)
   }
   assert.equal(removed,2)
   assert.deepEqual(state,['warm','show','hide','show','hide'])
   host.dispose()
   assert.equal(closed,1)
   return
 }
 const opening=host.open(ctx,a=>out.push(a),(...l)=>logs.push(l))
 if(config.denied){await assert.rejects(opening);assert(closed===1);assert(!Host.current);return}
 assert.equal(await opening,'float')
 assert(!decor);assert(calls.includes('contents'));assert(calls.includes('shadow'))
 assert(calls.includes('container'+(config.solid?'#FF121720':'#00000000')))
 assert(calls.includes('pintrue'));assert(calls.indexOf('load')<calls.indexOf('decor'))
 const paired=config.split&&!config.fail
 if(paired){
   assert(calls.includes('pxLimits'))
   assert(logs.some(e=>e[0]==='barLayout'&&e[1].includes('偏差 0 / 0')))
   assert.deepEqual(calls.filter(x=>['child','clear','show','noshadow'].includes(x)),['child','clear','noshadow','show','clear','noshadow'])
   assert.equal(host.panel.getGlobalRect().width,Math.round(254*1.9))
   assert(logs.some(entry=>entry[1].includes('透明子窗')))
   assert.equal(await host.fold(),!config.lostOnFold);assert.equal(checkFold,config.lostOnFold?0:1)
   if(!config.lostOnFold){assert(await host.fold());assert.equal(checkFold,1)}
 }else{
   assert(logs.some(entry=>entry[1].includes('回退单窗')))
   if(config.fail)assert.equal(removed,1)
 }
 let state,inline=false
 host.listen(v=>state=v,v=>{inline=v==='inline'})
 host.update('正在听',true,false,true,.3,true,'Skydive · 完成')
 assert.equal(state.feedback,'Skydive · 完成')
 const box=paired?foreground:rect
 const aligned=()=>{
   if(!paired)return
   assert(mainRect.width<55*1.9&&mainRect.height<44*1.9)
   assert(Math.abs(mainRect.left+mainRect.width/2-foreground.left-foreground.width/2)<=1)
   assert(Math.abs(mainRect.top+mainRect.height/2-foreground.top-foreground.height+26*1.9)<=1)
 }
 aligned()
 const bottom=()=>box.top+box.height
 assert(bottom()<=d.height-285)
 assert.equal(box.width,483);assert.equal(box.height,99)
 assert(Math.abs(box.left+box.width/2-d.width/2)<=1,'physical screen center')
 const parked=bottom()
 host.excludeFromCapture()
 assert.deepEqual(filters.at(-1),paired?[9,7]:[7])
 host.present('这是示例回复',false,false);await host.layoutQueue
 if(config.split&&!config.failTip){
   assert.deepEqual(filters.at(-1),paired?[9,7,11]:[7,11])
   assert(detail);assert(!inline)
   assert.equal(detail.width,483);assert.equal(detail.height,99)
   assert(detail.top+detail.height<box.top);assert.equal(detail.left,box.left)
   assert(host.contains(detail.left+10,detail.top+5))
   assert.equal(box.height,99)
 }else{
   assert(inline)
   assert.equal(box.height,213)
 }
 assert.equal(bottom(),parked)
 const long='Skydive · '+'多行内容测试。\n'.repeat(100)+'这是最后一句。'
 host.update('正在朗读',false,false,false,0,false,long)
 assert.equal(host.state.feedback,long)
 host.present(long,false,false);await host.layoutQueue
 assert.equal(bottom(),parked)
 if(detail){
   assert(detail.height>99)
   assert(detail.top>=0 && detail.top+detail.height<box.top)
   assert(detail.height<=Math.ceil(420*1.9))
   host.present('中'.repeat(160),false,false);await host.layoutQueue
   assert(detail.width>483 && detail.height>99)
   const edge=host.messageRect({top:75,left:5,width:483,height:99})
   assert(edge.left>=0 && edge.top>174 && edge.left+edge.width<=d.width)
 }else assert(box.height>213)
 host.present('短消息',false,false);await host.layoutQueue
 if(detail){assert.equal(detail.width,483);assert.equal(detail.height,99)}
 else assert.equal(box.height,213)
 host.present('',true,false);await host.layoutQueue
 assert.equal(bottom(),parked)
 host.present('',false,false);await host.layoutQueue
 assert.equal(bottom(),parked);assert.equal(box.height,99);assert.equal(detail,null)
 assert(!inline)
 if(config.split&&!config.failTip){
   assert.equal(dismissed,1)
   assert.deepEqual(filters.at(-1),paired?[9,7]:[7])
   host.present('第二次弹窗',false,false);await host.layoutQueue
   assert(filters.at(-1).includes(12)&&!filters.at(-1).includes(11))
   host.present('',false,false);await host.layoutQueue
 }
 host.present('旧消息',false,false);host.present('',false,false);await host.layoutQueue
 assert.equal(box.height,99);assert(!detail)
 if(config.area)assert(bottom()<=config.area.top+config.area.height-26)
 assert(host.contains(box.left+1,box.top+1));assert(!host.contains(0,0))
 const changed={left:0,top:60,width:3120,height:1570}
 d.getAvailableArea=async()=>changed
 handlers.availableAreaChange(changed)
 assert(bottom()<=1604)
 await new Promise(done=>setImmediate(done));aligned()
 box.left=110;box.top=450;handlers.windowRectChange({reason:6})
 assert.equal(box.left,110);assert.equal(box.top,450)
 await new Promise(done=>setImmediate(done));aligned()
 await host.recenter();assert(Math.abs(box.left+box.width/2-d.width/2)<=1);
 box.top=2010;handlers.windowRectChange({reason:6})
 assert(bottom()<=1604)
 handlers.windowEvent(1)
 await new Promise(done=>setImmediate(done))
 assert.equal(calls.filter(k=>k==='pintrue').length,2)
 handlers.windowEvent(3);assert(!out.length)
 aligned()
 await host.close()
 if(paired){assert.equal(checkFold,0);assert.equal(removed,1)}
 assert(!handlers.availableAreaChange);assert(!Host.current);assert.equal(closed,1)
}
;(async()=>{
 await trial({warm:true,split:true});await trial();await trial({noArea:true,extra:75})
 await trial({solid:true,area:{top:60,left:50,width:3000,height:1680}})
 await trial({denied:true})
 await trial({split:true,area:{top:60,left:240,width:2880,height:1680}});await trial({split:true,solid:true});await trial({split:true,fail:true})
 await trial({split:true,denied:true});await trial({split:true,failTip:true})
 await trial({split:true,lostOnFold:true})
 console.log('PASS capsule 483x99, transient popup and fallback, fixed bottom, auto-minimize guard, pinned bar: 1.9x dock clearance, resized frame, drag bounds, desktop changes, loaded chrome, transparency fallback, re-pin, denial, disposal')
})().catch(e=>{console.error(e);process.exitCode=1})
