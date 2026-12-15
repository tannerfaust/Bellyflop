import AVFoundation
import os

/// Session control and sample delivery share a serial queue. Each listener owns
/// its own input. The microphone is opened only after the listener authorizes it.
final class MicrophoneInput: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "Bellyflop.Microphone", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var output: AVCaptureAudioDataOutput?
    private var watchdog: DispatchSourceTimer?
    private var lastSample: TimeInterval = 0
    private var onSample: ((CMSampleBuffer, Float) throws -> Void)?
    private var onFailure: ((String) -> Void)?

    func start(
        onSample: @escaping (CMSampleBuffer, Float) throws -> Void,
        onFailure: @escaping (String) -> Void
    ) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let device = AVCaptureDevice.default(for: .audio), device.isConnected else {
            throw VoiceError("Connect a microphone and choose it in System Settings → Sound → Input.")
        }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw VoiceError("The selected microphone is unavailable.") }
        session.addInput(input)
        // Request native audio. Device sample rates can change, e.g. with Bluetooth input.
        let audio = AVCaptureAudioDataOutput()
        guard session.canAddOutput(audio) else { throw VoiceError("This microphone cannot supply audio.") }
        session.addOutput(audio)
        self.session = session
        self.output = audio
        self.onSample = onSample
        self.onFailure = onFailure
        audio.setSampleBufferDelegate(self, queue: queue)
        session.startRunning()
        guard session.isRunning else { throw VoiceError("Couldn’t start the microphone. Check Sound → Input.") }
        lastSample = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, ProcessInfo.processInfo.systemUptime - lastSample > 3 else { return }
            onFailure("Microphone input stopped. Check the device, then start listening again.")
        }
        watchdog = timer
        timer.resume()
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard output === self.output, sampleBuffer.isValid, sampleBuffer.numSamples > 0 else { return }
        lastSample = ProcessInfo.processInfo.systemUptime
        do {
            try onSample?(sampleBuffer, connection.audioChannels.first?.averagePowerLevel ?? -80)
        } catch {
            onFailure?(error.localizedDescription)
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        watchdog?.cancel()
        watchdog = nil
        onSample = nil
        onFailure = nil
        output?.setSampleBufferDelegate(nil, queue: nil)
        output = nil
        session?.stopRunning()
        session = nil
    }
}

/// A persistent converter retains resampler state between device callbacks.
/// Core Media copies the actual frame range, including deinterleaved channels.
struct MicrophonePCM {
    static let rate = 16_000
    private var converter: AVAudioConverter?

    mutating func samples(_ buffer: CMSampleBuffer) throws -> [Int16] {
        let unsupported = VoiceError("Couldn’t convert microphone audio. Choose another input in Sound.")
        guard buffer.isValid, buffer.dataReadiness == .ready,
            let description = buffer.formatDescription, description.mediaType == .audio,
            let stream = description.audioStreamBasicDescription, stream.mFormatID == kAudioFormatLinearPCM,
            (8_000...192_000).contains(stream.mSampleRate), (1...32).contains(stream.mChannelsPerFrame),
            (1...256).contains(stream.mBytesPerFrame), buffer.numSamples > 0,
            buffer.numSamples <= Int(stream.mSampleRate / 2)
        else { throw unsupported }

        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = AVAudioFrameCount(buffer.numSamples)
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw unsupported }
        input.frameLength = frames
        try buffer.copyPCMData(fromRange: 0..<buffer.numSamples, into: input.mutableAudioBufferList)
        if format.sampleRate == Double(Self.rate), format.channelCount == 1,
            format.commonFormat == .pcmFormatInt16, let data = input.int16ChannelData
        {
            converter = nil
            return Array(UnsafeBufferPointer(start: data[0], count: buffer.numSamples))
        }
        if converter?.inputFormat != format {
            guard
                let mono = AVAudioFormat(
                    commonFormat: .pcmFormatInt16, sampleRate: Double(Self.rate), channels: 1,
                    interleaved: false),
                let next = AVAudioConverter(from: format, to: mono)
            else { throw unsupported }
            next.primeMethod = .none
            next.downmix = true
            converter = next
        }
        // Leave slack for fractional frames and filter delay. Supply each block
        // once, then tell the converter more audio will arrive on the next callback.
        let capacity = AVAudioFrameCount(ceil(Double(frames) * Double(Self.rate) / format.sampleRate)) + 64
        guard let converter,
            let output = AVAudioPCMBuffer(
                pcmFormat: converter.outputFormat, frameCapacity: capacity)
        else { throw unsupported }
        // The input is private to this conversion and fully initialized. Hand
        // it off once, even on SDKs with a concurrent input block signature.
        let pending = OSAllocatedUnfairLock<AVAudioPCMBuffer?>(uncheckedState: input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            let next = pending.withLockUnchecked { buffer in
                defer { buffer = nil }
                return buffer
            }
            state.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        guard status == .haveData || status == .inputRanDry,
            let data = output.int16ChannelData
        else { throw unsupported }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }
}
