// Exercise the actual lifecycle/controller callbacks without an account or desktop.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=n=>fs.readFileSync('entry/src/main/ets/pages/'+n+'.ets','utf8')
const slice=(s,a,b)=>{const i=s.indexOf(a),j=s.indexOf(b,i+1);assert(i>=0&&j>i);return s.slice(i,j)}
function mock(source,ctx={}){return vm.runInNewContext(ts.transpile('class Test{'+source+'}\nnew Test()',{target:ts.ScriptTarget.ES2022}),ctx)}
const sky=src('SkyPanel'),index=src('Index'),bar=src('VoiceBar')
let saved=true,cleared=0,restored=0
const client={authNotice:'',restore(){restored++;this.has=saved},close(){this.has=false},logout(){saved=false;cleared++;this.close();return true},signedIn(){return this.has}}
const main=mock(slice(index,'  aboutToDisappear()', '  private log('))
Object.assign(main,{cloud:client,stopAll(){this.stopped=true}})
const panel=mock(slice(sky,'  aboutToAppear()', '  private report(')+slice(sky,'  private async voiceLaunch()', '  private barAction(')+slice(sky,'  private signOut()', '  private async js(')+slice(sky,'  private go(', '  @Builder'))
Object.assign(panel,{client,setupDesktop(){},lease:{release(){}},restorePreferences(){},clearFeedback(){},onLog(){},releaseBar(){},disconnect(){this.login=this.client.signedIn()?'in':'out'},login:'out'})
panel.aboutToAppear()
assert.equal(panel.login,'in')
panel.go('settings');assert.equal(panel.pane,'settings')
panel.go('qa');assert.equal(panel.pane,'settings','no diagnostic route in release')
panel.go('home');assert.equal(panel.pane,'home')
panel.busy=true;panel.go('account');assert.equal(panel.pane,'home')
panel.busy=false
main.aboutToDisappear()
assert(saved&&main.stopped&&!client.has&&!cleared)
panel.login='out';panel.aboutToAppear()
assert.equal(panel.login,'in');assert.equal(restored,2)
panel.signOut()
assert(!saved&&cleared===1)
panel.aboutToAppear()
panel.go('home');panel.ready=true
panel.voiceLaunch();assert.equal(panel.pane,'account');assert(!panel.allowClip)
const b=mock(slice(bar,'  private statusVisible()', '  @Builder'))
b.view={mic:true,status:'正在听 · 请说话 · 画面发送中'}
assert(!b.statusVisible())
b.view.feedback='Skydive · 打开成功';assert(b.statusVisible())
b.view.feedback='';b.view.status='请移开语音浮窗';assert(b.statusVisible())
assert(bar.includes('this.stopButton()')&&bar.includes('this.pauseButton()'))
console.log('PASS native UI callbacks: home, production navigation, busy guard, app close, restore, explicit logout, floating states')
