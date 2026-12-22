#include <stdint.h>
#include <stdlib.h>
typedef struct {int sample,index;} Predictor;
static int step(Predictor *s,int code) {
 static const int d[]={-1,-1,-1,-1,2,4,6,8};
 static const int steps[]={7,8,9,10,11,12,13,14,16,17,19,21,23,25,28,31,34,37,41,45,50,55,60,66,73,80,88,97,107,118,130,143,157,173,190,209,230,253,279,307,337,371,408,449,494,544,598,658,724,796,876,963,1060,1166,1282,1411,1552,1707,1878,2066,2272,2499,2749,3024,3327,3660,4026,4428,4871,5358,5894,6484,7132,7845,8630,9493,10442,11487,12635,13899,15289,16818,18500,20350,22385,24623,27086,29794,32767};
 int h=steps[s->index];if(code<0)return h;
 int x=(h>>3)+((code&4)?h:0)+((code&2)?h>>1:0)+((code&1)?h>>2:0);
 s->sample+=(code&8)?-x:x;s->sample=s->sample>32767?32767:s->sample< -32768?-32768:s->sample;
 s->index+=d[code&7];s->index=s->index<0?0:s->index>88?88:s->index;return s->sample;
}
static void enc(Predictor *s,const int16_t *pcm,uint8_t *o){
 o[0]=s->sample;o[1]=s->sample>>8;o[2]=s->index;
 for(int i=0;i<160;i++){
  int diff=pcm[i]-s->sample,k=diff<0?8:0,v=abs(diff),h=step(s,-1);
  if(v>=h){k|=4;v-=h;}if(v>=h>>1){k|=2;v-=h>>1;}if(v>=h>>2)k|=1;
  step(s,k);if(i&1)o[i/2+3]|=k<<4;else o[i/2+3]=k;
 }
}
static int dec(const uint8_t *b,int16_t *pcm){
 if(b[2]>88)return 0;Predictor s={(int16_t)(b[0]+256*b[1]),b[2]};
 for(int i=0;i<160;i++)pcm[i]=step(&s,(b[3+i/2]>>((i&1)*4))&15);
 return 1;
}
