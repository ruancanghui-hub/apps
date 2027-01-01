#include <metal_stdlib>
using namespace metal;

// World coordinates use the width of the frame as one unit. +Y points down.
// The corners are small rotating pieces of stock, projected from a 120 Hz simulation.
struct Piece { float4 centre; float4 spin; };
struct Camera {
    float4 clock;       // seconds, cut, chapter, caption exposure
    float4 sheet;
    float4 bottle;
    float4 lens;        // pitch, yaw, height, travelling distance
    float4 hero;
    float4 flight;      // pitch, yaw, flight fraction, shake drive
    float4 fire;        // pressure, progress of hold, advancing front, time since release
    float4 cue;         // time since entry, since ignition, in chapter, since shake
    float4 details;     // sketch, number of simulated scraps
    Piece bits[19];
};
constexpr sampler sharp(filter::linear,mip_filter::linear,address::clamp_to_edge);
constexpr sampler inked(filter::linear,address::clamp_to_zero);
constant float pi=3.14159265;
constant float2 middle=float2(.5,.88888889);
constant float3 brass=float3(1,.447,.108);
constant float3 jade=float3(.31,.98,.91);

float2 turn(float2 v,float a) {
    float s=sin(a),c=cos(a);
    return float2(c*v.x-s*v.y,s*v.x+c*v.y);
}
float rnd(float2 p){
    float3 v=fract(p.xyx*float3(.1031,.103,.0973));
    v+=dot(v,v.yzx+33.33);
    return fract((v.x+v.y)*v.z);
}
float n2(float2 p){
    float2 i=floor(p),u=fract(p);
    u=u*u*(3-2*u);
    return mix(mix(rnd(i),rnd(i+float2(1,0)),u.x),mix(rnd(i+float2(0,1)),rnd(i+1),u.x),u.y);
}
float g(float d){return exp2(-d*d);}
float aa(float d,float px){return 1-smoothstep(-px,px,d);}
float box(float2 v,float2 b) {
    float2 d=abs(v)-b;
    return length(max(d,0.))+min(max(d.x,d.y),0.);
}
float seg(float2 p,float2 a,float2 b){
    float2 v=b-a;
    return length(p-a-v*saturate(dot(p-a,v)/dot(v,v)));
}
float bar(float2 p,float2 scale) {
    return min(abs(fract(p*scale+.5)-.5).x/scale.x,abs(fract(p*scale+.5)-.5).y/scale.y);
}

// Pencil on a sunlit writing table, with the wood, paint, graphite and ferrule
// catching different amounts of the window light.
float3 pencil(float3 c,float2 p) {
    float2 q=turn(p-float2(1.019,1.154),1.136);
    float d=abs(q.y)-.026;
    float base=max(d,max(abs(q.x)-.385,-q.x+abs(q.y)*4.6-.39));
    c*=1-.38*g(max(0.,base-.006)*57.)-.15*g(max(0.,base)*240.);
    if(base<.001){
        float3 col=mix(float3(.36,.132,.039),float3(.925,.45,.15),.45-.52*floor(q.y/.018));
        if(q.x<-.264+.005*cos(119*q.y))col=float3(.92,.712,.492)*(1-210*q.y*q.y);
        if(q.x<-.357)col=.072;
        if(q.x>.299)col=.46+.184*sin(q.y*143.)+.075*cos(q.x*630.);
        if(q.x>.336)col=float3(.68,.27,.17);
        col+=.22*g((q.y+.016)*660);
        c=mix(c,col,aa(base,.001));
    }
    return c;
}

