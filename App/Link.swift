import Foundation
import Combine
import MultipeerConnectivity

final class Link: NSObject, ObservableObject, MCSessionDelegate, MCNearbyServiceBrowserDelegate, MCNearbyServiceAdvertiserDelegate {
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
