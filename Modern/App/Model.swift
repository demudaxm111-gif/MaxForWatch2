import Foundation

struct Packet: Codable {
    let id: UUID
    let body: String
    let ack: Bool
    var extra:Extra? = nil
    var group:Bool? = nil
        var side:Data? = nil
    var valid:Bool {
        if let side {return !ack && extra==nil && group==nil && body=="Play17" && side.count<=35500}
        if ack {return body.isEmpty && extra==nil}
        if let extra {return extra.valid && body==extra.label}
        return !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && body.count<=2000 && body.utf8.count<=12000
    }
    static func decode(_ data: Data) -> Packet? {
        guard data.count <= 65536, let p = try? JSONDecoder().decode(Self.self, from: data), p.valid else { return nil }
        return p
    }
}
struct Message: Codable, Identifiable {
    let id: UUID
    var body: String
    var mine: Bool
    var date = Date()
    var delivered = false
    var extra:Extra? = nil
    var author:String? = nil
    var waiting:[String]? = nil
}
struct ThreadLog: Codable, Identifiable {
    let id: String
    var name: String
    var messages: [Message] = []
    mutating func receive(_ p: Packet) {
        if p.ack {
            if let i = messages.firstIndex(where: { $0.mine && $0.id == p.id }) { messages[i].delivered = true }
        } else if !messages.contains(where: { $0.id == p.id }) {
            messages.append(Message(id:p.id,body:p.body,mine:false,extra:p.extra))
        }
    }
}

import CryptoKit

struct RelayFrame: Codable {
    let nonce: UUID
    let origin: Data
    let target: Data?
    let payload: Data
    var steps = 0
    var next: RelayFrame? {
        guard (0..<3).contains(steps) else {return nil}
        var f = self; f.steps += 1; return f
    }
    var valid: Bool {
        origin.count == 32 && (0...3).contains(steps) &&
        (target == nil ? (1...512).contains(payload.count) : (target?.count == 32 && (28...65564).contains(payload.count)))
    }
}
struct SeenFrames {
    var ids = Set<UUID>()
    var order = [UUID]()
    mutating func insert(_ f:RelayFrame)->Bool {
        guard f.valid,ids.insert(f.nonce).inserted else{return false}
        order.append(f.nonce)
        if order.count>2048 {ids.remove(order.removeFirst())}
        return true
    }
}
struct Identity {
    let secret:Curve25519.KeyAgreement.PrivateKey
    var pub:Data {secret.publicKey.rawRepresentation}
    static func label(_ data:Data)->String {SHA256.hash(data:data).prefix(5).map{String(format:"%02X",$0)}.joined()}
    static func local() -> Identity {
        let u=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("relay.key")
        if let d=try? Data(contentsOf:u),let k=try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation:d){return Identity(secret:k)}
        let k=Curve25519.KeyAgreement.PrivateKey()
        try? FileManager.default.createDirectory(at:u.deletingLastPathComponent(),withIntermediateDirectories:true)
        #if os(iOS)
        try? k.rawRepresentation.write(to:u,options:[.atomic,.completeFileProtection])
        #endif
        return Identity(secret:k)
    }
    func key(_ remote:Data,room:Data)throws->SymmetricKey {
        let p=try Curve25519.KeyAgreement.PublicKey(rawRepresentation:remote)
        let s=try secret.sharedSecretFromKeyAgreement(with:p)
        return s.hkdfDerivedSymmetricKey(using:SHA256.self,salt:room,sharedInfo:Data("ryadom-relay-v1".utf8),outputByteCount:32)
    }
    func pack(_ packet:Packet,to peer:Data,room:Data)throws->RelayFrame {
        let n=UUID()
        let box=try ChaChaPoly.seal(JSONEncoder().encode(packet),using:key(peer,room:room),authenticating:pub+peer+Data(n.uuidString.utf8))
        return RelayFrame(nonce:n,origin:pub,target:peer,payload:box.combined)
    }
    func unpack(_ f:RelayFrame,room:Data)throws->Packet? {
        guard f.target==pub else{return nil}
        let clear=try ChaChaPoly.open(ChaChaPoly.SealedBox(combined:f.payload),using:key(f.origin,room:room),authenticating:f.origin+pub+Data(f.nonce.uuidString.utf8))
        return Packet.decode(clear)
    }
}


struct Fragments {
    private var bytes=Data()
    private var active=false
    static func cut(_ d:Data,limit:Int)->[Data] {
        guard limit>1,!d.isEmpty else{return []}
        return stride(from:0,to:d.count,by:limit-1).map{ i in
            let end=min(i+limit-1,d.count)
            let flag:UInt8=(i==0 ? 1:0) | (end==d.count ? 2:0)
            return Data([flag])+d.subdata(in:i..<end)
        }
    }
    mutating func add(_ d:Data)->Data? {
        guard let h=d.first,h<4,d.count>=2 else{active=false;bytes=Data();return nil}
        if h & 1 != 0 {active=true;bytes=Data()}
        guard active,bytes.count+d.count-1<=100028 else {active=false;bytes=Data();return nil}
        bytes.append(contentsOf:d.dropFirst())
        if h & 2 != 0 {active=false;let value=bytes;bytes=Data();return value}
        return nil
    }
}

