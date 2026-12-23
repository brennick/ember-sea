#include <metal_stdlib>
using namespace metal;

// Ember Sea: original procedural desert. Everything is periodic in the lattice (LX, LZ)
// and in time, so the flight loops without a seam.
constant float LX = 1600.0, LZ = 960.0;
constant float PI = 3.14159265;

struct U {
  float4 camPos;      // xyz
  float4 camDir;      // yaw, pitch, tanHalfFovY, aspect
  float4 sunDir;      // visual sun
  float4 lightDir;    // key light
  float4 misc;        // time phase 0..1, shutter (phase), frame, exposure
  uint4 dims;         // w,h,spp,0
};

static uint ihash(uint x){ x^=x>>16; x*=0x7feb352dU; x^=x>>15; x*=0x846ca68bU; x^=x>>16; return x; }
static float h2(int2 p, uint s){ return float(ihash(uint(p.x)*1597334677U ^ ihash(uint(p.y)*3812015801U ^ s)))*(1.0/4294967296.0); }
static int imod(int a,int b){ int r=a%b; return r<0?r+b:r; }

// periodic gradient noise, quintic; period in cells
static float gnoise(float2 p, int2 per, uint s){
  float2 f=fract(p); int2 i=int2(floor(p));
  float2 u=f*f*f*(f*(f*6-15)+10);
  float v[4];
  for(int k=0;k<4;k++){ int2 o=int2(k&1,k>>1); int2 c=int2(imod(i.x+o.x,per.x),imod(i.y+o.y,per.y));
    float a=h2(c,s)*2*PI; v[k]=dot(float2(cos(a),sin(a)), f-float2(o)); }
  return mix(mix(v[0],v[1],u.x),mix(v[2],v[3],u.x),u.y)*1.5;
}
static float vnoise3(float3 p, int3 per, uint s){
  float3 f=fract(p); int3 i=int3(floor(p)); float3 u=f*f*f*(f*(f*6-15)+10);
  float r=0; for(int k=0;k<8;k++){ int3 o=int3(k&1,(k>>1)&1,k>>2);
    int3 c=int3(imod(i.x+o.x,per.x), imod(i.y+o.y,per.y), imod(i.z+o.z,per.z));
    float3 w=mix(1-u,u,float3(o)); r+=w.x*w.y*w.z*h2(c.xy, s^ihash(uint(c.z)+77U)); }
  return r;
}
// noise on the torus, cells per domain (nx,nz)
static float tn(float2 xz, int nx, int nz, uint s){ return gnoise(float2(xz.x/LX*nx, xz.y/LZ*nz), int2(nx,nz), s); }


constexpr sampler rs(coord::normalized, address::repeat, filter::linear, mip_filter::none);
constexpr sampler rm(coord::normalized, address::repeat, filter::linear, mip_filter::linear);
static float cubicTex(texture2d<float> H, float2 uv){ float2 n=float2(H.get_width(),H.get_height()); float2 x=uv*n-0.5; float2 i=floor(x),f=x-i;
  float2 w0=(1-f)*(1-f)*(1-f)/6, w1=(4-6*f*f+3*f*f*f)/6, w3=f*f*f/6, w2=1-w0-w1-w3; float2 g0=w0+w1,g1=w2+w3;
  float2 a=(i-0.5+w1/g0)/n, b=(i+1.5+w3/g1)/n;
  return g0.y*(g0.x*H.sample(rs,float2(a.x,a.y),level(0)).x+g1.x*H.sample(rs,float2(b.x,a.y),level(0)).x)+g1.y*(g0.x*H.sample(rs,float2(a.x,b.y),level(0)).x+g1.x*H.sample(rs,float2(b.x,b.y),level(0)).x); }
static float Hs(texture2d<float> H, float2 p){ return H.sample(rs,p/float2(LX,LZ),level(0)).x; }
static float Hc(texture2d<float> H, float2 p){ return cubicTex(H,p/float2(LX,LZ)); }

