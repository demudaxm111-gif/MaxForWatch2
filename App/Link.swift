import Foundation
import Combine
import MultipeerConnectivity

final class Link: NSObject, ObservableObject, MCSessionDelegate, MCNearbyServiceBrowserDelegate, MCNearbyServiceAdvertiserDelegate {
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
        relay?.stop();relay=nil;members=[:];neighbors=0;forwarded=0
    }
    func openMesh(_ m:Member){
        var log=logs[m.id] ?? ThreadLog(id:m.id,name:m.name)
        log.name=m.name
        if save(log){unread.remove(m.id);path=[m.id]}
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
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private let file = URL.documentsDirectory.appendingPathComponent("dialogs.json")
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
            try JSONEncoder().encode(next).write(to:file,options:[.atomic,.completeFileProtection])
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
    func send(_ body:String,to id:String,retry:UUID? = nil)->Bool {
        if let relay,let m=members[id],var log=logs[id] {
            let packet=Packet(id:retry ?? UUID(),body:body,ack:false)
            guard packet.valid else{return false}
            if retry==nil {
                log.messages.append(Message(id:packet.id,body:body,mine:true))
                guard save(log) else{return false}
            }
            warning=relay.send(packet,to:m.pub) ? "" : "Пока нет маршрута. Зажми сообщение для повтора."
            return true
        }
        guard let peer = connected,peer.displayName==id,var log = logs[id] else{return false}
        let p = Packet(id:retry ?? UUID(),body:body,ack:false)
        guard p.valid else{return false}
        if retry == nil {
            log.messages.append(Message(id:p.id,body:body,mine:true))
            guard save(log) else{return false}
        }
        transmit(p,peer)
        return true
    }
    private func transmit(_ p:Packet,_ peer:MCPeerID){
        do {try session.send(JSONEncoder().encode(p),toPeers:[peer],with:.reliable)}
        catch {warning = "Нет подтверждения доставки"}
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
            } else if state == .notConnected { self.leave();self.warning = "Связь завершена" }
        }
    }
    func session(_ s:MCSession,didReceive data:Data,fromPeer p:MCPeerID){
        guard let packet = Packet.decode(data) else{return}
        DispatchQueue.main.async {
            guard self.session === s,self.connected == p,var log = self.logs[p.displayName] else{return}
            log.receive(packet)
            if self.save(log) && !packet.ack { self.transmit(Packet(id:packet.id,body:"",ack:true),p) }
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
    var group:String {Identity.label(room)}
    var ad:MCNearbyServiceAdvertiser?
    var scan:MCNearbyServiceBrowser?
    var links=[MCPeerID:MCSession]()
    var known=Set<MCPeerID>()
    var timer:Timer?
    var seen=SeenFrames()
    init(_ owner:Link,code:String){
        self.owner=owner;name=owner.name;room=Data(SHA256.hash(data:Data(code.utf8)))
        super.init()
    }
    func begin(){
        let a=MCNearbyServiceAdvertiser(peer:me,discoveryInfo:["g":group],serviceType:service)
        let b=MCNearbyServiceBrowser(peer:me,serviceType:service)
        ad=a;scan=b;a.delegate=self;b.delegate=self
        a.startAdvertisingPeer();b.startBrowsingForPeers()
        timer=Timer.scheduledTimer(withTimeInterval:10,repeats:true){[weak self] _ in self?.tick()}
    }
    func stop(){
        timer?.invalidate();timer=nil;owner=nil
        ad?.stopAdvertisingPeer();scan?.stopBrowsingForPeers()
        for s in links.values {s.delegate=nil;s.disconnect()}
        links.removeAll();known.removeAll()
    }
    func tick(){
        guard let owner else{return}
        owner.members=owner.members.filter{Date().timeIntervalSince($0.value.last)<32}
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
            if state == .notConnected {self.links[p]=nil}
            self.owner?.neighbors=self.links.values.filter{!$0.connectedPeers.isEmpty}.count
            if state == .connected { self.hello() }
            if self.owner?.neighbors==0 {self.owner?.members=[:]}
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
        var sent=false
        for (p,s) in links where s !== except && s.connectedPeers.contains(p) {
            do {try s.send(d,toPeers:[p],with:.reliable);sent=true} catch {}
        }
        return sent
    }
    func session(_ s:MCSession,didReceive data:Data,fromPeer p:MCPeerID){
        guard data.count<=100000,let f=try? JSONDecoder().decode(RelayFrame.self,from:data) else{return}
        DispatchQueue.main.async {
            guard let owner=self.owner,self.links[p] === s,f.origin != self.key.pub,self.seen.insert(f) else{return}
            let id="mesh:"+f.origin.base64EncodedString()
            if f.target==nil {
                guard let n=String(data:f.payload,encoding:.utf8),!n.isEmpty,n.count<=24,owner.members.count<100 || owner.members[id] != nil else{return}
                owner.members[id]=Member(pub:f.origin,name:n,hops:f.steps,last:Date())
            } else if f.target==self.key.pub {
                guard let packet=try? self.key.unpack(f,room:self.room) else{return}
                var log=owner.logs[id] ?? ThreadLog(id:id,name:owner.members[id]?.name ?? Identity.label(f.origin))
                if packet.ack && !log.messages.contains(where:{$0.mine && $0.id==packet.id}){return}
                log.receive(packet)
                if owner.save(log) && !packet.ack {
                    _=self.send(Packet(id:packet.id,body:"",ack:true),to:f.origin)
                    if owner.path.last != id {owner.unread.insert(id)}
                }
                return
            }
            if let next=f.next,self.broadcast(next,except:s),f.target != nil {owner.forwarded += 1}
        }
    }
    func session(_ session:MCSession,didReceive stream:InputStream,withName streamName:String,fromPeer peerID:MCPeerID){}
    func session(_ session:MCSession,didStartReceivingResourceWithName resourceName:String,fromPeer peerID:MCPeerID,with progress:Progress){}
    func session(_ session:MCSession,didFinishReceivingResourceWithName resourceName:String,fromPeer peerID:MCPeerID,at localURL:URL?,withError error:Error?){}
}

