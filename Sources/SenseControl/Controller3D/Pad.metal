#include <metal_stdlib>
using namespace metal;

// Part numbers match the baked node order in Scripts/prepare-controller.py.
// All distances are in model space. The display never writes to a controller.
struct Vertex { short4 position; short4 normal; };
struct Frame {
    float4 view;       // pitch, yaw, horizontal and vertical scale
    float4 paint;      // RGB, finish
    float4 state;      // Edge, connected, metallic accent, reserved
    float4 sticks;     // LX LY RX RY
    float4 shoulders;  // L2 R2 L1 R1
    float4 face;       // triangle, square, cross, circle
    float4 arrows;     // up, right, down, left
    float4 center;     // touch, create, options, reserved
    float4 clicks;     // L3 R3
    float4 lightBar;   // sRGB, custom color present (including black)
};
struct Surface {
    float4 position [[position]];
    float3 n;
    float3 local;
    float3 localNormal;
    float press;
    int part [[flat]];
};
inline float2 rot(float2 xy,float a) {
    float c=cos(a),s=sin(a);
    return float2(c*xy.x-s*xy.y,s*xy.x+c*xy.y);
}
vertex Surface controllerVertex(const device Vertex *mesh [[buffer(0)]],
                                constant Frame &f [[buffer(1)]],uint i [[vertex_id]]) {
    Vertex a=mesh[i];
    float3 p=float3(a.position.xyz)*.0001, n=float3(a.normal.xyz)/32767.;
    int id=a.position.w;
    Surface out;
    out.local=p;
    out.localNormal=n;
    out.part=id;
    float down=0;
    if (id==58 || id==59) {
        down=f.shoulders[id-58];
        float2 pivot=float2(1.492,.015);
        p.yz=pivot+rot(p.yz-pivot,-.267*down);
        n.yz=rot(n.yz,-.267*down);
    } else if(id==60 || id==61) {
        down=f.shoulders[id-58]; p.y-=.069*down;
    } else if(id==26 || id==27) {
        down=f.clicks[id-26];
        float2 s=id==26?f.sticks.xy:f.sticks.zw;
        float3 pivot=float3(id==26?-.836:.836,-.003,.40);
        p-=pivot;
        p.xz=rot(p.xz,-s.x*.26); p.yz=rot(p.yz,-s.y*.26);
        n.xz=rot(n.xz,-s.x*.26); n.yz=rot(n.yz,-s.y*.26);
        p+=pivot;
        p.z-=down*.052;
    } else {
        if(id==9||id==10) down=f.center.x;
        if(id==47||id==48) down=id==47?f.center.z:f.center.y;
        if(id>=49 && id<=52) down=f.face[id-49];
        if(id>=65 && id<=68) down=f.face[id-65];
        if(id>=69 && id<=81) down=f.arrows[min(3,(id-69)/3)];
        if(id>=53 && id<=57) down=f.arrows[id==53?2:id==54?0:id==55?1:3];
        p.z-=(id==9||id==10||id==47||id==48?.017:.037)*down;
    }
    p.yz=rot(p.yz,f.view.x); n.yz=rot(n.yz,f.view.x);
    p.xz=rot(p.xz,f.view.y); n.xz=rot(n.xz,f.view.y);
    out.n=n;
    out.press=down;
    out.position=float4(p.xy*f.view.zw,.5-p.z*.15,1);
    if((id==82||id==83) && f.state.x<.5)out.position=float4(2,2,2,1);
    return out;
}
inline float line(float2 q,float2 a,float2 b) {
    return length(q-a-(b-a)*saturate(dot(q-a,b-a)/dot(b-a,b-a)));
}
inline float mark(float distance) {
    float pixel=max(.003f,fwidth(distance)*.55f);
    return 1.-smoothstep(.012-pixel,.012+pixel,distance);
}
float symbol(float2 p,int id) {
    p-=float2(1.64,.729);
    if(id==65){
        p=float2(abs(p.x),p.y-.386);
        return mark(min(line(p,float2(0,.099),float2(.096,-.07)),line(p,float2(0,-.07),float2(.096,-.07))));
    }
    if(id==66){p.x+=.384;return mark(abs(max(abs(p.x),abs(p.y))-.075));}
    if(id==67){p.y+=.386;return mark(line(abs(p),float2(0),float2(.074)));}
    p.x-=.386;
    return mark(abs(length(p)-.087));
}
inline float shine(float3 r, float3 dir, float power) {
    return exp2(-max(0.f,1.f-dot(r,normalize(dir)))*power);
}
inline float band(float v,float width) { return exp2(-v*v/(width*width)); }
fragment half4 controllerMaterial(Surface in [[stage_in]],constant Frame &f [[buffer(1)]]) {
    int id=in.part;
    float3 p=in.local,n=normalize(in.n),r=reflect(float3(0,0,-1),n);
    float3 ice=float3(.735,.87,1),accent=float3(.035,.665,1);
    bool customLight=f.lightBar.w>.5 && f.state.y>.5;
    float3 led=saturate(f.lightBar.rgb);
    float3 shell=f.paint.rgb, ink=float3(.063,.069,.085);
    float3 base=ink,glow=0.;
    bool edge=f.state.x>.5;
    int finish=int(f.paint.w);
    float spec=.17,grip=0.,ao=1.;
    float2 q=float2(abs(p.x),p.y);
    float stick=length(q-float2(.835,0));
    float3 key=normalize(float3(-.57,.74,.66));
    float fre=pow(1.-saturate(n.z),3.f);
    float dark=step(.51,min(shell.x,min(shell.y,shell.z)));
    if (finish==1) {
        shell=mix(shell,float3(.89,.825,1.),.34*(.5+.5*sin(8.*n.x-6.*n.y)));
    } else if(finish==2) {
        shell=mix(ink,shell,smoothstep(.4,1.,(1.64-q.y)*.36+.32*q.x));
    } else if(finish==3) {
        float2 blocks=floor(float2(p.x+p.y*.55,p.y)*9.);
        shell*=.62+.78*fract(sin(dot(blocks,float2(27.19,51.27)))*743.);
    }
    if(id==1||id==7||id==8||id==9||id==10) {
        base=shell; spec=finish==0?.145:.257;
        if(id==9||id==10) {
            if(edge)base=ink*1.64;
            float2 w=p.xy-float2(0,1.087);
            float bar=round(w.x/.073);
            float h=.029+.133*exp2(-bar*bar*.37)+.068*abs(sin(bar*1.87));
            if(abs(bar)<4.5 && abs(w.y)<h) {
                float v=1.-smoothstep(.013,.027,abs(bar*.073-w.x));
                base=mix(base,mix(float3(.37,.41,.51),float3(.91,.94,1.),max(1.-dark,float(edge))),v*.83);
            }
        }
        if(id==7||id==8) {
            float2 center=float2(1.64,.729);
            float2 relative=abs(q-center);
            float distance=length(float2(max(relative.x,relative.y)-.386,min(relative.x,relative.y)));
            if(p.x>0.)ao-=.16*band(distance-.176,.027)*smoothstep(.5,.77,p.z);
            ao-=.27*band(stick-.47,.11);
        }
        if(id==1)ao*=.86;
    } else if(id==23) {
        spec=edge?.24:.105;
        ao-=.53*band(stick-.35,.085);
        if(edge)glow+=ice*.14*mark(abs(stick-.48));
    } else if(id==24||id==25||id==63||id==64) {
        base=ink*.48;
        ao=.75;
    } else if(id==26||id==27) {
        float edgeRing=smoothstep(.24,.33,stick);
        grip=.018*edgeRing*sin(atan2(p.y,q.x-.835)*95.);
        base=ink*1.6+grip; spec=.102;
        glow+=.14*ice*band(stick-.257,.012);
    } else if(id==44||id==45) {
        // The light guide wraps the touchpad, with a dimmer lower lip.
        if(customLight) {
            glow=led*(id==44?1.16:.46);
        } else {
            glow=accent*f.state.y*(id==44?1.29:.68);
        }
    } else if(id==46) {
        base=float3(.35);
    } else if(id>=58 && id<=61) {
        base=ink*1.8;spec=.215;
    } else if(id==47 || id==48) {
        base=shell*.74;
    } else if(id>=65 && id<=68) {
        float3 glyph=ink;
        base=mix(float3(.19,.20,.248),float3(.813,.838,.903),dark);
        if(edge || dark<.5){base=ink*1.45;glyph=float3(.87,.91,.95);}
        float v=symbol(p.xy,id)*smoothstep(.45,.8,in.localNormal.z);
        base=mix(base,glyph,v);spec=.21-.16*v;
        glow+=glyph*v*.19;
    } else if(id>=69 && id<=81) {
        base=(edge || dark<.5)?ink*1.66:float3(.73,.766,.81);
        float2 w=rot(p.xy-float2(-1.64,.73),min(3,(id-69)/3)*1.57079633);
        float g=mark(line(float2(abs(w.x),w.y),float2(0,.36),float2(.054,.30)));
        base=mix(base,(edge || dark<.5)?ice:ink,g);
    } else if((id>=41 && id<=43) || id==82 || id==83) {
        spec=.36; base=ice*.50;
    }
    float diffuse=.559+.55*saturate(dot(key,n))+.142*saturate(dot(n,normalize(float3(.73,.2,.45))));
    float soft=shine(r,float3(-.68,.74,.6),6.)+.55*shine(r,float3(.84,.33,.65),16.);
    float strip=band(r.x+.34*r.y+.725,.083)*smoothstep(-.2,.62,r.y)+band(r.y-.25*r.x-.71,.084)*.64;
    float3 c=base*diffuse+ice*(.36*soft+strip*.82)*spec+ice*fre*.24;
    c+=ice*(shine(n,float3(-.94,.28,-.2),15.)+shine(n,float3(.94,.55,-.16),13.))*.265;
    c=c*ao+glow;
    // Reflect the strip along the adjacent shell and touchpad edges. Model
    // coordinates keep the reflection in place when the controller rotates.
    if(customLight && (id==7 || id==8 || id==9 || id==23) && p.z>.56) {
        float rim=min(line(q,float2(.75,.52),float2(.92,.77)),
                      line(q,float2(.92,.77),float2(1.08,1.46)));
        float spill=band(rim,.065)*.44+band(rim,.154)*.13;
        c+=led*(1.-saturate(c))*spill*smoothstep(.56,.72,p.z);
    }
    float active=in.press;
    if(active>0.) {
        float3 lit=accent*(.8+.3*diffuse)+ice*fre*.53;
        if(id>=65 && id<=68)lit=mix(lit,float3(1),symbol(p.xy,id));
        c=mix(c,lit,active*.92);
    }
    return half4(half3(saturate(c)),1);
}
