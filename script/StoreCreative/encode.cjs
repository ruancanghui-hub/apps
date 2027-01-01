'use strict'
const {once}=require('node:events')
const {cp,ff,run}=require('./core.cjs')
const flags=(level)=>['-c:v','libx264','-profile:v','high','-level:v',level,'-threads','4','-pix_fmt','yuv420p','-preset','veryfast','-g','60','-bf','2','-b:v','11200k','-minrate','11200k','-maxrate','11200k','-bufsize','11200k','-x264-params','nal-hrd=cbr:force-cfr=1:filler=1','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-movflags','+faststart']
const begin=['-nostdin','-v','error','-y']
function writer(w,h,level,dest,seconds,sound=false){
 const a=sound?['-f','lavfi','-i','anullsrc=channel_layout=stereo:sample_rate=48000','-c:a','aac_at','-aac_at_mode','cbr','-b:a','256k']:['-an']
 const child=cp.spawn(ff,[...begin,'-f','rawvideo','-s',w+'x'+h,'-framerate','30','-pix_fmt','rgba','-i','pipe:0',...a,'-t',String(seconds),'-vf','scale=out_color_matrix=bt709:flags=bicubic',...flags(level),dest],{stdio:['pipe','ignore','inherit']})
 let failure
 child.stdin.on('error',err=>{failure=err})
 const done=once(child,'close')
 return {async write(canvas){
     if(failure)throw failure
     const bytes=canvas.data()
     await new Promise((resolve,reject)=>child.stdin.write(bytes,e=>e?reject(e):resolve()))
  },async end(){child.stdin.end();const [code]=await done;if(code||failure)throw failure||Error('encoding '+code)}}
}
const resize=(src,dst,w,h)=>run(ff,[...begin,'-i',src,'-vf','scale='+w+':'+h+':flags=lanczos','-an',...flags('4.0'),dst])
module.exports={writer,resize,begin}
