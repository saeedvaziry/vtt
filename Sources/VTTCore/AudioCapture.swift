import AVFoundation
import Accelerate
import CoreAudio
import Foundation

public struct AudioInputDevice: Sendable, Identifiable, Equatable, Hashable {
    public let uid: String
    public let name: String
    public let isDefault: Bool
    public var id: String { uid }
}

public struct AudioLevelSnapshot: Sendable, Equatable {
    /// Normalized overall RMS level in [0, 1].
    public let rms: Float
    /// Peak sample magnitude in [0, 1].
    public let peak: Float
    /// 24 logarithmically-spaced frequency equalizer bands in [0, 1] for smooth UI bars.
    public let bands: [Float]

    public static let silent = AudioLevelSnapshot(rms: 0, peak: 0, bands: Array(repeating: 0, count: 24))
}

/// Low-latency microphone capture using AVAudioSinkNode (~5–11 ms hardware callbacks
/// instead of AVAudioEngine's throttled 100 ms / 10 fps installTap).
public final class AudioCapture: @unchecked Sendable {
    public static let targetSampleRate: Double = 16_000
    public static let bandCount: Int = 24

    private let lock = NSLock()
    private let processingQueue = DispatchQueue(label: "com.vtt.audio-processing", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private var sinkNode: AVAudioSinkNode?
    private var recordedSamples: [Float] = []
    private var isRecording = false
    private var latestLevels: AudioLevelSnapshot = .silent

    // Protected by `processingQueue`
    private var smoothedBands = [Float](repeating: 0, count: bandCount)
    private var smoothedRMS: Float = 0
    private var fftBuffer: [Float] = []

    // Precomputed FFT resources (512 samples @ 16 kHz = 32 ms window, updated every hardware callback)
    private let fftSize = 512
    private let fftSetup: vDSP_DFT_Setup?
    private let hannWindow: [Float]
    private var windowedBuffer = [Float](repeating: 0, count: 512)
    private let zeroImag = [Float](repeating: 0, count: 512)
    private var realOut = [Float](repeating: 0, count: 512)
    private var imagOut = [Float](repeating: 0, count: 512)
    private var magnitudes = [Float](repeating: 0, count: 256)

    // Callback fired on a background queue with new 16 kHz mono float32 chunks.
    public var onSamples: (@Sendable ([Float]) -> Void)?
    // Callback fired on a background queue at hardware cadence (~60–120+ Hz) with fresh levels.
    public var onLevels: (@Sendable (AudioLevelSnapshot) -> Void)?

    public init() {
        self.fftSetup = vDSP_DFT_zop_CreateSetup(nil, 512, .FORWARD)
        var window = [Float](repeating: 0, count: 512)
        vDSP_hann_window(&window, 512, Int32(vDSP_HANN_NORM))
        self.hannWindow = window
    }

    deinit {
        stop()
        if let setup = fftSetup {
            vDSP_DFT_DestroySetup(setup)
        }
    }

    /// Lock-light snapshot suitable for polling directly inside a 60–120 Hz DisplayLink / TimelineView.
    public func currentLevels() -> AudioLevelSnapshot {
        lock.lock()
        let snapshot = latestLevels
        lock.unlock()
        return snapshot
    }

    public static func availableInputDevices() -> [AudioInputDevice] {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0, nil,
            &dataSize
        ) == noErr else { return [] }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0, nil,
            &dataSize,
            &deviceIDs
        ) == noErr else { return [] }

