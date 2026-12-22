import SwiftUI
import AVFoundation
import CryptoKit
import UniformTypeIdentifiers
import Combine

struct Screening {
    let host:String
    let chat:String
    let notice:CinemaNotice
    var locked:Bool
    let received=ProcessInfo.processInfo.systemUptime
}
private final class FilmLayer:UIView {
    override class var layerClass:AnyClass {AVPlayerLayer.self}
}
private struct ScreenView:UIViewRepresentable {
    let player:AVPlayer
    func makeUIView(context:Context)->FilmLayer {
        let v=FilmLayer()
        v.backgroundColor = .black
        (v.layer as? AVPlayerLayer)?.player=player
        return v
    }
    func updateUIView(_ uiView:FilmLayer,context:Context){}
}
struct CinemaButton:View {
    @EnvironmentObject var link:Link
    let chat:String
    @State private var show=false
    @State private var invite:Screening?
    private var offer:Screening? {
        guard let i=link.screening,i.chat==chat,!i.notice.closed,ProcessInfo.processInfo.systemUptime-i.received<10 else{return nil}
        return i
    }
    var body:some View {
        Button {
            invite=offer;show=true
        } label:{
            Label(offer==nil ? "Кинозал":"Войти в кино",systemImage:"film.fill").font(.footnote.bold())
        }.fullScreenCover(isPresented:$show){
            Cinema(chat:chat,invite:invite).environmentObject(link)
        }
    }
}
private func fingerprint(_ url:URL) throws -> String {
    let f=try FileHandle(forReadingFrom:url)
    defer {try? f.close()}
    var hash=SHA256()
    while let chunk=try f.read(upToCount:1024*1024),!chunk.isEmpty {
        try Task.checkCancellation()
        hash.update(data:chunk)
    }
    return hash.finalize().map{String(format:"%02x",$0)}.joined()
}
private struct Cinema:View {
    @EnvironmentObject var link:Link
    @Environment(\.dismiss) var dismiss
    let chat:String
    let invite:Screening?
    @State private var player=AVPlayer()
    @State private var scoped:URL?
    @State private var loading:Task<Void,Never>?
    @State private var picker=false
    @State private var room=UUID()
    @State private var hash=""
    @State private var length=0.0
    @State private var time=0.0
    @State private var playing=false
    @State private var editing=false
    @State private var lastSent=0.0
    @State private var revision=0
    @State private var status=""
    @State private var name=""
    @State private var online=true
    @State private var joined=false
    @State private var ended=false
    @State private var full=false
    @State private var generation=UUID()
    @State private var foreground=true
    private let ticker=Timer.publish(every:0.35,on:.main,in:.common).autoconnect()
    private var now:Double {ProcessInfo.processInfo.systemUptime}
    private var owner:Bool {invite==nil}
    private var group:Bool {chat==link.relay?.roomID}
    private var targets:[String] {
        group ? Array(link.members.keys):[chat]
    }
    private func send(_ close:Bool=false) {
        guard owner,!hash.isEmpty,!ended else{return}
        revision+=1
        let tick=CinemaNotice(room:room,digest:hash,sequence:revision,position:time,playing:playing,duration:length,closed:close)
        var count=0
        for id in targets {
            if link.pushSide(Side(op:"cinema",id:room,group:group,cinema:tick),to:id){count+=1}
        }
        online=count>0;lastSent=now
        if !online {player.pause();playing=false}
    }
    private func seek(_ t:Double) {
        time=min(length,max(0,t))
        player.seek(to:CMTime(seconds:time,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero)
    }
    private func update() {
        guard !hash.isEmpty,!ended,foreground else{return}
        if player.currentItem?.status == .failed {
            status="Не удалось воспроизвести файл";player.pause();playing=false;send(true);ended=true;return
        }
        if editing {return}
        let current=player.currentTime().seconds
        if current.isFinite {time=min(length,max(0,current))}
        if owner {
            if playing && player.rate==0 && player.timeControlStatus == .paused {
                playing=false;send()
            }
            if now-lastSent>=3 {send()}
        } else if let i=invite {
            guard let s=link.screening,s.host==i.host,s.notice.room==i.notice.room,!s.notice.closed,now-s.received<9 else {
                player.pause();playing=false;online=false
                if link.screening?.notice.closed==true {ended=true;status="Ведущий завершил просмотр"}
                return
            }
            let tick=s.notice
            let age=max(0,now-s.received)
            let target=min(length,tick.position+(tick.playing ? age:0))
            guard !online || tick.sequence != revision else{return}
            online=true;revision=tick.sequence
            if !tick.playing {player.pause()}
            if tick.needsSeek(time-(tick.playing ? age:0)) {seek(target)}
            if tick.playing {player.play()}
            playing=tick.playing
        }
    }
    private func choose(_ url:URL) {
        guard url.isFileURL,loading==nil else{return}
        let id=generation
        status="Проверяем файл…"
        loading=Task { @MainActor in
            let access=url.startAccessingSecurityScopedResource()
            var retained=false
            defer {
                if access && !retained {url.stopAccessingSecurityScopedResource()}
                if generation==id {loading=nil}
            }
            do {
                let asset=AVURLAsset(url:url)
                let duration=try await asset.load(.duration).seconds
                guard duration.isFinite,duration>0,duration<=86400,try await asset.load(.isPlayable),
                      !(try await asset.loadTracks(withMediaType:.video)).isEmpty else{status="Выбери доступное видео MP4 или MOV";return}
                let work=Task.detached(priority:.userInitiated){try fingerprint(url)}
                let digest=try await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()})
                guard !Task.isCancelled,id==generation else{return}
                if let i=invite {
                    guard digest==i.notice.digest else{status="Файл отличается от фильма ведущего. Выбери ту же копию.";return}
                    guard let latest=link.screening,latest.host==i.host,latest.notice.room==i.notice.room,!latest.notice.closed else{status="Приглашение уже закрыто";return}
                    link.screening?.locked=true
                }
                if access {scoped=url;retained=true}
                name=url.lastPathComponent;hash=digest;length=duration
                player.replaceCurrentItem(with:AVPlayerItem(asset:asset))
                status="";joined=true
                if owner {send()} else {update()}
            } catch {if !Task.isCancelled {status="Не удалось прочитать видео. Сохрани его в «Файлы» на iPhone."}}
        }
    }
    private func stop(){
        generation=UUID();loading?.cancel();loading=nil
        player.pause();playing=false;send(true);ended=true
        player.replaceCurrentItem(with:nil)
        scoped?.stopAccessingSecurityScopedResource();scoped=nil
        if let i=invite,link.screening?.notice.room==i.notice.room {link.screening?.locked=false}
    }
    private func stamp(_ t:Double)->String {
        let n=Int(t)
        return String(format:"%d:%02d:%02d",n/3600,(n/60)%60,n%60)
    }
    private var playingUI:some View {
        VStack(spacing:14){
            ScreenView(player:player).aspectRatio(16/9,contentMode:.fit).cornerRadius(12)
            Text(name).font(.caption).lineLimit(1)
            if owner && !ended {
                Slider(value:$time,in:0...max(1,length),onEditingChanged:{dragging in
                    editing=dragging
                    if !dragging {seek(time);send()}
                })
                HStack(spacing:26){
                    Button{seek(time-10);send()}label:{Image(systemName:"gobackward.10")}
                    Button{
                        if playing {player.pause();playing=false}
                        else {
                            if time>=length-0.1 {seek(0)}
                            player.play();playing=true
                        }
                        send()
                    }label:{Image(systemName:playing ? "pause.circle.fill":"play.circle.fill").font(.system(size:55))}
                    Button{seek(time+10);send()}label:{Image(systemName:"goforward.10")}
                }.font(.title2)
            } else {ProgressView(value:time,total:max(1,length))}
            Text(stamp(time)+" / "+stamp(length)).font(.footnote.monospacedDigit())
            Button{full=true}label:{Label("На весь экран",systemImage:"arrow.up.left.and.arrow.down.right")}
            if !ended {
                Text(!online ? "Нет связи · пауза":owner ? "Дождись друзей и нажми ▶︎":"Воспроизведением управляет ведущий").font(.footnote)
            }
        }
    }
    var body:some View {
        ZStack{
            Lagoon()
            ScrollView {
                VStack(spacing:20) {
                    HStack {
                        Text("Кинозал").font(.title.bold())
                        Spacer()
                        Button(owner && joined ? "Завершить":"Выйти"){dismiss()}
                    }
                    if joined {playingUI}
                    else {
                        Image(systemName:"film.stack.fill").font(.system(size:70)).foregroundColor(mintInk).padding(.top,40)
                        Text(owner ? "Смотри вместе с друзьями":"Приглашение в кинозал").font(.title2.bold())
                        Text("Заранее сохрани одно и то же видео на всех iPhone в «Файлы». В чат передаются только отпечаток файла, длительность и команды просмотра.")
                        Text(owner ? "После выбора файла друзья увидят «Войти в кино» в этом чате.":"Выбери точную копию файла ведущего. Позиция синхронизируется автоматически.").foregroundStyle(.secondary)
                        Button("Выбрать видео"){picker=true}.buttonStyle(.borderedProminent).disabled(loading != nil)
                        if loading != nil {ProgressView()}
                    }
                    if !status.isEmpty {Text(status).foregroundStyle(.orange)}
                }.multilineTextAlignment(.center).padding(18)
            }
            if full {
                Color.black.ignoresSafeArea()
                GeometryReader{geo in
                    ScreenView(player:player).frame(width:geo.size.height,height:geo.size.width).rotationEffect(.degrees(90)).position(x:geo.size.width/2,y:geo.size.height/2)
                }
                VStack {HStack{Spacer();Button{full=false}label:{Image(systemName:"xmark.circle.fill").font(.title).padding()}};Spacer()}
            }
        }.fileImporter(isPresented:$picker,allowedContentTypes:[.movie,.mpeg4Movie,.quickTimeMovie]) {result in
            if case .success(let url)=result {choose(url)}
        }
        .onReceive(ticker){_ in update()}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didEnterBackgroundNotification)){_ in
            foreground=false;player.pause();playing=false;online=false;send()
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didBecomeActiveNotification)){_ in foreground=true;online=false;update()}
        .onDisappear{stop()}
    }
}