// Simulated dunes, compounded: big field + the same physics at 1/5 scale riding on it.
static float terrain(texture2d<float> S, float2 p){
  float2 w=float2(tn(p,4,3,201),tn(p,3,2,202))*26+float2(tn(p,11,7,203),tn(p,9,6,204))*7;
  float2 q=p+w; float2 uv=q/float2(LX,LZ);
  float h=cubicTex(S,uv);
  float e=5; float gx=(cubicTex(S,uv+float2(e/LX,0))-cubicTex(S,uv-float2(e/LX,0)))/(2*e);
  float gz=(cubicTex(S,uv+float2(0,e/LZ))-cubicTex(S,uv-float2(0,e/LZ)))/(2*e);
  float slip=smoothstep(0.22,0.50,gx);                       // lee avalanche face
  float cr=smoothstep(0.02,0.16,(2*h-cubicTex(S,uv+float2(9/LX,0))-cubicTex(S,uv-float2(9/LX,0)))/9.0); float calm=1-0.85*cr; float swell=13*tn(p,3,2,11)+6*tn(p,7,4,12);
  float2 w2=float2(tn(p,23,14,205),tn(p,19,12,206))*5;
  float2 uv2=(p+w2)/float2(LX,LZ)*5+float2(0.37,0.21);
  float small=(cubicTex(S,uv2)-24)/5.0;
  float m=smoothstep(-0.45,0.45,tn(p,9,6,207)+0.15)*(1-slip)*calm;
  float2 uv3=(p+w2*0.4)/float2(LX,LZ)*17+float2(0.11,0.63);
  float tiny=(cubicTex(S,uv3)-24)/17.0; float m3=smoothstep(-0.2,0.5,tn(p,26,16,208))*(1-slip)*calm;
  float und=0; { float a=0.16; int nx=130,nz=60; for(int i=0;i<4;i++){ und+=a*tn(p,nx,nz,220+i); a*=0.47; nx=nx*2+7; nz=nz*2+5; } }
  return h+swell*0.8+small*m*0.40+tiny*m3*0.34+und*(1-0.75*slip)*(0.12+0.88*calm)+slip*(1-cr)*(0.045*tn(p,60,420,231)+0.018*tn(p,110,1000,232));
}

kernel void bakeHeight(texture2d<float,access::write> H [[texture(0)]], texture2d<float> S [[texture(1)]], constant uint& y0 [[buffer(0)]], uint2 g [[thread_position_in_grid]]){ g.y+=y0;
  float2 n=float2(H.get_width(),H.get_height()); float h=0,w=0;
  for(int k=0;k<9;k++){ float2 o=(float2(k%3,k/3)-1)*0.8; float q=exp(-dot(o,o)*0.75); w+=q; h+=q*terrain(S,(float2(g)+0.5+o)/n*float2(LX,LZ)); }
  H.write(float4(h/w),g); }

// ---------------- sky: sunlight through suspended mineral dust ----------------
static float hgp(float mu,float g){ return (1-g*g)/pow(max(1e-4,1+g*g-2*g*mu),1.5); }
static float3 skyRad(float3 rd, constant U& u){
  float e=max(rd.y,0.0); float mu=dot(rd,normalize(u.sunDir.xyz));
  float path=1/(e+0.075); float op=1-exp(-0.155*path);           // dust opacity along the ray
  float3 dust=float3(0.500,0.288,0.180), high=float3(0.190,0.124,0.104);
  float3 c=mix(high,dust,op);
  float3 sc=float3(1.0,0.68,0.43);
  float az=atan2(rd.x,rd.z),pc=u.misc.x*2*PI; float v=0,am=0.5; float2 q=float2(az*2.6+0.10*cos(pc),e*13.0+0.05*sin(pc)); for(int i=0;i<4;i++){ v+=am*(vnoise3(float3(q+i*13.7,4.0+i*3+0.30*sin(pc+i)),int3(512,512,32),950+i)-0.5); q=q*2.07; am*=0.5; } c*=1+0.17*v*exp(-e*2.0);
  c+=sc*(0.020*hgp(mu,0.62)+0.0070*hgp(mu,0.86))*mix(0.45,1.0,op);
  return c; }
static float3 sunE(){ return float3(1.0,0.730,0.490)*5.7; }

