//
//  FlowingLiquidView.swift
//  Control LLM
//
//  TARS: the flowing ring (FlowingRingShaders.metal), unchanged in look. The
//  Metal view drives itself at 30 frames a second from the clock, so SwiftUI
//  does no work per frame; it pauses when off screen or in the background.
//  While the phone speaks, the ring turns near-white (the shader's own
//  activation brightness, eased in and out).
//

import SwiftUI
import MetalKit

struct FlowingLiquidView: View {
    var speaking = false

    var body: some View {
        FlowingRingShaderView(speaking: speaking)
            .frame(width: 400, height: 400) // the ring's original size
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(x: -5, y: 0) // Move TARS animation 5 points to the left
            .allowsHitTesting(false)
    }
}

struct FlowingRingShaderView: UIViewRepresentable {
    var speaking = false
    var ringRadius: Float = 140

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.delegate = context.coordinator
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.colorPixelFormat = .bgra8Unorm
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 30
        context.coordinator.setup(view)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.ringRadius = ringRadius
        context.coordinator.speaking = speaking
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        uiView.isPaused = true
        uiView.delegate = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, MTKViewDelegate {
        private var commandQueue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var vertexBuffer: MTLBuffer?
        private let start = CACurrentMediaTime()
        private var lastFrame = CACurrentMediaTime()

        var ringRadius: Float = 140
        var speaking = false
        /// 0 normally; eases toward `lift` while speaking.
        private var activation: Float = 0
        private let lift: Float = 1.0   // the shader's full "activated" brightness

        func setup(_ view: MTKView) {
            guard let device = view.device else { return }
            commandQueue = device.makeCommandQueue()
            // Full-screen quad: x, y, z, u, v.
            let vertices: [Float] = [
                -1, -1, 0, 0, 0,   1, -1, 0, 1, 0,   1, 1, 0, 1, 1,
                -1, -1, 0, 0, 0,   1, 1, 0, 1, 1,  -1, 1, 0, 0, 1,
            ]
            vertexBuffer = device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<Float>.size)

            let library = device.makeDefaultLibrary()
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library?.makeFunction(name: "vertexShader")
            descriptor.fragmentFunction = library?.makeFunction(name: "fragmentShader")
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = view.colorPixelFormat
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .sourceAlpha
            color.sourceAlphaBlendFactor = .sourceAlpha
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let pipeline, let vertexBuffer,
                  let pass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let buffer = commandQueue?.makeCommandBuffer(),
                  let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }

            let now = CACurrentMediaTime()
            let dt = Float(min(now - lastFrame, 0.1))
            lastFrame = now
            activation += ((speaking ? lift : 0) - activation) * (1 - exp(-dt * 3))

            // time, ring radius, activation (0 = the original resting look)
            var uniforms: [Float] = [Float(now - start), ringRadius, activation]
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
            encoder.setFragmentBytes(&uniforms, length: uniforms.count * MemoryLayout<Float>.size, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }
    }
}
