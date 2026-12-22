import Foundation

// Each 20 ms IMA ADPCM packet carries an independent predictor and step index.
struct SpeechCodec {
    static let frames=160
    static let length=83
    private static let table=[7,8,9,10,11,12,13,14,16,17,19,21,23,25,28,31,34,37,41,45,50,55,60,66,73,80,88,97,107,118,130,143,157,173,190,209,230,253,279,307,337,371,408,449,494,544,598,658,724,796,876,963,1060,1166,1282,1411,1552,1707,1878,2066,2272,2499,2749,3024,3327,3660,4026,4428,4871,5358,5894,6484,7132,7845,8630,9493,10442,11487,12635,13899,15289,16818,18500,20350,22385,24623,27086,29794,32767]
    private static let changes=[-1,-1,-1,-1,2,4,6,8]
    private var sample=0
    private var index=0
    private mutating func apply(_ nibble:Int){
        let s=Self.table[index]
        var diff=s>>3
        if nibble&4 != 0 {diff+=s}
        if nibble&2 != 0 {diff+=s>>1}
        if nibble&1 != 0 {diff+=s>>2}
        sample=max(-32768,min(32767,sample+(nibble&8==0 ? diff : -diff)))
        index=max(0,min(88,index+Self.changes[nibble&7]))
    }
    mutating func encode(_ pcm:[Float])->Data {
        guard pcm.count==Self.frames else{return Data()}
        var b=[UInt8(truncatingIfNeeded:sample),UInt8(truncatingIfNeeded:sample>>8),UInt8(index)]
        for (i,x) in pcm.enumerated(){
            let v=x.isFinite ? Int(max(-1,min(1,x))*32767):0
            let d=v-sample,s=Self.table[index]
            var delta=abs(d),code=d<0 ? 8:0
            if delta>=s {code|=4;delta-=s}
            if delta>=s>>1 {code|=2;delta-=s>>1}
            if delta>=s>>2 {code|=1}
            apply(code)
            if i%2==0 {b.append(UInt8(code))} else {b[b.count-1] |= UInt8(code<<4)}
        }
        return Data(b)
    }
    static func decode(_ d:Data)->[Float]? {
        let b=Array(d)
        guard b.count==length,b[2]<=88 else{return nil}
        var state=Self()
        state.sample=Int(Int16(bitPattern:UInt16(b[0]) | (UInt16(b[1])<<8)))
        state.index=Int(b[2])
        var out=[Float]();out.reserveCapacity(frames)
        for v in b.dropFirst(3){
            state.apply(Int(v&15));out.append(Float(state.sample)/32768)
            state.apply(Int(v>>4));out.append(Float(state.sample)/32768)
        }
        return out
    }
}
struct VoiceFrame {
    let call:UUID
    let sequence:UInt32
    let audio:Data
    static let size=20+SpeechCodec.length
    var data:Data {
        var id=call.uuid
        var seq=sequence.bigEndian
        return withUnsafeBytes(of:&id){Data($0)}+withUnsafeBytes(of:&seq){Data($0)}+audio
    }
    static func parse(_ data:Data)->VoiceFrame? {
        guard data.count==size else{return nil}
        var id=UUID().uuid
        _=withUnsafeMutableBytes(of:&id){data.copyBytes(to:$0,count:16)}
        let seq=data.dropFirst(16).prefix(4).reduce(UInt32(0)){($0<<8)|UInt32($1)}
        return VoiceFrame(call:UUID(uuid:id),sequence:seq,audio:Data(data.suffix(SpeechCodec.length)))
    }
}
struct VoiceSignal:Codable {
    enum Kind:String,Codable {case ring,answer,hangup,ping}
    let id:UUID
    let kind:Kind
}


// Playback is clocked by the audio device. Network callbacks only fill this mono FIFO.
final class SpeechBuffer {
    private let lock=NSLock()
    private var ring=[Float](repeating:0,count:SpeechCodec.frames*24)
    private var head=0,available=0
    private var started=false
    private var last:UInt32?
    private var tail:Float=0
    private var fade=0
    private(set) var missing=0
    private(set) var received=0
    private(set) var underruns=0
    private func push(_ sample:Float){
        ring[(head+available)%ring.count]=sample
        available+=1
        tail=sample
    }
    func clear(){
        lock.lock();defer{lock.unlock()}
        head=0;available=0;started=false;last=nil;tail=0;fade=0
        received=0;missing=0;underruns=0
    }
    func enqueue(_ frame:VoiceFrame){
        guard let pcm=SpeechCodec.decode(frame.audio) else{return}
        lock.lock();defer{lock.unlock()}
        let n=SpeechCodec.frames
        var gaps=0
        if let prev=last {
            guard frame.sequence>prev else{return}
            gaps=Int(frame.sequence-prev-1)
            missing+=gaps
        }
        received+=1;last=frame.sequence
        if gaps>3 || available+n*(gaps+1)>ring.count {
            head=0;available=0;started=false;gaps=0
        }
        if gaps>0 {
            let from=tail
            for i in 0..<(n*gaps){push(from*max(0,1-Float(i+1)/40))}
        }
        for i in 0..<n {
            push(gaps>0 && i<40 ? pcm[i]*Float(i)/40 : pcm[i])
        }
    }
    func render(_ dest:UnsafeMutablePointer<Float>,_ count:Int){
        dest.update(repeating:0,count:count)
        guard lock.try() else{return}
        defer{lock.unlock()}
        if !started {
            guard available>=max(count,SpeechCodec.frames*7) else{return}
            started=true;fade=40
        }
        let take=min(count,available)
        for i in 0..<take {
            var value=ring[head]
            head=(head+1)%ring.count
            if fade>0 {value*=1-Float(fade)/40;fade-=1}
            if take<count && take-i<=40 {value*=Float(take-i)/40}
            dest[i]=value
        }
        available-=take
        if take<count {started=false;underruns+=1}
    }
}