static float3 nrm(texture2d<float> H, float2 p, float e){ float hx=Hc(H,p+float2(e,0))-Hc(H,p-float2(e,0)), hz=Hc(H,p+float2(0,e))-Hc(H,p-float2(0,e)); return normalize(float3(-hx,2*e,-hz)); }
static float3 sandAlbedo(float2 p){
  float t=0.55*tn(p,7,4,301)+0.34*tn(p,19,12,302)+0.22*tn(p,61,37,303)+0.12*tn(p,190,117,304);
  return mix(float3(0.395,0.168,0.086),float3(0.490,0.240,0.130),clamp(0.5+t*0.75,0.0,1.0)); }

// r = sun visibility (soft), g = unused, b = spindrift strength, a = spindrift height
kernel void bakeLight(texture2d<float> H [[texture(0)]], texture2d<float,access::write> O [[texture(1)]], constant U& u [[buffer(0)]], constant uint& y0 [[buffer(1)]], uint2 g [[thread_position_in_grid]]){ g.y+=y0;
  float2 n=float2(O.get_width(),O.get_height()); float2 p=(float2(g)+0.5)/n*float2(LX,LZ); float h0=Hs(H,p);
  float3 L=normalize(u.lightDir.xyz); float2 ld=normalize(L.xz); float tl=L.y/length(L.xz); float vis=1,t=0.15;
  for(int i=0;i<380&&t<520;i++){ float dh=Hs(H,p+ld*t)-(h0+0.02+tl*t); vis=min(vis,0.5-0.5*dh/(0.011*t+0.018)); t=t*1.016+0.07; if(vis<0)break; }
  vis=smoothstep(0.0,1.0,clamp(vis,0.0,1.0));
  float2 wd=normalize(float2(1.0,0.2)); float best=0,ws=0,hs=0;
  for(int i=0;i<80;i++){ float d=i*0.7; float2 q=p+wd*d; float hc=Hs(H,q),hu=Hs(H,q+wd*2.0),hd=Hs(H,q-wd*2.4);
    float curv=max(0.0,(hc-hd)/2.4-0.34)*smoothstep(-0.10,0.08,(hc-hu)/2.0+0.10); float prom=smoothstep(2.0,14.0,hc-Hs(H,q-wd*34));
    float c=curv*prom*3.4*exp(-d/13.0)*smoothstep(56.0,36.0,d); best=max(best,c); float w4=c*c; w4*=w4; ws+=w4; hs+=w4*(hc+0.2+d*0.012); }
  O.write(float4(vis,0,clamp(best,0.0,1.0),ws>1e-9?hs/ws:h0),g); }

// hemispherical gather: dust sky + light bounced off neighbouring slopes
kernel void bakeGI(texture2d<float> H [[texture(0)]], texture2d<float> Lm [[texture(1)]], texture2d<float> Prev [[texture(2)]], texture2d<float,access::write> O [[texture(3)]],
                   constant U& u [[buffer(0)]], constant uint2& y0 [[buffer(1)]], uint2 g [[thread_position_in_grid]]){ g.y+=y0.x;
  float2 n=float2(O.get_width(),O.get_height()); float2 p=(float2(g)+0.5)/n*float2(LX,LZ); float h0=Hs(H,p)+0.05; float3 N=nrm(H,p,0.6);
  float3 T=normalize(cross(N,float3(0,0,1))),B=cross(N,T); float3 S=normalize(u.lightDir.xyz); float3 acc=0; const int NR=80;
  for(int i=0;i<NR;i++){ float r2=(i+0.5)/NR, a=i*2.39996323; float r=sqrt(r2); float3 d=T*(r*cos(a))+B*(r*sin(a))+N*sqrt(1-r2);
    float t=0.6; bool hit=false; float2 hp=0; for(int k=0;k<34;k++){ float3 q=float3(p.x,h0,p.y)+d*t; if(q.y>85)break; float hh=H.sample(rm,q.xz/float2(LX,LZ),level(clamp(log2(t*0.7),0.0,6.0))).x; if(q.y<hh){hit=true;hp=q.xz;break;} t*=1.21; }
    if(!hit) acc+=skyRad(normalize(float3(d.x,max(d.y,0.0),d.z)),u);
    else { float3 n2=nrm(H,hp,1.2); float v=Lm.sample(rs,hp/float2(LX,LZ),level(0)).x; float3 al=sandAlbedo(hp); acc+=al/PI*sunE()*max(0.0,dot(n2,S))*v; if(y0.y>0) acc+=al*Prev.sample(rs,hp/float2(LX,LZ),level(0)).rgb; else acc+=al*float3(0.30,0.20,0.15); } }
  O.write(float4(acc/NR,1),g); }   // mean radiance, multiply by albedo

