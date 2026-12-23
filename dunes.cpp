// Continuum dune model on a torus: linearised wind shear over the terrain, separation bubbles behind crests,
// saturating sand flux, and avalanches at the angle of repose. Refined from 1 m to 0.5 m cells.
#include <Accelerate/Accelerate.h>
#include <dispatch/dispatch.h>
#include <vector>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <functional>
#include <string>
#include <map>
using namespace std;
const double LX=1600,LZ=960;
static void par(size_t n,const function<void(size_t)>&f){ static const size_t T=getenv("CORES")?atoi(getenv("CORES")):12; if(n==0)return; __block atomic<size_t> q(0); atomic<size_t>*Q=&q; size_t ch=max<size_t>(1,n/(T*6)); // capped at 12 workers
  dispatch_apply(min(T,n),dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t){ for(;;){ size_t a=Q->fetch_add(ch); if(a>=n)return; for(size_t k=a;k<min(n,a+ch);k++) f(k); } }); }
struct FFT{ int nx,nz; vDSP_DFT_Setup fx,bx,fz,bz; vector<float> tr,ti;
  FFT(int x,int z):nx(x),nz(z),tr(size_t(x)*z),ti(size_t(x)*z){ fx=vDSP_DFT_zop_CreateSetup(0,x,vDSP_DFT_FORWARD); bx=vDSP_DFT_zop_CreateSetup(0,x,vDSP_DFT_INVERSE); fz=vDSP_DFT_zop_CreateSetup(0,z,vDSP_DFT_FORWARD); bz=vDSP_DFT_zop_CreateSetup(0,z,vDSP_DFT_INVERSE); if(!fx||!bx||!fz||!bz){fprintf(stderr,"fft size\n");exit(1);} }
  void go(vector<float>&r,vector<float>&i,bool inv){ auto X=inv?bx:fx,Z=inv?bz:fz; float*R=r.data(),*I=i.data(),*P=tr.data(),*Q=ti.data(); int nx=this->nx,nz=this->nz;
    par(nz,[=](size_t z){ vDSP_DFT_Execute(X,R+z*nx,I+z*nx,P+z*nx,Q+z*nx); });
    const int B=16; par((nx+B-1)/B,[=](size_t b){ vector<float> a(nz),c(nz),d(nz),e(nz); for(int x=b*B;x<min<int>(nx,(b+1)*B);x++){ for(int z=0;z<nz;z++){a[z]=P[size_t(z)*nx+x];c[z]=Q[size_t(z)*nx+x];} vDSP_DFT_Execute(Z,a.data(),c.data(),d.data(),e.data()); for(int z=0;z<nz;z++){R[size_t(z)*nx+x]=d[z];I[size_t(z)*nx+x]=e[z];} } });
    if(inv){ float s=1.f/(float(nx)*nz); par(nz,[=](size_t z){ vDSP_vsmul(R+z*nx,1,&s,R+z*nx,1,nx); vDSP_vsmul(I+z*nx,1,&s,I+z*nx,1,nx); }); } } };