float3 world(float2 p,constant Camera &s,texture2d<float> paper,float pixel){
    int id=int(s.clock.y);
    float t=s.clock.x;
    float2 q=p-middle;
    float2 room=p-float2(0,s.lens.w);
    float3 c;
    if(id==1){
        // Amber rim light against a charcoal studio. Sparks are added at the burn itself.
        c=float3(.021,.017,.028)+float3(.18,.042,.008)*g(length(q)*1.58);
        float2 r=turn(room,.29);
        float haze=n2(r*3.+float2(.042,-.066)*t);
        float pool=g((q.y-.18)*2.6)*g((q.x+.28)*2.1);
        c+=float3(.27,.061,.009)*pool*haze;
        c+=float3(.10,.123,.162)*g((r.x-.96-.11*sin(t)) *5)*(.65+.7*haze);
        c+=float3(.72,.187,.038)*g((q.x+.27*q.y+.4)*6)*(.34+.08*sin(.7*t));
        for(int i=0;i<3;i++){
            float k=float(i);
            float2 u=(room+float2(.027*t,s.clock.x*(k+.31)*.096))*(6+k*11);
            float seed=rnd(floor(u));
            float d=length(fract(u)-.5);
            c+=float3(1,.51,.13)*smoothstep(.81,.96,seed)*(.65-.35*cos(t*2+seed*37))
                * (.24*g(d*5.5)+.58*g(d*21));
        }
        float plane= p.y-(s.bottle.y+.433*s.bottle.z);
        c+=float3(.65,.21,.074)*g(plane*14)*g(q.x*1.88);
        c+=float3(.4,.17,.095)*g(plane*280)*g(q.x*1.26);
        c+=float3(.25,.08,.014)*g((q.x+.27)*15)*g(plane*5);
    } else if(id==3){
        // Engraved graph paper and a travelling scanline share the flight coordinate system.
        c=float3(.021,.066,.112)+float3(.065,.19,.235)*g(length(q*float2(1.74,1.2)));
        float2 uv=room+float2(.0,.05);
        float major=aa(bar(uv,5.)-.00072,pixel);
        float minor=aa(bar(uv,25.)-.00037,pixel);
        float2 ticks=abs(fract(uv*5.+.5)-.5)*.2;
        float plus=(1-smoothstep(.006,.009,max(ticks.x,ticks.y)))*major;
        c+=jade*(.047*minor+.053*major+.29*plus);
        c+=jade*.038*g((p.y-fract(t*.18)*2)*41);
        float cut=aa(abs(p.y-1.348)-.0009,pixel);
        c+=jade*cut*step(abs(q.x),.422);
        c+=jade*aa(abs(p.y-1.348)-.0042,pixel)*step(p.x,.078+.844*t/18.)*step(.078,p.x)*.66;
        float v=abs(q.x)-.431;
        if(abs(v)<.018 && abs(q.y)<.375) {
            float sub=abs(fract(q.y*40.+.5)-.5);
            float tick=step(v,-.009*step(.04,abs(fract(q.y*10.+.5)-.5)));
            c+=jade*(1.-smoothstep(.01,.08,sub))*tick*.67;
        }
    } else {
        float2 tex=float2(.5)+float2(q.x*.87,(q.y-s.lens.w*.24)*.45);
        float3 desk=paper.sample(sharp,tex,level(0.)).rgb;
        if(id==2) {
            float2 v=turn(room,.074);
            float board=floor(v.y*2.5);
            float gap=abs(fract(v.y*2.5+.5)-.5);
            float2 u=float2(v.x, v.y+.006*sin(v.x*12.)+.012*n2(v*3.));
            float grain=n2(u*float2(4,92))+n2(u*float2(12,508))*.47;
            float vein=.08*sin(u.y*314.+3.7*n2(u*float2(3,41)))+.068*grain;
            float3 oak=float3(.722,.417,.202)+float3(.96,.91,.63)*(vein+.08*rnd(board+5.));
            oak*=1.-.39*g(gap*198.)-.094*g(gap*49.);
            c=mix(oak,desk,.28);
            float2 patch=turn(p-float2(.51,.867),-.028);
            float edge=box(patch,float2(.43,.736))+.0026*(n2(p*296.)-.5);
            c*=1-.28*g(max(0.,edge)*35);
            float3 card=desk*float3(1.024,1.052,1.);
            card+=.025*aa(abs(fract((p.y+.015*p.x)*19.)-.5)-.012,.019);
            c=mix(c,card,aa(edge,.001));
            float2 tape=turn(p-float2(.49,.131),-.047);
            float strip=box(tape,float2(.147,.037))+.004*(n2(tape*149.)-.5);
            c=mix(c,float3(.925,.736,.479)+.08*n2(tape*217),.8*aa(strip,pixel));
            c*=1-.13*g((q.x+.51*q.y-.64+.05*sin(t*.97))*14.);
        } else {
            c=mix(desk,float3(.924,.838,.713),.36);
            c=pencil(c,room);
            // Ceramic coffee cup at the edge of the desk.
            float2 b=room-float2(-.104,.566);
            float d=length(b);
            c*=1.-.32*g(max(0.,length(b-float2(.065,.037))-.193)*13.);
            if(d<.215){
                float3 glaze=float3(1,.94,.81)*(.88+.12*sin(138*d)-.48*b.x);
                float3 coffee=float3(.178,.072,.022)+.36*g((d-.173)*270.)
                    +float3(.34,.205,.088)*g((b.x+.65*b.y+.086)*33.);
                c=mix(c,mix(coffee,glaze,smoothstep(.16,.175,d)),aa(d-.206,pixel));
            }
            float2 sun=turn(q,-.59+.011*t);
            sun.x+=.032*t-.14;
            float window=g((sun.x+.42)*14)+g((sun.x-.39)*16)+.65*g((sun.y+.62)*12);
            float leaves=n2(7*sun+float2(.02*sin(t*2),.00));
            float mask=smoothstep(.31,.79,leaves)*smoothstep(.1,.69,-q.x-q.y*.52);
            c*=1.-float3(.126,.142,.154)*window-.22*mask;
            c+=float3(.063,.032,-.005)*g((sun.x-.09)*4);
            c*=mix(float3(1),float3(1.04,.937,.844),smoothstep(6.,18.,t));
        }
    }
    return c;
}

