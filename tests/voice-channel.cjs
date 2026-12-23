// Offline peer. No microphone, user account, screen capture or host keyboard involved.
const assert=require('node:assert/strict')
const {chromium}=require('playwright')
const path=require('node:path')
const {pathToFileURL}=require('node:url')
async function check(){
  const browser=await chromium.launch({headless:true,args:['--mute-audio','--autoplay-policy=no-user-gesture-required','--disable-background-networking']})
  try {
    const p=await browser.newPage()
    p.setDefaultTimeout(10000)
    await p.route(/^https?:/,route=>route.abort())
    p.on('pageerror',e=>console.log(e.message))
    await p.goto(pathToFileURL(path.resolve('entry/src/main/resources/rawfile/cloud.html')).href)
    await p.evaluate(()=>sky.connect(1))
    await p.waitForFunction(()=>sky.status()==='1|offer')
    await p.evaluate(async()=>{
      const pc=window.peer=new RTCPeerConnection({iceServers:[]})
      const dc=window.channel=pc.createDataChannel('',{negotiated:true,ordered:true,id:0})
      window.send=o=>dc.send(JSON.stringify(o))
      window.events=[]
      dc.onmessage=e=>events.push(JSON.parse(e.data))
      dc.onopen=()=>send({type:'session.created'})
      pc.ontrack=e=>{
        if(e.track.kind==='audio'){
          const context=window.monitor=new AudioContext({sampleRate:48000})
          const output=context.createGain()
          output.gain.value=0.000001
          // Chromium only drains the receiver jitter buffer with an active sink.
          const audio=window.receiverAudio=document.createElement('audio')
          audio.srcObject=new MediaStream([e.track])
          audio.volume=0.000001
          audio.play()
          const input=context.createMediaStreamSource(new MediaStream([e.track]))
          const fft=context.createAnalyser()
          fft.fftSize=2048
          input.connect(fft).connect(output).connect(context.destination)
          window.signal=()=>{
            const data=new Float32Array(fft.fftSize)
            fft.getFloatTimeDomainData(data)
            return Math.max(...data.map(Math.abs))
          }
          window.peakHz=()=>{
            const bins=new Float32Array(fft.frequencyBinCount)
            fft.getFloatFrequencyData(bins)
            return bins.indexOf(Math.max(...bins))*context.sampleRate/fft.fftSize
          }
        }
      }
      await pc.setRemoteDescription({type:'offer',sdp:sky.offer()})
      await pc.setLocalDescription(await pc.createAnswer())
      if(pc.iceGatheringState!=='complete')await new Promise(r=>pc.onicegatheringstatechange=()=>{if(pc.iceGatheringState==='complete')r()})
      sky.answer(1,pc.localDescription.sdp)
      const source=document.createElement('canvas')
      source.width=1280;source.height=720
      const ctx=source.getContext('2d')
      ctx.fillStyle='red';ctx.fillRect(0,0,1280,720)
      const noise=ctx.createImageData(640,240)
      for(let i=0;i<noise.data.length;i++)noise.data[i]=i%4===3?255:Math.random()*256
      ctx.putImageData(noise,0,0)
      let frame=source.toDataURL('image/jpeg',.8).split(',')[1]
      if(frame.length<49153)throw Error('too small')
      window.uploading=true;window.ticket=0
      window.tick=setInterval(()=>{
        if(!uploading)return
        ctx.fillStyle=Date.now()%2?"blue":"green";ctx.fillRect(680,0,120,120)
        frame=source.toDataURL("image/jpeg",.8).split(",")[1]
        for(let n=0;n*49152<frame.length;n++){
          const ack=sky.piece(1,n,frame.slice(n*49152,(n+1)*49152),(n+1)*49152>=frame.length,15,ticket)
          if(ack!=='more')break
        }
      },130)
      const bytes=new Uint8Array(3840)
      const sample=new DataView(bytes.buffer)
      for(let i=0;i<1920;i++)sample.setInt16(i*2,20000*Math.sin(2*Math.PI*500*i/48000),true)
      window.tone=btoa(String.fromCharCode(...bytes))
      window.zero=btoa('\0'.repeat(3840))
      window.feed=turn=>{
        clearInterval(window.beep)
        window.beep=setInterval(()=>sky.mic(1,turn,tone),40)
      }
      window.ack=id=>send({type:'input.accepted',client_event_id:id})
      window.cmd=(id,op='ready',capture=undefined)=>send({type:'computer.commands',
        updates:[{op,command_id:id,input_video_capture_ntp_ms:capture,command:{type:'computer.click',x:412,y:258}}]})
      window.sent=()=>events.filter(e=>e.type==='input.text.append')
      window.statusOf=id=>events.flatMap(e=>e.results||[]).find(r=>r.command_id===id)?.status
    })
    // The local Opus decoder can dither digital silence by one 16-bit step.
    await p.waitForFunction(()=>sky.status()==='1|ready'&&signal()<=1/32767+1e-8).catch(async error=>{
      console.log('RTC setup',await p.evaluate(()=>[sky.status(),peer.connectionState,peer.iceConnectionState,
        channel.readyState,typeof signal==='function'?signal():-1]))
      throw error
    })
    assert.equal(await p.evaluate(()=>sky.mic(1,1,tone)),'no')
    await p.waitForFunction(()=>sky.gate(1,1).endsWith('|1')&&sky.gate(1,1).startsWith('0|'))
    assert.equal(await p.evaluate(()=>sky.desktop(1,'DESKTOP TASK. Listen to the microphone.',true)),'yes')
    await p.waitForFunction(()=>sent().length===1)
    assert.equal(await p.evaluate(()=>sky.mic(1,1,tone)),'wait')
    await p.evaluate(()=>ack(sent()[0].event_id))
    await p.waitForFunction(()=>sky.voice(1,1)==='ready')
    assert.equal(await p.evaluate(()=>sky.mic(1,1,'***')),'no')
    assert.equal(await p.evaluate(()=>sky.mic(1,1,zero)),'yes')
    await p.evaluate(()=>cmd('silence'))
    await p.waitForFunction(()=>statusOf('silence')==='failed')
    assert.equal(await p.evaluate(()=>sky.next(1)),'')
    await p.evaluate(()=>feed(1))
    await p.waitForFunction(()=>signal()>.12&&Math.abs(peakHz()-500)<30)
    const voice=await p.evaluate(async()=>{
      const stats=Array.from((await peer.getStats()).values())
      const r=stats.find(r=>r.type==='inbound-rtp'&&r.kind==='audio')
      return [r.packetsReceived,r.totalSamplesReceived,stats.find(c=>c.id===r.codecId)?.mimeType,peakHz()]
    })
    assert(voice[0]>0&&voice[1]>0&&voice[2].toLowerCase()==='audio/opus')
    console.log('PASS real browser-to-browser Opus received',voice)
    await p.evaluate(()=>{clearInterval(beep);cmd('first')})
    const next=async()=>{
      const v=await p.waitForFunction(()=>sky.next(1)||false)
      return JSON.parse(await v.jsonValue())
    }
    const first=await next()
    assert.equal(first.kind,'click')
    assert.equal(await p.evaluate(q=>sky.finish(1,q,true),first.seq),'yes')
    await p.evaluate(()=>{cmd('outstanding');cmd('queued');cmd('streaming','begin')})
    const old=await next()
    assert.equal(await p.evaluate(q=>sky.valid(1,q),old.seq),'yes')
    assert.equal(await p.evaluate(()=>sky.pause(1,1)),'yes')
    await p.waitForFunction(()=>sent().length===2&&statusOf('outstanding')==='failed'&&statusOf('queued')==='failed')
    assert.equal(await p.evaluate(q=>sky.valid(1,q),old.seq),'no')
    assert.equal(await p.evaluate(q=>sky.finish(1,q,true),old.seq),'no')
    assert.equal(await p.evaluate(()=>sky.voice(1,1)),'paused')
    assert.equal(await p.evaluate(()=>sky.mic(1,1,tone)),'no')
    await p.waitForFunction(()=>signal()<.005)
    await p.evaluate(()=>{ack(sent()[1].event_id);cmd('paused')})
    await p.waitForFunction(()=>statusOf('paused')==='failed')
    assert.equal(await p.evaluate(()=>sky.resume(1,3,true)),'no')
    assert.equal(await p.evaluate(()=>sky.resume(1,2,true)),'yes')
    await p.waitForFunction(()=>sent().length===3)
    await p.evaluate(()=>{ack(sent()[0].event_id);cmd('old-ack')})
    await p.waitForFunction(()=>statusOf('old-ack')==='failed')
    await p.evaluate(()=>{ack(sent()[2].event_id);cmd('streaming');cmd('before-boundary','ready',Date.now()+2208988800000-10000);cmd('continue')})
    await p.waitForFunction(()=>statusOf('streaming')==='failed'&&statusOf('before-boundary')==='failed')
    assert.equal(await p.evaluate(()=>sky.voice(1,2)),'muted')
    const second=await next()
    assert(second.seq>old.seq)
    assert.equal(await p.evaluate(q=>sky.finish(1,q,true),second.seq),'yes')
    await p.waitForFunction(()=>statusOf('continue')==='succeeded')
    assert.equal(await p.evaluate(()=>sky.mic(1,2,tone)),'no')
    assert.equal(await p.evaluate(()=>sky.unmute(1,2)),'yes')
    await p.evaluate(()=>feed(2))
    await p.waitForFunction(()=>signal()>.12&&Math.abs(peakHz()-500)<30)
    assert.equal(await p.evaluate(()=>{clearInterval(beep);return sky.mute(1,2)}),'yes')
    await p.waitForFunction(()=>signal()<.005)
    assert.equal(await p.evaluate(()=>sky.pause(1,2)),'yes')
    assert.equal(await p.evaluate(()=>sky.resume(1,3,false)),'yes')
    await p.waitForFunction(()=>sent().length===5)
    await p.evaluate(()=>{ack(sent()[4].event_id);cmd('too-soon')})
    await p.waitForFunction(()=>statusOf('too-soon')==='failed')
    assert.equal(await p.evaluate(()=>sky.mic(1,2,tone)),'no')
    await p.evaluate(()=>feed(3))
    await p.waitForFunction(()=>signal()>.12&&Math.abs(peakHz()-500)<30)
    await p.evaluate(()=>{clearInterval(beep);cmd('new-voice')})
    const fresh=await next()
    assert(fresh.seq>second.seq)
    assert.equal(await p.evaluate(q=>sky.finish(1,q,true),fresh.seq),'yes')
    console.log('media counters',await p.evaluate(()=>sky.metrics(1)))
    await p.waitForFunction(()=>{const m=sky.metrics(1).split('|').map(Number);return m[0]>2&&m[3]>0&&m[4]>0&&m[5]>0&&m[6]>0&&m[7]>0&&m[8]>0&&m[10]===1})
    assert(await p.evaluate(()=>document.querySelector('#source').getContext('2d').getImageData(800,400,1,1).data[0]>235))
    console.log('PASS large JPEG chunks, decoded pixels, transmitted frames, audio and command counters',await p.evaluate(()=>sky.metrics(1)))
    // Interrupt only our synthetic frame source. Keep the real local WebRTC
    // peer, video sender and ordered data channel alive throughout.
    await p.evaluate(()=>{window.uploading=false;cmd('before-gap')})
    await p.waitForFunction(()=>sky.status()==='1|recovering')
    assert.equal(await p.evaluate(()=>sky.next(1)),'')
    assert.equal(await p.evaluate(()=>sky.mic(1,3,tone)),'wait')
    const ticket=await p.evaluate(()=>sky.recover(1))
    assert.match(ticket,/^frame\|[1-9]\d*$/)
    await p.evaluate(t=>{cmd('mid-gap');window.ticket=Number(t.split('|')[1]);window.uploading=true},ticket)
    await p.waitForFunction(()=>{
      if(sky.recover(1)!=='ok')return false
      window.ticket=0
      return true
    })
    await p.waitForFunction(()=>statusOf('before-gap')==='failed'&&statusOf('mid-gap')==='failed')
    assert.equal(await p.evaluate(()=>sky.status()),'1|ready')
    assert.equal(await p.evaluate(()=>sky.voice(1,3)),'paused')
    assert.equal(await p.evaluate(()=>sky.resume(1,4,true)),'no')
    assert.equal(await p.evaluate(()=>sky.resume(1,4,false)),'yes')
    await p.waitForFunction(()=>sent().length===6)
    await p.evaluate(()=>{ack(sent()[5].event_id);feed(4)})
    await p.waitForFunction(()=>signal()>.12)
    await p.evaluate(()=>{clearInterval(beep);cmd('before-gap');cmd('mid-gap');cmd('new-after-gap','ready',Date.now()+2208988800000)})
    const postGap=await next()
    assert.equal(await p.evaluate(seq=>sky.finish(1,seq,true),postGap.seq),'yes')
    await p.waitForFunction(()=>statusOf('new-after-gap')==='succeeded')
    console.log('PASS frame interruption, verified WebRTC video recovery, no stale actions and fresh spoken turn')
    await p.evaluate(()=>{clearInterval(tick);sky.stop()})
    assert.equal(await p.evaluate(()=>sky.mic(1,3,tone)),'no')
    await p.waitForFunction(()=>channel.readyState==='closed')
    await p.evaluate(()=>{monitor.close();peer.close()})
    console.log('PASS mic consent and ACK gates, silence, interruption, stale IDs, queue flush, muted continue, replacement order and stop')
  }finally{await browser.close()}
}
check().catch(e=>{console.error(e);process.exitCode=1})
