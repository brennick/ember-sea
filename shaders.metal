#include <metal_stdlib>
using namespace metal;
#define NSTEP 9
// Ember Sea 2. Everything repeats every LX x LZ metres and once per loop in time, so the flight closes without a seam.
constant float LX=1600.0, LZ=960.0, PI=3.14159265;
constant float TILE=160.0/3.0;           // ripple tile, 30 x 18 per domain
struct U { float4 sun;    // direction to the sun, w = highest terrain
           float4 sunE;   // sunlight reaching the ground, w = tan of the penumbra radius
           float4 lens;   // tan half fov, aspect, exposure, vignette
           float4 time;   // phase, shutter in phase, frame, wind strength
           float4 air;    // background dust per m, its scale height, ground dust per m, its scale height
           float4 sand;   // ripple height m, big ripple height m, chute depth m, footprint scale
           float4 amb;    // multiply scattered light at ground level
           uint4 dims; };
struct Atm { float4 bR; float4 bD; float4 ssa; float4 ph; float4 E0; };   // per km; bR.w Hr, bD.w Hd; ph: g1,g2,mix

static float sq(float x){ return x*x; }
static uint ihash(uint x){ x^=x>>16; x*=0x7feb352dU; x^=x>>15; x*=0x846ca68bU; x^=x>>16; return x; }
static float h2(int2 p,uint s){ return float(ihash(uint(p.x)*1597334677U^ihash(uint(p.y)*3812015801U^s)))*(1.0/4294967296.0); }
static int imod(int a,int b){ int r=a%b; return r<0?r+b:r; }
static float gnoise(float2 p,int2 per,uint s){ float2 f=fract(p); int2 i=int2(floor(p)); float2 u=f*f*f*(f*(f*6-15)+10); float v[4];
  for(int k=0;k<4;k++){ int2 o=int2(k&1,k>>1); int2 c=int2(imod(i.x+o.x,per.x),imod(i.y+o.y,per.y)); float a=h2(c,s)*2*PI; v[k]=dot(float2(cos(a),sin(a)),f-float2(o)); } return mix(mix(v[0],v[1],u.x),mix(v[2],v[3],u.x),u.y)*1.5; }
static float tn(float2 p,int nx,int nz,uint s){ return gnoise(float2(p.x/LX*nx,p.y/LZ*nz),int2(nx,nz),s); }
static float vnoise3(float3 p,int3 per,uint s){ float3 f=fract(p); int3 i=int3(floor(p)); float3 u=f*f*f*(f*(f*6-15)+10); float r=0; for(int k=0;k<8;k++){ int3 o=int3(k&1,(k>>1)&1,k>>2); int3 c=int3(imod(i.x+o.x,per.x),imod(i.y+o.y,per.y),imod(i.z+o.z,per.z)); float3 w=mix(1-u,u,float3(o)); r+=w.x*w.y*w.z*h2(c.xy,s^ihash(uint(c.z)+77U)); } return r; }

constexpr sampler rs(coord::normalized,address::repeat,filter::linear,mip_filter::none);
constexpr sampler rm(coord::normalized,address::repeat,filter::linear,mip_filter::linear);
constexpr sampler ra(coord::normalized,address::repeat,filter::linear,mip_filter::linear,max_anisotropy(8));
constexpr sampler sc(coord::normalized,s_address::repeat,t_address::clamp_to_edge,filter::linear);
template<typename T> static float4 cubic4(T H,float2 uv){ float2 n=float2(H.get_width(),H.get_height()),x=uv*n-0.5,i=floor(x),f=x-i; float2 w0=(1-f)*(1-f)*(1-f)/6,w1=(4-6*f*f+3*f*f*f)/6,w3=f*f*f/6,w2=1-w0-w1-w3,g0=w0+w1,g1=w2+w3,a=(i-0.5+w1/g0)/n,b=(i+1.5+w3/g1)/n;
  return g0.y*(g0.x*H.sample(rs,float2(a.x,a.y),level(0))+g1.x*H.sample(rs,float2(b.x,a.y),level(0)))+g1.y*(g0.x*H.sample(rs,float2(a.x,b.y),level(0))+g1.x*H.sample(rs,float2(b.x,b.y),level(0))); }
static float2 T2(float2 p){ return p/float2(LX,LZ); }
static float Hs(texture2d<float> H,float2 p){ return H.sample(rs,T2(p),level(0)).x; }
static float Hl(texture2d<float> H,float2 p,float l){ return H.sample(rm,T2(p),level(l)).x; }
static float Hc(texture2d<float> H,float2 p){ return cubic4(H,T2(p)).x; }

