'use strict'
const {fs,path,createCanvas,brief,local,output,dims,rgb,pi,tau,grad,rect,fill,poly,cover,glow,title,tag,box,rng,block,load}=require('./core.cjs')
const {writer,resize}=require('./encode.cjs')
const [language,slot,mode]=process.argv.slice(4), b=brief.locales[language]
const rift=brief.theme==='rift',header=slot==='header',w=header?3840:1920,h=header?1646:1280,duration=header?10:8
const cyan='#5ff2ff',red='#ff5347',purple='#b376ff'
const clamp=v=>Math.min(1,Math.max(0,v)),ease=v=>clamp(v)**2*(3-2*clamp(v))
function backdrop(g,art,screen){
 fill(g,0,0,w,h,grad(g,[0,0,w,h],[[0,'#062958'],[.5,'#050621'],[1,'#580732']]))
 if(art){
   if(header)cover(g,art,0,0,w,h,.5,.39)
   else {g.save();g.globalAlpha=.62;cover(g,art,0,0,w,h,.51,.49);g.restore()}
 }
 fill(g,0,0,w,h,grad(g,[0,0,0,h],[[0,'#03052625'],[.55,'#080a2000'],[1,'#020424ed']]))
 if(header){
   glow(g,1850,834,929,'#040725',.93)
   // Preserve the central action while leaving the lower-left area quiet.
   fill(g,0,0,1700,h,grad(g,[0,h,1030,h*.46],[[0,'#050721e0'],[1,'#05092500']]))
 }else{
   glow(g,952,580,960,'#030826',.99);glow(g,950,694,580,'#085499',.43)
 }
 if(!rift&&screen){
   const maxH=header?622:496,maxW=header?515:335,sw=Math.min(maxH*screen.width/screen.height,maxW)
   box(g,screen,header?2440:1290,header?817:647,sw,sw*screen.height/screen.width,cyan,0,23)
 }
 if(rift&&header&&screen){
   const board=createCanvas(336,589)
   board.getContext('2d').drawImage(screen,screen.width*.041,screen.height*.20,screen.width*.58,screen.height*.535,0,0,336,589)
   glow(g,2448,824,538,cyan,.36)
   box(g,board,2468,820,336,589,cyan,.064,18)
 }
}
function orbit(g,t){
 let theta=t*tau
 const rand=rng(640)
 g.save();g.globalCompositeOperation='screen'
 for(let k=0;k<2;k++){
   let c=k?red:cyan
   g.save();g.translate(1888,858);g.rotate(k?.169:-.155)
   for(let j=0;j<4;j++){
    let rx=1410+j*48,ry=330+j*25
    const start=theta*(k?-1:1)+j*.1+k*pi
    g.lineWidth=1+j*.66
    g.beginPath();g.ellipse(0,0,rx,ry,0,0,tau);g.strokeStyle=c+'45';g.stroke()
    for(let s=0;s<35;s++){
      let z=start+s*.016*(k?-1:1)
      g.beginPath();g.ellipse(0,0,rx,ry,0,z,z+.0165);g.globalAlpha=.80*s/35;g.strokeStyle=c;g.stroke()
    }
    let z=start+.55*(k?-1:1)
    glow(g,rx*Math.cos(z),ry*Math.sin(z),55,c,.88)
   }
   g.restore()
 }
 for(let i=0;i<104;i++){
   let x=rand()*w,y=1075*rand()+108,rad=1.7+rand()*4.3
   let dx=Math.cos(theta+tau*rand()),dy=Math.sin(theta+tau*rand())
   g.globalAlpha=.31+.30*dx
   fill(g,x+dx*68,y+dy*45,rad*2,rad,rand()<.5?cyan:'#ffd391')
 }
 g.restore()
 glow(g,1817,1055,373,cyan,.18-.17*Math.cos(theta))
 if(rift)for(let i=0;i<4;i++){
   let x=[1070,1214,2720,2800][i],y=[1004,564,610,975][i],a=i<2?cyan:red
   g.save();g.translate(x+30*Math.cos(theta+i),y+49*Math.sin(theta+i));g.rotate(i+.4*Math.sin(theta));glow(g,0,0,98,a,.4)
   for(let [x,y] of [[0,0],[45,0],[0,45],[0,90]])block(g,x,y,43,a)
   g.restore()
 }
}
function clearScene(g,time){
 const x0=960-9*21,y0=865,s=42,fall=3.9
 let p=ease((time-2)/.98),reset=ease((time-5.8)/1.7),stay=1-reset
 let light=Math.exp(-Math.pow((time-3.80)*1.9,2))
 glow(g,960,828,469,cyan,.22+light*.51)
 g.save();g.translate(x0,y0)
 const palette=[cyan,'#8c72ff','#ffb940','#fd5aae','#41eba4']
 const line=(x,y,col,o=1,size=1)=>block(g,x*s,-y*s,(s-2.3)*size,col,0,o)
 let begin=4
 for(let x=0;x<10;x++){
   for(let y=0;y<2;y++){
     const dist=Math.abs(x-begin)/5, fade=ease((time-fall-dist*.47)/.36)
     let alpha=1-fade+reset
     if(x!==begin)line(x,y+reset*(1-reset)*-1.8,palette[(x+Math.floor(x/2)+y)%5],alpha,alpha)
     if(x===begin&&time<2.96)line(x,y,cyan,.14+.11*Math.sin(time*pi)**2)
   }
 }
 const body=ease((time-4.71)/.49)
 for(let y=0;y<4;y++){
   const a=1-ease((time-fall)/.37),bright=y<2?a:1-reset
   line(begin,y+4.0*(1-p)-2*body,cyan,bright,bright)
   if(time>5.8)line(begin,y+4.0+(1-reset)*1.7,cyan,reset,reset)
 }
 for(let j=0;j<2;j++){
   const start=1.2*(time-3.65)
   if(start>=0&&start<=1){
    let ll=235*Math.sin(start*pi/2)
    fill(g,184-ll,-j*42-8,ll*2,17,'#ffffff',8)
    for(let z of [-1,1])glow(g,184+ll*z,-j*42,92,cyan,.92)
   }
 }
 g.restore()
}
function animate(g,t){
 if(header)orbit(g,t)
 if(!header&&rift)clearScene(g,t*duration)
 if(!header&&!rift)glow(g,1279,601,328,cyan,.09+.09*Math.cos(t*tau))
 let str=header?b.name:(b.search||b.titles[0])
 title(g,str,header?1730:rift?960:795,header?812:rift?467:640,header?1034:rift?990:636,header?257:rift?132:113,cyan,{condensed:rift,flat:!rift})
}
async function main(){
 let a=brief.art?.[0],art=a&&fs.existsSync(local(a))?await load(a):null
 if(rift&&brief.product==='com.a7345678.blockbattle'&&brief.liveBoard===true){
   return require('./rift-loops.cjs').make({b,language,slot,mode,backdrop:g=>backdrop(g,art,null),orbit})
 }
 let screenfile=b.phone?.[0]||b.pad?.[0]
 const screen=screenfile&&fs.existsSync(local(screenfile))?await load(screenfile):null
 function still(long){
   let cw=long||w,ch=Math.round(cw*h/w),c=createCanvas(cw,ch),g=c.getContext('2d')
   g.scale(cw/w,cw/w);g.imageSmoothingQuality='high'
   backdrop(g,art,screen);animate(g,header?.48:.2)
   rgb(c,output(language,long?'8K':'creative',slot+(long?'.jpg':'.png')))
 }
 if(mode!=='movie'){still(0);if(mode==='sample')return;still(7680)}
 const bg=createCanvas(w,h),c=createCanvas(w,h),g=c.getContext('2d')
 backdrop(bg.getContext('2d'),art,screen)
 const dest=output(language,'creative',slot+'.mp4')
 const enc=writer(w,h,header?'5.1':'5.0',dest,duration)
 try{
  for(let f=0;f<duration*30;f++){
   g.drawImage(bg,0,0)
   animate(g,f/(30*duration))
   await enc.write(c)
  }
 }finally{await enc.end()}
 resize(dest,output(language,'level4-reference',slot+'.mp4'),header?1920:1536,header?824:1024)
}
main().catch(e=>{console.error(e);process.exitCode=1})
