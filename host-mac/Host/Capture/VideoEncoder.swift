import Foundation
import VideoToolbox
import CoreMedia
import CoreVideo
import AtalayaKit

enum EncoderError: Error { case createFailed(OSStatus) }

/// Hardware H.264/HEVC encoder tuned for low latency: no B-frames, real-time, low-latency rate control,
/// no long-term references (LTR), Rec.709 colorimetry, and keyframe recovery on drops or format changes.
final class VideoEncoder {
    let codec: VideoCodec
    let width: Int
    let height: Int
    var onPacket: ((VideoPacket) -> Void)?

    private var session: VTCompressionSession?
    private var forceNextKeyframe = true
    private var lastFormatDescription: CMFormatDescription?

    init(width: Int, height: Int, fps: Int, codec: VideoCodec, bitrate: Int) throws {
        self.codec = codec
        self.width = width
        self.height = height

        #if arch(arm64)
        let isArm64 = true
        #else
        let isArm64 = false
        #endif
        let tryLowLatency = (codec == .h264) || isArm64

        var lowLatencyActive = false
        var created: VTCompressionSession?
        var status: OSStatus = -1

        if tryLowLatency {
            (created, status) = Self.createSession(width: width, height: height, codec: codec, lowLatency: true)
            if status == noErr, created != nil {
                lowLatencyActive = true
            }
        }
        if created == nil {
            (created, status) = Self.createSession(width: width, height: height, codec: codec, lowLatency: false)
        }
        guard status == noErr, let s = created else { throw EncoderError.createFailed(status) }
        session = s
        hostLog("[Encoder] \(codec.rawValue) \(width)x\(height) @ \(fps) fps using \(lowLatencyActive ? "low-latency" : "standard") rate control")

        func set(_ key: CFString, _ value: CFTypeRef) {
            let st = VTSessionSetProperty(s, key: key, value: value)
            if st != noErr { hostLog("[Encoder] property \(key) not set: \(st)") }
        }

        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        if codec == .h264 {
            // Avoid long-term reference frames that can stall hardware decoders on mobile/TV viewers.
            set(kVTCompressionPropertyKey_EnableLTR, kCFBooleanFalse)
        }
        set(kVTCompressionPropertyKey_ProfileLevel,
            codec == .hevc ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_High_AutoLevel)
        set(kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: bitrate))
        if !lowLatencyActive {
            // Standard rate control treats AverageBitRate as a long-term average; bound 1-second bursts.
            let bytesPerSecond = max(1, bitrate / 8)
            set(kVTCompressionPropertyKey_DataRateLimits, [NSNumber(value: bytesPerSecond), NSNumber(value: 1)] as CFArray)
        }

        let expectedFPS = Self.expectedFrameRate(codec: codec, width: width, height: height, fps: fps)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: expectedFPS))
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: max(fps, 1) * 60))
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, NSNumber(value: 60))

        // Explicit Rec.709 colorimetry for consistent decoding across iOS / Android TV / macOS.
        set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)

        VTCompressionSessionPrepareToEncodeFrames(s)
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        if let session {
            VTCompressionSessionInvalidate(session)
            self.session = nil
        }
        lastFormatDescription = nil
    }

    func requestKeyframe() { forceNextKeyframe = true }

    func encode(_ pixelBuffer: CVPixelBuffer, pts: CMTime) {
        guard let session else { return }
        let pbWidth = CVPixelBufferGetWidth(pixelBuffer)
        let pbHeight = CVPixelBufferGetHeight(pixelBuffer)
        guard pbWidth == width, pbHeight == height else {
            hostLog("[Encoder] skipping frame \(pbWidth)x\(pbHeight) != \(width)x\(height)")
            return
        }

        var props: CFDictionary?
        if forceNextKeyframe {
            forceNextKeyframe = false
            props = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }
        VTCompressionSessionEncodeFrame(session, imageBuffer: pixelBuffer, presentationTimeStamp: pts,
                                        duration: .invalid, frameProperties: props,
                                        infoFlagsOut: nil) { [weak self] status, infoFlags, sampleBuffer in
            guard let self else { return }
            if status != noErr || infoFlags.contains(.frameDropped) {
                self.forceNextKeyframe = true
                return
            }
            guard let sampleBuffer else {
                self.forceNextKeyframe = true
                return
            }
            self.handle(sampleBuffer)
        }
    }

    private func handle(_ sb: CMSampleBuffer) {
        var isKey = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[CFString: Any]],
           let notSync = attachments.first?[kCMSampleAttachmentKey_NotSync] as? Bool, notSync {
            isKey = false
        }

        let formatDesc = CMSampleBufferGetFormatDescription(sb)
        if !isKey, let formatDesc, let prev = lastFormatDescription, !CFEqual(formatDesc, prev) {
            // Parameter sets only ride on keyframes; force an IDR so the viewer gets the new SPS/PPS.
            forceNextKeyframe = true
        }
        if let formatDesc {
            lastFormatDescription = formatDesc
        }

        var params: [Data] = []
        if isKey, let fd = formatDesc {
            params = Self.parameterSets(fd, codec: codec)
        }
        guard let block = CMSampleBufferGetDataBuffer(sb) else { return }
        let length = CMBlockBufferGetDataLength(block)
        var data = Data(count: length)
        let copied = data.withUnsafeMutableBytes { raw -> OSStatus in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
        }
        guard copied == noErr else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        let micros = pts.isValid ? UInt64(max(0, pts.seconds * 1_000_000)) : 0
        onPacket?(VideoPacket(isKeyframe: isKey, ptsMicros: micros, parameterSets: params, sampleData: data))
    }

    private static func createSession(width: Int, height: Int, codec: VideoCodec, lowLatency: Bool) -> (VTCompressionSession?, OSStatus) {
        var spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true
        ]
        if lowLatency {
            spec[kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = true
        }
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(width),
            height: Int32(height),
            codecType: codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
            encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &created
        )
        return (created, status)
    }

    private static func expectedFrameRate(codec: VideoCodec, width: Int, height: Int, fps: Int) -> Int {
        guard codec == .h264, width > 0, height > 0 else { return fps }
        // H.264 Level 5.2 MaxMBPS (macroblocks per second)
        let maxMacroblocksPerSecond = 2_073_600
        let mbPerFrame = ((width + 15) / 16) * ((height + 15) / 16)
        guard mbPerFrame > 0 else { return fps }
        return min(fps, max(1, maxMacroblocksPerSecond / mbPerFrame))
    }

    static func parameterSets(_ fd: CMFormatDescription, codec: VideoCodec) -> [Data] {
        var count = 0
        if codec == .h264 {
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fd, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                               nalUnitHeaderLengthOut: nil)
        } else {
            CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fd, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                               nalUnitHeaderLengthOut: nil)
        }
        var sets: [Data] = []
        for i in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status: OSStatus
            if codec == .h264 {
                status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    fd, parameterSetIndex: i, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            } else {
                status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    fd, parameterSetIndex: i, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            }
            if status == noErr, let pointer { sets.append(Data(bytes: pointer, count: size)) }
        }
        return sets
    }
}
