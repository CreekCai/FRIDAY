// Native usage requests and alerts, with fake accounts, time and HTTP only.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=n=>fs.readFileSync('entry/src/main/ets/pages/'+n+'.ets','utf8')
const extract=(text,start,end)=>{
  const a=text.indexOf(start),b=text.indexOf(end,a+1)
  assert(a!==-1&&b>a,start);return text.slice(a,b)
}
let now=1798000000000,store='',destroys=0,locked=false
const SkyAuthStore={
  loadReminders(){if(locked)throw Error();return store},
  saveReminders(v){if(locked)throw Error();store=v},
  clear(){store=''}
}
const pending=[],sent=[]
const http={RequestMethod:{GET:'GET',POST:'POST'},HttpDataType:{STRING:1},createHttp:()=>({
  request(url,o){sent.push({url,...o});return pending.shift()},destroy(){destroys++}
})}
const script=['SkyUsage','SkyClient'].map(src).join('\n')+
  '\nclass Page {\n'+extract(src('UsageCard'),'  @State private info:','  build()').replace(/@State /g,'')+'}\n'+
  'class Session {\n'+extract(src('SkyPanel'),'  private async checkUsage(','  private async poll(')+'}\n'+
  '({SkyClient,SkyUsage,Page,Session})'
const {SkyClient,SkyUsage,Page,Session}=vm.runInNewContext(ts.transpile(
  script.replace(/^import .*$/gm,'').replace(/^export /gm,''),{target:ts.ScriptTarget.ES2022}),
  {SkyAuthStore,http,Date:class extends Date{static now(){return now}}})
