// No cloud, secrets, OS input, screen capture, or real playback.
const assert=require('node:assert/strict')
const fs=require('node:fs'),vm=require('node:vm')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const page=name=>fs.readFileSync('entry/src/main/ets/pages/'+name+'.ets','utf8')
const run=(source,env)=>vm.runInNewContext(ts.transpile(source.replace(/^import .*$/gm,'').replace(/^export /gm,''),
  {target:ts.ScriptTarget.ES2022}),env)
const values=new Map(),vault=new Map(),spoken=[],logs=[],echo=[]
let blocked=false,unblock,failNext=false,late,failWrite='',failFlush=false,flushes=0
const previewTimers=new Map()
const asset={Tag:{ALIAS:1,SECRET:2,ACCESSIBILITY:3,SYNC_TYPE:4,CONFLICT_RESOLUTION:5,RETURN_TYPE:6},
  Accessibility:{DEVICE_UNLOCKED:22},SyncType:{NEVER:23},ConflictResolution:{OVERWRITE:24},ReturnType:{ALL:25},
  ErrorCode:{NOT_FOUND:99},
  addSync(a){
    assert.equal(a.get(3),22);assert.equal(a.get(4),23)
    vault.set(Buffer.from(a.get(1)).toString(),a.get(2).slice())
  },
  querySync(q){
    if(blocked)throw {code:222}
    const v=vault.get(Buffer.from(q.get(1)).toString())
    if(!v)throw {code:99}
    return [new Map([[2,v.slice()]])]
  },
  removeSync(q){vault.delete(Buffer.from(q.get(1)).toString())}
}
const env={preferences:{getPreferencesSync:()=>({
    getSync:(k,d)=>values.get(k)??d,hasSync:k=>values.has(k),deleteSync:k=>values.delete(k),
    putSync(k,v){if(k===failWrite){failWrite='';throw Error('write')}values.set(k,v)},
    flushSync(){flushes++;if(failFlush){failFlush=false;throw Error('disk')}},
    async flush(){}
  })},
  clearInterval,setTimeout:(fn,ms)=>{
    if(ms===45000){previewTimers.set(fn,fn);return fn}
    const t=setTimeout(fn,ms);if(ms>1000)t.unref();return t
  },clearTimeout(t){if(!previewTimers.delete(t))clearTimeout(t)},asset,Uint8Array,
  util:{TextEncoder:class{encodeInto(s){return new TextEncoder().encode(s)}},
    TextDecoder:{create:()=>({decodeToString:b=>new TextDecoder().decode(b)})}}}
const key='sk-'+'offline-simulation'
class Engine {
  async warm(){this.warmed=true}
  stop(){this.warmed=false}
  async speak(text,cfg,onPlaying,secret){
    this.timing('request')
    spoken.push([this.local?'local':'cloud',text])
    if(this.local)assert(!secret)
    else assert.equal(secret,key)
    if(failNext){failNext=false;throw Error('模拟失败')}
    this.timing('first')
    onPlaying()
    if(this.hold){
      this.hold=false;late=onPlaying
      await new Promise(r=>unblock=r)
    }
  }
}
env.QwenTtsClient=Engine
env.HarmonyLocalTtsClient=class extends Engine{local=true}
const {SpeechPreferences,SpeechKey,SpeechOutput,readable,validWorkspace,validVoice}=run(
  page('SpeechSettings')+'\n'+page('SpeechOutput')+'\n;({SpeechPreferences,SpeechKey,SpeechOutput,readable,validWorkspace,validVoice})',env)