// ------------------------------------------------------------------ terrain
static float2 warp(texture2d<float> A,float2 p){ return A.sample(rs,(p/float2(LX,LZ)*float2(A.get_width(),A.get_height())+0.5)/float2(A.get_width(),A.get_height()),level(0)).xy; }
static float4 sheet(texture2d<float> S,float2 p){ float2 n=float2(S.get_width(),S.get_height()); return cubic4(S,p/float2(LX,LZ)+0.5/n); }
static float height(texture2d<float> S,texture2d<float> A,texture2d<float> Rh,float2 p,constant U& u){
  float4 s=sheet(S,p); float c=0; float2 n=float2(S.get_width(),S.get_height());
  float face=smoothstep(-1.6,0.1,s.x-s.y)*smoothstep(-1.2,0.2,s.y-s.z+0.6)*smoothstep(0.05,0.9,s.x-s.z);   // inside or just beside a slip face
  if(face>0.01){ float e=0.9; float2 g=float2(sheet(S,p+float2(e,0)).y-sheet(S,p-float2(e,0)).y,sheet(S,p+float2(0,e)).y-sheet(S,p-float2(0,e)).y)/(2*e); float gl=length(g); g/=max(gl,1e-3);
    if(gl>0.3){ // avalanche chutes: noise stretched along the fall line
      float a=0,b=0,wa=0,wb=0; for(int k=-18;k<=18;k++){ float w=exp(-0.5*sq(float(k)/8.0)); a+=w*tn(p+g*(k*0.45),1130,680,501); b+=w*tn(p+g*(k*0.17),2900,1740,502); } wa=2.05; wb=3.05; a/=wa; b/=wb;
      float pat=smoothstep(-0.55,0.75,tn(p,62,37,503)+0.75*tn(p,17,11,504)+0.12); float up=smoothstep(0.2,4.0,s.y-s.z), top=exp(-max(0.0,s.x-s.y)*0.55);
      float cut=sqrt(clamp(abs(a)*0.95,0.0,1.0))*0.80+sqrt(clamp(abs(b)*0.9,0.0,1.0))*0.28; c=u.sand.z*face*cut*(0.10+0.90*pat)*(0.04+0.96*up)*(0.14+0.86*smoothstep(0.1,4.5,s.x-s.y)); } }
  float sl=s.y-c,kt=0.35,qh=clamp(0.5+0.5*(sl-s.z)/kt,0.0,1.0); float h=min(s.x,mix(s.z,sl,qh)+kt*qh*(1-qh)); h+=face*0.014*tn(p,4600,2760,514);
  float4 a=A.sample(rs,p/float2(LX,LZ)+0.5/n,level(0)); float calm=(1-face);
  h+=calm*(0.030*tn(p,150,70,511)+0.016*tn(p,410,150,512));
  float2 uv=(p+a.xy)/(TILE*6); float mg=smoothstep(-0.1,0.5,tn(p,17,10,513)+0.55*(0.75-a.z))*calm*(1-smoothstep(0.62,0.92,a.z)); if(mg>0.01) h+=u.sand.y*mg*Rh.sample(rm,uv,level(0.5)).x;
  return h; }

kernel void bakeHeight(texture2d<float,access::write> H [[texture(0)]],texture2d<float> S [[texture(1)]],texture2d<float> A [[texture(2)]],texture2d<float> Rh [[texture(3)]],constant U& u [[buffer(0)]],constant uint& y0 [[buffer(1)]],uint2 g [[thread_position_in_grid]]){ g.y+=y0; if(g.y>=H.get_height()) return;
  float2 n=float2(H.get_width(),H.get_height()); float h=0; for(int k=0;k<4;k++){ float2 o=float2(k&1,k>>1)*0.5-0.25; h+=0.25*height(S,A,Rh,(float2(g)+0.5+o)/n*float2(LX,LZ),u); } H.write(float4(h),g); }
// ripple tile: slope and squared slope, so distant ripples keep their effect on light after they blur away
kernel void bakeRipple(texture2d<float> R [[texture(0)]],texture2d<float,access::write> O [[texture(1)]],uint2 g [[thread_position_in_grid]]){ uint N=R.get_width(); float d=TILE/N; auto r=[&](int x,int y){ return R.read(uint2((g.x+N+x)&(N-1),(g.y+N+y)&(N-1))).x; };
  float sx=(2*(r(1,0)-r(-1,0))+r(1,1)-r(-1,1)+r(1,-1)-r(-1,-1))/(8*d),sz=(2*(r(0,1)-r(0,-1))+r(1,1)-r(1,-1)+r(-1,1)-r(-1,-1))/(8*d); O.write(float4(sx,sz,sx*sx,sz*sz),g); }
// r: tangent of the skyline towards the sun. g: height above which the air is sunlit.
kernel void bakeHorizon(texture2d<float> H [[texture(0)]],texture2d<float,access::write> O [[texture(1)]],constant U& u [[buffer(0)]],constant uint& y0 [[buffer(1)]],uint2 g [[thread_position_in_grid]]){ g.y+=y0; if(g.y>=O.get_height()) return;
  float2 p=(float2(g)+0.5)/float2(O.get_width(),O.get_height())*float2(LX,LZ); float h0=Hs(H,p); float2 ld=normalize(u.sun.xz); float tl=u.sun.y/length(u.sun.xz); float tx=1600.0/H.get_width();
  float m=-1,z=h0,t=tx*2.5; for(int i=0;i<520;i++){ float hh=Hl(H,p+ld*t,clamp(log2(t*0.008/tx),0.0,3.0)); m=max(m,(hh-h0)/t); z=max(z,hh-tl*t); t=t*1.011+tx*0.6; if(h0+tl*0.7*t>u.sun.w||t>420) break; } O.write(float4(m,z,0,0),g); }

// ------------------------------------------------------------------ atmosphere (km)
static float hg(float mu,float g){ return (1-g*g)/(4*PI*pow(max(1e-5,1+g*g-2*g*mu),1.5)); }
static float phaseD(float mu,constant Atm& a){ return mix(hg(mu,a.ph.x),hg(mu,a.ph.y),a.ph.z); }
static float phaseR(float mu){ return 3/(16*PI)*(1+mu*mu); }
constant float RE=6360, RT=6400;
static float3 ext(float h,constant Atm& a){ return a.bR.xyz*exp(-h/a.bR.w)+a.bD.xyz*exp(-h/a.bD.w); }
static float topDist(float r,float mu){ return -r*mu+sqrt(max(0.0,r*r*(mu*mu-1)+RT*RT)); }
static float3 transm(float h,float mu,constant Atm& a){ float r=RE+h,D=topDist(r,mu); float3 od=0; float prev=0; for(int i=1;i<=36;i++){ float x=float(i)/36,t=D*x*x; float m=0.5*(t+prev); float hh=sqrt(r*r+m*m+2*r*mu*m)-RE; od+=ext(max(hh,0.0),a)*(t-prev); prev=t; } return exp(-od); }
kernel void bakeMS(texture2d<float,access::write> O [[texture(0)]],constant Atm& a [[buffer(0)]],constant U& u [[buffer(1)]],uint2 g [[thread_position_in_grid]]){ // multiple scattering, by altitude
  float h=12.0*sq((g.x+0.5)/O.get_width()); float3 L=0,F=0; const int N=128; for(int i=0;i<N;i++){ float y=1-2*(i+0.5)/N,ph=i*2.39996323,s=sqrt(1-y*y); float3 d=float3(s*cos(ph),y,s*sin(ph)); float r=RE+h; float b=r*d.y,disc=b*b-r*r+RE*RE; bool gnd=d.y<0&&disc>0; float D=gnd?(-b-sqrt(disc)):topDist(r,d.y); float3 T=1; float prev=0;
      for(int k=1;k<=24;k++){ float x=float(k)/24,t=D*x*x,m=0.5*(t+prev),dt=t-prev; prev=t; float hh=max(0.0,sqrt(r*r+m*m+2*r*d.y*m)-RE); float3 e=ext(hh,a),sca=a.bR.xyz*exp(-hh/a.bR.w)+a.bD.xyz*a.ssa.xyz*exp(-hh/a.bD.w); float3 tr=exp(-e*dt),I=(1-tr)/max(e,1e-7); float3 ts=transm(hh,u.sun.y,a); L+=T*I*sca*ts/(4*PI)/N; F+=T*I*sca/N; T*=tr; }
      if(gnd){ L+=T*transm(0,u.sun.y,a)*u.sun.y*float3(0.40,0.22,0.13)/PI/N; F+=T*float3(0.40,0.22,0.13)/N; } }
  O.write(float4(L/(1-min(F,0.97))*a.E0.xyz,1),g); }
