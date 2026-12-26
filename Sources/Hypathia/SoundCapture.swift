import AVFoundation
import Foundation
import HypathiaCore
import ScreenCaptureKit

/// Hears what the Mac plays (the call) and, if asked, the microphone.
/// Gives out 16 kHz mono 16-bit sound. Pictures are taken in WindowCapture.
final class SoundCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let call: AsyncStream<Data>.Continuation
    private let mic: AsyncStream<Data>.Continuation?
    private let onStop: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "sound")
    private var stream: SCStream?
    // Used only on `queue`.
    private let callResampler = Resampler()
    private let micResampler = Resampler()

    init(call: AsyncStream<Data>.Continuation, mic: AsyncStream<Data>.Continuation?, onStop: @escaping @Sendable (String) -> Void) {
        self.call = call; self.mic = mic; self.onStop = onStop
    }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw HelperError("no display found") }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 1
        config.captureMicrophone = mic != nil
        // A stream always has a picture; keep it tiny and never read it.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 10, timescale: 1)
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        if mic != nil { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        try await s.startCapture()
        stream = s
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
        finish()
    }

    func finish() { call.finish(); mic?.finish() }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid else { return }
        switch type {
        case .audio: if let d = callResampler.pcm(sample) { call.yield(d) }
        case .microphone: if let d = micResampler.pcm(sample) { mic?.yield(d) }
        default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { onStop(error.localizedDescription) }
}

private final class Resampler {
    private let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Scribe.sampleRate), channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?

    func pcm(_ sample: CMSampleBuffer) -> Data? {
        guard var asbd = sample.formatDescription?.audioStreamBasicDescription, let input = AVAudioFormat(streamDescription: &asbd) else { return nil }
        if converter?.inputFormat != input { converter = AVAudioConverter(from: input, to: output) }
        guard let converter else { return nil }
        return try? sample.withAudioBufferList { list, _ -> Data? in
            guard let from = AVAudioPCMBuffer(pcmFormat: input, bufferListNoCopy: list.unsafePointer),
                  let to = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(Double(from.frameLength) * output.sampleRate / input.sampleRate) + 64)
            else { return nil }
            var given = false
            var error: NSError?
            converter.convert(to: to, error: &error) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return from
            }
            guard error == nil, to.frameLength > 0, let samples = to.int16ChannelData else { return nil }
            return Data(bytes: samples[0], count: Int(to.frameLength) * 2)
        }
    }
}
