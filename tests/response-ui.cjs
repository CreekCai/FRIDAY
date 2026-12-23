// Use production preference storage, signaling, feedback translation and UI
// callbacks. No network traffic, device capture or real account is involved.
const assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=name=>fs.readFileSync('entry/src/main/ets/pages/'+name+'.ets','utf8')
const part=(s,a,b)=>{const i=s.indexOf(a),j=s.indexOf(b,i+1);assert(i>=0&&j>i);return s.slice(i,j)}
const compile=(s,context={})=>vm.runInNewContext(ts.transpile(s.replace(/^import .*$/gm,'').replace(/^export /gm,''),
  {target:ts.ScriptTarget.ES2022}),context)
const values=new Map()
let writes=0,failWrite=false
const preferences={getPreferencesSync:(ctx,opts)=>{
  assert.equal(opts.name,'control_settings')
  return {getSync:(key,def)=>values.get(key)??def,putSync:(k,v)=>values.set(k,v),flushSync(){if(failWrite)throw Error('disk');writes++}}
}}
const Settings=compile(src('ControlSettings')+'\nControlSettings',{preferences})
const Client=compile(src('SkyClient')+'\nSkyClient')
const sky=src('SkyPanel')
const config=part(sky,'  settings(){','  @Builder')
assert(!/语音控制验收|问答|测试与诊断/.test(config))
assert.match(config,/操作速度/)
assert.match(config,/语音控制时允许覆盖剪贴板/)
assert.match(config,/this\.chooseVoiceClipboard\(value\)/)
assert.match(config,/this.speedSelector\('连续操作'/)
assert.match(sky,/client\.answer\(offer,this.desktop,this.speech,this.options.reasoning\(\)\)/)
assert.match(sky,/this.driver.setPace\(this.options.interval\(\)\)/)
assert.match(sky,/this\.bubble\(\)/)
const panel=compile('class Screen{\n'+part(sky,'  private restorePreferences()', '  private summary()')+
  part(sky,'  private async js(', '  private async connect(')+'}\nnew Screen()')
const bar=compile('class Bar{\n'+part(src('VoiceBar'),'  private statusVisible()', '  @Builder')+'}\nnew Bar()')
const logs=[]
let updates=0
const sdp='v=0\r\nm=video\r\na=rtpmap:127 H264/90000\r\nm=application\r\n'
const client=new Client()
let request
client.signal=async raw=>{request=JSON.parse(raw);return JSON.stringify({transport:{sdp}})}
async function main(){
  Object.assign(panel,{options:new Settings(),mainCtx(){},visible:true,saving:0,feedbackGeneration:0,
    feedbackRevision:-1,epoch:3,onLog:(...a)=>logs.push(a),syncBar(){updates++}})
  panel.restorePreferences()
  assert.equal(panel.effort,2);assert.equal(panel.pace,0)
  assert.equal(panel.voiceClipboard,true,'default on for new and upgraded installations')
  for(const [i,effort] of ['none','xlow','low','medium','high'].entries()){
    await panel.chooseSpeed(true,i)
    await panel.chooseSpeed(false,i%3)
    panel.options=new Settings();panel.restorePreferences()
    assert.equal(panel.effort,i);assert.equal(panel.pace,i%3)
    assert.equal(panel.options.interval(),[0,350,700][i%3])
    await client.answer(sdp,true,i%2===0,panel.options.reasoning())
    assert.equal(request.session.computer.reasoning_effort,effort)
    assert.match(request.session.context,/text1/)
  }
  assert.equal(writes,10)
  await panel.chooseVoiceClipboard(false)
  await panel.chooseSpeed(false,1)
  panel.options=new Settings();panel.restorePreferences()
  assert.equal(panel.voiceClipboard,false)
  panel.busy=true;await panel.chooseSpeed(false,2);await panel.chooseVoiceClipboard(true);assert.equal(writes,12)
  assert.equal(panel.voiceClipboard,false)
  panel.busy=false;await panel.chooseVoiceClipboard(true)
  panel.options=new Settings();panel.restorePreferences()
  assert.equal(panel.voiceClipboard,true)
  assert.equal(panel.alternatePaste,false)
  await panel.chooseAlternatePaste(true)
  panel.options=new Settings();panel.restorePreferences()
  assert.equal(panel.alternatePaste,true)
  panel.busy=true;await panel.chooseAlternatePaste(false);panel.busy=false
  assert.equal(panel.alternatePaste,true)
  failWrite=true
  await panel.chooseVoiceClipboard(false)
  assert.equal(panel.voiceClipboard,true)
  assert.equal(values.get('voiceClipboard'),true)
  assert.match(panel.prefWarning,/未能保存/)
  const prior=panel.effort
  await panel.chooseSpeed(true,1)
  assert.equal(panel.options.effort,prior)
  assert.equal(values.get('effort'),prior)
  failWrite=false
  for(const i of [4,0,1,0,4,0])panel.chooseSpeed(true,i)
  panel.options=new Settings();panel.restorePreferences()
  assert.equal(panel.effort,0)
  const original=preferences.getPreferencesSync
  preferences.getPreferencesSync=()=>{throw Error('store unavailable')}
  panel.restorePreferences()
  assert.equal(panel.voiceClipboard,false,'never override a possible saved opt-out with an unreadable preference')
  assert(panel.prefWarning)
  preferences.getPreferencesSync=original
  values.set('effort',99);values.set('pace',-1)
  panel.options=new Settings();panel.restorePreferences()
  assert.equal(panel.options.interval(),0);assert.equal(panel.options.reasoning(),'low')
  await client.answer(sdp,true,true,'invalid')
  assert.equal(request.session.computer.reasoning_effort,'low')
  let current={revision:1,reply:'',safety:'',label:'正在打开计算器'}
  const scripts=[]
  const controller=panel.controller={runJavaScript:async script=>{
    scripts.push(script)
    return JSON.stringify(JSON.stringify(current))
  }}
  await panel.readFeedback(3)
  assert.equal(panel.bubble(),'Skydive · AI 生成 · 正在打开计算器')
  current={...current,revision:2,reply:'计算结果 42\n已完成 <b>42</b>'}
  await panel.readFeedback(3)
  assert.equal(panel.bubble(),'Skydive · AI 生成 · 计算结果 42\n已完成 <b>42</b>')
  assert.equal(panel.feedback,current.reply)
  bar.view={mic:true,status:'正在听 · 画面发送中',feedback:panel.bubble()}
  assert(bar.statusVisible())
  current={...current,revision:3,safety:'操作被阻止，测试原因'}
  await panel.readFeedback(3)
  assert.equal(panel.bubble(),'Skydive · AI 生成 · 操作被阻止，测试原因')
  current={...current,revision:2,reply:'迟到'}
  await panel.readFeedback(3)
  assert.equal(updates,3)
  current={...current,revision:4,safety:''}
  const pending=panel.readFeedback(3)
  panel.clearFeedback()
  await pending;assert.equal(panel.bubble(),'')
  const old=panel.readFeedback(3)
  panel.epoch=4
  await old;assert.equal(panel.feedback,'')
  current={revision:5,reply:'已结束',safety:'',label:''}
  await panel.readFeedback(4,true)
  assert.equal(panel.feedback,'已结束')
  assert.equal(scripts.at(-1),'sky.closeFeedback(3,3)')
  controller.runJavaScript=async()=>'{bad'
  await panel.readFeedback(4)
  assert.equal(panel.feedback,'已结束')
  assert(!/已结束|<b>|迟到|计算结果|计算器|测试原因/.test(JSON.stringify([logs,[...values],scripts])))
  console.log('PASS native feedback, terminal race, interruption, privacy, 5 reasoning modes, 3 saved speed choices, settings')
}
main().catch(error=>{console.error(error);process.exitCode=1})