// wind ripples at true scale (~14 cm), with wandering crests and Y-junction defects
static float2 ripples(float2 p, float fw){
  float2 g=0; float2 k1=float2(11200.0/LX,1500.0/LZ); float l1=length(k1); float f1=1-smoothstep(0.22,0.62,fw*l1);
  float wob=2.6*tn(p,340,150,61)+0.85*tn(p,1500,520,62);
  if(f1>0){ float def=0.34*tn(p,3700,1100,63); float ph=(dot(p,k1)+wob+def)*2*PI; float a=0.55+0.75*tn(p,420,240,64); g+=k1/l1*(cos(ph)+0.32*cos(2*ph+0.7))*0.200*f1*clamp(a,0.15,1.2); }
  float2 k2=float2(1130.0/LX,210.0/LZ); float l2=length(k2); float f2=1-smoothstep(0.22,0.62,fw*l2);
  if(f2>0){ float ph=(dot(p,k2)+1.7*tn(p,150,80,65)+0.45*tn(p,430,210,66))*2*PI; float a=smoothstep(-0.25,0.6,tn(p,48,30,67)); g+=k2/l2*(cos(ph)+0.28*cos(2*ph+0.9))*0.060*f2*a; }
  return g; }

kernel void bakeNoise(texture3d<float,access::write> O [[texture(0)]], uint3 g [[thread_position_in_grid]]){ float3 p=(float3(g)+0.5)/4.0; O.write(float4(vnoise3(p,int3(32),401),0,0,0),g); }
constexpr sampler ns(coord::normalized, address::repeat, filter::linear);
static float vn(texture3d<float> V, float x, float y, float z){ return V.sample(ns,float3(x,y,z)/32.0).x; }
static float dustNoise(texture3d<float> V, float3 p, float phase, float foot){ // drifting sheets of airborne dust, looped
  float x=p.x+phase*LX; float a=vn(V,x/LX*32,p.y*0.022,p.z/LZ*32); float b=foot<30?vn(V,x/LX*64+9.3,p.y*0.055+7.7,p.z/LZ*64+3.1):0.5;
  float c=foot<10?vn(V,x/LX*160+21.7,p.y*0.13+15.1,p.z/LZ*160+11.9):0.5; return 0.56*a+0.28*b+0.16*c; }
static float plume(texture3d<float> V, float3 p, float phase, float foot, float4 L){
  float up=L.z; if(up<0.004) return 0; float dy=p.y-L.w; float th0=0.40+2.0*(1-up), th=max(th0,foot); float prof=exp(-dy*dy/(th*th*(dy>0?2.4:1.2))); if(prof<0.002) return 0;
  float2 q=p.xz; q.x+=phase*LX*2; q.y+=1.4*sin(p.x*4*2*PI*4/LX)+0.8*sin(p.z*2*PI*12/LZ);
  float n1=vn(V,q.x/LX*160,p.y*0.45,q.y/LZ*320), n2=vn(V,q.x/LX*480+5.5,p.y*1.2,q.y/LZ*1280+8.2);
  float gust=vn(V,(p.x+phase*LX)/LX*32+13.0,20.5,p.z/LZ*32+17.0);
  return up*prof*smoothstep(0.34,0.95,0.6*n1+0.4*n2)*smoothstep(0.36,0.82,gust)*th0/th; }

