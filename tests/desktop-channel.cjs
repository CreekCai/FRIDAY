// Local RTC with an in-memory peer. No credentials, native input, or external endpoint.
const assert=require('node:assert/strict')
const fs=require('node:fs')
const vm=require('node:vm')
const file='entry/src/main/resources/rawfile/cloud.html'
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
    assert.equal(await p.evaluate(()=>sky.desktop(1,'no video')),'no')
    await p.evaluate(()=>{
      const c=document.createElement('canvas'),ctx=c.getContext('2d')
      window.frame=()=>{ctx.fillStyle='red';ctx.fillRect(0,0,300,150);sky.frame(1,c.toDataURL('image/jpeg').split(',')[1])}
      window.updates=items=>channel.send(JSON.stringify({type:'computer.commands',updates:items}))
      window.batch=items=>updates(items.map(([command_id,command])=>({op:'ready',command_id,command})))
      frame()
    })
    await p.waitForFunction(()=>sky.desktop(1,'桌面测试')==='yes')
    await p.waitForFunction(()=>events.length===1)
    assert.equal(await p.evaluate(()=>sky.pilot(1,'PAPER TASK')),'no')
    await p.evaluate(()=>{
      channel.send(JSON.stringify({type:'input.accepted',client_event_id:'wrong'}))
      updates([{op:'begin',command_id:'old'}])
      batch([['premature',{type:'computer.click',x:10,y:10}]])
    })
    await p.waitForFunction(()=>events.length===2)
    assert.equal(await p.evaluate(()=>events[1].results[0].status),'failed')
    assert.equal(await p.evaluate(()=>sky.next(1)),'')
    await p.evaluate(()=>{
      channel.send(JSON.stringify({type:'input.accepted',client_event_id:events[0].event_id}))
      batch([['old',{type:'computer.click',x:10,y:10}]])
      batch([['a',{type:'computer.move',x:{absolute:100},y:101}],['a',{type:'computer.click'}],
             ['b',{type:'computer.click',count:2}],
             ['c',{type:'computer.scroll',dy:-240}],
             ['d',{type:'computer.text',text:'方案A12，测试完成'}],
             ['e',{type:'computer.press',key:'enter'}],
             ['f',{type:'computer.hotkey',keys:['cmd','a']}],
             ['g',{type:'computer.drag',from:{x:10,y:15},to:{x:{relative:20},y:48}}],
             ['h',{type:'computer.scroll',dx:120}],
             ['i',{type:'computer.wait',ms:40}],
             ['j',{type:'computer.inspect'}],
             ['k',{type:'computer.click',button:'right',x:301,y:202}],
             ['l',{type:'computer.ink',tool:'text1',text:'完成'}],
             ['m',{type:'computer.stop'}]])
    })
    await p.waitForFunction(()=>events.length===3)
    assert.equal(await p.evaluate(()=>events[2].results[0].status),'failed')
    const expected=[
      {kind:'move',x:100,y:101},{kind:'click',x:100,y:101,count:2},{kind:'scroll',delta:-240},
      {kind:'text',text:'方案A12，测试完成'},{kind:'key',key:'enter'},{kind:'key',key:'ctrl+a'},
      {kind:'drag',x:10,y:15,x2:30,y2:48},{kind:'hscroll',x:30,y:48,delta:120},{kind:'right',x:301,y:202}
    ]
    for(const [i,want] of expected.entries()){
      await p.waitForFunction(()=>window.job=sky.next(1))
      const job=JSON.parse(await p.evaluate(()=>window.job))
      for(const [k,v] of Object.entries(want))assert.equal(job[k],v)
      assert.equal(job.seq,i+1)
      assert.equal(await p.evaluate(n=>sky.valid(1,n),job.seq),'yes')
      assert.equal(await p.evaluate(n=>sky.valid(2,n),job.seq),'no')
      assert.equal(await p.evaluate(()=>sky.next(1)),'')
      assert.equal(await p.evaluate(n=>sky.finish(1,n,true),job.seq),'yes')
      assert.equal(await p.evaluate(n=>sky.finish(1,n,true),job.seq),'no')
      if(i===0)assert.equal(await p.evaluate(()=>sky.next(1)),'')
      await p.evaluate(()=>frame())
    }
    await p.waitForFunction(()=>{sky.next(1);return sky.status()==='1|completed'})
    await p.waitForFunction(()=>channel.readyState==='closed')
    const results=await p.evaluate(()=>events.slice(3).flatMap(e=>e.results))
    assert.deepEqual(results.map(r=>r.command_id),'abcdefghijklm'.split(''))
    assert(results.every(r=>r.status==='succeeded'&&Number.isInteger(r.timestamp)))
    await p.evaluate(()=>peer.close())
    console.log('PASS RTC desktop gate, stale directive, deduplication, 9 consecutive operations, fresh frames, ordered receipts and completion')
  }finally{await browser.close()}
}

