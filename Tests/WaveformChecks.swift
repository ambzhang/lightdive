import AppKit
import SwiftUI

// Compile with Sources/Waveform.swift. Uses synthetic levels, no microphone or desktop.
@main @MainActor enum WaveformChecks {
    static func main() throws {
        let silence = Array(repeating: 0.0, count: 25)
        let speech: [Double] = [0.08,0.2,0.5,0.23,0.12,0.62,0.31,0.45,0.92,0.72,0.32,0.20,0.8,1,0.67,0.41,0.6,0.93,0.37,0.27,0.5,0.25,0.15,0.28,0.1]
        for scale in [1,2] {
            var capsule: NSColor?
            func frame(_ live: Bool, _ values: [Double], _ time: Double, _ name: String) throws -> Data {
                let renderer = ImageRenderer(content: Waveform(live: live, samples: values, time: time))
                renderer.scale = CGFloat(scale)
                let image = NSBitmapImageRep(cgImage: renderer.cgImage!)
                precondition(image.pixelsWide == 126 * scale && image.pixelsHigh == 24 * scale)
                for i in 0..<25 {
                    let x = (15 + i * 4) * scale
                    func pixel(_ dx: Int, _ dy: Int) -> NSColor {
                        image.colorAt(x: x + dx * scale, y: (12 + dy) * scale)!.usingColorSpace(.sRGB)!
                    }
                    let ink = pixel(0, 0)
                    let base = pixel(0, -11)
                    if capsule == nil { capsule = base }
                    precondition(base == capsule, "Background changed with microphone state")
                    precondition(abs(base.alphaComponent - 0.78) < 0.01)
                    // Compare rendered colors across states, including color-space conversion.
                    precondition(base.redComponent < base.blueComponent && base.blueComponent < 0.18)
                    if live {
                        precondition(ink.greenComponent > 0.86 && ink.redComponent < 0.55)
                        // The live bar has no dark dot or semi-transparent gap in its middle.
                        precondition(ink.alphaComponent > 0.99 && pixel(0, -1).greenComponent > 0.86)
                    } else {
                        precondition(ink.greenComponent < (scale == 1 ? 0.38 : 0.20) && ink != base)
                        for dy in [-4, -3, 2, 3] {
                            precondition(pixel(0, dy) == base, "Residual bar in the paused state")
                        }
                    }
                }
                let data = image.representation(using: .png, properties: [:])!
                if let folder = CommandLine.arguments.dropFirst().first {
                    try data.write(to: URL(fileURLWithPath:folder).appendingPathComponent("\(name)-\(scale)x.png"))
                }
                return data
            }
            let paused = try frame(false, silence, 0, "paused")
            let ambient = try frame(true, silence, 0, "quiet")
            let next = try frame(true, silence, 0.36, "listening")
            let speaking = try frame(true, speech, 0.36, "speaking")
            let stopped = try frame(false, speech, 0.56, "stopped")
            precondition(paused == stopped && ambient != next && speaking != next)
            print("PASS \(scale)x · same capsule · dots → green motion → speech → identical paused dots")
        }
    }
}