        let defaultUID = defaultInputDeviceUID()
        var devices: [AudioInputDevice] = []
        for id in deviceIDs {
            guard hasInputStreams(deviceID: id),
                  let uid = stringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(deviceID: id, selector: kAudioObjectPropertyName)
            else { continue }
            devices.append(AudioInputDevice(uid: uid, name: name, isDefault: uid == defaultUID))
        }
        return devices
    }

    public func start(deviceUID: String? = nil) throws {
        stop()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode

        if let deviceUID, let deviceID = Self.deviceID(forUID: deviceUID) {
            var dev = deviceID
            if let audioUnit = inputNode.audioUnit {
                AudioUnitSetProperty(
                    audioUnit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &dev,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
            }
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(domain: "VTT.AudioCapture", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "No active microphone input format available.",
            ])
        }

        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        )!

        let converter = AVAudioConverter(from: inputFormat, to: targetFormat)
        let inputRate = inputFormat.sampleRate
        let channelCount = Int(inputFormat.channelCount)

        lock.lock()
        recordedSamples.removeAll(keepingCapacity: true)
        latestLevels = .silent
        isRecording = true
        self.engine = engine
        lock.unlock()

        processingQueue.async { [weak self] in
            guard let self else { return }
            self.fftBuffer.removeAll(keepingCapacity: true)
            self.smoothedBands = [Float](repeating: 0, count: Self.bandCount)
            self.smoothedRMS = 0
        }

        // AVAudioSinkNode receives raw hardware IO buffers (typically 256–512 frames = 5–11 ms @ 48 kHz),
        // giving crisp 60–120+ Hz spectrum updates without installTap's 100 ms throttling.
        let sink = AVAudioSinkNode { [weak self] _, frameCount, audioBufferList -> OSStatus in
            guard let self, frameCount > 0 else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
            guard let first = abl.first, let srcData = first.mData else { return noErr }

            let frames = Int(frameCount)
            let isNonInterleaved = abl.count >= channelCount && channelCount > 1
            var monoInput = [Float](repeating: 0, count: frames)

            if isNonInterleaved {
                let scale = 1.0 / Float(channelCount)
                for ch in 0..<channelCount {
                    guard let ptr = abl[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                    vDSP_vsma(ptr, 1, [scale], monoInput, 1, &monoInput, 1, vDSP_Length(frames))
                }
            } else if channelCount > 1 && first.mNumberChannels >= UInt32(channelCount) {
                let ptr = srcData.assumingMemoryBound(to: Float.self)
                let scale = 1.0 / Float(channelCount)
                for i in 0..<frames {
                    var sum: Float = 0
                    for ch in 0..<channelCount {
                        sum += ptr[i * channelCount + ch]
                    }
                    monoInput[i] = sum * scale
                }
            } else {
                let ptr = srcData.assumingMemoryBound(to: Float.self)
                monoInput.withUnsafeMutableBufferPointer { dst in
                    dst.baseAddress?.update(from: ptr, count: frames)
                }
            }

            let capturedMono = monoInput
            self.processingQueue.async { [weak self] in
                guard let self else { return }
                let mono16k = Self.resampleTo16k(
                    monoSamples: capturedMono,
                    inputSampleRate: inputRate,
                    targetFormat: targetFormat,
                    converter: converter
                )
                self.processSamplesOnQueue(mono16k)
            }
            return noErr
        }

        self.sinkNode = sink
        engine.attach(sink)
        engine.connect(inputNode, to: sink, format: inputFormat)

        engine.prepare()
        try engine.start()
    }

    /// Stops recording and returns all captured 16 kHz mono float32 samples.
    @discardableResult
    public func stop() -> [Float] {
        lock.lock()
        let currentEngine = engine
        let currentSink = sinkNode
        engine = nil
        sinkNode = nil
        isRecording = false
        latestLevels = .silent
        lock.unlock()

        if let currentEngine {
            currentEngine.stop()
            if let currentSink {
                currentEngine.detach(currentSink)
            }
        }

        let captured = processingQueue.sync { () -> [Float] in
            lock.lock()
            let samples = recordedSamples
            recordedSamples.removeAll(keepingCapacity: false)
            latestLevels = .silent
            lock.unlock()
            fftBuffer.removeAll(keepingCapacity: false)
            smoothedBands = [Float](repeating: 0, count: Self.bandCount)
            smoothedRMS = 0
            return samples
        }

        onLevels?(.silent)
        return captured
    }

    private func processSamplesOnQueue(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        lock.lock()
        guard isRecording else {
            lock.unlock()
            return
        }
        recordedSamples.append(contentsOf: samples)
        let samplesCallback = onSamples
        let levelsCallback = onLevels
        lock.unlock()

        fftBuffer.append(contentsOf: samples)
        if fftBuffer.count > fftSize * 2 {
            fftBuffer.removeFirst(fftBuffer.count - fftSize)
        }

        let levelSnapshot: AudioLevelSnapshot
        if fftBuffer.count >= fftSize {
            levelSnapshot = computeLevels(window: Array(fftBuffer.suffix(fftSize)))
        } else {
            var padded = [Float](repeating: 0, count: fftSize)
            let start = fftSize - fftBuffer.count
            for i in 0..<fftBuffer.count { padded[start + i] = fftBuffer[i] }
            levelSnapshot = computeLevels(window: padded)
        }

        lock.lock()
        if isRecording {
            latestLevels = levelSnapshot
        }
        lock.unlock()

        samplesCallback?(samples)
        levelsCallback?(levelSnapshot)
    }

    private func computeLevels(window: [Float]) -> AudioLevelSnapshot {
        var rmsRaw: Float = 0
        var peakRaw: Float = 0
        vDSP_rmsqv(window, 1, &rmsRaw, vDSP_Length(window.count))
        vDSP_maxmgv(window, 1, &peakRaw, vDSP_Length(window.count))

        // Map RMS logarithmically to [0, 1] for natural responsiveness.
        let rmsDB = 20 * log10f(max(rmsRaw, 1e-6))
        let normRMS = max(0, min(1, (rmsDB + 52) / 40))
        smoothedRMS = smoothedRMS * 0.42 + normRMS * 0.58

        let peakDB = 20 * log10f(max(peakRaw, 1e-6))
        let normPeak = max(0, min(1, (peakDB + 52) / 40))

        var bands = smoothedBands
        if let setup = fftSetup, window.count == fftSize {
            vDSP_vmul(window, 1, hannWindow, 1, &windowedBuffer, 1, vDSP_Length(fftSize))
            vDSP_DFT_Execute(setup, windowedBuffer, zeroImag, &realOut, &imagOut)

            let half = fftSize / 2
            let invHalf = 1.0 / Float(half)
            for i in 0..<half {
                let re = realOut[i]
                let im = imagOut[i]
                magnitudes[i] = sqrtf(re * re + im * im) * invHalf
            }

            // Voice-weighted log spacing across ~100 Hz – 7200 Hz (bins 3..225 @ 16kHz/512)
            let minBin: Float = 3
            let maxBin: Float = 225
            for b in 0..<Self.bandCount {
                let t0 = Float(b) / Float(Self.bandCount)
                let t1 = Float(b + 1) / Float(Self.bandCount)
                let startBin = max(1, min(half - 1, Int(minBin * powf(maxBin / minBin, t0))))
                let endBin = max(startBin + 1, min(half, Int(minBin * powf(maxBin / minBin, t1))))
                var sum: Float = 0
                for bin in startBin..<endBin {
                    sum += magnitudes[bin]
                }
                let avg = sum / Float(endBin - startBin)
                let db = 20 * log10f(max(avg, 1e-6))
                let normalized = max(0, min(1, (db + 62) / 46))
                // Fast attack, fluid decay tuned for ~90–120 Hz hardware updates
                let prev = smoothedBands[b]
                let alpha: Float = normalized > prev ? 0.52 : 0.16
                bands[b] = prev + (normalized - prev) * alpha
            }
            smoothedBands = bands
        }

        return AudioLevelSnapshot(rms: smoothedRMS, peak: normPeak, bands: bands)
    }

    private static func resampleTo16k(
        monoSamples: [Float],
        inputSampleRate: Double,
        targetFormat: AVAudioFormat,
        converter: AVAudioConverter?
    ) -> [Float] {
        guard !monoSamples.isEmpty else { return [] }
        if abs(inputSampleRate - Self.targetSampleRate) < 1.0 {
            return monoSamples
        }

        // Anti-aliased boxcar+linear downsample (zero AVAudioBuffer allocations, preserves speech clarity @ 44.1/48/96 kHz -> 16 kHz)
        let ratio = inputSampleRate / Self.targetSampleRate
        let outCount = Int(Double(monoSamples.count) / ratio)
        guard outCount > 0 else { return [] }
        var out = [Float](repeating: 0, count: outCount)
        let maxIdx = monoSamples.count - 1
        for i in 0..<outCount {
            let startPos = Double(i) * ratio
            let endPos = min(Double(monoSamples.count), startPos + ratio)
            let startIdx = Int(startPos)
            let endIdx = min(maxIdx, Int(ceil(endPos)) - 1)
            if startIdx >= endIdx {
                out[i] = monoSamples[min(maxIdx, startIdx)]
            } else {
                var sum: Float = 0
                var weight: Float = 0
                for j in startIdx...endIdx {
                    let w = Float(min(endPos, Double(j + 1)) - max(startPos, Double(j)))
                    if w > 0 {
                        sum += monoSamples[j] * w
                        weight += w
                    }
                }
                out[i] = weight > 0 ? sum / weight : 0
            }
        }
        _ = converter
        return out
    }

    private static func defaultInputDeviceUID() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0, nil,
            &size,
            &deviceID
        ) == noErr else { return nil }
        return stringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID)
    }

    private static func deviceID(forUID targetUID: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0, nil,
            &dataSize
        ) == noErr else { return nil }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0, nil,
            &dataSize,
            &ids
        ) == noErr else { return nil }
        return ids.first { stringProperty(deviceID: $0, selector: kAudioDevicePropertyDeviceUID) == targetUID }
    }

    private static func hasInputStreams(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { ptr in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, ptr)
        }
        guard status == noErr, let cf = value else { return nil }
        return cf as String
    }
}