struct Sim{ int nx,nz; float dx,dz; vector<float> h,e,dp,dt_,sep; FFT f; vector<float> r,i,qx,qz;
  Sim(int x,int z):nx(x),nz(z),dx(LX/x),dz(LZ/z),h(size_t(x)*z),e(h.size()),dp(h.size()),dt_(h.size()),sep(h.size()),f(x,z),r(h.size()),i(h.size()),qx(h.size()),qz(h.size()){}
  inline int wx(int a)const{ a%=nx; return a<0?a+nx:a; } inline int wz(int a)const{ a%=nz; return a<0?a+nz:a; }
  float bil(const vector<float>&g,float x,float z)const{ x/=dx; z/=dz; int a=(int)floorf(x),b=(int)floorf(z); float u=x-a,v=z-b; int a0=wx(a),a1=wx(a+1); size_t b0=size_t(wz(b))*nx,b1=size_t(wz(b+1))*nx; return (g[b0+a0]*(1-u)+g[b0+a1]*u)*(1-v)+(g[b1+a0]*(1-u)+g[b1+a1]*u)*v; }
  void wind(float th,float A,float B,float sig,float ls,float st){ float c=cosf(th),s=sinf(th);
    // envelope: streamline leaves a sharp brink level and reattaches several heights downwind
    par(nz,[&](size_t z){ for(int x=0;x<nx;x++){ size_t k=z*nx+x; float h0=h[k],m=h0; float px=x*dx,pz=z*dz; for(float d=dx;d<170;d+=(d<20?dx:(d<60?2*dx:4*dx))){ float v=bil(h,px-c*d,pz-s*d)-0.30f*d*d/(d+17.f); if(v>m)m=v; } e[k]=m; sep[k]=m-h0; } });
    r=e; fill(i.begin(),i.end(),0.f); f.go(r,i,false);
    par(nz,[&](size_t z){ float kz=2*M_PI/LZ*(int(z)<=nz/2?int(z):int(z)-nz); for(int x=0;x<nx;x++){ float kx=2*M_PI/LX*(x<=nx/2?x:x-nx); size_t k=z*nx+x; float K=sqrtf(kx*kx+kz*kz); if(K<1e-9f){r[k]=i[k]=0;continue;} float a=kx*c+kz*s,p=-kx*s+kz*c; float g=exp(-0.5f*K*K*sig*sig); float R=r[k]*g,I=i[k]*g;
        float f1=a*a/K, sg=a>0?1:-1; float dr=f1*(A*R-B*sg*I), di=f1*(A*I+B*sg*R); float f2=a*p/K*A*0.55f; float tr=f2*R,ti=f2*I; r[k]=dr-ti; i[k]=di+tr; } });
    f.go(r,i,true); dp=r; dt_=i;
    par(nz,[&](size_t z){ for(int x=0;x<nx;x++){ size_t k=z*nx+x; float a=max(0.f,1+dp[k]),b=dt_[k]; float m=sqrtf(a*a+b*b); float qs=max(0.f,m-st)/(1-st)*sqrtf(m); float o=(sep[k]-0.03f)/0.22f; o=1-max(0.f,min(1.f,o)); qs*=o*o*(3-2*o); float ux=(a*c-b*s)/max(m,1e-4f),uz=(a*s+b*c)/max(m,1e-4f);
        r[k]=qs*ux; i[k]=qs*uz; } });
    f.go(r,i,false);
    par(nz,[&](size_t z){ float kz=2*M_PI/LZ*(int(z)<=nz/2?int(z):int(z)-nz); for(int x=0;x<nx;x++){ float kx=2*M_PI/LX*(x<=nx/2?x:x-nx); size_t k=z*nx+x; float t=(kx*c+kz*s)*ls; float d=1/(1+t*t); float R=r[k],I=i[k]; r[k]=(R+t*I)*d; i[k]=(I-t*R)*d; } });
    f.go(r,i,true); qx=r; qz=i; }
  float step(float cfl,float gam){ // conservative update
    float vm=0; vector<float> vz(nz,0); par(nz,[&](size_t z){ float m=0; for(int x=0;x<nx;x++){ size_t k=z*nx+x; m=max(m,fabsf(qx[k])+fabsf(qz[k])); } vz[z]=m; }); for(float v:vz)vm=max(vm,v);
    float dt=cfl*dx; vector<float>&o=r; par(nz,[&](size_t z){ size_t a=z*nx,u=size_t(wz(z+1))*nx,d=size_t(wz(int(z)-1))*nx; for(int x=0;x<nx;x++){ int E=wx(x+1),W=wx(x-1); float hc=h[a+x];
        auto fx=[&](size_t p,size_t q){ float m=0.5f*(fabsf(qx[p])+fabsf(qx[q])+fabsf(qz[p])+fabsf(qz[q])); return 0.5f*(qx[p]+qx[q])-gam*m*(h[q]-h[p])/dx; }; auto fz=[&](size_t p,size_t q){ float m=0.5f*(fabsf(qx[p])+fabsf(qx[q])+fabsf(qz[p])+fabsf(qz[q])); return 0.5f*(qz[p]+qz[q])-gam*m*(h[q]-h[p])/dz; };
        o[a+x]=hc-dt*((fx(a+x,a+E)-fx(a+W,a+x))/dx+(fz(a+x,u+x)-fz(d+x,a+x))/dz); } }); h.swap(o); return dt*vm; }
  void avalanche(int its,float rep){ vector<float>&o=r; vector<float>&gx=i; vector<float>&gz=dt_; vector<float> keep=dt_; for(int n=0;n<its;n++){
      par(nz,[&](size_t z){ size_t a=z*nx,u=size_t(wz(z+1))*nx,d=size_t(wz(int(z)-1))*nx; for(int x=0;x<nx;x++){ int E=wx(x+1),W=wx(x-1); (void)W; // face-centred slope, isotropic
          float sx=(h[a+E]-h[a+x])/dx, tx=0.25f*(h[u+E]+h[u+x]-h[d+E]-h[d+x])/dz, sz=(h[u+x]-h[a+x])/dz, tz=0.25f*(h[u+E]+h[a+E]-h[u+W]-h[a+W])/dx; float m1=sqrtf(sx*sx+tx*tx),m2=sqrtf(sz*sz+tz*tz);
          gx[a+x]=m1>rep?-sx*(1-rep/m1):0; gz[a+x]=m2>rep?-sz*(1-rep/m2):0; } });
      par(nz,[&](size_t z){ size_t a=z*nx,d=size_t(wz(int(z)-1))*nx; for(int x=0;x<nx;x++){ int W=wx(x-1); o[a+x]=h[a+x]-0.20f*dx*((gx[a+x]-gx[a+W])+(gz[a+x]-gz[d+x])*dx/dz); } }); h.swap(o); } dt_=keep; }
  void blur(float sig){ r=h; fill(i.begin(),i.end(),0.f); f.go(r,i,false); par(nz,[&](size_t z){ float kz=2*M_PI/LZ*(int(z)<=nz/2?int(z):int(z)-nz); for(int x=0;x<nx;x++){ float kx=2*M_PI/LX*(x<=nx/2?x:x-nx); size_t k=z*nx+x; float g=expf(-0.5f*(kx*kx+kz*kz)*sig*sig); r[k]*=g;i[k]*=g; } }); f.go(r,i,true); h=r; }
  void pgm(const char*p){ FILE*f=fopen(p,"wb"); fprintf(f,"P5\n%d %d\n255\n",nx,nz); vector<unsigned char> o(h.size()); par(nz,[&](size_t q){ int z=nz-1-int(q); for(int x=0;x<nx;x++){ float gx=(h[size_t(z)*nx+wx(x+1)]-h[size_t(z)*nx+wx(x-1)])/(2*dx),gz=(h[size_t(wz(z+1))*nx+x]-h[size_t(wz(z-1))*nx+x])/(2*dz); float l=(gx*0.62f-gz*0.40f+0.42f)/sqrtf(1+gx*gx+gz*gz); o[q*nx+x]=(unsigned char)max(0.f,min(255.f,l*235)); } }); fwrite(o.data(),1,o.size(),f); fclose(f); }
  void stats(const char*n){ float a=1e9,b=-1e9; double m=0,sl=0,ss=0; for(float v:h){a=min(a,v);b=max(b,v);m+=v;} for(int z=0;z<nz;z++)for(int x=0;x<nx;x++){ float gx=(h[size_t(z)*nx+wx(x+1)]-h[size_t(z)*nx+x])/dx,gz=(h[size_t(wz(z+1))*nx+x]-h[size_t(z)*nx+x])/dz; float g=sqrtf(gx*gx+gz*gz); if(g>0.58f)sl++; ss=max(ss,(double)g); } fprintf(stderr,"%s min %.1f max %.1f mean %.1f slip %.1f%% maxslope %.2f\n",n,a,b,m/h.size(),100*sl/h.size(),ss); } };
