const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const assert=require('node:assert/strict')
const s=require('fs').readFileSync('entry/src/main/ets/pages/Index.ets','utf8')
const src='class Test { '+s.slice(s.indexOf('  private micChanged('),s.indexOf('  private captureChanged('))+' }; new Test()'
const ids=[],logs=[]
let denied=false
const tasks={BackgroundTaskMode:{MODE_AV_PLAYBACK_AND_RECORD:12},BackgroundTaskSubmode:{SUBMODE_AUDIO_RECORD_NORMAL_NOTIFICATION:6},ContinuousTaskRequest:class{},
async startBackgroundRunning(ctx,r){
assert.equal(r.backgroundTaskModes.join(),"12");assert.equal(r.backgroundTaskSubmodes.join(),"6")
if(denied) throw {code:9800005}
return {continuousTaskId:22}
},async stopBackgroundRunning(ctx,id){ids.push(id)}}
const app=require('vm').runInNewContext(ts.transpile(src,{target:ts.ScriptTarget.ES2021}),{tasks})
Object.assign(app,{recordQueue:Promise.resolve(),taskId:15,taskRequest:{wantAgent:{}},taskEpoch:0,audioId:-1,capture:true,log:(...args)=>logs.push(args)})
async function run(){
app.micChanged(true);await app.recordQueue
assert.equal(app.audioId,22)
app.micChanged(false);await app.recordQueue
assert.deepEqual(ids,[22]);assert.equal(app.audioId,-1)
denied=true;app.micChanged(true);await app.recordQueue
assert(app.audioWarning.includes('9800005') && app.capture && app.recording)
app.micChanged(false);await app.recordQueue
assert.deepEqual(ids,[22])
assert.equal(app.taskId,15)
console.log('PASS independent audio and screen task, denial and release')
}
run().catch(err=>{console.error(err);process.exitCode=1})
