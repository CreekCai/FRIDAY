// Simulate UI events against the shipped ArkTS controller and CSV path.
// No screen, real clipboard, file picker or microphone is touched.
const assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const order=[]
const run=(name,script,ctx)=>vm.runInNewContext(ts.transpile('class '+name+' {\n'+script+'\n}\nnew '+name+'()',{target:ts.ScriptTarget.ES2022}),ctx)
const panel=fs.readFileSync('entry/src/main/ets/pages/SkyPanel.ets','utf8')
const root=fs.readFileSync('entry/src/main/ets/pages/Index.ets','utf8')
const slice=(s,a,b)=>s.substring(s.indexOf(a),s.indexOf(b,s.indexOf(a)+1))
const ctx={picker:{DocumentViewPicker:class{async save(){order.push('picker');return ['local']}}},
fs:{OpenMode:{},openSync:()=>({fd:1}),statSync:()=>({size:0}),writeSync:(fd,v)=>ctx.csv=v,closeSync(){}},
probe:{captureStop(){order.push('share off');return 0}},clearTimeout,clearInterval:id=>{if(id===11)ctx.stoppedPulse=true}}
const index=run('Index',slice(root,'  private async exportBar','  @Builder'),ctx)
const app=run('SkyPanel',slice(panel,'  private async handleBar','  private bindVoice')+slice(panel,'  private finishStart(','  private signOut()'),ctx)
index.lines=['1,10,desktopAction,单击,0,-1,-1']
index.log=(k,t,rc)=>index.lines.push('1,20,'+k+','+t+','+rc+',-1,-1')
index.input=index.capture=true
Object.assign(app,{pulse:11,visible:true,speech:true,busy:true,desktop:true,epoch:2,preparing:true,sharing:true,barMode:'float',
 refreshTray(){},lease:{pause(){order.push('pause')}},client:{signedIn:()=>true,cancel(){}},onLog:index.log,report(){},onLive(){},onShare:v=>index.capture=v,
 controller:{runJavaScript:async()=>{}},speakStatus:t=>app.message=t,
 exportNow:()=>index.exportBar(),bar:{front:async()=>order.push('front')},
 voice:{stop(){order.push('mic off')}},driver:{stop(){order.push('input off');index.input=false}}})
async function main(){
  await app.handleBar('export')
  assert.deepEqual(order,['input off','mic off','pause','front','picker'])
  assert(ctx.stoppedPulse && app.pulse===-1)
  assert.equal(app.message,'日志已导出')
  assert.match(ctx.csv,/session,time_ms,step,status,code/)
  assert.match(ctx.csv,/voiceExport/)
  assert(!app.busy && !app.sharing && !app.exporting)
  assert(!ctx.csv.includes('local'))
  const recorder=run('LogRecorder',slice(root,'  private log(', '  private async beginTask('),ctx)
  recorder.session=3;recorder.lines=[]
  for(const stage of ['ttsReceived','ttsQueued','ttsRequest','ttsFirst','ttsPlaying','ttsWritten','ttsDone',
    'ttsCancel','ttsFailed','ttsConfigError','ttsNetworkError','ttsRateLimit','ttsOutputError','ttsVoiceError','ttsTimeout']){
    recorder.log(stage,'private data token=test',-1,125)
    assert(recorder.lines.at(-1).includes(','+stage+','+stage+',-1,125,'))
  }
  recorder.log('mediaStats','private data token=test',0)
  recorder.log('cloudFeedback','private data token=test',0)
  recorder.log('mediaStats','private data · 传入帧 1 解码帧 1 解码失败 0 视频流累计帧 -1 视频字节 4 语音提交字节 8 音频流字节 2 云端指令 0 拦截 0',0)
  assert(recorder.lines.at(-1).includes('视频字节 4'))
  assert(!/private|token=test/.test(recorder.lines.join('')))
  console.log('PASS bar export: gate mic, input, sharing before picker, then CSV')
  console.log('PASS log allowlist: stage, aggregate counters and timing only')
}
main().catch(e=>{console.error(e);process.exitCode=1})
