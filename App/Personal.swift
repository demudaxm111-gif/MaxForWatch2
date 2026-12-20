import SwiftUI
import AVFoundation
import CoreImage
import UIKit

struct Persona:Codable {
    var status=""
    var face:Data?
    var valid:Bool {status.count<=70 && (face?.count ?? 0)<=6000}
}
extension Link {
    func publishProfile(_ p:Persona){
        guard p.valid else{return}
        myProfile=p
        UserDefaults.standard.set(try? JSONEncoder().encode(p),forKey:"me17")
        announced.removeAll()
        if let c=connected {pushSide(Side(op:"profile",profile:p),to:c.displayName)}
        for id in members.keys {shareProfile(id)}
    }
    func shareProfile(_ id:String){
        if !announced.contains(id),pushSide(Side(op:"profile",profile:myProfile),to:id){announced.insert(id)}
    }
}
struct BadgeFace:View {
    let name:String
    let persona:Persona?
    var body:some View {
        if let data=persona?.face,let image=photo(data) {
            Image(uiImage:image).resizable().scaledToFill().frame(width:44,height:44).clipShape(Circle())
        } else {Avatar(name:name)}
    }
}
private func scaled(_ img:UIImage,avatar:Bool)->Data? {
    guard img.size.width>0,img.size.height>0 else{return nil}
    let fmt=UIGraphicsImageRendererFormat();fmt.scale=1;fmt.opaque=true
    for edge:CGFloat in (avatar ? [144,100,72]:[1440,1024,720]) {
        let factor=edge/max(img.size.width,img.size.height)
        let size=CGSize(width:max(1,img.size.width*factor),height:max(1,img.size.height*factor))
        let clean=UIGraphicsImageRenderer(size:size,format:fmt).image{_ in img.draw(in:CGRect(origin:.zero,size:size))}
        if let d=clean.jpegData(compressionQuality:avatar ? 0.58:0.77),d.count<=(avatar ? 6000:480000){return d}
    }
    return nil
}
struct PersonalButton:View {
    @EnvironmentObject var link:Link
    @State private var show=false
    var body:some View {
        Button{show=true}label:{Label("Профиль и обои",systemImage:"person.crop.circle")}.sheet(isPresented:$show){PersonalSettings().environmentObject(link)}
    }
}
struct Backdrop:View {
    @AppStorage("wall17") var theme=0
    @AppStorage("wallImage17") var wallpaper=Data()
    var body:some View {
        GeometryReader{geo in
            if theme==3,let image=UIImage(data:wallpaper){
                Image(uiImage:image).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height).clipped().overlay(Color.black.opacity(0.52))
            } else {
                let tones:[Color]=theme==1 ? [.indigo,.purple,ink] : theme==2 ? [.orange,.pink,ink]:[.teal,ink,.indigo]
                LinearGradient(colors:tones,startPoint:.topLeading,endPoint:.bottomTrailing).overlay(Color.black.opacity(0.43))
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}
private struct PersonalSettings:View {
    @EnvironmentObject var link:Link
    @Environment(\.dismiss) var dismiss
    @State private var profile=Persona()
    @State private var choose=false
    @State private var avatar=true
    @State private var problem=""
    @AppStorage("wall17") var theme=0
    @AppStorage("wallImage17") var wallpaper=Data()
    var body:some View {
        NavigationView {
            Form{
                Section("Профиль"){
                    HStack{BadgeFace(name:link.name,persona:profile);Text(link.name).bold()}
                    Button("Выбрать аватарку"){avatar=true;choose=true}
                    if profile.face != nil {Button("Убрать аватарку"){profile.face=nil}}
                    TextField("Статус до 70 символов",text:$profile.status)
                    Text("После сохранения аватарка и статус передаются собеседникам и участникам вашей цепочки.").font(.footnote)
                    Button("Сохранить профиль"){link.publishProfile(profile);dismiss()}.disabled(profile.status.count>70)
                }
                Section("Обои всех чатов · только на этом iPhone"){
                    Backdrop().frame(height:130).cornerRadius(14)
                    HStack{ForEach(0..<3,id:\.self){i in Button(["Лагуна","Сирень","Закат"][i]){theme=i}.buttonStyle(.bordered)}}
                    Button("Свои обои из Фото"){avatar=false;choose=true}
                    if !wallpaper.isEmpty {Button("Убрать свои обои"){wallpaper=Data();theme=0}}
                }
                if !problem.isEmpty {Text(problem)}
            }.navigationTitle("Оформление").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Закрыть"){dismiss()}}}
        }.onAppear{profile=link.myProfile}.navigationViewStyle(.stack)
        .sheet(isPresented:$choose){GalleryPicker{img in
            choose=false;guard let img else{return}
            guard let d=scaled(img,avatar:avatar) else{problem="Выбери другое фото";return}
            if avatar {profile.face=d} else {wallpaper=d;theme=3}
        }}
    }
}

final class FrontFeed:NSObject,AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session=AVCaptureSession()
    private let queue=DispatchQueue(label:"ryadom.front")
    private let context=CIContext()
    private var last=0.0
    var frame:((Data)->Void)?
    var failure:(()->Void)?
    func start(){
        queue.async { [weak self] in
            guard let self else{return}
            let output=AVCaptureVideoDataOutput()
            guard let dev=AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.front),
                let input=try? AVCaptureDeviceInput(device:dev),self.session.canAddInput(input) else{DispatchQueue.main.async{self.failure?()};return}
            self.session.automaticallyConfiguresApplicationAudioSession=false
            if self.session.canSetSessionPreset(.vga640x480){self.session.sessionPreset = .vga640x480}
            self.session.addInput(input)
            guard self.session.canAddOutput(output) else{DispatchQueue.main.async{self.failure?()};return}
            output.alwaysDiscardsLateVideoFrames=true
            output.setSampleBufferDelegate(self,queue:self.queue)
            self.session.addOutput(output)
            if let c=output.connection(with:.video),c.isVideoOrientationSupported {c.videoOrientation = .portrait}
            self.session.startRunning()
            if !self.session.isRunning {DispatchQueue.main.async{self.failure?()}}
        }
    }
    func stop(){frame=nil;failure=nil;queue.async{self.session.stopRunning()}}
    func captureOutput(_ output:AVCaptureOutput,didOutput sample:CMSampleBuffer,from connection:AVCaptureConnection){
        let now=ProcessInfo.processInfo.systemUptime
        guard now-last>=0.15,let buffer=CMSampleBufferGetImageBuffer(sample) else{return}
        last=now
        let image=CIImage(cvPixelBuffer:buffer)
        let factor=320/max(image.extent.width,image.extent.height)
        let thumb=image.transformed(by:CGAffineTransform(scaleX:factor,y:factor))
        guard let cg=context.createCGImage(thumb,from:thumb.extent),let bytes=UIImage(cgImage:cg).jpegData(compressionQuality:0.42),bytes.count<28000 else{return}
        DispatchQueue.main.async{self.frame?(bytes)}
    }
}
extension Link {
    func toggleCamera(){
        if feed != nil {stopCamera();return}
        let id=callID
        guard !inRoom,currentCall == .live,localLive else{return}
        AVCaptureDevice.requestAccess(for:.video){[weak self] ok in
            DispatchQueue.main.async {
                guard let self,id==self.callID,self.currentCall == .live,self.localLive,UIApplication.shared.applicationState == .active else{return}
                guard ok else{self.cameraNote="Разреши камеру в настройках";return}
                let f=FrontFeed();self.feed=f;self.cameraNote="Запуск камеры…"
                f.failure={ [weak self] in self?.stopCamera();self?.cameraNote="Камера недоступна" }
                f.frame={ [weak self] d in
                    guard let self,self.callID==id,self.feed != nil else{return}
                    guard let peer=self.connected,let s=self.session,self.localLive else{self.stopCamera();return}
                    var frame=Data([0x56]);frame.append(Data(id.uuidString.utf8));frame.append(d)
                    do {try s.send(frame,toPeers:[peer],with:.unreliable);self.myImage=UIImage(data:d);self.cameraNote=""}
                    catch {self.cameraNote="Задержка видео"}
                }
                f.start()
            }
        }
    }
    func stopCamera(){
        feed?.stop();feed=nil;myImage=nil;cameraNote=""
        if let peer=connected,let s=session,localLive {
            try? s.send(Data([0x56])+Data(callID.uuidString.utf8),toPeers:[peer],with:.reliable)
        }
    }
    func receiveVideo(_ d:Data){
        guard currentCall == .live,!inRoom,d.count>=37,d.count<28037,d.dropFirst().prefix(36)==Data(callID.uuidString.utf8) else{return}
        lastPicture=ProcessInfo.processInfo.systemUptime
        theirImage=d.count==37 ? nil:photo(Data(d.dropFirst(37)))
    }
}
struct VideoPane:View {
    @EnvironmentObject var link:Link
    var body:some View {
        VStack(spacing:8) {
            if link.myImage != nil || link.theirImage != nil {
                ZStack(alignment:.bottomTrailing){
                    if let image=link.theirImage {Image(uiImage:image).resizable().scaledToFit().frame(maxWidth:.infinity)}
                    else {Color.black.opacity(0.2).overlay(Text("Камера собеседника выключена").font(.caption))}
                    if let img=link.myImage {Image(uiImage:img).resizable().scaledToFit().scaleEffect(x:-1,y:1).frame(width:74).cornerRadius(12).padding(5)}
                }.frame(height:200).cornerRadius(20)
            }
            Button{link.toggleCamera()}label:{
                Label(link.feed == nil ? "Включить видео":"Выключить видео",systemImage:link.feed == nil ? "video.fill":"video.slash.fill")
            }.buttonStyle(.bordered).disabled(!link.localLive)
            if !link.localLive {Text("Для видео нужна прямая локальная связь").font(.caption)}
            if !link.cameraNote.isEmpty {Text(link.cameraNote).font(.caption)}
        }.onReceive(NotificationCenter.default.publisher(for:UIApplication.didEnterBackgroundNotification)){_ in link.stopCamera()}
    }
}
