import Foundation
import UIKit
import Combine
import MultipeerConnectivity

final class Link: NSObject, ObservableObject, MCSessionDelegate, MCNearbyServiceBrowserDelegate, MCNearbyServiceAdvertiserDelegate {
    @Published var myProfile=(try? JSONDecoder().decode(Persona.self,from:UserDefaults.standard.data(forKey:"me17") ?? Data())) ?? Persona()
    @Published var profiles=(try? JSONDecoder().decode([String:Persona].self,from:UserDefaults.standard.data(forKey:"friends17") ?? Data())) ?? [:]
    var announced=Set<String>()
    @Published var feed:FrontFeed?
    @Published var myImage:UIImage?
    @Published var theirImage:UIImage?
    @Published var cameraNote=""
    var lastPicture:TimeInterval=0
    var localLive:Bool {guard let p=connected,let s=session else{return false};return s.connectedPeers.contains(p)}
    @Published var party:Party?
    @Published var showParty=false
    @Published var offer:Offer?
    @Published var seat=0
    var joining:UUID?
    var partyChat=""
    var partyHost:String?
    var roster=[String](),invited=[String]()
    var usedActions=[UUID]()
    var playTimer:Timer?
    @Published var currentCall:CallState = .idle
    @Published var muted=false
    @Published var speaker=false
    @Published var seconds=0
    @Published var voiceStatus=""
    var voiceSeq:UInt32=0
    var lastSeq:UInt32?
    var lastVoice:TimeInterval=0
    var callID=UUID()
    var recentCalls=[UUID]()
    var sound:VoiceIO?
    var callTimer:Timer?
    @Published var boardID:UUID?
    @Published var inRoom=false
    @Published var walkie=false
    @Published var walkers=[String]()
    let gate=PushGate()
    @Published var screening:Screening?
    @Published var people=[String]()
    @Published var relay:Relay?
    @Published var members=[String:Member]()
    @Published var unread=Set<String>()
    @Published var neighbors=0
    @Published var forwarded=0
    func beginRelay(_ code:String){
        guard !locked else{return}
        stop();warning=""
        let r=Relay(self,code:code.trimmingCharacters(in:.whitespacesAndNewlines))
        relay=r;r.begin()
    }
    func endRelay(){
        if relay != nil {closeParty();offer=nil;joining=nil;announced.removeAll()}
        if inRoom {finishCall()}
        people=[];walkers=[];screening=nil;relay?.stop();relay=nil;members=[:];neighbors=0;forwarded=0
    }
    func openMesh(_ m:Member){
        var log=logs[m.id] ?? ThreadLog(id:m.id,name:m.name)
        log.name=m.name
        if save(log){unread.remove(m.id);path=[m.id]}
    }
    @Published var radioPeers=0
    @Published var alertsAllowed:Bool?
    @Published var padLink=false
    var voiceReady:Bool {padLink ? localLive : radio?.hasVoice==true}
    func padSend(_ prefix:String,_ bytes:Data,reliable:Bool)->Bool {
        guard padLink,let peer=connected,let session,localLive else{return false}
        do {try session.send(Data(prefix.utf8)+bytes,toPeers:[peer],with:reliable ? .reliable:.unreliable);return true}
        catch{return false}
    }
    var radio:Radio?
    func prepareRadio(_ p:MCPeerID,_ data:Data){
        guard data.count==32,radio==nil else{return}
        let r=Radio(seed:data);radio=r
        r.changed={ [weak self] n in
            self?.radioPeers=n
            if n==0,self?.padLink != true {self?.finishCall("Bluetooth отключён",notify:false)}
        }
        r.audio={ [weak self] d in self?.takeVoice(d) }
        r.receive={ [weak self] d in
            guard let self,self.connected==p else{return}
            if d.count<256,let signal=try? JSONDecoder().decode(VoiceSignal.self,from:d) {self.signal(signal);return}
            guard let packet=Packet.decode(d) else{return}
            self.acceptDirect(packet,p,viaRadio:true)
        }
    }
    func acceptDirect(_ packet:Packet,_ p:MCPeerID,viaRadio:Bool){
        if let side=packet.side {receiveSide(side,p.displayName);return}
        guard var log=logs[p.displayName] else{return}
        let fresh = !log.messages.contains(where:{$0.id==packet.id})
        if packet.group==true || (packet.ack && fresh) || (fresh && !log.accepts(packet,mine:false)) {return}
        log.receive(packet)
        if save(log) && !packet.ack {
            if fresh {Alerts.shared.post(p.displayName,packet)}
            if case .game(let g)?=packet.extra,g.pendingShot {autoShot(p.displayName)}
            let ack=Packet(id:packet.id,body:"",ack:true)
            if viaRadio,let d=try? JSONEncoder().encode(ack),radio?.send(d)==true {return}
            transmit(ack,p)
        }
    }

