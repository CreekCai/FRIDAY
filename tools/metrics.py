"""Compare two unbuilt FRIDAY source roots. Counts are proxies, not quality targets."""
from collections import defaultdict
from pathlib import Path
import json
import sys

def inventory(root):
    root=Path(root)
    files=set()
    for module in ('entry','launcher'):
        folder=root/module
        if not folder.exists():
            continue
        files.update(f for f in (folder/'src').rglob('*') if f.is_file())
        files.update(folder/name for name in ('build-profile.json5','hvigorfile.ts','oh-package.json5'))
    for folder in ('AppScope','hvigor'):
        files.update(f for f in (root/folder).rglob('*') if f.is_file())
    files.update(root/name for name in ('build-profile.json5','hvigorfile.ts','oh-package.json5','rename.cjs','小艺入口改名.cmd') if (root/name).exists())
    windows=set()
    counts=defaultdict(lambda:[0,0,0])
    resources=0
    for file in sorted(files):
        rel=file.relative_to(root).as_posix()
        if rel.startswith('launcher/') or file.name in ('rename.cjs','小艺入口改名.cmd'):
            group='单独入口及改名工具'
        elif '/cpp/' in rel:
            group='原生输入与采屏'
        elif file.suffix=='.ets':
            group='主应用 ArkTS'
        elif file.suffix=='.html':
            group='ArkWeb'
        elif '/resources/' in rel:
            group='其他资源（含许可）'
        else:
            group='构建与配置'
        counts[group][0]+=1
        if file.suffix not in ('.ets','.ts','.cpp','.h','.html','.cjs','.cmd') and file.name!='CMakeLists.txt':
            continue
        lines=[s.strip() for s in file.read_text(encoding='utf-8-sig').splitlines()]
        lines=[s for s in lines if s and not s.startswith(('//','/*','* ','*/','<!--','::','rem '))]
        counts[group][1]+=len(lines)
        for n in range(len(lines)-5):
            key=tuple(lines[n:n+6])
            if sum(map(len,key))<100:
                continue
            if key in windows:
                counts[group][2]+=1
            windows.add(key)
    counts['合计']=[sum(x) for x in zip(*counts.values())]
    return counts

if __name__=='__main__':
    a,b=map(inventory,sys.argv[1:3])
    print('|范围|文件数|有效行|重复片段|')
    print('|---|---:|---:|---:|')
    for name in sorted((set(a)|set(b))-{'合计'})+['合计']:
        print('|'+name+'|'+'|'.join(str(x)+' → '+str(y) for x,y in zip(a[name],b[name]))+'|')
