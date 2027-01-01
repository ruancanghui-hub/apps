#include <metal_stdlib>
using namespace metal;
typedef texture2d<float,access::sample> Plate;
constexpr sampler lin(coord::normalized,filter::linear,mip_filter::linear,address::clamp_to_edge);
constant float H = 16.0f/9.0f;
constant float PI=3.14159265f;
float2 rot(float2 p,float a){float s=sin(a),c=cos(a); return float2(c*p.x-s*p.y,s*p.x+c*p.y);}
float hash(float2 p) {
    float3 q=fract(float3(p.xyx)*float3(.1031,.103,.0973));
    q+=dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float circle(float2 p,float r,float aa){return 1-smoothstep(r-aa,r+aa,length(p));}
float box(float2 p,float2 s,float r){
    float2 q=abs(p)-s+r;
    return length(max(q,0.0))+min(max(q.x,q.y),0.0)-r;
}
float solid(float d,float aa){return 1-smoothstep(-aa,aa,d);}
float3 over(float3 rgb,float4 art,float a=1.0){return rgb*(1-art.w*a)+art.xyz*a;}
float2 dims(Plate image){return float2(image.get_width(), image.get_height());}
bool within(float2 uv){return all(uv>=0.0)&&all(uv<=1.0);}
float4 fit(Plate image,float2 p,float w,float h,float res){
    float2 size=dims(image);
    float factor=min(w/size.x,h/size.y);
    float2 uv=p/(factor*size)+.5;
    return within(uv)?image.sample(lin,uv,level(max(0.0,log2(1.0/(factor*res))))):float4(0);
}
float3 scene(Plate image,float2 p,float aspect,float blur){
    float2 size=dims(image);
    float2 uv=(p-.5)*min(size.x,size.y/aspect)*float2(1,aspect)/size+.5;
    return image.sample(lin,uv,level(blur)).rgb;
}
float4 label(Plate labels,float2 p,float2 center,float2 size,float2 cell,float2 extent){
    float2 uv=(p-center)/size+.5;
    return within(uv)?labels.sample(lin,cell+uv*extent):float4(0);
}
float3 numeral(float3 col, Plate labels,float2 p,float v,float scale){
    int value=int(round(v));
    int count=value>=1000?4:value>=100?3:value>=10?2:1;
    p/=scale;
    p.x+=.035;
    int id=int(floor(p.x/.067+.5*count));
    if(id>=0&&id<count){
        int digit=int(value/pow(10.0,float(count-1-id)))%10;
        float x=(float(id)+.5-.5*count)*.067;
        col=over(col,label(labels,p,float2(x,0),float2(.077,.124),float2(.1*digit,0),float2(.1,.4)));
    }
    return over(col,label(labels,p,float2(.0335*count+.046,.016),float2(.114,.067),float2(0,.7),float2(.2,.3)));
}
// Depth-separated, jittered layers of suspended droplets. Each mote refracts a highlight.
float3 motes(float2 p,float seconds,float seed,float3 accent,float scale,float wet){
    float2 g=(p+float2(.012*sin(p.y*7+seconds),seconds*.037))*scale;
    float2 cell=floor(g);
    float h=hash(cell+seed);
    float2 q=fract(g)-.5-.33*sin(h*float2(713,958)+seconds*float2(.64,.31));
    float r=.009+.063*h*h;
    float d=length(q);
    float wave=.5+.5*sin(8*h+seconds*1.7);
    float haze=exp(-65*d*d)*.097;
    float star=exp(-95*min(abs(q.x),abs(q.y))-18*d)*wave;
    float gem=circle(q,r,.014)*.18+circle(q+float2(.29,.36)*r,.32*r,.012)*.41;
    float shine=mix(star,gem,wet);
    return accent*(haze+shine)*smoothstep(.28,.85,h)*(.3+wave);
}
float3 ripple(float2 p,float u,float3 accent){
    p.y*=3.95;
    float d=length(p);
    float a=d-.62*u;
    float wave=exp(-abs(a)*42)*(.6+.4*cos(a*170));
    return accent*wave*(1-smoothstep(.35,1.0,u))*.71;
}
float3 cursor(float3 rgb,float2 p,float v,float aa,float3 ink){
    if(v<=0||v>=1)return rgb;
    float dist=length(p);
    float halo=exp(-abs(dist-.155*v)*340)*.82*(1-v);
    float down=sin(min(1.0,v*2.3)*PI*.5);
    float body=circle(p,.024+down*.005,aa);
    return mix(rgb+ink*halo+ink*.28*exp(-dist*31),float3(1),body*(1-smoothstep(.2,.85,v))*.88);
}
float3 stamp(float3 col,float2 p,float u,float aa,float3 tint) {
    float2 a=float2(-.038,0),b=float2(-.013,.027),c=float2(.041,-.03);
    float2 ab=b-a,bc=c-b;
    float d=length(p-a-ab*clamp(dot(p-a,ab)/dot(ab,ab),0.0,saturate(u*3)));
    if(u>.33)d=min(d,length(p-b-bc*clamp(dot(p-b,bc)/dot(bc,bc),0.0,saturate((u-.33)*1.5))));
    return mix(col,tint,solid(d-.006,aa)*smoothstep(0.0,.09,u));
}
float spring(float t){return 1.0-exp(-7.0*t)*cos(11.0*t);}
float3 slab(float3 c, Plate plane, float2 p,float2 size,float aa,float shade,float res,float depth){
    float d=box(p,size*.5,.025);
    c*=1-.54*exp(-max(0.0,box(p-float2(0,.021),size*.5,.03))*31);
    float4 obj=fit(plane,p,size.x,size.y,res);
    float3 card=over(float3(.09,.16,.2)*shade,obj);
    return mix(c,card+depth*exp(-abs(d)*364),solid(d,aa));
}

kernel void motion(texture2d<float,access::write> out [[texture(0)]],
        Plate title [[texture(1)]],Plate labels [[texture(2)]],Plate back [[texture(3)]],
        array<Plate,4> art [[texture(4)]],constant float4* k [[buffer(0)]],uint2 gid [[thread_position_in_grid]]) {
    float res=out.get_width(),aa=.95/res;
    float2 p=(float2(gid)+.5)/res;
    float t=k[0].x,u=k[0].y,s=k[0].z,left=k[0].w;
    int style=int(k[1].x), fx=int(k[1].y), lens=int(k[1].z), shot=int(k[1].w);
    float3 accent=k[2].rgb, milk=float3(1,.988,.948);
    float4 flags=k[3],values=k[4];
    float wet=max(flags.w,float(fx==3));
    float kind=float(style);
    float ease=smoothstep(.0,1.,u);
    float push=exp(-u*7.0);
    float fade=shot==0?1:smoothstep(0.0,.34,s);
    float end=shot==3?1:smoothstep(0.0,.28,left);
    float2 center=float2(.5,.923+(style==1?.051:0.0));
    float3 cast=float3(.025,.068,.102)+accent*.043;
    float2 travel=0;
    float roll=0,zoom=1;
    switch(lens){
        case 0: zoom=1+.41*push+.062*ease;roll=-.081*push;break;
        case 1: travel.x=.12*(ease-.5);zoom=.99+.045*u;break;
        case 2: travel.x=.09*sin(2*PI*u)*(.9-u);roll=.07*sin(u*PI*1.65);break;
        case 3: roll=.16*exp(-u*3)*cos(4*u)-.03;zoom=.87+.17*spring(u*1.4);travel.x=-.082*push;break;
        case 4: zoom=.966+.103*ease;travel=float2(.055,-.04)*(ease-.5);break;
        case 5: zoom=.83+.19*spring(u*1.75);travel.y=-.235*push;roll=-.102*push;break;
        default: travel.y=.103*(.5-ease);zoom=1.09-.1*ease;break;
    }
    float2 rel=p-center;
    float2 q=rot(rel-travel,-roll)/zoom;
    float2 b=(p-float2(.5,H*.5)-travel*.28)/float2(1,H)/(1.09+.1*zoom);
    b=rot(b,-roll*.2)+float2(.5+.022*sin(t*.51),.5);
    float dist=length(rel);
    float3 col=cast+accent*(.065+.22*exp(-3.2*dist));
    if(flags.x>0) {
        float depth = style==1?1.05:style==2?.51:style==3?1.25:.62;
        float blur=depth+push*2.1+(fx==4?1.45:0);
        float3 bg=scene(back,b,H,blur);
        col=mix(col,bg,style==3?.75:.96);
    } else {
        float2 sun=rel+float2(.31,.31);
        col+=accent*.33*exp(-dot(sun,sun)*4);
        col+=.043*sin(9*dist-1.8*t+sin(q.x*9));
    }
    float luma=dot(col,float3(.299,.587,.114));
    col=mix(float3(luma),col,1.04);
    float edge=smoothstep(.24,.79,dist);
    col*=1-.38*edge;
    if(style==3){
        float2 line=abs(fract((p+float2(.0,.027*t))*10)-.5);
        col+=accent*(1-smoothstep(.002,.012,min(line.x,line.y)))*.06;
    }
    // The platform changes the staging: close confrontation, drifting portrait,
    // tabletop spread or indexed detail. Separate from the subject's own motion.
    col+=motes(p,t,kind+3,accent,8.4,wet)*.72;
    col+=motes(p,t*.67,17,milk,16.2,wet)*.41;
    float gain = smoothstep(0.,.24,u);
    float2 a=q;
    if(fx==1) {
        int n=max(1,min(int(flags.y),flags.z>0?int(flags.z):4));
        int selected=min(1,n-1);
        float shift=smoothstep(.12,.48,u);
        float hit=smoothstep(.45,.5,u)*(1-smoothstep(.5,.62,u));
        float pop=spring(max(0.0,u-.49)*2.7);
        // Cards settle behind the selected object, so it always owns the foreground.
        for(int pass=0;pass<n;pass++){
            int j=(pass==n-1?selected:pass>=selected?pass+1:pass);
            float idx=float(j),hero=float(j==selected),local=saturate((u-.042*idx)*3.75);
            float x=idx-selected*shift;
            float2 at=float2(.34*x,-.03+.051*abs(x));
            float z=.27+.15*hero*shift;
            float theta=-.046*x;
            if(style==1){
                at=float2(.355*x,.096*abs(x)-.016);
                z=.23+.245*hero;theta=.125*x;
            } else if(style==2){
                at=float2((float(j%2)-.5)*.39,(float(j/2)-.5)*.392);
                z=.23;theta=.071*sin(4.1*idx);
            } else if(style==3){
                at=float2(-.31+.205*idx,.105-.08*hero*shift);
                z=.17+.087*hero;theta=0;
            } else {
                at.y+=.019*sin(t*3+idx);theta+=.36*push;
            }
            if(n==1){at=float2(0,0);z=.465;theta=.062*cos(3*u);}
            at.y+=.39*(1-spring(local))-.058*hero*pop;
            z*=1+hero*(pop*.077-hit*.08);
            float2 f=rot(a-at,-theta);
            float mask=exp(-length(f/float2(1,1.12))*9);
            col=mix(col,cast,.53*exp(-length(f)*4));
            col+=accent*mask*(.22+.69*hero*gain);
            col+=ripple(f-float2(0,z*.59),fract(u*1.31+.12*idx),accent)*.49;
            float4 src=fit(art[j],f,z,z*1.22,res);
            col=over(col,src);
            if(flags.z>idx) {
                float2 dim=float2(style==1?.146:.177,.064);
                float2 h=f-float2(0,.635*z+.034);
                float light=hero*shift;
                float d=box(h,.5*dim,.032);
                col=mix(col,mix(cast,accent,light),solid(d,aa)*.98);
                float4 txt=label(labels,h,float2(0),float2(style==1?.153:.182,.084),float2(idx*.25,.4),float2(.25,.30));
                col=mix(col,mix(milk,cast,light),txt.a);
            }
            if(hero>0)col=cursor(col,f-float2(.048,.064),(u-.465)*3.6,aa,accent);
        }
    } else if(fx==2){
        float amount=smoothstep(.15,.72,u);
        float value=mix(values.x,values.y,amount);
        if(flags.z>1) value=round(value/5)*5;
        float pos=flags.z>1?value*.1:amount*18;
        float2 target=a-float2(style==3?-.174:0,style==2?-.093:-.14);
        if(style==1)target=rot(target,.08*(1.-amount));
        if(style==2)target=rot(target,-.093+.14*amount);
        float radius=.289+.006*sin(s*3.12);
        float ring=abs(length(target)-radius);
        if(style==0){
        col+=accent*(.056*exp(-ring*38)+.55*exp(-ring*590));
        col=mix(col,cast,.47*circle(target,radius,aa));
        float angle=fract(atan2(target.x,-target.y)/(2*PI)+1);
        float ticks=abs(fract(angle*60+.5)-.5);
        col+=accent*float(angle<amount)*solid(ring-.005,aa);
        col+=accent*.67*solid(ticks-.04,.012)*solid(abs(length(target)-radius+.019)-.007,aa);
        } else if(style==1){
            float2 below=target-float2(0,.238);
            col+=ripple(below,fract(.42*s),milk)+ripple(below,fract(.42*s+.5),accent);
            col+=accent*.11*exp(-abs(target.x+target.y*.43+.18)*15);
        } else if(style==3){
            float2 tube=target-float2(.224,0);
            for(int k=0;k<3;k++){
                float y= (k-1)*.163;
                float2 pt=tube+float2(0,y);
                float d=abs(pt.y);
                col+=accent*(.19+.47*step(-y,.16-amount*.32))*solid(d-.0013,aa)*solid(abs(pt.x-.055)-.086,aa);
                col+=accent*circle(pt+float2(.031,0),.005,aa);
            }
            col+=accent*.4*exp(-abs(tube.x)*215)*solid(abs(tube.y)-.165,aa);
        }
        float w=style==2?.41:style==1?.429:.36;
        float4 src=fit(art[int(min(1.,max(0.,flags.y-1)))],target,w,w*1.25,res);
        float wave=target.y-mix(.21,-.192,amount)*w/.36-.009*sin(27*target.x+t*4.3);
        float3 cup=mix(src.rgb*.57,src.rgb,smoothstep(-.008,.009,wave));
        col=over(col,float4(cup,src.a));
        col+=src.a*accent*(.59*exp(-abs(wave)*241)+.17*exp(-abs(wave)*39));
        float2 h=a-float2(0,.307);
        float boxd=box(h,float2(.432,.137),.051);
        float3 ink=milk;
        if(style==0){
            col=mix(col,cast,.87*solid(boxd,aa));
            col+=accent*.28*exp(-abs(boxd)*600);
        } else if(style==1) {
            col*=1.-.68*exp(-abs(h.y)*12);
            h.x*=1.19;h.y+=.018;
        } else if(style==2) {
            h=rot(h,-.034);
            h.y-=.026;
            float yEdge=abs(h.y+.012)-.085;
            float paper=solid(yEdge-.003*hash(floor(float2(h.x*450.,6))),aa);
            col=mix(col,milk-.053*hash(float2(gid)),paper*.97);
            ink=cast;
        } else {
            h.y+=.055;
            col*=1.-.62*exp(-abs(h.y-.041)*14);
            col+=accent*.65*solid(abs(h.y-.107)-.0009,aa)*solid(abs(h.x)-.389,aa);
        }
        float f=h.x/.034+pos;
        float vertical=abs(fract(f+.5)-.5);
        float len=fmod(abs(round(f)),5.)<.1?.034:.016;
        float ruler=solid(abs(h.y-.052)-len,aa)*solid(vertical-.033,.022);
        col=mix(col,ink,.87*ruler*(1-smoothstep(.319,.41,abs(h.x))));
        col=mix(col,style==2?float3(.85,.24,.056):accent,solid(box(h-float2(0,.044),float2(.003,.051),.003),aa));
        if(flags.z>1) {
            if(style==3){
                float2 meter=target-float2(.48,0);
                col=numeral(col,labels,meter,value,1.05);
                col+=accent*.82*circle(meter-float2(-.256,.16-.32*amount),.009,aa);
            } else if(style==2){
                float2 number=h+float2(0,.054);
                col=mix(col,ink,numeral(float3(0),labels,number,value,.62).r);
            } else col=numeral(col,labels,h+float2(0,.061),value,.81);
        }
        col=cursor(col,h-float2(.168-.34*amount,.065),(u-.098)*1.33,aa,accent);
    } else if(fx==3){
        float level=smoothstep(.12,.77,u);
        float jump=max(0.0,sin(PI*saturate((u-.67)/.29)));
        float2 f=a-float2(0,.023-.091*jump+.011*sin(4*s));
        float w=style==0?.637:style==1?.526:style==2?.554:.501;
        float4 obj=fit(art[0],f,w,w*1.08,res);
        float2 water=a-float2(0,.309);
        col*=1-.4*exp(-length(water*float2(4,26)));
        col+=ripple(water,fract(s*.65),accent)*.78+ripple(water,fract(s*.65+.42),milk)*.39;
        float surface=f.y-(.50-level)*w*1.14+.015*cos(16*f.x+s*4)+.006*sin(42*f.x-s*5);
        float pale=dot(obj.rgb,float3(.27,.65,.08));
        float3 untinted=mix(float3(pale*.84,pale*.89,pale*.95),obj.rgb,.04);
        float3 color=mix(untinted,obj.rgb,smoothstep(-.012,.012,surface));
        float glow=exp(-abs(surface)*74);
        color+=obj.a*accent*(.88*exp(-abs(surface)*397)+.28*glow);
        col+=accent*exp(-length(f)*4)*.39;
        col=over(col,float4(color,obj.a));
        for(int k=0;k<13;k++){
            float r=hash(float2(k,8.0));
            float time=saturate((u-.62-.075*r)*3.46);
            float2 speck=float2(.08+(k%2==1?1.0:-1.0)*(.12+.35*time)*sin(k*23.+1),.27-time*(1.4+r)+time*time*1.94);
            col+=milk*(.67*circle(a-speck,.009*(1-time),aa)+.25*exp(-length(a-speck)*79))*sin(PI*time);
        }
        if(style==3){
            float y=(.5-level)*w*1.14;
            float signX=abs(a.x);
            col+=accent*solid(abs(a.y-y)-.001,aa)*smoothstep(.251,.281,signX)*(1-smoothstep(.369,.371,signX));
            col+=accent*.81*circle(float2(signX-.277,a.y-y),.005,aa);
        }
    } else if(fx==4) {
        if(style==3){
            float2 h=rel-0.43*travel;
            float size=.369+.017*ease;
            float radius=box(h,float2(size),.004);
            float2 uv=.5+h/(2*size);
            float progress=smoothstep(.068,.665,u);
            float line=uv.y-progress;
            float4 img=art[0].sample(lin,saturate(uv));
            float3 exposure=mix(img.rgb,float3(.18,.43,.49)*dot(img.rgb,float3(.24,.66,.10)),smoothstep(-.005,.005,line));
            col=mix(col,exposure,solid(radius,aa));
            col+=accent*exp(-abs(line)*105)*solid(abs(h.x)-size,aa)*(1-smoothstep(.954,1.,progress));
            float2 corners=abs(h)-size-.025;
            col+=milk*.96*solid(min(box(corners+float2(.035,0),float2(.035,.002),.001),
                                      box(corners+float2(0,.035),float2(.002,.035),.001)),aa);
            float dn=smoothstep(.61,.8,u);
            col=mix(col,accent,circle(h-float2(.301,.293),dn*.052,aa)*dn);
            col=stamp(col,(h-float2(.301,.293))*1.5,dn,aa,cast);
        } else if(style==1) {
            float2 pos=rel-float2(.01-.025*ease,.031);
            float2 uv=pos/(1.11-.16*ease)+.5;
            float4 img=art[0].sample(lin,saturate(uv));
            float open=smoothstep(.03,.48,u);
            float blend=1-smoothstep(.28,.486,abs(pos.y));
            col=over(col,img,blend*open);
            col+=accent*exp(-abs(uv.x+.36*uv.y-1.65*u)*18)*.26*blend;
            col+=motes(p,t,3,milk,5,0)*.75;
        } else {
        float travel=spring(min(1.,u*2.3));
        float theta=mix(-1.42,.13,travel)+.119*cos(5*u);
        float2 f=rot(a-float2(.32*(1-travel),.35*(1-travel)),(style==2?.104:style==1?-.073:style==3?.0:-.052)+.206*(1-travel));
        float depth=max(.28,cos(theta)+.48*sin(theta)*f.x);
        f=float2(f.x/depth,f.y*(1-.46*sin(theta)*f.x/depth));
        float2 halfsize=float2(.339,.401);
        float d=box(f,halfsize,.013);
        if(style==2){
            float2 second=rot(f+float2(.004,.009),-.193);
            float m=solid(box(second,halfsize,.01),aa);
            col=mix(col,over(milk,fit(art[1],second+float2(0,.061),.627,.627,res)),m);
        }
        float sh=box(f-float2(.012,.031),halfsize,.014);
        col*=1-.68*exp(-max(sh,0.)*31);
        float3 card=float3(1,.972,.90);
        float2 picture=(f+float2(0,.062))/.627+.5;
        if(within(picture)) card=over(cast,art[0].sample(lin,picture));
        card+=.22*exp(-abs(f.x+.42*f.y+.78-1.7*u)*11);
        float4 ins=label(labels,f,float2(0,.328),float2(.468,.07),float2(.2,.7),float2(.8,.3));
        card=over(card,ins);
        card*=.91+.085*cos(theta);
        col=mix(col,card,solid(d,aa));
        float2 mark=f-float2(.265,.323);
        float k=smoothstep(.59,.69,u);
        col=mix(col,cast,circle(mark,.046*k,aa)*k);
        col=stamp(col,mark*1.63,saturate((u-.61)*6),aa,accent);
        if(style==2){
            float2 tape=rot(f+float2(.04,.398),-.09);
            float ragged=hash(floor(float2(tape.y*600,0)))*.006;
            float mask=solid(box(tape,float2(.148+ragged,.037),.0),aa);
            col=mix(col,float3(1,.844,.578)-.087*hash(float2(gid)),.72*mask);
        }
        }
    }
    else if(fx==6||fx==8) {
        int n=clamp(int(flags.y),1,3);
        for(int j=2;j>=0;j--){
            float lane=float(j)-1;
            float v=smoothstep(.1+.046*j,.59+.046*j,u);
            float scatter=1-v;
            float2 pos;
            float angle;
            if(fx==6) {
                pos=mix(float2(.54*lane,-.25*abs(lane)),float2(.092*lane,.064*lane),v);
                pos.y+=sin(PI*v)*(.31*lane+.07);
                angle=(.18+.43*scatter)*lane+sin(PI*v)*.47;
            }else{
                pos=float2(.65*(lane+v),.04*lane);
                angle=-.13*pos.x;
            }
            float2 size=float2(.53);
            if(fx==6 && style==1){
                pos=float2(lane*.304*scatter,.08+.19*j-.19*travel.y-.158*float(j==0));
                pos.y-=.237*float(j!=0)*v+.064*j*v;
                angle=(.14*lane+.02)*(1-v*.64);
                size*=1.12-.105*j;
            }else if(fx==6 && style==2){
                pos=float2(lane*.223,.008+lane*.203+.44*scatter);
                angle=.212*lane+.44*scatter;
                size*=.78;
            }else if(fx==6 && style==3){
                pos=float2(.325*lane,.113-.19*float(j==0)+scatter*.58);
                angle=.0;
                size*=.524;
            }
            float2 pt=rot(a-pos,angle);
            float aspect=dims(art[j%n]).y/dims(art[j%n]).x;
            size.y=min(size.x*aspect,.705);
            float2 uv=pt/size+.5;
            if(fx==6 && n>=2 && within(uv)){
                float2 f=uv;
                float progress=smoothstep(.2+.075*j,.68+.065*j,u);
                if(uv.y>.742) f.x+=(1-progress)*(j%2==0?1.0:-1.0);
                else f.y-=(1-progress)*.764;
                float inside=solid(box(pt,.5*size,.009),aa);
                col*=1-.38*exp(-max(0.,box(pt-float2(.012,.022),size*.5,.01))*53);
                float3 data=float3(.986,.966,.913);
                if(within(f)) data=over(data,art[j%n].sample(lin,f));
                col=mix(col,data,inside);
            }else{
                col=slab(col,art[j%n],pt,size,aa,1+.55*j,res,.19);
            }
        }
    } else if(fx==7||fx==9||fx==12){
        float arc=smoothstep(.09,.79,u);
        float angle=fract(atan2(a.x,-a.y)/(2*PI)+1);
        float d=length(a);
        float r=.341+.003*cos(t*6);
        if(fx==7){
            float ticks=abs(fract(angle*60+.5)-.5);
            float lines=solid(ticks-.039,.013)*solid(abs(d-r+.031)-.015,aa);
            col+=accent*lines*.65;
            float2 hand=rot(a,-arc*2*PI);
            col+=accent*solid(box(hand+float2(0,.136),float2(.004,.13),.004),aa);
        }
        float4 obj=fit(art[0],a,.39,.39,res);
        col=over(col,obj);
        float ring=abs(d-r);
        col+=accent*(.22*exp(-ring*79)+solid(ring-.005,aa))*(.17+.79*float(angle<arc));
        if(fx==9) {
            float2 badge=a-float2(.167,.161);
            col=mix(col,accent,circle(badge,.087*smoothstep(.39,.6,u),aa));
            col=stamp(col,badge,saturate((u-.55)*5),aa,cast);
        } else {
            col+=ripple(a-float2(0,.27),saturate((u-.39)*2),accent);
            col=cursor(col,a-float2(.039,.092),(u-.425)*2.8,aa,accent);
        }
    } else if(fx==10||fx==11){
        col=over(col,fit(art[0],a+float2(0,.135),.367,.367,res));
        float2 z=a-float2(0,.164);
        float x=z.x+.382;
        float phase=(x*.7+u);
        float f=sin(phase*15.1)+.45*cos(phase*24.3)+.27*cos(phase*39.);
        if(fx==10){
            float bar=abs(fract(x*63)-.5);
            float rise=sin(PI*saturate(x/.764));
            float gain=.03+.151*abs(f)*rise;
            float y=solid(abs(z.y)-gain,.006);
            col+=accent*solid(bar-.23,.056)*y*rise;
        }else{
            float path=f*.081;
            float mask=smoothstep(.0,.07,x)*(1-smoothstep(.689,.764,x));
            col+=accent*exp(-abs(z.y-path)*288)*mask*step(x,.764*ease);
            col+=accent*.4*exp(-abs(z.y-path)*32)*mask*step(x,.764*ease);
        }
    } else {
        float2 f=a;
        float4 obj=fit(art[0],f,.69,.767,res);
        if(fx==5){
            float limit=.65*(floor(18*smoothstep(.09,.63,u))/18-.5);
            col=over(col,obj,1-smoothstep(limit-.008,limit,f.x));
            col+=accent*solid(box(f-float2(limit,0),float2(.003,.13),.001),aa)*(.5+.5*sin(s*16));
        }else if(fx==13){
            float line=.863*(ease-.5);
            float gray=dot(obj.rgb,float3(.22,.61,.17));
            obj.rgb=mix(obj.rgb,float3(gray),smoothstep(line,line+.003,f.x));
            col=over(col,obj);
            col+=accent*exp(-abs(f.x-line)*180)*(1-smoothstep(.334,.406,abs(f.y)));
            col=cursor(col,f-float2(line,.16),(u-.09)*1.3,aa,accent);
        }else{
            col=over(col,obj);
            col+=motes(p,t*1.24,6,accent,4.4,0)*.77;
        }
    }
    // Foreground lens haze, stage-specific chapter wipes, small moving glints.
    float3 ray=accent*pow(saturate(1-abs(p.x+.27*p.y-1+.21*sin(t*.59))),7.0)*.072;
    col+=ray;
    col+=motes(p,t*.91,7,accent,4.1,wet)*.5;
    float veil=(1-smoothstep(.14,.65,p.y))*.85+smoothstep(1.182,1.69,p.y)*.941;
    col=mix(col,cast*.32,veil);
    float2 screen=p/float2(1,H);
    float2 words=screen;
    float inText=smoothstep(-.05,.45,s);
    if(shot==0) inText=.78+.22*inText;
    words.y+=(1-inText)*.026*(p.y<.85?1.0:-1.0);
    float4 lettering=title.sample(lin,words,level(max(0.0,log2(2160./res))));
    float reveal=1;
    if(style==0){
        reveal=shot==0?1.:smoothstep(0.0,.22,s-.128*p.x);
        float line=smoothstep(0.0,.44,s);
        col+=accent*.93*solid(box(p-float2(.069+.108*line,.446),float2(.108*line,.003),.002),aa);
    }
    if(style==2){
        float line=saturate((s-.13)*2.6);
        float x=(p.x-.31)/.38;
        float y=.412-.038*x*(1-x)+.003*sin(x*14);
        col+=accent*.87*solid(abs(p.y-y)-.003,aa)*step(0.,x)*step(x,line);
    }
    if(style==3){
        float x=(p.x-.069)/.83;
        float line=solid(abs(p.y-1.406)-.002,aa)*step(0.,x)*step(x,1.);
        col+=accent*line*(.2+.8*step(x,(shot+u)/4));
        col+=accent*circle(p-float2(.069+.83*(shot+u)/4,1.406),.006,aa);
    }
    col=over(col,lettering,inText*reveal*end);
    float v=min(fade,end);
    if(style==0) col=mix(milk,col,smoothstep(0.,.34,v));
    if(style==1) col=mix(cast*.28,col,.28+.72*v);
    if(style==2) col=mix(float3(.986,.902,.742),col,smoothstep(.0,.42,v-.136*p.x));
    if(style==3) col=mix(cast*.31,col,smoothstep(.0,.71,v-.28*screen.y));
    float grain=(hash(float2(gid)+floor(t*24))-.5)*.018;
    out.write(float4(saturate(col+grain),1),gid);
}