// Edge fibres are locked to the sheet, not the screen. A signed arrival field
// lets the intact words, char, incandescent rim and holes all travel together.
float arrival(float2 p) {
    float2 v=p*8.7;
    float turbulence=(n2(v)-.5)*.09+(n2(v*5)-.5)*.042+(n2(v*16)-.5)*.019+(n2(v*53)-.5)*.009;
    return (0.5 - p.x + (p.y+.17)*.94 + .054*sin(12*p.y+6*p.x)) / 1.31 + turbulence;
}
float sketch(float2 p,float progress,float mode) {
    // One continuous ink drawing revealed from left to right on the note.
    if(abs(p.x)>.114 || abs(p.y)>.053 || p.x>progress*.244-.122)return 0.;
    float2 v=float2(abs(p.x),p.y);
    if(mode==1) {
        // Spine, fore-edge and the first lines of an open book.
        float d=seg(v,float2(0.,-.022),float2(0.,.041));
        d=min(d,seg(v,float2(.068,-.037),float2(.068,.026)));
        float leaf=v.y-.014*(1.-v.x/.068)*(1.-v.x/.068);
        if(v.x<.068) d=min(d,min(abs(leaf+.036),abs(leaf-.026)));
        if(v.x>.014 && v.x<.056) d=min(d,min(abs(leaf+.017),abs(leaf+.004)));
        return aa(d-.0022,.0014);
    }
    if(mode==2) {
        float d=abs(length(v)-.022);
        for(int i=0;i<10;i++){
            float angle=float(i)*pi*.2;
            float2 ray=float2(cos(angle),sin(angle));
            d=min(d,seg(v,.031*ray,.045*ray));
        }
        return aa(d-.0024,.0014);
    }
    float d=seg(v,float2(0,-.027),float2(.033,-.025));
    d=min(d,seg(v,float2(.033,-.025),float2(.056,-.046)));
    d=min(d,seg(v,float2(.056,-.046),float2(.063,.007)));
    d=min(d,seg(v,float2(.063,.007),float2(.051,.028)));
    d=min(d,seg(v,float2(.051,.028),float2(.027,.036)));
    d=min(d,seg(v,float2(.027,.036),float2(0,.038)));
    d=min(d,seg(v,float2(.046,.013),float2(.083,.021)));
    d=min(d,seg(v,float2(.047,.005),float2(.083,.001)));
    d=min(d,abs(length(v-float2(.011,.006))-.011)+max(.008-v.y,0.));
    d=min(d,seg(v,float2(.030,-.003),float2(.030,.001))-.0016);
    return aa(d-.0023,.0014);
}

