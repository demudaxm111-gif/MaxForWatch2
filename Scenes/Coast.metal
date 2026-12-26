#include <metal_stdlib>
using namespace metal;
struct Frame { float4 view; float4 motion; };
struct Out { float4 p [[position]]; float3 w; float3 n; float3 c; float2 uv; float style; };
struct Item { float4 base; float4 extent; float4 tint; };
float3 horizon(float3 ray) {
 float h = max(ray.y,0.f);
 float3 sky=mix(float3(1.,.55,.34),float3(.68,.28,.51),smoothstep(.0,.21,h));
 sky=mix(sky,float3(.085,.14,.36),smoothstep(.12,.62,h));
 float2 q=float2(ray.x+.095,ray.y-.108);
 float r=length(q);
 sky+=float3(.38,.21,.08)*exp(-r*8.);
 float mask=(1.-smoothstep(.066,.068,r))*smoothstep(-.01,.0,ray.y);
 return mix(sky,float3(1.,.92,.64),mask);
}
vertex Out skyV(uint i [[vertex_id]], constant Frame& f [[buffer(1)]]) {
 float2 p=float2((i<<1)&2,i&2)*2.-1.;
 Out o={};o.p=float4(p,.9999,1.);
 o.w=float3(p.x*f.view.x-f.motion.x,p.y-.20,1.62);
 return o;
}
fragment half4 skyF(Out i [[stage_in]],constant Frame& f [[buffer(1)]]) {
 float3 d=normalize(i.w);
 float3 col=horizon(d);
 if (d.y<0.) {
  float2 uv=d.xz*(-f.view.y/d.y)+float2(0.,f.view.z);
  float r=sin(uv.y*3.4+sin(uv.x*2.+f.view.w)+f.view.w*2.)*.012;
  float3 refl=horizon(normalize(float3(d.x+r*3.,-d.y+r,d.z)));
  col=mix(float3(.03,.16,.27),refl,.36+.5*exp(d.y*12.));
  col+=float3(.9,.48,.2)*pow(max(0.,1.-abs(d.x+.095+r)*8.),4.)*max(0.,r*75.);
 }
 return half4(half3(col),1);
}
vertex Out cityV(uint v [[vertex_id]],uint index [[instance_id]],constant Item* scene [[buffer(0)]],constant Frame& f [[buffer(1)]]) {
 Item a=scene[index];
 uint face=v/6,axis=face/2,k=v%6;
 float side=(face&1)?1.:-1.;
 float2 uv=float2(k==1||k==2||k==4,k==2||k==4||k==5);
 float3 n=float3(0.),p=float3(0.);
 uint h=axis==0?2:0,b=axis==1?2:1;
 n[axis]=side;p[axis]=.5*side;p[h]=uv.x-.5;p[b]=uv.y-.5;
 float3 w=a.base.xyz+p*a.extent.xyz;
 float z=w.z;
 if(a.base.w>=0.)z=fmod(w.z-p.z*a.extent.z+800.f-fmod(f.view.z*a.base.w,400.),400.)-24.+p.z*a.extent.z;
 w.z=z;
 float x=w.x-f.motion.y;
 Out o;o.p=float4((1.62*x+f.motion.x*z)/f.view.x,1.62*(w.y-f.view.y)+.20*z,1.00055*z-.18,z);
 o.w=w;o.n=n;o.uv=uv*float2(a.extent[h],a.extent[b]);o.c=a.tint.xyz;o.style=a.tint.w;
 return o;
}
fragment half4 cityF(Out i [[stage_in]]) {
 float3 col=i.c*(.75+.25*dot(i.n,normalize(float3(-.5,.9,.6))));
 if(i.style==1.&&abs(i.n.y)<.1) {
  float2 uv=i.uv/float2(1.75,1.7);
  float2 m=abs(fract(uv)-.5);
  float light=fract(sin(dot(floor(uv),float2(19.29,38.31)))*785.3);
  if(m.x<.32 && m.y<.27)col=mix(col*.55+float3(.06,.04,.1),float3(1.,.69,.34),step(.68,light));
 }
 if(i.style>1.5)col=i.c;
 float fog=smoothstep(8.,185.,i.w.z);
 return half4(half3(mix(col,float3(.94,.53,.47),fog*.96)),1.);
}