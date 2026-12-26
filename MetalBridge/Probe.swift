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

let sampleSource = """
        #include <metal_stdlib>
        using namespace metal;
        struct Attributes { float3 xyz [[attribute(0)]]; float4 tint [[attribute(1)]]; float2 coord [[attribute(2)]]; };
        struct Pass { float4 clip [[position]]; float2 coord; float4 tint; };
        vertex Pass testVertex(Attributes v [[stage_in]]) {
            return {float4(v.xyz,1.0), v.coord, v.tint};
        }
        fragment float4 testPixel(Pass payload [[stage_in]], constant uint *choice [[buffer(0)]],
          device const float4 *palette [[buffer(1)]], device const uint *table [[buffer(2)]],
          constant uint &n [[buffer(3)]]) {
            if (choice[0]>=n) return float4(0);
            return float4(payload.coord.x, palette[table[choice[0]]].y, payload.tint.z, 1.0);
        }
        """
        let canvas = host.target(width:64,height:64,format:28)!
        let pipeline = try! host.makePipeline(source:sampleSource,vertex:"testVertex",fragment:"testPixel",format:.rgba8Unorm)
        let draw = host.begin(queue:queueCreate(ptr,0),allocator:allocatorCreate(ptr,0))!
        precondition(host.clear(canvas,to:SIMD4<Float>(0,0,0,1),on:draw))
        let points:[Float] = [-1,-1,0, 0,0,1,1, 0,0, 1,-1,0, 0,0,1,1, 0,0, 0,1,0, 0,0,1,1, 0,0]
        try! host.drawTriangles(pipeline,in:draw,target:canvas,vertices:points,
             constants:Array(repeating:0,count:12),pool:[SIMD4<Float>(0,1,0,0),.zero,.zero],offsets:[0])
        precondition(host.copyPixels(canvas,into:host.scratch,pitch:256,on:draw))
        draw.commit()
        draw.waitUntilCompleted()
        precondition(draw.status == .completed)
        let pixels = host.scratch.contents().assumingMemoryBound(to:UInt32.self)
        precondition(pixels[32*64+32] == 0xffffff00 && pixels[0] == 0xff000000)
guard let eventPtr = fenceOpen(ptr,0,1) else { fatalError("No shared event") }
        defer { fenceClose(eventPtr) }
        let event = Unmanaged<AnyObject>.fromOpaque(eventPtr).takeUnretainedValue() as! MTLSharedEvent
        let producer = host.begin(queue:queueCreate(ptr,2),allocator:allocatorCreate(ptr,2))!
        let consumer = host.begin(queue:queueCreate(ptr,0),allocator:allocatorCreate(ptr,0))!
        let fill = producer.makeBlitCommandEncoder()!
        fill.fill(buffer:host.scratch,range:0..<256,value:37)
        fill.endEncoding()
        producer.encodeSignalEvent(event,value:1)
        consumer.encodeWaitForEvent(event,value:1)
        let copy = consumer.makeBlitCommandEncoder()!
        let next = host.device.makeBuffer(length:256,options:.storageModeShared)!
        copy.copy(from:host.scratch,sourceOffset:0,to:next,destinationOffset:0,size:256)
        copy.endEncoding()
        consumer.encodeSignalEvent(event,value:2)
        producer.commit()
        consumer.commit()
        consumer.waitUntilCompleted()
        precondition(consumer.status == .completed && event.signaledValue == 2)
        precondition((0..<256).allSatisfy { next.contents().assumingMemoryBound(to:UInt8.self)[$0] == 37 })
        print("GPU PASS: cross-queue visibility, triangle readback, four texture formats, five queues and complete readback")
    }
}
