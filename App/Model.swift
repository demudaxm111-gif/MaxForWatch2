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
