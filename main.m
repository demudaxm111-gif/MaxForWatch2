#import <UIKit/UIKit.h>
#import <MultipeerConnectivity/MultipeerConnectivity.h>
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>

#import <AudioToolbox/AudioToolbox.h>
#import <CoreImage/CoreImage.h>
#include "voice.h"
static BOOL prefix9(NSData *d,const char *prefix){const uint8_t *b=d.bytes;return d.length>=3&&b[0]==(uint8_t)prefix[0]&&b[1]==(uint8_t)prefix[1]&&b[2]==(uint8_t)prefix[2];}
static const char *sig9="P9S",*audio9="P9A";
static void capture9(void *,AudioQueueRef,AudioQueueBufferRef,const AudioTimeStamp *,UInt32,const AudioStreamPacketDescription *);
static void play9(void *,AudioQueueRef,AudioQueueBufferRef);

#define Main(...) dispatch_async(dispatch_get_main_queue(), ^{ __VA_ARGS__ })
static NSString *str(id x){return [x isKindOfClass:NSString.class]?x:@"";}
static NSDictionary *obj(id x){return [x isKindOfClass:NSDictionary.class]?x:@{};}
static NSString *trim(NSString *s){return [str(s) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];}
static BOOL uid(NSString *s){return [[NSUUID alloc]initWithUUIDString:str(s)]!=nil;}
static UIColor *ink(void){return [UIColor colorWithRed:.065 green:.14 blue:.23 alpha:1];}
static UIColor *green(void){return [UIColor colorWithRed:.02 green:.42 blue:.37 alpha:1];}
static UIColor *mist(void){return [UIColor colorWithRed:.92 green:.96 blue:.97 alpha:1];}
static NSData *json(id o){return [NSJSONSerialization dataWithJSONObject:o options:0 error:nil];}
static NSString *path(void){return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"threads.json"];}
static NSString *clockTime(void){NSDateFormatter *f=[NSDateFormatter new];f.dateFormat=@"HH:mm";return [f stringFromDate:NSDate.date];}
static UIImage *thumb(NSData *bytes){
 if(!bytes.length)return nil;
 CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)bytes,NULL);if(!src)return nil;
 NSDictionary *o=@{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,(id)kCGImageSourceCreateThumbnailWithTransform:@YES,(id)kCGImageSourceThumbnailMaxPixelSize:@900};
 CGImageRef ref=CGImageSourceCreateThumbnailAtIndex(src,0,(__bridge CFDictionaryRef)o);CFRelease(src);
 if(!ref)return nil;UIImage *im=[UIImage imageWithCGImage:ref];CGImageRelease(ref);return im;
}
static NSData *blob(NSDictionary *m,NSString *kind){NSString *b=str(obj(obj(m[@"extra"])[kind])[@"_0"]);return b.length>40000||!b.length?nil:[[NSData alloc]initWithBase64EncodedString:b options:0];}
static NSString *label(NSString *k){return [k isEqual:@"photo"]?@"Фотография":[k isEqual:@"voice"]?@"Голосовое сообщение":@"Крестики-нолики";}
static NSDictionary *game(NSDictionary *m){return obj(obj(obj(m[@"extra"])[@"game"])[@"_0"]);}
static int winner(NSArray *moves){
 int b[9]={};int w[][3]={{0,1,2},{3,4,5},{6,7,8},{0,3,6},{1,4,7},{2,5,8},{0,4,8},{2,4,6}};
 int k=0;if(![moves isKindOfClass:NSArray.class]||moves.count>9)return -1;
 for(id n in moves){
  if(![n isKindOfClass:NSNumber.class]||[n integerValue]<0||[n integerValue]>8||[n doubleValue]!=[n integerValue]||b[[n intValue]])return -1;
  int p=k%2+1;b[[n intValue]]=p;k++;
  for(int j=0;j<8;j++)if(b[w[j][0]]==p&&b[w[j][1]]==p&&b[w[j][2]]==p)return k==moves.count?p:-1;
 }return k==9?3:0;
}
static BOOL valid(NSDictionary *m){
 if(!uid(m[@"id"])||![m[@"body"] isKindOfClass:NSString.class]||![m[@"ack"] isKindOfClass:NSNumber.class]||m[@"side"]||m[@"group"])return NO;
 if([m[@"ack"] boolValue])return !m[@"extra"]&&![m[@"body"] length];
 if(!m[@"extra"])return trim(m[@"body"]).length&&[m[@"body"] length]<=2000;
 if(obj(m[@"extra"]).count!=1)return NO;
 NSString *kind=[m[@"extra"] allKeys][0];if(![m[@"body"] isEqual:label(kind)])return NO;
 if([kind isEqual:@"game"]){NSDictionary *g=game(m);return [g[@"kind"] isEqual:@"grid"]&&uid(g[@"match"])&&winner(g[@"moves"])>=0;}
 NSData *d=blob(m,kind);if(!d||d.length>30000)return NO;
 if([kind isEqual:@"voice"])return d.length>12&&[[d subdataWithRange:NSMakeRange(4,4)] isEqualToData:[NSData dataWithBytes:"ftyp" length:4]];
 return [kind isEqual:@"photo"]&&d.length>=3&&prefix9(d,"\xff\xd8\xff")&&thumb(d)!=nil;
}
@interface Pad:UIViewController <AVCaptureVideoDataOutputSampleBufferDelegate,UITableViewDelegate,UITableViewDataSource,MCSessionDelegate,MCNearbyServiceBrowserDelegate,MCNearbyServiceAdvertiserDelegate,UITextFieldDelegate,UIImagePickerControllerDelegate,UINavigationControllerDelegate,AVAudioRecorderDelegate>{
 AVCaptureSession *camera;dispatch_queue_t cameraQueue;NSUInteger videoEpoch;
 UIImageView *remoteView;UIButton *cameraBtn;NSTimeInterval lastFrame,lastImage;CIContext *ctx;
 NSString *callID,*phase;NSUInteger callEpoch;BOOL muted,canCall;NSTimer *heart;NSTimeInterval lastPing;
 AudioQueueRef inputQ,outputQ;NSMutableData *micData,*playData;Predictor encoder;
 uint32_t tx,rx;UIButton *callButton,*muteButton;UIAlertController *incoming;
 MCPeerID *me,*other; MCSession *link; MCNearbyServiceBrowser *scan;MCNearbyServiceAdvertiser *adv;
 NSMutableDictionary *names,*history,*near; NSArray *contacts;
 NSString *myName,*selected; BOOL online; NSUInteger seq;
 UILabel *heading,*state,*titleText,*identity; UITableView *people,*chat; UITextField *input; UIView *side,*tools;
 UIButton *change,*connect,*send,*voice,*photo,*play,*refresh;
 AVAudioPlayer *player; AVAudioRecorder *rec; CGFloat kb;
 UIView *overlay; UIAlertController *invitation;
}
@end
@implementation Pad
-(void)stopVideo{
 videoEpoch++;AVCaptureSession *old=camera;camera=nil;
 if(old){dispatch_async(cameraQueue,^{[old stopRunning];});
 if(callID&&online){NSMutableData *d=[NSMutableData dataWithBytes:"V" length:1];[d appendData:[callID dataUsingEncoding:NSUTF8StringEncoding]];[self emit:d mode:MCSessionSendDataReliable];}}
 [cameraBtn setTitle:@"Камера" forState:UIControlStateNormal];
}
-(void)toggleVideo{
 if(camera){[self stopVideo];return;}
 if(![phase isEqual:@"live"])return;
 NSUInteger check=++videoEpoch;
 [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL ok){
 Main(if(check!=self->videoEpoch||![self->phase isEqual:@"live"])return;
 if(!ok){self->state.text=@"Нет доступа к камере.";return;}
 AVCaptureDevice *dev=nil;for(AVCaptureDevice *v in [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo])if(v.position==AVCaptureDevicePositionFront){dev=v;break;}
 AVCaptureDeviceInput *inCam=dev?[AVCaptureDeviceInput deviceInputWithDevice:dev error:nil]:nil;
 AVCaptureSession *cam=[AVCaptureSession new];cam.automaticallyConfiguresApplicationAudioSession=NO;
 if(!inCam||![cam canAddInput:inCam]){self->state.text=@"Нет фронтальной камеры";return;}
 [cam addInput:inCam];if([cam canSetSessionPreset:AVCaptureSessionPresetLow])cam.sessionPreset=AVCaptureSessionPresetLow;
 AVCaptureVideoDataOutput *stream=[AVCaptureVideoDataOutput new];
 stream.videoSettings=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)};stream.alwaysDiscardsLateVideoFrames=YES;
 if(![cam canAddOutput:stream])return;
 [cam addOutput:stream];[stream setSampleBufferDelegate:self queue:self->cameraQueue];
 AVCaptureConnection *c=[stream connectionWithMediaType:AVMediaTypeVideo];
 if(c.isVideoOrientationSupported)c.videoOrientation=AVCaptureVideoOrientationPortrait;
 self->camera=cam;
 [self->cameraBtn setTitle:@"Стоп видео" forState:UIControlStateNormal];
 dispatch_async(self->cameraQueue,^{[cam startRunning];}););
 }];
}
-(void)captureOutput:(AVCaptureOutput *)o didOutputSampleBuffer:(CMSampleBufferRef)sample fromConnection:(AVCaptureConnection *)connection{
 @autoreleasepool{
 NSTimeInterval now=[NSDate timeIntervalSinceReferenceDate];if(now-lastFrame<.2)return;lastFrame=now;
 CVPixelBufferRef buf=CMSampleBufferGetImageBuffer(sample);if(!buf)return;
 CIImage *im=[CIImage imageWithCVPixelBuffer:buf];if(!ctx)ctx=[CIContext contextWithOptions:nil];
 CGImageRef ref=[ctx createCGImage:im fromRect:im.extent];if(!ref)return;
 NSData *data=UIImageJPEGRepresentation([UIImage imageWithCGImage:ref],.38);CGImageRelease(ref);
 if(!data.length||data.length>27999)return;
 Main(if(!self->camera||![self->camera.outputs containsObject:o]||![self->phase isEqual:@"live"])return;
 NSMutableData *d=[NSMutableData dataWithBytes:"V" length:1];[d appendData:[self->callID dataUsingEncoding:NSUTF8StringEncoding]];[d appendData:data];[self emit:d mode:MCSessionSendDataUnreliable];);
 }
}
-(void)takePicture:(NSData *)d{
 if(![phase isEqual:@"live"]||d.length<37||d.length>28036)return;
 NSString *key=[[NSString alloc]initWithData:[d subdataWithRange:NSMakeRange(1,36)] encoding:NSUTF8StringEncoding];
 if(![key isEqual:callID])return;
 remoteView.image=d.length>37?thumb([d subdataWithRange:NSMakeRange(37,d.length-37)]):nil;
 remoteView.hidden=!remoteView.image;lastImage=[NSDate timeIntervalSinceReferenceDate];
}
-(BOOL)emit:(NSData *)d mode:(MCSessionSendDataMode)mode{
 if(!online||!link||!other)return NO;
 return [link sendData:d toPeers:@[other] withMode:mode error:nil];
}
-(BOOL)signal:(NSString *)k{
 if(!callID)return NO;
 NSMutableData *d=[NSMutableData dataWithBytes:sig9 length:3];
 [d appendData:json(@{@"id":callID,@"kind":k})];
 return [self emit:d mode:MCSessionSendDataReliable];
}
-(void)callUI{
 BOOL busy=callID!=nil;
 [callButton setTitle:busy?@"Завершить":@"Звонок" forState:UIControlStateNormal];
 callButton.enabled=online&&canCall;callButton.alpha=callButton.enabled?1:.4;
 cameraBtn.hidden=![phase isEqual:@"live"];muteButton.hidden=![phase isEqual:@"live"];
 [muteButton setTitle:muted?@"Вкл.":@"Микр." forState:UIControlStateNormal];
 if(busy)state.text=[phase isEqual:@"live"]?(muted?@"Микрофон выключен":@"Разговор • микрофон включён"):[phase isEqual:@"ring"]?@"Входящий звонок":@"Вызов…";
 photo.enabled=online&&!busy;voice.enabled=online&&!busy;voice.alpha=voice.enabled?1:.4;
}
-(void)muteMic{muted=!muted;[micData setLength:0];[self callUI];}
-(void)endCall:(BOOL)sendHang{
 if(sendHang&&callID)[self signal:@"hangup"];
 [self stopVideo];remoteView.image=nil;remoteView.hidden=YES;[heart invalidate];heart=nil;callEpoch++;phase=nil;callID=nil;
 if(incoming){[incoming dismissViewControllerAnimated:NO completion:nil];incoming=nil;}
 if(inputQ){AudioQueueDispose(inputQ,true);inputQ=NULL;}
 if(outputQ){AudioQueueDispose(outputQ,true);outputQ=NULL;}
 playData=nil;micData=nil;muted=NO;
 [AVAudioSession.sharedInstance setActive:NO error:nil];[self callUI];
 state.text=@"Звонок завершён";
}
-(void)sendSample:(AudioQueueBufferRef)buffer queue:(AudioQueueRef)q{
 if(q!=inputQ)return;
 if(!muted&&[phase isEqual:@"live"]){
  [micData appendBytes:buffer->mAudioData length:buffer->mAudioDataByteSize];
  while(micData.length>=320){
   uint8_t raw[106]={'P','9','A'};[[[NSUUID alloc]initWithUUIDString:callID] getUUIDBytes:raw+3];
   tx++;raw[19]=tx>>24;raw[20]=tx>>16;raw[21]=tx>>8;raw[22]=tx;
   enc(&encoder,micData.bytes,raw+23);[micData replaceBytesInRange:NSMakeRange(0,320) withBytes:NULL length:0];
   [self emit:[NSData dataWithBytes:raw length:106] mode:MCSessionSendDataUnreliable];
  }
 }
 AudioQueueEnqueueBuffer(q,buffer,0,NULL);
}
-(void)playSample:(AudioQueueBufferRef)b queue:(AudioQueueRef)q{
 if(q!=outputQ)return;
 b->mAudioDataByteSize=320;
 if(playData.length>=320){[playData getBytes:b->mAudioData length:320];[playData replaceBytesInRange:NSMakeRange(0,320) withBytes:NULL length:0];}
 else for(int i=0;i<160;i++)((volatile int16_t *)b->mAudioData)[i]=0;
 AudioQueueEnqueueBuffer(q,b,0,NULL);
}
-(BOOL)startSound{
 [player stop];AVAudioSession *a=AVAudioSession.sharedInstance;
 if(![a setCategory:AVAudioSessionCategoryPlayAndRecord withOptions:AVAudioSessionCategoryOptionDefaultToSpeaker error:nil]||![a setMode:AVAudioSessionModeVoiceChat error:nil]||![a setActive:YES error:nil])return NO;
 AudioStreamBasicDescription fmt={8000,kAudioFormatLinearPCM,kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked,2,1,2,1,16,0};
 micData=[NSMutableData data];playData=[NSMutableData data];tx=rx=0;encoder=(Predictor){0,0};
 if(AudioQueueNewInput(&fmt,capture9,(__bridge void *)self,CFRunLoopGetMain(),kCFRunLoopCommonModes,0,&inputQ)||
    AudioQueueNewOutput(&fmt,play9,(__bridge void *)self,CFRunLoopGetMain(),kCFRunLoopCommonModes,0,&outputQ))return NO;
 for(int i=0;i<4;i++){AudioQueueBufferRef b=NULL;
  if(AudioQueueAllocateBuffer(inputQ,320,&b)||AudioQueueEnqueueBuffer(inputQ,b,0,NULL))return NO;
  if(AudioQueueAllocateBuffer(outputQ,320,&b))return NO;[self playSample:b queue:outputQ];}
 return !AudioQueueStart(outputQ,NULL)&&!AudioQueueStart(inputQ,NULL);
}
-(void)beat{
 if([NSDate timeIntervalSinceReferenceDate]-lastImage>3)remoteView.hidden=YES;
 if([NSDate timeIntervalSinceReferenceDate]-lastPing>12){[self endCall:YES];state.text=@"Связь потеряна";return;}[self signal:@"ping"];
}
-(void)live:(BOOL)reply{
 if(![self startSound]||(reply&&![self signal:@"answer"])){[self endCall:YES];state.text=@"Проверьте микрофон и соединение.";return;}
 phase=@"live";lastPing=[NSDate timeIntervalSinceReferenceDate];heart=[NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(beat) userInfo:nil repeats:YES];[self callUI];
}
-(void)timeout{
 NSUInteger n=++callEpoch;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,35LL*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(self->callEpoch==n&&self->callID&&![self->phase isEqual:@"live"]){[self endCall:YES];self->state.text=@"Нет ответа";}});
}
-(void)permission:(BOOL)outgoing{
 NSUInteger n=callEpoch;
 [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL ok){
  Main(if(n!=self->callEpoch||!self->callID)return;
  if(!ok){[self endCall:YES];self->state.text=@"Разрешите микрофон в настройках.";return;}
  if(outgoing){self->phase=@"dial";if(![self signal:@"ring"])[self endCall:NO];}
  else [self live:YES];);
 }];
}
-(void)dialVoice{
 if(callID){[self endCall:YES];return;}if(!online||rec||!canCall)return;
 callID=NSUUID.UUID.UUIDString;phase=@"permission";[self timeout];[self callUI];[self permission:YES];
}
-(void)voiceData:(NSData *)d{
 if(prefix9(d,"P9H")){canCall=YES;[self callUI];return;}
 if(!canCall)return;
 if(prefix9(d,audio9)&&d.length==106&&[phase isEqual:@"live"]){
  const uint8_t *b=d.bytes;NSString *ident=[[[NSUUID alloc]initWithUUIDBytes:b+3] UUIDString];if(![ident isEqual:callID])return;
  uint32_t n=((uint32_t)b[19]<<24)|(b[20]<<16)|(b[21]<<8)|b[22];if(n<=rx)return;
  int16_t pcm[160];if(!dec(b+23,pcm))return;
  lastPing=[NSDate timeIntervalSinceReferenceDate];rx=n;
  if(playData.length>=320*10)[playData replaceBytesInRange:NSMakeRange(0,320) withBytes:NULL length:0];[playData appendBytes:pcm length:320];return;
 }
 if(!prefix9(d,sig9)||d.length>260)return;
 NSDictionary *o=obj([NSJSONSerialization JSONObjectWithData:[d subdataWithRange:NSMakeRange(3,d.length-3)] options:0 error:nil]);
 NSString *k=str(o[@"kind"]),*cid=str(o[@"id"]);if(!uid(cid))return;
 if([k isEqual:@"ring"]){
  if(callID||rec||self.presentedViewController)return;
  callID=cid;phase=@"ring";[self timeout];[self callUI];AudioServicesPlaySystemSound(1007);
  incoming=[UIAlertController alertControllerWithTitle:@"Входящий звонок" message:names[selected] preferredStyle:UIAlertControllerStyleAlert];
  [incoming addAction:[UIAlertAction actionWithTitle:@"Ответить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act){if(![self->callID isEqual:cid])return;self->incoming=nil;[self permission:NO];}]];
  [incoming addAction:[UIAlertAction actionWithTitle:@"Отклонить" style:UIAlertActionStyleCancel handler:^(UIAlertAction *act){if([self->callID isEqual:cid]){self->incoming=nil;[self endCall:YES];}}]];
  [self presentViewController:incoming animated:YES completion:nil];return;
 }
 if(![cid isEqual:callID])return;
 if([k isEqual:@"hangup"])[self endCall:NO];
 if([k isEqual:@"answer"]&&[phase isEqual:@"dial"])[self live:NO];
 if([k isEqual:@"ping"])lastPing=[NSDate timeIntervalSinceReferenceDate];
}
-(UILabel *)lab:(NSString *)s size:(int)sz parent:(UIView *)parent{
 UILabel *l=[UILabel new];l.font=[UIFont systemFontOfSize:sz weight:UIFontWeightSemibold];l.textColor=ink();l.text=s;[parent addSubview:l];return l;
}
-(UIButton *)btn:(NSString *)s action:(SEL)a parent:(UIView *)p{
 UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];[b setTitle:s forState:UIControlStateNormal];[b setTitleColor:green() forState:UIControlStateNormal];b.titleLabel.font=[UIFont boldSystemFontOfSize:15];b.backgroundColor=mist();b.layer.cornerRadius=11;[b addTarget:self action:a forControlEvents:UIControlEventTouchUpInside];[p addSubview:b];return b;
}
-(UITableView *)table:(UIView *)p{
 UITableView *v=[UITableView new];v.delegate=self;v.dataSource=self;v.tableFooterView=[UIView new];v.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;v.separatorStyle=UITableViewCellSeparatorStyleNone;v.rowHeight=UITableViewAutomaticDimension;v.estimatedRowHeight=66;[p addSubview:v];return v;
}
-(void)viewDidLoad{
 [super viewDidLoad];self.view.backgroundColor=UIColor.whiteColor;side=[UIView new];side.backgroundColor=ink();[self.view addSubview:side];
 heading=[self lab:@"Рядом" size:30 parent:side];heading.textColor=UIColor.whiteColor;
 identity=[self lab:@"" size:14 parent:side];identity.textColor=mist();
 people=[self table:side];people.backgroundColor=ink();people.rowHeight=68;
 change=[self btn:@"Моё имя" action:@selector(renameMe) parent:side];refresh=[self btn:@"Поиск" action:@selector(start) parent:side];
 titleText=[self lab:@"Кто рядом?" size:23 parent:self.view];state=[self lab:@"Включите Wi-Fi и Bluetooth на двух устройствах." size:14 parent:self.view];state.textColor=green();state.numberOfLines=2;
 connect=[self btn:@"Связаться" action:@selector(dial) parent:self.view];
 chat=[self table:self.view];chat.backgroundColor=mist();
 tools=[UIView new];[self.view addSubview:tools];input=[UITextField new];input.borderStyle=UITextBorderStyleRoundedRect;input.delegate=self;input.returnKeyType=UIReturnKeySend;input.placeholder=@"Сообщение";[tools addSubview:input];
 send=[self btn:@"Отправить" action:@selector(submit) parent:tools];send.backgroundColor=green();[send setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
 cameraQueue=dispatch_queue_create("ryadom.camera",DISPATCH_QUEUE_SERIAL);
 remoteView=[UIImageView new];remoteView.contentMode=UIViewContentModeScaleAspectFit;remoteView.backgroundColor=ink();remoteView.hidden=YES;remoteView.clipsToBounds=YES;remoteView.layer.cornerRadius=14;[self.view addSubview:remoteView];
 cameraBtn=[self btn:@"Камера" action:@selector(toggleVideo) parent:side];
 callButton=[self btn:@"Звонок" action:@selector(dialVoice) parent:tools];muteButton=[self btn:@"Микр." action:@selector(muteMic) parent:tools];
 voice=[self btn:@"Голос" action:@selector(record) parent:tools];photo=[self btn:@"Фото" action:@selector(choose) parent:tools];play=[self btn:@"Крестики-нолики" action:@selector(newGame) parent:tools];
 NSUserDefaults *u=NSUserDefaults.standardUserDefaults;myName=[u stringForKey:@"name"]?:@"iPad";
 NSData *saved=[u dataForKey:@"peer"];if(saved)@try{me=[NSKeyedUnarchiver unarchiveObjectWithData:saved];}@catch(NSException *ex){}
 if(!me){me=[[MCPeerID alloc]initWithDisplayName:NSUUID.UUID.UUIDString];[u setObject:[NSKeyedArchiver archivedDataWithRootObject:me] forKey:@"peer"];}
 names=[[u dictionaryForKey:@"names"]mutableCopy]?:[NSMutableDictionary new];near=[NSMutableDictionary new];
 NSData *d=[NSData dataWithContentsOfFile:path()];history=d?[NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:nil]:nil;
 if(!history){history=[NSMutableDictionary new];if(d)[NSFileManager.defaultManager moveItemAtPath:path() toPath:[path() stringByAppendingString:NSUUID.UUID.UUIDString] error:nil];}
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(away) name:UIApplicationDidEnterBackgroundNotification object:nil];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(start) name:UIApplicationWillEnterForegroundNotification object:nil];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(stopVideo) name:UIApplicationWillResignActiveNotification object:nil];
 [self start];
}
-(void)viewDidLayoutSubviews{
 [super viewDidLayoutSubviews];CGFloat w=self.view.bounds.size.width,h=self.view.bounds.size.height,l=MIN(295,w*.32),r=w-l;
 side.frame=CGRectMake(0,0,l,h);heading.frame=CGRectMake(18,30,l-25,40);identity.frame=CGRectMake(18,73,l-24,24);
 people.frame=CGRectMake(0,112,l,MAX(20,h-180-kb));change.frame=CGRectMake(10,h-56-kb,l/2-14,38);refresh.frame=CGRectMake(l/2+4,h-56-kb,l/2-14,38);
 titleText.frame=CGRectMake(l+16,27,r-150,35);connect.frame=CGRectMake(w-125,28,112,36);state.frame=CGRectMake(l+16,64,r-26,42);
 chat.frame=CGRectMake(l,110,r,MAX(30,h-218-kb));tools.frame=CGRectMake(l,h-108-kb,r,108);
 remoteView.frame=CGRectMake(w-177,116,162,210);cameraBtn.frame=CGRectMake(12,h-kb-104,l-24,38);
 photo.frame=CGRectMake(10,7,60,36);voice.frame=CGRectMake(76,7,65,36);play.frame=CGRectMake(147,7,145,36);callButton.frame=CGRectMake(298,7,102,36);muteButton.frame=CGRectMake(406,7,70,36);
 input.frame=CGRectMake(12,52,r-145,42);send.frame=CGRectMake(r-122,52,110,42);overlay.frame=self.view.bounds;
}
-(void)keyboard:(NSNotification *)n{CGRect f=[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];kb=CGRectGetHeight(CGRectIntersection(self.view.bounds,[self.view convertRect:f fromView:nil]));[self.view setNeedsLayout];[self.view layoutIfNeeded];[self bottom];}
-(void)bottom{NSInteger c=[chat numberOfRowsInSection:0];if(c>0)[chat scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:c-1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:NO];}
-(void)refreshUI{
 NSMutableSet *keys=[NSMutableSet setWithArray:near.allKeys];[keys addObjectsFromArray:history.allKeys];if(other)[keys addObject:other.displayName];
 contacts=[keys.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a,NSString *b){
  if(!!self->near[a]!=!!self->near[b])return self->near[a]?NSOrderedAscending:NSOrderedDescending;
  return [self->names[a] localizedCaseInsensitiveCompare:self->names[b]];
 }];
 identity.text=[NSString stringWithFormat:@"%@  ·  %@",myName,[me.displayName substringToIndex:4]];
 titleText.text=selected?names[selected]:@"Кто рядом?";
 BOOL live=online&&[selected isEqual:other.displayName];
 for(UIControl *u in @[input,send,play,voice,photo]){u.enabled=live;u.alpha=live?1:.4;}
 [connect setTitle:link?@"Отключить":@"Связаться" forState:UIControlStateNormal];
 connect.enabled=link||near[selected?:@""];connect.alpha=connect.enabled?1:.4;
 state.text=live?@"На связи  •  без интернета":link?@"Устанавливаем соединение…":near[selected?:@""]?@"Нажмите «Связаться» и дождитесь подтверждения.":selected?@"История на iPad. Собеседник вне сети.":near.count?@"Выберите собеседника слева.":@"Откройте «Рядом» на двух устройствах. Включите Wi-Fi и Bluetooth.";
 [people reloadData];[chat reloadData];[self callUI];
}
-(NSInteger)tableView:(UITableView *)v numberOfRowsInSection:(NSInteger)section{return v==people?contacts.count:[history[selected?:@""] count];}
-(UITableViewCell *)tableView:(UITableView *)v cellForRowAtIndexPath:(NSIndexPath *)i{
 UITableViewCell *c=[v dequeueReusableCellWithIdentifier:@"cell"];if(!c)c=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
 c.selectionStyle=UITableViewCellSelectionStyleNone;c.textLabel.font=[UIFont systemFontOfSize:17];c.detailTextLabel.font=[UIFont systemFontOfSize:13];c.textLabel.numberOfLines=0;
 if(v==people){
  NSString *key=contacts[i.row];c.textLabel.text=names[key];c.textLabel.textColor=UIColor.whiteColor;c.textLabel.numberOfLines=1;
  c.detailTextLabel.textColor=[UIColor colorWithRed:.53 green:.93 blue:.84 alpha:1];
  c.detailTextLabel.text=[NSString stringWithFormat:@"%@  •  %@",[key substringToIndex:4],near[key]?@"Рядом":@"История"];
  c.backgroundColor=[selected isEqual:key]?green():ink();
 }else{
  NSDictionary *m=history[selected][i.row];BOOL mine=[m[@"mine"] boolValue];c.backgroundColor=mine?[UIColor colorWithRed:.86 green:.97 blue:.93 alpha:1]:UIColor.whiteColor;
  c.textLabel.textColor=ink();c.detailTextLabel.textColor=green();c.textLabel.text=m[@"body"];
  if(game(m).count)c.textLabel.text=[NSString stringWithFormat:@"Крестики-нолики  ·  ход %lu  ›",(unsigned long)[game(m)[@"moves"] count]];
  else if(m[@"extra"])c.textLabel.text=[m[@"body"] stringByAppendingString:@"   ›"];
  c.detailTextLabel.text=[NSString stringWithFormat:@"%@   %@   %@",mine?@"Вы":names[selected],m[@"time"],mine?([m[@"ok"] boolValue]?@"✓✓":@"Нет подтверждения"):@""];
 }
 return c;
}
-(void)tableView:(UITableView *)v didSelectRowAtIndexPath:(NSIndexPath *)i{
 if(v==people){
  if(link&&![other.displayName isEqual:contacts[i.row]]){state.text=@"Сначала отключите текущий чат.";return;}
  if(![selected isEqual:contacts[i.row]])input.text=@"";selected=contacts[i.row];[self refreshUI];[self bottom];return;
 }
 NSDictionary *m=history[selected][i.row];[self.view endEditing:YES];
 if(game(m).count){[self board:m];return;}
 NSData *d=blob(m,@"voice");if(d){
  if(rec||callID)return;
  if(player.playing){[player stop];return;}
  [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nil];
  player=[[AVAudioPlayer alloc]initWithData:d error:nil];if(![player play])state.text=@"Не удалось воспроизвести запись.";return;
 }
 UIImage *im=thumb(blob(m,@"photo"));if(im){
  UIImageView *view=[[UIImageView alloc]initWithImage:im];view.contentMode=UIViewContentModeScaleAspectFit;view.backgroundColor=UIColor.blackColor;view.userInteractionEnabled=YES;
  [view addGestureRecognizer:[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(closeOverlay)]];overlay=view;overlay.frame=self.view.bounds;[self.view addSubview:overlay];
 }
}
-(void)closeOverlay{[overlay removeFromSuperview];overlay=nil;}
-(void)renameMe{
 if(link){state.text=@"Сначала отключите чат.";return;}
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Моё имя" message:@"Его видят пользователи поблизости" preferredStyle:UIAlertControllerStyleAlert];
 [a addTextFieldWithConfigurationHandler:^(UITextField *t){t.text=self->myName;}];__weak UIAlertController *w=a;
 [a addAction:[UIAlertAction actionWithTitle:@"Сохранить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act){
  NSString *s=trim(w.textFields.firstObject.text);if(s.length&&s.length<=24&&!self->link){self->myName=s;[NSUserDefaults.standardUserDefaults setObject:s forKey:@"name"];[self start];}else self->state.text=@"Имя — от 1 до 24 символов.";
 }]];
 [a addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
-(void)drop{
 if(callID)[self endCall:YES];canCall=NO;link.delegate=nil;[link disconnect];link=nil;online=NO;other=nil;seq++;[self closeOverlay];
 if(invitation){[invitation dismissViewControllerAnimated:NO completion:nil];invitation=nil;}
 [player stop];rec.delegate=nil;[rec stop];[rec deleteRecording];rec=nil;[voice setTitle:@"Голос" forState:UIControlStateNormal];[self refreshUI];
}
-(void)away{[scan stopBrowsingForPeers];[adv stopAdvertisingPeer];scan=nil;adv=nil;[self drop];}
-(void)start{
 if(link)return;
 [scan stopBrowsingForPeers];[adv stopAdvertisingPeer];[near removeAllObjects];
 adv=[[MCNearbyServiceAdvertiser alloc]initWithPeer:me discoveryInfo:@{@"name":myName} serviceType:@"ryadom-msg"];adv.delegate=self;[adv startAdvertisingPeer];
 scan=[[MCNearbyServiceBrowser alloc]initWithPeer:me serviceType:@"ryadom-msg"];scan.delegate=self;[scan startBrowsingForPeers];[self refreshUI];
}
-(void)browser:(MCNearbyServiceBrowser *)b foundPeer:(MCPeerID *)p withDiscoveryInfo:(NSDictionary *)info{
 Main(if(b!=self->scan||[p isEqual:self->me]||!uid(p.displayName))return;
 NSString *name=trim(info[@"name"]);if(!name.length||name.length>48)return;
 self->near[p.displayName]=p;self->names[p.displayName]=name;[self refreshUI];);
}
-(void)browser:(MCNearbyServiceBrowser *)b lostPeer:(MCPeerID *)p{Main(if(b==self->scan){[self->near removeObjectForKey:p.displayName];[self refreshUI];});}
-(void)browser:(MCNearbyServiceBrowser *)b didNotStartBrowsingForPeers:(NSError *)error{Main(self->state.text=@"Поиск не запустился. Проверьте Wi-Fi.";);}
-(void)advertiser:(MCNearbyServiceAdvertiser *)a didNotStartAdvertisingPeer:(NSError *)error{Main(self->state.text=@"Устройство не видно другим. Повторите поиск.";);}
-(void)prepare:(MCPeerID *)p{
 [self closeOverlay];if(![selected isEqual:p.displayName])input.text=@"";
 other=p;selected=p.displayName;link=[[MCSession alloc]initWithPeer:me securityIdentity:nil encryptionPreference:MCEncryptionRequired];link.delegate=self;
 NSUInteger token=++seq;[self refreshUI];[self bottom];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(token==self->seq&&!self->online){[self drop];self->state.text=@"Время ожидания истекло.";}});
}
-(void)dial{
 if(link){[self drop];return;}MCPeerID *p=near[selected?:@""];if(!p)return;
 [self prepare:p];[scan invitePeer:p toSession:link withContext:[myName dataUsingEncoding:NSUTF8StringEncoding] timeout:30];
}
-(void)advertiser:(MCNearbyServiceAdvertiser *)a didReceiveInvitationFromPeer:(MCPeerID *)p withContext:(NSData *)d invitationHandler:(void (^)(BOOL,MCSession *))reply{
 Main(NSString *n=d.length<=512&&d.length?trim([[NSString alloc]initWithData:d encoding:NSUTF8StringEncoding]):nil;
 if(a!=self->adv||self->link||self.presentedViewController||!uid(p.displayName)||!n.length||n.length>48){reply(NO,nil);return;}
 self->names[p.displayName]=n;[self prepare:p];MCSession *s=self->link;
 UIAlertController *q=[UIAlertController alertControllerWithTitle:@"Подключиться?" message:[NSString stringWithFormat:@"%@  ·  %@",n,[p.displayName substringToIndex:4]] preferredStyle:UIAlertControllerStyleAlert];self->invitation=q;
 [q addAction:[UIAlertAction actionWithTitle:@"Принять" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act){if(s!=self->link){reply(NO,nil);return;}self->invitation=nil;reply(YES,s);}]];
 [q addAction:[UIAlertAction actionWithTitle:@"Отклонить" style:UIAlertActionStyleCancel handler:^(UIAlertAction *act){reply(NO,nil);self->invitation=nil;if(s==self->link)[self drop];}]];
 [self presentViewController:q animated:YES completion:nil];);
}
-(void)session:(MCSession *)s peer:(MCPeerID *)p didChangeState:(MCSessionState)st{
 Main(if(self->link!=s||![self->other isEqual:p])return;
 if(st==MCSessionStateConnected){
 self->online=YES;[self emit:[NSData dataWithBytes:"P9H" length:3] mode:MCSessionSendDataReliable];if(!self->history[p.displayName])self->history[p.displayName]=[NSMutableArray new];
 [NSUserDefaults.standardUserDefaults setObject:self->names forKey:@"names"];[self refreshUI];[self bottom];
 }else if(st==MCSessionStateNotConnected){[self drop];self->state.text=@"Связь завершена.";});
}
-(void)session:(MCSession *)s didReceiveStream:(NSInputStream *)stream withName:(NSString *)name fromPeer:(MCPeerID *)peer{[stream close];}
-(void)session:(MCSession *)s didStartReceivingResourceWithName:(NSString *)n fromPeer:(MCPeerID *)p withProgress:(NSProgress *)prog{}
-(void)session:(MCSession *)s didFinishReceivingResourceWithName:(NSString *)n fromPeer:(MCPeerID *)p atURL:(NSURL *)url withError:(NSError *)err{}
-(BOOL)store{
 NSData *d=json(history);return [d writeToFile:path() options:NSDataWritingAtomic|NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}
-(BOOL)wire:(NSDictionary *)packet{
 if(!online||!other||!link)return NO;
 NSData *d=json(packet);return d.length>0&&d.length<64000&&[link sendData:d toPeers:@[other] withMode:MCSessionSendDataReliable error:nil];
}
-(NSDictionary *)latest:(NSString *)match{
 for(NSDictionary *m in [history[selected] reverseObjectEnumerator])if([game(m)[@"match"] isEqual:match])return m;
 return nil;
}
-(BOOL)append:(NSDictionary *)packet mine:(BOOL)mine{
 NSMutableArray *list=history[selected];if(!list||!valid(packet))return NO;
 NSDictionary *g=game(packet);
 if(g.count){
  NSDictionary *last=[self latest:g[@"match"]];NSArray *moves=g[@"moves"],*prev=game(last)[@"moves"];
  if(!last&&moves.count)return NO;
  if(last&&([last[@"mine"] boolValue]==mine||moves.count!=prev.count+1||![[moves subarrayWithRange:NSMakeRange(0,prev.count)] isEqual:prev]))return NO;
 }
 NSMutableDictionary *m=[packet mutableCopy];m[@"mine"]=@(mine);m[@"time"]=clockTime();[list addObject:m];
 if(![self store]){[list removeLastObject];state.text=@"Не удалось сохранить сообщение.";return NO;}
 [chat reloadData];[self bottom];if(g.count)[self closeOverlay];return YES;
}
-(void)session:(MCSession *)s didReceiveData:(NSData *)d fromPeer:(MCPeerID *)p{
 if(!d.length||d.length>65536)return;
 if(((const uint8_t *)d.bytes)[0]==0x56){Main(if(s==self->link&&self->online&&[p isEqual:self->other])[self takePicture:d];);return;}
 if(prefix9(d,"P9H")||prefix9(d,sig9)||prefix9(d,audio9)){Main(if(s==self->link&&self->online&&[p isEqual:self->other])[self voiceData:d];);return;}
 NSDictionary *m=obj([NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:nil]);if(!valid(m))return;
 Main(if(self->link!=s||!self->online||![self->other isEqual:p])return;
 BOOL ack=[m[@"ack"] boolValue];BOOL found=NO;
 for(NSMutableDictionary *entry in self->history[self->selected]){
  if([entry[@"id"] isEqual:m[@"id"]]){
   found=YES;if(ack&&[entry[@"mine"] boolValue]){entry[@"ok"]=@YES;[self store];[self->chat reloadData];}
   break;
  }
 }
 if(!ack&&(found||[self append:m mine:NO]))[self wire:@{@"id":m[@"id"],@"body":@"",@"ack":@YES}];);
}
-(BOOL)post:(NSString *)text kind:(NSString *)kind content:(id)payload{
 if(!online)return NO;
 NSMutableDictionary *m=[@{@"id":NSUUID.UUID.UUIDString,@"body":text,@"ack":@NO} mutableCopy];
 if(kind&&payload)m[@"extra"]=@{kind:@{@"_0":payload}};
 if(![self append:m mine:YES])return NO;
 if(![self wire:m]){state.text=@"Не удалось отправить. Проверьте соединение.";return NO;}
 return YES;
}
-(void)submit{
 NSString *s=trim(input.text);if(!s.length)return;if(s.length>2000){state.text=@"Максимум 2000 символов.";return;}
 if([self post:s kind:nil content:nil])input.text=@"";
}
-(BOOL)textFieldShouldReturn:(UITextField *)field{[self submit];return NO;}
-(void)choose{
 if(!online||rec||callID)return;[self.view endEditing:YES];
 UIImagePickerController *picker=[UIImagePickerController new];picker.delegate=self;picker.sourceType=UIImagePickerControllerSourceTypePhotoLibrary;
 picker.modalPresentationStyle=UIModalPresentationPopover;picker.popoverPresentationController.sourceView=photo;picker.popoverPresentationController.sourceRect=photo.bounds;
 [self presentViewController:picker animated:YES completion:nil];
}
-(void)imagePickerControllerDidCancel:(UIImagePickerController *)picker{[self dismissViewControllerAnimated:YES completion:nil];}
-(void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info{
 UIImage *im=info[UIImagePickerControllerOriginalImage];MCSession *s=link;
 [self dismissViewControllerAnimated:YES completion:^{
 if(!im||s!=self->link||!self->online)return;
 NSData *data=nil;
 for(int size=640;size>=120;size=size*3/4){
 CGFloat k=MIN(1,size/MAX(im.size.width,im.size.height));CGSize target=CGSizeMake(MAX(1,im.size.width*k),MAX(1,im.size.height*k));
 UIGraphicsBeginImageContextWithOptions(target,YES,1);[im drawInRect:(CGRect){CGPointZero,target}];data=UIImageJPEGRepresentation(UIGraphicsGetImageFromCurrentImageContext(),.58);UIGraphicsEndImageContext();if(data.length&&data.length<=30000)break;}
 if(!data.length||data.length>30000){self->state.text=@"Не удалось сжать снимок.";return;}
 NSString *photo64=[data base64EncodedStringWithOptions:0];
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Отправить фото?" message:self->names[self->selected] preferredStyle:UIAlertControllerStyleAlert];
 [a addAction:[UIAlertAction actionWithTitle:@"Отправить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act){if(s==self->link)[self post:label(@"photo") kind:@"photo" content:photo64];}]];
 [a addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
 }];
}
-(void)record{
 if(callID)return;if(rec){[rec stop];return;}if(!online)return;
 MCSession *s=link;
 [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL ok){
 Main(if(s!=self->link||self->callID||self->rec)return;if(!ok){self->state.text=@"Разрешите микрофон в настройках.";return;}
 [self->player stop];AVAudioSession *a=AVAudioSession.sharedInstance;
 if(![a setCategory:AVAudioSessionCategoryRecord error:nil]||![a setActive:YES error:nil]){self->state.text=@"Микрофон недоступен.";return;}
 NSURL *u=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"voice.m4a"]];
 NSDictionary *cfg=@{AVFormatIDKey:@(kAudioFormatMPEG4AAC),AVSampleRateKey:@16000,AVNumberOfChannelsKey:@1,AVEncoderBitRateKey:@16000};
 self->rec=[[AVAudioRecorder alloc]initWithURL:u settings:cfg error:nil];self->rec.delegate=self;
 if(![self->rec recordForDuration:10]){self->rec=nil;self->state.text=@"Ошибка записи.";[a setActive:NO error:nil];return;}
 [self->voice setTitle:@"Стоп" forState:UIControlStateNormal];self->state.text=@"Идёт запись до 10 секунд. Затем подтвердите отправку.";);
 }];
}
-(void)audioRecorderDidFinishRecording:(AVAudioRecorder *)r successfully:(BOOL)ok{
 if(r!=rec)return;NSData *d=[NSData dataWithContentsOfURL:r.url];[r deleteRecording];rec=nil;[AVAudioSession.sharedInstance setActive:NO error:nil];
 [voice setTitle:@"Голос" forState:UIControlStateNormal];[self refreshUI];if(!ok||d.length<12||d.length>30000){state.text=@"Повторите запись покороче.";return;}
 MCSession *s=link;UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Отправить запись?" message:names[selected] preferredStyle:UIAlertControllerStyleAlert];
 [a addAction:[UIAlertAction actionWithTitle:@"Отправить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act){if(s==self->link)[self post:label(@"voice") kind:@"voice" content:[d base64EncodedStringWithOptions:0]];}]];
 [a addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
-(void)newGame{
 if(!online)return;
 NSDictionary *g=@{@"match":NSUUID.UUID.UUIDString,@"kind":@"grid",@"moves":@[]};
 if([self post:label(@"game") kind:@"game" content:g])[self board:[self latest:g[@"match"]]];
}
-(void)board:(NSDictionary *)m{
 [self closeOverlay];[self.view endEditing:YES];
 m=[self latest:game(m)[@"match"]];NSArray *moves=game(m)[@"moves"];int result=winner(moves);if(result<0)return;
 BOOL turn=online&&![m[@"mine"] boolValue]&&!result;
 overlay=[UIView new];overlay.frame=self.view.bounds;overlay.backgroundColor=[ink() colorWithAlphaComponent:.9];[self.view addSubview:overlay];
 UIView *card=[[UIView alloc]initWithFrame:CGRectMake(0,0,350,460)];card.center=overlay.center;card.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin|UIViewAutoresizingFlexibleTopMargin|UIViewAutoresizingFlexibleBottomMargin;card.backgroundColor=UIColor.whiteColor;card.layer.cornerRadius=25;[overlay addSubview:card];
 UILabel *l=[self lab:result?@[@"",@"Выиграл X",@"Выиграл O",@"Ничья"][result]:turn?@"Ваш ход":@"Ход собеседника" size:23 parent:card];l.frame=CGRectMake(20,0,310,64);l.textAlignment=NSTextAlignmentCenter;
 for(int i=0;i<9;i++){
 NSUInteger k=[moves indexOfObject:@(i)];UIButton *b=[self btn:k==NSNotFound?@"":k%2?@"O":@"X" action:@selector(move:) parent:card];
 b.tag=i;b.accessibilityIdentifier=game(m)[@"match"];b.titleLabel.font=[UIFont boldSystemFontOfSize:38];b.enabled=turn&&k==NSNotFound;[b setTitleColor:green() forState:UIControlStateDisabled];
 b.frame=CGRectMake(22+104*(i%3),66+104*(i/3),98,98);}
 [self btn:@"К переписке" action:@selector(closeOverlay) parent:card].frame=CGRectMake(22,390,306,46);
}
-(void)move:(UIButton *)button{
 NSString *key=button.accessibilityIdentifier;NSMutableDictionary *g=[game([self latest:key]) mutableCopy];
 g[@"moves"]=[g[@"moves"] arrayByAddingObject:@(button.tag)];
 if([self post:label(@"game") kind:@"game" content:g])[self board:[self latest:key]];
}
@end
static void capture9(void *user,AudioQueueRef q,AudioQueueBufferRef b,const AudioTimeStamp *t,UInt32 n,const AudioStreamPacketDescription *p){[(__bridge Pad *)user sendSample:b queue:q];}
static void play9(void *user,AudioQueueRef q,AudioQueueBufferRef b){[(__bridge Pad *)user playSample:b queue:q];}
@interface App:UIResponder<UIApplicationDelegate>
@property(strong,nonatomic) UIWindow *window;
@end
@implementation App
-(BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)opts{
 self.window=[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds];self.window.rootViewController=[Pad new];[self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(App.class));}}
