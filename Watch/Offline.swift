import Foundation
import CryptoKit
import ImageIO
import CoreGraphics

// Files are local to the watch. No credentials in file names or JSON.
struct Offline {
    private let folder: URL
    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    init(_ settings: Settings, root: URL? = nil) {
        let home = root ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        folder = home.appendingPathComponent("MAXOffline",isDirectory:true)
            .appendingPathComponent(Self.digest(settings.address+"\u{0}"+settings.key),isDirectory:true)
    }
    private func url(_ name: String) -> URL { folder.appendingPathComponent(name) }
    private func file(_ prefix: String,_ id: String) -> String { prefix+Self.digest(id) }
    private func read<T:Decodable>(_ name:String) -> [T] {
        guard let data = try? Data(contentsOf:url(name)) else { return [] }
        return (try? JSONDecoder().decode([T].self,from:data)) ?? []
    }
    private func write(_ data:Data, _ name:String) throws {
        var dir = folder
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try dir.setResourceValues(flags)
        #if os(watchOS)
        try data.write(to:url(name),options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:url(name),options:.atomic)
        #endif
    }
    func chats() -> [Chat] { read("list") }
    func messages(_ id:String) -> [Message] { read(file("m",id)) }
    func saveChats(_ rows:[Chat]) throws {
        try write(JSONEncoder().encode(rows),"list")
        var keep:Set<String> = ["list"]
        for row in rows {
            keep.insert(file("m",row.id))
            if row.avatar != nil { keep.insert(file("a",row.id)) }
        }
        for item in (try? FileManager.default.contentsOfDirectory(atPath:folder.path)) ?? []
          where !keep.contains(item) && item.count == 65 && (item.hasPrefix("m") || item.hasPrefix("a")) {
            try? FileManager.default.removeItem(at:url(item))
        }
    }
    static let limit = 300
    func saveMessages(_ rows:[Message],_ id:String) throws {
        try write(JSONEncoder().encode(Array(rows.suffix(Self.limit))),file("m",id))
    }
    // A fresh page replaces its entire time range, including removed messages.
    static func refreshed(_ old:[Message],_ fresh:[Message]) -> [Message] {
        guard fresh.count >= 30, let start = fresh.first?.stamp else {return fresh}
        let ids = Set(fresh.map(\.id))
        let earlier = old.filter { !ids.contains($0.id) && ($0.stamp ?? Int64.max) < start }
        // Never join disjoint pages across a gap in history.
        guard old.contains(where:{ids.contains($0.id)}) else {return fresh}
        return Array((earlier + fresh).suffix(limit))
    }
    func avatar(_ id:String) -> CGImage? {
        guard let bytes = try? Data(contentsOf:url(file("a",id))),
              let src = CGImageSourceCreateWithData(bytes as CFData,nil) else {return nil}
        return CGImageSourceCreateImageAtIndex(src,0,nil)
    }
    func saveAvatar(_ image:CGImage,_ id:String) throws {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData,"public.png" as CFString,1,nil) else {throw Failure("Аватар недоступен")}
        CGImageDestinationAddImage(dest,image,nil)
        guard CGImageDestinationFinalize(dest) else {throw Failure("Ошибка сохранения аватара")}
        try write(data as Data,file("a",id))
    }
    func clear() throws {
        if FileManager.default.fileExists(atPath:folder.path) {try FileManager.default.removeItem(at:folder)}
    }
}