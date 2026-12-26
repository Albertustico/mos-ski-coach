#pragma once
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace mos_r2 {
// Reference code only: no Arduino, no writes, and no authority to accept low-quality coaching.
struct V3 { double x=0,y=0,z=0; };
inline V3 operator+(V3 a,V3 b){return {a.x+b.x,a.y+b.y,a.z+b.z};}
inline V3 operator-(V3 a,V3 b){return {a.x-b.x,a.y-b.y,a.z-b.z};}
inline V3 operator*(V3 a,double k){return {a.x*k,a.y*k,a.z*k};}
inline double dot(V3 a,V3 b){return a.x*b.x+a.y*b.y+a.z*b.z;}
inline V3 cross(V3 a,V3 b){return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x};}
inline bool finite(V3 v){return std::isfinite(v.x)&&std::isfinite(v.y)&&std::isfinite(v.z);}
inline double norm(V3 v){return std::sqrt(dot(v,v));}
inline double unitWeight(double x,double from,double to){
    const double s=std::fmin(1.0,std::fmax(0.0,(x-from)/(to-from)));
    return 1.0-s*s*(3.0-2.0*s);
}
struct Q { double w=1,x=0,y=0,z=0; };
inline Q normalize(Q q){
    const auto n=std::sqrt(q.w*q.w+q.x*q.x+q.y*q.y+q.z*q.z);
    return {q.w/n,q.x/n,q.y/n,q.z/n};
}
inline Q mul(Q a,Q b){
    return {a.w*b.w-a.x*b.x-a.y*b.y-a.z*b.z,a.w*b.x+a.x*b.w+a.y*b.z-a.z*b.y,
            a.w*b.y-a.x*b.z+a.y*b.w+a.z*b.x,a.w*b.z+a.x*b.y-a.y*b.x+a.z*b.w};
}
using Mat=std::array<std::array<double,3>,3>;
inline Q quat(const Mat& m){
    const double trace=m[0][0]+m[1][1]+m[2][2];
    if(trace>0){
        const auto s=2*std::sqrt(trace+1);
        return normalize({s/4,(m[2][1]-m[1][2])/s,(m[0][2]-m[2][0])/s,(m[1][0]-m[0][1])/s});
    }
    int i=0;
    for(int k=1;k<3;++k) if(m[k][k]>m[i][i]) i=k;
    const int j=(i+1)%3,k=(i+2)%3;
    const double s=2*std::sqrt(1+m[i][i]-m[j][j]-m[k][k]);
    std::array<double,3> v{};
    v[i]=s/4; v[j]=(m[i][j]+m[j][i])/s; v[k]=(m[i][k]+m[k][i])/s;
    return normalize({(m[k][j]-m[j][k])/s,v[0],v[1],v[2]});
}
// Input vectors expressed in sensor coordinates, from known flat pose and directed fixture axis.
inline bool mount(V3 upS,V3 forwardS,Q& qBS){
    if(!finite(upS)||!finite(forwardS)) return false;
    const auto u=norm(upS),f=norm(forwardS);
    if(u<1e-8||f<1e-8) return false;
    const auto z=upS*(1/u), d=forwardS*(1/f);
    const auto p=d-z*dot(z,d);
    const auto pn=norm(p);
    if(pn<0.5) return false; // pilot: at least 30 degrees from collinearity
    const auto x=p*(1/pn),y=cross(z,x);
    qBS=quat({{{{x.x,x.y,x.z}},{{y.x,y.y,y.z}},{{z.x,z.y,z.z}}}});
    return true;
}
struct TempBias { double imuC=0; V3 radS{}; };
template <std::size_t N>
bool biasAt(const std::array<TempBias,N>& p,double imuC,V3& b){
    if(N<3||!std::isfinite(imuC)) return false;
    for(std::size_t i=0;i<N;++i){
        if(!std::isfinite(p[i].imuC)||!finite(p[i].radS)||(i&&p[i].imuC<=p[i-1].imuC)) return false;
    }
    if(p.back().imuC-p.front().imuC<10||imuC<p.front().imuC||imuC>p.back().imuC) return false;
    for(std::size_t i=1;i<N;++i) if(imuC<=p[i].imuC){
        const auto a=p[i-1],z=p[i];
        const auto x=(imuC-a.imuC)/(z.imuC-a.imuC);
        b=a.radS+(z.radS-a.radS)*x;
        return true;
    }
    return false;
}
enum class Gap { consecutive, screenOnly, unknown, duplicateOrOutOfOrder };
inline Gap classify(std::uint16_t before,std::uint16_t after,double elapsed,
                    bool sameEpoch,bool beforeActive,bool afterActive){
    if(!sameEpoch||!beforeActive||!afterActive||!std::isfinite(elapsed)||elapsed<=0) return Gap::unknown;
    const auto steps=static_cast<std::uint16_t>(after-before);
    if(steps==0||steps>=32768) return Gap::duplicateOrOutOfOrder;
    if(steps==1&&std::abs(elapsed-1.0/104.0)<=0.005) return Gap::consecutive;
    if(steps==2&&std::abs(elapsed-5.0/104.0)<=0.009) return Gap::screenOnly;
    return Gap::unknown;
}
struct Ahrs {
    Q q{}; // sensor to world, start from trusted alignment
    // Gyro arrives bias-corrected. Filter state is not updated on missing/invalid data.
    bool step(V3 correctedGyro,V3 filteredAcc,double jerkGPerS,double dt,bool fixtureStill){
        if(!finite(correctedGyro)||!finite(filteredAcc)||!std::isfinite(jerkGPerS)||
           !std::isfinite(dt)||dt<0.001||dt>0.010||jerkGPerS<0) return false;
        const double n=norm(filteredAcc), g=9.80665;
        const V3 up{2*(q.x*q.z-q.w*q.y),2*(q.w*q.x+q.y*q.z),1-2*(q.x*q.x+q.y*q.y)};
        if(n>1e-8){
            const auto trust=unitWeight(std::abs(n/g-1),.05,.20)*unitWeight(jerkGPerS,1,6);
            const auto gain=fixtureStill?2.0:.12;
            correctedGyro=correctedGyro+cross(filteredAcc*(1/n),up)*(gain*trust);
        }
        const auto rate=norm(correctedGyro), h=rate*dt*.5;
        const auto k=rate>1e-10?std::sin(h)/rate:dt*.5;
        q=normalize(mul(q,{std::cos(h),correctedGyro.x*k,correctedGyro.y*k,correctedGyro.z*k}));
        return true;
    }
};
}
