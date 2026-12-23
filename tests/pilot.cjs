// Run both actual ArkTS state machines with simulated system events and input.
const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
let time=100,cb=2,active=true, n=1, sheet,pilot,exit='',performed=[],caret=0,messages=[],timers=[],acks=0
const win={isFocused:()=>active,isWindowShowing:()=>true,getWindowProperties:()=>({id:42})}
const controller=class {caretPosition(i){caret=i}getCaretOffset(){return {index:caret}}}
const d={id:0,width:2000,height:1200}
const events={createSubscriber:async()=>({}),subscribe(){},unsubscribe(){},publish:(name,arg)=>messages.push([name.endsWith('.TRIAL'),arg.data])}
const ctx={now:()=>time,clock:{getUptime:()=>time*1e6,TimeType:{}},TextAreaController:controller,events,
window:{WindowEventType:{WINDOW_INACTIVE:1},getWindowsByCoordinate:async()=>[win]},
display:{getDefaultDisplaySync:()=>d,getAllDisplays:async()=>[d]},screenLock:{isScreenLocked:async()=>false},
ui:{getHostContext:()=>({windowStage:{getMainWindowSync:()=>win}}),getFocusController:()=>({requestFocus(){sheet.focused=true}}),
getComponentUtils:()=>({getRectangleById:()=>({screenOffset:{x:100,y:120},size:{width:320,height:200}})})},
setInterval(){},clearInterval(){},setTimeout(fn,ms){timers.push([time+ms,fn])},
fs:{OpenMode:{},openSync:()=>({}),writeSync(){},closeSync(){},readTextSync:()=>sheet.original},
pasteboard:{ShareOption:{},getSystemPasteboard:()=>({setDataSync(){},getChangeCount:()=>1}),createData:()=>({getProperty:()=>({}),setProperty(){}})},
probe:{captureInfo:()=>[1,0,0],request:()=>0,query:()=>cb,callback:()=>cb,cancel:()=>0,
perform(mode,x,y,w,d,delta,due,cloud){
  assert(cloud && active && cb===2 && sheet.observing && w===42 && time===due)
  performed.push(mode)
  if(mode===0){sheet.clicked=true;sheet.caret=8}
  if(mode===1)sheet.scrollY=120
  if(mode===3){sheet.pasted=true;sheet.value='左侧原文|方案A12，测试完成|右侧原文'}
  return Array([6,9,0,6][mode]).fill(0)
}}}
function run(s){return vm.runInNewContext(ts.transpile(s.replace(/^import .*$/gm,'').replaceAll('@State ',''),{target:ts.ScriptTarget.ES2022}),ctx)}
const Paper=run(fs.readFileSync('tests/fixtures/FreefallPaper.ets','utf8').split('  build()')[0].replace(/@Entry[\s\S]*?struct Index \{/,'class Index {getUIContext(){return ui}')+'}\nIndex')
const Pilot=run(fs.readFileSync('tests/fixtures/Pilot.ets','utf8').replace('export class Pilot','class Pilot')+'\nPilot')
async function flush(){while(messages.length){const [toPaper,msg]=messages.shift();await (toPaper?sheet:pilot).receive(msg)}}
async function advance(ms){
 const end=time+ms
 while(timers.some(a=>a[0]<=end)){timers.sort((a,b)=>a[0]-b[0]);const [due,f]=timers.shift();time=due;f();await flush()}
 time=end;pilot.tick();await flush()
}
async function setup(status=2){
 timers=[];messages=[];active=true;exit='';cb=status;sheet=new Paper();sheet.available=true
 pilot=new Pilot({isFocused:()=>!active,getWindowProperties:()=>({id:8})},async op=>{
 if(op==='pilot()')return 'yes'
 if(op==='done(true)')acks++
 return String(n)
 },()=>{},reason=>exit=reason)
 await pilot.run();pilot.tick();await flush()
 if(status!==2)return
 assert(sheet.invitation);sheet.arm();sheet.hovering=true;await advance(1800)
}
async function test(){
 await setup(0);assert(exit && !sheet.armed)
 await setup();await pilot.poll();await flush();await advance(500);active=false;sheet.focusEvent(1);await flush();await advance(1500);assert(exit)
 await setup();await pilot.poll();await flush();pilot.stop();await flush();await advance(2000)
 assert.equal(performed.length,0)
 await setup()
 for(n of [1,2,4]){await pilot.poll();await flush();await advance(1800);assert(sheet.observing,exit||sheet.note);await advance(1100)}
 assert.deepEqual(performed,[0,1,3]);assert.equal(acks,3);assert.equal(sheet.completed,3);assert(!sheet.armed && !pilot.sid)
 console.log('PASS two-app simulation: denial, focus loss, manual stop, three verified actions in one grant, automatic revocation')
}
test().catch(e=>{console.error(e);process.exitCode=1})
