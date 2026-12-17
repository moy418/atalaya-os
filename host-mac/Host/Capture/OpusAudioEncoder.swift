import Foundation
import AudioToolbox
import AVFoundation
import CoreAudio
import CoreMedia
import AtalayaKit

private let kInputEmptyStatus: OSStatus = 1001

private struct AudioConverterInputContext {
    var dataPtr: UnsafeRawPointer?
    var availableFrames: UInt32
    var providedFrames: UInt32
    var bytesPerFrame: UInt32
    var channels: UInt32
}

private let audioConverterInputProc: AudioConverterComplexInputDataProc = { _, ioNumberDataPackets, ioData, outDataPacketDescription, inUserData in
    outDataPacketDescription?.pointee = nil
    guard let inUserData else {
        ioNumberDataPackets.pointee = 0
        return kInputEmptyStatus
    }
    let ctx = inUserData.assumingMemoryBound(to: AudioConverterInputContext.self)
    let remaining = ctx.pointee.availableFrames - ctx.pointee.providedFrames
    guard remaining > 0, let basePtr = ctx.pointee.dataPtr else {
        ioNumberDataPackets.pointee = 0
        return kInputEmptyStatus
    }

    let toProvide = min(ioNumberDataPackets.pointee, remaining)
    let byteOffset = Int(ctx.pointee.providedFrames) * Int(ctx.pointee.bytesPerFrame)
    let byteCount = toProvide * ctx.pointee.bytesPerFrame

    ioData.pointee.mNumberBuffers = 1
    ioData.pointee.mBuffers.mNumberChannels = ctx.pointee.channels
    ioData.pointee.mBuffers.mDataByteSize = byteCount
    ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: basePtr.advanced(by: byteOffset))

    ctx.pointee.providedFrames += toProvide
    ioNumberDataPackets.pointee = toProvide
    return noErr
}

/// Encodes ScreenCaptureKit audio `CMSampleBuffer`s into 20 ms Opus `AudioPacket`s using Apple's
/// built-in AudioToolbox `AudioConverter` (`kAudioFormatOpus`) with zero external dependencies.
/// Must be used from a single serial dispatch queue (`audioQueue`).
final class OpusAudioEncoder {
    var onPacket: ((AudioPacket) -> Void)?

    private var converter: AudioConverterRef?
    private var configuredSampleRate: Double = 0
    private var useInt16Input = false

    // Interleaved stereo Float32 FIFO
    private var fifo: [Float] = []
    private var fifoReadIndex = 0
    private let maxFifoSamples = AudioFormat.sampleRate * AudioFormat.channels / 5 // 200 ms cap

    private var outputBuffer: [UInt8] = [UInt8](repeating: 0, count: 4000)
    private var scratchFloat: [Float] = []
    private var scratchInt16: [Int16] = []

    private var seq: UInt32 = 0
    private var nextPtsMicros: UInt64 = 0
    private var hasPts = false
    private var discontinuity = false

    init() {
        fifo.reserveCapacity(maxFifoSamples)
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        if let converter {
            AudioConverterDispose(converter)
            self.converter = nil
        }
        configuredSampleRate = 0
        fifo.removeAll(keepingCapacity: false)
        fifoReadIndex = 0
        hasPts = false
        discontinuity = false
    }

    func process(_ sampleBuffer: CMSampleBuffer) {
        guard sampleBuffer.isValid,
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return
        }
        let asbd = asbdPtr.pointee
        guard asbd.mFormatID == kAudioFormatLinearPCM, asbd.mSampleRate > 0, asbd.mChannelsPerFrame > 0 else {
            return
        }

        if converter == nil || abs(configuredSampleRate - asbd.mSampleRate) > 1.0 {
            if !setupConverter(inputSampleRate: asbd.mSampleRate) {
                return
            }
            if configuredSampleRate > 0 {
                discontinuity = true
                hasPts = false
            }
            configuredSampleRate = asbd.mSampleRate
        }

        var sizeNeeded = 0
        let sizeStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &sizeNeeded,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard sizeStatus == noErr || sizeNeeded > 0 else { return }

