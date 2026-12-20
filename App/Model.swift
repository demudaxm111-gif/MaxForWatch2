import Foundation

struct Packet: Codable {
    let id: UUID
    let body: String
    let ack: Bool
    var valid: Bool { ack ? body.isEmpty : !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && body.count <= 2000 }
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
}
struct ThreadLog: Codable, Identifiable {
    let id: String
    var name: String
    var messages: [Message] = []
    mutating func receive(_ p: Packet) {
        if p.ack {
            if let i = messages.firstIndex(where: { $0.mine && $0.id == p.id }) { messages[i].delivered = true }
        } else if !messages.contains(where: { $0.id == p.id }) {
            messages.append(Message(id:p.id,body:p.body,mine:false))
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