kernel void bakeSky(texture2d<float,access::write> O [[texture(0)]],texture2d<float> M [[texture(1)]],constant Atm& a [[buffer(0)]],constant U& u [[buffer(1)]],uint2 g [[thread_position_in_grid]]){
  float2 uv=(float2(g)+0.5)/float2(O.get_width(),O.get_height()); float el=sq(uv.y)*PI*0.5,az=uv.x*2*PI; float3 d=float3(sin(az)*cos(el),sin(el),cos(az)*cos(el)); float3 S=u.sun.xyz; float mu=dot(d,S); float h=0.06,r=RE+h,D=topDist(r,max(d.y,0.0005)); float3 T=1,L=0; float prev=0; constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
  for(int k=1;k<=96;k++){ float x=float(k)/96,t=D*x*x*x,m=0.5*(t+prev),dt=t-prev; prev=t; float hh=max(0.0,sqrt(r*r+m*m+2*r*d.y*m)-RE); float3 sr=a.bR.xyz*exp(-hh/a.bR.w),sd=a.bD.xyz*a.ssa.xyz*exp(-hh/a.bD.w),e=ext(hh,a); float3 tr=exp(-e*dt),I=(1-tr)/max(e,1e-7);
    L+=T*I*((sr*phaseR(mu)+sd*phaseD(mu,a))*transm(hh,S.y,a)*a.E0.xyz+(sr+sd)*M.sample(s,float2(sqrt(hh/12.0),0.5),level(0)).rgb); T*=tr; }
  O.write(float4(L,1),g); }
static float3 sky(texture2d<float> K,float3 d){ float el=asin(clamp(d.y,0.0,1.0)); return K.sample(sc,float2(atan2(d.x,d.z)/(2*PI),sqrt(el/(PI*0.5))),level(0)).rgb; }

// ------------------------------------------------------------------ sand
static float3 albedo(float2 p,float slope){ float t=0.60*tn(p,5,3,301)+0.40*tn(p,13,8,302)+0.16*tn(p,47,29,303);
  float3 c=mix(float3(0.440,0.232,0.134),float3(0.520,0.300,0.184),smoothstep(-0.75,0.75,t)); return c*mix(float3(1),float3(0.93,0.83,0.77),smoothstep(0.44,0.60,slope)); }
static float3 nrm(texture2d<float> H,float2 p,float e){ float hx=Hc(H,p+float2(e,0))-Hc(H,p-float2(e,0)),hz=Hc(H,p+float2(0,e))-Hc(H,p-float2(0,e)); return normalize(float3(-hx,2*e,-hz)); }
static float3 nrmL(texture2d<float> H,float2 p,float e,float l){ float hx=Hl(H,p+float2(e,0),l)-Hl(H,p-float2(e,0),l),hz=Hl(H,p+float2(0,e),l)-Hl(H,p-float2(0,e),l); return normalize(float3(-hx,2*e,-hz)); }
static float sunVis(texture2d<float> Z,float2 p,constant U& u,float soft){ float m=Z.sample(rs,T2(p),level(0)).x; float tl=u.sun.y/length(u.sun.xz); return smoothstep(-1.0,1.0,(tl-m)/(u.sunE.w+soft)); }
// light arriving from the sky and neighbouring slopes, kept with its direction (spherical harmonics)
kernel void bakeGI(texture2d<float> H [[texture(0)]],texture2d<float> Z [[texture(1)]],texture2d<float> K [[texture(2)]],texture2d<float> PR [[texture(3)]],texture2d<float> PG [[texture(4)]],texture2d<float> PB [[texture(5)]],
   texture2d<float,access::write> OR [[texture(6)]],texture2d<float,access::write> OG [[texture(7)]],texture2d<float,access::write> OB [[texture(8)]],constant U& u [[buffer(0)]],constant uint2& y0 [[buffer(1)]],uint2 g [[thread_position_in_grid]]){ g.y+=y0.x; if(g.y>=OR.get_height()) return;
  float2 p=(float2(g)+0.5)/float2(OR.get_width(),OR.get_height())*float2(LX,LZ); float tx=1600.0/H.get_width(),b0=log2(0.8/tx); float h0=Hl(H,p,b0)+0.12; float4 cr=0,cg=0,cb=0; const int N=192; float rot=h2(int2(g),71)*2*PI;
  for(int i=0;i<N;i++){ float y=1-2*(i+0.5)/N,ph=i*2.39996323+rot,s=sqrt(1-y*y); float3 d=float3(s*cos(ph),y,s*sin(ph)); float3 c; float t=0.7; bool hit=false; float2 q=0; if(y>-0.95) for(int k=0;k<40;k++){ q=p+d.xz*t; float yy=h0+d.y*t; if(yy>u.sun.w) break; if(yy<Hl(H,q,clamp(log2(t*0.10/tx),0.0,7.0))){hit=true;break;} t*=1.17; } else hit=true;
    if(!hit&&d.y>0) c=sky(K,d); else { if(!hit) q=p+d.xz*1500; float3 n=nrmL(H,q,1.2,3); float3 al=albedo(q,length(n.xz)/n.y); float2 uv=T2(q); float3 E=0; float4 b=float4(1,n)*float4(PI,2*PI/3,2*PI/3,2*PI/3)*float4(0.282095,0.488603,0.488603,0.488603); if(y0.y>0) E=float3(dot(PR.sample(rs,uv,level(0)),b),dot(PG.sample(rs,uv,level(0)),b),dot(PB.sample(rs,uv,level(0)),b)); else E=u.amb.xyz*PI*0.7; c=al/PI*(u.sunE.xyz*max(0.0,dot(n,u.sun.xyz))*sunVis(Z,q,u,0.01)+max(E,0.0)); }
    float4 Y=float4(0.282095,0.488603*d); float w=4*PI/N; cr+=Y*c.r*w; cg+=Y*c.g*w; cb+=Y*c.b*w; }
  OR.write(cr,g); OG.write(cg,g); OB.write(cb,g); }
