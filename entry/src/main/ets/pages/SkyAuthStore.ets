// Credentials stay inside Asset Store. No preference files, accounts, tokens
// or identifying values are used for aliases or query labels.
import { asset } from '@kit.AssetStoreKit'
import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'

const group = 'freefall.skydive.login.v1'
const pieceSize = 960
const maxPieces = 48

function bytes(value:string):Uint8Array {
  return new util.TextEncoder().encodeInto(value)
}

function label(slot:string=''):asset.AssetMap {
  const q:asset.AssetMap=new Map()
  q.set(asset.Tag.DATA_LABEL_NORMAL_1,bytes(group))
  if(slot)q.set(asset.Tag.DATA_LABEL_NORMAL_2,bytes(slot))
  return q
}

function put(key:string,value:Uint8Array,slot:string):void {
  const attr=label(slot)
  attr.set(asset.Tag.ALIAS,bytes(group+'.'+key))
  attr.set(asset.Tag.SECRET,value)
  attr.set(asset.Tag.ACCESSIBILITY,asset.Accessibility.DEVICE_UNLOCKED)
  attr.set(asset.Tag.SYNC_TYPE,asset.SyncType.NEVER)
  attr.set(asset.Tag.CONFLICT_RESOLUTION,asset.ConflictResolution.OVERWRITE)
  asset.addSync(attr)
}

function get(key:string):Uint8Array|undefined {
  const q:asset.AssetMap=new Map()
  q.set(asset.Tag.ALIAS,bytes(group+'.'+key))
  q.set(asset.Tag.RETURN_TYPE,asset.ReturnType.ALL)
  try {
    const result=asset.querySync(q)
    if(!result.length)return undefined
    const value=result[0].get(asset.Tag.SECRET)
    if(!(value instanceof Uint8Array))throw new Error('invalid record')
    return value
  } catch(error) {
    if((error as BusinessError).code===asset.ErrorCode.NOT_FOUND)return undefined
    throw new Error('store unavailable')
  }
}

function erase(slot:string=''):void {
  try {asset.removeSync(label(slot))} catch(error) {
    if((error as BusinessError).code!==asset.ErrorCode.NOT_FOUND)throw new Error('remove failed')
  }
}

export class SkyAuthStore {
  static clear():void {erase()}

  // Keep the reminder cursor out of login slots. Logout erases the whole
  // group, but a failed reminder write can never replace a credential.
  static loadReminders():string {
    const data=get('usage')
    return data?util.TextDecoder.create('utf-8').decodeToString(data):''
  }
  static saveReminders(value:string):void {
    put('usage',bytes(value),'usage')
  }

  static load():string {
    const head=get('current')
    if(!head)return ''
    if(head.length!==2 || head[0]>1 || head[1]<1 || head[1]>maxPieces)throw new Error('invalid record')
    const data=new Uint8Array(pieceSize*head[1])
    let used=0
    for(let n=0;n<head[1];n++){
      const part=get(String(head[0])+'.'+n)
      if(!part || !part.length || part.length>pieceSize ||
        (n<head[1]-1 && part.length!==pieceSize))throw new Error('incomplete record')
      data.set(part,used)
      used+=part.length
    }
    return util.TextDecoder.create('utf-8').decodeToString(data.subarray(0,used))
  }

  static save(value:string):void {
    // A grant can exceed one asset. Switch the active slot only after every
    // piece is committed, so a partial update never mixes two accounts.
    const data=bytes(value)
    const count=Math.ceil(data.length/pieceSize)
    if(count<1 || count>maxPieces)throw new Error('record size')
    const previous=get('current')
    const next=previous?.[0]===0?1:0
    const slot=String(next)
    erase(slot)
    try {
      for(let n=0;n<count;n++){
        put(slot+'.'+n,data.slice(n*pieceSize,(n+1)*pieceSize),slot)
      }
      put('current',new Uint8Array([next,count]),'head')
    } catch {
      erase(slot)
      throw new Error('save failed')
    }
    if(previous)erase(String(1-next))
  }
}
