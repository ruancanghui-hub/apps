'use strict'
const fs = require('node:fs'), path = require('node:path'), cp = require('node:child_process')
const {createCanvas,loadImage,GlobalFonts}=require('@napi-rs/canvas')
const input=path.resolve(process.argv[2]||'production/brief.json')
const root=path.dirname(input), out=path.resolve(process.argv[3]||'exports')
const brief=JSON.parse(fs.readFileSync(input,'utf8'))
const local=p=>path.resolve(root,p)
const tool=(name,env)=>process.env[env]||require.resolve('@'+name+'-installer/darwin-arm64/'+name)
const ff=tool('ffmpeg','STORE_FFMPEG'), fp=tool('ffprobe','STORE_FFPROBE')
const run=(bin,args,input)=>{let r=cp.spawnSync(bin,args,{input,maxBuffer:80*1024*1024});if(r.status!==0)throw Error(r.error?.message||r.stderr?.toString().slice(-1200)||bin+' failed');return r.stdout}
const output=(...parts)=>{let p=path.join(out,...parts);fs.mkdirSync(path.dirname(p),{recursive:true});return p}
const probe=p=>JSON.parse(run(fp,['-v','error','-show_streams','-show_format','-of','json',p]))
// The storyboard and the renderer share exactly the same cut boundaries.
function defaultCuts(seconds){
  const length=Math.floor(Math.min(18,seconds))
  if(!Number.isFinite(length)||length<15)throw Error('请提供至少 15 秒的录屏')
  let start=0
  return Array.from({length:length===15?4:5},(_,i)=>{
    const duration=i===0?3:length===15||i<=length-15?4:3
    const cut={start,duration,taps:[]}
    start+=duration
    return cut
  })
}
const dims={iPhone:[1206,2622],iPad:[2064,2752],iPhoneDuo:[886,1920],DuoOuter:[1398,2034],DuoInner:[2007,2853],iPhoneLarge:[1320,2868]}
const rgb=(c,dest)=>{
  if(dest.endsWith('.jpg'))return fs.writeFileSync(dest,c.encodeSync('jpeg',96))
  run(ff,['-v','error','-y','-f','rawvideo','-s',c.width+'x'+c.height,'-pix_fmt','rgba','-i','-','-frames:v','1','-pix_fmt','rgb24','-compression_level','5',dest],c.data())
}
const font=local('art/BarlowCondensed_700Bold.ttf')
if(fs.existsSync(font))GlobalFonts.registerFromPath(font,'Track')
const ping='/System/Library/AssetsV2'
if(fs.existsSync(ping)){
  for(const k of fs.readdirSync(ping).filter(n=>n.includes('MobileAsset_Font'))){
    const parent=path.join(ping,k)
    for (const d of fs.readdirSync(parent)){
      const p=path.join(parent,d,'AssetData','PingFang.ttc')
      if(fs.existsSync(p)){GlobalFonts.registerFromPath(p);break}
    }
  }
}
const hasFont=s=>GlobalFonts.families.some(x=>x.family===s)
const cn=hasFont('PingFang SC')?'PingFang SC':'Heiti SC'
const display=fs.existsSync(font)?'Track':'DIN Condensed'
const pi=Math.PI, tau=pi*2
const grad=(g,coords,stops)=>{let p=g.createLinearGradient(...coords);stops.forEach(([a,b])=>p.addColorStop(a,b));return p}
const rect=(g,x,y,w,h,r=0)=>{g.beginPath();if(r)g.roundRect(x,y,w,h,r);else g.rect(x,y,w,h);g.closePath()}
function fill(g,x,y,w,h,color,r=0){rect(g,x,y,w,h,r);g.fillStyle=color;g.fill()}
function poly(g,pts,color){g.beginPath();pts.forEach(([x,y],i)=>i?g.lineTo(x,y):g.moveTo(x,y));g.closePath();g.fillStyle=color;g.fill()}
function cover(g,image,x,y,w,h,fx=.5,fy=.5){
 let scale=Math.max(w/image.width,h/image.height)
 g.save();rect(g,x,y,w,h);g.clip()
 g.drawImage(image,x+(w-image.width*scale)*fx,y+(h-image.height*scale)*fy,image.width*scale,image.height*scale)
 g.restore()
}
function glow(g,x,y,r,color,alpha=1){
 g.save();g.globalAlpha*=alpha;let p=g.createRadialGradient(x,y,0,x,y,r)
 p.addColorStop(0,color);p.addColorStop(1,color+'00');fill(g,x-r,y-r,2*r,2*r,p);g.restore()
}
function title(g,text,x,y,width,cap,color='#71eaff',style={}){
 const zh=/[\u3400-\u9fff]/.test(text)
 const font=zh?cn:(style.condensed?display:'Arial Black')
 g.save();g.font=(zh?'900 ':'900 ')+cap+'px "'+font+'"';g.textAlign='center';g.textBaseline='alphabetic'
 g.lineJoin='round'
 const m=g.measureText(text),ht=m.actualBoundingBoxAscent+m.actualBoundingBoxDescent
 let sx=Math.min(1.12,width/(m.width||1)),sy=Math.min(1.23,cap*.86/ht)
 g.translate(x,y);g.transform(sx,0,-(style.flat?0:0.14)*sy,sy,0,0)
 let b=(m.actualBoundingBoxAscent-m.actualBoundingBoxDescent)/2
 let outline=(stroke,size,off=0)=>{g.strokeStyle=stroke;g.lineWidth=cap*size;g.strokeText(text,0,b+cap*off)}
 if(!style.flat){
   outline('#040923',.125,.06);outline('#040923',.125)
   outline('#22539a',.066,.044);outline('#0c2147',.056)
 }
 g.fillStyle=style.flat?color:grad(g,[0,-ht*.5,0,ht*.60],[[0,'#ffffff'],[.46,'#f8ffff'],[.51,'#def5ff'],[1,color]])
 if(zh){g.strokeStyle=g.fillStyle;g.lineWidth=cap*(style.flat?.013:.028);g.strokeText(text,0,b)}
 g.fillText(text,0,b);g.restore()
}
function tag(g,txt,x,y,w,h,accent){
 g.save();g.translate(x,y);const bw=Math.min(w*.85,Math.max(h*3,h*txt.length*(/[\u3400-\u9fff]/.test(txt)?.87:.46)))
 const w1=bw/2+h*.52
 for(let side of [-1,1]){
   g.save();g.scale(side,1)
   fill(g,w1+12,-1,Math.max(0,w/2-w1-4),2,grad(g,[w1,0,w/2,0],[[0,accent],[1,accent+'00']]))
   poly(g,[[w1-8,0],[w1,-7],[w1+8,0],[w1,7]],accent);g.restore()
 }
 title(g,txt,0,0,bw,h,accent,{flat:true,condensed:true});g.restore()
}
function box(g,screen,x,y,w,h,a,angle=0,round=26){
 g.save();g.translate(x,y);g.rotate(angle);g.translate(-w/2,-h/2)
 let inset=6
 g.save();g.shadowBlur=26;g.shadowColor='#01051de0';g.shadowOffsetY=16
 fill(g,-inset,-inset,w+2*inset,h+2*inset,grad(g,[0,0,w,h],[[0,'#ffffff'],[.2,a],[.44,'#203566'],[.7,'#344677'],[1,a]]),round+inset);g.restore()
 fill(g,-3,-3,w+6,h+6,'#08142e',round+3)
 rect(g,0,0,w,h,round);g.clip();g.drawImage(screen,0,0,w,h);g.restore()
}
const rng=seed=>()=>((seed=(Math.imul(seed,1664525)+1013904223)>>>0)/4294967296)
function block(g,x,y,s,a,theta=0,alpha=1){
 g.save();g.translate(x,y);g.rotate(theta);g.globalAlpha*=alpha
 const r=s*.12
 fill(g,-s/2,-s/2,s,s,grad(g,[0,-s*.5,s*.3,s*.5],[[0,'#fff'],[.16,a],[1,'#16113d']]),r)
 fill(g,-s*.419,-s*.415,s*.838,s*.82,grad(g,[0,-s*.4,0,s*.4],[[0,a],[.7,a+'bb'],[1,'#f3ffff']]),r*.63)
 poly(g,[[-s*.40,-s*.38],[s*.37,-s*.38],[-s*.40,-s*.1]],'#ffffff75');g.restore()
}
const load=async f=>loadImage(fs.readFileSync(local(f)))
module.exports={fs,path,cp,createCanvas,brief,root,out,local,ff,fp,probe,run,output,dims,rgb,cn,display,pi,tau,grad,rect,fill,poly,cover,glow,title,tag,box,rng,block,load,defaultCuts}
