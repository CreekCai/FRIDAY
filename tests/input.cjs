// Desktop simulation of the two ArkUI components. No device events are sent.
const fs = require('fs')
const vm = require('vm')
const assert = require('node:assert/strict')
const ts = require(process.env.DEVECO_SDK_HOME + '/../hvigor/hvigor/node_modules/typescript')
const inputPath='tests/fixtures/InputPanel.ets'
const paperPath='tests/fixtures/FreefallPaper.ets'
let time=100, focused=true, cb=-1, grant=0, sent=0, stopped=0, peerId=42
const displays=[{id:0,width:3120,height:2080,densityPixels:1.9}]
const counts=[2,3,2,2,2,1,4,2,10,2,4,4,2,2]
const w={isFocused:()=>focused,isWindowShowing:()=>true,getWindowProperties:()=>({id:18})}
const rect={screenOffset:{x:100,y:100},size:{width:300,height:240}}
const ctx={
  ui:{getHostContext:()=>({windowStage:{getMainWindowSync:()=>w}}),
      getComponentUtils:()=>({getRectangleById:()=>rect})},
  probe:{request(){return 0},callback:()=>cb,query:()=>grant,cancel(){stopped++;grant=0;return 0},
         perform(mode,x,y,win,screen,delta,due){
           assert.equal(grant,2);assert.equal(cb,2)
           assert.equal(win,focused?18:42)
           assert.equal(screen,0)
           assert(time>=due && time<=due+450)
           sent++
           return Array(counts[mode]*3).fill(0)
         }},
  events:{publish:(name,payload)=>outbound.push(payload.data)},
  window:{getWindowsByCoordinate:async()=>[w],WindowEventType:{WINDOW_INACTIVE:1,WINDOW_ACTIVE:2}},
  display:{getAllDisplays:async()=>displays},screenLock:{isScreenLocked:async()=>false},
  setInterval(){},clearInterval(){},setTimeout(){},now:()=>time
}
const outbound=[]
const input=fs.readFileSync(inputPath,'utf8')
const converted='class InputPanel {getUIContext(){return ui}\n'+input.split('struct InputPanel {')[1].split('  build()')[0]
 .replace(/@Prop @Watch\('[^']+'\) /g,'').replaceAll('@State ','')+'}\nnew InputPanel()'
const app=vm.runInNewContext(ts.transpile(converted,{target:ts.ScriptTarget.ES2020}),ctx)
const records=[]
app.onLog=(...fields)=>records.push(fields)
app.visiblePage=true
app.peer={}
function allow(){
  focused=true
  app.request()
  cb=grant=2
  app.tick()
  assert.equal(app.phase,'ready')
}
async function main(){
  app.start()
  app.request()
  cb=grant=0
  app.tick()
  assert.equal(app.phase,'idle')
  assert.equal(sent,0)
  allow()
  app.start()
  app.stop('cancel')
  assert.equal(sent,0)
  allow()
  app.start()
  app.hover=true
  time+=3000
  app.tick()
  await new Promise(resolve=>setImmediate(resolve))
  app.clicked()
  app.record(true)
  assert.equal(app.confirmed,true)
  app.connect()
  await app.receipt(outbound.pop())
  assert(app.connected && app.companion)
  async function prepare(mode){
    app.choose(true,mode)
    allow()
    app.start()
    const ticket=app.ticket
    assert.equal(outbound.pop(),ticket+'|1|'+mode+'|'+(time+8000))
    focused=false
    await app.receipt(ticket+'|3|42|0')
    time+=8000
    app.tick()
    assert.equal(app.phase,'proof')
    return ticket
  }
  function proof(id){return id+'|1|'+peerId+'|0|250|220|'+time}
  for(let mode=0;mode<counts.length;mode++){
    const id=await prepare(mode)
    await app.receipt(proof(id))
    assert.equal(app.phase,'result',app.note)
    await app.receipt(proof(id))
    const n=[0,0,17,20,26][mode]||0
    await app.receipt(id+'|2|1|'+n+'|0')
    app.record(true)
    assert.equal(app.passed,1)
  }
  assert.equal(sent,15)
  let id=await prepare(3)
  peerId=81
  await app.receipt(proof(id))
  assert.equal(app.phase,'idle')
  peerId=42
  id=await prepare(3)
  const asyncResult=app.receipt(proof(id))
  app.terminate()
  await asyncResult
  assert.equal(sent,15)
  assert(!app.connected)
  assert(!records.flat().join().includes('方案'))
  const peer=fs.readFileSync(paperPath,'utf8')
  for (const channel of ['com.creekcai.freefallpaper.TRIAL','com.creekcai.friday.RECEIPT']){
    assert(peer.includes(channel) && input.includes(channel))
  }
  console.log('PASS authorization, refusal, cancellation, verified click, handshake, all 14 modes, duplicate/stale proof, wrong window, stop and privacy')
}
main().catch(e=>{console.error(e);process.exitCode=1})
