import AVFoundation
import UIKit
import UserNotifications
import AudioToolbox

final class Capture {
    let converter:AVAudioConverter
    let format:AVAudioFormat
    var samples=[Float]()
    var codec=SpeechCodec()
    init?(_ source:AVAudioFormat,_ target:AVAudioFormat){
        guard let c=AVAudioConverter(from:source,to:target) else{return nil}
        if source.channelCount>1 {c.channelMap=[0]}
        format=target;converter=c
    }
    func convert(_ input:AVAudioPCMBuffer,_ send:(Data)->Void){
        let size=AVAudioFrameCount(ceil(Double(input.frameLength)*format.sampleRate/input.format.sampleRate))+64
        guard let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:size) else{return}
        var used=false
        let status=converter.convert(to:pcm,error:nil){_,state in
            if used {state.pointee = .noDataNow;return nil}
            used=true;state.pointee = .haveData;return input
        }
        guard status != .error,let ch=pcm.floatChannelData else{return}
        samples.append(contentsOf:UnsafeBufferPointer(start:ch[0],count:Int(pcm.frameLength)))
        while samples.count>=SpeechCodec.frames {
            let frame=codec.encode(Array(samples.prefix(SpeechCodec.frames)))
            samples.removeFirst(SpeechCodec.frames);send(frame)
        }
    }
}

final class VoiceIO {
    private let engine=AVAudioEngine()
    let playback=SpeechBuffer()
    let channels=(0..<6).map{_ in SpeechBuffer()}
    private let format=AVAudioFormat(standardFormatWithSampleRate:8000,channels:1)!
    private var tapped=false

    private var token:NSObjectProtocol?
    func start(group:Bool=false,gate:PushGate?=nil,onStop:@escaping()->Void,send:@escaping(Data)->Void)throws {
        let session=AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord,mode:.voiceChat,options:[.allowBluetoothHFP])
        try session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)
        let input=engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        let source=input.outputFormat(forBus:0)
        guard source.channelCount>0,source.sampleRate>0,let capture=Capture(source,format) else {throw NSError(domain:"Voice",code:1)}
        for buffer in (group ? channels:[playback]) {
        let player=AVAudioSourceNode(format:format){_,_,frames,list in
            let outputs=UnsafeMutableAudioBufferListPointer(list)
            guard let first=outputs.first,let bytes=first.mData,Int(first.mDataByteSize)>=Int(frames)*4 else{return -50}
            buffer.render(bytes.assumingMemoryBound(to:Float.self),Int(frames))
            return noErr
        }
        engine.attach(player)
        engine.connect(player,to:engine.mainMixerNode,format:format)
        if group {player.volume=0.65}
        }
        var previous:UUID?
        input.installTap(onBus:0,bufferSize:AVAudioFrameCount(source.sampleRate*0.02),format:source){ buffer,_ in
            let ticket=gate?.ticket()
            if gate != nil {
                guard ticket != nil else{return}
                if previous != ticket {capture.samples.removeAll();capture.codec=SpeechCodec();capture.converter.reset();previous=ticket}
            }
            capture.convert(buffer){ frame in
                let t=ProcessInfo.processInfo.systemUptime
                DispatchQueue.main.async {if ProcessInfo.processInfo.systemUptime-t<0.24, ticket.map({gate?.allows($0)==true}) ?? true {send(frame)}}
            }
        }
        tapped=true
        engine.prepare();try engine.start()
        token=NotificationCenter.default.addObserver(forName:AVAudioSession.interruptionNotification,object:nil,queue:.main){ note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)==AVAudioSession.InterruptionType.began.rawValue {onStop()}
        }
    }
    func stop(){
        if let token {NotificationCenter.default.removeObserver(token)}
        if tapped {engine.inputNode.removeTap(onBus:0);tapped=false}

        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
}
enum CallState {case idle,requesting,calling,ringing,live}

