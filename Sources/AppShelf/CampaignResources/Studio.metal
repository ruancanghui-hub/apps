#include <metal_stdlib>
using namespace metal;

struct Shot {
    float4 stage;    // normalized centre and extents, top-left origin
    float4 tint;     // sRGB accent, high-key flag
    float4 scene;    // shot index, composition, platform, styling
    float4 media;    // plate count, full bleed, app icon, clock
    float4 focus;    // matched detail, continuous camera, captionless
    float4 cues;     // paper, shake, exact text match, reserved
    float4 time;     // type, camera, cut, clean still
};

constexpr sampler linearEdge(filter::linear, address::clamp_to_edge);
constexpr sampler trilinear(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler transparentEdge(filter::linear, address::clamp_to_zero);
constant float tau = 6.28318531f;

float hash(float2 p) {
    float3 v = fract(p.xyx * float3(.1031, .1030, .0973));
    v += dot(v, v.yzx + 33.33);
    return fract((v.x + v.y) * v.z);
}

float gaussian(float x) { return exp2(-x*x); }
float2 rotate(float2 v, float a) {
    float c = cos(a), s = sin(a);
    return float2(v.x*c - v.y*s, v.x*s + v.y*c);
}

float rounded(float2 p, float2 extent, float r) {
    float2 d = abs(p) - extent + r;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
}

float3 ink(constant Shot &s) {
    float3 hue = s.tint.rgb;
    float darkest = min(hue.x, min(hue.y, hue.z));
    hue = (hue-darkest)/max(0.15, max(hue.x,max(hue.y,hue.z))-darkest);
    return mix(.12 + hue * .8, float3(1, .47, .12), float(s.scene.w == 1));
}

// Multi-plane lens bokeh, seeded in world space. The shallow foreground is soft, sparse and large.
float motes(float2 point, float t, float layer) {
    float2 q = point * (4.0 + layer*9.0) + float2(.22, .5)*t + layer*32.0;
    float2 cell = floor(q);
    float n = hash(cell);
    float2 centre = .2 + .6 * float2(n, hash(cell + 14));
    float d = length(fract(q) - centre + .065*float2(cos(t*3+n*10), sin(t*2+n*18)));
    float twinkle = .5 + .5*cos(n*50+t*5);
    float b = d / mix(.15, .021, layer);
    return smoothstep(.43, .93, n) * (.33+.67*twinkle) *
        (mix(.09, .67, layer) * (1-smoothstep(.4, 1.1, b)) + .17*gaussian(b*.58));
}

// Folded stock tumbles on separate near/far planes. A soft lens footprint increases
// with distance from the focal plane; the two sides catch different light as they turn.
float3 paperCorners(float3 bg, float2 point, float t, float3 hue, float pixel) {
    for (int i=0; i<10; ++i) {
        float id = float(i);
        float k = hash(float2(id, 2));
        float z = hash(float2(id, 62));
        float side = i%2 ? -1 : 1;
        float2 centre = float2(side*(.303+.185*z+.042*sin(t*2+id)), .67-fract(k+t*(.127+.13*z))*1.24);
        float2 p = (point-centre);
        float size = .026+.054*z;
        if (abs(p.x) > size*2 || abs(p.y) > size*2) continue;
        float blur = mix(pixel, .014, powr(z,4.));
        float a = t*3.8+id;
        float cosine = cos(a);
        float2 q = rotate(p, id+t*(.61+z)) / size;
        q.x /= .17+.83*abs(cosine);
        float d = max(max(-q.y-.47, q.x-.72), q.y-q.x-.18);
        float fold = smoothstep(-.028,.028,q.x+q.y-.43);
        float3 stock = mix(float3(1,.84,.61), hue, .32+.26*k);
        if (i%3==0) stock = float3(.62,.72,.78);
        stock *= .76+.22*cosine+.29*fold;
        stock += .24*gaussian((q.x+q.y-.43)*40.);
        stock += .11*gaussian(d*45.);
        float op = 1.-smoothstep(-blur/size,blur/size,d);
        bg = mix(bg, stock, op*(.86-.51*z)*smoothstep(-.57,-.38,centre.y)*(1-smoothstep(.38,.60,centre.y)));
    }
    return bg;
}

// A continuous curved cyclorama lit from a moving rectangular window or a low strip light.
float3 stageLight(float2 uv, float2 p, float2 extent, constant Shot &s) {
    float t = s.time.y + s.scene.x*.61;
    float3 hue = ink(s);
    float d = length(p*float2(.99, 1.17));
    float side = s.scene.z == 2 || s.scene.z == 4 ? -1 : 1;
    float3 c;
    if (s.tint.w > .5) {
        float2 q = rotate(float2(p.x*side,p.y), -.51+.04*sin(t*3)) + float2(.055*t, .0);
        float3 paper = mix(float3(.97, .958, .94), .77+.25*hue, s.scene.w==2 ? .14 : .54);
        float shade = .86+.14*gaussian(d*1.4);
        float window = smoothstep(-.68,-.29,q.x)*smoothstep(-.6,-.08,-q.x);
        float slats = gaussian((q.x+.29)*12) + gaussian((q.x-.23)*17)
                    + gaussian((q.y+.29)*13)*window;
        c = paper*shade + window*.135 - slats*float3(.097,.108,.119);
        float floorLine = p.y-extent.y*.545;
        c += .065 * gaussian(floorLine*6.0) - .069*smoothstep(-.03,.14,floorLine);
        c += .053*gaussian(9.0*(q.x+.18*sin(2*q.y+t)));
    } else {
        bool warm = s.scene.w==1;
        bool cool = s.scene.w==3;
        float3 night = warm ? float3(.155,.014,.023) : cool ? float3(.008,.021,.047) : float3(.083,.019,.086)+.027*hue;
        float3 radiance = warm ? float3(.93,.16,.028)
            : cool ? mix(float3(.035,.39,.51), hue, .165) : mix(hue,float3(.97,.14,.26),.58);
        float pool = gaussian(length(p*float2(.98,1.27))*1.62);
        float beam = gaussian((side*p.x-.38*p.y+.28+.08*sin(3*t))*3.8);
        c = night + radiance * (pool*(s.scene.w==3 ? .42 : .635) + .16*beam);
        c += float3(1,.82,.63)*gaussian(length(p-float2(-.18,-.12))*2.95)*.17;
        c += hue*gaussian(length((p-float2(.35,.21))*float2(4,2.4)))*(cool ? .24 : .17);
        float floorLine = p.y - extent.y*.535;
        float3 shimmer = mix(hue, float3(1,.87,.52), warm ? .8 : .23);
        if (cool) shimmer = mix(float3(.32,.81,.91), shimmer, smoothstep(-.18,.27,p.x));
        c += shimmer * gaussian(floorLine*21.0)*.105;
        c *= 1.0 - .53*smoothstep(-.01, .18, floorLine);
        c += shimmer * .33 * gaussian((p.x+.15)*3.9) * smoothstep(-.05,.08,floorLine);
        // Four layers of rippled, translucent fabric. Filaments skim the light at grazing angles.
        for (int i=0; i<4; i++) {
            float k = float(i);
            float x = side*p.x + .16 * sin(t+k*.65);
            float y = p.y - .18 - .052*k - .215*sin(x*3.15+t*.91+.23*k) - .10*cos(x*6.1-k*.7);
            if (cool) y += .12 + .25*side*p.x + .043*sin(4*p.x+t);
            float fibre = .5 + .5*sin(570*y + .85*sin(120*x));
            float light = .81*gaussian(y*190)+.3*gaussian(y*43)+.18*gaussian(y*10);
            float film = smoothstep(-.001,.001,y)*gaussian(y*17)*(.18+.22*fibre);
            c += shimmer * (.36*light + .22*film) * (.34+.66*gaussian(x*2.1-k*.4));
        }
        c += (.59+hue*.41) * (motes(p,t,.08) + motes(p,t,.97) + motes(p,t,.73)) * (warm ? .86 : .39);
    }
    if (s.cues.x>.5 && s.scene.w!=2) c = paperCorners(c,p,t,hue,1./1080.);
    float2 v = (uv-.5)*1.25;
    return c * (1-.25*dot(v,v));
}

// Trace the camera ray through an oriented slab. The glass, rounded metal lip and rear
// extrusion have independent depths. Reflections move with both the camera and softboxes.
float3 plate(float3 bg, float2 world, float2 extent, float pixel, texture2d<float> image,
             constant Shot &s, float lane) {
    bool hero = lane == 0;
    bool icon = s.media.z > .5;
    bool shared = s.focus.z > .5;
    float t = s.time.y;
    float kind = shared ? 1 : s.scene.y;
    float phase = shared ? 0 : s.scene.x*1.72;
    float sign = (s.scene.z == 2 || s.scene.z == 4 || s.scene.z == 7) ? -1.0 : 1.0;
    float entry = 1-smoothstep(0.0, s.scene.z == 1 ? .18 : .26, t);
    float turn = sin(t*4.15+phase+.26);
    float3 hue = ink(s);
    float2 box = extent;
    float2 shift = float2(0);
    float aspect = float(image.get_width()) / float(image.get_height());
    float count = s.media.x;
    if (count > 1) {
        float bloom = smoothstep(.04, .33, t);
        box *= hero ? float2(.65,.91) : float2(.45,.74);
        shift.x = extent.x * (count==2 ? (hero ? .128 : -.145) : lane*.275) * bloom;
    }
    float2 size = float2(aspect,1)*min(box.x/aspect,box.y);
    if (icon) { size = min(box.x,box.y) * (kind==3 ? .64 : .53); }
    float push = smoothstep(.1,.83,t);
    float lens = kind==1 ? .973-.027*turn : kind==3 ? 1.01-.08*push : .92+.092*push;
    size *= shared ? 1.+.014*push : (hero ? lens : 1.) * (1.-.083*entry);
    if (hero && !shared && kind == 0) size *= 1.+.14*(1.-smoothstep(.03,.31,t));
    float unit = min(size.x,size.y);
    float edge = unit*(icon ? .036 : aspect<.64 ? .029 : .013);
    float radius = unit*(icon ? .223 : aspect<.64 ? .072 : .023);
    float thickness = unit*(icon ? .14 : aspect<.64 ? .095 : .034);
    shift += float2(.013*turn*sign,.011*sin(t*4.0+phase)+.047*entry);
    float yaw = hero ? sign*((kind==3 ? .065 : .204)*turn + entry*.46) : -lane*.28;
    float pitch = hero ? (.09*cos(t*3.8+phase)-.15*entry) : -.06;
    float roll = hero ? (kind==1 || shared ? 0 : sign*(.043*turn-.095*entry)) : lane*(.12+.031*turn);
    // Platform-specific blocking. The frame of the device determines the path,
    // so the product's actual controls stay registered to the screen at all times.
    if (!shared && hero) {
        if (s.scene.z==1) { // Douyin: short punch with a counter-rotation and an abrupt catch.
            float catchUp=smoothstep(.0,.19,t);
            yaw=sign*(.51*(1.-catchUp)-.078*sin(5.*t));
            roll=sign*(-.146*(1.-catchUp)+.025*sin(7.*t));
            shift.x+=sign*.093*(1.-catchUp);
            size*=1.+.073*gaussian((t-.265)*14.);
        } else if (s.scene.z==2) { // Kuaishou: overhead handheld pass, turn onto the desk.
            pitch=-.31*(1.-push);
            yaw=.052*sin(4.2*t);
            roll=-.058+.019*sin(8.7*t+phase);
            shift.y+=.048*(1.-push);
            shift.x+=.009*sin(13.*t);
        } else if (s.scene.z==3) { // YouTube: lock the optical axis for step-by-step inspection.
            pitch=0.; yaw=0.; roll=0.;
            shift=float2(0.,.029*(1.-smoothstep(0.,.146,t)));
            size=float2(aspect,1.)*min(box.x/aspect,box.y)*(count>1. ? .96:1.);
            if (icon) size=min(box.x,box.y)*(kind==3 ? .64 : .53);
        } else if (s.scene.z==4) { // Facebook: gentle continuous lateral dolly.
            float glide=sin((s.scene.x+t)*1.38);
            yaw=.12*glide; pitch=-.07; roll=glide*.035;
            shift=float2(.042*glide,.007*cos(t*3.));
            size*=.94+.056*push;
        }
    }
    if (shared) { yaw *= .16; pitch *= .25; shift.x = 0.; }
    if (s.cues.y>.5 && s.time.w==0 && hero) {
        float impulse = smoothstep(.17,.25,t)*(1.-smoothstep(.34,.56,t))*sin(t*57.);
        roll += .072*impulse;
        shift.x += .032*impulse;
    }
    float3 right = float3(cos(yaw),0,-sin(yaw));
    float3 down = float3(sin(yaw)*sin(pitch),cos(pitch),cos(yaw)*sin(pitch));
    float3 normal = cross(right,down);
    float2 local = rotate(world-shift, -roll);
    float3 ray = float3(local,-2.75);
    float travel = -2.75/dot(ray,normal);
    float3 hit = float3(0,0,2.75)+ray*travel;
    float2 p = float2(dot(hit,right),dot(hit,down));
    float2 depth = float2(dot(ray,right),dot(ray,down)) * (-thickness/dot(ray,normal));
    float face = rounded(p,size*.5,radius);
    float back = rounded(p+depth,size*.5,radius);
    float outer = min(face,back) - edge;
    float2 base = local - float2(.053,.069);
    float shadow = max(0.0, rounded(base,size*.5,radius));
    bg *= 1.-.23*gaussian(shadow*10.6)-.09*gaussian(max(0.,outer)*31.);
    float ground = gaussian((world.y-extent.y*.545)*39.)*gaussian((world.x-shift.x)/(unit*.56));
    bg *= 1.-.43*ground;
    // Magnify only text the on-device recognizer matched to the current line of copy.
    float2 target = s.focus.xy;
    float2 delta = p - (target-.5)*size;
    float r = length(delta);
    float beat = s.time.x;
    bool pullout = hero && target.x>=0 && s.cues.z==0;
    bool macro = hero && target.x >= 0 && (s.time.w == 0 || pullout);
    float lift = macro ? smoothstep(.29,.43,beat)*(1-smoothstep(.67,.81,beat)) : 0;
    float glass = unit*.385*lift;
    if (outer > pixel && r > glass + .06 && !pullout) return bg;

    float2 uv = p/size+.5;
    float line = p.x + p.y*.27;
    float softbox = gaussian((line/unit-.62+t*.92)*6.);
    float light = .5+.5*sin(18.*p.y/unit+.4*phase+3*t);
    float gleam = gaussian((p.y/unit+.35-.75*t)*22.);
    float3 titanium = mix(float3(.76,.8,.86), hue, .18);
    float3 metal = titanium*(.17+.64*light+.26*softbox+.43*gleam);
    float bevel = face/edge;
    metal = mix(metal, .048+.044*hue, 1-smoothstep(.55,.71,bevel));
    metal += (.38+.56*light)*gaussian((bevel-.83)*9.);
    metal += titanium*.72*gaussian((bevel-.105)*19.);
    metal *= .44+.56*smoothstep(-.5*pixel,1.5*pixel,-outer);
    float lod = log2(float(image.get_height()) * pixel / size.y) - .28;
    float4 sample = image.sample(trilinear,uv,level(max(lod,0.)));
    float3 display = sample.rgb + (1.-sample.a)*(.17+.56*hue);
    display += (.031*softbox+.012*light)*smoothstep(.14,.52,abs(uv.x-.5));
    float3 color = mix(metal, display, 1-smoothstep(-pixel*.69,pixel*.69,face));
    color = mix(bg, color, 1-smoothstep(-pixel*.67,pixel*.67,outer));
    if (pullout) {
        // An expanded crop uses only the changed pixels of two real screenshots.
        float lead = smoothstep(.21,.42,beat)*(1.-smoothstep(.71,.89,beat));
        float2 halfBox = float2(min(.385,unit*.91),min(.16,unit*.348));
        float2 offset = float2(0, clamp((target.y-.5)*size.y, -.2*size.y, .2*size.y));
        float2 q = (p-offset)/(.54+.46*lead);
        float radius = min(halfBox.x,halfBox.y)*.19;
        float d = rounded(q,halfBox,radius);
        float2 sampleRadius = halfBox / size * .456;
        float2 middle = clamp(target,sampleRadius,1.-sampleRadius);
        if (sampleRadius.x > .36 && abs(target.x-.5)<.12) middle.x = .5;
        float2 detailUV = middle + q/size*.456;
        color *= 1.-.39*lead*gaussian(max(0.,rounded(q-float2(.01,.025),halfBox,radius))*18.);
        if (lead > 0 && d<pixel) {
            float3 paper = image.sample(trilinear,detailUV,level(max(lod-1.,0.))).rgb;
            float3 trim = mix(float3(1,.97,.86),.24+.5*hue,smoothstep(-.005,0.,d));
            float3 inset = mix(paper,trim,smoothstep(-.005,-.003,d));
            color = mix(color,inset,lead*(1.-smoothstep(-pixel,pixel,d)));
        }
    }
    else if (macro && beat > .19 && beat < .81) {
        float ripple = saturate((beat-.19)/.18);
        float pulse = gaussian((r/unit-.025-ripple*.33)*76.)*(1-ripple);
        color = mix(color, float3(1),pulse);
        color = mix(color, .3+.7*hue, (1.-smoothstep(.026,.035,r/unit))*(1.-ripple));
        if (lift>.001) {
            float dist = r - glass;
            color *= 1-.34*gaussian((length(delta-float2(.012,.028))-glass)*31)*lift;
            float2 centre = clamp(target, .20*unit/size, 1.-.20*unit/size);
            float2 coord = centre + (delta/size)*(.45+.062*powr(saturate(r/glass),8.));
            float3 detail = image.sample(trilinear,coord,level(max(lod-1.,0.))).rgb;
            detail += .07*gaussian((delta.y+glass*.72)*59.);
            detail = mix(detail, .77+.23*hue, smoothstep(-.008,-.004,dist));
            color = mix(color, detail, lift*(1.-smoothstep(-pixel,pixel,dist)));
        }
    }
    return color;
}

kernel void studio(texture2d<float, access::write> dst [[texture(0)]],
                   texture2d<float> titles [[texture(1)]], texture2d<float> mainImage [[texture(2)]],
                   texture2d<float> left [[texture(3)]], texture2d<float> right [[texture(4)]],
                   texture2d<float> last [[texture(5)]], constant Shot &s [[buffer(0)]],
                   uint2 gid [[thread_position_in_grid]]) {
    float2 res = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid)+.5)/res;
    float pixel = 1/min(res.x,res.y);
    float2 ratio = res*pixel;
    float2 extent = s.stage.zw*ratio;
    float2 p = (uv-s.stage.xy)*ratio;
    float t = s.time.x;
    bool portrait = res.y>res.x;
    bool highKey = s.tint.w>.5;
    float3 c = stageLight(uv,p,extent,s);
    float3 tint = ink(s);
    if (s.media.y > .5) {
        // Text-free original art fills the stage. Preserve its proportions and feather the copy edge.
        float2 dim = float2(mainImage.get_width(),mainImage.get_height());
        float2 area = portrait ? float2(1,.76) : float2(.74,1);
        float2 scale = dim*max(res.x*area.x/dim.x,res.y*area.y/dim.y)/res;
        float2 coord = (uv - (1.-area*.5)) / (scale*(1.+.075*t))+.5;
        float4 art = mainImage.sample(trilinear,coord,level(max(log2(dim.y/(res.y*scale.y))-.2,0.)));
        float fade = portrait ? smoothstep(.255,.515,uv.y) : smoothstep(.32,.66,uv.x);
        c = mix(c, art.rgb+(1.-art.a)*c,fade);
    } else if (s.media.x > .5) {
        if (s.media.x > 2.5) c = plate(c,p,extent,pixel,right,s,1);
        if (s.media.x > 1.5) c = plate(c,p,extent,pixel,left,s,-1);
        c = plate(c,p,extent,pixel,mainImage,s,0);
    } else if (s.media.w > .5) {
        float2 q = p/min(extent.x,extent.y);
        float a = fract(atan2(q.x,-q.y)/tau+1);
        float r = length(q);
        float active = smoothstep(a-.003,a+.003,.09+.82*smoothstep(.03,.96,t));
        float tick = 1.-smoothstep(.028,.071,abs(fract(a*60.+.5)-.5));
        tick *= smoothstep(.328,.338,r)*(1.-smoothstep(.368,.372,r));
        float dial = gaussian((r-.405)*163)*(.23+.74*active)+tick*.62;
        c = mix(c, highKey ? .14*tint : .83+.17*tint, dial);
    }
    // Fine, stationary grain avoids compression noise in flat gradients.
    c += (hash(floor(uv*res))-.5)*(highKey ? .020 : .013);
    float y = portrait ? (s.stage.y<.5 ? .79 : res.y/res.x>1.6 ? .304 : .315) : .67;
    float delay = .052*smoothstep(y-.05,y+.05,uv.y);
    float appear = smoothstep(delay,delay+.152,t);
    float2 pos = uv+float2(0,pixel*round(.039*(1.-appear)/pixel));
    if (s.scene.z==1) pos=uv+float2(.126*(1.-appear),0);
    if (s.scene.z==2) pos=uv+float2(-.03,.02)*(1.-appear);
    if (s.scene.z==3) {
        pos=uv;
        appear=smoothstep(.015,.149,t+.04-.065*uv.x);
        if (portrait && s.time.w==0) {
            float rule=1.-smoothstep(.0005,.0017,abs(uv.y-.362));
            c=mix(c,highKey ? .24*tint : .661+.3*tint,.62*rule*step(.087,uv.x)*step(uv.x,.087+.82*t));
        }
    }
    if (s.scene.z==4) { pos=uv; appear=smoothstep(0.,.19,t); }
    float4 type = titles.sample(transparentEdge,pos);
    if (s.scene.x==0) appear = .62+.38*appear;
    c = c*(1-type.a*appear)+type.rgb*appear;
    // A moving plane of light traverses a cut. A continuous single screenshot has a type-only dissolve.
    if (s.time.z < 1) {
        float cut = smoothstep(.0,1.,s.time.z);
        if (s.focus.z>.5 || s.scene.z==4) {
            c = mix(last.sample(linearEdge,uv).rgb,c,cut);
        } else if (s.scene.z==3) {
            float wipe=step(uv.x,cut);
            c=mix(last.sample(linearEdge,uv).rgb,c,wipe);
            c+=.19*gaussian((uv.x-cut)*180.);
        } else if (s.scene.z==2) {
            float2 lifted=uv+float2(0.,.11*cut);
            float seam=1.-uv.y-.031*uv.x;
            c=mix(last.sample(linearEdge,lifted).rgb,c,smoothstep(-.025,.025,cut*1.09-.05-seam));
        } else if (s.scene.z==1) {
            float2 pull=(uv-.5)*(1.-.31*cut)+.5;
            c=mix(last.sample(linearEdge,pull).rgb,c,smoothstep(.19,.68,cut));
            c+=.11*gaussian(10.*(cut-.41));
        } else {
            float axis = s.scene.y==1 ? uv.x*.83+.17*uv.y : .78*(1.-uv.y)+.22*uv.x;
            float sweep = (cut*1.48-.24)-axis;
            float2 dir = s.scene.y==1 ? float2(1,0) : float2(0,-1);
            float2 st = uv+dir*.059*cut;
            float3 old = last.sample(linearEdge,st).rgb*.4;
            for (int i=1; i<=3; ++i) {
                float2 dx = dir*.004*float(i)*sin(cut*3.14159);
                old += .1*(last.sample(linearEdge,st+dx).rgb+last.sample(linearEdge,st-dx).rgb);
            }
            c = mix(old,c,smoothstep(-.22,.22,sweep));
            c += (.5+.5*tint)*.145*gaussian(sweep*10.);
        }
    }
    dst.write(float4(c,1),gid);
}
