#!/usr/bin/env python3
"""Stage an additive, fully local Vite delta for the app-specific POST path."""
import hashlib, json, os, re, shutil, tempfile, subprocess
from pathlib import Path
BASE=Path(__file__).resolve().parent
ROOT=Path(os.environ.get('APP_H5_ROOT', BASE.parents[2] / '41_app_h5/app-h5')).resolve()
OUTPUT=BASE/'live-web'
def sha(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()
def want(condition,msg):
    if not condition: raise SystemExit(msg)

subprocess.run(['python3',str(BASE/'merge-feedback-index.py'),'--verify'],cwd=BASE,check=True)
merged=BASE/'merged-index.html'
want(sha(merged)=='7478f9760c2ef1bc476564167e781fdd0d37663be375afe8b39804b97ae98c18','Unexpected merged shell')
source=ROOT/'src/api/feedback.ts'
source_sha=sha(source)
code=source.read_text()
want(code.count("request<FeedbackResult>('/feedback', {")==1,'Feedback source changed')
with tempfile.TemporaryDirectory(prefix='h5-post-delta-',dir=BASE) as scratch:
    tmp=Path(scratch)
    web=tmp/'web'
    env={key:os.environ[key] for key in ('PATH','HOME','LANG','TMPDIR') if key in os.environ}
    env.update(VITE_API_BASE='/api',DATA_DIR=str(tmp/'data'),IDENTITY_DATA_DIR=str(tmp/'identity'),WEB_DIR=str(web))
    subprocess.run(['node','--input-type=module','-e',"""
      import {build} from 'vite'
      import path from 'node:path'
      const exact="request<FeedbackResult>('/feedback', {"
      const patched="request<FeedbackResult>('/appshelf/feedback', {"
      let hits=0
      await build({envDir:false,publicDir:false,build:{manifest:true,outDir:process.env.WEB_DIR,emptyOutDir:true},
        plugins:[{name:'isolate-app-specific-submit',enforce:'pre',
          transform(src,id) {
            if(id!==path.resolve('src/api/feedback.ts'))return null
            if(src.split(exact).length!==2)throw Error('unexpected input')
            hits++
            return {code:src.replace(exact,patched),map:null}
          }
        }]})
      if(hits!==1)throw Error('Unexpected patch count')
    """],cwd=ROOT,env=env,check=True)
    want(sha(source)==source_sha,'Input changed during build')
    manifest=json.loads((web/'.vite/manifest.json').read_text())
    entry=manifest['index.html']['file']
    view=manifest['src/views/FeedbackView.vue']['file']
    old_entry='assets/js/index-izsAqtlc.js'
    old_view='assets/js/FeedbackView-BzsKg4H_.js'
    original=BASE/'h5/web'
    legacy=BASE/'legacy/web'
    want(entry!=old_entry and view!=old_view,'A changed asset would reuse an original name')
    want((web/'admin.html').read_bytes()==(original/'admin.html').read_bytes(),'Admin changed')
    want((web/'index.html').read_text().replace(entry,old_entry)==(original/'index.html').read_text(),'Unexpected homepage divergence')
    want((web/view).read_text().count('"/appshelf/feedback",{method:"POST"')==1,'Missing scoped POST')
    want('"/feedback/app?app="' in (web/view).read_text(),'Lookup changed')
    want((web/view).read_text().replace(Path(entry).name,Path(old_entry).name).replace('"/appshelf/feedback",{method:"POST"','"/feedback",{method:"POST"')==(original/old_view).read_text(),'Unexpected feedback view change')
    output=tmp/'live-web'
    output.mkdir()
    html=merged.read_text()
    want(html.count(old_entry)==1,'Entry count incorrect')
    (output/'index.html').write_text(html.replace(old_entry,entry))
    shutil.copyfile(web/'admin.html', output/'admin.html')
    # Use Vite's graph and omit unrelated identity-admin entry, private material and
    # existing assets. Any name conflict must be byte-identical in each generation.
    stack=['index.html','admin.html']
    used=set()
    assets=set()
    while stack:
        key=stack.pop()
        if key in used:continue
        used.add(key)
        node=manifest[key]
        assets.add(node['file'])
        for attr in ('css','assets'): assets.update(node.get(attr,[]))
        for attr in ('imports','dynamicImports'): stack.extend(node.get(attr,[]))
    reused=[]
    for rel in sorted(assets):
        want(re.fullmatch(r'assets/(js|css)/[\w.-]+\.(js|css)',rel) and 'identityAdmin' not in rel, 'Unexpected asset')
        file=web/rel
        for other in [legacy,original,BASE/'ready-h5/web']:
            if (other/rel).exists():want(sha(file)==sha(other/rel),'Asset name conflict: '+rel)
        if (legacy/rel).exists():
            reused.append(rel)
            continue
        target=output/rel
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(file,target)
    want((output/entry).exists() and (output/view).exists(),'Missing entry or form')
    files={p.relative_to(output).as_posix():sha(p) for p in sorted(output.rglob('*')) if p.is_file()}
    summary={'entry':entry,'feedback':view,'reused':reused,'files':files,'sourceSHA256':source_sha}
    if OUTPUT.exists():
        existing={p.relative_to(OUTPUT).as_posix():sha(p) for p in sorted(OUTPUT.rglob('*')) if p.is_file()}
        want(existing==files, 'Refusing to overwrite a different staged folder')
    else:os.rename(output,OUTPUT)
    (BASE/'live-web-hashes.json').write_text(json.dumps(summary,indent=2)+'\n')
    print('PASS staged',len(files),'files plus',len(reused),'unchanged legacy references',entry,view,files['index.html'])
