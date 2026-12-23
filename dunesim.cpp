// Slab-transport dune simulation (Werner-style) on a torus, coarse to fine.
#include <vector>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <algorithm>
using namespace std;
struct Rng{ uint64_t s; uint32_t n(){ s^=s<<13; s^=s>>7; s^=s<<17; return uint32_t(s>>32);} float f(){return n()*2.3283064e-10f;} };
int NX,NZ; float C; vector<float> h; 
inline int wx(int i){ i%=NX; return i<0?i+NX:i; } inline int wz(int i){ i%=NZ; return i<0?i+NZ:i; }
inline float& H(int x,int z){ return h[size_t(wz(z))*NX+wx(x)]; }
const float REP=0.64f; float SH=0.19f;
bool shadow(int x,int z,float ux,float uz,float hm){ float h0=H(x,z); for(int i=1;i<400;i++){ float d=i*C; if(h0+SH*d>hm) return false; if(H(x+(int)lroundf(ux*i),z+(int)lroundf(uz*i))-h0>SH*d) return true; } return false; }
void settle(int x,int z,float s){ // move excess down steepest slope
  for(int k=0;k<60;k++){ float h0=H(x,z); int bx=0,bz=0; float b=REP; for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++) if(i||j){ float d=C*((i&&j)?1.41421f:1.f); float g=(h0-H(x+i,z+j))/d; if(g>b){b=g;bx=i;bz=j;} } if(!bx&&!bz) return; H(x,z)-=s; H(x+bx,z+bz)+=s; x+=bx; z+=bz; } }
void unsettle(int x,int z,float s){ for(int k=0;k<60;k++){ float h0=H(x,z); int bx=0,bz=0; float b=REP; for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++) if(i||j){ float d=C*((i&&j)?1.41421f:1.f); float g=(H(x+i,z+j)-h0)/d; if(g>b){b=g;bx=i;bz=j;} } if(!bx&&!bz) return; H(x,z)+=s; H(x+bx,z+bz)-=s; x+=bx; z+=bz; } }
void up2(){ vector<float> o(size_t(NX)*2*NZ*2); auto cr=[](float a,float b,float c,float d,float t){ return b+0.5f*t*(c-a+t*(2*a-5*b+4*c-d+t*(3*(b-c)+d-a))); };
  for(int z=0;z<NZ*2;z++)for(int x=0;x<NX*2;x++){ float fx=(x+0.5f)/2-0.5f,fz=(z+0.5f)/2-0.5f; int ix=(int)floorf(fx),iz=(int)floorf(fz); float r[4]; for(int j=0;j<4;j++) r[j]=cr(H(ix-1,iz-1+j),H(ix,iz-1+j),H(ix+1,iz-1+j),H(ix+2,iz-1+j),fx-ix); o[size_t(z)*NX*2+x]=cr(r[0],r[1],r[2],r[3],fz-iz); }
  h.swap(o); NX*=2; NZ*=2; C/=2; }
void run(int its,float slab,float hop,float a1,float a2,float mix,Rng&r){ size_t N=size_t(NX)*NZ; for(int t=0;t<its;t++){ float hm=-1e9; for(float v:h) hm=max(hm,v); 
    float block=0; float a=( (t/8)%10 < int(mix*10) )?a1:a2; a+=(r.f()-0.5f)*0.16f; float ux=cosf(a),uz=sinf(a); (void)block;
    for(size_t k=0;k<N;k++){ int x=r.n()%NX,z=r.n()%NZ; float h0=H(x,z); if(h0<slab) continue; if(shadow(x,z,ux,uz,hm)) continue; H(x,z)-=slab; unsettle(x,z,slab);
      float fx=x,fz=z; float hp=(hop+0.10f*h0)/C; for(int j=0;j<40;j++){ float q=hp*(0.7f+0.6f*r.f()); fx-=ux*q; fz-=uz*q; int X=(int)lroundf(fx),Z=(int)lroundf(fz); bool sd=shadow(X,Z,ux,uz,hm); float p=sd?1.f:(H(X,Z)>slab?0.6f:0.4f); if(r.f()<p||j==39){ H(X,Z)+=slab; settle(wx(X),wz(Z),slab); break; } } } } }
