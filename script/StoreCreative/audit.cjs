'use strict'
const {fs,path,ff,run,brief,out,probe,output,dims,local}=require('./core.cjs')
const imgs=[],movies=[],fail=[],missing=[],frames=[]
const assert=(ok,p)=>{if(!ok)fail.push(p);return ok?'通过':'复查'}
function exists(p,required=true){
 const q=path.join(out,p)
 if(fs.existsSync(q))return q
 if(required)missing.push(p)
}
function still(f,[w,h],use){
 const p=exists(f);if(!p)return
 const meta=probe(p),s=meta.streams[0]
 const ok=s.width===w&&s.height===h&&(/\.jpg$/.test(f)?s.codec_name==='mjpeg':s.codec_name==='png'&&s.pix_fmt==='rgb24')
 imgs.push('| '+[f,s.width+'×'+s.height,s.pix_fmt,(meta.format.size/1e6).toFixed(2),use,assert(ok,f)].join(' | ')+' |')
}
function video(f,[w,h],level,dur,preview,use){
 const p=exists(f);if(!p)return
 const meta=probe(p),s=meta.streams.find(x=>x.codec_type==='video'),a=meta.streams.find(x=>x.codec_type==='audio')
 const [n,d]=s.avg_frame_rate.split('/').map(Number),fps=n/d,rate=s.bit_rate/1e6
 const ok=s.width===w&&s.height===h&&s.level===level&&s.codec_name==='h264'&&s.profile==='High'&&s.pix_fmt==='yuv420p'&&s.field_order!=='tt'&&s.field_order!=='bb'&&fps===30&&+s.nb_frames===Math.round(30*Number(s.duration))&&meta.format.size<500e6&&rate>=10&&rate<=12&&
 (preview?(s.duration>=15&&s.duration<=20&&a?.codec_name==='aac'&&a.channels===2&&Number(a.sample_rate)===48000&&Math.abs(a.bit_rate-256000)<4000&&Math.abs(a.duration-s.duration)<.05):(!a&&+s.duration===dur))
 const audio=a?'AAC '+a.channels+'ch '+a.sample_rate/1000+'kHz '+Math.round(a.bit_rate/1000)+'kbps':'无音轨'
 movies.push('| '+[f,s.width+'×'+s.height,fps,Number(s.duration).toFixed(2),s.codec_name+' '+s.profile+' '+(s.level/10).toFixed(1),rate.toFixed(3),audio,(meta.format.size/1e6).toFixed(2),use,assert(ok,f)].join(' | ')+' |')
 if(!preview&&!f.includes('reference')){
  const sample=t=>run(ff,['-v','error','-threads','2','-ss',String(t),'-i',p,'-frames:v','1','-vf','scale=256:144','-pix_fmt','rgb24','-f','rawvideo','pipe:1'])
  const first=sample(0),last=sample(dur-.034)
  const mae=first.reduce((sum,v,i)=>sum+Math.abs(v-last[i]),0)/first.length
  frames.push('- '+f+'　'+mae.toFixed(3)+' / 255　'+assert(first.length===256*144*3&&last.length===first.length&&mae<5,f+' 接缝'))
 }
}
for(const lang of ['zh-Hans','en']){
 const b=brief.locales[lang]
 for(const [family,device,res] of [['phone','iPhone-Duo',[886,1920]],['pad','iPad',[1200,1600]]]){
   if(b[family].length&&['.mov','.m4v','.mp4'].some(e=>fs.existsSync(local('footage/'+family+'-'+b.code+e)))){
     video(lang+'/previews/'+device+'.mp4',res,40,18,true,'App Preview')
     still(lang+'/previews/'+device+'-5s.png',res,'选帧参考')
   }
 }
 for(const [s,dim,small,l,dur] of [['header',[3840,1646],[1920,824],51,10],['search',[1920,1280],[1536,1024],50,8]]){
   video(lang+'/creative/'+s+'.mp4',dim,l,dur,false,'创意位原尺寸')
   video(lang+'/level4-reference/'+s+'.mp4',small,40,dur,false,'仅对照')
   still(lang+'/creative/'+s+'.png',dim,'创意位')
   still(lang+'/8K/'+s+'.jpg',[7680,Math.round(7680*dim[1]/dim[0])],'合成母版')
 }
 for(const [k,v] of Object.entries(dims)){
   const pics=k==='iPad'?b.pad:b.phone
   for(let ix=1;ix<=pics.length;ix++){
     const suffix=k+'/0'+ix
     still(lang+'/screenshots/'+suffix+'.png',v,k==='iPhoneDuo'?'设计稿':k.startsWith('Duo')?'适配排版，待实机核对':'截图')
     if(k==='iPad'||k==='iPhone')still(lang+'/8K/'+suffix+'.jpg',[Math.round(v[0]*7680/v[1]),7680],'合成母版')
   }
 }
}
const doc=[
 '# '+brief.locales['zh-Hans'].name+' · 商店素材核对','',
 '本地实测共 '+movies.length+' 个视频、'+imgs.length+' 张图。缺失 '+missing.length+' 项，异常 '+fail.length+' 项。使用 ffprobe 逐件检查，大小以十进制 MB 计。此结果不代表 Apple 已接收或批准。','',
 '## 交付与上传','',
 '- 使用 zh-Hans 与 en 两个文件夹，英文内容可对应 en-US。screenshots/iPhoneLarge 为 6.9 英寸大屏，另有 1206 × 2622 的 iPhone 版和 2064 × 2752 的 iPad 版。每组编号从 01 开始。',
 '- 886 × 1920 是 iPhone 与 Duo 共用的预览规格。screenshots/iPhoneDuo 只作同尺寸设计参考。DuoOuter 和 DuoInner 是两种显示尺寸的版式样稿，使用手机素材。在 Duo 上确认实际界面后再考虑提交。',
 '- previews 内为真实录屏和第 5 秒截出的 PNG。请在 App Store Connect 把预览排在首位并将海报帧设为 00:05。预览使用 H.264 High 4.0，逐行，48 kHz 双声道静音 AAC，目标 256 kbps。各端自动播放行为取决于系统设置。',
 '- creative 为产品页标题和搜索结果专用创意素材。两个位置各有无透明通道的静图和无音轨的循环视频。搜索结果始终静音。产品页没有可听声音。循环及默认静音由商店播放器处理。需核对后台是否开放相应位置。',
 '- 按 16 × 16 宏块计算，3840 × 1646 每帧 24720 块，1920 × 1280 每帧 9600 块，均超过 High 4.0 每帧 8192 的上限。原尺寸分别采用 5.1 和 5.0。level4-reference 仅用于编码对照，分辨率低于对应创意位规格，请勿上传。',
 '- 8K 目录是长边 7680 像素的重新排版合成母版。原生截图与原画保留各自采集或生成时的分辨率。没有将模型名称或原画原生分辨率作为检测结论。','',
 '## 视频逐件实测','',
 '| 文件 | 像素 | fps | 秒 | 编码 | Mbps | 音频 | MB | 用途 | 核对 |','|---|---|---:|---:|---|---:|---|---:|---|---|',...movies,'',
 '## 循环接缝','',
 '比较原尺寸视频首尾帧缩至 256 × 144 后的平均 RGB 绝对差。容差为 5，保留运动跨过循环点时的正常相位差。','',...frames,'',
 '## 图片逐件实测','',
 '| 文件 | 像素 | 像素格式 | MB | 用途 | 核对 |','|---|---|---|---:|---|---|',...imgs,'',
 '## 核对依据','',
 '参照 Apple 的[预览规范](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/)、[截图规范](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)和[创意位规范](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications/)。编码等级参照 [ITU H.264 附录 A](https://www.itu.int/rec/T-REC-H.264) 与 [FFmpeg 等级表](https://github.com/FFmpeg/FFmpeg/blob/master/libavcodec/h264_levels.c)。',
 ...missing.map(f=>'缺少 '+f),...fail.map(f=>'需复查 '+f),''
]
fs.writeFileSync(output('specs-check.md'),doc.join('\n'))
console.log('movies',movies.length,'images',imgs.length,'missing',missing,'failed',fail)
if(fail.length||missing.length)process.exitCode=1
