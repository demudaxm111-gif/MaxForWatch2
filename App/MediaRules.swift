import Foundation

struct CinemaNotice:Codable {
    let room:UUID
    let digest:String
    let sequence:Int
    let position:Double
    let playing:Bool
    let duration:Double
    var closed=false
    var valid:Bool {
        digest.utf8.count==64 && digest.allSatisfy{$0.isHexDigit} && sequence>0 &&
        duration.isFinite && duration>0 && duration<=86400 && position.isFinite && position>=0 && position<=duration+1
    }
    func follows(_ previous:CinemaNotice)->Bool {
        valid && room==previous.room && digest==previous.digest && sequence>previous.sequence && !previous.closed
    }
    func needsSeek(_ current:Double)->Bool {
        !current.isFinite || abs(current-position) > (playing ? 0.65:0.08)
    }
}
final class PushGate {
    private let lock=NSLock()
    private var token:UUID?
    func update(_ pressed:Bool) {
        lock.lock();defer{lock.unlock()}
        token=pressed ? UUID():nil
    }
    func ticket()->UUID? {lock.lock();defer{lock.unlock()};return token}
    func allows(_ id:UUID)->Bool {ticket()==id}
}