void smooth(int n,float amt){ vector<float> o(h.size()); for(int k=0;k<n;k++){ for(int z=0;z<NZ;z++)for(int x=0;x<NX;x++){ float c=H(x,z); float s=0; for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++) s+=H(x+i,z+j)*float((2-abs(i))*(2-abs(j))); s/=16; o[size_t(z)*NX+x]=c+(s-c)*amt; } h.swap(o);} }
// smooth everything except brink lines, which stay knife sharp
void smoothKeep(int n){ vector<float> a=h; vector<float> k(h.size()); smooth(2,0.8f); int R=max(1,(int)lroundf(2.0f/C));
  for(int z=0;z<NZ;z++)for(int x=0;x<NX;x++){ float c=H(x,z); float m=0; const int dx[4]={1,0,1,1},dz[4]={0,1,1,-1}; for(int i=0;i<4;i++){ float d=R*C*(i>1?1.41421f:1.f); m=max(m,(2*c-H(x+dx[i]*R,z+dz[i]*R)-H(x-dx[i]*R,z-dz[i]*R))/d); } float t=(m-0.16f)/0.28f; t=max(0.f,min(1.f,t)); k[size_t(z)*NX+x]=1-t*t*(3-2*t); }
  h=a; vector<float> o(h.size()); for(int q=0;q<n;q++){ for(int z=0;z<NZ;z++)for(int x=0;x<NX;x++){ float c=H(x,z),s=0; for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++) s+=H(x+i,z+j)*float((2-abs(i))*(2-abs(j))); s/=16; o[size_t(z)*NX+x]=c+(s-c)*(0.22f+0.64f*k[size_t(z)*NX+x]); } h.swap(o);} }
int main(int c,char**v){ if(getenv("SH")) SH=atof(getenv("SH")); // out seed sandDepth its4
  Rng r{0x9E3779B97F4A7C15ull^(uint64_t(atoi(v[2]))*0x2545F4914F6CDD1Dull)}; float depth=atof(v[3]); int its=atoi(v[4]); float spread=atof(v[5]);
  NX=400;NZ=240;C=4; h.assign(size_t(NX)*NZ,depth); for(auto&x:h) x+=r.f()*1.5f; smooth(1,1);
  run(its,0.40f,14,0.20f+spread,0.20f-spread,0.6f,r); fprintf(stderr,"4m\n"); smooth(1,0.7f); up2();
  run(its/8,0.20f,9,0.20f+spread*0.8f,0.20f-spread*0.8f,0.6f,r); fprintf(stderr,"2m\n"); smooth(2,0.7f); up2();
  run(its/60,0.08f,6,0.20f+spread*0.5f,0.20f-spread*0.5f,0.6f,r); fprintf(stderr,"1m\n"); smoothKeep(3); up2();
  run(max(2,its/400),0.035f,4,0.20f+spread*0.3f,0.20f-spread*0.3f,0.6f,r); fprintf(stderr,"0.5m\n"); smoothKeep(9);
  float mn=1e9,mx=-1e9; double m=0; for(float x:h){mn=min(mn,x);mx=max(mx,x);m+=x;} fprintf(stderr,"%d %d min %.1f max %.1f mean %.1f\n",NX,NZ,mn,mx,m/h.size());
  FILE*f=fopen(v[1],"wb"); fwrite(h.data(),4,h.size(),f); fclose(f);
  // shaded preview
  if(c>6){ f=fopen(v[6],"wb"); fprintf(f,"P5\n%d %d\n255\n",NX,NZ); for(int z=NZ-1;z>=0;z--)for(int x=0;x<NX;x++){ float gx=(H(x+1,z)-H(x-1,z))/(2*C),gz=(H(x,z+1)-H(x,z-1))/(2*C); float l=(-gx*0.70f-gz*0.35f+0.42f)/sqrtf(1+gx*gx+gz*gz); fputc((int)max(0.f,min(255.f,l*230)),f);} fclose(f);} }
