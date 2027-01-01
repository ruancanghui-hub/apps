'use strict'
const {fs,path,createCanvas,brief,out,local,output,dims,rgb,pi,tau,grad,rect,fill,poly,cover,glow,title,tag,box,rng,block,load}=require('./core.cjs')
const rift=brief.theme==='rift'
const colors=['#5cf2ff','#d796ff','#50ffe2','#ffa667']
function poster(c,b,k,img,art,tablet){
 const g=c.getContext('2d'),w=1200,h=c.height*w/c.width
 g.scale(c.width/w,c.width/w)
 g.imageSmoothingQuality='high'
 const a=colors[k],base='#050924',border=rift?'#050620':'#0d1432'
 const side=art&&tablet&&rift&&k!==0; const artH=side?560:art?(k===0&&rift?590:tablet?770:915):340
 const top=side?223:art?(tablet?348:k===0&&rift?506:611):165
 fill(g,0,0,w,h,grad(g,[0,0,w,h],[[0,'#101e4c'],[.48,base],[1,'#13285c']]))
 if(art){
   if(side){cover(g,art,k===3?0:447,0,753,artH,.5,0);fill(g,0,0,w,artH,grad(g,[0,0,w,0],k===3?[[.16,border+'00'],[.61,border]]:[[.39,border],[.74,border+'00']]))}else cover(g,art,0,0,w,artH,.5,0)
   fill(g,0,0,w,artH+1,grad(g,[0,0,0,artH],[[0,border+'00'],[side?.53:Math.min(.85,(top-149)/artH),border+'00'],[side?.86:top/artH,border+'da'],[1,border]]))
 }
 fill(g,0,artH-1,w,h-artH+1,grad(g,[0,artH,0,h],[[0,border],[.56,'#0e1b45'],[1,'#080c28']]))
 const maxY=h-58,si=img.width/img.height
 let t=top+(tablet?165:225),sw=Math.min((maxY-t)*si,tablet?1050:970),sh=sw/si
 if(!tablet&&sw<675){sw=Math.min(675,(maxY-t)*.68);sh=sw/si}
 let center=t+sh/2
 // Orbit lines run behind the unmodified game viewport.
 const rand=rng(k*23+8)
 glow(g,230,t+sh*.3,740,a,.37)
 glow(g,1040,t+sh*.8,890,rift?'#fe285f':a,.42)
 g.save();rect(g,0,t-106,w,h);g.clip();g.globalCompositeOperation='screen'
 for(let i=0;i<16;i++){
   let left=i%2===1,x=left?0:w, y=center+(i%4<2?1:-1)*sh*.27
   g.save();g.translate(x,y);g.scale(left?1:-1,1);g.rotate(-.35)
   g.beginPath();g.ellipse(500,0,576+rand()*142,300+rand()*72,0,0,tau);g.lineWidth=rand()*6+1;g.strokeStyle=left?a:(rift?'#fc426a':a);g.globalAlpha=.05+rand()*.25;g.stroke();g.restore()
 }
 for(let i=0;i<175;i++) {let x=rand()*w,y=top+155+rand()*h;g.globalAlpha=rand()*.87;fill(g,x,y,rand()*3+1,rand()*6+2,'#defcff')}
 g.restore()
 if(rift&&k===0){
  const dim=tablet?53:62
  title(g,b.name,600,tablet?133:193,359,dim,'#ffda73')
 }
 let tx=side?(k===3?838:362):598;title(g,b.titles[k],tx,top,side?626:1040,side?99:tablet?112:151,a,{condensed:rift,flat:!rift})
 if(b.details?.[k])tag(g,b.details[k],tx,top+(tablet?102:135),side?655:944,side?44:tablet?48:57,a)
 box(g,img,600,center,sw,sh,a,0,32)
 if(rift&&!tablet){
   for(let [x,y,s,angle,color,coords] of [
     [32,t+sh*.23,66,-.48,a,[[0,0],[1,0],[0,1],[0,2]]],
     [w-60,t+sh*.75,71,.48,k===1?'#ffa74e':'#ff627f',[[0,0],[1,0],[-1,0],[0,1]]],
     [w-78,t+sh*.06,43,.42,'#fdd456',[[0,0],[1,0],[0,1],[1,1]]],
     [24,t+sh*.89,43,-.87,'#8479ff',[[0,0],[1,0],[2,0],[3,0]]]]){
     g.save();g.translate(x,y);g.rotate(angle);glow(g,0,0,s*2.25,color,.36)
     for(let [xx,yy] of coords)block(g,xx*s,yy*s,s*.96,color)
     g.restore()
   }
 }
}
async function go(){
 const [language,index,mode]=process.argv.slice(4),b=brief.locales[language],k=Number(index)
 const ap=brief.art?.[k]
 const art=ap&&fs.existsSync(local(ap))?await load(ap):null
 for(const family of ['phone','pad']){
   let f=b[family]?.[k]
   if(!f||!fs.existsSync(local(f)))continue
   let img=await load(f)
   if(img.width>img.height)throw Error('需要竖屏素材 '+f)
   for(let [device,[w,h]] of Object.entries(dims)){
     if((device==='iPad')!==(family==='pad'))continue
     const master=mode==='master',thumb=mode==='thumb'
     if((master||thumb)&&!['iPhone','iPad'].includes(device))continue
     if(thumb||master){const long=master?7680:684;w=Math.round(w*long/h);h=long}
     const canvas=createCanvas(w,h)
     poster(canvas,b,k,img,art,device==='iPad'||device.startsWith('Duo'))
     rgb(canvas,output(language,master?'8K':thumb?'sample':'screenshots',device,'0'+(k+1)+(master?'.jpg':'.png')))
   }
 }
}
go().catch(e=>{console.error(e);process.exitCode=1})
