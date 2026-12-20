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
// All seven STL meshes share an assembly datum. Camera space faces +Z.
V rx(V v,double a){return {v.x,v.y*cos(a)-v.z*sin(a),v.z*cos(a)+v.y*sin(a)};}
V ry(V v,double a){return {v.x*cos(a)+v.z*sin(a),v.y,v.z*cos(a)-v.x*sin(a)};}
V pose(V v,int mat,int shot){
    V pin{0,28,3.25}, stud{0,36,13.4};
    if(shot==1 && (mat==3||mat==6)) v=pin+rx(v-pin,.81);
    if((shot==1||shot==2)&&mat==4){
        // Illustrative TPU deflection: fixed mushroom, withdrawn plug swung sideways.
        double t=clamp((v.z-14.65)/2.65,0.,1.);
        if(v.x< -1.5 && v.y>=35.99 && v.z<=19.86){
            if(v.z<15.8) t=clamp((-v.x-1.5)/20.,0.,.5);
            else t=clamp(1.+(v.x+6.)/11.,.5,1.);
        }
        V open=stud+ry(v-stud,1.79)+V{2,7.7,0};
        v=v+(open-v)*t;
    }
    if(shot==0) return rx(ry(v-V{0,0,15},-.16),.09)+V{-78,47,0};
    if(shot==1) return rx(ry(v-V{0,0,-6},1.24),.21)*.90+V{0,46,0};
    if(shot==2) return rx(ry(v-V{0,0,15},-.13),1.19)+V{81,48,0};
    const V offsets[]={{-23,-45,0},{42,-42,0},{88,-42,0},{-66,-43,0},
                       {12,-17,0},{10,-54,0},{-100,-64,0}};
    const V centers[]={{0,0,18},{0,0,27},{0,0,27},{0,0,1},{0,34,19},{0,-15,28},{0,-33,5}};
    double angle=mat==3?2.54:mat==4?-.24:mat==6?-.89:.68;
    return rx(ry(v-centers[mat],angle),mat==4?.88:.26)+offsets[mat];
}
void load(const char* path,int mat) {
    ifstream in(path);
    if(!in) exit(2);
    string key; V points[3]; int k=0;
    while(in>>key) if(key=="vertex"){
        double x,y,z; in>>x>>y>>z;
        points[k++]={x,y,z};
        if(k!=3) continue;
        k=0;
        for(int shot=mat==2?3:0;shot<4;shot++){
            V a=pose(points[0],mat,shot),e=pose(points[1],mat,shot)-a,f=pose(points[2],mat,shot)-a;
            if(e.cross(f).dot(e.cross(f))>1e-18)
                ts.push_back({a,e,f,e.cross(f).unit(),a+(e+f)*(1./3),mat+10*shot});
        }
    }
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
V pixel(double x,double y){
    omit=-1;
    V forward{0,0,1},right{1,0,0},up{0,1,0};
    Ray ray({x,y,180},{0,0,-1},400);ray.trace();
    if(ray.hit<0){
        double lum=y>4 ? 61+28*exp(-pow(x/100,2)-pow((y-42)/46,2)) : 202-.20*y;
        if(y>4) for(double cx:{-78.,6.,81.})
            lum-=30*exp(-pow((x-cx)/20,2)-pow((y-9)/3.7,2));
        if(y<4) for(double cx:{-100.,-66.,-23.,10.,42.,88.})
            lum-=36*exp(-pow((x-cx)/13,2)-pow((y+(cx==10?62:cx==-100?76:83))/2.7,2));
        return {lum*.95,lum,lum*1.04};
    }
    auto &s=ts[ray.hit];V n=s.n,p=ray.p+ray.d*ray.t;
    int m=s.mat%10;
    if(m==5 && s.mat<30) return {255,153+70*n.z,42};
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
    if(m==6) l=40+110*fabs(n.y)+50*fabs(n.x)+l*.34;
    if(m==5) return V{154,193,213}*(.45+.49*fabs(n.z)+.78*fabs(n.y));
    if(m==4) l*=.78;
    if(m==1||m==2) {
        l*=1.08;
        double facing=n.dot((pose({0,0,1},m,s.mat/10)-pose({0,0,0},m,s.mat/10)).unit());
        if(fabs(facing)<.01) l+=55*max(0.,n.dot(key));
    }
    l=(l+grain)*(.18+.82*ao);
    return {l*.94,l,l*1.065};
}
int main(int argc,char**argv){
#ifdef _WIN32
    _setmode(_fileno(stdout),_O_BINARY);
#endif
    load("body_shell.stl",0); load("front_plate_left.stl",1); load("front_plate_right.stl",2);
    load("hinged_clip.stl",3); load("usb_flap.stl",4); load("light_pipe.stl",5); load("metal_latch.stl",6);
    split(0,ts.size());
    int H=argc>1?atoi(argv[1]):1200,W=H*4/3,S=argc>2?atoi(argv[2]):4;
    vector<unsigned char> data(3*H*W);
    atomic<int> row=0;
    auto work=[&]{
        for(int y;(y=row++)<H;)for(int x=0;x<W;x++){
            seed=1+x+y*W;V c{};

            for(int j=0;j<S;j++)
                c=c+pixel((x+(.5+(j%2))*.5-W/2.)*186/H,(H*.5-y-(.5+((j/2)%2))*.5)*186/H);
            for(int k=0;k<3;k++)data[(y*W+x)*3+k]=clamp(c.c(k)/S,0.,255.);
        }
    };
    vector<thread> workers;
    for(int i=0;i<10;i++)workers.emplace_back(work);
    for(auto &t:workers)t.join();
    printf("P6\n%d %d\n255\n",W,H);fwrite(data.data(),1,data.size(),stdout);
}
