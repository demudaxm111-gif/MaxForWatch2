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

import Foundation
import Metal

extension MetalHost {
    // DXGI_FORMAT_R8G8B8A8_UNORM, _SRGB and B8G8R8A8_UNORM, _SRGB.
    func target(width: Int, height: Int, format: UInt32) -> MTLTexture? {
        let pixel: MTLPixelFormat
        switch format {
        case 28: pixel = .rgba8Unorm
        case 29: pixel = .rgba8Unorm_srgb
        case 87: pixel = .bgra8Unorm
        case 91: pixel = .bgra8Unorm_srgb
        default: return nil
        }
        guard (1...16384).contains(width), (1...16384).contains(height) else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixel,
                    width: width, height: height, mipmapped: false)
        d.storageMode = .private
        d.usage = [.renderTarget, .shaderRead]
        return device.makeTexture(descriptor: d)
    }
    func clear(_ target: MTLTexture, to rgba: SIMD4<Float>, on cmd: MTLCommandBuffer) -> Bool {
        guard target.usage.contains(.renderTarget), cmd.status == .notEnqueued else { return false }
        let pass = MTLRenderPassDescriptor()
        let color = pass.colorAttachments[0]!
        color.texture = target
        color.loadAction = .clear
        color.storeAction = .store
        color.clearColor = MTLClearColorMake(Double(rgba.x),Double(rgba.y),Double(rgba.z),Double(rgba.w))
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return false }
        enc.endEncoding()
        return true
    }
    func copyPixels(_ target: MTLTexture, into dst: MTLBuffer, pitch: Int,
                    on cmd: MTLCommandBuffer) -> Bool {
        guard [.rgba8Unorm,.rgba8Unorm_srgb,.bgra8Unorm,.bgra8Unorm_srgb].contains(target.pixelFormat),
              target.textureType == .type2D, target.sampleCount == 1,
              pitch >= target.width * 4, pitch % 256 == 0, dst.length / pitch >= target.height,
              cmd.status == .notEnqueued, let enc = cmd.makeBlitCommandEncoder() else { return false }
        enc.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x:0,y:0,z:0),
                 sourceSize: MTLSize(width: target.width,height: target.height,depth:1),
                 to: dst, destinationOffset: 0, destinationBytesPerRow: pitch,
                 destinationBytesPerImage: pitch * target.height)
        enc.endEncoding()
        return true
    }
}

extension MetalHost {
    enum DrawError: Error { case invalid, unavailable }
    func makePipeline(source: String, vertex: String, fragment: String,
                      format: MTLPixelFormat) throws -> MTLRenderPipelineState {
        let opts = MTLCompileOptions()
        opts.fastMathEnabled = false
        let lib = try device.makeLibrary(source: source, options: opts)
        guard let vs = lib.makeFunction(name: vertex), let ps = lib.makeFunction(name: fragment)
            else { throw DrawError.invalid }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vs
        desc.fragmentFunction = ps
        let layout = MTLVertexDescriptor()
        for (index, entry) in [(MTLVertexFormat.float3,0),(.float4,12),(.float2,28)].enumerated() {
            layout.attributes[index].format = entry.0
            layout.attributes[index].offset = entry.1
            layout.attributes[index].bufferIndex = 0
        }
        layout.layouts[0].stride = 36
        layout.layouts[0].stepFunction = .perVertex
        desc.vertexDescriptor = layout
        desc.colorAttachments[0].pixelFormat = format
        return try device.makeRenderPipelineState(descriptor: desc)
    }
    func drawTriangles(_ pipe: MTLRenderPipelineState, in cmd: MTLCommandBuffer,
                       target: MTLTexture, vertices: [Float], constants: [UInt32],
                       pool: [SIMD4<Float>], offsets: [UInt32]) throws {
        guard cmd.status == .notEnqueued, target.usage.contains(.renderTarget),
              !vertices.isEmpty, vertices.count % 27 == 0,
              constants.count == 12, !offsets.isEmpty, offsets.count <= 1000000,
              pool.count >= 3, offsets.allSatisfy({Int($0) <= pool.count - 3}),
              Int(min(constants[8] >> 5,999999)) < offsets.count else { throw DrawError.invalid }
        func upload<T>(_ values: [T]) throws -> MTLBuffer {
            try values.withUnsafeBytes { raw in
                guard let p = raw.baseAddress, raw.count <= device.maxBufferLength,
                      let b = device.makeBuffer(bytes: p, length: raw.count, options: .storageModeShared)
                    else { throw DrawError.unavailable }
                return b
            }
        }
        let v = try upload(vertices), root = try upload(constants)
        let heap = try upload(pool), indices = try upload(offsets)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = cmd.makeRenderCommandEncoder(descriptor: pass) else { throw DrawError.unavailable }
        encoder.setRenderPipelineState(pipe)
        encoder.setVertexBuffer(v,offset: 0,index: 0)
        encoder.setFragmentBuffer(root,offset: 0,index: 0)
        encoder.setFragmentBuffer(heap,offset: 0,index: 1)
        encoder.setFragmentBuffer(indices,offset: 0,index: 2)
        var count = UInt32(offsets.count)
        encoder.setFragmentBytes(&count,length: 4,index: 3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count/9)
        encoder.endEncoding()
    }
}

extension MetalHost {
    func newTimeline(initial: UInt64) -> MTLSharedEvent? {
        guard let timeline = device.makeSharedEvent() else { return nil }
        timeline.signaledValue = initial
        return timeline
    }
}

@_cdecl("vi_fence_open")
public func fenceOpen(_ p: UnsafeMutableRawPointer?, _ initial: UInt64, _ flags: UInt32) -> UnsafeMutableRawPointer? {
    guard let p = p, flags <= 1 else { return nil }
    let host = Unmanaged<MetalHost>.fromOpaque(p).takeUnretainedValue()
    guard let event = host.newTimeline(initial: initial) else { return nil }
    return Unmanaged<AnyObject>.passRetained(event).toOpaque()
}
@_cdecl("vi_fence_close")
public func fenceClose(_ p: UnsafeMutableRawPointer?) {
    if let p = p { Unmanaged<AnyObject>.fromOpaque(p).release() }
}
