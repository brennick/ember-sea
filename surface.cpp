// Turns the simulated dune field into three smooth sheets whose intersection gives razor-sharp brinks:
//   height = max( min(windward sheet, slip-face sheet), ground sheet at the toe )
// and works out how the wind bends over the dunes, so ripples can follow it.
#include <Accelerate/Accelerate.h>
#include <dispatch/dispatch.h>
#include <vector>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <functional>
using namespace std;
static void par(size_t n,const function<void(size_t)>&f){ static const size_t T=getenv("CORES")?atoi(getenv("CORES")):12; __block atomic<size_t> q(0); atomic<size_t>*Q=&q; size_t ch=max<size_t>(1,n/(T*6)); dispatch_apply(min(T,n),dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t){ for(;;){ size_t a=Q->fetch_add(ch); if(a>=n)return; for(size_t k=a;k<min(n,a+ch);k++) f(k); } }); }
const int NX=3072,NZ=1920; const float LX=1600,LZ=960,DX=LX/NX,DZ=LZ/NZ; typedef vector<float> V;
inline int wx(int a){ a%=NX; return a<0?a+NX:a; } inline int wz(int a){ a%=NZ; return a<0?a+NZ:a; } inline size_t id(int x,int z){ return size_t(wz(z))*NX+wx(x); }
struct FFT{ vDSP_DFT_Setup s[4]; V a,b; FFT():a(size_t(NX)*NZ),b(size_t(NX)*NZ){ s[0]=vDSP_DFT_zop_CreateSetup(0,NX,vDSP_DFT_FORWARD); s[1]=vDSP_DFT_zop_CreateSetup(0,NX,vDSP_DFT_INVERSE); s[2]=vDSP_DFT_zop_CreateSetup(0,NZ,vDSP_DFT_FORWARD); s[3]=vDSP_DFT_zop_CreateSetup(0,NZ,vDSP_DFT_INVERSE); }
  void go(V&r,V&i,bool inv){ par(NZ,[&](size_t z){ vDSP_DFT_Execute(s[inv],&r[z*NX],&i[z*NX],&a[z*NX],&b[z*NX]); }); par(NX/16,[&](size_t q){ V p(NZ),c(NZ),d(NZ),e(NZ); for(int x=q*16;x<int(q+1)*16;x++){ for(int z=0;z<NZ;z++){p[z]=a[size_t(z)*NX+x];c[z]=b[size_t(z)*NX+x];} vDSP_DFT_Execute(s[2+inv],p.data(),c.data(),d.data(),e.data()); for(int z=0;z<NZ;z++){r[size_t(z)*NX+x]=d[z];i[size_t(z)*NX+x]=e[z];} } }); if(inv){ float k=1.f/(float(NX)*NZ); for(float&v:r)v*=k; for(float&v:i)v*=k; } }
  template<class F> void filt(V&r,V&i,F f){ go(r,i,false); par(NZ,[&](size_t z){ float kz=2*M_PI/LZ*(int(z)<=NZ/2?int(z):int(z)-NZ); for(int x=0;x<NX;x++){ float kx=2*M_PI/LX*(x<=NX/2?x:x-NX); f(kx,kz,r[z*NX+x],i[z*NX+x]); } }); go(r,i,true); }
  void blur(V&g,float sg){ V i(g.size(),0.f); filt(g,i,[=](float kx,float kz,float&a,float&b){ float m=expf(-0.5f*(kx*kx+kz*kz)*sg*sg); a*=m;b*=m; }); } };
