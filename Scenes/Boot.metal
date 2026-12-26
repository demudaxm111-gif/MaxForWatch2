#include <metal_stdlib>
using namespace metal;
struct Screen {float4 p [[position]]; float2 uv;};
vertex Screen bootVertex(uint vid [[vertex_id]]){
 float2 q=float2((vid<<1)&2,vid&2);
 Screen o;o.p=float4(2.*q-1.,0.,1.);o.uv=q;return o;
}
fragment half4 bootFragment(Screen s [[stage_in]], constant float4& u [[buffer(0)]]){
 float2 p=(s.uv-.5)*float2(u.y,1.);
 float3 c=float3(.032,.048,.107);
 float pulse=.32+u.z*.075;
 c+=float3(.06,.13,.24)*exp(-3.*length(p-float2(.12,.4)));
 float r=length(p-float2(.14,.46));
 float line=abs(fract(r*42.-u.x*.19)-.5);
 c+=float3(.055,.35,.41)*exp(-16.*abs(r-pulse))*(1.-smoothstep(.01,.09,line));
 if(p.y<-.25){
  float2 v=float2(p.x/(-.20-p.y),.45/(-.20-p.y)+u.x*.5);
  float2 g=abs(fract(v*1.85)-.5);
  float edge=1.-smoothstep(.006,.03,min(g.x,g.y));
  c+=float3(.08,.33,.5)*edge*smoothstep(.25,.5,-p.y);
 }
 return half4(half3(c),1.);
}