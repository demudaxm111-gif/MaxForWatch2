import SwiftUI
import PhotosUI
import AVFoundation
import CoreLocation
import MapKit
import ImageIO

private func compressed(_ image:UIImage)->Data? {
    let edge=max(image.size.width,image.size.height)
    guard edge>0 else{return nil}
    let fmt=UIGraphicsImageRendererFormat();fmt.scale=1;fmt.opaque=true
    for limit:CGFloat in [900,680,500,360,260] {
        let factor=min(1,limit/edge)
        let size=CGSize(width:max(1,image.size.width*factor),height:max(1,image.size.height*factor))
        let clean=UIGraphicsImageRenderer(size:size,format:fmt).image{ _ in image.draw(in:CGRect(origin:.zero,size:size)) }
        for quality:CGFloat in [0.78,0.52,0.32] {
            if let bytes=clean.jpegData(compressionQuality:quality),bytes.count<=30000{return bytes}
        }
    }
    return nil
}
private func photo(_ data:Data)->UIImage? {
    guard let src=CGImageSourceCreateWithData(data as CFData,nil),
          let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:1000] as CFDictionary) else{return nil}
    return UIImage(cgImage:cg)
}
private struct Picker:UIViewControllerRepresentable {
    let done:(UIImage?)->Void
    class Handler:NSObject,PHPickerViewControllerDelegate {
        let done:(UIImage?)->Void
        init(_ done:@escaping(UIImage?)->Void){self.done=done}
        func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]){
            guard let first=results.first else{done(nil);return}
            first.itemProvider.loadObject(ofClass:UIImage.self){ obj,_ in
                DispatchQueue.main.async{self.done(obj as? UIImage)}
            }
        }
    }
    func makeCoordinator()->Handler{Handler(done)}
    func makeUIViewController(context:Context)->PHPickerViewController {
        var config=PHPickerConfiguration();config.selectionLimit=1;config.filter = .images
        let p=PHPickerViewController(configuration:config);p.delegate=context.coordinator;return p
    }
    func updateUIViewController(_ uiViewController:PHPickerViewController,context:Context){}
}
final class Memo:NSObject,ObservableObject,AVAudioRecorderDelegate,AVAudioPlayerDelegate {
    private var recorder:AVAudioRecorder?
    private var player:AVAudioPlayer?
    @Published var seconds=0
    @Published var recording=false
    @Published var playing=false
    @Published var clip:Data?
    @Published var problem=""
    private var timer:Timer?
    private var generation=UUID()
    func record(){
        let g=UUID();generation=g
        AVAudioSession.sharedInstance().requestRecordPermission{[weak self] ok in
            DispatchQueue.main.async{
                guard let self,self.generation==g else{return}
                guard ok else{self.problem="Разреши доступ к микрофону в настройках.";return}
                self.begin()
            }
        }
    }
    private func begin(){
        stop();clip=nil;seconds=0;problem=""
        do {
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.record,mode:.default);try session.setActive(true)
            let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".m4a")
            let r=try AVAudioRecorder(url:url,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:16000,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:16000])
            r.delegate=self;recorder=r
            guard r.record(forDuration:10) else{throw CocoaError(.fileWriteUnknown)}
            recording=true
            timer=Timer.scheduledTimer(withTimeInterval:0.25,repeats:true){[weak self] _ in
                if let self,let r=self.recorder {self.seconds=Int(r.currentTime)}
            }
        } catch {stop();problem="Не получилось записать голос"}
    }
    func saveClip(){recorder?.stop()}
    func audioRecorderDidFinishRecording(_ r:AVAudioRecorder,successfully flag:Bool){
        guard r===recorder else{return}
        if flag,let d=try? Data(contentsOf:r.url),Extra.voice(d).valid {clip=d}
        else {problem="Запиши ещё раз покороче"}
        stop()
    }
    func listen(_ data:Data){
        if playing {stop();return}
        do {
            let s=AVAudioSession.sharedInstance()
            try s.setCategory(.playback,mode:.spokenAudio);try s.setActive(true)
            let p=try AVAudioPlayer(data:data);p.delegate=self;player=p
            if !p.play(){throw CocoaError(.fileReadUnknown)}
            playing=true
        } catch {problem="Не удалось воспроизвести";stop()}
    }
    func audioPlayerDidFinishPlaying(_ p:AVAudioPlayer,successfully flag:Bool){if p===player {stop()}}
    func stop(){
        generation=UUID()
        timer?.invalidate();timer=nil
        let active=recorder != nil || player != nil
        if let r=recorder {r.delegate=nil;r.stop();try? FileManager.default.removeItem(at:r.url)}
        recorder=nil;player?.stop();player=nil;playing=false;recording=false
        if active {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
    }
}
private final class Fix:NSObject,ObservableObject,CLLocationManagerDelegate {
    let manager=CLLocationManager()
    @Published var location:CLLocation?
    @Published var status=""
    var asked=false
    func request(){
        asked=true;location=nil;status="Ищу координаты…"
        manager.desiredAccuracy=kCLLocationAccuracyNearestTenMeters;manager.delegate=self
        check()
    }
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager){check()}
    func check(){
        guard asked else{return}
        switch manager.authorizationStatus {
        case .notDetermined:manager.requestWhenInUseAuthorization()
        case .authorizedAlways,.authorizedWhenInUse:manager.requestLocation()
        default:status="Нет доступа к геопозиции. Проверь настройки iPhone.";asked=false
        }
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]){
        guard asked else{return}
        asked=false
        guard let loc=locations.last,loc.horizontalAccuracy>=0,abs(loc.timestamp.timeIntervalSinceNow)<120 else{status="Нет свежих координат";return}
        location=loc;status="Точность около "+String(Int(loc.horizontalAccuracy))+" м"
    }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error){asked=false;status="Не удалось определить место. Попробуй у окна."}
}
enum TravelTool:String,Identifiable {
    case image="Фото",voice="Голосовое",place="Геопозиция",games="Игры",flight="В самолёте"
    var id:String{rawValue}
}
struct Toolbox:View {
    let id:String
    @EnvironmentObject var link:Link
    @State private var tool:TravelTool?
    var body:some View {
        Menu{
            Button{tool = .image}label:{Label("Фото",systemImage:"photo")}
            Button{tool = .voice}label:{Label("Голосовое",systemImage:"mic.fill")}
            Button{tool = .place}label:{Label("Геопозиция",systemImage:"location.fill")}
            if !id.hasPrefix("group:"){Button{tool = .games}label:{Label("Игры на двоих",systemImage:"gamecontroller")}}
            Button{tool = .flight}label:{Label("В самолёте",systemImage:"airplane")}
        }label:{Image(systemName:"plus.circle.fill").font(.system(size:32)).padding(.bottom,5)}
        .sheet(item:$tool){t in SendPanel(id:id,tool:t).environmentObject(link)}
        .onChange(of:link.currentCall){state in if state != .idle {tool=nil}}
    }
}
private struct SendPanel:View {
    let id:String
    let tool:TravelTool
    @EnvironmentObject var link:Link
    @Environment(\.dismiss) var dismiss
    @StateObject private var fix=Fix()
    @StateObject private var memo=Memo()
    @State private var picker=false
    @State private var image:Data?
    @State private var error=""
    @AppStorage("flight") var flight=false
    func post(_ item:Extra){
        if link.share(item,to:id){dismiss()}else{error=link.warning.isEmpty ? "Проверь соединение":link.warning}
    }
    var body:some View {
        NavigationView {
            List {
                Section("Получатель"){
                    Text(link.logs[id]?.name ?? "Чат").bold()
                    if id.hasPrefix("group:"){Text("Получат все участники группы в сети").foregroundColor(.orange)}
                }
                Section {
                    switch tool {
                    case .image:
                        Button("Выбрать в Фото"){picker=true}
                        if let image,let img=photo(image){
                            Image(uiImage:img).resizable().scaledToFit()
                            Button("Отправить сжатое фото"){post(.photo(image))}
                        }
                    case .voice:
                        if memo.recording {Button("Остановить · "+String(memo.seconds)+" с"){memo.saveClip()}}
                        else {
                            Button("Записать до 10 секунд"){memo.record()}
                            if let d=memo.clip {
                                Button(memo.playing ? "Остановить":"Прослушать"){memo.listen(d)}
                                Button("Отправить голосовое"){post(.voice(d))}
                            }
                        }
                        if !memo.problem.isEmpty {Text(memo.problem)}
                    case .place:
                        Button("Определить место один раз"){fix.request()}
                        Text(fix.status)
                        if let c=fix.location?.coordinate {
                            Text(String(format:"%.5f, %.5f",c.latitude,c.longitude)).textSelection(.enabled)
                            Button("Отправить эти координаты"){post(.place(c.latitude,c.longitude))}
                        }
                    case .games:
                        Text("Первый ход делает получатель. Ходы сохраняются в чате.")
                        Button("Морской бой · 6 × 6"){post(.game(RoundState(kind:.sea)))}
                        Button("Четыре в ряд"){post(.game(RoundState(kind:.four)))}
                        Button("Крестики-нолики"){post(.game(RoundState(kind:.grid)))}
                        Button("21 палочка"){post(.game(RoundState(kind:.sticks)))}
                    case .flight:
                        Toggle("Быстрые фразы в чате",isOn:$flight)
                        Label(link.radioPeers>0 ? "Канал Bluetooth готов":"Bluetooth пока не подключён",systemImage:"antenna.radiowaves.left.and.right")
                        Text("Работает без интернета. Авиарежим включается отдельно в настройках iPhone. Используй связь только с разрешения экипажа.")
                        Text("Для подключения откройте «Рядом» на обоих телефонах. Для поиска могут понадобиться Wi-Fi и Bluetooth.")
                    }
                }
                if !error.isEmpty {Text(error).foregroundColor(.orange)}
            }.navigationTitle(tool.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Закрыть"){dismiss()}}}
        }.navigationViewStyle(.stack)
        .sheet(isPresented:$picker){Picker{ img in
            picker=false
            if let img {image=compressed(img);error=image==nil ? "Не удалось сжать фото":""}
        }}
        .onDisappear{memo.stop()}
    }
}
struct FlightBar:View {
    let id:String
    @EnvironmentObject var link:Link
    @AppStorage("flight") var enabled=false
    var body:some View {
        if enabled {
            ScrollView(.horizontal,showsIndicators:false){
                HStack{
                    Button{enabled=false}label:{Image(systemName:"airplane.circle.fill").font(.title2)}
                    ForEach(["Я на месте","Ты где?","Всё хорошо","Подойди ко мне","Нужна вода","Я посплю"],id:\.self){s in
                        Button(s){_=link.send(s,to:id)}.buttonStyle(.bordered)
                    }
                }.padding(.horizontal)
            }
        }
    }
}


struct MediaBubble:View {
    let chat:String
    let message:Message
    let online:Bool
    @EnvironmentObject var link:Link
    @StateObject private var memo=Memo()
    @State private var zoom=false
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            if let author=message.author {Text(author).font(.caption.bold()).foregroundStyle(mintInk)}
            if let extra=message.extra {
                switch extra {
                case .photo(let data):
                    if let img=photo(data) {
                        Button{zoom=true}label:{Image(uiImage:img).resizable().scaledToFit().frame(maxWidth:232,maxHeight:280).cornerRadius(12)}
                        .fullScreenCover(isPresented:$zoom){
                            ZStack(alignment:.topTrailing){
                                Color.black.ignoresSafeArea()
                                Image(uiImage:img).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
                                Button("Закрыть"){zoom=false}.padding()
                            }
                        }
                    } else {Text("Фото недоступно")}
                case .voice(let bytes):
                    Button{memo.listen(bytes)}label:{Label(memo.playing ? "Остановить":"Прослушать",systemImage:memo.playing ? "stop.fill":"play.fill")}.tint(message.mine ? ink:mintInk)
                    if !memo.problem.isEmpty {Text(memo.problem)}
                case .place(let x,let y):
                    Label("Геопозиция",systemImage:"location.fill")
                    Text(String(format:"%.5f, %.5f",x,y)).font(.caption.monospaced()).textSelection(.enabled)
                    Button("Открыть в Картах"){
                        let location=CLLocationCoordinate2D(latitude:x,longitude:y)
                        MKMapItem(placemark:MKPlacemark(coordinate:location)).openInMaps()
                    }.tint(message.mine ? ink:mintInk)
                case .game(let g):GameCard(chat:chat,message:message,game:g,online:online)
                }
            } else {Text(message.body).textSelection(.enabled).frame(minWidth:55,alignment:.leading)}
        }.onDisappear{memo.stop()}.onChange(of:link.currentCall){_ in memo.stop()}
    }
}
private struct GameCard:View {
    let chat:String
    let message:Message
    let game:RoundState
    let online:Bool
    @EnvironmentObject var link:Link
    var latest:Bool {
        link.logs[chat]?.messages.last(where:{m in
            if case .game(let g)?=m.extra {return g.match==game.match}
            return false
        })?.id==message.id
    }
    func play(_ value:Int){
        guard latest,online,!message.mine,game.can(value) else{return}
        var next=game;next.moves.append(value);_=link.share(.game(next),to:chat)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7){
            Text(game.title).font(.headline)
            if game.kind == .sea || game.kind == .four {
                BoardCard(chat:chat,match:game.match)
                if latest {Text(game.over ? "Партия завершена" : game.pendingShot ? "Выстрел" : game.nextIsMine(lastMine:message.mine) ? "Твой ход" : "Ход соперника").font(.caption)}
            } else if latest {
                if game.kind == .grid {
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(42)),count:3),spacing:5){
                        ForEach(0..<9,id:\.self){i in
                            Button{play(i)}label:{
                                Text(game.mark(i)).bold().frame(width:42,height:42).background(Color.black.opacity(0.18),in:RoundedRectangle(cornerRadius:10))
                            }.disabled(!game.can(i))
                        }
                    }.frame(width:142)
                } else {
                    Text("Осталось: "+String(game.left)).bold()
                    Text("Возьми 1–3. Последняя приносит победу.").font(.caption)
                    HStack {ForEach(1...3,id:\.self){n in
                        Button("−"+String(n)){play(n)}.buttonStyle(.bordered).disabled(!game.can(n))
                    }}
                }
                Text(game.won ? (message.mine ? "Победа!":"Победил соперник") : game.over ? "Ничья" : message.mine ? "Ход соперника" : online ? "Твой ход":"Ждём связи").font(.caption.bold())
            } else {Text("Ход №"+String(game.moves.count)).font(.caption)}
        }.frame(maxWidth:180,alignment:.leading).tint(message.mine ? ink:mintInk).disabled((game.kind == .grid || game.kind == .sticks) && (message.mine || !online))
    }
}

