// No web links or network. FRIDAY_RAWFILE can point to the actual extracted HAP.
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict')
const ts=require(process.env.DEVECO_SDK_HOME+'/../hvigor/hvigor/node_modules/typescript')
const source=fs.readFileSync('entry/src/main/ets/pages/About.ets','utf8')
const start=source.indexOf('  private files:'),end=source.indexOf('  build()',start)
assert(start>=0 && end>start)
const reader=vm.runInNewContext(ts.transpile('class Offline{'+source.slice(start,end)+'}\nnew Offline()',{
  target:ts.ScriptTarget.ES2022}),{util:{TextDecoder:{create:()=>({decodeToString:b=>new TextDecoder().decode(b)})}}})
const dir=process.env.FRIDAY_RAWFILE||'entry/src/main/resources/rawfile'
let missing=false
const resourceManager={getRawFileContentSync(name){
  if(missing)throw Error('missing')
  return fs.readFileSync(path.join(dir,name))
}}
reader.getUIContext=()=>({getHostContext:()=>({resourceManager})})
reader.aboutToAppear()
assert.equal(reader.files.length,3)
for(const [i,file] of reader.files.entries()){
  reader.read(i)
  assert.equal(reader.selected,i)
  assert.equal(reader.paragraphs.join(''),fs.readFileSync('licenses/'+file,'utf8'))
  assert(reader.paragraphs.every(p=>p.length<=4000))
}
missing=true;reader.read(0);assert.match(reader.paragraphs[0],/失败/)
missing=false;reader.read(0)
assert.match(reader.paragraphs[0],/Copyright \(c\) 2026 Ivan Malison/)
assert.match(reader.paragraphs[0],/THE SOFTWARE IS PROVIDED "AS IS"/)
assert.match(source,/getBundleInfoForSelfSync/)
console.log('PASS offline reader reconstructed all three licenses byte-for-byte, failure and retry, app version from bundle')
