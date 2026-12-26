import SwiftUI
import Network
import CoreMotion
import CoreImage.CIFilterBuiltins

func wifi() -> String? {
 var ptr: UnsafeMutablePointer<ifaddrs>?
 guard getifaddrs(&ptr)==0, ptr != nil else {return nil}
 defer {freeifaddrs(ptr)}
 var it=ptr
 while let p=it {
  it=p.pointee.ifa_next
  guard let a=p.pointee.ifa_addr, a.pointee.sa_family==UInt8(AF_INET), String(cString:p.pointee.ifa_name)=="en0" else {continue}
  var name=[CChar](repeating:0,count:128)
  if getnameinfo(a,socklen_t(a.pointee.sa_len),&name,128,nil,0,NI_NUMERICHOST)==0 {return String(cString:name)}
 }
 return nil
}
func qr(_ text:String)->UIImage? {
 let f=CIFilter.qrCodeGenerator();f.message=Data(text.utf8)
 guard let img=f.outputImage?.transformed(by:CGAffineTransform(scaleX:7,y:7)),
 let cg=CIContext().createCGImage(img,from:img.extent) else{return nil}
 return UIImage(cgImage:cg)
}
final class Room: ObservableObject {
 @Published var url=""; @Published var note=""; @Published var connected=false; @Published var second=false
 @Published var mode=0; @Published var tilt=false; @Published var axis=0.0
 @Published var pcActive=false
 @Published var buttons=Set<Int>()
 var pcMode=false,pcLast=0.0,leftX=0.0,leftY=0.0,rightX=0.0,rightY=0.0,axisY=0.0,peerY=0.0
 func releaseControls(){leftX=0;leftY=0;rightX=0;rightY=0;buttons=[];axis=0;axisY=0}
 var peer=0.0,round=0,started=false
 var listener:NWListener?
 var clients=[ObjectIdentifier:NWConnection]()
 var token="",tv=0.0,player=0.0,peerID="",ticket=""
 var motion=CMMotionManager()
 var clock:Double { ProcessInfo.processInfo.systemUptime }
 func refresh(){
  let pc=pcLast>0 && clock-pcLast<1.2
  if pcActive != pc {pcActive=pc;if !pc {releaseControls()}}
  let a=tv>0 && clock-tv<3,b=player>0 && clock-player<2
  if connected != a {connected=a}
  if second != b {second=b}
  if !b {peerID="";peer=0}
 }
 func start(){
  stop()
  guard let ip=wifi() else {note="Подключи iPhone к Wi-Fi и повтори.";return}
  let params=NWParameters.tcp
  params.requiredInterfaceType = .wifi
  token=String(Int.random(in:100000...999999))
  ticket=UUID().uuidString
  do {
   let l=try NWListener(using:params,on:8080)
   listener=l;note="Открываю комнату…"
   l.stateUpdateHandler = { [weak self,weak l] state in
    guard let self=self,let l=l,self.listener === l else{return}
    switch state {
    case .ready:self.url="http://"+ip+":8080/"+self.token;self.note=""
    case .failed(_):self.stop();self.note="Нет доступа к сети или порт занят. Проверь разрешение локальной сети."
    case .waiting(_):self.note="Ожидание Wi-Fi и разрешения локальной сети"
    default:break
    }
   }
   l.newConnectionHandler = { [weak self] c in
    guard let self=self,self.clients.count<24 else{c.cancel();return}
    let id=ObjectIdentifier(c);self.clients[id]=c
    c.stateUpdateHandler = { [weak self] state in
     switch state {case .failed(_),.cancelled:self?.clients[id]=nil;default:break}
    }
    c.start(queue:.main); self.receive(c,Data())
    DispatchQueue.main.asyncAfter(deadline:.now()+45){[weak c] in c?.cancel()}
   }
   l.start(queue:.main)
  } catch {note=error.localizedDescription}
 }
 func stop(){
  pcMode=false;pcLast=0;pcActive=false;releaseControls();listener?.cancel();listener=nil
  for c in clients.values {c.cancel()};clients.removeAll()
  url="";note="";tv=0;player=0;started=false;axis=0;refresh();setTilt(false)
  UIApplication.shared.isIdleTimerDisabled=false
 }
 func setTilt(_ on:Bool){
  motion.stopDeviceMotionUpdates();tilt=false;axis=0
  if on && motion.isDeviceMotionAvailable {
   tilt=true;motion.deviceMotionUpdateInterval=1/30
   motion.startDeviceMotionUpdates(to:.main){[weak self] d,_ in
    guard let self=self,self.tilt,let g=d?.gravity else{return}
    let orientation=UIApplication.shared.connectedScenes.compactMap{($0 as? UIWindowScene)?.interfaceOrientation}.first
    var v=g.x
    if orientation == .landscapeLeft {v = -g.y}
    if orientation == .landscapeRight {v=g.y}
    self.axis=abs(v)<0.05 ? 0:max(-1,min(1,v*2.4))
   }
  }
 }
 func receive(_ c:NWConnection,_ pending:Data){
  c.receive(minimumIncompleteLength:1,maximumLength:8192){[weak self,weak c] bytes,_,done,err in
   guard let self=self,let c=c else{return}
   guard let bytes=bytes,err==nil else{c.cancel();return}
   let all=pending+bytes
   guard all.count<=8192 else{c.cancel();return}
   guard let end=all.range(of:Data([13,10,13,10])) else{
    if done {c.cancel()} else {self.receive(c,all)};return
   }
   let head=String(decoding:all[..<end.lowerBound],as:UTF8.self)
   let req=head.components(separatedBy:"\r\n")[0].split(separator:" ")
   guard req.count==3,req[0]=="GET",all.count==end.upperBound else{c.cancel();return}
   let route=String(req[1]).components(separatedBy:"?")[0]
   let (kind,result)=self.respond(route)
   let body=Data(result.utf8)
   let header="HTTP/1.1 "+(kind.isEmpty ? "404 Not Found":"200 OK")+"\r\nContent-Type: "+(kind.isEmpty ? "text/plain":kind)+"; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Length: "+String(body.count)+"\r\nConnection: keep-alive\r\n\r\n"
   c.send(content:Data(header.utf8)+body,completion:.contentProcessed{[weak self,weak c] e in
    guard let c=c else{return}
    if e != nil || done {c.cancel()}else{self?.receive(c,Data())}
   })
  }
 }
 func respond(_ path:String)->(String,String){
  let a=path.split(separator:"/").map(String.init)
  guard a.first==token,!url.isEmpty else{return ("","Комната не найдена")}
  if pcMode {
   if a.count==2 && a[1]=="control"{
    pcLast=clock
    let mask=buttons.reduce(0){$0 | (1 << $1)}
    let values=[leftX,leftY,rightX,rightY].map{String(Int($0*100))}
    return ("text/plain",values.joined(separator:",")+","+String(mask))
   }
   return ("","404")
  }
  if a.count==1 || (a.count==2 && a[1]=="pad"){
   let display=a.count==1
   guard let file=Bundle.main.url(forResource:display ? (mode>=2 ? "Arena":"TV"):"Pad",withExtension:"html"),var html=try? String(contentsOf:file,encoding:.utf8) else{return ("","Нет файла")}
   let key=display ? ticket:"pad"
   html=html.replacingOccurrences(of:"__ROOM__",with:"/"+token).replacingOccurrences(of:"__KEY__",with:key)
   if !display && mode>=2 {html=html.replacingOccurrences(of:"__ARENA__",with:"yes")}
   if display {html=html.replacingOccurrences(of:"__QR__",with:qr(url+"/pad")?.pngData()?.base64EncodedString() ?? "")}
   return ("text/html",html)
  }
  if a.count==3 && a[1]=="state" && a[2]==ticket{
   tv=clock
   let active=player>0 && clock-player<2
   let data:[Double]=[Double(round),Double(mode),started ? 1:0,axis,active ? 1:0,clock-player<0.35 ? peer:0,axisY,clock-player<0.35 ? peerY:0]
   return ("application/json",String(decoding:try! JSONEncoder().encode(data),as:UTF8.self))
  }
  if (a.count==4 || a.count==5) && a[1]=="move",let v=Double(a[3]),v.isFinite,abs(v)<=1,a[2].count<=48 {
   if player>0 && clock-player<2 && peerID != a[2]{return ("text/plain","busy")}
   peerY=0;if a.count==5,let y=Double(a[4]),y.isFinite,abs(y)<=1{peerY=y};peerID=a[2];peer=v;player=clock;return ("text/plain","ok")
  }
  return ("","404")
 }
}
