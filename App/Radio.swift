import Foundation
import CoreBluetooth
import CryptoKit
import UserNotifications
import UIKit

final class Radio:NSObject,CBCentralManagerDelegate,CBPeripheralManagerDelegate,CBPeripheralDelegate {
    private let service:CBUUID
    private let channel=CBUUID(string:"1325D8F3-273C-4563-9210-F1A146847734")
    private let key:SymmetricKey
    private var central:CBCentralManager!
    private var server:CBPeripheralManager!
    private var peers=[UUID:CBPeripheral]()
    private var chars=[UUID:CBCharacteristic]()
    private var queues=[UUID:[Data]]()
    private var inbox=[UUID:Fragments]()
    private var stopped=false
    var receive:((Data)->Void)?
    var changed:((Int)->Void)?
    var count:Int {chars.count}
    init(seed:Data){
        service=CBUUID(data:Data(SHA256.hash(data:seed+Data("service".utf8)).prefix(16)))
        key=HKDF<SHA256>.deriveKey(inputKeyMaterial:SymmetricKey(data:seed),info:Data("ryadom-radio-12".utf8),outputByteCount:32)
        super.init()
        central=CBCentralManager(delegate:self,queue:.main)
        server=CBPeripheralManager(delegate:self,queue:.main)
    }
    func stop(){
        stopped=true;receive=nil;changed=nil
        if central.state == .poweredOn {
            central.stopScan()
            for p in peers.values {central.cancelPeripheralConnection(p)}
        }
        if server.state == .poweredOn {server.stopAdvertising();server.removeAllServices()}
        peers=[:];chars=[:];queues=[:];inbox=[:]
    }
    func peripheralManagerDidUpdateState(_ m:CBPeripheralManager){
        guard !stopped,m.state == .poweredOn else{return}
        let svc=CBMutableService(type:service,primary:true)
        svc.characteristics=[CBMutableCharacteristic(type:channel,properties:.write,value:nil,permissions:.writeable)]
        m.add(svc)
    }
    func peripheralManager(_ m:CBPeripheralManager,didAdd svc:CBService,error:Error?){
        if !stopped && error==nil {m.startAdvertising([CBAdvertisementDataServiceUUIDsKey:[service]])}
    }
    func centralManagerDidUpdateState(_ m:CBCentralManager){
        guard !stopped else{return}
        if m.state == .poweredOn {m.scanForPeripherals(withServices:[service])}
        else {peers=[:];chars=[:];queues=[:];changed?(0)}
    }
    func centralManager(_ m:CBCentralManager,didDiscover p:CBPeripheral,advertisementData:[String:Any],rssi RSSI:NSNumber){
        guard !stopped,peers.count<6,peers[p.identifier]==nil else{return}
        peers[p.identifier]=p;p.delegate=self;m.connect(p)
    }
    func centralManager(_ m:CBCentralManager,didConnect p:CBPeripheral){
        if !stopped {p.discoverServices([service])}
    }
    func centralManager(_ m:CBCentralManager,didFailToConnect p:CBPeripheral,error:Error?){lost(p)}
    func centralManager(_ m:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?){lost(p)}
    private func lost(_ p:CBPeripheral){
        let id=p.identifier
        peers[id]=nil;chars[id]=nil;queues[id]=nil;changed?(count)
        DispatchQueue.main.asyncAfter(deadline:.now()+3){[weak self] in
            guard let self,!self.stopped,self.central.state == .poweredOn else{return}
            self.central.stopScan();self.central.scanForPeripherals(withServices:[self.service])
        }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?){
        guard let svc=p.services?.first(where:{$0.uuid==service}) else{central.cancelPeripheralConnection(p);return}
        p.discoverCharacteristics([channel],for:svc)
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor svc:CBService,error:Error?){
        guard let c=svc.characteristics?.first(where:{$0.uuid==channel}) else{central.cancelPeripheralConnection(p);return}
        chars[p.identifier]=c;changed?(count)
    }
    func send(_ d:Data)->Bool {
        guard !stopped,count>0,d.count<=100000,let box=try? ChaChaPoly.seal(d,using:key) else{return false}
        var ok=false
        for (id,p) in peers where chars[id] != nil {
            let chunks=Fragments.cut(box.combined,limit:min(480,p.maximumWriteValueLength(for:.withResponse)))
            let n=queues[id]?.count ?? 0
            guard !chunks.isEmpty,n+chunks.count<=6000 else{continue}
            queues[id,default:[]].append(contentsOf:chunks)
            if n==0 {pump(p)}
            ok=true
        }
        return ok
    }
    private func pump(_ p:CBPeripheral){
        if let c=chars[p.identifier],let chunk=queues[p.identifier]?.first {
            p.writeValue(chunk,for:c,type:.withResponse)
        }
    }
    func peripheral(_ p:CBPeripheral,didWriteValueFor characteristic:CBCharacteristic,error:Error?){
        guard error==nil else{central.cancelPeripheralConnection(p);return}
        if queues[p.identifier]?.isEmpty==false {queues[p.identifier]?.removeFirst();pump(p)}
    }
    func peripheralManager(_ m:CBPeripheralManager,didReceiveWrite requests:[CBATTRequest]){
        guard let first=requests.first else{return}
        guard !stopped, requests.allSatisfy({$0.characteristic.uuid==channel && $0.value != nil && $0.offset==0}) else{m.respond(to:first,withResult:.requestNotSupported);return}
        m.respond(to:first,withResult:.success)
        for r in requests {
            let id=r.central.identifier
            if inbox.count>=16 && inbox[id]==nil {inbox.removeAll()}
            guard let v=r.value,let data=inbox[id,default:Fragments()].add(v),
                let box=try? ChaChaPoly.SealedBox(combined:data),let clear=try? ChaChaPoly.open(box,using:key) else{continue}
            receive?(clear)
        }
    }
}
final class Alerts:NSObject,UNUserNotificationCenterDelegate {
    static let shared=Alerts()
    weak var owner:Link?
    func request(){
        let center=UNUserNotificationCenter.current()
        center.delegate=self
        center.requestAuthorization(options:[.alert,.sound]){allowed,_ in
            DispatchQueue.main.async {self.owner?.alertsAllowed=allowed}
        }
    }
    func post(_ id:String,_ packet:Packet){
        guard !packet.ack,let owner else{return}
        if UIApplication.shared.applicationState == .active && owner.path.last==id {return}
        owner.unread.insert(id)
        let content=UNMutableNotificationContent()
        content.title="Рядом";content.body="Новое сообщение";content.sound = .default
        content.userInfo=["dialog":id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:packet.id.uuidString,content:content,trigger:nil),withCompletionHandler:nil)
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping(UNNotificationPresentationOptions)->Void){
        completionHandler([.banner,.sound,.list])
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler completionHandler:@escaping()->Void){
        DispatchQueue.main.async {
            if let id=response.notification.request.content.userInfo["dialog"] as? String,self.owner?.logs[id] != nil {self.owner?.path=[id]}
            completionHandler()
        }
    }
}