static float3 ambient(texture2d<float> R,texture2d<float> G,texture2d<float> B,float2 p,float3 n){ float4 b=float4(PI*0.282095,n*(2*PI/3*0.488603)); float2 uv=T2(p); return max(0.0,float3(dot(R.sample(rs,uv,level(0)),b),dot(G.sample(rs,uv,level(0)),b),dot(B.sample(rs,uv,level(0)),b))); }

kernel void bakeNoise(texture3d<float,access::write> O [[texture(0)]],uint3 g [[thread_position_in_grid]]){ float3 p=(float3(g)+0.5)/4.0; O.write(float4(vnoise3(p,int3(32),401),0,0,0),g); }
static float vn(texture3d<float> V,float x,float y,float z){ return V.sample(rs,float3(x,y,z)/32.0,level(0)).x; }

// Blown sand. Where the wind leaves a crest it carries sand out over the slip face; the trail thins as grains fall.
kernel void bakeBrink(texture2d<float> S [[texture(0)]],texture2d<float> A [[texture(1)]],texture2d<float,access::write> O [[texture(2)]],uint2 g [[thread_position_in_grid]]){ float2 p=(float2(g)+0.5)/float2(O.get_width(),O.get_height())*float2(LX,LZ); float4 s=sheet(S,p); float2 n=float2(S.get_width(),S.get_height()); float4 a=A.sample(rs,p/float2(LX,LZ)+0.5/n,level(0));
  float2 wd=float2(cos(a.w),sin(a.w)); float4 dn=sheet(S,p+wd*4.0); float drop=smoothstep(0.8,2.2,s.y-dn.y); float line=exp(-sq((s.x-s.y)/0.40)); float real=smoothstep(0.8,4.0,s.y-s.z); float4 au=A.sample(rs,(p-wd*3)/float2(LX,LZ)+0.5/n,level(0)); float w=max(0.0,au.z-1.05); O.write(float4(line*drop*real*min(1.6,w*1.5),0,0,0),g); }
static float streak(float2 q,float ph){ float a=gnoise(float2(q.x/LX-ph,q.y/LZ)*float2(46,300),int2(46,300),701),b=gnoise(float2(q.x/LX-ph,q.y/LZ)*float2(120,760),int2(120,760),702),c=gnoise(float2(q.x/LX*2-ph,q.y/LZ)*float2(34,150),int2(34,150),703); return max(0.0,0.30+0.75*a+0.45*b+0.50*c); }
static float gust(float2 p,float ph){ float a=gnoise(float2(p.x/LX-ph,p.y/LZ)*float2(9,8),int2(9,8),711),b=gnoise(float2(p.x/LX*2-ph,p.y/LZ)*float2(9,17),int2(9,17),712),c=gnoise(float2(p.x/LX-ph,p.y/LZ)*float2(26,24),int2(26,24),713); return smoothstep(-0.18,0.75,0.65*a+0.50*b+0.30*c+0.05); }
kernel void bakeWind(texture2d<float> B [[texture(0)]],texture2d<float> A [[texture(1)]],texture2d<float,access::write> O [[texture(2)]],texture2d<float> S [[texture(3)]],constant U& u [[buffer(0)]],uint2 g [[thread_position_in_grid]]){ float2 res=float2(O.get_width(),O.get_height()),p=(float2(g)+0.5)/res*float2(LX,LZ); float tx=LX/B.get_width(); float ph=u.time.x;
  float2 q=p; float s=0,sum=0,ws=0; for(int i=0;i<22;i++){ float ds=0.55*pow(1.135,float(i)); float2 uv=q/float2(LX,LZ); float4 a=A.sample(rs,uv,level(0)); q-=float2(cos(a.w),sin(a.w))*ds; s+=ds; float b=B.sample(rm,q/float2(LX,LZ),level(max(0.0,log2(ds/tx)))).x; float w=b*ds*exp(-s/13.0); sum+=w; ws+=w*s; }
  float4 a=A.sample(rs,p/float2(LX,LZ),level(0)); float2 k=p+a.xy; float G=gust(p,ph),st=streak(k,ph); float dist=sum>1e-6?ws/sum:0; float plume=sum*G*st; float creep=sq(max(0.0,a.z-1.05))*G*st*st*0.55;
  O.write(float4(plume,0.28+0.075*dist,creep,S.sample(rs,p/float2(LX,LZ)+0.5/float2(S.get_width(),S.get_height()),level(0)).w),g); }