int main(int c,char**v){ map<string,string> a; for(int k=1;k+1<c;k+=2)a[v[k]]=v[k+1]; auto D=[&](const char*k,double d){ return a.count(k)?atof(a[k].c_str()):d; };
  Sim s(1536,960); string in=a["--in"];
  if(in=="noise"){ uint64_t q=0x9E3779B97F4A7C15ull^uint64_t(D("--seed",1)*2654435761.0); for(float&x:s.h){ q^=q<<13;q^=q>>7;q^=q<<17; x=(float)((q>>40)/16777216.0); } s.blur(D("--isig",14)); double m=0,w=0; for(float x:s.h)m+=x; m/=s.h.size(); for(float x:s.h)w+=(x-m)*(x-m); w=sqrt(w/s.h.size()); for(float&x:s.h)x=D("--depth",18)+(x-m)/w*D("--iamp",3); }
  else { vector<float> w(3200*1920); FILE*f=fopen(in.c_str(),"rb"); if(!f||fread(w.data(),4,w.size(),f)!=w.size()){fprintf(stderr,"input\n");return 1;} fclose(f);
    // old field had the wind toward -x: mirror so it blows toward +x here
    for(int z=0;z<960;z++)for(int x=0;x<1536;x++){ float t=0; for(int j=0;j<2;j++)for(int k=0;k<2;k++){ float fx=(x+0.25f+0.5f*k)/1536*3200; int i0=3199-int(fx); t+=w[size_t(z*2+j)*3200+i0]; } s.h[size_t(z)*1536+x]=t/4*D("--hs",1); } s.blur(D("--isig",3)); }
  if(a.count("--namp")){ Sim g(1536,960); uint64_t q=0xD1B54A32D192ED03ull^uint64_t(D("--seed",1)*2654435761.0); for(float&x:g.h){ q^=q<<13;q^=q>>7;q^=q<<17; x=(float)((q>>40)/16777216.0); } g.blur(D("--nsig",16)); double m=0,w=0; for(float x:g.h)m+=x; m/=g.h.size(); for(float x:g.h)w+=(x-m)*(x-m); w=sqrt(w/g.h.size()); for(size_t k=0;k<s.h.size();k++) s.h[k]+=(g.h[k]-m)/w*D("--namp",2); }
  if(in=="noise"||a.count("--namp")){ float mn=1e9; for(float x:s.h)mn=min(mn,x); for(float&x:s.h)x+=max(0.f,1.f-mn); }
  s.stats("start"); float th0=D("--dir",8)*M_PI/180,sp=D("--spread",28)*M_PI/180; int N=D("--steps",1500),per=D("--per",240); float A=D("--A",3.6),B=D("--B",1.5),ls=D("--ls",2.2),st=D("--st",0.35),cfl=D("--cfl",0.10),gam=D("--gam",0.9),sig=D("--sig",1.6),rep=0.655f; double tt=0;
  for(int n=0;n<N;n++){ int ph=n%per; bool last=n>=N-int(D("--settle",250)); float th=last?th0:(ph<per*D("--mix",0.6)?th0+sp*0.8f:th0-sp); s.wind(th,A,B,sig,ls,st); s.step(cfl,gam); s.avalanche(14,rep); tt+=cfl*s.dx; if(n%250==249) s.stats(("step "+to_string(n+1)).c_str()); }
  s.avalanche(60,rep); if(a.count("--pgm")) s.pgm((a["--pgm"]+"_1m.pgm").c_str());
  // refine
  Sim t(3072,1920); { auto cr=[](float a,float b,float c,float d,float t){ return b+0.5f*t*(c-a+t*(2*a-5*b+4*c-d+t*(3*(b-c)+d-a))); }; par(t.nz,[&](size_t z){ for(int x=0;x<t.nx;x++){ float fx=(x)/2.f,fz=(z)/2.f; int ix=int(fx),iz=int(fz); float r[4]; for(int j=0;j<4;j++){ size_t k=size_t(s.wz(iz-1+j))*s.nx; r[j]=cr(s.h[k+s.wx(ix-1)],s.h[k+s.wx(ix)],s.h[k+s.wx(ix+1)],s.h[k+s.wx(ix+2)],fx-ix); } t.h[z*t.nx+x]=cr(r[0],r[1],r[2],r[3],fz-iz); } }); }
  int M=D("--fine",160); for(int n=0;n<M;n++){ t.wind(th0,A,B,sig*0.7,ls,st); t.step(cfl,gam); t.avalanche(20,rep); if(n%80==79) t.stats(("fine "+to_string(n+1)).c_str()); }
  t.avalanche(120,rep); t.wind(th0,A,B,sig*0.7,ls,st); t.stats("final"); if(a.count("--pgm")) t.pgm((a["--pgm"]+".pgm").c_str());
  FILE*f=fopen(a["--out"].c_str(),"wb"); vector<float> o(t.h.size()*4); for(size_t k=0;k<t.h.size();k++){ o[k*4]=t.h[k]; o[k*4+1]=t.sep[k]; o[k*4+2]=t.dp[k]; o[k*4+3]=t.dt_[k]; } fwrite(o.data(),4,o.size(),f); fclose(f); }
