import Metal
import Foundation

@main struct Probe {
    static func main() {
        precondition(queueCreate(nil, 0) == 0)
        guard let ptr = deviceOpen() else {
            print("SKIP: MTLCreateSystemDefaultDevice or buffer unavailable")
            return
        }
        defer { deviceClose(ptr) }
        let host = Unmanaged<MetalHost>.fromOpaque(ptr).takeUnretainedValue()
        precondition(queueCreate(ptr, 99) == 0)
        var handles = Set<UInt64>()
        for kind: UInt32 in [0, 2, 2, 2, 2] {
            let q = queueCreate(ptr, kind)
            let a = allocatorCreate(ptr, kind)
            precondition(q != 0 && a != 0 && handles.insert(q).inserted)
            precondition(host.begin(queue: q, allocator: allocatorCreate(ptr, kind ^ 2)) == nil)
            let cmd = host.begin(queue: q, allocator: a)!
            precondition(host.begin(queue: q, allocator: a) == nil)
            let blit = cmd.makeBlitCommandEncoder()!
            let value = UInt8(handles.count)
            blit.fill(buffer: host.scratch, range: 0..<65536, value: value)
            blit.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            precondition(cmd.status == .completed)
            let bytes = host.scratch.contents().assumingMemoryBound(to: UInt8.self)
            precondition((0..<65536).allSatisfy { bytes[$0] == value })
        }
        precondition(host.target(width: 32, height: 32, format: 999) == nil)
        for format: UInt32 in [28,29,87,91] {
            let tex = host.target(width: 53, height: 31, format: format)!
            let cmd = host.begin(queue: queueCreate(ptr, 0), allocator: allocatorCreate(ptr, 0))!
            precondition(host.clear(tex, to: SIMD4<Float>(1,0,0,1), on: cmd))
            precondition(!host.copyPixels(tex, into: host.scratch, pitch: 128, on: cmd))
            precondition(host.copyPixels(tex, into: host.scratch, pitch: 256, on: cmd))
            cmd.commit()
            cmd.waitUntilCompleted()
            precondition(cmd.status == .completed)
            let p = host.scratch.contents().assumingMemoryBound(to: UInt32.self)
            for y in 0..<31 {
                for x in 0..<53 {
                    precondition(p[y*64+x] == (format < 80 ? 0xff0000ff : 0xffff0000))
                }
            }
        }

        print("GPU PASS: four texture formats, five queues and complete readback")
    }
}
