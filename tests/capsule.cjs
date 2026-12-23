// Offline: run the real controller from the single-row UI. No OS input.
const assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=fs.readFileSync('entry/src/main/ets/pages/VoiceBar.ets','utf8')
const model=src.split('struct VoiceBar {')[1].split('  @Builder')[0].replace(/@State /g,'')
const actions=[],notices=[]
let update,pick,tick
const ctrl={listen(sink,tap){update=sink;pick=tap},unlisten(sink){assert.equal(update,sink)},
  click(k){actions.push(k)},present(text,menu){notices.push({text,menu})}}
const env={FloatHost:{current:ctrl},BarState:class{},
 setTimeout(fn){tick=fn;return 1},clearTimeout(){tick=undefined}}
const view=vm.runInNewContext(ts.transpile('class Bar{ getUIContext(){return {runScopedTask:f=>f()}}'+model+'}\nnew Bar()', {target:ts.ScriptTarget.ES2022}),env)
view.aboutToAppear()
const state=(status,extra={})=>update({ready:true,status,mic:false,active:false,paused:false,feedback:'',...extra})
state('正在连接 Skydive',{ready:false,starting:true});assert(view.pending())
state('画面发送中 · 点开始说话')
assert.equal(notices.at(-1).text,'');assert.equal(view.label(),'开始说话')
view.primary();assert.equal(actions.at(-1),'mic')
state('正在听 · 请说话 · 画面发送中',{mic:true,active:true})
assert.equal(view.label(),'关闭麦克风');assert(!notices.at(-1).text)
state('已发送单击 · 第 1 步',{active:true})
assert(notices.at(-1).text);tick();assert(!notices.at(-1).text)
state('正在听',{active:true,mic:true,feedback:'Skydive · 42'})
assert.equal(notices.at(-1).text,'Skydive · 42')
assert(!tick);pick('dismiss')
state('正在听',{active:true,mic:true,feedback:'Skydive · 42'})
assert(!notices.at(-1).text)
state('正在听',{active:true,mic:true,feedback:'下一条'})
assert.equal(notices.at(-1).text,'下一条')
view.more=true;view.present();assert(notices.at(-1).menu)
pick('main');assert(!view.more);assert.equal(actions.at(-1),'main')
state('已打断',{paused:true})
assert.equal(view.label(),'继续');view.primary();assert.equal(actions.at(-1),'resume')
state('已停止语音、共享和输入',{ready:false})
assert.equal(view.label(),'主窗口');view.primary();assert.equal(actions.at(-1),'main')
state('连接失败',{feedback:'旧回复',ready:false})
assert.equal(notices.at(-1).text,'连接失败')
view.aboutToDisappear()
assert(src.includes('this.shareHandle()')&&src.includes('this.waveform()')&&src.includes('this.stopButton()'))
assert(src.includes('.height(52).width(254)'))
assert(!src.includes('Visibility.Hidden'))
console.log('PASS capsule activation, pulse, mute, dismiss, receipt timeout, next response, menu, resume and main window')

