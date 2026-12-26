import Foundation
import Metal

// Ownership: one opaque context per guest device, serialized creation.
// A command allocator is reusable only after the associated buffer completes.
final class MetalHost {
    let device: MTLDevice
    let scratch: MTLBuffer
    private let lock = NSLock()
    private var queues: [UInt64: (UInt32, MTLCommandQueue)] = [:]
    private var allocators: [UInt64: UInt32] = [:]
    private var busy = Set<UInt64>()
    private var serial: UInt64 = 1
    init?() {
        guard let gpu = MTLCreateSystemDefaultDevice(),
              let mem = gpu.makeBuffer(length: 65536, options: .storageModeShared) else { return nil }
        device = gpu
        scratch = mem
        memset(mem.contents(), 0, mem.length)
    }
    func makeQueue(_ kind: UInt32) -> UInt64 {
        guard kind == 0 || kind == 2, let queue = device.makeCommandQueue() else { return 0 }
        lock.lock(); defer { lock.unlock() }
        let id = serial
        serial += 1
        queues[id] = (kind, queue)
        return id
    }
    func allocator(_ kind: UInt32) -> UInt64 {
        guard kind == 0 || kind == 2 else { return 0 }
        lock.lock(); defer { lock.unlock() }
        let id = serial
        serial += 1
        allocators[id] = kind
        return id
    }
    func begin(queue: UInt64, allocator: UInt64) -> MTLCommandBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard let q = queues[queue], allocators[allocator] == q.0,
              !busy.contains(allocator), let cmd = q.1.makeCommandBuffer() else { return nil }
        busy.insert(allocator)
        cmd.addCompletedHandler { [weak self] _ in
            guard let host = self else { return }
            host.lock.lock()
            host.busy.remove(allocator)
            host.lock.unlock()
        }
        return cmd
    }
}

@_cdecl("vi_device_open")
public func deviceOpen() -> UnsafeMutableRawPointer? {
    guard let host = MetalHost() else { return nil }
    return Unmanaged.passRetained(host).toOpaque()
}
@_cdecl("vi_device_close")
public func deviceClose(_ p: UnsafeMutableRawPointer?) {
    if let p = p { Unmanaged<MetalHost>.fromOpaque(p).release() }
}
@_cdecl("vi_queue_create")
public func queueCreate(_ p: UnsafeMutableRawPointer?, _ kind: UInt32) -> UInt64 {
    guard let p = p else { return 0 }
    return Unmanaged<MetalHost>.fromOpaque(p).takeUnretainedValue().makeQueue(kind)
}
@_cdecl("vi_allocator_create")
public func allocatorCreate(_ p: UnsafeMutableRawPointer?, _ kind: UInt32) -> UInt64 {
    guard let p = p else { return 0 }
    return Unmanaged<MetalHost>.fromOpaque(p).takeUnretainedValue().allocator(kind)
}
