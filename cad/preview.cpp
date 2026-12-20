// Orthographic studio render of the four OpenSCAD ASCII STLs, in assembly coordinates.
// Run in cad. Output is a P6 pixmap on stdout, intended for ffmpeg.
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <fstream>
#include <thread>
#include <vector>
#include <string>
#ifdef _WIN32
#include <io.h>
#include <fcntl.h>
#endif
using namespace std;
struct V {
    double x,y,z;
    V operator+(V b)const{return {x+b.x,y+b.y,z+b.z};}
    V operator-(V b)const{return {x-b.x,y-b.y,z-b.z};}
    V operator*(double f)const{return {x*f,y*f,z*f};}
    double dot(V b)const{return x*b.x+y*b.y+z*b.z;}
    V cross(V b)const{return {y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x};}
    V unit()const{return *this*(1/sqrt(dot(*this)));}
    double c(int i)const{return i==0?x:i==1?y:z;}
};
struct Tri {V a,e,f,n,center; int mat;};
vector<Tri> ts;
void load(const char* path,int mat) {
    ifstream in(path);
    string key;
    V v[3]; int k=0;
    while(in>>key) if(key=="vertex"){
        double x,y,z; in>>x>>y>>z;
        v[k++]=mat==2?V{x,36-z,21.9+y}:V{x,y,z};
        if(k==3){
            V e=v[1]-v[0],f=v[2]-v[0];
            if(e.cross(f).dot(e.cross(f))>1e-18)
                ts.push_back({v[0],e,f,e.cross(f).unit(),(v[0]+v[1]+v[2])*(1./3),mat});
            k=0;
        }
    }
    if(!in.eof()) exit(2);
}
struct Node {double lo[3],hi[3]; int a,b,l=0,r=0;};
vector<Node> tree;
int split(int a,int b){
    int id=tree.size();tree.emplace_back();
    Node n{};n.a=a;n.b=b;
    int axis=0;
    for(int d=0;d<3;d++){
        n.lo[d]=1e6;n.hi[d]=-1e6;
        for(int i=a;i<b;i++)for(auto p:{ts[i].a,ts[i].a+ts[i].e,ts[i].a+ts[i].f}){
            n.lo[d]=min(n.lo[d],p.c(d)-1e-6);n.hi[d]=max(n.hi[d],p.c(d)+1e-6);
        }
        if(n.hi[d]-n.lo[d]>n.hi[axis]-n.lo[axis])axis=d;
    }
    if(b-a>6){
        int m=(a+b)/2;
        nth_element(ts.begin()+a,ts.begin()+m,ts.begin()+b,[&](const Tri& x,const Tri& y){return x.center.c(axis)<y.center.c(axis);});
        n.l=split(a,m);n.r=split(m,b);
    }
    tree[id]=n;return id;
}
thread_local int omit;
struct Ray {
    V p,d,inv;
    double t;
    int hit=-1;
    Ray(V p,V d,double t):p(p),d(d),inv{1/(d.x+1e-25),1/(d.y+1e-25),1/(d.z+1e-25)},t(t){}
    void trace(int id=0){
        auto &n=tree[id];double nearT=0,farT=t;
        for(int i=0;i<3;i++){
            double a=(n.lo[i]-p.c(i))*inv.c(i),b=(n.hi[i]-p.c(i))*inv.c(i);
            nearT=max(nearT,min(a,b));farT=min(farT,max(a,b));
            if(farT<nearT)return;
        }
        if(n.l){trace(n.l);trace(n.r);return;}
        for(int i=n.a;i<n.b;i++){
            auto &s=ts[i];if(s.mat==omit)continue;V h=d.cross(s.f);double det=s.e.dot(h);
            if(abs(det)<1e-12)continue;
            V o=p-s.a;double u=o.dot(h)/det;if(u<0||u>1)continue;
            V q=o.cross(s.e);double v=d.dot(q)/det;if(v<0||u+v>1)continue;
            double dist=s.f.dot(q)/det;
            if(dist>1e-5&&dist<t){hit=i;t=dist;}
        }
    }
};
thread_local unsigned seed;
double rnd(){seed^=seed<<13;seed^=seed>>17;seed^=seed<<5;return seed/4294967296.;}
V randomDir(){
    double a=rnd()*6.2831853,z=2*rnd()-1,k=sqrt(1-z*z);
    return {cos(a)*k,sin(a)*k,z};
}
V pixel(double x,double y,int view){
    omit=view==0?3:1;
    V forward=(view==0?V{-1.45,.49,1}:V{.84,.32,-1}).unit();
    V right=V{0,1,0}.cross(forward).unit(),up=forward.cross(right);
    V center=V{0,0,12}+right*x+up*y;
    Ray ray(center+forward*100,forward*(-1),200);ray.trace();
    if(ray.hit<0){
        double r=exp(-pow((x-2)/18,2)-pow((y+36)/4.3,2));
        double lum=40+28*exp(-.00065*(x*x+y*y))-22*r+.14*y;
        return {lum-4,lum,lum+2};
    }
    auto &s=ts[ray.hit];V n=s.n,p=ray.p+ray.d*ray.t;
    // Visualize optional translucent inserts only in the two real through-slots.
    if(forward.z>0 && p.z<29.84) {
        V q=p+forward*((29.85-p.z)/forward.z);
        double a=q.x*.94552-(q.y+23.25)*.325568;
        double b=q.x*.325568+(q.y+23.25)*.94552;
        if(abs(a)<.775 && abs(b)<2.80) return {255,192,103};
        if(abs(q.x)<5.5 && abs(q.y-23.3)<.725) return {138,159,165};
    }
    V key=(right*(-.8)+up*.95+forward*.42).unit();
    V rim=(right*.94+up*.5-forward*.24).unit();
    double ao=0;
    for(int j=0;j<5;j++){
        Ray shadow(p+n*.001,(n+randomDir()).unit(),6);
        shadow.trace();
        ao+=sqrt(shadow.t/6)/5;
    }
    double grain=(rnd()+rnd()-1)*14;
    double l=23+32*max(0.,n.dot(key))+12*n.dot(forward)+13*max(0.,n.dot(rim));
    l+=70*pow(max(0.,n.dot((key+forward).unit())),14)+45*pow(max(0.,n.dot((rim+forward).unit())),17);
    if((s.mat==1||s.mat==3) && p.z>29.9) l+=7+0.21*p.y-0.18*p.x;
    if((s.mat==1||s.mat==3)&&fabs(p.z-29.45)<.001)l*=.52;
    if(s.mat==2)l*=.78;
    if(s.mat==0 && p.z<1.6) l+=17;
    if(s.mat==0 && p.z>7.47 && p.z<7.53) l*=.40;
    if((s.mat==1||s.mat==3) && p.z<29.65 && p.z>29.38 && n.z<.4) l*=1.33;
    l=(l+grain)*(.18+.82*ao);
    return {l*.94,l,l*1.065};
}
int main(int argc,char**argv){
#ifdef _WIN32
    _setmode(_fileno(stdout),_O_BINARY);
#endif
    load("bottom.stl",0);load("top_left.stl",1);load("top_right.stl",3);load("usb_flap.stl",2);
    split(0,ts.size());
    int H=argc>1?atoi(argv[1]):1200,W=H*6/5,S=argc>2?atoi(argv[2]):4;
    vector<unsigned char> data(3*H*W);
    atomic<int> row=0;
    auto work=[&]{
        for(int y;(y=row++)<H;)for(int x=0;x<W;x++){
            seed=1+x+y*W;V c{};
            int view=x/(W/2);
            for(int j=0;j<S;j++)
                c=c+pixel((x+(.5+(j%2))*.5-(view+.5)*W/2.)*98/H,(H*.5-y-(.5+((j/2)%2))*.5)*98/H,view);
            for(int k=0;k<3;k++)data[(y*W+x)*3+k]=clamp(c.c(k)/S,0.,255.);
        }
    };
    vector<thread> workers;
    for(int i=0;i<10;i++)workers.emplace_back(work);
    for(auto &t:workers)t.join();
    printf("P6\n%d %d\n255\n",W,H);fwrite(data.data(),1,data.size(),stdout);
}