function account(id='sample'){
  const c=new SkyClient()
  Object.assign(c,{account:id,token:'fake-access',refresh:'must-not-be-sent',validUntil:now+86400000,status:202})
  return c
}
const reset=now/1000+18000
const used=(percent,at=reset)=>({used_percent:percent,reset_at:at,limit_window_seconds:18000})
const response=(percent,at)=>({skydive_rate_limit:{primary_window:used(percent,at)}})
const payload=(body,status=200)=>({responseCode:status,result:JSON.stringify(body)})
async function main(){
  const c=account(),card=new Page();card.client=c;card.aboutToAppear()
  assert.equal(card.info.enabled,0);assert.equal(c.usage.due(),false)
  await c.refreshUsage(false);assert.equal(sent.length,0)
  pending.push(payload({rate_limit:{primary_window:used(100),limit_reached:true},
    skydive_rate_limit:{primary_window:used(0),secondary_window:{used_percent:73.9,limit_window_seconds:604800}},
    credits:{balance:'12.5'},secret:'sensitive-response'}))
  await card.refresh()
  assert.match(card.info.detail,/5 小时 · 已用 0% · 剩余 100%/)
  assert.match(card.info.detail,/7 天 · 已用 73.9% · 剩余 26.1%/)
  assert.match(card.info.detail,/重置时间 无法读取/)
  assert.match(card.info.detail,/余额 12.5/);assert(card.info.checked)
  assert.equal(c.usageHold,'');assert.equal(c.status,202)
  assert.equal(sent.length,1)
  const req=sent[0]
  assert.equal(req.method,'GET')
  assert.equal(req.url,'https://chatgpt.com/backend-api/wham/usage?source=skydive')
  assert.equal(req.header['chatgpt-account-id'],'sample')
  assert.equal(req.header.Authorization,'Bearer fake-access')
  assert.equal(req.maxRedirects,0);assert.equal(req.usingCache,false);assert(!req.extraData)
  assert(!JSON.stringify(req).includes('must-not-be-sent'))
  for(const bad of [null,{},response('1'),response(-1),response(null),
      {skydive_rate_limit:{},rate_limit:{primary_window:used(67)}}]){
    pending.push(payload(bad));await card.refresh()
    assert.match(card.info.status,/无法读取/);assert.equal(card.info.detail,'')
  }
  pending.push(payload({rate_limit:{primary_window:used(80),limit_reached:true}}));await card.refresh()
  assert.match(card.info.status,/未单列/);assert(!c.usageHold)
  for(let i=0;i<4;i++)card.change(i)
  assert.equal(card.info.enabled,15)
  for(const [percent,raises] of [[49.99,false],[50,true],[55,false],[80,true],[80,false],[81,false],
      [95,true],[90,false],[97,false],[99.9,false],[100,true],[103,false]]){
    pending.push(payload(response(percent)));await card.refresh()
    assert.equal(Boolean(card.reminder),raises,percent)
  }
  assert(!c.usageHold,'do not infer refusal from a percentage')
  const another=account('other')
  assert.equal(another.usage.view().enabled,0)
  assert.equal(new SkyUsage('').view().enabled,0)
  const reopened=account()
  assert.equal(reopened.usage.view().enabled,15)
  pending.push(payload(response(99,reset+60)))
  assert.equal(await reopened.refreshUsage(false),'','minor reset drift')
  assert(!reopened.usage.due())
  now+=60001
  assert(reopened.usage.due())
  pending.push(payload(response(95,reset+18000)))
  const session=new Session();Object.assign(session,{client:reopened,epoch:1,connected:true,visible:true})
  await session.checkUsage(1)
  assert.match(session.usageBanner,/95%/)
  assert(session.usageUntil>now)
  pending.push(payload({skydive_rate_limit:{limit_reached:true}}));await card.refresh()
  assert.match(card.info.status,/已达上限/);assert.match(c.usageHold,/上限/)
  assert(!card.reminder,'100% and the following limit flag share a reminder')
  assert(!c.usage.due())
  pending.push(payload({skydive_rate_limit:{limit_reached:true,primary_window:{reset_at:reset}}}))
  await card.refresh();assert.match(card.info.detail,/使用比例无法读取\n周期无法读取 · 重置时间 20/)
  pending.push(payload(response(0,reset+18000)));await card.refresh();assert(!c.usageHold)
  card.change(0);pending.push(payload(response(64,reset+18000)));await card.refresh()
  assert(!card.reminder,'disabled threshold')
  const baseline=sent.length
  for(const code of [302,401,403,500,429]){
    pending.push(payload({private:'sensitive-response'},code))
    await card.refresh();assert.match(card.info.status,/无法读取/)
    assert.equal(card.info.detail,'');assert.equal(c.status,202);assert(c.signedIn())
  }
  await card.refresh();assert.equal(sent.length,baseline+5,'429 cooldown')
  now+=60001
  assert(!c.usage.due(),'no background retry after failure')
  pending.push(Promise.reject(Error('offline')))
  await card.refresh();assert.match(card.info.status,/网络/);assert(!card.info.busy)
  assert(!/sensitive-response|fake-access|must-not-be-sent/.test(store+JSON.stringify(card.info)))
  const expired=account();expired.validUntil=now
  const count=sent.length
  await expired.refreshUsage(true);assert.match(expired.usage.view().status,/过期/)
  assert.equal(sent.length,count,'no token renewal on a usage check')
  let complete
  pending.push(new Promise(resolve=>complete=resolve))
  const late=card.refresh();assert(card.info.busy)
  await card.refresh();assert.equal(sent.length,count+1)
  card.aboutToDisappear();assert(!c.usage.view().busy);c.logout()
  complete(payload(response(95)));await late
  assert(!store);assert(!c.signedIn());assert.equal(destroys,sent.length)
  const signaller=account('handshake'),before=sent.length
  pending.push(payload({error:{code:'rate_limit_exceeded'}},429))
  await assert.rejects(signaller.signal('{}'));assert(!signaller.usageHold)
  pending.push(payload({error:{code:'usage_limit_reached',message:'private'}},429))
  await assert.rejects(signaller.signal('{}'));assert.match(signaller.usageHold,/上限/)
  assert.equal(sent.length,before+2,'no repeated 429 handshake')
  assert(!JSON.stringify(signaller.usage.view()).includes('private'))
  now+=60001
  pending.push(payload({}));await signaller.signal('{}');assert(!signaller.usageHold)
  assert(!signaller.usage.due(),'successful handshake cannot enable polling')
  locked=true
  const lockedMeter=new SkyUsage('sample');assert.equal(lockedMeter.view().enabled,0)
  lockedMeter.toggle(2);assert.match(lockedMeter.view().warning,/未能保存/)
  assert.equal(lockedMeter.view().enabled,0)
  locked=false
  const page=new Page();page.client=account('refresh');page.aboutToAppear()
  let stale
  pending.push(new Promise(resolve=>stale=resolve))
  const abandoned=page.refresh()
  page.cancelRefresh()
  assert(!page.info.busy && !page.refreshed)
  pending.push(payload(response(9)));await page.refresh()
  assert(page.refreshed && page.info.detail.includes('9%'))
  stale(payload(response(99)));await abandoned
  assert(!page.info.detail.includes('99%'))
  page.aboutToDisappear()
  console.log('PASS Skydive usage: read-only access, fallback, time, four opt-in thresholds, session and login isolation, limits, unavailable data, lock, cancellation')
}

function peerErrors(){
  const html=fs.readFileSync('entry/src/main/resources/rawfile/cloud.html','utf8')
  const code=extract(html,'<script nonce="freefall">','</script>').replace(/^<script[^>]*>/,'')
  const noop=()=>{},window={addEventListener:noop}
  const ctx={fillRect:noop,fillText:noop,beginPath:noop,moveTo:noop,lineTo:noop,closePath:noop,
    arc:noop,fill:noop,clearRect:noop,measureText:()=>({width:42})}
  const env=vm.createContext({window,document:{querySelector:()=>({getContext:()=>ctx})},
    performance:{now:()=>1000},clearTimeout:noop,clearInterval:noop,setTimeout:noop})
  vm.runInContext(code,env)
  vm.runInContext('negotiate=async s=>{s.channel={readyState:"open",send(){},close(){}}}',env)
  let id=0
  for(const [code,phase] of [['quota_exceeded','quota'],['usage_limit_reached','quota'],['insufficient_quota','quota'],['internal_error','server']]){
    window.sky.connect(++id)
    env.receive(vm.runInContext('live',env),JSON.stringify({type:'error',error:{code,message:'private'}}))
    assert.equal(window.sky.status(),id+'|'+phase)
  }
  console.log('PASS quota errors use bounded status codes only')
}
main().then(peerErrors).catch(e=>{console.error(e);process.exitCode=1})
