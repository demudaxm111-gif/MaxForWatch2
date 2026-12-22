import Foundation
import MultipeerConnectivity

struct Side:Codable {
    var op:String
    var id:UUID=UUID()
    var kind:PartyKind?=nil
    var group=false
    var seat=0
    var state:Party?=nil
    var action:PlayAction?=nil
    var profile:Persona?=nil
    var cinema:CinemaNotice?=nil
}
struct Offer {
    let chat:String
    let host:String
    let id:UUID
    let kind:PartyKind
}
extension Link {
    @discardableResult func pushSide(_ item:Side,to peer:String,fast:Bool=false)->Bool {
        guard let data=try? JSONEncoder().encode(item),data.count<35500 else{return false}
        let p=Packet(id:UUID(),body:"Play17",ack:false,side:data)
        if let m=members[peer],let r=relay {return r.send(p,to:m.pub)}
        guard let c=connected,c.displayName==peer,let encoded=try? JSONEncoder().encode(p) else{return false}
        if let s=session,s.connectedPeers.contains(c){
            do {try s.send(encoded,toPeers:[c],with:fast ? .unreliable:.reliable);return true}catch{}
        }
        if fast {return false}
        return radio?.send(encoded)==true
    }
    func createGame(_ kind:PartyKind,chat:String){
        guard party==nil else{return}
        let group=relay?.roomID==chat
        let dest=group ? Array(members.keys):[chat]
        guard dest.count+1>=kind.minPeople else{warning="Нужно игроков: "+String(kind.minPeople);return}
        if kind == .race && !(connected?.displayName==chat && localLive){warning="Для гонок открой прямой чат с локальной связью.";return}
        let new=Party(kind:kind,names:[name])
        partyChat=chat;partyHost=nil;seat=0;roster=[""];invited=dest;party=new;offer=nil;showParty=true;warning=""
        sendOffers()
    }
    func sendOffers(){
        guard let g=party,partyHost==nil,g.stage=="wait" else{return}
        for target in invited where !roster.contains(target) {
            pushSide(Side(op:"offer",id:g.id,kind:g.kind,group:partyChat==relay?.roomID),to:target)
        }
    }
    func joinGame(){
        guard let invite=offer,party==nil else{return}
        if !pushSide(Side(op:"join",id:invite.id),to:invite.host){warning="Нет связи с ведущим";return}
        joining=invite.id;warning="Ждём ведущего…"
    }
    func receiveSide(_ data:Data,_ peer:String){
        guard data.count<=35500,let msg=try? JSONDecoder().decode(Side.self,from:data) else{return}
        if msg.op=="cinema",let movie=msg.cinema,movie.valid {
            guard !msg.group || (relay != nil && members[peer] != nil) else{return}
            let chat=msg.group ? relay!.roomID:peer
            if let old=screening,old.host==peer && old.notice.room==movie.room {
                guard old.chat==chat,movie.follows(old.notice) else{return}
            } else if movie.closed || screening?.locked==true {return}
            screening=Screening(host:peer,chat:chat,notice:movie,locked:screening?.locked ?? false)
            return
        }
        if msg.op=="profile",let p=msg.profile,p.valid {
            profiles[peer]=p
            if profiles.count<120 {UserDefaults.standard.set(try? JSONEncoder().encode(profiles),forKey:"friends17")}
            return
        }
        if msg.op=="offer",party==nil,let kind=msg.kind {
            guard !msg.group || (relay != nil && members[peer] != nil) else{return}
            let chat=msg.group ? relay!.roomID:peer
            offer=Offer(chat:chat,host:peer,id:msg.id,kind:kind)
            if path.last != chat {unread.insert(chat)}
            return
        }
        if msg.op=="close" {
            if offer?.host==peer && offer?.id==msg.id {offer=nil;joining=nil;warning="Приглашение закрыто"}
            if partyHost==peer && party?.id==msg.id {closeParty(false);warning="Ведущий завершил игру"}
            return
        }
        if msg.op=="state",let g=msg.state,g.id==msg.id,g.sane,g.names.indices.contains(msg.seat),msg.seat>0 {
            if let current=party {
                guard partyHost==peer,current.id==g.id,current.kind==g.kind,g.revision>current.revision else{return}
            } else {
                guard let invite=offer,invite.id==g.id,invite.host==peer,invite.kind==g.kind,joining==g.id else{return}
                partyChat=invite.chat;partyHost=peer;offer=nil;joining=nil;showParty=true;warning=""
            }
            seat=msg.seat;party=g;return
        }
        guard partyHost==nil,var g=party,g.id==msg.id,invited.contains(peer) else{return}
        if msg.op=="join" {
            if !roster.contains(peer) {
                guard g.stage=="wait",roster.count<g.kind.maxPeople else{pushSide(Side(op:"close",id:g.id),to:peer);return}
                roster.append(peer);g.names.append(members[peer]?.name ?? logs[peer]?.name ?? "Игрок")
            }
            party=g;syncGame();return
        }
        guard let i=roster.firstIndex(of:peer) else{return}
        if msg.op=="leave" {
            if g.stage=="wait" {roster.remove(at:i);g.names.remove(at:i);party=g;syncGame()}
            else if g.stage != "end" {g.end(g.names[i]+" вышел из партии");party=g;syncGame()}
            return
        }
        if msg.op=="act",let a=msg.action,!usedActions.contains(a.nonce) {
            usedActions.append(a.nonce);if usedActions.count>256{usedActions.removeFirst()}
            action(a,player:i)
        }
    }
    func syncGame(fast:Bool=false){
        guard var g=party,partyHost==nil else{return}
        g.revision+=1;party=g
        for i in roster.indices where i>0 {
            pushSide(Side(op:"state",id:g.id,seat:i,state:g.view(i)),to:roster[i],fast:fast)
        }
    }
    func action(_ a:PlayAction,player:Int=0){
        guard var g=party else{return}
        if let host=partyHost {
            if !pushSide(Side(op:"act",id:g.id,action:a),to:host){warning="Нет связи с ведущим"}
            return
        }
        if a.code=="start",player==0,g.stage=="wait",g.names.count>=g.kind.minPeople {
            g.start()
            for target in invited where !roster.contains(target){pushSide(Side(op:"close",id:g.id),to:target)}
        } else {g.apply(a,player)}
        party=g;syncGame()
        if (g.stage=="race" || g.stage=="rolling") && playTimer==nil {
            playTimer=Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){[weak self] t in
                guard let self,var v=self.party else{t.invalidate();return}
                v.clock()
                let running=v.stage=="race" || v.stage=="rolling"
                self.party=v
                if v.kind == .race || self.connected != nil || !running {self.syncGame(fast:running)}
                if !running {t.invalidate();self.playTimer=nil}
            }
        }
    }
    func closeParty(_ tell:Bool=true){
        if tell,let g=party {
            if let host=partyHost {pushSide(Side(op:"leave",id:g.id),to:host)}
            else {for p in invited {pushSide(Side(op:"close",id:g.id),to:p)}}
        }
        playTimer?.invalidate();playTimer=nil;party=nil;showParty=false;partyHost=nil;roster=[];invited=[];joining=nil;seat=0;usedActions=[]
    }
}