float3 sheet(float3 c,float2 p,float4 pose,constant Camera &s,texture2d<float> text,
             float pixel,int layer) {
    float t=s.clock.x;
    bool front=layer==0;
    float2 local=turn(p-pose.xy,-pose.w)/pose.z;
    float ax=front?s.lens.x:0, ay=front?s.lens.y:0;
    float3 U=float3(cos(ay),0,-sin(ay)),V=float3(sin(ay)*sin(ax),cos(ax),cos(ay)*sin(ax));
    float3 N=cross(U,V);
    float3 ray=float3(local,-2.28);
    float3 hit=float3(0,0,2.28)+ray*(-2.28/dot(ray,N));
    float2 q=float2(dot(hit,U),dot(hit,V));
    if(abs(q.x)>.75 || abs(q.y)>.60)return c;
    float hold=front?s.fire.x:0, f=front?s.fire.z:0;
    float gap=pixel/pose.z;
    float2 v=q-float2(.42,-.09);
    float edge=box(q,float2(.496,.166))-.004;
    edge=max(edge,(q.x-q.y-.55)*.707);
    float contact=length(v);
    float2 under=q-float2(.019,.026+s.lens.z*.18);
    float shadow=box(under,float2(.496,.17));
    float eta=arrival(clamp(q,float2(-.5,-.17),float2(.5,.17)));
    float advance=f*1.14+.036*smoothstep(0.,.12,f)-.042;
    float field=eta-advance;
    float lit=front?smoothstep(-.022,.042,s.cue.y)*(1.-smoothstep(.92,1.,f)):0.;
    float alive=front?smoothstep(-.14,.12,field):1.;
    c*=1.-alive*(.15*g(max(0.,shadow)*17)+.29*g(max(0.,shadow)*52));
    if(front && lit>.001){
        float2 w=q+float2(0,.21*t);
        float plume=n2(w*float2(21,8))*.57+n2(w*float2(46,12))*.43;
        float flare=g((field+.027+q.y*.06)*6.)*g(max(0.,edge)*6.)*(.48+plume);
        c+=float3(.42,.092,.012)*lit*flare;
        if(q.y<.16){
            float puff=g((field+.16+.24*(plume-.5))*6.) * g((q.y+.132)*3.7);
            c=mix(c,float3(.67,.568,.50),puff*lit*.28*smoothstep(.3,.83,plume));
        }
    }
    if(edge<.012){
        float noise=rnd(floor(q*1085.));
        float3 tint=layer==1 ? float3(.825,.865,.796) : layer==2 ? float3(1,.802,.693): float3(1.,.89,.653);
        float curl=g((field-.025)*23.)*lit;
        float2 face=q+float2(curl*.014, -curl*.012+hold*.011*g(contact*6.));
        float2 uv=face/float2(1.,.34)+.5;
        uv.y=(uv.y+float(layer))/3;
        float4 glyph=text.sample(sharp,uv,level(max(0.,log2(1800.*gap)-.24)));
        float fibre=(noise-.5)*.103+(n2(face*171)-.5)*.073+(n2(face*float2(68.,332.))-.5)*.052;
        float3 base=tint*(1.01-.117*face.y+.043*sin(face.x*9+face.y*3)) + fibre;
        base*=1.-.155*g(max(0.,-edge)*280.);
        base+=.083*g((edge+.004)*365);
        base=base*(1-glyph.a)+glyph.rgb;
        if(front && s.clock.y==2) base*=1.-.77*sketch(face-float2(0,.080),smoothstep(3.21,4.19,t),s.details.x);
        float edgeNoise=(noise-.5)*.0016+(n2(q*184)-.5)*.0023;
        float paper=aa(edge+edgeNoise,gap);
        if(front){
            float preheat=hold*g((q.y+.16)*50.)*g((q.x-.40+.22*s.fire.y)*8.);
            base=mix(base,float3(.961,.446,.047),.54*preheat);
            base*=1.-.36*curl;
            float3 coal=float3(.075,.037,.022)*(1.+.8*noise);
            base=mix(coal,base,smoothstep(.015,.078,field+edgeNoise*3.)+(1.-lit)*(1.-smoothstep(.015,.078,field+edgeNoise*3.)));
            float spark=g((field-.009)*116.)*(.45+.55*n2(q*72+t*4.));
            base+=lit*(brass*1.64*spark+float3(1,.787,.246)*g((field-.009)*348.)+float3(.76,.18,.019)*g((field-.017)*26));
            base+=lit*.11*noise*curl;
            if(f>0)paper*=smoothstep(-gap,gap,field);
        }
        c=mix(c,base,paper);
    }
    if(!front) {
        float2 a=(v/0.12)+float2(.333,-.333);
        float flap=max(max(-a.x,a.y),a.x-a.y-1.);
        return mix(c,layer==1?float3(.296,.49,.53):float3(.829,.295,.154),aa(flap,gap/.12));
    }
    if(lit>.01){
        float leash=g(max(0.,edge)*37.);
        c+=brass*g(field*30)*lit*leash*.55;
        // Ash travels down and hot cinders rise, each born near the live flame front.
        float2 zone=q+float2(.06*n2(q*6+t*.81),.016*n2(q*14.-t));
        for(int i=0;i<3;i++) {
            float k=float(i),dir=i==0?1.:-1.;
            float2 wind=zone*float2(31.+k*11.,14.)+float2(sin(t*6.+k)*.85,-dir*t*(2.+k));
            float2 cell=floor(wind);
            float id=rnd(cell);
            float2 dotpos=fract(wind)-.2-.6*float2(id,rnd(cell+4.));
            float r=length(dotpos*float2(.98,1.4));
            float scatter=lit*g((field+.046)*4.3)*g(max(0.,edge)*6.)*smoothstep(.54,.91,id);
            if(i==0)c*=1.-.95*scatter*aa(r-.071,.03);
            else c+=float3(1.,.417,.083)*scatter*(1.53*g(17.*r)+.31*g(7*r));
        }
    }
    return c;
}