        let ablRaw = UnsafeMutableRawPointer.allocate(
            byteCount: sizeNeeded,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { ablRaw.deallocate() }
        let ablPtr = ablRaw.assumingMemoryBound(to: AudioBufferList.self)

        var blockBuffer: CMBlockBuffer?
        let fetchStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: sizeNeeded,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard fetchStatus == noErr else { return }

        let sampleCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard sampleCount > 0 else { return }

        if !hasPts {
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let resolved = pts.isValid ? pts : CMClockGetTime(CMClockGetHostTimeClock())
            let micros = resolved.seconds.isFinite ? UInt64(max(0, resolved.seconds * 1_000_000)) : 0
            nextPtsMicros = micros
            hasPts = true
        }

        withExtendedLifetime(blockBuffer) {
            appendToFifo(ablPtr: ablPtr, asbd: asbd, frameCount: sampleCount)
        }

        let inputFramesPerPacket = max(1, Int((configuredSampleRate * Double(AudioFormat.frameMs) / 1000.0).rounded()))
        encodeAvailablePackets(inputFramesPerPacket: inputFramesPerPacket)
    }

    // MARK: - Converter setup

    private func setupConverter(inputSampleRate: Double) -> Bool {
        if let converter {
            AudioConverterDispose(converter)
            self.converter = nil
        }

        var outFormat = AudioStreamBasicDescription(
            mSampleRate: Float64(AudioFormat.sampleRate),
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(AudioFormat.frameSamples),
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(AudioFormat.channels),
            mBitsPerChannel: 0,
            mReserved: 0
        )

        var floatIn = AudioStreamBasicDescription(
            mSampleRate: inputSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(AudioFormat.channels * MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(AudioFormat.channels * MemoryLayout<Float>.size),
            mChannelsPerFrame: UInt32(AudioFormat.channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )

        var created: AudioConverterRef?
        var status = AudioConverterNew(&floatIn, &outFormat, &created)
        if status == noErr, let conv = created {
            useInt16Input = false
            return finishConverterSetup(conv)
        }

        // Some macOS versions require signed 16-bit integer PCM input for kAudioFormatOpus.
        var int16In = AudioStreamBasicDescription(
            mSampleRate: inputSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(AudioFormat.channels * MemoryLayout<Int16>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(AudioFormat.channels * MemoryLayout<Int16>.size),
            mChannelsPerFrame: UInt32(AudioFormat.channels),
            mBitsPerChannel: 16,
            mReserved: 0
        )

        created = nil
        status = AudioConverterNew(&int16In, &outFormat, &created)
        if status == noErr, let conv = created {
            useInt16Input = true
            return finishConverterSetup(conv)
        }

        hostLog("[Audio] AudioConverterNew(Opus) failed: \(status)")
        return false
    }

    private func finishConverterSetup(_ conv: AudioConverterRef) -> Bool {
        converter = conv

        var bitrate = UInt32(AudioFormat.bitrate)
        let brStatus = AudioConverterSetProperty(
            conv,
            kAudioConverterEncodeBitRate,
            UInt32(MemoryLayout<UInt32>.size),
            &bitrate
        )
        if brStatus != noErr {
            hostLog("[Audio] failed to set Opus bitrate: \(brStatus)")
        }

        var maxPacketSize: UInt32 = 4000
        var propSize = UInt32(MemoryLayout<UInt32>.size)
        if AudioConverterGetProperty(conv, kAudioConverterPropertyMaximumOutputPacketSize, &propSize, &maxPacketSize) == noErr,
           maxPacketSize > 0 {
            let targetCount = max(Int(maxPacketSize), 4000)
            if outputBuffer.count < targetCount {
                outputBuffer = [UInt8](repeating: 0, count: targetCount)
            }
        }
        hostLog("[Audio] Opus AudioConverter ready (48 kHz stereo, \(AudioFormat.bitrate / 1000) kbps, int16Input=\(useInt16Input))")
        return true
    }

    // MARK: - Sample normalization to stereo interleaved Float32 FIFO

    private func appendToFifo(ablPtr: UnsafeMutablePointer<AudioBufferList>, asbd: AudioStreamBasicDescription, frameCount: Int) {
        let abl = UnsafeMutableAudioBufferListPointer(ablPtr)
        guard !abl.isEmpty else { return }

        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isSignedInt = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let channels = Int(asbd.mChannelsPerFrame)
        let bits = Int(asbd.mBitsPerChannel)

        let neededSamples = frameCount * AudioFormat.channels
        let currentAvailable = fifo.count - fifoReadIndex
        if currentAvailable + neededSamples > maxFifoSamples {
            // Drop oldest buffered audio to stay low-latency instead of building lag.
            fifo.removeAll(keepingCapacity: true)
            fifoReadIndex = 0
            discontinuity = true
            hasPts = false
        }

        if isFloat && bits == 32 {
            if isNonInterleaved {
                guard let ch0 = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                let ch1 = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil
                let max0 = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
                let max1 = abl.count > 1 ? Int(abl[1].mDataByteSize) / MemoryLayout<Float>.size : max0
                let n = min(frameCount, min(max0, max1))
                for i in 0..<n {
                    let l = ch0[i]
                    let r = ch1?[i] ?? l
                    fifo.append(l)
                    fifo.append(r)
                }
            } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) {
                let totalFloats = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
                let n = min(frameCount, totalFloats / max(1, channels))
                for i in 0..<n {
                    let base = i * channels
                    let l = ptr[base]
                    let r = channels > 1 ? ptr[base + 1] : l
                    fifo.append(l)
                    fifo.append(r)
                }
            }
        } else if isSignedInt && bits == 16 {
            let scale: Float = 1.0 / 32768.0
            if isNonInterleaved {
                guard let ch0 = abl[0].mData?.assumingMemoryBound(to: Int16.self) else { return }
                let ch1 = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Int16.self) : nil
                let max0 = Int(abl[0].mDataByteSize) / MemoryLayout<Int16>.size
                let max1 = abl.count > 1 ? Int(abl[1].mDataByteSize) / MemoryLayout<Int16>.size : max0
                let n = min(frameCount, min(max0, max1))
                for i in 0..<n {
                    let l = Float(ch0[i]) * scale
                    let r = Float(ch1?[i] ?? ch0[i]) * scale
                    fifo.append(l)
                    fifo.append(r)
                }
            } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Int16.self) {
                let totalInts = Int(abl[0].mDataByteSize) / MemoryLayout<Int16>.size
                let n = min(frameCount, totalInts / max(1, channels))
                for i in 0..<n {
                    let base = i * channels
                    let l = Float(ptr[base]) * scale
                    let r = channels > 1 ? Float(ptr[base + 1]) * scale : l
                    fifo.append(l)
                    fifo.append(r)
                }
            }
        } else if isSignedInt && bits == 32 {
            let scale: Float = 1.0 / 2147483648.0
            if isNonInterleaved {
                guard let ch0 = abl[0].mData?.assumingMemoryBound(to: Int32.self) else { return }
                let ch1 = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Int32.self) : nil
                let max0 = Int(abl[0].mDataByteSize) / MemoryLayout<Int32>.size
                let max1 = abl.count > 1 ? Int(abl[1].mDataByteSize) / MemoryLayout<Int32>.size : max0
                let n = min(frameCount, min(max0, max1))
                for i in 0..<n {
                    let l = Float(ch0[i]) * scale
                    let r = Float(ch1?[i] ?? ch0[i]) * scale
                    fifo.append(l)
                    fifo.append(r)
                }
            } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Int32.self) {
                let totalInts = Int(abl[0].mDataByteSize) / MemoryLayout<Int32>.size
                let n = min(frameCount, totalInts / max(1, channels))
                for i in 0..<n {
                    let base = i * channels
                    let l = Float(ptr[base]) * scale
                    let r = channels > 1 ? Float(ptr[base + 1]) * scale : l
                    fifo.append(l)
                    fifo.append(r)
                }
            }
        }
    }

    // MARK: - Encoding

    private func encodeAvailablePackets(inputFramesPerPacket: Int) {
        guard let converter else { return }
        let channels = AudioFormat.channels
        let samplesPerPacket = inputFramesPerPacket * channels

        while (fifo.count - fifoReadIndex) >= samplesPerPacket {
            let startIdx = fifoReadIndex
            let endIdx = startIdx + samplesPerPacket

            var outPackets: UInt32 = 1
            var packetDesc = AudioStreamPacketDescription()
            var ctx = AudioConverterInputContext(
                dataPtr: nil,
                availableFrames: UInt32(inputFramesPerPacket),
                providedFrames: 0,
                bytesPerFrame: UInt32(channels * (useInt16Input ? MemoryLayout<Int16>.size : MemoryLayout<Float>.size)),
                channels: UInt32(channels)
            )

            let status: OSStatus
            if useInt16Input {
                if scratchInt16.count < samplesPerPacket {
                    scratchInt16 = [Int16](repeating: 0, count: samplesPerPacket)
                }
                for i in 0..<samplesPerPacket {
                    let s = max(-1.0, min(1.0, fifo[startIdx + i]))
                    scratchInt16[i] = Int16((s * 32767.0).rounded())
                }
                status = scratchInt16.withUnsafeBufferPointer { inBuf in
                    ctx.dataPtr = UnsafeRawPointer(inBuf.baseAddress)
                    return runFillComplexBuffer(
                        converter: converter,
                        ctx: &ctx,
                        outPackets: &outPackets,
                        packetDesc: &packetDesc
                    )
                }
            } else {
                if scratchFloat.count < samplesPerPacket {
                    scratchFloat = [Float](repeating: 0, count: samplesPerPacket)
                }
                for i in 0..<samplesPerPacket {
                    scratchFloat[i] = fifo[startIdx + i]
                }
                status = scratchFloat.withUnsafeBufferPointer { inBuf in
                    ctx.dataPtr = UnsafeRawPointer(inBuf.baseAddress)
                    return runFillComplexBuffer(
                        converter: converter,
                        ctx: &ctx,
                        outPackets: &outPackets,
                        packetDesc: &packetDesc
                    )
                }
            }

            fifoReadIndex += Int(ctx.providedFrames) * channels
            if ctx.providedFrames == 0 {
                // Prevent spinning if the converter refused to consume input.
                fifoReadIndex = endIdx
                break
            }

            if (status == noErr || status == kInputEmptyStatus),
               outPackets == 1,
               packetDesc.mDataByteSize > 0 {
                let startByte = max(0, Int(packetDesc.mStartOffset))
                let byteCount = Int(packetDesc.mDataByteSize)
                if startByte + byteCount <= outputBuffer.count {
                    let payload = Data(outputBuffer[startByte..<(startByte + byteCount)])
                    let flags: UInt8 = discontinuity ? 1 : 0
                    discontinuity = false
                    let packet = AudioPacket(flags: flags, seq: seq, ptsMicros: nextPtsMicros, payload: payload)
                    seq &+= 1
                    nextPtsMicros &+= UInt64(AudioFormat.frameMs) * 1000
                    onPacket?(packet)
                }
            } else if status != noErr && status != kInputEmptyStatus {
                hostLog("[Audio] AudioConverterFillComplexBuffer error: \(status)")
                break
            }
        }

        if fifoReadIndex >= 4096 {
            fifo.removeFirst(fifoReadIndex)
            fifoReadIndex = 0
        }
    }

    private func runFillComplexBuffer(
        converter: AudioConverterRef,
        ctx: inout AudioConverterInputContext,
        outPackets: inout UInt32,
        packetDesc: inout AudioStreamPacketDescription
    ) -> OSStatus {
        outputBuffer.withUnsafeMutableBytes { outRaw in
            var outABL = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(AudioFormat.channels),
                    mDataByteSize: UInt32(outRaw.count),
                    mData: outRaw.baseAddress
                )
            )
            return withUnsafeMutablePointer(to: &ctx) { ctxPtr in
                AudioConverterFillComplexBuffer(
                    converter,
                    audioConverterInputProc,
                    ctxPtr,
                    &outPackets,
                    &outABL,
                    &packetDesc
                )
            }
        }
    }
}

