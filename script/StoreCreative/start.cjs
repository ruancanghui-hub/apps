'use strict'
const {fs,path,cp,brief,out,root,local,output}=require('./core.cjs')
function task(name,...args){
 console.log([name,...args].join(' '))
 const r=cp.spawnSync(process.execPath,[path.join(__dirname,name+'.cjs'),path.join(root,'brief.json'),out,...args],{stdio:'inherit'})
 if(r.status!==0)throw Error('导出中止，详见上面的错误 / '+name)
}
const plan=['# '+brief.product+' · 双语分镜','', '预览仅使用当前语言和设备提供的真实录屏。无录屏时仅导出静图和两个横向创意位。','']
const labels=['zh-Hans','en']
for(const language of labels){
 const b=brief.locales[language]
 if(!b||b.code!==(language==='en'?'en':'zh')||b.titles?.length!==4)throw Error('请检查文案 / '+language)
 for(const f of [...b.phone,...b.pad,...(brief.art||[])]){
  if(!/^(screens|art)\/[^/]+\.(png|jpg|jpeg|webp)$/i.test(f)||!fs.existsSync(local(f)))throw Error('请检查素材 '+f)
 }
 plan.push('## '+language+' · '+b.name,'','产品页顶部以应用名与核心界面为主，轨迹运动每 10 秒回到起点。','搜索结果聚焦「'+b.search+'」，每 8 秒循环。','')
 for(const family of ['phone','pad']){
  if(!b[family].length)continue
  let p=local('footage/'+family+'-'+b.code)
  const file=['.mov','.mp4','.m4v'].map(x=>p+x).find(x=>fs.existsSync(x))
  if(!file)continue
  let cuts
  if(fs.existsSync(p+'-guide.json'))cuts=JSON.parse(fs.readFileSync(p+'-guide.json','utf8')).cuts
  else {
   const {probe,defaultCuts}=require('./core.cjs'),details=probe(file)
   cuts=defaultCuts(Number(details.streams.find(s=>s.codec_type==='video')?.duration||details.format.duration))
  }
  let t=0
  plan.push('### '+family,'')
  cuts.forEach((x,i)=>{plan.push('- '+t+'–'+(t+x.duration)+'s　'+(b.captions?.[i]||b.titles[i%4])+'　'+(x.title||'原生操作'));t+=x.duration})
  plan.push('')
 }
}
const custom=local('shotlist.md')
const storyboard=output('storyboards.md')
if(brief.liveBoard===true && fs.existsSync(custom)) {
 const info=fs.lstatSync(custom)
 if(!info.isFile()||info.size>100000)throw Error('请核对分镜文档')
 fs.writeFileSync(storyboard,fs.readFileSync(custom))
}else if(!fs.existsSync(storyboard))fs.writeFileSync(storyboard,plan.join('\n'))
for(const language of labels){
 for(const k of [0,1,2,3]){
   task('posters',language,String(k),'full')
   task('posters',language,String(k),'master')
 }
 for(const family of ['phone','pad'])if(brief.locales[language][family].length)task('preview',language,family)
 for(const s of ['header','search'])task('loops',language,s)
}
task('audit')