// Invert the projected 3-D basis of a tumbling triangle. Face shading changes
// with rotation, including the dark reverse of the torn and folded edge.
float3 scrap(float3 c,float2 point,float span,float3 angles,int colour,float px,float hot){
    if(span<=0. || max(abs(point.x),abs(point.y))>span*.95)return c;
    float2 q=turn(point,-angles.x)/span;
    float cp=cos(angles.y),cy=cos(angles.z);
    float sy=sin(angles.z),sp=sin(angles.y);
    float signY=cp<0?-1.:1.;
    float signX=cy<0?-1.:1.;
    float v=q.y/(signY*max(.078,abs(cp)));
    float u=(q.x-v*sy*sp)/(signX*max(.092,abs(cy)));
    float2 uv=float2(u,v)+.33333;
    float d=max(max(-uv.x,-uv.y),.7071*(uv.x+uv.y-1));
    if(d>(colour==0?.16:0.016))return c;
    float rim=uv.x+uv.y-1.;
    float grain=rnd(floor(uv*168.));
    float rough=(n2(uv*48)-.5)*.033+.014*grain;
    d+=rough*.32;
    float3 paper=colour==0?float3(1,.488,.109):colour==1?float3(.564,.242,.146):
                 colour==2?float3(.932,.614,.231):colour==3?float3(.312,.435,.523):
                 colour==4?float3(.785,.31,.12):float3(.991,.791,.459);
    float3 normal=float3(turn(float2(sy*cp,-sp),angles.x),cy*cp);
    float l=dot(normal,normalize(float3(-.5,-.54,.81)));
    float crease=uv.x*1.42+uv.y*.5-.54;
    paper=paper*(.73+.24*l+.13*abs(l)+.142*smoothstep(-.09,.08,crease))+.105*(grain-.5);
    paper+=.167*g(crease*65);
    paper*=1-.34*g((uv.y+.027)*11);
    paper*=.38+.62*smoothstep(.0,.07,-rim-rough);
    paper+=float3(1,.41,.054)*hot*(.48+g((rim+.03)*32.)*1.21);
    c*=1-.27*g(max(d,0.)*11.);
    return mix(c,paper,aa(d,px/span*1.05));
}