// MARK: - Micrófono del visor (MIC_AUDIO) → "Micrófono de Atalaya"


/// Toca la voz que manda el visor en el aparato escondido "Atalaya (voz del visor)" del driver Micrófono de Atalaya
/// (`mic-mac/` en este repo, basado en BlackHole). El driver lo repite en su entrada visible, "Micrófono de Atalaya",
/// que es la que eligen Zoom, FaceTime, etc. Arranca con el primer cuadro y se apaga solo a los 2 s sin voz.
final class MicSink {
    /// UID del aparato de salida escondido (kDriver_Name "Atalaya", sin el formato de canales).
    static let deviceUID = "Atalaya_2_UID"

    private let queue = DispatchQueue(label: "atalaya.mic-sink", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var converter: AVAudioConverter?
    private var opusFormat: AVAudioFormat?
    private let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: Double(MicFormat.sampleRate),
                                          channels: AVAudioChannelCount(MicFormat.channels))!
    private var queued = 0
    private var playing = false
    private var lastPacket = Date.distantPast
    private var idleCheck: DispatchSourceTimer?
    private let startFrames = 3     // 60 ms de colchón
    private let maxFrames = 12      // más de 240 ms atrasado: se tiran cuadros

    static func deviceID() -> AudioDeviceID? {
        var uid = deviceUID as CFString
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let status = withUnsafeMutablePointer(to: &uid) { q in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), q, &size, &dev)
        }
        return status == noErr && dev != kAudioObjectUnknown ? dev : nil
    }

    /// El driver está instalado: el host puede ofrecer el micrófono al visor.
    static var available: Bool { deviceID() != nil }

    func enqueue(_ packet: AudioPacket) {
        queue.async { [self] in
            guard !packet.payload.isEmpty else { return }
            lastPacket = Date()
            if engine == nil && !open() { return }
            guard let converter, let opusFormat, let node else { return }
            if queued >= maxFrames { return }
            let compressed = AVAudioCompressedBuffer(format: opusFormat, packetCapacity: 1,
                                                     maximumPacketSize: max(packet.payload.count, 1500))
            packet.payload.withUnsafeBytes { raw in
                compressed.data.copyMemory(from: raw.baseAddress!, byteCount: packet.payload.count)
            }
            compressed.byteLength = UInt32(packet.payload.count)
            compressed.packetCount = 1
            compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
                mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.payload.count))
            guard let pcm = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(MicFormat.frameSamples)) else { return }
            var fed = false
            var err: NSError?
            let status = converter.convert(to: pcm, error: &err) { _, st in
                if fed { st.pointee = .noDataNow; return nil }
                fed = true; st.pointee = .haveData; return compressed
            }
            guard status != .error, pcm.frameLength > 0 else { return }
            queued += 1
            node.scheduleBuffer(pcm) { [weak self] in
                self?.queue.async { if let self, self.queued > 0 { self.queued -= 1 } }
            }
            if !playing, queued >= startFrames { playing = true; node.play() }
        }
    }

    private func open() -> Bool {
        guard let dev = MicSink.deviceID() else {
            hostLog("[Mic] no está instalado el driver Micrófono de Atalaya")
            return false
        }
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(MicFormat.sampleRate), mFormatID: kAudioFormatOpus,
                                               mFormatFlags: 0, mBytesPerPacket: 0,
                                               mFramesPerPacket: UInt32(MicFormat.frameSamples), mBytesPerFrame: 0,
                                               mChannelsPerFrame: UInt32(MicFormat.channels), mBitsPerChannel: 0, mReserved: 0)
        guard let opus = AVAudioFormat(streamDescription: &asbd),
              let conv = AVAudioConverter(from: opus, to: pcmFormat) else {
            hostLog("[Mic] no hay decodificador Opus"); return false
        }
        let e = AVAudioEngine()
        let n = AVAudioPlayerNode()
        do {
            try e.outputNode.auAudioUnit.setDeviceID(dev)
            e.attach(n)
            e.connect(n, to: e.mainMixerNode, format: pcmFormat)
            e.prepare()
            try e.start()
        } catch {
            hostLog("[Mic] no se pudo abrir el micrófono virtual: \(error)")
            return false
        }
        engine = e; node = n; converter = conv; opusFormat = opus
        queued = 0; playing = false
        hostLog("[Mic] el visor está hablando por Micrófono de Atalaya")
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in
            guard let self, Date().timeIntervalSince(self.lastPacket) > 2 else { return }
            self.close()
        }
        t.resume()
        idleCheck = t
        return true
    }

    private func close() {
        idleCheck?.cancel(); idleCheck = nil
        node?.stop(); engine?.stop()
        engine = nil; node = nil; converter = nil; opusFormat = nil
        queued = 0; playing = false
        hostLog("[Mic] micrófono del visor apagado")
    }
}