// Deterministic monotonic clock to cover timeout / cancellation without real delays.
function guards(){
  const src=fs.readFileSync(file,'utf8').split('<script nonce="freefall">')[1].split('</script>')[0]
  let t=1000
  const canvas={getContext(){return new Proxy({},{get:(obj,k)=>obj[k]||(()=>{})})}}
  const env=vm.createContext({document:{querySelector:()=>canvas},window:{addEventListener(){}},
    performance:{now:()=>t},Date:{now:()=>t},crypto:{},clearInterval,clearTimeout,feed:[]})
  function run(code){return vm.runInContext(code,env)}
  run(src)
  const sky=env.window.sky
  function begin(){
    t+=100
    run('live={start:0,created:true,tracks:[],sharing:true,frameAt:performance.now(),frameWall:Date.now(),seen:new Map(),blocked:new Set(),channel:{readyState:"open",send(v){feed.push(JSON.parse(v))}}};sequence=2')
    assert.equal(sky.desktop(2,'test'),'yes')
    run("receive(live,JSON.stringify({type:'input.accepted',client_event_id:live.pending}))")
    env.feed.length=0
  }
  function batch(...commands){
    env.updates=commands.map((command,i)=>({op:'ready',command_id:'id'+i,command}))
    run("receive(live,JSON.stringify({type:'computer.commands',updates}))")
  }
  begin()
  batch({type:'computer.click',x:-1,y:30},{type:'computer.text',text:'skip after failure'})
  assert.equal(sky.next(2),'')
  assert.equal(env.feed.length,2)
  assert(env.feed.every(e=>e.results[0].status==='failed'))
  for(const rejected of [
    {type:'computer.hotkey',keys:['alt','tab']},{type:'computer.click'},
    {type:'computer.text',text:'a'.repeat(2049)},{type:'computer.text',text:'\0'},
    {type:'computer.move',x:1280,y:2},{type:'computer.scroll',x:2,y:3,dx:5,dy:-15},
    {type:'computer.shell',text:'example'}
  ]){
    begin();batch(rejected);assert.equal(sky.next(2),'');assert.equal(env.feed[0].results[0].status,'failed')
  }
  begin();batch({type:'computer.move',x:3,y:4})
  run("receive(live,JSON.stringify({type:'computer.safety.started'}))")
  assert.equal(sky.next(2),'')
  run("receive(live,JSON.stringify({type:'computer.safety.finished',outcome:'allowed'}))")
  assert.equal(JSON.parse(sky.next(2)).kind,'move')
  run("receive(live,JSON.stringify({type:'computer.safety.started'}))")
  assert.equal(sky.valid(2,1),'no')
  run("receive(live,JSON.stringify({type:'computer.safety.finished',outcome:'blocked'}))")
  assert.equal(sky.status(),'2|blocked')
  assert.equal(sky.next(2),'stop')
  begin();batch({type:'computer.text',text:'late'});t+=12001;assert.equal(sky.next(2),'stop')
  begin();batch({type:'computer.text',text:'aborted'},{type:'computer.press',key:'enter'})
  const event=JSON.parse(sky.next(2));assert.equal(sky.finish(2,event.seq,false),'yes');assert.equal(sky.next(2),'stop')
  begin();batch({type:'computer.confirm',title:'人工确认'},{type:'computer.press',key:'enter'})
  assert.equal(JSON.parse(sky.next(2)).kind,'confirm')
  run("receive(live,JSON.stringify({type:'computer.confirm.cancel'}))")
  assert.equal(sky.valid(2,1),'no');assert.equal(sky.next(2),'stop')
  begin();batch({type:'computer.text',text:'stale'});t+=3000;assert.equal(sky.next(2),'');t+=3000;assert.equal(sky.next(2),'stop')
  begin();batch({type:'computer.drag',from:{x:12,y:4}},{type:'computer.move',x:22,y:8},{type:'computer.release',button:'left'})
  const drag=JSON.parse(sky.next(2));assert.equal(drag.kind,'drag');assert.equal(drag.x2,22);assert.equal(drag.x,12)
  sky.stop();assert.equal(sky.valid(2,drag.seq),'no')
  console.log('PASS safety checks, unsupported action isolation, stale frames, TTL, manual stop, cancellation, native failure, split drag')
}
guards()
rtc().catch(e=>{console.error(e);process.exitCode=1})