static float3 trace(float3 ro,float3 rd,constant U& u,texture2d<float> H,texture2d<float> Lm,texture2d<float> Gi,texture3d<float> V,float phase,float pix,float jit){
  float3 S=normalize(u.lightDir.xyz); float hmax=u.sunDir.w; float tmax=9000,t=0; bool hit=false;
  if(ro.y>hmax) t=rd.y>=0?tmax:(ro.y-hmax)/-rd.y; float tp=t;
  if(t<tmax){ t+=0.5; for(int i=0;i<520;i++){ if(i==519&&rd.y<0){hit=true;break;} float3 p=ro+rd*t; if(p.y>hmax&&rd.y>0)break; float lod=clamp(log2(max(t*pix/0.1,1.0)),0.0,5.0);
      float d=p.y-H.sample(rm,p.xz/float2(LX,LZ),level(lod)).x; if(d<0.5&&t<600) d=p.y-Hc(H,p.xz); if(d<0.0003*t){hit=true;break;} tp=t; t+=max(d*0.66,0.0008*t+0.008); if(t>tmax)break; } }
  if(hit){ float a=tp,b=t; for(int i=0;i<8;i++){ float m=0.5*(a+b); float3 p=ro+rd*m; if(p.y<Hc(H,p.xz)) b=m; else a=m; } t=b; }
  float3 col; float tEnd=hit?t:tmax;
  if(hit){ float3 p=ro+rd*t; float fw=t*pix; float3 N0=nrm(H,p.xz,max(0.10,fw*0.75)); float graz=max(0.10,dot(N0,-rd));
    float4 L=Lm.sample(rs,p.xz/float2(LX,LZ),level(0)); float slope=length(N0.xz)/N0.y;
    float keep=1-smoothstep(0.42,0.56,slope); float2 rg=ripples(p.xz,fw/sqrt(graz))*keep;
    // coarse grain relief close to the lens
    float mf=1-smoothstep(0.010,0.045,fw); if(mf>0) rg+=float2(tn(p.xz,30000,18000,91),tn(p.xz,30000,18000,92))*0.10*mf;
    float2 mm=0; float mg=0; { float f1=1-smoothstep(0.10,0.5,fw/0.55), f2=1-smoothstep(0.10,0.5,fw/0.17), f3=1-smoothstep(0.10,0.5,fw/0.06);
      if(f1>0) mg+=0.55*f1*tn(p.xz,2900,1750,95); if(f2>0) mg+=0.55*f2*tn(p.xz,9400,5650,96); if(f3>0) mg+=0.5*f3*tn(p.xz,26700,16000,97);
      mm=float2(tn(p.xz,1100,660,98),tn(p.xz,1100,660,99))*0.050*(1-smoothstep(0.10,0.5,fw/1.4)); }
    float st=(tn(p.xz,90,1500,93)+0.6*tn(p.xz,190,4300,94)*(1-smoothstep(0.02,0.12,fw)))*(1-keep);
    rg+=mm+float2(0,st*0.11); float3 N=normalize(N0-float3(rg.x,0,rg.y)); float3 alb=sandAlbedo(p.xz)*(1+0.085*mg+0.075*st);
    float crestTone=dot(rg,float2(1,0.1)); alb*=1+clamp(crestTone,-0.2,0.2)*0.45; alb*=1+0.06*smoothstep(0.45,0.6,slope);
    float nl=max(0.0,dot(N,S)),nv=max(0.02,dot(N,-rd)); // Oren-Nayar
    float s2=0.30,A=1-0.5*s2/(s2+0.33),Bn=0.45*s2/(s2+0.09); float s=dot(S,-rd)-nl*nv; float tt=s>0?max(nl,nv):1.0; float on=nl*(A+Bn*s/max(tt,0.08));
    float edge=smoothstep(-0.02,0.10,dot(N0,S));
    float3 E=sunE()*max(on,0.0)*L.x*edge; float3 gi=Gi.sample(rs,p.xz/float2(LX,LZ),level(0)).rgb; gi*=1+0.95*dot(N-N0,normalize(float3(S.x,0.9,S.z)));
    col=alb*(E/PI+gi);
    float3 hv=normalize(S-rd); float fr=pow(1-max(0.0,dot(hv,-rd)),5.0); float a2=0.16; float nh=max(0.0,dot(N,hv)); float dd=a2/(PI*pow(nh*nh*(a2-1)+1,2.0));
    col+=sunE()*L.x*edge*nl*dd*(0.035+0.5*fr)*0.25/max(0.25,nl+nv);
  } else col=skyRad(rd,u);
  // volumetric dust: height-stratified haze with drifting density, plus spindrift off the crests
  float3 air=skyRad(normalize(float3(rd.x,max(rd.y,0.0),rd.z)),u); float mu=dot(rd,normalize(u.sunDir.xyz));
  float3 plc=sunE()/PI*float3(0.49,0.335,0.225)*(0.36+0.13*hgp(mu,0.55));
  float tr=1; float3 sc=0; float t0=3; float t1=hit?tEnd:min(tmax,rd.y>0?min(tmax,170.0/max(rd.y,1e-4)):tmax);
  const int NS=44; if(t1>t0){ float lr=log(t1/t0); for(int i=0;i<NS;i++){ float a=(i+jit)/NS; float x=t0*exp(lr*a),dt=x*lr/NS; float3 p=ro+rd*x;
      float hz=exp(-max(p.y-8.0,0.0)/34.0); float dn=1; if(x<2600){ dn=0.30+1.55*smoothstep(0.24,0.80,dustNoise(V,p,phase,dt*0.5)); dn=mix(dn,1.0,smoothstep(900.0,2600.0,x)); }
      float b=u.camDir.x*(0.00125*hz*dn+0.00018); float4 L=float4(1,0,0,0); float pd=0; if(x<1500&&p.y<hmax+6){ L=Lm.sample(rs,p.xz/float2(LX,LZ),level(0)); pd=plume(V,p,phase,dt*abs(rd.y)*0.3,L)*0.068; }
      float sh=mix(0.74+0.30*L.x,1.0,smoothstep(300.0,1500.0,x)); float k=exp(-(b+pd)*dt); float3 src=(air*sh*b+plc*(0.55+0.45*L.x)*pd)/(b+pd); sc+=tr*(1-k)*src; tr*=k; } }
  if(hit) col=col*tr+sc; else col=mix(col,col*tr+sc,0.6);
  return col; }

