'use strict'
const {once}=require('node:events')
const {ImageData}=require('@napi-rs/canvas')
const {fs,cp,ff,run,createCanvas,brief,local,output,probe,pi,tau,grad,fill,poly,glow,title}=require('./core.cjs')
const {writer,begin}=require('./encode.cjs')
const [lang,family]=process.argv.slice(4),b=brief.locales[lang],tablet=family==='pad'
const [w,h]=tablet?[1200,1600]:[886,1920],band=tablet?126:157
const base=local('footage/'+family+'-'+b.code)
const file=['.mov','.mp4','.m4v'].map(x=>base+x).find(x=>fs.existsSync(x))
function source(){
 const v=probe(file).streams.find(s=>s.codec_type==='video')
 const rotated=v.side_data_list?.some(t=>Math.abs(t.rotation)===90)
 const iw=rotated?v.height:v.width,ih=rotated?v.width:v.height
 const len=Number(v.duration||probe(file).format.duration)
 if(!Number.isFinite(len)||len<15||iw>ih)throw Error('视频素材需要至少 15 秒的竖屏录屏。')
 let cuts,top=0,bottom=0
 if(fs.existsSync(base+'-guide.json')){
  const guide=JSON.parse(fs.readFileSync(base+'-guide.json','utf8'))
  cuts=guide.cuts
  top=guide.trimTop||0;bottom=guide.trimBottom||0
  if(![top,bottom].every(n=>Number.isInteger(n)&&n>=0&&n<=ih*.13&&n%2===0))throw Error('请核对安全区裁切')
  for(const c of cuts)for(const tap of c.taps||[])tap.y=(tap.y*ih-top)/(ih-top-bottom)
 }
 else{
   cuts=require('./core.cjs').defaultCuts(len)
 }
 const frames=cuts.reduce((n,x)=>n+Math.round(x.duration*30),0)
 if(!Number.isFinite(frames)||frames<450||frames>600||cuts.some(x=>!Number.isFinite(x.start)||x.start<0||x.duration<1||x.start+x.duration>len+.04))throw Error('请核对分镜起点、单镜时长和录屏长度')
 const ih2=ih-top-bottom,r=Math.min(w/iw,(h-band)/ih2),vw=2*Math.floor(iw*r/2),vh=2*Math.floor(ih2*r/2)
 return {vw,vh,frames,cuts,crop:top||bottom?'crop='+iw+':'+ih2+':0:'+top+',':''}
}
async function render(){
 if(!file){console.log('跳过未提供的录屏',lang,family);return}
 const {vw,vh,frames,cuts,crop}=source()
 const dest=output(lang,'previews',tablet?'iPad.mp4':'iPhone-Duo.mp4')
 const enc=writer(w,h,'4.0',dest,frames/30,true)
 const c=createCanvas(w,h),g=c.getContext('2d')
 const bx=(w-vw)/2,by=band+(h-band-vh)/2,cyan='#69f3ff'
 let current=0
 try{
  for(const [ix,cut] of cuts.entries()){
   const number=Math.round(30*cut.duration)
   const child=cp.spawn(ff,[...begin,'-threads','2','-ss',String(cut.start),'-i',file,'-map','0:v:0','-vf','fps=30,'+crop+'scale='+vw+':'+vh+':flags=lanczos','-frames:v',String(number),'-an','-f','rawvideo','-pix_fmt','rgba','-threads','1','pipe:1'],{stdio:['ignore','pipe','inherit']})
   const stop=once(child,'close')
   const frame=new ImageData(vw,vh)
   const p=Buffer.from(frame.data.buffer,frame.data.byteOffset,frame.data.byteLength)
   const cap=b.captions?.[ix]||b.titles[ix%b.titles.length]||b.name
   let offset=0,j=0
   const draw=async()=>{
    let t=j/30
    fill(g,0,0,w,h,'#060c22')
    g.putImageData(frame,bx,by)
    fill(g,0,0,w,band,grad(g,[0,0,w,band],[[0,'#060b21'],[.4,'#123162'],[1,'#080b25']]))
    const cw=w/(cuts.length)
    for(let z=0;z<cuts.length;z++)fill(g,z*cw+3,band-7,cw-6,5,z===ix?cyan:'#334974')
    title(g,cap,w/2,band*.46,w*.88,tablet?72:81,cyan,{flat:brief.theme!=='rift',condensed:brief.theme==='rift'})
    for(let a of cut.taps||[]){
     let q=(t-a.t+.055)/.427
     if(q<0||q>1)continue
     const x=bx+a.x*vw,y=by+a.y*vh
     g.save();g.globalAlpha=.93*Math.pow(1-q,1.35)
     g.lineWidth=6;g.strokeStyle=cyan
     g.beginPath();g.arc(x,y,18+61*q,0,tau);g.stroke()
     g.fillStyle='#ffffffbb';g.beginPath();g.arc(x,y,12,0,tau);g.fill()
     g.restore()
    }
    await enc.write(c);current++;j++
   }
   try{
    for await (const chunk of child.stdout){
     let i=0
     while(i<chunk.length){
      let n=Math.min(p.length-offset,chunk.length-i)
      chunk.copy(p,offset,i,i+n);offset+=n;i+=n
      if(offset===p.length){await draw();offset=0}
     }
    }
    const [code]=await stop
    if(code||offset||j<number-1)throw Error('解码失败 '+ix+' / '+j+' of '+number)
    if(j===number-1)await draw()
   }finally{if(child.exitCode==null)child.kill()}
  }
  if(current!==frames)throw Error('时间轴长度有误')
 }finally{await enc.end()}
 run(ff,[...begin,'-ss','5','-i',dest,'-frames:v','1','-pix_fmt','rgb24',output(lang,'previews',tablet?'iPad-5s.png':'iPhone-Duo-5s.png')])
}
render().catch(e=>{console.error(e);process.exitCode=1})