float3 bottle(float3 c,float2 p,constant Camera &s,texture2d<float> glass,float pixel) {
    float2 q=turn(p-s.bottle.xy,-s.bottle.w)/s.bottle.z+.5;
    float u=q.x-.5;
    bool dark=s.clock.y==1 || s.clock.y==3;
    float px=pixel/s.bottle.z;
    float nearBase=q.y-.92;
    float caustic=g((nearBase-.18*u)*28)*g((u-.25)*4.);
    float rimLight=g((nearBase-.092*u)*239.)*g(u*3.1);
    float oval=length(float2(u,nearBase*5.5));
    c*=1.-.36*g(oval*2.92)-.18*g(oval*4.);
    c+=float3(1.,.728,.322)*(rimLight*.62+caustic*.51);
    if(abs(u)>.502 || q.y<-.02 || q.y>1.02)return c;
    float t=s.clock.x;
    float lod=max(0.,log2(float(glass.get_width())*px)-.32);
    float4 layer=glass.sample(sharp,q,level(lod));
    float inside=aa(box(q-float2(.5,.505),float2(.386,.351))-.028,.033);
    float band=smoothstep(.15,.18,q.y)*(1.-smoothstep(.817,.857,q.y));
    float3 back=dark ? (s.clock.y==1 ? float3(.167,.081,.045):float3(.072,.155,.169)) : float3(.983,.821,.667);
    c=mix(c,back,inside*(dark?.55:.22));
    c+=float3(.87,.67,.43)*g((abs(u)-.368)*19.)*band*.16;
    c+=float3(.73,.45,.24)*g((q.y-.67)*5.)*g(u*3.6)*.195;
    float frontLine=.104-.046*powr(saturate(abs(u)*3.49),2.);
    float lip=aa(abs(q.y-frontLine)-.027,.016);
    // A surface is split at its elliptical rim: the entering corner covers the far lip;
    // the near lip and the thickness of the base are always in front of it.
    float front=max(lip,.16+.81*smoothstep(.75,.91,q.y));
    float3 tint=dark ? float3(.84,.785,.755):float3(1);
    if(s.clock.y==3)tint=float3(.55,.91,1.);
    float3 reflect=layer.rgb*tint;
    c=c*(1-layer.a*(1-front))+reflect*(1-front);
    if(q.y>.00 && q.y<.955 && abs(u)<.45) {
        float2 refract=q;
        refract.x-=u*.063*smoothstep(.265,.429,abs(u))*band;
        float nearest=-1.;
        float3 composed=c;
        for(int i=0;i<int(s.details.y);i++){
            Piece b=s.bits[i];
            float2 delta=refract-b.centre.xy;
            float span=b.centre.w;
            if(span<=0 || abs(delta.x)>.94*span || abs(delta.y)>.94*span)continue;
            float3 chip=scrap(c,delta,span,b.spin.xyz,int(b.spin.w),px,i==0 ? .36:0.);
            if(any(chip!=c) && b.centre.z>nearest) {
                nearest=b.centre.z;
                composed=mix(chip,c,.22*saturate(.39-nearest*2.05));
            }
        }
        c=composed;
    }
    float3 lit=reflect;
    lit+=float3(.36,.239,.052)*g((u+.356-.28*sin(1.8*t))*27)*layer.a;
    c=c*(1-layer.a*front)+lit*front;
    float line=g((u+.286+q.y*.05-.074*cos(.94*t))*45)*.131+g((u+.321)*118)*.154;
    c+=float3(1,.95,.84)*band*line;
    c+=float3(1,.89,.65)*g((q.y-.107)*174)*g((u+.19+.084*cos(t))*15)*.66;
    if(s.clock.y==3 && s.cue.x>.08) {
        float d=length(q-s.bits[0].centre.xy);
        c+=jade*.83*aa(abs(d-.102)-.00125,px);
        c+=jade*.4*g((d-.101)*138.);
    }
    return c;
}