static float radicalInverse(uint b){ b=reverse_bits(b); return float(b)*2.3283064365386963e-10; }
kernel void render(texture2d<float> H [[texture(0)]], texture2d<float> Lm [[texture(1)]], texture2d<float> Gi [[texture(2)]], texture2d<float,access::write> O [[texture(3)]], texture3d<float> V [[texture(4)]],
                   constant U& u [[buffer(0)]], constant float4* cams [[buffer(1)]], constant uint& y0 [[buffer(2)]], uint2 g [[thread_position_in_grid]]){ g.y+=y0;
  uint W=u.dims.x,Hh=u.dims.y,spp=u.dims.z; if(g.x>=W||g.y>=Hh) return; uint base=ihash(g.x*73856093U^ihash(g.y*19349663U));
  float3 acc=0; float pix=2*u.camDir.z/float(Hh),wsum=0; float rx=float(base&0xffff)/65536.0;
  for(uint i=0;i<spp;i++){ float a=(i+0.5)/float(spp),b=fract(radicalInverse(i)+0.5/float(spp)); float2 o=float2(a,b)*2-1; o=sign(o)*(1-sqrt(1-abs(o)*0.98))*0.95;
    float2 uv=(float2(g)+0.5+o)/float2(W,Hh)*2-1; uv.y=-uv.y; float f=(float((i*5U)%spp)+0.5)/float(spp); float ts=u.misc.x+u.misc.y*f;
    float3 ro=mix(cams[0].xyz,cams[1].xyz,f); float yaw=mix(cams[0].w,cams[1].w,f),pit=mix(cams[2].x,cams[2].y,f); float cy=cos(yaw),sy=sin(yaw),cp=cos(pit),sp=sin(pit);
    float3 F=float3(sy*cp,sp,cy*cp),R=float3(cy,0,-sy),Up=cross(F,R); float3 rd=normalize(F+R*uv.x*u.camDir.z*u.camDir.w+Up*uv.y*u.camDir.z);
    float3 c=trace(ro,rd,u,H,Lm,Gi,V,ts,pix,fract((float(i)+rx)/float(spp))); float w=1/(1+max(c.r,max(c.g,c.b))*0.35); acc+=c*w; wsum+=w; }
  O.write(float4(acc/wsum,1),g); }

