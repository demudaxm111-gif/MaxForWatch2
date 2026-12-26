#import <UIKit/UIKit.h>
#import <MetalKit/MetalKit.h>
#include <time.h>
#include <unistd.h>
#include <pthread.h>
extern unsigned start_trace(unsigned long long *);
extern float scene_distance(float,float,float);
@interface FrameView : MTKView<MTKViewDelegate>
@property(nonatomic,strong) id<MTLCommandQueue> queue;
@property(nonatomic,strong) id<MTLRenderPipelineState> pipe;
@end
@implementation FrameView
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}
- (void)drawInMTKView:(MTKView*)v {
 if (!self.pipe || !v.currentRenderPassDescriptor) return;
 id<MTLCommandBuffer> cb=[self.queue commandBuffer];
 id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:v.currentRenderPassDescriptor];
 float t=fmod(CACurrentMediaTime(),360.);
 float q[4]={t,(float)(v.drawableSize.width/MAX(v.drawableSize.height,1)),scene_distance(sinf(t*.55f),.35f,.2f),0};
 [enc setRenderPipelineState:self.pipe];[enc setFragmentBytes:q length:sizeof(q) atIndex:0];
 [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[enc endEncoding];[cb presentDrawable:v.currentDrawable];[cb commit];
}
- (void)start {
 self.preferredFramesPerSecond=30;self.contentScaleFactor=1;
 self.queue=[self.device newCommandQueue];
 id<MTLLibrary> lib=[self.device newDefaultLibrary];
 MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
 d.vertexFunction=[lib newFunctionWithName:@"bootVertex"];d.fragmentFunction=[lib newFunctionWithName:@"bootFragment"];
 if(!d.vertexFunction||!d.fragmentFunction)return;
 d.colorAttachments[0].pixelFormat=self.colorPixelFormat;
 self.pipe=[self.device newRenderPipelineStateWithDescriptor:d error:nil];self.delegate=self;
}
@end
extern void run_all(unsigned int *);
@interface Lab : UIViewController
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UILabel *score;
@property(nonatomic,strong) UIButton *go;
@end
@implementation Lab
- (UILabel*)line:(NSString*)s size:(CGFloat)size weight:(CGFloat)w color:(UIColor*)c {
 UILabel *l=[UILabel new]; l.text=s; l.font=[UIFont systemFontOfSize:size weight:w]; l.textColor=c; l.numberOfLines=0; return l;
}
- (void)viewDidLoad {
 [super viewDidLoad];
 self.view.backgroundColor=[UIColor colorWithRed:0.036 green:0.062 blue:0.125 alpha:1];
 UIColor *mint=[UIColor colorWithRed:0.42 green:0.91 blue:0.78 alpha:1];
 UILabel *brand=[self line:@"VI   /   ARM LAB      0.3" size:14 weight:0.55 color:mint];
 UILabel *title=[self line:@"Запуск · ARM64" size:31 weight:0.52 color:UIColor.whiteColor];
 self.score=[self line:@"Инициализация" size:25 weight:0.42 color:UIColor.whiteColor];
 self.status=[self line:@"Проверяем процессор и начальный код. Фон Metal — тест графики." size:16 weight:0 color:UIColor.lightGrayColor];
 UIStackView *card=[[UIStackView alloc]initWithArrangedSubviews:@[self.score,self.status]];
 card.axis=UILayoutConstraintAxisVertical; card.spacing=12;
 card.backgroundColor=[UIColor colorWithRed:0.10 green:0.15 blue:0.27 alpha:1];card.layer.cornerRadius=22;
 card.layoutMarginsRelativeArrangement=YES;card.layoutMargins=UIEdgeInsetsMake(22,20,22,20);
 self.go=[UIButton buttonWithType:UIButtonTypeSystem];self.go.backgroundColor=mint;self.go.layer.cornerRadius=16;
 self.go.titleLabel.font=[UIFont boldSystemFontOfSize:17];
 [self.go setTitleColor:self.view.backgroundColor forState:UIControlStateNormal];
 [self.go setTitle:@"Запустить тест" forState:UIControlStateNormal];
 [self.go addTarget:self action:@selector(check) forControlEvents:UIControlEventTouchUpInside];
 id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();
 if(gpu){
 FrameView *back=[[FrameView alloc]initWithFrame:self.view.bounds device:gpu];
 back.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
 [back start];if(back.pipe)[self.view addSubview:back];
 }
 UIStackView *stack=[[UIStackView alloc]initWithArrangedSubviews:@[brand,title,card,self.go]];
 stack.axis=UILayoutConstraintAxisVertical;stack.spacing=20;stack.translatesAutoresizingMaskIntoConstraints=NO;
 [self.view addSubview:stack];
 UILayoutGuide *a=self.view.safeAreaLayoutGuide;
 NSLayoutConstraint *width=[stack.widthAnchor constraintEqualToAnchor:a.widthAnchor constant:-40];width.priority=UILayoutPriorityDefaultHigh;
 [NSLayoutConstraint activateConstraints:@[width,[stack.widthAnchor constraintLessThanOrEqualToConstant:480],[stack.centerXAnchor constraintEqualToAnchor:a.centerXAnchor],[stack.centerYAnchor constraintEqualToAnchor:a.centerYAnchor],[self.go.heightAnchor constraintEqualToConstant:54]]];
}
- (void)viewDidAppear:(BOOL)animated {
 [super viewDidAppear:animated];if(self.go.enabled)[self check];
}
- (void)check {
 self.go.enabled=NO;
 self.score.text=@"Идёт проверка…";
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
  unsigned long long tid=0;pthread_threadid_np(NULL,&tid);
  unsigned long long args[4]={clock_gettime_nsec_np(CLOCK_REALTIME)/100+116444736000000000ULL,(unsigned)tid,(unsigned)getpid(),clock_gettime_nsec_np(CLOCK_MONOTONIC)/100};
  unsigned stage=start_trace(args);
  unsigned int r[4]={0};run_all(r);
  NSString *count=[NSString stringWithFormat:@"%u из %u блоков",r[1],r[3]];
  NSString *message=r[3]==1?@"Синтетический тест оболочки.": [NSString stringWithFormat:@"Совпало %u из %u вычислений. %@",r[2],4*r[3],(stage && r[0])?@"CPUID пройден. Остановка перед _initterm_e. Интерфейс игры пока недоступен.":@"Начальный участок не прошёл проверку."];
  dispatch_async(dispatch_get_main_queue(), ^{
   self.score.text=count;self.status.text=message;self.go.enabled=YES;[self.go setTitle:@"Повторить" forState:UIControlStateNormal];
  });
 });
}
@end
@interface Delegate : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation Delegate
- (BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)opts {
 self.window=[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds];
 self.window.rootViewController=[Lab new];[self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(Delegate.class));}}
