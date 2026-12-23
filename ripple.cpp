// Wind ripples on a periodic tile: saltation hops that lengthen with height, plus surface creep (Nishimori-Ouchi type).
// Wind blows toward +x. Output: height in units of ripple wavelength-scaled metres, float32 N*N.
#include <dispatch/dispatch.h>
#include <vector>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <functional>
using namespace std;
static void par(size_t n,const function<void(size_t)>&f){ static const size_t T=getenv("CORES")?atoi(getenv("CORES")):12; if(n==0)return; __block atomic<size_t> q(0); atomic<size_t>*Q=&q; size_t ch=max<size_t>(1,n/(T*6)); // capped at 12 workers
  dispatch_apply(min(T,n),dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t){ for(;;){ size_t a=Q->fetch_add(ch); if(a>=n)return; for(size_t k=a;k<min(n,a+ch);k++) f(k); } }); }
int main(int c,char**v){ int N=atoi(v[1]); int its=atoi(v[2]); float L0=atof(v[3]),b=atof(v[4]),Dc=atof(v[5]),q0=atof(v[6]); const char*out=v[7]; float rep=c>8?atof(v[8]):0.45f; int seed=c>9?atoi(v[9]):1;
  vector<float> h(size_t(N)*N),o(h.size()),er(h.size()); uint64_t s=0x9E3779B97F4A7C15ull^(uint64_t(seed)*0x2545F4914F6CDD1Dull); for(float&x:h){ s^=s<<13;s^=s>>7;s^=s<<17; x=((s>>40)/16777216.0f-0.5f)*0.2f; }
  // slow lateral variation of the wind makes crests wander and join
  for(int t=0;t<its;t++){
    par(N,[&](size_t z){ float*H=&h[z*N],*O=&o[z*N]; fill(O,O+N,0.f); for(int x=0;x<N;x++){ // erosion is stronger on slopes facing the wind
        float sl=(H[(x+1)&(N-1)]-H[(x-1)&(N-1)])*0.5f; float q=q0*max(0.f,1+1.6f*sl/(1+fabsf(sl))); float L=max(1.f,L0+b*H[x]); float p=x+L; int i=(int)floorf(p); float f=p-i; O[i&(N-1)]+=q*(1-f); O[(i+1)&(N-1)]+=q*f; } });
    // erode here, land there: grains scatter sideways a little as they hop
    par(N,[&](size_t z){ for(int x=0;x<N;x++){ float sl=(h[z*N+((x+1)&(N-1))]-h[z*N+((x-1)&(N-1))])*0.5f; er[z*N+x]=q0*max(0.f,1+1.6f*sl/(1+fabsf(sl))); } });
    par(N,[&](size_t z){ size_t a=z*N; float w[7]={0.03f,0.11f,0.22f,0.28f,0.22f,0.11f,0.03f}; for(int x=0;x<N;x++){ float d=0; for(int k=-3;k<=3;k++) d+=w[k+3]*o[((z+k)&(N-1))*size_t(N)+x]; h[a+x]+=d-er[a+x]; } });
    par(N,[&](size_t z){ size_t a=z*N,u=((z+1)&(N-1))*size_t(N),d=((z-1)&(N-1))*size_t(N); for(int x=0;x<N;x++){ int E=(x+1)&(N-1),W=(x-1)&(N-1); float m=(h[a+E]+h[a+W]+h[u+x]+h[d+x])/6+(h[u+E]+h[u+W]+h[d+E]+h[d+W])/12; o[a+x]=h[a+x]+Dc*(m-h[a+x]); } }); h.swap(o);
    // slopes steeper than repose slump forward
    for(int k=0;k<2;k++){ par(N,[&](size_t z){ size_t a=z*N; for(int x=0;x<N;x++){ int E=(x+1)&(N-1),W=(x-1)&(N-1); float r=h[a+x]-h[a+E],l=h[a+W]-h[a+x]; float fr=max(0.f,r-rep)-max(0.f,-r-rep),fl=max(0.f,l-rep)-max(0.f,-l-rep); o[a+x]=h[a+x]-0.25f*fr+0.25f*fl; } }); h.swap(o); } }
  double m=0,w=0; for(float x:h)m+=x; m/=h.size(); for(float&x:h){x-=m;w+=x*x;} float mn=1e9,mx=-1e9,ms=0; for(size_t z=0;z<size_t(N);z++)for(int x=0;x<N;x++){ float q=h[z*N+x]; mn=min(mn,q);mx=max(mx,q); ms=max(ms,fabsf(h[z*N+((x+1)&(N-1))]-q)); }
  // dominant wavelength from zero up-crossings
  size_t zc=0; for(size_t z=0;z<size_t(N);z++)for(int x=0;x<N;x++) if(h[z*N+x]<0&&h[z*N+((x+1)&(N-1))]>=0) zc++; printf("rms %.3f range %.2f..%.2f maxslope %.2f wavelength %.1f px\n",sqrt(w/h.size()),mn,mx,ms,double(N)*N/max<size_t>(zc,1));
  FILE*f=fopen(out,"wb"); fwrite(h.data(),4,h.size(),f); fclose(f);
  // sunlit preview, low sun from the left-front
  if(c>10){ int M=1000; float PV=double(N)*N/max<size_t>(zc,1)/14.0/(4*sqrt(w/h.size())); f=fopen(v[10],"wb"); fprintf(f,"P5\n%d %d\n255\n",M,M); for(int z=0;z<M;z++)for(int x=0;x<M;x++){ auto H=[&](int a,int b){return PV*h[size_t(b&(N-1))*N+(a&(N-1))];}; float gx=(H(x+1,z)-H(x-1,z))*0.5f,gz=(H(x,z+1)-H(x,z-1))*0.5f; float l=(gx*0.85f-gz*0.35f+0.30f)/sqrtf(1+gx*gx+gz*gz); bool sh=false; for(int k=1;k<30&&!sh;k++) sh=H(x+int(k*0.92f),z-int(k*0.38f))>H(x,z)+k*0.30f; fputc(int(max(0.f,min(1.f,(sh?0:max(0.f,l))*0.9f+0.22f))*255*0.9f),f);} fclose(f); } }
