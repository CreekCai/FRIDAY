// Offline only. A fresh JS client per launch; the fake Asset Store survives.
// No real accounts, network requests, or device key material are involved.
const assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const code=['SkyAuthStore','SkyClient'].map(name=>fs.readFileSync('entry/src/main/ets/pages/'+name+'.ets','utf8')
  .replace(/^import .*$/gm,'').replace(/^export /gm,'')).join('\n')
const T={ALIAS:1,SECRET:2,ACCESSIBILITY:3,SYNC_TYPE:4,CONFLICT_RESOLUTION:5,RETURN_TYPE:6,DATA_LABEL_NORMAL_1:7,DATA_LABEL_NORMAL_2:8}
const table=new Map()
let failAlias='',locked=false,time=1700000000000
const key=q=>Buffer.from(q.get(T.ALIAS)).toString()
function matches(row,q){
  for(const [k,v] of q){
    if(k===T.RETURN_TYPE)continue
    if(!row.has(k)||!Buffer.from(row.get(k)).equals(Buffer.from(v)))return false
  }
  return true
}
function checkAccess(){if(locked)throw {code:24000003}}
const asset={
  Tag:T,Accessibility:{DEVICE_UNLOCKED:2},SyncType:{NEVER:0},ConflictResolution:{OVERWRITE:0},
  ReturnType:{ALL:0},ErrorCode:{NOT_FOUND:24000002},
  addSync(row){
    checkAccess()
    const alias=key(row)
    if(failAlias&&alias.endsWith(failAlias))throw {code:24000014}
    assert(row.get(T.SECRET).length<=1024)
    assert.equal(row.get(T.SYNC_TYPE),0)
    assert.equal(row.get(T.ACCESSIBILITY),2)
    assert.equal(row.get(T.CONFLICT_RESOLUTION),0)
    table.set(alias,row)
  },
  querySync(q){
    checkAccess()
    assert.equal(q.get(T.RETURN_TYPE),0)
    if(!table.has(key(q)))throw {code:24000002}
    return [table.get(key(q))]
  },
  removeSync(q){
    checkAccess()
    assert(q.has(T.DATA_LABEL_NORMAL_1))
    let found=false
    for(const [k,row] of table)if(matches(row,q)){table.delete(k);found=true}
    if(!found)throw {code:24000002}
  }
}
const util={TextEncoder:class{encodeInto(s){return new TextEncoder().encode(s)}},
  TextDecoder:{create:()=>({decodeToString:b=>new TextDecoder().decode(b)})},
  Base64Helper:class{decodeSync(s){return Buffer.from(s,'base64')}}}
const requests=[],responses=[]
const http={RequestMethod:{POST:'POST'},HttpDataType:{STRING:0},createHttp:()=>({
  request(url,options){
    assert([ 'https://auth.openai.com','https://chatgpt.com' ].includes(new URL(url).origin))
    assert.equal(options.maxRedirects,0)
    assert.equal(options.usingCache,false)
    if(url!=='https://chatgpt.com/realtime/sd')assert(!options.header.Authorization)
    else assert(!options.extraData.includes('rotate-me'))
    requests.push({url,...options})
    assert(responses.length>0)
    return responses.shift()
  },destroy(){}
})}
const {SkyClient:C,SkyAuthStore:store}=vm.runInNewContext(ts.transpile(code,{target:ts.ScriptTarget.ES2022})+'\n({SkyClient,SkyAuthStore})',
    {asset,util,http,Uint8Array,Date:{now:()=>time}})
const sdp='v=0\r\nm=video H264/90000\r\nm=application data\r\n'
const reply=(responseCode,body={})=>({responseCode,result:JSON.stringify(body)})
const session=reply(200,{transport:{sdp}})
const access='dummy_'+'a'.repeat(3000)
async function login(refresh=true){
  const c=new C()
  responses.push(reply(200,{user_code:'MOCK-TEST',device_auth_id:'fake'}),
    reply(200,{authorization_code:'sample',code_verifier:'demo'}),
    reply(200,{access_token:access,id_token:'fake',refresh_token:refresh?'rotate-me+/=':undefined,expires_in:120}))
  await c.begin()
  assert(await c.check())
  return c
}
async function test(){
  assert.equal(new C().restore(),false)
  let c=await login()
  assert.equal(c.authNotice,'')
  assert.equal(store.loadReminders(),'')
  store.saveReminders('synthetic cursor')
  assert(table.size>=4)
  for(const k of table.keys())assert(!k.includes('rotate-me'))
  c.close();assert(!c.signedIn())
  c=new C()
  assert(c.restore());assert(c.signedIn());assert.equal(requests.length,3)
  responses.push(session)
  assert.equal(await c.answer(sdp),sdp)
  assert.equal(requests.at(-1).header.Authorization,'Bearer '+access)
  time+=130000;c.close()
  c=new C();assert(c.restore());assert(c.signedIn())
  responses.push(reply(200,{access_token:'renewed',refresh_token:'new-rotation',expires_in:100}),session)
  await c.answer(sdp)
  assert.equal(store.loadReminders(),'synthetic cursor','credential rotation preserves the reminder record')
  assert.equal(JSON.parse(requests.at(-2).extraData).refresh_token,'rotate-me+/=')
  assert.equal(requests.at(-2).url,'https://auth.openai.com/oauth/token')
  assert.equal(requests.at(-2).header['Content-Type'],'application/json')
  assert.equal(JSON.parse(requests.at(-2).extraData).grant_type,'refresh_token')
  assert.equal(requests.at(-1).header.Authorization,'Bearer renewed')
  c.close();c=new C();assert(c.restore())
  responses.push(reply(401),reply(200,{access_token:'shorter'}),session)
  await c.answer(sdp)
  assert.equal(JSON.parse(requests.at(-2).extraData).refresh_token,'new-rotation')
  assert.equal(requests.at(-1).header.Authorization,'Bearer shorter')
  time+=3700000;c.close();c=new C();assert(c.restore())
  responses.push(reply(503),reply(401,{error:'invalid_client'}),reply(400,{error:'invalid_grant'}))
  await assert.rejects(c.answer(sdp));assert(new C().restore())
  await assert.rejects(c.answer(sdp));assert(new C().restore())
  await assert.rejects(c.answer(sdp));assert(!c.signedIn());assert.equal(c.status,401)
  assert(!new C().restore());assert(!table.size)
  c=await login(false);assert(c.authNotice)
  assert(new C().restore())
  time+=130000;assert(!new C().restore());assert(!table.size)
  locked=true;c=await login();assert(c.signedIn());assert(c.authNotice)
  assert(!table.size);assert(!new C().restore());locked=false
  c=await login();locked=true;assert.equal(c.logout(),false);assert(!c.signedIn())
  locked=false;assert(c.logout());assert(!new C().restore())
  c=await login()
  failAlias='.1'
  const retry=await login(false)
  assert(retry.authNotice)
  failAlias=''
  const older=new C()
  assert(older.restore());assert.equal(older.authNotice,'')
  time+=130000
  let resolve
  responses.push(new Promise(r=>resolve=r))
  const pending=older.answer(sdp)
  await new Promise(setImmediate)
  assert.equal(older.logout(),true)
  resolve(reply(200,{access_token:'late'}));await assert.rejects(pending)
  assert(!older.signedIn());assert(!new C().restore())
  assert.equal(store.loadReminders(),'','logout also clears the cursor')
  assert(!responses.length)
  console.log('PASS secure login storage: cold restart, renewal, rotation, handoff, expiry, lock, failed update, logout, transient error and cancellation')
}
test().catch(e=>{console.error(e);process.exitCode=1})
