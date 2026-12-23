// Offline simulation of production controllers. Does not open a real picker.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=(name,mod='entry')=>fs.readFileSync(mod+'/src/main/ets/'+name+'.ets','utf8').replace(/\r/g,'')
function run(source,ctx){
  const code=source.replace(/^import .*$/gm,'').replace(/^export (default )?/gm,'')
  return vm.runInNewContext(ts.transpile(code,{target:ts.ScriptTarget.ES2022}),ctx)
}

const values=new Map(),active=new Map(),calls=[]
let registrations=0,conflict=false,offError=false,saveError=false
const ui=src('pages/SkyPanel')
assert(ui.includes('if(this.shortcutEnabled){')&&ui.includes('desk.setShortcut(value)'))
async function launch(){
  const d=run(src('Desktop')+'\ndesk',{setTimeout,clearTimeout,
    KeyCode:{KEYCODE_SPACE:2050,KEYCODE_Y:2041},
    preferences:{getPreferencesSync:()=>({getSync:(k,f)=>values.get(k)??f,putSync:(k,v)=>values.set(k,v),flushSync(){
      if(saveError){saveError=false;throw Error('full')}
    }})},
    inputConsumer:{on:(name,key,cb)=>{
      registrations++;if(conflict)throw {code:4200003}
      active.set(key,cb)
    },off:(name,key,cb)=>{
      if(offError)throw Error()
      assert.equal(active.get(key),cb);active.delete(key)
    }}})
  await d.install({},()=>{})
  d.bind((s)=>calls.push(s))
  return d
}
async function test(){
  let d=await launch()
  assert(!d.enabled);assert.equal(registrations,0)
  d.dispose()
  values.set('key',1)
  d=await launch()
  assert(!d.enabled);assert.equal(d.index,1);assert.equal(registrations,0)
  d.choose(0);assert.equal(registrations,0)
  d.setShortcut(true);d.setShortcut(true)
  assert.equal(active.size,1);assert.equal(registrations,1)
  const old=[...active.values()][0]
  old();assert.deepEqual(calls,['快捷键'])
  d.choose(1);old()
  assert.equal(active.size,1);assert.equal(calls.length,1)
  d.dispose();assert.equal(active.size,0)
  d=await launch();assert(d.enabled&&d.index===1);assert.equal(active.size,1)
  const stale=[...active.values()][0]
  d.setShortcut(false);stale()
  assert(!d.enabled);assert.equal(active.size,0);assert.equal(calls.length,1)
  d.dispose();d=await launch()
  assert(!d.enabled&&d.index===1);assert.equal(active.size,0)
  conflict=true;d.setShortcut(true)
  assert(!d.enabled);assert.match(d.warning,/占用/);assert.equal(values.get('enabled'),false)
  conflict=false;d.choose(0);d.setShortcut(true)
  offError=true;d.setShortcut(false)
  for(const cb of active.values())cb()
  assert.equal(calls.length,1);assert.match(d.warning,/释放/)
  offError=false;d.dispose();assert.equal(active.size,0)
  d=await launch()
  saveError=true;d.choose(1)
  assert.equal(d.index,0);assert.equal(values.get('key'),0)
  saveError=true;d.setShortcut(true)
  assert.equal(active.size,0);assert(!d.enabled&&!values.get('enabled'));assert.match(d.warning,/未保存/)
  d.setShortcut(true)
  const previous=[...active.values()][0]
  saveError=true;d.choose(1)
  assert.equal(d.index,0);assert.equal(values.get('key'),0)
  assert.equal(active.size,1);assert.equal([...active.values()][0],previous)
  saveError=true;d.setShortcut(false)
  assert(d.enabled&&values.get('enabled'));assert.match(d.warning,/未保存/)
  d.choose(1);d.choose(0);d.choose(1)
  previous();assert.equal(calls.length,1)
  assert.equal(active.size,1);assert.equal(d.index,1);assert.equal(values.get('key'),1)
  d.dispose();d=await launch();assert(d.enabled&&d.index===1)
  d.dispose();assert.equal(active.size,0)
  console.log('PASS failed saves retain previous shortcut and listener, rapid changes persist last value')
  console.log('PASS fresh, legacy, disabled selection, conflict, restart, release and stale events')
}
test().catch(e=>{console.error(e);process.exitCode=1})