    static let service = "ryadom-msg"
    @Published var name = UserDefaults.standard.string(forKey:"nickname") ?? ""
    @Published var peers: [MCPeerID:String] = [:]
    @Published var logs:[String:ThreadLog] = [:]
    @Published var active = false
    @Published var pending: MCPeerID?
    @Published var connected: MCPeerID?
    @Published var path:[String] = []
    @Published var warning = ""
    @Published var incoming = false
    var caller = ""
    private var answer: ((Bool, MCSession?) -> Void)?
    private let me: MCPeerID
    private var locked = false
    var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private let file = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("dialogs.json")
    var tag:String {String(me.displayName.prefix(4))}
    override init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey:"localPeer"), let peer = try? NSKeyedUnarchiver.unarchivedObject(ofClass:MCPeerID.self,from:data) {
            me = peer
        } else {
            me = MCPeerID(displayName:UUID().uuidString)
            defaults.set(try? NSKeyedArchiver.archivedData(withRootObject:me,requiringSecureCoding:true),forKey:"localPeer")
        }
        super.init()
        Alerts.shared.owner=self;Alerts.shared.request()
        if FileManager.default.fileExists(atPath:file.path) {
            do { logs = try JSONDecoder().decode([String:ThreadLog].self,from:Data(contentsOf:file)) }
            catch { locked = true; warning = "Не удалось открыть историю. Перезапусти приложение."; return }
        }
        if !name.isEmpty { start(name) }
    }
    func save(_ log:ThreadLog) -> Bool {
        var next = logs
        next[log.id] = log
        do {
            try JSONEncoder().encode(next).write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            logs = next
            return true
        } catch { warning = "Не удалось сохранить чат. Проверь место на iPhone.";return false }
    }
    func start(_ text:String){
        guard !locked else {return}
        let n = String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(24))
        guard !n.isEmpty else {return}
        stop()
        name = n; UserDefaults.standard.set(n,forKey:"nickname")
        warning = ""; active = true
        let a = MCNearbyServiceAdvertiser(peer:me,discoveryInfo:["name":n],serviceType:Self.service)
        advertiser = a; a.delegate = self; a.startAdvertisingPeer()
        let b = MCNearbyServiceBrowser(peer:me,serviceType:Self.service)
        browser = b; b.delegate = self; b.startBrowsingForPeers()
    }
    func stop(){
        endRelay()
        advertiser?.stopAdvertisingPeer(); browser?.stopBrowsingForPeers()
        advertiser = nil;browser = nil;active = false;peers = [:];leave()
    }
    func leave(){
        screening=nil
        if relay==nil {closeParty();offer=nil;joining=nil;announced.removeAll()}
        finishCall()
        padLink=false;radio?.stop();radio=nil;radioPeers=0
        answer?(false,nil);answer = nil;incoming = false
        session?.delegate = nil;session?.disconnect();session = nil
        connected = nil;pending = nil
    }
    func prepare(_ peer:MCPeerID,_ n:String){
        warning = ""; pending = peer;caller = n
        let s = MCSession(peer:me,securityIdentity:nil,encryptionPreference:.required)
        session = s;s.delegate = self
        DispatchQueue.main.asyncAfter(deadline:.now()+32){[weak self,weak s] in
            guard let self,let s,self.session === s,self.pending != nil else{return}
            self.leave();self.warning = "Нет ответа. Попробуй ещё раз."
        }
    }
    func invite(_ peer:MCPeerID){
        guard let n = peers[peer],pending == nil, connected == nil,let b = browser else{return}
        prepare(peer,n)
        b.invitePeer(peer,to:session,withContext:Data(name.utf8),timeout:30)
    }
    func accept(){
        let callback = answer; answer = nil; incoming = false
        callback?(true,session)
    }
    func openRoom(){
        guard let relay else{return}
        let id=relay.roomID
        if logs[id] == nil && !save(ThreadLog(id:id,name:"Группа · "+relay.group)){return}
        path=[id]
    }
    func send(_ body:String,to id:String,retry:UUID? = nil,extra:Extra? = nil)->Bool {
        guard var log=logs[id] else{return false}
        let group=id.hasPrefix("group:")
        let previous=log.messages.first{$0.id==retry && $0.mine}
        if retry != nil && previous==nil {return false}
        let attachment=previous?.extra ?? extra
        let p=Packet(id:retry ?? UUID(),body:body,ack:false,extra:attachment,group:group ? true:nil)
        guard p.valid,let bytes=try? JSONEncoder().encode(p),bytes.count<64000 else{warning="Слишком большой файл";return false}
        guard retry != nil || log.accepts(p,mine:true) else{warning="Этот ход уже сделан";return false}
        var targets=[Member]()
        if group {
            guard id==relay?.roomID else{return false}
            targets=members.values.filter{previous?.waiting?.contains($0.id) ?? true}
            if targets.isEmpty {warning="Получатели сейчас вне сети";return false}
        } else if let m=members[id],relay != nil {targets=[m]}
        else if connected?.displayName != id {warning="Нет связи с собеседником";return false}
        if retry==nil {
            var m=Message(id:p.id,body:body,mine:true,extra:attachment)
            if group {m.waiting=targets.map{$0.id}}
            log.messages.append(m)
            guard save(log) else{return false}
        }
        warning=""
        if let relay,!targets.isEmpty {
            for target in targets {
                if !relay.send(p,to:target.pub){warning="Не все сообщения отправлены. Зажми для повтора."}
            }
        } else if let peer=connected {transmit(p,peer)}
        return true
    }
    func share(_ extra:Extra,to id:String)->Bool {send(extra.label,to:id,extra:extra)}
    func receiveMesh(_ p:Packet,from id:String,key:Data,via r:Relay){
        if let side=p.side {receiveSide(side,id);return}
        let group=p.group==true
        let dialog=group ? r.roomID:id
        let sender=members[id]?.name ?? Identity.label(key)
        var log=logs[dialog] ?? ThreadLog(id:dialog,name:group ? "Группа · "+r.group:sender)
        if p.ack {
            guard log.messages.contains(where:{$0.mine && $0.id==p.id}) else{return}
            if group {log.confirm(p.id,from:id)} else {log.receive(p)}
            _=save(log);return
        }
        if group,case .game?=p.extra {return}
        let fresh = !log.messages.contains(where:{$0.id==p.id})
        if fresh {
            guard log.accepts(p,mine:false) else{return}
            log.receive(p)
            if group {log.messages[log.messages.count-1].author=sender+" · "+String(Identity.label(key).prefix(4))}
            guard save(log) else{return}
            Alerts.shared.post(dialog,p)
            if case .game(let g)?=p.extra,g.pendingShot {autoShot(dialog)}
        }
        _=r.send(Packet(id:p.id,body:"",ack:true,group:p.group),to:key)
    }

    private func transmit(_ p:Packet,_ peer:MCPeerID){
        guard let d=try? JSONEncoder().encode(p) else{return}
        if session?.connectedPeers.contains(peer)==true {
            do {
                try session.send(d,toPeers:[peer],with:.reliable)
                if !p.ack {
                    DispatchQueue.main.asyncAfter(deadline:.now()+1.5){[weak self] in
                        guard let self,self.connected==peer,self.logs[peer.displayName]?.messages.contains(where:{$0.id==p.id && !$0.delivered})==true else{return}
                        _=self.radio?.send(d)
                    }
                }
                return
            } catch {}
        }
        if radio?.send(d)==true {warning="";return}
        warning = "Нет подтверждения доставки"
    }
    func browser(_ b:MCNearbyServiceBrowser,foundPeer p:MCPeerID,withDiscoveryInfo info:[String:String]?){
        DispatchQueue.main.async {
            guard self.browser === b,p != self.me,UUID(uuidString:p.displayName) != nil,let n = info?["name"] else{return}
            self.peers[p] = String(n.prefix(24))
        }
    }
    func browser(_ b:MCNearbyServiceBrowser,lostPeer p:MCPeerID){
        DispatchQueue.main.async {if self.browser === b {self.peers[p] = nil}}
    }
    func browser(_ b:MCNearbyServiceBrowser,didNotStartBrowsingForPeers error:Error){
        DispatchQueue.main.async {if self.browser === b {self.failed()}}
    }
    func advertiser(_ a:MCNearbyServiceAdvertiser,didNotStartAdvertisingPeer error:Error){
        DispatchQueue.main.async {if self.advertiser === a {self.failed()}}
    }
    private func failed(){stop();warning = "Проверь Wi‑Fi и разрешение «Локальная сеть» в настройках iPhone."}
    func advertiser(_ a:MCNearbyServiceAdvertiser,didReceiveInvitationFromPeer p:MCPeerID,withContext context:Data?,invitationHandler:@escaping(Bool,MCSession?)->Void){
        DispatchQueue.main.async {
            guard self.advertiser === a,self.pending == nil,self.connected == nil,UUID(uuidString:p.displayName) != nil,
                let context,context.count<=512,let n = String(data:context,encoding:.utf8),!n.isEmpty else{invitationHandler(false,nil);return}
            self.prepare(p,String(n.prefix(24)));self.answer = invitationHandler;self.incoming = true
        }
    }
    func session(_ s:MCSession,peer p:MCPeerID,didChange state:MCSessionState){
        DispatchQueue.main.async {
            guard self.session === s,p == self.pending || p == self.connected else{return}
            if state == .connected {
                let key = p.displayName
                var log = self.logs[key] ?? ThreadLog(id:key,name:self.caller)
                log.name = self.caller
                guard self.save(log) else {self.leave();return}
                self.connected = p;self.pending = nil;self.path = [key]
                DispatchQueue.main.asyncAfter(deadline:.now()+0.5){if self.session === s {self.shareProfile(key)}}
                if self.me.displayName<p.displayName {
                    let seed=SymmetricKey(size:.bits256).withUnsafeBytes{Data($0)}
                    self.prepareRadio(p,seed)
                    try? s.send(Data("RY12".utf8)+seed,toPeers:[p],with:.reliable)
                }
            } else if state == .notConnected {
                if self.connected==p,!self.padLink,self.radio != nil {
                    self.session?.delegate=nil; self.session=nil
                    self.stopCamera();self.theirImage=nil
                    if self.radioPeers==0 {self.warning="Ожидание Bluetooth. Если связь не появится, отключись и подключись снова."}
                } else {self.leave();self.warning="Связь завершена"}
            }
        }
    }
    func session(_ s:MCSession,didReceive data:Data,fromPeer p:MCPeerID){
        DispatchQueue.main.async {
            guard self.session === s,self.connected == p else{return}
            if data==Data("P9H".utf8),self.currentCall == .idle {
                self.padLink=true
                self.radio?.stop();self.radio=nil;self.radioPeers=0
                _=self.padSend("P9H",Data(),reliable:true)
                return
            }
            if self.padLink {
                if data.count==106,data.starts(with:Data("P9A".utf8)){self.takeVoice(Data(data.dropFirst(3)));return}
                if data.count<=260,data.starts(with:Data("P9S".utf8)),let signal=try? JSONDecoder().decode(VoiceSignal.self,from:Data(data.dropFirst(3))){self.signal(signal);return}
            }
            if data.first==0x56 {self.receiveVideo(data);return}
            if data.count==36,data.starts(with:Data("RY12".utf8)),self.me.displayName>p.displayName {
                self.prepareRadio(p,Data(data.dropFirst(4)));return
            }
            if let packet=Packet.decode(data){self.acceptDirect(packet,p,viaRadio:false)}
        }
    }
    func session(_ session:MCSession,didReceive stream:InputStream,withName streamName:String,fromPeer peerID:MCPeerID){}
    func session(_ session:MCSession,didStartReceivingResourceWithName resourceName:String,fromPeer peerID:MCPeerID,with progress:Progress){}
    func session(_ session:MCSession,didFinishReceivingResourceWithName resourceName:String,fromPeer peerID:MCPeerID,at localURL:URL?,withError error:Error?){}
}