kernel void burningPaper(texture2d<float,access::write> dst [[texture(0)]],
                   texture2d<float> paper [[texture(1)]], texture2d<float> glass [[texture(2)]],
                   texture2d<float> text [[texture(3)]], texture2d<float> captions [[texture(4)]],
                   constant Camera &s [[buffer(0)]],uint2 gid [[thread_position_in_grid]]) {
    float2 res=float2(dst.get_width(),dst.get_height());
    float2 uv=(float2(gid)+.5)/res;
    float px=1./res.x;
    float2 p=(float2(gid)+.5)*px;
    float t=s.clock.x, cut=s.clock.y;
    float3 c=world(p,s,paper,px);
    if(cut==4 && t<8.65){
        float drift=smoothstep(-1.8,5.88,t);
        c=sheet(c,p,float4(.327-.73*drift,.61-.116*drift,.563,-.069),s,text,px,1);
        c=sheet(c,p,float4(.48-.77*drift,1.326-.207*drift,.58,.082),s,text,px,2);
    }
    if(s.fire.w<.09) c=sheet(c,p,s.sheet,s,text,px,0);
    c=bottle(c,p,s,glass,px);
    if(s.cue.x<0){
        float2 q=p-s.hero.xy;
        float fold=1.-smoothstep(0.,.107,s.flight.z);
        float h=s.fire.x;
        float hot= (1.-smoothstep(.02,.62,s.flight.z)) * (.61*h+.81*smoothstep(-.1,.19,s.cue.y));
        float size=s.hero.z*(1.-.086*h);
        float r=length(q);
        float3 spin=float3(s.hero.w,s.flight.x+.23*fold*(1-h),s.flight.y+.32*fold*(1-h));
        c+=float3(1,.325,.04)*hot*g(r/size*.94)*.72;
        if(cut==3 && s.fire.w>0.) {
            // Traces the actual centreline of the corner in this orthographic shot.
            float d=9.;
            for(int j=0;j<26;j++) {
                float a=s.flight.z*float(j)/26.;
                float k=smoothstep(0.,1.,a);
                float2 pos=mix(float2(.756,.532),float2(.362,.8124),k)-sin(a*pi)*float2(.191,.087);
                d=min(d,length(p-pos));
            }
            c+=jade*aa(d-.00265,px)*.72;
        }
        if(cut==1 || cut==4) {
            for(int j=0;j<14;j++){
                float k=float(j);
                float2 pos=q+float2(.035*sin(k*14.+6.*t),.035+.022*k)*sin(pi*s.flight.z);
                float a=g(length(pos)*197.)+.117*g(length(pos)*57.);
                c+=brass*a*sin(pi*s.flight.z);
            }
        }
        c=scrap(c,q,size,spin,0,px,hot);
        // The fill is driven by the detected gesture duration.
        if(s.fire.y>0. && s.cue.y<.29) {
            float press=smoothstep(.0,.09,s.fire.y)*(1.-smoothstep(.0,.29,s.cue.y));
            float radius=.065+.028*(1.-h)+.068*smoothstep(.0,.27,s.cue.y);
            float arc=fract(atan2(q.x,-q.y)/(2*pi)+1.);
            float a=aa(abs(r-radius)-.0031,px);
            c=mix(c,float3(1.,.973,.828),press*a*(arc<s.fire.y?1.:.39));
            c+=float3(1,.88,.68)*press*(aa(r-.037,.003)*.32+g((r-radius)*116)*.53);
        }
    }
    if(cut==2){
        float2 v=p-float2(.458,.262);
        if(s.clock.z==3) {
            float2 w=(v+float2(.018,0))/float2(.133,.09);
            float l=length(w)+.01*sin(41*w.x);
            float a=fract(atan2(w.y,w.x)/(2*pi)+.5);
            float mask=aa(abs(l-1.)-.024,.009)*smoothstep(0.,.036,smoothstep(.38,1.1,s.cue.z)-a);
            c=mix(c,float3(.76,.211,.042),mask*.94);
        }
        if(s.cue.w>=0 && s.cue.w<1.1){
            float2 u=(p-s.bottle.xy)/s.bottle.z;
            u.x=abs(u.x);
            float b=seg(u,float2(.426,-.261),float2(.497,-.32));
            b=min(b,seg(u,float2(.452,-.199),float2(.526,-.211)));
            b=min(b,seg(u,float2(.426,-.288),float2(.452,-.365)));
            c=mix(c,float3(.412,.101,.023),aa(b-.005,.002)*sin(s.cue.w*pi/1.1));
        }
    }
    float vignette=dot(p-middle,p-middle);
    c*=1.-vignette*(cut==1?.31:.095);
    c+=(rnd(floor(p*1224.))-.5)*.027;
    float2 co=uv;
    float entry=1.-s.clock.w;
    if(cut==1) co.x+=entry*.16*(uv.y<.5?1.:-1.);
    if(cut==2) co.y+=entry*.024;
    if(cut==4) co.y+=entry*.012;
    float4 type=captions.sample(inked,co);
    float factor=s.clock.w;
    if(uv.y>.70) {
        if(cut==1)factor*=1.-smoothstep(4.86,5.47,t)*(1.-smoothstep(7.8,8.07,t));
        if(cut==2)factor*=1.-smoothstep(4.46,4.89,t)*(1.-smoothstep(5.99,6.32,t));
        if(cut==3)factor*=smoothstep(.99,1.53,t)*(1.-smoothstep(5.41,5.82,t)*(1.-smoothstep(6.66,7.08,t)));
        if(cut==4)factor*=1.-smoothstep(7.47,7.96,t)*(1.-smoothstep(10.1,10.64,t));
    }
    if(cut==3)factor*=1.-smoothstep(1.-entry,1.05-entry,uv.x);
    c=c*(1-type.a*factor)+type.rgb*factor;
    dst.write(float4(c,1.),gid);
}
