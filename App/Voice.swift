import AVFoundation
import UIKit
import UserNotifications
import AudioToolbox

private final class Capture {
    let converter:AVAudioConverter
    let format:AVAudioFormat
    var samples=[Float]()
    var codec=SpeechCodec()
    init?(_ source:AVAudioFormat,_ target:AVAudioFormat){
        guard let c=AVAudioConverter(from:source,to:target) else{return nil}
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
    private let player=AVAudioPlayerNode()
    private let format=AVAudioFormat(standardFormatWithSampleRate:8000,channels:1)!
    private var tapped=false
    private var buffered=0
    private var token:NSObjectProtocol?
    func start(onStop:@escaping()->Void,send:@escaping(Data)->Void)throws {
        let session=AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord,mode:.voiceChat,options:[.allowBluetoothHFP])
        try session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)
        let input=engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        let source=input.outputFormat(forBus:0)
        guard source.channelCount>0,source.sampleRate>0,let capture=Capture(source,format) else {throw NSError(domain:"Voice",code:1)}
        engine.attach(player)
        engine.connect(player,to:engine.mainMixerNode,format:format)
        input.installTap(onBus:0,bufferSize:AVAudioFrameCount(source.sampleRate*0.02),format:source){ buffer,_ in
            capture.convert(buffer){ frame in
                let t=ProcessInfo.processInfo.systemUptime
                DispatchQueue.main.async {if ProcessInfo.processInfo.systemUptime-t<0.24 {send(frame)}}
            }
        }
        tapped=true
        engine.prepare();try engine.start();player.play()
        token=NotificationCenter.default.addObserver(forName:AVAudioSession.interruptionNotification,object:nil,queue:.main){ note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)==AVAudioSession.InterruptionType.began.rawValue {onStop()}
        }
    }
    func play(_ data:Data){
        guard engine.isRunning,buffered<12,let floats=SpeechCodec.decode(data),
          let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(floats.count)),let dest=pcm.floatChannelData else{return}
        pcm.frameLength=pcm.frameCapacity
        floats.withUnsafeBufferPointer{ dest[0].update(from:$0.baseAddress!,count:floats.count) }
        buffered+=1
        player.scheduleBuffer(pcm,completionCallbackType:.dataPlayedBack){[weak self] _ in
            DispatchQueue.main.async {self?.buffered -= 1}
        }
    }
    func stop(){
        if let token {NotificationCenter.default.removeObserver(token)}
        if tapped {engine.inputNode.removeTap(onBus:0);tapped=false}
        if player.engine != nil {player.stop()}
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
}
enum CallState {case idle,requesting,calling,ringing,live}

extension Link {
    func control(_ kind:VoiceSignal.Kind,_ id:UUID)->Bool{
        guard let d=try? JSONEncoder().encode(VoiceSignal(id:id,kind:kind)) else{return false}
        return radio?.send(d)==true
    }
    func dialVoice(){
        guard currentCall == .idle,connected != nil,radio?.hasVoice==true else {warning="Нужен Bluetooth и «Рядом» 1.3 на обоих телефонах.";return}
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
            guard currentCall == .idle,radio?.hasVoice==true else{_=control(.hangup,signal.id);return}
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
        sound=io;voiceSeq=0;lastSeq=nil;muted=false;speaker=false
        do {
            try io.start(onStop:{[weak self] in
                if self?.callID==id {self?.finishCall("Аудиосеанс прерван")}
            }){[weak self] data in
                guard let self,self.currentCall == .live,self.callID==id,!self.muted else{return}
                self.voiceSeq &+= 1
                self.radio?.sendVoice(VoiceFrame(call:id,sequence:self.voiceSeq,audio:data).data)
            }
        } catch {finishCall("Не удалось запустить звук. Проверь микрофон.");return}
        if reply && !control(.answer,id) {finishCall("Нет соединения");return}
        lastVoice=ProcessInfo.processInfo.systemUptime
        currentCall = .live;seconds=0
        callTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){ [weak self] _ in
            guard let self,self.callID==id else{return}
            self.seconds+=1
            if self.seconds%3==0 {_=self.control(.ping,id)}
            if ProcessInfo.processInfo.systemUptime-self.lastVoice>12 {self.finishCall("Соединение потеряно")}
        }
    }
    func takeVoice(_ data:Data){
        guard currentCall == .live,let f=VoiceFrame.parse(data),f.call==callID else{return}
        if let lastSeq,f.sequence<=lastSeq {return}
        lastVoice=ProcessInfo.processInfo.systemUptime;lastSeq=f.sequence
        sound?.play(f.audio)
    }
    func switchSpeaker(){
        do {try AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .none:.speaker);speaker.toggle()}
        catch {warning="Не удалось переключить динамик"}
    }
    private func clearRing(){
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:[callID.uuidString])
    }
    func finishCall(_ reason:String="",notify:Bool=true){
        guard currentCall != .idle else{return}
        if notify {_=control(.hangup,callID)}
        clearRing()
        recentCalls.append(callID);if recentCalls.count>32 {recentCalls.removeFirst()}
        callTimer?.invalidate();callTimer=nil;callID=UUID();currentCall = .idle
        sound?.stop();sound=nil;warning=reason
    }
}
