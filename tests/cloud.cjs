// Offline tests, no credentials and no calls to OpenAI.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const src=fs.readFileSync('entry/src/main/ets/pages/SkyClient.ets','utf8').replace(/^import .*$/gm,'').replace(/^export /gm,'')
const requests=[],responses=[]
const http={RequestMethod:{POST:'POST'},HttpDataType:{STRING:0},createHttp:()=>({
  request(url,o){
    assert.equal(o.maxRedirects,0)
    assert.equal(o.usingCache,false)
    assert.equal(o.method,'POST')
    if(url!=='https://chatgpt.com/realtime/sd'){
      assert(url.startsWith('https://auth.openai.com/'))
      assert(!o.header.Authorization)
    }
    requests.push({url,...o})
    assert(responses.length)
    return responses.shift()
  }, destroy(){}
})}
const util={Base64Helper:class {decodeSync(s){return Buffer.from(s,'base64')}},
  TextDecoder:{create:()=>({decodeToString:b=>b.toString()})}}
const Client=vm.runInNewContext(ts.transpile(src,{target:ts.ScriptTarget.ES2022})+'\nSkyClient',{http,util})
const reply=(responseCode,body={})=>({responseCode,result:JSON.stringify(body)})
async function check(){
  const c=new Client(),code={device_auth_id:'example',user_code:'TEST-ONLY',interval:'4'}
  const sdp='v=0\r\nm=video H264/90000\r\nm=application data\r\n'
  await assert.rejects(c.answer(sdp));assert.equal(requests.length,0)
  responses.push(reply(200,code),reply(403),reply(404),
    reply(200,{authorization_code:'test+',code_verifier:'value'}),
    reply(200,{access_token:'sample',id_token:'a.'+Buffer.from(JSON.stringify({'https://api.openai.com/auth':{chatgpt_account_id:'fake'}})).toString('base64url')+'.b'}))
  assert.equal(await c.begin(),code.user_code)
  assert.equal(c.interval,4)
  assert.equal(await c.check(),false);assert.equal(await c.check(),false)
  assert(!c.signedIn());assert(await c.check());assert(c.signedIn())
  assert.match(requests.at(-1).extraData,/code=test%2B/)
  responses.push(reply(403),reply(302),reply(200,{transport:{sdp}}))
  await assert.rejects(c.answer(sdp));assert.equal(c.status,403)
  await assert.rejects(c.answer(sdp));assert.equal(c.status,302)
  assert.equal(await c.answer(sdp),sdp)
  const req=requests.at(-1)
  assert.equal(req.header.Authorization,'Bearer sample')
  assert.equal(req.header['chatgpt-account-id'],'fake')
  const payload=JSON.parse(req.extraData)
  assert.equal(payload.session.type,'skydive');assert.equal(payload.transport.dcid,0)
  assert.equal(payload.transport.sdp,sdp)
  c.logout();assert(!c.signedIn())
  let resume
  responses.push(reply(200,code),reply(200,{authorization_code:'code',code_verifier:'value'}),new Promise(r=>resume=r))
  await c.begin()
  const pending=c.check()
  await new Promise(setImmediate)
  c.cancel()
  resume(reply(200,{access_token:'late',id_token:'late'}))
  await assert.rejects(pending);assert(!c.signedIn())
  responses.push(reply(200,code));await c.begin();c.loginDeadline=0
  await assert.rejects(c.check());assert.equal(c.status,410)
  assert(!responses.length)
  console.log('PASS mock login, pending, approval, session, denial, redirect, logout, cancellation and expiry')
}
async function rtc(){
  const {chromium}=require('playwright')
  const browser=await chromium.launch({headless:true,args:['--autoplay-policy=no-user-gesture-required','--disable-background-networking']})
  try {
    const p=await browser.newPage()
    await p.route('https://**/*',route=>route.abort())
    p.setDefaultTimeout(12000)
    p.on('pageerror',e=>console.log(e.message))
    await p.goto(require('url').pathToFileURL(require('path').resolve('entry/src/main/resources/rawfile/cloud.html')).href)
    await p.evaluate(()=>sky.connect(1))
    await p.waitForFunction(()=>sky.status()==='1|offer')
    await p.evaluate(async()=>{
      window.events=[]
      const pc=window.peer=new RTCPeerConnection({iceServers:[]})
      const dc=window.channel=pc.createDataChannel('',{negotiated:true,ordered:true,id:0})
      dc.onmessage=e=>events.push(JSON.parse(e.data))
      pc.ontrack=e=>{if(e.track.kind==='video'){const v=window.v=document.createElement('video');v.srcObject=new MediaStream([e.track]);v.muted=true;v.play()}}
      const sdp=sky.offer()
      if(!sdp.includes('H264/90000')||!sdp.includes('opus/48000'))throw Error('codec')
      await pc.setRemoteDescription({type:'offer',sdp})
      await pc.setLocalDescription(await pc.createAnswer())
      if(pc.iceGatheringState!=='complete')await new Promise(r=>pc.onicegatheringstatechange=()=>{if(pc.iceGatheringState==='complete')r()})
      sky.answer(1,pc.localDescription.sdp)
    })
    await p.waitForFunction(()=>channel.readyState==='open'&&window.v?.videoWidth>0)
    await p.evaluate(()=>{sky.ask(1,'premature');channel.send('{"type":"input.accepted"}')})
    assert.equal(await p.evaluate(()=>sky.status()),'1|handshake')
    await p.evaluate(()=>channel.send('{"type":"session.created"}'))
    await p.waitForFunction(()=>sky.status()==='1|ready')
    await p.evaluate(()=>sky.ask(1,'图里有什么？'))
    await p.waitForFunction(()=>events.length===1)
    assert.equal(await p.evaluate(()=>events[0].text),'图里有什么？')
    await p.evaluate(()=>channel.send(JSON.stringify({type:'input.accepted',client_event_id:events[0].event_id})))
    await p.waitForFunction(()=>sky.status()==='1|accepted')
    await p.evaluate(()=>channel.send(JSON.stringify({type:'computer.commands',updates:[
      {op:'ready',command_id:'1',command:{type:'computer.ink',tool:'text1',points:['40,60'],text:'三种图形'}},
      {op:'ready',command_id:'2',command:{type:'computer.click'}},
      {op:'ready',command_id:'3',command:{type:'computer.text'}}
    ]})))
    await p.waitForFunction(()=>events.length===2)
    assert.deepEqual(await p.evaluate(()=>events[1].results.map(a=>a.status)),['succeeded','failed','failed'])
    assert.equal(await p.locator('#reply').textContent(),'三种图形')
    await p.evaluate(()=>{
      const c=document.createElement('canvas'),ctx=c.getContext('2d')
      ctx.fillStyle='red';ctx.fillRect(0,0,300,150)
      sky.frame(1,c.toDataURL('image/jpeg').split(',')[1])
      window.red=()=>{ctx.drawImage(v,0,0,300,150);return ctx.getImageData(2,2,1,1).data[0]>200}
    })
    await p.waitForFunction(()=>red())
    assert.equal(await p.evaluate(()=>sky.pilot(1,'PAPER TASK')),'yes')
    await p.waitForFunction(()=>events.length===3)
    await p.evaluate(()=>{
      window.batch=(a)=>channel.send(JSON.stringify({type:'computer.commands',updates:a.map(([command_id,command])=>({op:'ready',command_id,command}))}))
      batch([['early',{type:'computer.click'}]])
    })
    await p.waitForFunction(()=>events.length===4)
    assert.equal(await p.evaluate(()=>sky.take(1)),'0')
    await p.evaluate(()=>{
      channel.send(JSON.stringify({type:'input.accepted',client_event_id:events[2].event_id}))
      batch([['bad',{type:'computer.text',text:'unknown'}],['a',{type:'computer.click'}],['a',{type:'computer.click'}],
      ['b',{type:'computer.scroll',dy:-240}],['c',{type:'computer.text',text:'方案A12，测试完成'}]])
    })
    await p.waitForFunction(()=>events.length===5)
    assert.equal(await p.evaluate(()=>events[4].results[0].status),'failed')
    for(const n of ['1','2','4']){
      assert.equal(await p.evaluate(()=>sky.take(1)),n)
      await p.evaluate(()=>sky.done(1,true))
    }
    await p.waitForFunction(()=>events.length===8)
    assert.deepEqual(await p.evaluate(()=>events.slice(5).map(e=>e.results[0].command_id)),['a','b','c'])
    assert.equal(await p.evaluate(()=>sky.take(1)),'0')
    await p.evaluate(()=>sky.stop())
    console.log('PASS real local channel: receipt gate, invalid text rejection, duplicate suppression, click, scroll, Chinese, command receipts')
    await p.waitForFunction(()=>channel.readyState==='closed')
    assert.equal(await p.evaluate(()=>sky.status()),'1|idle')
    await p.evaluate(()=>peer.close())
    console.log('PASS local H264 / Opus, session gate, typed question, reply, reject controls, JPEG video and stop')
  }finally{await browser.close()}
}
check().then(rtc).catch(e=>{console.error(e);process.exitCode=1})