// Mean of the sand layer's profile between two heights above its centre line, so long steps stay exact.
static float layer(float a,float b,float T,float Tb){ float ga=a>0?T*(1-exp(-a/T)):-Tb*(1-exp(a/Tb)),gb=b>0?T*(1-exp(-b/T)):-Tb*(1-exp(b/Tb)); return abs(b-a)>0.02?(gb-ga)/(b-a):exp(-abs(a)/(a>0?T:Tb)); }
struct Tx { texture2d<float> H,Z,K,GR,GG,GB,A,Rh,Rs,W,S; texture3d<float> V; };
static float erfa(float x){ float t=tanh(1.2025*x); return t; }
static float march(Tx T,float3 ro,float3 rd,float t,float tmax,float pix,float hmax,thread bool& hit,float xi,float phase,thread float& tau,thread float& tm){ // safe steps: sand never exceeds a slope of about 0.75
  float rh=length(rd.xz),k=1/(abs(rd.y)+0.80*rh)*(0.72+0.28*xi),tx=1600.0/T.H.get_width(),tp=t; hit=false; tau=0; tm=0; float pt=0,py=0,pd=0; float2 pc=0;
  for(int i=0;i<700;i++){ float3 p=ro+rd*t; if(p.y>hmax+4&&rd.y>=0) return tmax; float lod=clamp(log2(max(t*pix*0.8/tx,1.0)),0.0,6.0); float d=p.y-Hl(T.H,p.xz,lod); if(d<0.35&&t<450) d=p.y-Hc(T.H,p.xz); bool near=false; float cap=0; if(d<24&&t<2600){ float4 w=T.W.sample(rs,p.xz/float2(LX,LZ),level(0)); float2 c=float2(w.x,w.z); float ye=p.y-max(w.w,p.y-d); if(ye<10){ near=true; bool some=c.x+c.y+pc.x+pc.y>0.0015; xi=fract(xi+0.61803); cap=(some?0.8+0.45*abs(ye)+0.0025*t:1.8+0.6*abs(ye)+0.004*t)*(0.55+0.45*xi);
      if(some&&pt>0&&(min(abs(ye),abs(py))<5*w.y||ye*py<0)){ float n=1; if(t<900){ float3 h=ro+rd*mix(pt,t,xi); float2 m=float2(h.x-phase*LX,h.z); n=0.35+1.3*smoothstep(0.2,0.8,0.6*T.V.sample(rs,float3(m.x/LX*36,h.y*0.022,m.y/LZ*24),level(0)).x+0.4*T.V.sample(rs,float3(m.x/LX*110,h.y*0.07,m.y/LZ*74),level(0)).x); n=mix(n,1.0,smoothstep(400.0,900.0,t)); }
        float2 a=0.5*(c+pc); float dt=(a.x/w.y*layer(py,ye,w.y,w.y*0.7)*n+a.y/0.22*layer(max(pd,0.0),max(d,0.0),0.22,0.22))*(t-pt)*0.16; tm+=0.5*(t+pt)*dt; tau+=dt; } pt=t; py=ye; pd=d; pc=c; } else pt=0; }
    if(d<0.00012*t){ hit=true; break; } tp=t; float st=d*k+0.00015*t+0.002; if(near) st=min(st,cap); t+=st; if(t>tmax) return tmax; if(i==699&&rd.y<0) hit=true; }
  if(hit){ float a=tp,b=t; bool near=t<450; float lod=clamp(log2(max(t*pix*0.8/tx,1.0)),0.0,6.0); for(int i=0;i<7;i++){ float m=0.5*(a+b); float3 p=ro+rd*m; float hh=near?Hc(T.H,p.xz):Hl(T.H,p.xz,lod); if(p.y<hh) b=m; else a=m; } t=b; } return t; }
kernel void prepass(texture2d<float> H [[texture(0)]],texture2d<float,access::write> O [[texture(1)]],texture2d<float> S [[texture(2)]],constant U& u [[buffer(0)]],constant float4* cams [[buffer(1)]],uint2 g [[thread_position_in_grid]]){ // one wide cone per 8x8 block finds a safe starting distance
  float2 full=float2(u.dims.xy); float2 uv=(float2(g)*8+4)/full*2-1; uv.y=-uv.y; float3 ro=mix(cams[0].xyz,cams[1].xyz,0.5),R=mix(cams[2].xyz,cams[3].xyz,0.5),Up=mix(cams[4].xyz,cams[5].xyz,0.5),F=mix(cams[6].xyz,cams[7].xyz,0.5); float3 rd=normalize(F+R*uv.x*u.lens.x*u.lens.y+Up*uv.y*u.lens.x); float cone=2*u.lens.x/full.y*7.5; float rh=length(rd.xz),k=1/(abs(rd.y)+0.80*rh+cone); float t=0; if(ro.y>u.sun.w+6&&rd.y<0) t=max(0.0,(ro.y-u.sun.w-6)/(-rd.y+cone)*0.98);
  for(int i=0;i<200;i++){ float3 p=ro+rd*t; float r=t*cone*1.8+0.15; float hh=Hl(H,p.xz,0); if(t<2600) hh=max(hh,S.sample(rs,p.xz/float2(LX,LZ)+0.5/float2(S.get_width(),S.get_height()),level(0)).w)+4.0; float d=p.y-hh-r; if(p.y-r>u.sun.w&&rd.y>cone) { t=9e4; break; } if(d<0.02*t*cone*8+0.05) break; t+=d*k*0.9; if(t>16000) break; } O.write(float4(t*0.995-0.2),g); }