enum FunKind:String,Codable {case grid,sticks,sea,four}
struct Fleet {
    static func generate()->[Int] {
        var occupied=Set<Int>()
        for size in [3,2,1] {
            var choices=[[Int]]()
            for cell in 0..<36 {
                for step in [1,6] {
                    let end=cell+(size-1)*step
                    if end>=36 || (step==1 && end/6 != cell/6) {continue}
                    let ship=(0..<size).map{cell+$0*step}
                    if !ship.contains(where:{ a in occupied.contains(where:{b in abs(a/6-b/6)<=1 && abs(a%6-b%6)<=1}) }) {choices.append(ship)}
                }
            }
            guard let ship=choices.randomElement() else{return [0,1,2,18,19,35]}
            occupied.formUnion(ship)
        }
        return occupied.sorted()
    }
    static func cells(_ match:UUID)->[Int] {
        let k="ships-"+match.uuidString
        if let result=UserDefaults.standard.array(forKey:k) as? [Int],result.count==6 {return result}
        let result=generate();UserDefaults.standard.set(result,forKey:k);return result
    }
}
struct RoundState:Codable {
    var match=UUID()
    let kind:FunKind
    var moves=[Int]()
    var title:String {
        switch kind {
        case .sticks:return "21 палочка"
        case .grid:return "Крестики-нолики"
        case .four:return "Четыре в ряд"
        case .sea:return "Морской бой"
        }
    }
    var left:Int {21-moves.reduce(0,+)}
    func mark(_ n:Int)->String {
        guard let i=moves.firstIndex(of:n) else{return ""}
        return i%2==0 ? "X":"O"
    }
    var pendingShot:Bool {kind == .sea && moves.count%2==1}
    func seaHits(_ player:Int)->Int {
        stride(from:player*2+1,to:moves.count,by:4).filter{moves[$0]==37}.count
    }
    func shot(_ cell:Int,by player:Int)->Int? {
        for i in stride(from:player*2,to:moves.count,by:4) where moves[i]==cell {
            return i+1<moves.count ? moves[i+1]:38
        }
        return nil
    }
    func landing(_ col:Int)->Int? {
        guard (0..<7).contains(col) else{return nil}
        for row in (0..<6).reversed() where !moves.contains(row*7+col){return row*7+col}
        return nil
    }
    var won:Bool {
        switch kind {
        case .sticks:return left==0
        case .sea:return seaHits(0)==6 || seaHits(1)==6
        case .four:
            guard let last=moves.last else{return false}
            let piece=mark(last)
            for (dx,dy) in [(1,0),(0,1),(1,1),(1,-1)] {
                var count=1
                for dir in [-1,1] {
                    for k in 1...3 {
                        let x=last%7+dx*k*dir,y=last/7+dy*k*dir
                        guard (0..<7).contains(x),(0..<6).contains(y),mark(7*y+x)==piece else{break}
                        count+=1
                    }
                }
                if count>=4 {return true}
            }
            return false
        case .grid:
            for row in [[0,1,2],[3,4,5],[6,7,8],[0,3,6],[1,4,7],[2,5,8],[0,4,8],[2,4,6]] {
                let a=mark(row[0])
                if !a.isEmpty && a==mark(row[1]) && a==mark(row[2]) {return true}
            }
            return false
        }
    }
    var over:Bool {won || (kind == .grid && moves.count==9) || (kind == .four && moves.count==42)}
    func can(_ v:Int)->Bool {
        if over {return false}
        switch kind {
        case .sticks:return (1...3).contains(v) && v<=left
        case .grid:return (0...8).contains(v) && !moves.contains(v)
        case .four:return (0..<42).contains(v) && landing(v%7)==v
        case .sea:
            if pendingShot {return v==36 || v==37}
            return (0..<36).contains(v) && shot(v,by:(moves.count/2)%2)==nil
        }
    }
    var valid:Bool {
        guard moves.count<=144 else{return false}
        var g=RoundState(kind:kind)
        for v in moves {guard g.can(v) else{return false};g.moves.append(v)}
        return true
    }
    func nextIsMine(lastMine:Bool)->Bool {
        if kind == .sea && !moves.isEmpty && !pendingShot {return lastMine}
        return !lastMine
    }
}

enum Extra:Codable {
    case photo(Data),voice(Data),place(Double,Double),game(RoundState)
    var valid:Bool {
        switch self {
        case .photo(let d):return (3...30000).contains(d.count) && d.starts(with:[255,216,255])
        case .voice(let d):return (12...30000).contains(d.count) && d.dropFirst(4).prefix(4)==Data("ftyp".utf8)
        case .place(let x,let y):return (-90...90).contains(x) && (-180...180).contains(y)
        case .game(let g):return g.valid
        }
    }
    var label:String {
        switch self {
        case .photo:return "Фотография"
        case .voice:return "Голосовое сообщение"
        case .place:return "Геопозиция"
        case .game(let g):return g.title
        }
    }
}
extension ThreadLog {
    func accepts(_ p:Packet,mine:Bool)->Bool {
        guard case .game(let game)?=p.extra else{return true}
        guard game.valid else{return false}
        for old in messages.reversed() {
            if case .game(let g)?=old.extra,g.match==game.match {
                return g.nextIsMine(lastMine:old.mine)==mine && g.kind==game.kind && game.moves.count==g.moves.count+1 && game.moves.starts(with:g.moves)
            }
        }
        return game.moves.isEmpty
    }
    mutating func confirm(_ receipt:UUID,from peer:String){
        guard let i=messages.firstIndex(where:{$0.mine && $0.id==receipt}),var pending=messages[i].waiting else{return}
        pending.removeAll{$0==peer}
        messages[i].waiting=pending;messages[i].delivered=pending.isEmpty
    }
}
