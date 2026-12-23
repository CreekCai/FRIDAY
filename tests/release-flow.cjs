// Exercise the shipped ArkTS controller functions without a real user, device or network.
const fs=require('node:fs'),assert=require('node:assert/strict'),vm=require('node:vm')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const read=name=>fs.readFileSync('entry/src/main/ets/pages/'+name+'.ets','utf8')
function piece(src,a,b){
  const i=src.indexOf(a),j=src.indexOf(b,i+1)
  assert(i>=0 && j>i,'missing '+a)
  return src.slice(i,j)
}
const sky=read('SkyPanel'),actions=read('ActionControls')
const compile=(body,env)=>vm.runInNewContext(ts.transpile('class Page{'+body+'}\nnew Page()',
  {target:ts.ScriptTarget.ES2022}),env)
const timers=new Map()
let serial=0
const clock={setTimeout(fn,ms){timers.set(++serial,{fn,ms});return serial},clearTimeout(id){timers.delete(id)},clearInterval(){}}
let settled=0
const ui=compile(piece(actions,'  private reflect()','  build()'),clock)
ui.settled=()=>settled++
ui.busy=true;ui.success=false;ui.reflect()
assert(!ui.checked && ui.compacted() && !timers.size)
ui.busy=false;ui.reflect()
assert(!ui.checked && !ui.compacted())
ui.success=true;ui.reflect()
assert(ui.checked && timers.get(ui.timer).ms===480)
const old=timers.get(ui.timer)
ui.busy=true;ui.reflect();old.fn()
assert(!ui.checked && !settled && !timers.size)
ui.busy=false;ui.reflect();timers.get(ui.timer).fn()
assert.equal(settled,1)
ui.aboutToDisappear()
assert(!timers.size)
assert.match(actions,/if\(this\.available && !this\.compacted\(\)\)this\.run\(\)/)
assert.match(actions,/duration:this\.reducedMotion\?0:180/)
assert.match(actions,/translate\(\{x:\(100\*this.selected\)/)
assert.match(actions,/已选择.*未选择/)
const index=read('Index')
assert.match(index,/offAnimationReduceStateChange\(this.motionChange\)/)
assert.equal((index.match(/action:'com.creekcai.friday.SHOW_MAIN'/g)||[]).length,2)
assert(!/com\.creekcai\.freefallcontrol|START_CONTROL/.test(read('../EntryAbility')))
assert(!/InputPanel|CapturePanel|CompatPanel|EditorPanel|this\.questions\(|this\.drive\(/.test(index+sky))
const profiles=JSON.parse(fs.readFileSync('build-profile.json5'))
assert.deepEqual(profiles.modules.map(m=>m.name),['entry'])
const noop=()=>{}
function session(){
  const env={...clock,VoiceSession:class{
    constructor(ctx,driver,id,run,note){this.note=note}
    confirmed(){return this.ack}
    stop(){}
  }}
  const page=compile(piece(sky,'  private bindVoice(','  private map?:')+
    piece(sky,'  private finishStart(','  private async finishSpeech(')+
    piece(sky,'  private async voiceLaunch(','  private barAction('),env)
  let authorized=false
  const driver={voiceTurn:()=>2,voiceActive:()=>true,configureVoice:noop,stop:noop}
  Object.assign(page,{visible:true,pane:'home',desktop:true,speech:true,epoch:7,mainCtx:noop,
    output:{close:noop,begin:noop},lease:{live:()=>authorized,pause:noop,release:noop},
    client:{signedIn:()=>true,cancel:noop},refreshTray:noop,login:'in',clearFeedback:noop,
    onLog:noop,speakStatus:noop,report:noop,readFeedback:noop,onShare:noop,driver,
    authorize(){return new Promise(resolve=>page.answer=resolve)}})
  page.bindVoice(driver,7)
  page.allow=()=>authorized=true
  return page
}
async function run(){
  for(const revoked of [false,true]){
    const page=session()
    const attempt=page.voiceLaunch()
    const pending=timers.get(page.startTimer)
    assert.equal(pending.ms,90000)
    const first=page.answer
    await page.voiceLaunch()
    assert.equal(page.answer,first,'duplicate start')
    const voice=page.voice
    voice.note('voiceMic','open',0)
    assert(!page.startOK)
    page.connected=true;page.busy=true
    voice.ack=true;voice.note('voiceAck','ready',0)
    assert(!page.startOK,'no frame')
    page.published=true
    if(!revoked)page.allow()
    voice.note('voiceAck','ready',0)
    assert.equal(page.startOK,!revoked)
    assert(!page.starting && !timers.size)
    pending.fn()
    assert.equal(page.startOK,!revoked)
    page.disconnect('stop')
    voice.note('voiceAck','late',0)
    assert(!page.startOK && !page.starting)
    first(false);await attempt
  }
  const page=session()
  const a=page.voiceLaunch()
  const stale=page.answer,expired=timers.get(page.startTimer)
  page.disconnect('cancel')
  const b=page.voiceLaunch()
  stale(false);expired.fn();await a
  assert(page.starting && page.launching)
  timers.get(page.startTimer).fn()
  assert(!page.startOK && !page.starting && !page.busy && !page.launching && !timers.size)
  assert.match(page.launchWarning,/超时/)
  page.answer(false);await b
  console.log('PASS start requires live grants, video and voice ACK, expiry, cancelled and stale callbacks, duplicate gate, reduced motion and main-only routing')
}
run().catch(e=>{console.error(e);process.exitCode=1})

const back=read('BackButton')
assert(back.includes('app.media.ff_back') && back.includes("Text('返回')"))
assert(index.includes('BackButton({goBack:()=>this.showLogs(false)})') && sky.includes('BackButton({available:'))
assert(!/Button\('返回'/.test(index+sky))
const settings=piece(sky,'  settings(){','  @Builder')
assert(settings.indexOf("Text('关于 FRIDAY')")>settings.lastIndexOf('this.linkRow('))
assert(settings.includes('justifyContent(FlexAlign.Center).margin({top:20})'))
const about=read('About')
assert(about.includes('https://github.com/CreekCai/FRIDAY') && about.includes('this.project(sourceUrl)') && about.includes('this.project(upstream)'))
