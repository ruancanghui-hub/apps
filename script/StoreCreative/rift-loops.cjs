'use strict'
// A capture-specific crop. Do not apply these coordinates to another device or app.
const {ImageData}=require('@napi-rs/canvas')
const {fs,cp,ff,probe,local,createCanvas,output,rgb,box,tau,glow,title}=require('./core.cjs')
const {writer,resize}=require('./encode.cjs')
function board(b,header,frames,overlap) {
  const base=local('footage/phone-'+b.code)
  const guide=JSON.parse(fs.readFileSync(base+'-guide.json','utf8'))
  const cut=guide.cuts.find(c=>c.title==='opening')
  const drop=cut.start+cut.taps.find(a=>a.action==='drop').t
  const video=base+'.mov', v=probe(video).streams.find(s=>s.codec_type==='video')
  if(v.width!==1206||v.height!==2622||!Number.isFinite(drop)||drop<2)throw Error('请重新核对星轨对决录屏的画幅及直落事件')
  const [cw,ch,x,y,w,h]=header?[1140,1734,34,336,394,600]:[688,1264,50,646,266,488]
  const speed=header?1:.5, start=drop-(header?.75:1.45)-speed*overlap/30
  const bytes=w*h*4, limit=bytes*(frames+overlap)
  const filter='fps='+30/speed+',crop='+[cw,ch,x,y].join(':')+',scale='+w+':'+h+':flags=lanczos'
  const r=cp.spawnSync(ff,['-nostdin','-v','error','-threads','2','-ss',String(start),'-i',video,'-map','0:v:0','-an','-vf',filter,
    '-frames:v',String(frames+overlap),'-f','rawvideo','-pix_fmt','rgba','pipe:1'],{maxBuffer:limit+1024*1024})
  if(r.error||r.status||r.stdout.length!==limit)throw r.error||Error('棋盘实录不完整 '+r.stderr.toString().slice(-400))
  const c=createCanvas(w,h),g=c.getContext('2d'),tmp=createCanvas(w,h),tc=tmp.getContext('2d')
  const data=new ImageData(w,h),pixels=Buffer.from(data.data.buffer,data.data.byteOffset,data.data.byteLength)
  function paint(ctx,f) {
    r.stdout.copy(pixels,0,bytes*f,bytes*(f+1))
    ctx.putImageData(data,0,0)
  }
  return f=>{
    paint(g,f+overlap)
    // Crossfade into the lead-in, not frame zero. The next frame at wrap is
    // contiguous in the original capture, including the game clock.
    const i=f-frames+overlap
    if(i>=0) {
      paint(tc,i)
      const u=(i+1)/overlap
      g.globalAlpha=u*u*(3-2*u)
      g.drawImage(tmp,0,0)
      g.globalAlpha=1
    }
    return c
  }
}
async function make({b,language,slot,mode,backdrop,orbit}) {
  const header=slot==='header', [w,h,seconds]=header?[3840,1646,10]:[1920,1280,8]
  const count=seconds*30, sample=board(b,header,count,18),cyan='#65f7ff'
  const bg=createCanvas(w,h),c=createCanvas(w,h),g=c.getContext('2d')
  backdrop(bg.getContext('2d'))
  function draw(f) {
    const t=f/count, theta=t*tau, frame=sample(f)
    g.drawImage(bg,0,0)
    if(header)orbit(g,t)
    const x=header?2395:1289,y=(header?822:640)+(header?8:4)*Math.sin(theta)
    const pulse=Math.exp(-(((f/30-(header?1:3.2))*1.8)**2))
    glow(g,x,y+84,header?460:390,cyan,.24+.20*pulse+.06*Math.sin(theta))
    box(g,frame,x,y,frame.width,frame.height,cyan,header?.033+.008*Math.sin(theta):0,header?15:10)
    title(g,header?b.name:b.search,header?1644:770,header?817:639,header?946:636,header?218:133,cyan,{condensed:true})
  }
  if(mode!=='movie') {
    draw(header?18:78)
    rgb(c,output(language,'creative',slot+'.png'))
    if(mode==='sample')return
    const hi=createCanvas(7680,Math.round(7680*h/w)),ctx=hi.getContext('2d')
    ctx.imageSmoothingQuality='high'
    ctx.drawImage(c,0,0,hi.width,hi.height)
    rgb(hi,output(language,'8K',slot+'.jpg'))
  }
  const dest=output(language,'creative',slot+'.mp4'), enc=writer(w,h,header?'5.1':'5.0',dest,seconds)
  try {for(let f=0;f<count;f++){draw(f);await enc.write(c)}} finally {await enc.end()}
  resize(dest,output(language,'level4-reference',slot+'.mp4'),header?1920:1536,header?824:1024)
}
module.exports={make}
