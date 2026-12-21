import Foundation
import AVFoundation
import CryptoKit
import MultipeerConnectivity

struct TalkPresence:Codable {
    let token:UUID
    let name:String
    let joined:Bool
    let muted:Bool
    var ptt:Bool?=nil
}
struct TalkMember {
    let info:TalkPresence
    let slot:Int
    let heard:TimeInterval
}

extension Relay {
    private var talkKey:SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial:SymmetricKey(data:room),info:Data("ryadom.conference.1".utf8),outputByteCount:32)
    }
    private func wire(_ payload:Data)->Data? {
        guard let sealed=try? ChaChaPoly.seal(payload,using:talkKey) else{return nil}
        return Data([0xA6])+sealed.combined
    }
    func presence(_ joined:Bool){
        guard let owner,let data=try? JSONEncoder().encode(TalkPresence(token:owner.callID,name:name,joined:joined,muted:owner.muted,ptt:owner.walkie)),let d=wire(Data([owner.walkie ? 3:1])+data) else{return}
        for (peer,s) in links where s.connectedPeers.contains(peer) {
            try? s.send(d,toPeers:[peer],with:.reliable)
        }
    }
    func sendAudio(_ frame:VoiceFrame) {
        guard let owner,!talkers.isEmpty,let data=wire(Data([owner.walkie ? 4:2])+frame.data) else{return}
        let now=ProcessInfo.processInfo.systemUptime
        for (peer,m) in talkers where now-m.heard<8 && (m.info.ptt ?? false)==owner.walkie {
            guard let s=links[peer],s.connectedPeers.contains(peer) else{continue}
            try? s.send(data,toPeers:[peer],with:.unreliable)
        }
    }
    func receiveTalk(_ d:Data,from p:MCPeerID){
        guard let owner,d.count<=1024,let box=try? ChaChaPoly.SealedBox(combined:Data(d.dropFirst())),
              let clear=try? ChaChaPoly.open(box,using:talkKey),let type=clear.first else{return}
        if type==1 || type==3 {
            guard let v=try? JSONDecoder().decode(TalkPresence.self,from:clear.dropFirst()),(v.ptt ?? false)==(type==3),v.name.count<=24,!v.name.isEmpty else{return}
            if !v.joined {
                if talkers[p]?.info.token==v.token {removeTalker(p)}
                return
            }
            let changed=talkers[p]?.info.token != v.token
            if changed {removeTalker(p)}
            let occupied=Set(talkers.values.map{$0.slot})
            guard let slot=talkers[p]?.slot ?? (0..<6).first(where:{!occupied.contains($0)}) else{return}
            talkers[p]=TalkMember(info:v,slot:slot,heard:ProcessInfo.processInfo.systemUptime)
            refreshPeople()
            if changed && owner.inRoom && owner.currentCall == .live {presence(true)}
        } else if type==(owner.walkie ? 4:2),owner.inRoom,owner.currentCall == .live,
                  let m=talkers[p],(m.info.ptt ?? false)==owner.walkie,let frame=VoiceFrame.parse(Data(clear.dropFirst())),frame.call==m.info.token {
            owner.sound?.channels[m.slot].enqueue(frame)
        }
    }
    func removeTalker(_ p:MCPeerID){
        if let m=talkers.removeValue(forKey:p),owner?.inRoom==true {owner?.sound?.channels[m.slot].clear()}
        refreshPeople()
    }
    func refreshPeople(){
        owner?.walkers=talkers.values.filter{$0.info.ptt==true}.sorted{$0.slot<$1.slot}.map{($0.info.muted ? "":"🎙 ")+$0.info.name}
        owner?.people=talkers.values.filter{$0.info.ptt != true}.sorted{$0.slot<$1.slot}.map{($0.info.muted ? "◌ ":"")+$0.info.name}
    }
    func expireTalkers(){
        let now=ProcessInfo.processInfo.systemUptime
        for p in talkers.filter({now-$0.value.heard>8}).keys {removeTalker(p)}
    }
}

extension Link {
    func joinConference(ptt:Bool=false){
        guard currentCall == .idle,let relay,neighbors>0 else {warning="Нужен хотя бы один сосед с прямой связью.";return}
        walkie=ptt;gate.update(false);currentCall = .requesting;inRoom=true;caller=ptt ? "Рация":"Общий звонок";callID=UUID()
        let id=callID
        AVAudioSession.sharedInstance().requestRecordPermission{[weak self,weak relay] permitted in
            DispatchQueue.main.async {
                guard let self,let relay,self.relay===relay,self.callID==id,self.inRoom else{return}
                guard permitted else{self.finishCall("Разреши микрофон в настройках iPhone.");return}
                let io=VoiceIO()
                self.sound=io;self.muted=ptt;self.speaker=false;self.seconds=0;self.voiceSeq=0;self.warning=""
                do {
                    try io.start(group:true,gate:ptt ? self.gate:nil,onStop:{[weak self] in
                        if self?.callID==id {self?.finishCall("Звонок прерван")}
                    }){[weak self,weak relay] data in
                        guard let self,let relay,self.callID==id,self.currentCall == .live,!self.muted else{return}
                        self.voiceSeq &+= 1
                        relay.sendAudio(VoiceFrame(call:id,sequence:self.voiceSeq,audio:data))
                    }
                } catch {self.finishCall("Не удалось открыть микрофон");return}
                self.currentCall = .live;relay.expireTalkers();relay.presence(true)
                self.callTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self,weak relay] _ in
                    guard let self,let relay,self.callID==id else{return}
                    self.seconds+=1
                    relay.expireTalkers()
                    if self.seconds%2==0 {relay.presence(true)}
                    if self.neighbors==0 {self.finishCall("Связь потеряна")}
                }
            }
        }
    }
}
