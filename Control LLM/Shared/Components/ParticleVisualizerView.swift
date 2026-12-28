//
//  ParticleVisualizerView.swift
//  Control LLM
//
//  WOPR: 700 particles drifting inside a sphere, filling a circle (spread
//  evenly from the start, nothing pushing them off the center). The dots and
//  motion are the original's (same count, speeds, bounce, 30 steps a second,
//  4pt grey dots at 80% with a 3pt glow). Only the
//  drawing changed: one Canvas stamping a pre-drawn dot, instead of 700 SwiftUI
//  views each with its own shadow re-laid-out 30 times a second.
//

import SwiftUI

struct ParticleVisualizerView: View {
    @State private var sim = ParticleSim()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            Canvas { ctx, size in
                sim.advance(to: context.date)
                guard let dot = ctx.resolveSymbol(id: 0) else { return }
                let cx = size.width / 2, cy = size.height / 2
                for p in sim.particles {
                    ctx.draw(dot, at: CGPoint(x: cx + p.x, y: cy + p.y))
                }
            } symbols: {
                Circle()
                    .fill(Color(red: 0.533, green: 0.533, blue: 0.533))
                    .frame(width: 4, height: 4)
                    .opacity(0.8)
                    .shadow(color: Color(red: 0.533, green: 0.533, blue: 0.533).opacity(0.6), radius: 3, x: 0, y: 0)
                    .frame(width: 20, height: 20)
                    .tag(0)
            }
        }
        .offset(x: -5, y: 0) // Move WOPR animation 5 points to the left
        .allowsHitTesting(false)
    }
}

/// The original particle physics, stepped at a fixed 30 times a second.
final class ParticleSim {
    static let particleCount = 700
    static let sphereRadius = 150.0

    private(set) var particles: [Particle]
    private var last: Date?
    private var pending = 0.0

    // Shared so the ring keeps its state when the screen is reopened.
    private static var cached: [Particle]?

    init() {
        particles = Self.cached ?? Self.makeParticles()
    }

    private static func makeParticles() -> [Particle] {
        (0..<particleCount).map { index in
            // Even over the disc: radius from the square root of a random number.
            let angle = Double.random(in: 0...(2 * .pi))
            let radius = sphereRadius * 0.97 * sqrt(Double.random(in: 0...1))
            let speed = Double.random(in: 0.2...0.4)
            let velocityAngle = Double.random(in: 0...(2 * .pi))
            return Particle(
                id: index,
                x: radius * cos(angle),
                y: radius * sin(angle),
                z: Double.random(in: -5...5),
                vx: speed * cos(velocityAngle),
                vy: speed * sin(velocityAngle),
                vz: Double.random(in: -0.08...0.08))
        }
    }

    func advance(to date: Date) {
        let dt = last.map { date.timeIntervalSince($0) } ?? 0
        last = date
        pending = min(pending + dt, 0.2)
        while pending >= 1.0 / 30.0 {
            pending -= 1.0 / 30.0
            step()
        }
        Self.cached = particles
    }

    private func step() {
        let R = Self.sphereRadius
        for i in particles.indices {
            var p = particles[i]
            p.x += p.vx
            p.y += p.vy
            p.z += p.vz

            // Bounce off the sphere.
            let distance = sqrt(p.x * p.x + p.y * p.y + p.z * p.z)
            if distance > R {
                let scale = R / distance
                p.x *= scale; p.y *= scale; p.z *= scale
                let nx = p.x / distance, ny = p.y / distance, nz = p.z / distance
                let dot = p.vx * nx + p.vy * ny + p.vz * nz
                p.vx -= 2.0 * dot * nx
                p.vy -= 2.0 * dot * ny
                p.vz -= 2.0 * dot * nz
            }

            particles[i] = p
        }
    }
}

struct Particle {
    let id: Int
    var x: Double
    var y: Double
    var z: Double
    var vx: Double
    var vy: Double
    var vz: Double
}
