"""Check the unsigned main HAP after building. Python 3.10+, standard library only."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import zipfile

ROOT = Path(__file__).resolve().parents[1]
EXPECTED = {
    'Freefall-MIT.txt': 'da3633cde9e25125149335c0b0110cd85ea8cebf8797fffeae14712de4aa6af0',
    'Lucide-LICENSE.txt': 'b495047bd93a9b06913511076f504daba17d5bbeb3e0650f3bb53a4220329c57',
    'LLVM-NOTICE.txt': '636907296da575ead84810f7caa8a3c804c4416b7ef8290e3ee103277195bc04',
}
PERMISSIONS = {'INTERNET','KEEP_BACKGROUND_RUNNING','WINDOW_TOPMOST','SET_WINDOW_TRANSPARENT','MICROPHONE'}
IDENTITY = 'com.creekcai.friday'

def check(condition, label):
    if not condition:
        raise ValueError('FAILED ' + label)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def inspect(hap):
    with zipfile.ZipFile(hap) as z:
        check(z.testzip() is None and len(set(z.namelist())) == len(z.namelist()),'zip integrity')
        module = json.loads(z.read('module.json'))
        manifest = json.loads(z.read('pack.info'))['summary']
        app = module['app']
        check(app['bundleName'] == manifest['app']['bundleName'] == IDENTITY,'bundle')
        source = json.loads((ROOT/'AppScope/app.json5').read_text(encoding='utf-8-sig'))['app']
        version = {'name':source['versionName'],'code':source['versionCode']}
        check(app['versionCode']==version['code'] and app['versionName']==version['name'],'app version')
        check(manifest['app']['version']==version,'pack version')
        check(app['debug'] is False and app['buildMode']=='release','release mode')
        check(len(manifest['modules'])==1 and manifest['modules'][0]['mainAbility']=='EntryAbility','only entry')
        check(manifest['modules'][0]['deviceType']==['2in1'],'device type')
        abilities={a['name']:a.get('exported',False) for a in module['module']['abilities']}
        check(abilities=={'WorkspaceAbility':False,'VoiceBarAbility':False,'EntryAbility':True},'ability boundary')
        permissions = {a['name'] for a in module['module']['requestPermissions']}
        check(permissions=={'ohos.permission.'+s for s in PERMISSIONS},'permission drift')
        print('PASS main HAP', IDENTITY, version, 'release', app['compileSdkVersion'], sorted(permissions))
        libs = {n for n in z.namelist() if n.endswith('.so')}
        check(libs=={'libs/arm64-v8a/libprobe.so','libs/arm64-v8a/libc++_shared.so'},'native libraries')
        check(sha(z.read('libs/arm64-v8a/libc++_shared.so'))=='388e0df23d7bfddc2ea01b4e87f8dc359e33df1a7a44705e0a672609ee45b2f9','SDK runtime')
        for name,digest in EXPECTED.items():
            loc = 'resources/rawfile/licenses/'+name
            data=z.read(loc)
            check(sha(data)==digest and data==(ROOT/'licenses'/name).read_bytes()==(ROOT/'entry/src/main'/loc).read_bytes(),name)
            print('PASS',name,len(data),digest)
        check(z.read('resources/rawfile/cloud.html')==(ROOT/'entry/src/main/resources/rawfile/cloud.html').read_bytes(),'ArkWeb source')
        policy = 'resources/rawfile/privacy.txt'
        check(z.read(policy)==(ROOT/'entry/src/main'/policy).read_bytes(),'offline privacy notice')
        # Static content and test-fixture checks complement, but cannot replace, a device audit.
        for name in z.namelist():
            check(not re.search(r'(?i)(compat\.html|\.p12$|\.p7b$|\.log$|\.key$|\.map$|\.cer$|/tests/|/launcher/)',name),name)
            data=z.read(name)
            check(not re.search(rb'(?:sk-[A-Za-z0-9_-]{20,}|-----BEGIN (?:RSA |EC )?PRIVATE KEY-----|Bearer [A-Za-z0-9._-]{32,}|MOCK-TEST|offline-simulation|fake-access|TEST-ONLY|com\.creekcai\.freefallcontrol|com\.creekcai\.friday\.START_CONTROL)',data),name+' unexpected content')
        print('PASS',len(z.namelist()),'entries, ARM64, standalone main, static credential and fixture checks')
        print('SHA-256',sha(hap.read_bytes()),hap.name)

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('hap',type=Path,nargs='?',default=ROOT/'entry/build/default/outputs/default/entry-default-unsigned.hap')
    inspect(parser.parse_args().hap)