struct Hit{ float3 c; };
static float3 shade(Tx T,float3 p,float3 rd,float t,float pix,constant U& u,float xi){
  float fs=u.sand.w,fw=t*pix*fs; float tx=1600.0/T.H.get_width(); float3 N0=t<700?nrm(T.H,p.xz,max(tx*0.9,fw*0.7)):nrmL(T.H,p.xz,max(tx*1.5,t*pix*0.8),clamp(log2(max(t*pix*0.7/tx,1.0)),0.0,6.0)); float slope=length(N0.xz)/N0.y; float3 S=u.sun.xyz;
  // ripples: tile follows the wind, footprint is the true stretched pixel
  float2 w0=warp(T.A,p.xz); float e=1.5; float2 wxp=warp(T.A,p.xz+float2(e,0))-warp(T.A,p.xz-float2(e,0)),wzp=warp(T.A,p.xz+float2(0,e))-warp(T.A,p.xz-float2(0,e)); float2x2 J=float2x2(float2(1,0)+wxp/(2*e),float2(0,1)+wzp/(2*e)); // columns d(uv)/dx, d(uv)/dz
  float4 A=T.A.sample(rs,p.xz/float2(LX,LZ),level(0)); float nv=max(0.03,dot(N0,-rd)); float2 vh=normalize(rd.xz+1e-5),vr=float2(-vh.y,vh.x); float2 du=J*(vr*fw)/TILE,dv=J*(vh*fw/max(nv,0.05))/TILE; float2 uv=(p.xz+w0)/TILE;
  float keep=1-smoothstep(0.42,0.53,slope); float pat=0.62+0.50*smoothstep(-0.6,0.6,tn(p.xz,38,23,601)+0.4*tn(p.xz,120,72,602)); float amp=u.sand.x*keep*pat*mix(1.0,0.55,smoothstep(1.35,2.1,A.z));
  float4 rp=T.Rs.sample(ra,uv,gradient2d(du,dv)); float2 sl=rp.xy*amp; float2 var=max(rp.zw-rp.xy*rp.xy,0.0)*amp*amp; sl=transpose(J)*sl; var+=0.0020; // grains
  float tot=max(1e-6,(rp.z+rp.w)*amp*amp),far=clamp((var.x+var.y-0.004)/tot,0.0,1.0);
  // what faces the camera weighs more: slopes tilted towards the viewer dominate at grazing angles
  float2 sh=var*float2(rd.x,rd.z)/max(-rd.y+dot(N0.xz,-rd.xz)/N0.y*0+0.18,0.18); sl+=clamp(sh,-0.10,0.10)*0.8;
  float2 g0=-N0.xz/N0.y; float2 g1=g0+sl; float3 N=normalize(float3(-g1.x,1,-g1.y)); float3 nG=N;
  // sun on a surface whose unresolved slopes are spread normally: closed form
  float2 lh=normalize(S.xz); float tl=S.y/length(S.xz); float s1=sqrt(var.x*lh.x*lh.x+var.y*lh.y*lh.y); float cosb=1/sqrt(1+dot(g1,g1)); float a=tl-dot(g1,lh); float z=a/s1; float Phi=0.5+0.5*erfa(z*0.7071),phi=exp(-0.5*z*z)*0.39894; float nl=length(S.xz)*cosb*(a*Phi+s1*phi);
  float av=tl-dot(g0,lh); float G=1/(1+max(0.0,0.42*s1/max(av,0.02)-0.10)); // average ripple self-shadowing
  float vis=sunVis(T.Z,p.xz,u,0.004); // plus fine contact shadows
  if(vis>0.003&&t<900){ float hb=Hs(T.H,p.xz); float m=-1; for(int i=0;i<9;i++){ float d=tx*(1.2+1.0*i)*(1+0.18*i); m=max(m,(Hs(T.H,p.xz+lh*d)-hb-0.004)/d); } vis*=smoothstep(-1.0,1.0,(tl-m)/(u.sunE.w+0.05)); }
  float rshad=1; if(far<0.8&&vis>0.003&&amp>1e-4){ float l0=log2(max(length(du),1e-9)*4096); float lod=clamp(l0,0.0,9.0); float hb=T.Rh.sample(rm,uv,level(lod)).x*amp; float m=9; float2 dir=J*lh/TILE; for(int i=0;i<7;i++){ float d=0.012*pow(1.62,float(i)+xi*0.9); float hh=T.Rh.sample(rm,uv+dir*d,level(lod)).x*amp; m=min(m,(hb+av*d-hh)/(0.004+0.05*d)); } rshad=smoothstep(-0.9,0.7,m); }
  float sun=vis*mix(rshad,G,far);
  float3 alb=albedo(p.xz,slope); float hgt=T.Rh.sample(ra,uv,gradient2d(du,dv)).x; alb*=1+clamp(hgt*0.045*keep*pat,-0.10,0.12); // coarser, paler grains gather on ripple crests
  float g1f=1-smoothstep(0.15,0.6,fw/0.045); if(g1f>0) alb*=1+0.10*g1f*tn(p.xz,35000,21000,97); float g2f=1-smoothstep(0.15,0.6,fw/0.16); if(g2f>0) alb*=1+0.05*g2f*tn(p.xz,9800,5880,98);
  // rough, slightly back-lit diffuse (Oren-Nayar)
  float nvv=max(0.03,dot(nG,-rd)); float s2=0.32,Aon=1-0.5*s2/(s2+0.33),Bon=0.45*s2/(s2+0.09); float ss=dot(S,-rd)-nl*nvv; float tt=ss>0?max(nl,nvv):1.0; float on=max(0.0,Aon+Bon*ss/max(tt,0.12));
  float ao=1-0.16*(1-far)*clamp(-hgt*0.35,0.0,1.0)*keep; { float lv=log2(1.1/tx),o=0.55; float bl=0.25*(Hl(T.H,p.xz+float2(o,o),lv)+Hl(T.H,p.xz+float2(-o,o),lv)+Hl(T.H,p.xz+float2(o,-o),lv)+Hl(T.H,p.xz+float2(-o,-o),lv)); float cav=(t<700?Hs(T.H,p.xz):Hl(T.H,p.xz,clamp(log2(max(t*pix*0.7/tx,1.0)),0.0,6.0)))-bl; ao*=clamp(1+cav*1.15,0.72,1.10); } float3 amb=ambient(T.GR,T.GG,T.GB,p.xz,nG)*ao;
  float3 c=alb/PI*(u.sunE.xyz*nl*sun*on+amb);
  // quartz sheen towards the sun
  float3 hv=normalize(S-rd); float fr=0.035+0.965*pow(1-max(0.0,dot(hv,-rd)),5.0); float al2=0.13; float nh=max(0.0,dot(nG,hv)); float dd=al2/(PI*sq(nh*nh*(al2-1)+1)); c+=u.sunE.xyz*nl*sun*dd*fr*0.25/max(0.25,nl+nvv)*0.55;
  return c; }