extension Link {
    func control(_ kind:VoiceSignal.Kind,_ id:UUID)->Bool{
        guard let d=try? JSONEncoder().encode(VoiceSignal(id:id,kind:kind)) else{return false}
        return padLink ? padSend("P9S",d,reliable:true) : radio?.send(d)==true
    }
    func dialVoice(){
        guard currentCall == .idle,connected != nil,voiceReady else {warning="Нужен Bluetooth и «Рядом» 1.3 на обоих телефонах.";return}
        warning="";callID=UUID();requestAudio(outgoing:true)
    }
    func answerVoice(){
        guard currentCall == .ringing else{return}
        clearRing();requestAudio(outgoing:false)
    }
    private func requestAudio(outgoing:Bool){
        let id=callID
        currentCall = .requesting
        AVAudioSession.sharedInstance().requestRecordPermission{[weak self] granted in
            DispatchQueue.main.async {
                guard let self,self.callID==id,self.currentCall == .requesting else{return}
                guard granted else{self.finishCall("Разреши микрофон в настройках iPhone.");return}
                if outgoing {
                    self.currentCall = .calling
                    guard self.control(.ring,id) else {self.finishCall("Не удалось вызвать собеседника.");return}
                    self.timeoutCall(id)
                } else {self.beginSound(reply:true)}
            }
        }
    }
    private func timeoutCall(_ id:UUID){
        DispatchQueue.main.asyncAfter(deadline:.now()+35){[weak self] in
            guard let self,self.callID==id,self.currentCall != .live else{return}
            self.finishCall("Нет ответа")
        }
    }
    func signal(_ signal:VoiceSignal){
        if signal.kind == .ring {
            guard !recentCalls.contains(signal.id) else{return}
            guard currentCall == .idle,voiceReady else{_=control(.hangup,signal.id);return}
            warning="";callID=signal.id;currentCall = .ringing;timeoutCall(callID)
            if UIApplication.shared.applicationState != .active {
                let content=UNMutableNotificationContent()
                content.title="Рядом";content.body="Входящий звонок по Bluetooth";content.sound = .default
                content.userInfo=["dialog":connected?.displayName ?? ""]
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:callID.uuidString,content:content,trigger:nil),withCompletionHandler:nil)
            } else {AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)}
            return
        }
        guard signal.id==callID,currentCall != .idle else{return}
        switch signal.kind {
        case .answer:if currentCall == .calling {beginSound(reply:false)}
        case .hangup:finishCall("Вызов завершён",notify:false)
        case .ping: lastVoice=ProcessInfo.processInfo.systemUptime
        case .ring:break
        }
    }
    private func beginSound(reply:Bool){
        let id=callID
        let io=VoiceIO()
        voiceStatus="Ждём голос";radio?.resetVoice();sound=io;voiceSeq=0;lastSeq=nil;muted=false;speaker=false
        do {
            try io.start(onStop:{[weak self] in
                if self?.callID==id {self?.finishCall("Аудиосеанс прерван")}
            }){[weak self] data in
                guard let self,self.currentCall == .live,self.callID==id,!self.muted else{return}
                self.voiceSeq &+= 1
                let frame=VoiceFrame(call:id,sequence:self.voiceSeq,audio:data).data
                if self.padLink {_=self.padSend("P9A",frame,reliable:false)}
                else {self.radio?.sendVoice(frame)}
            }
        } catch {finishCall("Не удалось запустить звук. Проверь микрофон.");return}
        if reply && !control(.answer,id) {finishCall("Нет соединения");return}
        lastVoice=ProcessInfo.processInfo.systemUptime
        currentCall = .live;seconds=0
        callTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){ [weak self] _ in
            guard let self,self.callID==id else{return}
            self.seconds+=1
            if ProcessInfo.processInfo.systemUptime-self.lastPicture>2,self.theirImage != nil {self.theirImage=nil}
            if let b=self.sound?.playback {
                let total=b.received+b.missing
                if total>0 {
                    self.voiceStatus="Пропуски: "+String(b.missing*100/total)+"% · Паузы: "+String(b.underruns)
                }
            }
            if self.seconds%3==0 {_=self.control(.ping,id)}
            if ProcessInfo.processInfo.systemUptime-self.lastVoice>12 {self.finishCall("Соединение потеряно")}
        }
    }
    func takeVoice(_ data:Data){
        guard currentCall == .live,let f=VoiceFrame.parse(data),f.call==callID else{return}
        if let lastSeq,f.sequence<=lastSeq {return}
        lastVoice=ProcessInfo.processInfo.systemUptime;lastSeq=f.sequence
        sound?.playback.enqueue(f)
    }
    func switchSpeaker(){
        do {try AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .none:.speaker);speaker.toggle()}
        catch {warning="Не удалось переключить динамик"}
    }
    private func clearRing(){
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:[callID.uuidString])
    }
    func finishCall(_ reason:String="",notify:Bool=true){
        if !inRoom {stopCamera();theirImage=nil}
        guard currentCall != .idle else{return}
        if inRoom {gate.update(false);relay?.presence(false);inRoom=false;walkie=false;muted=false}
        else if notify {_=control(.hangup,callID)}
        clearRing()
        recentCalls.append(callID);if recentCalls.count>32 {recentCalls.removeFirst()}
        callTimer?.invalidate();callTimer=nil;callID=UUID();currentCall = .idle
        radio?.resetVoice();sound?.stop();sound=nil;warning=reason
    }
}
