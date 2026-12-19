// Snow Day: plays what the audio queue holds.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import AVFoundation
import CRetroHost

final class AudioOutput {
    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private let scratch: UnsafeMutablePointer<Float>
    private let scratchFrames = 8192
    private(set) var sampleRate: Double = 48000

    init() {
        scratch = .allocate(capacity: scratchFrames * 2)
        scratch.initialize(repeating: 0, count: scratchFrames * 2)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        if rate > 8000 { sampleRate = rate }
    }

    deinit {
        stop()
        scratch.deallocate()
    }

    /// Starts pulling from `queue` (an rh_audio made for `sampleRate`).
    func start(queue: OpaquePointer?) {
        guard node == nil, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }
        let scratch = self.scratch
        let limit = scratchFrames
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            let frames = min(Int(frameCount), limit)
            rh_audio_pull(queue, scratch, UInt32(frames))
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            guard buffers.count >= 2, let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            for i in 0..<frames {
                left[i] = scratch[i * 2]
                right[i] = scratch[i * 2 + 1]
            }
            for i in frames..<Int(frameCount) { left[i] = 0; right[i] = 0 }
            return noErr
        }
        node = source
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { log("Audio didn't start: \(error.localizedDescription)") }
    }

    func setPaused(_ paused: Bool) {
        if paused { engine.pause() } else if !engine.isRunning { try? engine.start() }
    }

    func stop() {
        engine.stop()
        if let node { engine.detach(node) }
        node = nil
    }
}
