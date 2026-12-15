// Glide key set. Orthographic studio rig, rounded sculpted keycaps, area shadows and AO.
#include <cmath>
#include <algorithm>
#include <vector>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <atomic>
#include <thread>
using namespace std;
struct V {
    float x,y,z;
    V operator+(V a)const{return {x+a.x,y+a.y,z+a.z};}
    V operator-(V a)const{return {x-a.x,y-a.y,z-a.z};}
    V operator*(float s)const{return {x*s,y*s,z*s};}
};
float dot(V a,V b){return a.x*b.x+a.y*b.y+a.z*b.z;}
float sat(float f){return max(0.f,min(1.f,f));}
float sq(float a){return a*a;}
float len(float x,float y){return sqrtf(x*x+y*y);}
V norm(V a){return a*(1.f/sqrtf(dot(a,a)));}
struct RNG {uint32_t s; float val(){s^=s<<13;s^=s>>17;s^=s<<5;return (s&0xffff)/65536.f;}};
unsigned char glyph[6][512*512];
V keys[6];
// -1 renders the still, -2 renders only the shadows. Non-negative layers are independent keys.
int layer=-1;
const float angle=.352f, sn=sinf(angle), cs=cosf(angle),el=.953f, lift=sinf(el),depth=cosf(el);
const V up={sn*lift,cs*lift,depth},screenRight={cs,-sn,0},eye={-sn*depth,-cs*depth,lift};
float sdf(V p,int i){
    V q=p-keys[i]; float x=fabsf(q.x),y=fabsf(q.y);
    const float radius=.123f;
    float cap=.407f+.097f*(x*x+.48f*y*y);
    float b=.489f-.144f*q.z-radius;
    float dx=x-b,dy=y-b;
    float dist=len(max(dx,0.f),max(dy,0.f))+min(0.f,max(dx,dy))-radius;
    float dz=max(q.z-cap,-q.z);
    float r=q.z>.18f?.061f:.033f;
    return len(max(0.f,dist+r),max(0.f,dz+r))+min(0.f,max(dist,dz)+r)-r;
}
float scene(V p,int& id){
    float m=8.f; id=-1;
    for(int i=0;i<6;i++){
        V q=p-keys[i];
        if(max(fabsf(q.x),fabsf(q.y))-.49f>m)continue;
        float d=sdf(p,i);if(d<m){m=d;id=i;}
    }
    return m;
}
V normal(V p,int id){
    float e=.0006f;V x={e,0,0},y={0,e,0},z={0,0,e};
    return norm({sdf(p+x,id)-sdf(p-x,id),sdf(p+y,id)-sdf(p-y,id),sdf(p+z,id)-sdf(p-z,id)});
}
float visible(V p,V v,bool ao){
    float t=.003f;
    for(int i=0;i<32;i++){
        V pos=p+v*t;
        if(pos.z>.65f || pos.z<0 || t>(ao?1.7f:4.f))return 1.f;
        int k;float d=scene(pos,k);
        if(d<.0012f)return ao?sat(t*.65f):0.f;
        t+=max(d*.91f,.002f);
    }
    return 1;
}
const int rayCount=192;
V light[rayCount], hemi[rayCount];
V trace(float u,float v,RNG& rng,int samples,float &alpha){
    V point=screenRight*u+up*(v+.13f);
    V p=point+eye*((.66f-point.z)/eye.z);int key=-1;
    for(int k=0;k<45;k++){
        int id=layer;
        if(layer==-2){p=p-eye*(p.z/eye.z);break;}
        float d=layer>=0?sdf(p,layer):scene(p,id);
        if(p.z<=0.0001f){p=p-eye*(p.z/eye.z);break;}
        if(d<.00014f){key=id;break;}
        p=p-eye*(min(p.z/eye.z,.93f*d));
    }
    bool floor=key<0;
    if(floor && layer>=0){alpha=0;return {0,0,0};}
    V n=floor?V{0,0,1}:normal(p,key);
    float base=0.74f;
    bool dark=key==2;
    if(!floor){
        V q=p-keys[key];
        float z=dark?.023f:.846f;
        int ix=(int)(q.x*668.f+256.f),iy=(int)(256.f-q.y*668.f);
        float paint=(n.z>.97f && ix>=0&&ix<512&&iy>=0&&iy<512)?glyph[key][ix+512*iy]/255.f:0;
        base=z*(1-paint)+(dark?.807f:.015f)*paint;
    }
    int start=int(rng.val()*rayCount);
    float occ=0,area=0,freeLight=0;
    for(int k=0;k<samples;k++){
        int ix=(start+k*(rayCount/samples))%rayCount;
        V di=light[ix],ao=norm(n+hemi[ix]);
        float ca=max(0.f,dot(n,di));
        freeLight+=ca; if(ca>0)area+=ca*visible(p+n*.001f,di,false);
        occ+=visible(p+n*.001f,ao,true);
    }
    occ/=samples;area/=samples;
    if(floor){
        float shade=sat(.505f*(1-occ)+.65f*max(0.f,1-area*samples/freeLight));
        float vign=sat((2.22f-fabsf(u))/.29f)*sat((1.75f-fabsf(v))/.25f);
        alpha=shade*vign;
        return {.018f,.012f,.006f};
    }
    float grain=(rng.val()+rng.val()+rng.val()-1.5f);
    V reflection=n*(2*dot(n,eye))-eye;
    float edge=powf(1-sat(dot(n,eye)),3.f);
    float spec=powf(max(0.f,dot(reflection,norm({-.61f,.51f,.62f}))),18.f)*.14f + .18f*powf(max(0.f,dot(reflection,norm({.85f,-.48f,.17f}))),36.f);
    float diff=(.085f+.38f*occ*(.70f+.30f*n.z)+.72f*area);
    float clr=base*diff+spec*(dark?.38f:1.f)+edge*.18f*occ+grain*(dark?.004f:.026f);
    alpha=1.f;
    return {max(0.f,clr*1.002f),max(0.f,clr),max(0.f,clr*.977f)};
}
int main(int argc,char**argv){
    if(argc!=4 && argc!=5)return 2;
    if(argc==5) layer=atoi(argv[4]);
    if(layer< -2 || layer>5)return 2;
    int w=atoi(argv[1]),h=w*4/5,samples=atoi(argv[2]),aa=atoi(argv[3]);
    if(w<5 || w>6000 || samples<1 || samples>rayCount || aa<1 || aa>8)return 2;
    float scale=w/4.45f;
    RNG rng={0xcee1563};
    for(int i=0;i<rayCount;i++){
        float a=rng.val()*6.2831853f,b=rng.val()*2-1;
        hemi[i]={sqrtf(1-b*b)*cosf(a),sqrtf(1-b*b)*sinf(a),b};
        light[i]=norm({-1.52f+rng.val()*1.77f,.19f+1.47f*rng.val(),1.63f});
    }
    for(int i=0;i<6;i++){
        keys[i]={(i%3-1)*1.028f,i<3?.514f:-.514f,i==2?.095f:0.f};
        V center=keys[i]+V{0,0,.41f};
        fprintf(stderr,"key %d %.2f %.2f\n",i,50+dot(screenRight,center)*scale*100/w,50-(dot(up,center)-.13f)*scale*100/h);
        char name[40];snprintf(name,sizeof(name),"key%d.bin",i);
        FILE*f=fopen(name,"rb");
        if(!f)return 1;
        auto bytes=fread(glyph[i],1,512*512,f);
        fclose(f);
        if(bytes!=512*512)return 1;
    }
    int ox=0,oy=0,sw=w,sh=h;
    if(layer>=0){
        if(w!=1800)return 2;
        const int centers[][2]={{438,634},{828,517},{1219,378},{581,952},{972,836},{1362,719}};
        ox=centers[layer][0]-300;oy=centers[layer][1]-205;
        sw=600;sh=540;
    }
    vector<unsigned char> out(sw*sh*4);
    atomic<int> index{0};vector<thread> pool;
    for(int i=0;i<8;i++)pool.emplace_back([&](){
        int j;
        while((j=oy+index++)<oy+sh)for(int x=ox;x<ox+sw;x++){
            V clr={0,0,0};float alpha=0;RNG r={uint32_t(x+j*w+1)*731273u};
            for(int u=0;u<aa;u++)for(int v=0;v<aa;v++){
                float a=0;
                V c=trace((x+(u+.5f)/aa-.5f*w)/scale,(.5f*h-j-(v+.5f)/aa)/scale,r,samples,a);
                clr=clr+c*a;alpha+=a;
            }
            if(alpha>0)clr=clr*(1/alpha);
            int p=4*(x-ox+(j-oy)*sw);
            auto comp=[](float x){return (unsigned char)(255*powf(sat(x),1/2.2f)+.5f);};
            out[p]=comp(clr.x);out[p+1]=comp(clr.y);out[p+2]=comp(clr.z);out[p+3]=static_cast<unsigned char>(sat(alpha/(aa*aa))*255+.5f);
        }
    });
    for(auto &th:pool)th.join();
    fwrite(out.data(),1,out.size(),stdout);
}