int main(int c,char**v){ size_t N=size_t(NX)*NZ; V in(N*4); FILE*f=fopen(v[1],"rb"); if(!f||fread(in.data(),4,in.size(),f)!=in.size()) return 1; fclose(f); float ss=c>3?atof(v[3]):2.0f, sl=c>4?atof(v[4]):1.2f, vs=c>5?atof(v[5]):1.0f; FFT F;
  V h(N),sep(N),dp(N),dt(N); for(size_t k=0;k<N;k++){ h[k]=in[k*4]*vs; sep[k]=in[k*4+1]*vs; dp[k]=in[k*4+2]; dt[k]=in[k*4+3]; }
  // slip faces: steep, continuous, at least a couple of metres across
  V m(N); par(NZ,[&](size_t z){ for(int x=0;x<NX;x++){ float gx=(h[id(x+1,z)]-h[id(x-1,z)])/(2*DX),gz=(h[id(x,z+1)]-h[id(x,int(z)-1)])/(2*DZ); m[z*NX+x]=(gx*gx+gz*gz)>0.55f*0.55f*vs*vs?1:0; } }); F.blur(m,0.55f); vector<unsigned char> sf(N); size_t ns=0; for(size_t k=0;k<N;k++) sf[k]=m[k]>0.5f;
  // cut away thin scratches: keep only what survives shrinking and regrowing by about 2 m
  { auto grow=[&](vector<unsigned char>&a,float R,bool dil){ vector<unsigned char> o(N); int n=ceil(R/DX); par(NZ,[&](size_t z){ for(int x=0;x<NX;x++){ bool v=!dil; for(int j=-n;j<=n&&v!=dil;j++)for(int i=-n;i<=n;i++) if((i*i+j*j)*DX*DX<=R*R&&bool(a[id(x+i,int(z)+j)])==dil){ v=dil; break; } o[z*NX+x]=v; } }); a.swap(o); };
    vector<unsigned char> e=sf; grow(e,2.1f,false); grow(e,2.8f,true); for(size_t k=0;k<N;k++) sf[k]=sf[k]&&e[k]; }
  // drop slip faces lower than a couple of metres (they leave ghost edges), and fill pinholes in the big ones
  { vector<int> seen(N,0); vector<size_t> st,all; for(size_t k=0;k<N;k++) if(!seen[k]){ unsigned char t=sf[k]; st.assign(1,k); all.clear(); seen[k]=1; float a=1e9,b=-1e9; while(!st.empty()){ size_t q=st.back(); st.pop_back(); all.push_back(q); a=min(a,h[q]); b=max(b,h[q]); int x=q%NX,z=q/NX; for(size_t w:{id(x+1,z),id(x-1,z),id(x,z+1),id(x,z-1)}) if(!seen[w]&&sf[w]==t){ seen[w]=1; st.push_back(w); } }
      if(t&&b-a<4.5f*vs) for(size_t q:all) sf[q]=0; if(!t&&all.size()*DX*DZ<40) for(size_t q:all) sf[q]=1; } }
  for(size_t k=0;k<N;k++) ns+=sf[k];
  // The simulated crest and toe are slightly rounded, so cells close to them belong to neither face.
  // Each face is fitted from clean cells only and extended until the two meet.
  auto grown=[&](const vector<unsigned char>&a,float R){ vector<unsigned char> o(N); int n=ceil(R/DX); par(NZ,[&](size_t z){ for(int x=0;x<NX;x++){ bool v=false; for(int j=-n;j<=n&&!v;j++)for(int i=-n;i<=n;i++) if((i*i+j*j)*DX*DX<=R*R&&a[id(x+i,int(z)+j)]){ v=true; break; } o[z*NX+x]=v; } }); return o; };
  vector<unsigned char> wide=grown(sf,1.7f),inv(N),cl(N); for(size_t k=0;k<N;k++) inv[k]=!sf[k]; inv=grown(inv,0.8f); for(size_t k=0;k<N;k++) cl[k]=!wide[k]?0:!inv[k]?1:2; // 0 open slope, 1 slip face, 2 neither
  V Up(N),L(N),Dn(N),vu(N,0.f),vl(N,0.f),vd(N,0.f); vector<unsigned char> tag(N,3); V off(N,0.f); const float R=7.0f; int rx=int(R/DX),rz=int(R/DZ);
  par(NZ,[&](size_t z0){ int z=z0; struct A{ double w=0,x=0,z=0,xx=0,xz=0,zz=0,h=0,hx=0,hz=0,sx=0,sz=0; void add(double q,double X,double Z,double H){ w+=q;x+=q*X;z+=q*Z;xx+=q*X*X;xz+=q*X*Z;zz+=q*Z*Z;h+=q*H;hx+=q*H*X;hz+=q*H*Z; }
      bool fit(double reg,float&o){ if(w<2e-3) return false; double mx=x/w,mz=z/w,mh=h/w,a=xx/w-mx*mx+reg,b=xz/w-mx*mz,d=zz/w-mz*mz+reg,p=hx/w-mx*mh,q=hz/w-mz*mh,D=a*d-b*b; sx=(p*d-q*b)/D; sz=(a*q-b*p)/D; o=mh-sx*mx-sz*mz; return true; } };
    for(int x=0;x<NX;x++){ size_t k=id(x,z); int c=cl[k]; A slip,own,up,dn; float o=h[k],l=0,u=0,d=0,dm=99; bool near1=false; for(int j=-rz;j<=rz&&!near1;j+=2)for(int i=-rx;i<=rx;i+=2) if(cl[id(x+i,z+j)]==1){near1=true;break;}
      if(near1){ float sg=c==1?sl:2.0f; for(int j=-rz;j<=rz;j++)for(int i=-rx;i<=rx;i++){ size_t q=id(x+i,z+j); if(cl[q]!=1) continue; float X=i*DX,Z=j*DZ,d2=X*X+Z*Z; if(d2>R*R) continue; dm=min(dm,sqrtf(d2)); slip.add(expf(-0.5f*d2/(sg*sg)),X,Z,h[q]); } near1=slip.fit(0.03,l); }
      if(!near1){ int ro=min(rx,int(ceil(2.5f*ss/DX))); for(int j=-ro;j<=ro;j++)for(int i=-ro;i<=ro;i++){ float X=i*DX,Z=j*DZ; size_t q=id(x+i,z+j); if(cl[q]==0&&X*X+Z*Z<=R*R) own.add(expf(-0.5f*(X*X+Z*Z)/(ss*ss*0.7225f)),X,Z,h[q]); } own.fit(0.02,o); Up[k]=Dn[k]=o; L[k]=o+3.5f; vu[k]=vd[k]=1; continue; }
      double cx=slip.x/slip.w,cz=slip.z/slip.w; auto side=[&](double X,double Z){ return (X-cx)*slip.sx+(Z-cz)*slip.sz>0; }; bool me=side(0,0); float sg=ss*0.85f; tag[k]=c==0?(me?1:2):0; { float t=max(0.f,min(1.f,(5.5f-dm)/3.f)); off[k]=t*t*(3-2*t); }
      for(int j=-rz;j<=rz;j++)for(int i=-rx;i<=rx;i++){ size_t q=id(x+i,z+j); if(cl[q]!=0) continue; float X=i*DX,Z=j*DZ,d2=X*X+Z*Z; if(d2>R*R) continue; if(c==0){ bool cut=false; if(d2>1) for(int a=1;a<8&&!cut;a++) cut=sf[id(x+int(lroundf(i*a/8.f)),z+int(lroundf(j*a/8.f)))]; if(!cut) own.add(expf(-0.5f*d2/(sg*sg)),X,Z,h[q]); } else (side(X,Z)?up:dn).add(expf(-0.5f*d2/(sg*sg)),X,Z,h[q]); }
      if(c==0){ own.fit(0.02,o); me=l>o; tag[k]=dm>5.5f?3:me?1:2; }
      L[k]=l; vl[k]=1; bool hu=up.fit(0.05,u),hd=dn.fit(0.05,d);
      if(c==0){ Up[k]=Dn[k]=o; (me?vu:vd)[k]=1; }
      else { float hi=max(l,h[k])+3.5f,lo=min(l,h[k])-3.5f; if(hu){ Up[k]=min(u,hi+2); vu[k]=1; } else Up[k]=hi; if(hd){ Dn[k]=max(d,lo-2); vd[k]=1; } else Dn[k]=lo; if(!me&&hd&&!hu) Up[k]=hi; } } });
  // smooth each sheet on its own: the line where they cross gets cleaner but stays perfectly sharp
  auto tidy=[&](V&s,V&w,float sg){ V a(N),b=w; for(size_t k=0;k<N;k++) a[k]=s[k]*w[k]; F.blur(a,sg); F.blur(b,sg); for(size_t k=0;k<N;k++) if(cl[k]&&w[k]>0&&b[k]>0.05f) s[k]=a[k]/b[k]; }; tidy(Up,vu,1.5f); tidy(L,vl,1.3f); tidy(Dn,vd,1.5f);
  for(size_t k=0;k<N;k++){ if(tag[k]==1){ Dn[k]=Up[k]-off[k]; L[k]=max(L[k],Up[k]); } else if(tag[k]==2) Up[k]=Dn[k]+off[k]; else if(tag[k]==3) Dn[k]=Up[k]; }
  // where three faces meet the two-sheet fit can miss; ease those spots back to the simulated height
  { vector<unsigned char> bad(N); for(size_t k=0;k<N;k++) bad[k]=fabsf(max(min(Up[k],L[k]),Dn[k])-h[k])>0.42f; bad=grown(bad,2.6f); V w(N); for(size_t k=0;k<N;k++) w[k]=bad[k]; F.blur(w,1.0f); V hs=h; F.blur(hs,0.9f); for(size_t k=0;k<N;k++){ float q=min(1.f,max(0.f,w[k]*1.5f-0.2f)); Up[k]+=(hs[k]-Up[k])*q; L[k]+=(hs[k]-L[k])*q; Dn[k]+=(hs[k]-Dn[k])*q; } }
  // height the wind follows: over the sheltered pocket behind each crest
  V env(N); for(size_t k=0;k<N;k++) env[k]=max(h[k]+sep[k],min(Up[k],h[k]+3)); F.blur(env,1.6f); for(size_t k=0;k<N;k++) env[k]+=0.10f+0.35f*min(1.f,sep[k]);
  // wind direction near the ground, then coordinates whose contours follow it (least squares on the torus)
  V th(N),sp(N); for(size_t k=0;k<N;k++){ float a=1+dp[k]; th[k]=atan2f(dt[k],max(0.25f,a)); sp[k]=max(0.f,a); } F.blur(th,7.f); F.blur(sp,2.f);
  auto solve=[&](bool perp){ V r(N),i(N); for(size_t k=0;k<N;k++){ float t=max(-0.85f,min(0.85f,1.15f*th[k])); r[k]=perp?-sinf(t):cosf(t)-1; i[k]=perp?cosf(t)-1:sinf(t); } // pack the two gradient components as one complex field
    V a=r,ai(N,0.f),b=i,bi(N,0.f); F.go(a,ai,false); F.go(b,bi,false); par(NZ,[&](size_t z){ float kz=2*M_PI/LZ*(int(z)<=NZ/2?int(z):int(z)-NZ); for(int x=0;x<NX;x++){ float kx=2*M_PI/LX*(x<=NX/2?x:x-NX); size_t k=z*NX+x; float K=kx*kx+kz*kz; if(K<1e-12f){a[k]=ai[k]=0;continue;} float R=kx*a[k]+kz*b[k],I=kx*ai[k]+kz*bi[k]; a[k]=I/K; ai[k]=-R/K; } }); F.go(a,ai,true); return a; };
  V Wx=solve(false),Wz=solve(true);
  V o(N*8); float mx=-1e9; for(size_t k=0;k<N;k++){ o[k*4]=Up[k]; o[k*4+1]=L[k]; o[k*4+2]=Dn[k]; o[k*4+3]=env[k]; o[N*4+k*4]=Wx[k]; o[N*4+k*4+1]=Wz[k]; o[N*4+k*4+2]=sp[k]; o[N*4+k*4+3]=th[k]; mx=max(mx,h[k]); }
  for(size_t k=0;k<N*8;k++) if(!(o[k]>-1e4f&&o[k]<1e4f)){ fprintf(stderr,"bad value at %zu channel %zu\n",(k%(N*4))/4,k%4+4*(k/(N*4))); break; }
  float wm=0; for(float q:Wx)wm=max(wm,fabsf(q)); f=fopen(v[2],"wb"); fwrite(o.data(),4,o.size(),f); fclose(f); fprintf(stderr,"slip faces %.1f%%  max height %.1f  ripple bend up to %.1f m\n",100.0*ns/N,mx,wm); }