static float3 radiance(Tx T,float3 ro,float3 rd,float t0,constant U& u,constant Atm& atm,float phase,float pix,float jit,float xi){
  float hmax=u.sun.w,tmax=15000,tau=0,tm=0; bool hit=false; float t=max(t0,0.0); if(t0<8e4){ if(ro.y>hmax+4&&rd.y<0) t=max(t,(ro.y-hmax-4)/-rd.y); if(ro.y>hmax+4&&rd.y>=0) t=tmax; else t=march(T,ro,rd,t,tmax,pix,hmax,hit,xi,phase,tau,tm); } else t=tmax;
  float3 c; float3 skyc=sky(T.K,float3(rd.x,max(rd.y,0.0),rd.z)); if(hit) c=shade(T,ro+rd*t,rd,t,pix,u,xi); else c=skyc;
  float mu=dot(rd,u.sun.xyz); float pD=phaseD(mu,atm),pR=phaseR(mu); float3 sD=atm.bD.xyz*atm.ssa.xyz/1000,eD=atm.bD.xyz/1000,sR=atm.bR.xyz/1000; float3 amb=u.amb.xyz; float ks=u.air.x; // sD etc. already include background dust
  float tEnd=hit?t:min(tmax,rd.y>1e-4?320.0/rd.y:tmax); float Ks=exp(-tau*u.time.w); tm=tau>1e-5?tm/tau:0; float3 Trs=1,Ls=0; float3 Tr=1,L=0; const int NS=NSTEP; float t1=6; float lr=log(tEnd/t1); float x0=0; for(int i=0;i<=NS;i++){ float x1=t1*exp(lr*float(i)/NS); float dt=x1-x0; float x=x0+dt*jit; x0=x1; float3 p=ro+rd*x; float hy=max(p.y,0.0);
    float zs=T.Z.sample(rs,T2(p.xz),level(0)).y; float vis=smoothstep(-0.6,0.6,(p.y-zs)/(0.4+0.004*x)); if(x>5000) vis=mix(vis,1.0,smoothstep(5000.0,9000.0,x));
    float n=1; if(x<3500){ float a=vn(T.V,(p.x-phase*LX)/LX*32,p.y*0.020,p.z/LZ*32),b=vn(T.V,(p.x-phase*LX)/LX*96+9.3,p.y*0.05+7.7,p.z/LZ*64+3.1); n=mix(0.35+1.5*smoothstep(0.25,0.80,0.65*a+0.35*b),1.0,smoothstep(1200.0,3500.0,x)); }
    float low=u.air.z*exp(-max(hy-6,0.0)/u.air.w)*n; float3 low3=low*float3(1,1.0,1.0); float bg=ks*exp(-hy/1000/atm.bD.w);
    float3 e=eD*bg+sR+low3; float3 st=exp(-e*dt); float3 src=((sD*bg+low3*atm.ssa.xyz)*pD+sR*pR)*u.sunE.xyz*vis+(sD*bg+sR+low3*atm.ssa.xyz)*amb; float3 T0=Tr,L0=L; L+=Tr*src*(1-st)/max(e,1e-9); Tr*=st; if(tm>x1-dt&&tm<=x1){ float f=(tm-x1+dt)/dt; Trs=mix(T0,Tr,f); Ls=mix(L0,L,f); } }
  float3 dust=0; if(Ks<0.999){ float3 p=ro+rd*tm; float zs=T.Z.sample(rs,T2(p.xz),level(0)).y; float v=smoothstep(-0.8,0.8,(p.y+0.4-zs)); dust=float3(0.93,0.74,0.57)*(u.sunE.xyz*v*(0.085+0.55*pD)+amb*0.95); dust=dust*Trs+Ls; }
  if(hit) return mix(dust,c*Tr+L,Ks); // sky already contains the background air along the same path
  float3 bgT=1; { float od=0; (void)od; } float3 lowOnly=0; (void)lowOnly; float lowOD=u.air.z*u.air.w/max(rd.y,0.012); lowOD=min(lowOD,u.air.z*tmax)*exp(-max(ro.y-6,0.0)/u.air.w); float k=exp(-lowOD); float3 far=(u.sunE.xyz*pD*atm.ssa.xyz+amb*atm.ssa.xyz); return mix(dust,skyc*k*bgT+far*(1-k),Ks); }