// ---- post -----------------------------------------------------------------
kernel void downsample(texture2d<float> I [[texture(0)]], texture2d<float,access::write> O [[texture(1)]], uint2 g [[thread_position_in_grid]]){
  constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
  float2 px=1.0/float2(I.get_width(),I.get_height()); float2 uv=(float2(g)+0.5)/float2(O.get_width(),O.get_height());
  float3 c=I.sample(s,uv).rgb*0.25; for(int k=0;k<4;k++){ float2 o=float2(k&1,k>>1)*2-1; c+=I.sample(s,uv+o*px*1.0).rgb*0.125; c+=I.sample(s,uv+(k<2?float2(k*4-2,0):float2(0,k*4-10))*px).rgb*0.0625; }
  O.write(float4(c,1),g);
}
kernel void upsample(texture2d<float> Lo [[texture(0)]], texture2d<float> Hi [[texture(1)]], texture2d<float,access::write> O [[texture(2)]], uint2 g [[thread_position_in_grid]]){
  constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
  float2 px=1.0/float2(Lo.get_width(),Lo.get_height()); float2 uv=(float2(g)+0.5)/float2(O.get_width(),O.get_height());
  float3 c=0; float w=0; for(int y=-1;y<=1;y++)for(int x=-1;x<=1;x++){ float k=(2-abs(x))*(2-abs(y)); c+=k*Lo.sample(s,uv+float2(x,y)*px).rgb; w+=k; }
  O.write(float4(mix(Hi.read(g).rgb,c/w,0.62),1),g);
}
static float3 tonemap(float3 x){
  const float3x3 In=float3x3(float3(0.88,0.06,0.06),float3(0.09,0.86,0.09),float3(0.03,0.08,0.85)); x=In*max(x,0.0);
  float3 l=clamp((log2(max(x,1e-6)/0.18)+7.5)/12.0,0.0,1.0);   // -7.5 .. +4.5 stops
  float3 c=l-0.625; float3 y=0.5+0.5*tanh(c*4.55+0.02)/tanh(1.73); y=mix(y,smoothstep(0.0,1.0,l),0.18); y=clamp(y,0.0,1.0);
  y=pow(y,2.2); float lum=dot(y,float3(0.23,0.69,0.08)); return max(lum+(y-lum)*0.98,0.0); }
static float3 oetf(float3 c){ return select(1.055*pow(max(c,1e-6),1/2.4)-0.055, c*12.92, c<0.0031308); }
kernel void grade(texture2d<float> I [[texture(0)]], texture2d<float> B [[texture(1)]], texture2d<float,access::write> O [[texture(2)]],
                  constant U& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]){
  constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
  float2 uv=(float2(g)+0.5)/float2(O.get_width(),O.get_height());
  float3 c=mix(I.read(g).rgb,B.sample(s,uv).rgb,0.07);
  float2 q=(uv-float2(0.5,0.52))*float2(1.0,0.82); c*=1-0.30*smoothstep(0.25,1.0,length(q)*1.25);
  c=tonemap(c*u.misc.w); 
  float3 lo=float3(0.0040,0.0030,0.0030); c=lo+(1-lo)*c;
  O.write(float4(oetf(clamp(c,0.0,1.0)),1),g);
}
// RGB' (P3, sRGB curve) -> 10-bit video range YCbCr 709 matrix, 4:2:0, left sited, with TPDF dither
kernel void toYUV(texture2d<float> I [[texture(0)]], texture2d<float,access::write> Y [[texture(1)]], texture2d<float,access::write> C [[texture(2)]],
                  constant U& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]){
  uint W=I.get_width(),Hh=I.get_height();
  for(uint k=0;k<4;k++){ uint2 q=g*2+uint2(k&1,k>>1); if(q.x>=W||q.y>=Hh) continue; float3 c=I.read(q).rgb; float y=dot(c,float3(0.2126,0.7152,0.0722));
    float d=h2(int2(q),5)+h2(int2(q),6)-1; float v=64+876*y+d*0.55; Y.write(float4(floor(v+0.5)*64/65535.0),q); }
  float3 c=0; float w=0; for(int y=0;y<2;y++)for(int x=-1;x<=1;x++){ int2 q=int2(g*2)+int2(x,y); q=clamp(q,int2(0),int2(W-1,Hh-1)); float k=x==0?2:1; c+=k*I.read(uint2(q)).rgb; w+=k; } c/=w;
  float y=dot(c,float3(0.2126,0.7152,0.0722)); float cb=(c.b-y)/1.8556, cr=(c.r-y)/1.5748; float d=h2(int2(g),7)-0.5, d2=h2(int2(g),8)-0.5;
  C.write(float4(floor(512+896*cb+d*0.8+0.5)*64/65535.0, floor(512+896*cr+d2*0.8+0.5)*64/65535.0,0,0),g);
}