const wait=()=>new Promise(r=>setTimeout(r,65))
const o=new SpeechOutput()
o.metric=(...m)=>logs.push(m)
o.echo=v=>echo.push(v)
let seq=0
const line=(text,final=true,task=1,turn=1)=>({text,final,task,turn,seq:++seq,at:Date.now()})
const send=(...lines)=>o.accept(7,1,lines)
const last=()=>spoken.at(-1)?.[1]
async function main(){
  const p=o.prefs
  const unavailable=new SpeechPreferences()
  unavailable.local=true;unavailable.enabled=true;unavailable.protectCloud=false
  assert(!unavailable.save() && !unavailable.local && !unavailable.enabled && unavailable.protectCloud)
  const consent=new SpeechPreferences()
  assert(consent.load({}))
  consent.protectCloud=false
  consent.verified=consent.testedCloud=consent.profile()
  consent.enabled=true
  assert(consent.save())
  failFlush=true
  assert(!consent.resetCloudConsent())
  assert(consent.enabled && !consent.protectCloud)
  assert(consent.resetCloudConsent())
  assert(consent.load({}) && !consent.enabled && consent.protectCloud && !consent.testedCloud)
  consent.local=true
  consent.verified=consent.profile()
  consent.enabled=true
  consent.protectCloud=false
  assert(consent.save() && consent.resetCloudConsent())
  assert(consent.load({}) && consent.enabled && consent.local && consent.protectCloud)
  values.clear();flushes=0
  assert(readable('Your document is now ready for review.'))
  for(const sample of ['解锁码是 AB12。','张三的病历是感冒。','屏幕显示客户王明的合同。'])assert(!readable(sample))
  assert(p.load({}));assert(!p.enabled&&!p.local&&!p.fallback&&!p.finalOnly)
  assert.equal(p.speed,1);assert.equal(p.region,'cn-beijing')
  o.begin(7,1);send(line('禁用。'));await wait();assert.equal(spoken.length,0)
  for(const s of ['sk-not-a-workspace','my@host','bad.host','foo/','https://bad','a\nb'])assert(!validWorkspace(s))
  assert(!validVoice('sk-bad'));assert(!validVoice('a/b'))
  p.workspace='ws-example'
  assert.match(await o.preview(),/Key/)
  SpeechKey.put(p.region,key)
  assert.equal(SpeechKey.get('ap-southeast-1'),'')
  assert.equal(SpeechKey.get(p.region),key)
  blocked=true;assert.throws(()=>SpeechKey.get(p.region),/解锁/);blocked=false
  p.cloudVoice='my-test-voice'
  assert(!p.validated())
  assert.equal(await o.preview(),'')
  assert(p.validated());assert(!p.enabled)
  p.enabled=true;await p.save()
  const reopened=new SpeechPreferences()
  assert(reopened.load({}));assert(reopened.enabled);assert.equal(reopened.cloudVoice,p.cloudVoice)
  reopened.region='ap-southeast-1';assert(!reopened.validated())
  assert(!JSON.stringify([...values]).includes(key))
  assert(!JSON.stringify(logs).includes(key))
  assert.equal(spoken.length,1)
  assert(!p.canSwitch())
  p.local=true
  assert.equal(await o.preview(),'')
  assert(p.canSwitch())
  await p.save()
  failFlush=true
  o.changeEngine()
  assert(p.local && p.canSwitch() && o.warning.includes('未保存'))
  assert.equal(values.get('local'),true)
  o.changeEngine()
  assert(!p.local&&p.enabled&&p.validated())
  spoken.length=0;echo.length=0
  o.begin(7,1)
  const entries=Array.from({length:72},(_,i)=>'进度'+i+'。')
  o.cloud.hold=true
  send({...line(entries.slice(0,4).join(''),false),at:Date.now()-9000})
  await wait();assert(o.playing)
  send(...entries.slice(4).map(t=>line(t,false)),line('进度完成。'))
  unblock();await wait()
  assert.deepEqual(spoken.map(s=>s[1]),[...entries,'进度完成。'])
  o.close();spoken.length=0
  o.begin(7,1)
  const a=line('正在打开。尚未',false)
  send(a,a,line('正在打开。尚未完成。',false))
  await wait()
  assert.deepEqual(spoken.map(s=>s[1]),['正在打开。','尚未完成。'])
  send(line('正在打开。尚未完成。结果是 42。The result is 42. 结束'))
  await wait()
  assert.deepEqual(spoken.slice(2).map(s=>s[1]),['结果是 42。','The result is 42.','结束'])
  const count=spoken.length
  send(line('结束'),line('旧进度。',false),line('错误轮次。',true,1,2))
  o.accept(6,1,[line('旧会话。')])
  await wait();assert.equal(spoken.length,count)
  for(const secret of ['验证码 1234','API Key abc','sk-example','邮箱 foo@bar','支付口令','屏幕上显示','https://test','{"tool":"a"}','推理过程','“摘录”','卡号 12 34 56 78','PassWord x','<speak>'])
    assert(!readable(secret),secret)
  p.finalOnly=true
  send(line('下一任务。',false,2),line('密码是 abc。',true,2))
  await wait();assert.equal(spoken.length,count)
  o.cloud.hold=true
  send(line('等待打断。不要补播。',true,2))
  await wait();assert(o.playing);assert.equal(last(),'等待打断。')
  send(line('第三轮。',true,3))
  assert(o.playing)
  const firstWait=o.whenIdle(),secondWait=o.whenIdle()
  unblock();await Promise.all([firstWait,secondWait])
  assert(!o.playing);assert.equal(last(),'第三轮。')
  assert.equal(spoken.at(-2)[1],'不要补播。')
  send(line('迟到。',true,2));await wait();assert.equal(last(),'第三轮。')
  o.toggleMute();send(line('跳过静音。',true,4));o.toggleMute()
  send(line('跳过静音。新的结果。',true,4))
  await wait();assert.equal(last(),'新的结果。');assert(!spoken.some(s=>s[1]==='跳过静音。'))
  o.close()
  assert.equal(echo.filter(Boolean).length,echo.filter(x=>!x).length)
  p.finalOnly=false;p.fallback=true;o.begin(7,1)
  failNext=true;send(line('第一句故障。第二句正常。'))
  await wait()
  assert.deepEqual(spoken.slice(-2),[['cloud','第一句故障。'],['local','第二句正常。']])
  assert(o.warning.includes('本地'));o.close()
  p.local=true;p.fallback=false;p.verified=p.profile()
  SpeechKey.clear(p.region);assert.equal(SpeechKey.get(p.region),'')
  const calls=p.calls
  o.begin(7,1);send(line('只在本机朗读。'));await wait()
  assert.deepEqual(spoken.at(-1),['local','只在本机朗读。'])
  assert.equal(p.calls,calls)
  send(line('立即取消。',true,2));o.interrupt()
  await wait();assert.equal(last(),'只在本机朗读。')
  o.begin(7,1);failNext=true;send(line('离线失败。后续禁止付费。'))
  await wait();assert.equal(p.calls,calls)
  assert(!spoken.some(s=>s[1]==='后续禁止付费。'))
  assert(!JSON.stringify([...values,logs]).includes('只在本机朗读'))
  // Exercise the real settings controller without ArkUI or external services.
  const source=page('SpeechPanel')
  const model=source.slice(0,source.indexOf('  @Builder')).replace('@Component','')
    .replace('export struct SpeechPanel','class SpeechPanel').replaceAll('@State ','')
  const view=run(model+'}\nnew SpeechPanel()',env)
  const vp=view.output.prefs
  values.clear();vp.load({})
  view.aboutToAppear()
  assert(!view.configured&&!vp.enabled)
  failFlush=true
  view.changeEngine(true)
  assert(!vp.local && view.error.includes('未能保存'))
  assert.equal(values.size,0)
  view.toggle(true);assert(!vp.enabled&&view.error)
  assert(validWorkspace(''))
  view.keyDraft=key;view.updateKey(false)
  assert(view.configured&&!view.keyDraft)
  view.toggle(true);assert(vp.enabled&&vp.validated()&&!vp.workspace)
  const beforeWrite=JSON.stringify([...values])
  failWrite='verified'
  view.changeRegion('ap-southeast-1')
  assert(vp.enabled && view.configured && vp.region==='cn-beijing' && view.error.includes('未能保存'))
  assert.equal(JSON.stringify([...values]),beforeWrite)
  failFlush=true
  vp.protectCloud=false
  assert(!view.persist())
  assert(vp.protectCloud && values.get('protectCloud'))
  failFlush=true
  view.keyDraft='sk-test-replacement'
  view.updateKey(false)
  assert.equal(SpeechKey.get(vp.region),key)
  assert(vp.enabled && view.error.includes('未能保存'))
  const previousFlushes=flushes
  view.editSpace('my')
  view.editSpace('my-space')
  assert(!vp.enabled)
  assert(view.commitSpace())
  assert.equal(flushes,previousFlushes+2)
  assert.equal(values.get('workspace'),'my-space')
  view.editSpace('sk-unsafe')
  assert(!view.commitSpace())
  assert(!JSON.stringify([...values]).includes('sk-unsafe'))
  view.editSpace('')
  assert(view.commitSpace())
  view.toggle(true);assert(vp.enabled)
  view.chooseCloud(4);view.toggle(true);assert(!vp.enabled);view.code='sk-unsafe';await view.preview();assert(view.error)
  view.code='custom_test';await view.preview();assert(view.verified)
  view.toggle(true);assert(vp.enabled)
  view.changeRegion('ap-southeast-1')
  assert(!vp.enabled&&!view.configured&&!view.verified)
  view.changeRegion('cn-beijing')
  assert(view.configured)
  view.toggle(true)
  failFlush=true
  view.updateKey(true);assert(!view.configured && !vp.enabled && view.error.includes('已清除'))
  view.changeEngine(true)
  for(let n=0;n<10;n++)view.changeEngine(n%2===1)
  assert.equal(vp.local,true)
  assert.equal(values.get('local'),true)
  view.output.local.hold=true
  const stop=view.preview()
  assert(view.testing && !view.previewOK)
  const once=spoken.length
  await view.preview()
  assert.equal(spoken.length,once)
  assert.equal(previewTimers.size,1)
  view.stopTest()
  assert(!view.testing && !view.previewOK && !previewTimers.size)
  await view.preview()
  assert(view.previewOK && view.verified)
  unblock()
  await stop
  assert(!view.testing && view.previewOK && !previewTimers.size)
  view.output.local.hold=true
  const timed=view.preview()
  assert(view.testing && !view.previewOK)
  for(const expire of previewTimers.values())expire()
  assert(!view.testing && view.error.includes('超时') && !view.previewOK)
  unblock()
  await timed
  assert(!view.testing && view.error.includes('超时') && !previewTimers.size)
  failNext=true
  await view.preview()
  assert(!view.testing && !view.previewOK && view.error.includes('模拟失败'))
  console.log('PASS partial writes, failed flush, privacy and key rollback, rapid switches, duplicate preview, cancel, timeout, late result')
  view.toggle(true);assert(vp.enabled&&vp.validated())
  view.toggle(false)
  await view.preview();view.toggle(true);assert(vp.enabled&&vp.local)
  view.toggle(false);assert(!vp.enabled)
  view.output.local.hold=true
  const leaving=view.preview()
  view.output.startSession({})
  view.output.muted=true
  view.aboutToDisappear()
  assert(view.output.muted)
  unblock()
  await leaving
  assert(!view.testing && !view.previewOK && !previewTimers.size)
  assert.equal((source.match(/Segments\(\{/g)||[]).length,3)
  assert.match(source,/SubmitButton\(\{label:this.p.local/)
  const saved=new SpeechPreferences()
  assert(saved.load({}))
  saved.enabled=true;saved.local=true;saved.verified=saved.profile()
  saved.speed=1.4;saved.volume=77;saved.finalOnly=true
  await saved.save()
  o.muted=true
  assert(o.startSession({}))
  assert(!o.muted && p.enabled && p.local && p.finalOnly)
  assert.equal(p.speed,1.4);assert.equal(p.volume,77)
  o.begin(7,1);const before=spoken.length
  send(line('首段。',false),line('尾段。'));await wait()
  assert.deepEqual(spoken.slice(before).map(s=>s[1]),['尾段。'])
  saved.enabled=false;await saved.save();o.startSession({});assert(!p.enabled)
  saved.enabled=true;saved.finalOnly=false;await saved.save()
  o.startSession({});o.begin(7,1)
  send({...line('无标点进度',false),whole:true},line('已结束。'));await wait()
  assert.deepEqual(spoken.slice(-2).map(s=>s[1]),['无标点进度','已结束。'])
  o.close()
  assert(p.protectLocal&&p.protectCloud)
  const rawLine=()=>({...line(''),notice:true,original:'测试内容：样例 12345。'})
  o.begin(7,1);send(rawLine());await o.whenIdle()
  assert.equal(last(),'另有内容，请在屏幕上查看。')
  p.protectLocal=false;await p.save()
  o.startSession({});assert(!p.protectLocal&&p.protectCloud)
  o.begin(7,1);send(rawLine());await o.whenIdle()
  assert.deepEqual(spoken.at(-1),['local','测试内容：样例 12345。'])
  o.close();p.local=false;p.verified=p.profile()
  SpeechKey.put(p.region,key)
  o.begin(7,1);send(rawLine());await o.whenIdle()
  assert.equal(last(),'另有内容，请在屏幕上查看。')
  o.close();p.protectCloud=false;await p.save();o.startSession({})
  o.begin(7,1);send(rawLine());await o.whenIdle()
  assert.deepEqual(spoken.at(-1),['cloud','测试内容：样例 12345。'])
  assert(!JSON.stringify([...values,logs]).includes('样例 12345'))
  o.close();p.local=true;p.verified=p.profile();await p.save()
  console.log('PASS cloud original opt-in, separate engine protection, restart, no text in logs or preferences')
  const sky=page('SkyPanel')
  const methods=sky.slice(sky.indexOf('  private async readFeedback('),sky.indexOf('  private bubble('))+
    sky.slice(sky.indexOf('  private finishStart('),sky.indexOf('  private signOut('))
  const host=run('class Host{'+methods+'}\nnew Host()',env)
  const noop=()=>{}
  let dismissed=0,stopped=0
  const setup=()=>{
    o.begin(7,1)
    Object.assign(host,{epoch:7,visible:true,desktop:true,speech:true,busy:true,output:o,floatingSession:true,
      feedbackRevision:1,feedbackGeneration:0,driver:{stop:()=>stopped++},voice:{stop:()=>stopped++},
      client:{cancel:noop,signedIn:()=>true},onLive:noop,lease:{pause:()=>stopped++},syncBar:noop,
      js:async script=>{assert.equal(script,'sky.closeFeedback(7,1,1)');return JSON.stringify({
        revision:1,reply:'最后一句。',label:'',safety:'',speech:[line('最后一句。')]})},
      refreshTray:noop,report:noop,onLog:noop,releaseBar:()=>dismissed++})
  }
  setup();o.local.hold=true
  send(line('还在说。还有一句。'))
  await wait();host.disconnect('自动结束',0,false,true)
  assert.equal(stopped,3);assert.equal(dismissed,0)
  await wait();assert(o.playing);unblock();await wait()
  assert.deepEqual(spoken.slice(-3).map(s=>s[1]),['还在说。','还有一句。','最后一句。'])
  assert.equal(dismissed,1)
  setup();o.local.hold=true;send(line('打断前。不得继续。'));await wait()
  host.disconnect('自动结束',0,false,true);await wait();host.disconnect('主动停止')
  unblock();await wait();assert.equal(last(),'打断前。');assert.equal(dismissed,2)
  assert(logs.some(a=>a[0]==='ttsCancel')&&logs.some(a=>a[0]==='ttsFirst'))
  console.log('PASS immediate capture shutdown, drain before dismissal, explicit stop during drain')

  // Feed real cumulative snapshots into the panel while the renderer is held.
  const panelCode=sky.slice(sky.indexOf('  private prepareOutput('),sky.indexOf('  @State private effort'))+
    sky.slice(sky.indexOf('  private clearFeedback('),sky.indexOf('  private summary('))
  const panel=run('class Panel{'+panelCode+'}\nnew Panel()',env)
  const output=new SpeechOutput()
  let snapshot,revision=0
  const frames=[]
  Object.assign(panel,{output,epoch:8,visible:true,feedbackRevision:-1,feedbackGeneration:0,
    driver:{voiceActive:()=>true,voiceTurn:()=>1},mainCtx:noop,onLog:noop,
    js:async()=>JSON.stringify(snapshot),syncBar:()=>frames.push(panel.bubble())})
  panel.prepareOutput()
  Object.assign(output.prefs,{enabled:true,local:true,finalOnly:false,protectLocal:true})
  output.prefs.verified=output.prefs.profile()
  const show=async(reply,speech=[],safety='')=>{
    snapshot={revision:++revision,reply,speech,label:'',safety}
    await panel.readFeedback(8)
    return panel.bubble()
  }
  output.local.hold=true
  const first='第一句。',second='第二句。',third='第三句。'
  const both=first+'\n'+second
  await show(first,[line(first,false)])
  await wait()
  assert(output.playing)
  assert.equal(await show(both,[line(second,false)]),'Skydive · '+both)
  output.local.hold=true
  unblock();await wait()
  assert.equal(frames.at(-1),'Skydive · '+second)
  assert(output.playing)
  unblock();await output.whenIdle()
  assert.equal(frames.at(-1),'')
  assert.equal(panel.feedback,both)
  assert.equal(await show(both+'\n'+third,[line(third)]),'Skydive · '+third)
  await output.whenIdle()
  assert.equal(panel.bubble(),'')
  assert.equal(await show(both+'\n'+third,[],'请确认操作'),'Skydive · 请确认操作')
  assert.equal(await show(both+'\n'+third),'')
  output.local.hold=true
  assert.equal(await show(first+second,[line(first+second,true,2)]),'Skydive · '+first+second)
  await wait()
  output.suspend();unblock();await wait()
  assert.equal(panel.bubble(),'Skydive · '+first+second)
  output.prefs.finalOnly=true
  await show(both,[line(first,false,3),line(second,true,3)])
  await output.whenIdle()
  assert.equal(panel.bubble(),'')
  assert.equal(panel.feedback,both)
  const hidden='需要查看的原文 12345。'
  await show(hidden,[{...line('',true,4),original:hidden,notice:true}])
  await output.whenIdle()
  assert.equal(panel.bubble(),'')
  assert.equal(panel.feedback,hidden)
  const progress='正在打开微信',result='微信已打开'
  const chat=progress+'\n'+result
  const barSource=page('VoiceBar')
  const bar=run('class Bar{'+barSource.slice(barSource.indexOf('  private present()'),barSource.indexOf('  @Builder',barSource.indexOf('  private present()')))+'}\nnew Bar()',env)
  const rendered=[]
  bar.owner={present:text=>rendered.push(text)}
  const render=(status='正在听')=>{
    bar.view={feedback:panel.bubble(),status:panel.barSummary(status),mic:true,active:true}
    bar.present()
    return rendered.at(-1)
  }
  assert.equal(await show(progress,[{...line(progress,false,5),whole:true}]),'Skydive · '+progress)
  output.local.hold=true
  assert.equal(await show(chat,[line(result,true,5)]),'Skydive · '+result)
  assert.equal(render(),'Skydive · '+result)
  await wait()
  assert(output.playing)
  assert.equal(render(),'Skydive · '+result)
  unblock();await output.whenIdle()
  assert.equal(render(),'')
  assert.equal(render('已发送单击 · 第 1 步'),'')
  assert.equal(panel.feedback,chat)
  snapshot={revision:++revision,reply:'',speech:[],label:progress,safety:''}
  await panel.readFeedback(8)
  assert.equal(render(),'')
  assert.equal(render('连接失败'),'连接失败')
  await show(chat,[],'安全检查已阻止操作')
  assert(render().includes('安全检查'))
  await show(chat)
  assert.equal(render(),'')
  snapshot.speech=[{...line(progress,false,6),whole:true}]
  await panel.readFeedback(8)
  assert(render().includes(progress))
  const tail='请查看。'
  assert.equal(await show(chat+'\n'+tail,[line(result,true,6),line(tail,true,6)]),'Skydive · '+result+'\n'+tail)
  await output.whenIdle()
  assert.equal(render(),'')
  output.prefs.finalOnly=false
  output.local.hold=true
  assert.equal(await show(chat,[{...line(progress,false,7),whole:true},line(result,true,7)]),'Skydive · '+chat)
  await wait()
  assert.equal(render(),'Skydive · '+chat)
  output.local.hold=true
  unblock();await wait()
  assert.equal(render(),'Skydive · '+result)
  unblock();await output.whenIdle()
  assert.equal(render(),'')
  console.log('PASS WeChat progress, result arrival and idle collapse in both reading modes')
  output.close()
  assert.equal(render(),'')
  output.begin(8,2)
  assert(!output.replyFinished())
  output.begin(8,1)
  failNext=true
  await show(third,[line(third,true,7)])
  await output.whenIdle()
  assert.equal(output.unread(third),third)
  output.close()
  console.log('PASS floating reply: playback completion, cumulative updates, safety, interruption, new task, text-only and failure')
  assert(sky.indexOf('ff_account')<sky.indexOf('ff_speaker'))
  assert(sky.indexOf('this.output.startSession(')<sky.indexOf('this.client.spokenSummaries='))
  console.log('PASS delayed progress, long queue, settings reload without restart, menu order')
  assert(!JSON.stringify([...values]).includes(key))
  console.log('PASS settings controller: key-only presets, custom preview gate, explicit enable, clear, regional changes, custom ID, local mode, verified switching')
  console.log('PASS opt-in, regional secure keys, restart, streaming dedupe, three tasks, interruption, late events, mute, privacy and one-way fallback')
}
main().catch(e=>{console.error(e);process.exitCode=1})
