import SwiftUI
extension Link {
    func pushMic(_ enabled:Bool){
        guard walkie, inRoom, currentCall == .live, muted==enabled else{return}
        if enabled && UIApplication.shared.applicationState != .active {return}
        gate.update(enabled)
        muted = !enabled
        relay?.presence(true)
    }
}
struct PushButton:View {
    @EnvironmentObject var link:Link
    @GestureState private var down=false
    var body:some View {
        VStack(spacing:8) {
            Image(systemName:link.muted ? "mic.fill":"waveform")
                .font(.system(size:44)).foregroundColor(ink)
                .frame(width:122,height:122).background(link.muted ? mintInk:Color.orange,in:Circle())
                .overlay(Circle().stroke(.white.opacity(0.35),lineWidth:4))
                .scaleEffect(link.muted ? 1:0.92)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance:0).updating($down){_,state,_ in state=true}.onEnded{_ in link.pushMic(false)})
                .onChange(of:down){link.pushMic($0)}
            Text(link.muted ? "Удерживай, чтобы говорить":"В эфире · отпусти для паузы").font(.subheadline.bold())
            Text("Микрофон активен в режиме рации. Звук передаётся только при нажатии.").font(.caption).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center)
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.willResignActiveNotification)){_ in link.pushMic(false)}
        .onDisappear{link.pushMic(false)}
    }
}
struct RoomControls:View {
    @EnvironmentObject var link:Link
    var body:some View {
        VStack(spacing:5) {
            HStack {
                Button{link.joinConference()}label:{Label("Звонок · "+String(link.people.count),systemImage:"phone.fill").frame(maxWidth:.infinity)}
                Button{link.joinConference(ptt:true)}label:{Label("Рация · "+String(link.walkers.count),systemImage:"antenna.radiowaves.left.and.right").frame(maxWidth:.infinity)}
            }.font(.subheadline.bold()).buttonStyle(.bordered).disabled(link.neighbors==0)
            Text(link.neighbors==0 ? "Нужна прямая связь с участниками":"Звонок — открытый микрофон. Рация — удерживай для передачи.").font(.caption2).foregroundStyle(.secondary)
        }.padding(.horizontal)
    }
}