import CryptoKit
struct Member:Identifiable {
    let pub:Data
    var name:String
    var hops:Int
    var last:Date
    var id:String {"mesh:"+pub.base64EncodedString()}
    var tag:String {Identity.label(pub)}
}
final class Relay: NSObject, MCNearbyServiceAdvertiserDelegate,MCNearbyServiceBrowserDelegate,MCSessionDelegate {
    weak var owner:Link?
    let key=Identity.local()
    let me=MCPeerID(displayName:UUID().uuidString)
    let room:Data
    let name:String
    let service="ryadom-hop"
    var roomID:String {"group:"+room.base64EncodedString()}
    var group:String {Identity.label(room)}
    var ad:MCNearbyServiceAdvertiser?
    var scan:MCNearbyServiceBrowser?
    var talkers=[MCPeerID:TalkMember]()
    var links=[MCPeerID:MCSession]()
    var known=Set<MCPeerID>()
    var timer:Timer?
    var seen=SeenFrames()
    init(_ owner:Link,code:String){
        self.owner=owner;name=owner.name;room=Data(SHA256.hash(data:Data(code.utf8)))
        super.init()
    }
    var radio:Radio?
    func begin(){
        let r=Radio(seed:room);radio=r
        r.changed={ [weak self] n in
            self?.owner?.radioPeers=n
            if n>0 {self?.hello()}
        }
        r.receive={ [weak self] d in self?.process(d,source:nil) }
        let a=MCNearbyServiceAdvertiser(peer:me,discoveryInfo:["g":group],serviceType:service)
        let b=MCNearbyServiceBrowser(peer:me,serviceType:service)
        ad=a;scan=b;a.delegate=self;b.delegate=self
        a.startAdvertisingPeer();b.startBrowsingForPeers()
        timer=Timer.scheduledTimer(withTimeInterval:10,repeats:true){[weak self] _ in self?.tick()}
    }
    func stop(){
        radio?.stop();radio=nil;owner?.radioPeers=0
        timer?.invalidate();timer=nil;owner=nil
        ad?.stopAdvertisingPeer();scan?.stopBrowsingForPeers()
        for s in links.values {s.delegate=nil;s.disconnect()}
        links.removeAll();known.removeAll()
    }
    func tick(){
        guard let owner else{return}
        expireTalkers()
        owner.members=owner.members.filter{Date().timeIntervalSince($0.value.last)<32}
        owner.announced.formIntersection(owner.members.keys)
        for p in known {dial(p)}
        hello()
    }
    func make(_ p:MCPeerID)->MCSession {
        let s=MCSession(peer:me,securityIdentity:nil,encryptionPreference:.required)
        links[p]=s;s.delegate=self
        DispatchQueue.main.asyncAfter(deadline:.now()+18){[weak self,weak s] in
            guard let self,let s,self.links[p] === s,s.connectedPeers.isEmpty else{return}
            self.links[p]=nil;s.delegate=nil;s.disconnect()
        }
        return s
    }
    func dial(_ p:MCPeerID){
        guard owner != nil,links[p]==nil,links.count<6,me.displayName<p.displayName else{return}
        scan?.invitePeer(p,to:make(p),withContext:Data(group.utf8),timeout:14)
    }
    func browser(_ b:MCNearbyServiceBrowser,foundPeer p:MCPeerID,withDiscoveryInfo info:[String:String]?){
        DispatchQueue.main.async {
            guard self.owner != nil,info?["g"]==self.group,p != self.me else{return}
            self.known.insert(p);self.dial(p)
        }
    }
    func browser(_ b:MCNearbyServiceBrowser,lostPeer p:MCPeerID){DispatchQueue.main.async {self.known.remove(p)}}
    func advertiser(_ a:MCNearbyServiceAdvertiser,didReceiveInvitationFromPeer p:MCPeerID,withContext context:Data?,invitationHandler:@escaping(Bool,MCSession?)->Void){
        DispatchQueue.main.async {
            guard self.owner != nil,p.displayName<self.me.displayName,context==Data(self.group.utf8),self.links[p]==nil,self.links.count<6 else{invitationHandler(false,nil);return}
            invitationHandler(true,self.make(p))
        }
    }
    func failed(){
        DispatchQueue.main.async {
            self.owner?.warning="Проверь доступ к локальной сети и Wi‑Fi."
            self.owner?.endRelay()
        }
    }
    func browser(_ b:MCNearbyServiceBrowser,didNotStartBrowsingForPeers error:Error){failed()}
    func advertiser(_ a:MCNearbyServiceAdvertiser,didNotStartAdvertisingPeer error:Error){failed()}
    func session(_ s:MCSession,peer p:MCPeerID,didChange state:MCSessionState){
        DispatchQueue.main.async {
            guard self.links[p] === s else{return}
            if state == .notConnected {self.links[p]=nil;self.removeTalker(p)}
            self.owner?.neighbors=self.links.values.filter{!$0.connectedPeers.isEmpty}.count
            if state == .connected { self.hello() }
            if self.owner?.neighbors==0 && self.owner?.radioPeers==0 {self.owner?.members=[:]}
        }
    }
    func hello(){
        let f=RelayFrame(nonce:UUID(),origin:key.pub,target:nil,payload:Data(name.utf8))
        _=seen.insert(f);_=broadcast(f)
    }
    func send(_ packet:Packet,to peer:Data)->Bool {
        guard let f=try? key.pack(packet,to:peer,room:room),seen.insert(f) else{return false}
        return broadcast(f)
    }
    func broadcast(_ f:RelayFrame,except:MCSession?=nil)->Bool {
        guard let d=try? JSONEncoder().encode(f) else{return false}
        var sent=radio?.send(d) ?? false
        for (p,s) in links where s !== except && s.connectedPeers.contains(p) {
            do {try s.send(d,toPeers:[p],with:.reliable);sent=true} catch {}
        }
        return sent
    }
    func session(_ s:MCSession,didReceive data:Data,fromPeer p:MCPeerID){
        DispatchQueue.main.async {
            if self.links[p] === s {
                if data.first==0xA6 {self.receiveTalk(data,from:p)} else {self.process(data,source:s)}
            }
        }
    }
    func process(_ data:Data,source s:MCSession?){
        guard data.count<=100000,let f=try? JSONDecoder().decode(RelayFrame.self,from:data) else{return}
        DispatchQueue.main.async {
            guard let owner=self.owner,f.origin != self.key.pub,self.seen.insert(f) else{return}
            let id="mesh:"+f.origin.base64EncodedString()
            if f.target==nil {
                guard let n=String(data:f.payload,encoding:.utf8),!n.isEmpty,n.count<=24,owner.members.count<100 || owner.members[id] != nil else{return}
                let reply = owner.members[id]==nil || Date().timeIntervalSince(owner.members[id]!.last)>15
                owner.members[id]=Member(pub:f.origin,name:n,hops:f.steps,last:Date())
                owner.shareProfile(id)
                if reply {self.hello()}
            } else if f.target==self.key.pub {
                guard let packet=try? self.key.unpack(f,room:self.room) else{return}
                owner.receiveMesh(packet,from:id,key:f.origin,via:self)
                return
            }
            if let next=f.next,self.broadcast(next,except:s),f.target != nil {owner.forwarded += 1}
        }
    }
    func session(_ session:MCSession,didReceive stream:InputStream,withName streamName:String,fromPeer peerID:MCPeerID){}
    func session(_ session:MCSession,didStartReceivingResourceWithName resourceName:String,fromPeer peerID:MCPeerID,with progress:Progress){}
    func session(_ session:MCSession,didFinishReceivingResourceWithName resourceName:String,fromPeer peerID:MCPeerID,at localURL:URL?,withError error:Error?){}
}