static float rinv(uint b){ return float(reverse_bits(b))*2.3283064365386963e-10; }
kernel void render(texture2d<float> H [[texture(0)]],texture2d<float> Z [[texture(1)]],texture2d<float> K [[texture(2)]],texture2d<float> GR [[texture(3)]],texture2d<float> GG [[texture(4)]],texture2d<float> GB [[texture(5)]],texture2d<float> A [[texture(6)]],texture2d<float> Rh [[texture(7)]],texture2d<float> Rs [[texture(8)]],texture3d<float> V [[texture(9)]],texture2d<float> P [[texture(10)]],texture2d<float> W [[texture(11)]],texture2d<float,access::write> O [[texture(12)]],texture2d<float> Sf [[texture(13)]],
   constant U& u [[buffer(0)]],constant float4* cams [[buffer(1)]],constant uint& y0 [[buffer(2)]],constant Atm& atm [[buffer(3)]],uint2 g [[thread_position_in_grid]]){ g.y+=y0; uint w=u.dims.x,h=u.dims.y,spp=u.dims.z; if(g.x>=w||g.y>=h) return; Tx T={H,Z,K,GR,GG,GB,A,Rh,Rs,W,Sf,V};
  uint seed=ihash(g.x*73856093U^ihash(g.y*19349663U^ihash(uint(u.time.z)*83492791U))); float r1=float(seed&0xffff)/65536,r2=float(seed>>16)/65536; float t0=9e9; int2 b=int2(g/8); for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++){ int2 q=clamp(b+int2(i,j),int2(0),int2(P.get_width()-1,P.get_height()-1)); t0=min(t0,P.read(uint2(q)).x); }
  uint bad=0; float3 acc=0; float ws=0,pix=2*u.lens.x/float(h); for(uint i=0;i<spp;i++){ float a=fract((i+0.5)/spp+r1/spp),c=fract(rinv(i)+r2); float2 o=float2(a,c)*2-1; o=sign(o)*(1-sqrt(max(0.0,1-abs(o))))*1.05; float2 uv=(float2(g)+0.5+o)/float2(w,h)*2-1; uv.y=-uv.y; float f=(float((i*5U+seed%spp)%spp)+0.5)/spp;
    float3 ro=mix(cams[0].xyz,cams[1].xyz,f),R=mix(cams[2].xyz,cams[3].xyz,f),Up=mix(cams[4].xyz,cams[5].xyz,f),F=mix(cams[6].xyz,cams[7].xyz,f); float3 rd=normalize(F+R*uv.x*u.lens.x*u.lens.y+Up*uv.y*u.lens.x);
    float3 q=radiance(T,ro,rd,t0,u,atm,u.time.x+u.time.y*f,pix,fract(rinv(i*7U+3U)+r2+0.5*r1),fract(float(i)*0.61803+r1)); uint3 bx=(as_type<uint3>(q)>>23)&255U; if(any(bx==255U)){ bad++; continue; } float k=1/(1+max(q.r,max(q.g,q.b))*0.3); acc+=q*k; ws+=k; } if(u.dims.w>0&&bad>0){ O.write(float4(5,0,5,1),g); return; } O.write(float4(acc/max(ws,1e-4),1),g); }

// ------------------------------------------------------------------ camera and film
kernel void downsample(texture2d<float> I [[texture(0)]],texture2d<float,access::write> O [[texture(1)]],uint2 g [[thread_position_in_grid]]){ constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear); float2 px=1.0/float2(I.get_width(),I.get_height()),uv=(float2(g)+0.5)/float2(O.get_width(),O.get_height()); float3 c=I.sample(s,uv).rgb*0.25; for(int k=0;k<4;k++){ float2 o=float2(k&1,k>>1)*2-1; c+=I.sample(s,uv+o*px).rgb*0.125; c+=I.sample(s,uv+(k<2?float2(k*4-2,0):float2(0,k*4-10))*px).rgb*0.0625; } O.write(float4(c,1),g); }
kernel void upsample(texture2d<float> Lo [[texture(0)]],texture2d<float> Hi [[texture(1)]],texture2d<float,access::write> O [[texture(2)]],uint2 g [[thread_position_in_grid]]){ constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear); float2 px=1.0/float2(Lo.get_width(),Lo.get_height()),uv=(float2(g)+0.5)/float2(O.get_width(),O.get_height()); float3 c=0; float w=0; for(int y=-1;y<=1;y++)for(int x=-1;x<=1;x++){ float k=(2-abs(x))*(2-abs(y)); c+=k*Lo.sample(s,uv+float2(x,y)*px).rgb; w+=k; } O.write(float4(mix(Hi.read(g).rgb,c/w,0.62),1),g); }
static float3 film(float3 x){ const float3x3 In=float3x3(float3(0.90,0.05,0.05),float3(0.08,0.86,0.10),float3(0.02,0.09,0.85)); x=In*max(x,0.0); float3 l=log2(max(x,1e-6)/0.18); // stops around middle grey
  float3 y=0.18*exp2(l*1.33); y=y*(1+y/ (6.5*6.5))/(1+y*0.78); float lum=dot(y,float3(0.23,0.69,0.08)); return max(0.0,lum+(y-lum)*0.86); }
static float3 oetf(float3 c){ return select(1.055*pow(max(c,1e-6),1/2.4)-0.055,c*12.92,c<0.0031308); }
kernel void grade(texture2d<float> I [[texture(0)]],texture2d<float> B [[texture(1)]],texture2d<float,access::write> O [[texture(2)]],constant U& u [[buffer(0)]],uint2 g [[thread_position_in_grid]]){ constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear); float2 uv=(float2(g)+0.5)/float2(O.get_width(),O.get_height()); float3 c=mix(I.read(g).rgb,B.sample(s,uv).rgb,0.06); float2 q=(uv-0.5)*float2(u.lens.y,1)*2*u.lens.x; float cs=1/(1+dot(q,q)); c*=mix(1.0,cs*cs,u.lens.w); c=film(c*u.lens.z); O.write(float4(oetf(clamp(c,0.0,1.0)),1),g); }
kernel void toYUV(texture2d<float> I [[texture(0)]],texture2d<float,access::write> Y [[texture(1)]],texture2d<float,access::write> C [[texture(2)]],uint2 g [[thread_position_in_grid]]){ uint W=I.get_width(),Hh=I.get_height();
  for(uint k=0;k<4;k++){ uint2 q=g*2+uint2(k&1,k>>1); if(q.x>=W||q.y>=Hh) continue; float3 c=I.read(q).rgb; float y=dot(c,float3(0.2126,0.7152,0.0722)); float d=h2(int2(q),5)+h2(int2(q),6)-1; Y.write(float4(floor(64+876*y+d*0.55+0.5)*64/65535.0),q); }
  float3 c=0; float w=0; for(int y=0;y<2;y++)for(int x=-1;x<=1;x++){ int2 q=clamp(int2(g*2)+int2(x,y),int2(0),int2(W-1,Hh-1)); float k=x==0?2:1; c+=k*I.read(uint2(q)).rgb; w+=k; } c/=w; float y=dot(c,float3(0.2126,0.7152,0.0722)); float cb=(c.b-y)/1.8556,cr=(c.r-y)/1.5748; C.write(float4(floor(512+896*cb+(h2(int2(g),7)-0.5)*0.8+0.5)*64/65535.0,floor(512+896*cr+(h2(int2(g),8)-0.5)*0.8+0.5)*64/65535.0,0,0),g); }
