import Foundation
import ScreenCaptureKit
import CoreMedia
import AtalayaKit

enum CaptureError: Error { case displayNotFound }

/// Finds the SCDisplay for a CGDirectDisplayID, retrying while a freshly created virtual display shows up.
func shareableDisplay(for displayID: CGDirectDisplayID) async throws -> SCDisplay {
    for _ in 0..<20 {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        if let d = content.displays.first(where: { $0.displayID == displayID }) { return d }
        try await Task.sleep(nanoseconds: 250_000_000)
    }
    throw CaptureError.displayNotFound
}

/// ScreenCaptureKit -> VideoToolbox (H.264/HEVC) + AudioToolbox (Opus 48 kHz stereo) -> packets.
final class ScreenStreamer: NSObject, SCStreamOutput, SCStreamDelegate {
    var onPacket: ((VideoPacket) -> Void)?
    var onAudioPacket: ((AudioPacket) -> Void)?

    private var stream: SCStream?
    private var encoder: VideoEncoder?
    private var audioEncoder: OpusAudioEncoder?
    private let sampleQueue = DispatchQueue(label: "atalaya.capture", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "atalaya.audio", qos: .userInteractive)
    private var lastPixelBuffer: CVPixelBuffer?
    private var lastFrameTime = CMTime.zero
    /// Diagnóstico: primer cuadro de cada stream y cambios de SCFrameStatus distintos de .complete.
    private var loggedFirstSample = false
    private var lastLoggedStatus: Int?

    private var activeDisplayID: CGDirectDisplayID = 0
    private var activeWidth = 0
    private var activeHeight = 0
    private var activeFPS = 60
    private var activeCodec: VideoCodec = .h264
    private var captureAudio = false
    private var audioOutputAdded = false
    private var stopping = false
    private var restartAttempts = 0
    private var streamGeneration: UInt64 = 0

    func start(displayID: CGDirectDisplayID, width: Int, height: Int, fps: Int, codec: VideoCodec,
               captureAudio: Bool = false) async throws {
        await stop()
        stopping = false
        restartAttempts = 0
        try await startInternal(displayID: displayID, width: width, height: height, fps: fps, codec: codec,
                                captureAudio: captureAudio)
    }

    private func startInternal(displayID: CGDirectDisplayID, width: Int, height: Int, fps: Int, codec: VideoCodec,
                               captureAudio: Bool) async throws {
        activeDisplayID = displayID
        activeWidth = width
        activeHeight = height
        activeFPS = fps
        activeCodec = codec
        self.captureAudio = captureAudio
        streamGeneration &+= 1

        let display = try await shareableDisplay(for: displayID)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = buildConfiguration(width: width, height: height, fps: fps, captureAudio: captureAudio)

        let bitrate = min(60_000_000, max(8_000_000, Int(Double(width * height * fps) * 0.07)))
        let enc = try VideoEncoder(width: width, height: height, fps: fps, codec: codec, bitrate: bitrate)
        enc.onPacket = { [weak self] packet in self?.onPacket?(packet) }
        sampleQueue.sync {
            encoder?.invalidate()
            encoder = enc
            lastPixelBuffer = nil
            lastFrameTime = .zero
        }

        if captureAudio {
            let aEnc = OpusAudioEncoder()
            aEnc.onPacket = { [weak self] packet in self?.onAudioPacket?(packet) }
            audioQueue.sync {
                audioEncoder?.invalidate()
                audioEncoder = aEnc
            }
        } else {
            audioQueue.sync {
                audioEncoder?.invalidate()
                audioEncoder = nil
            }
        }

        sampleQueue.sync { loggedFirstSample = false; lastLoggedStatus = nil }
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        if captureAudio {
            try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
            audioOutputAdded = true
        } else {
            audioOutputAdded = false
        }
        try await s.startCapture()
        stream = s
        hostLog("[Capture] streaming display \(displayID) at \(width)x\(height) \(fps) fps, \(codec.rawValue), \(bitrate / 1_000_000) Mbps, audio=\(captureAudio ? "opus" : "off")")
    }

    func setAudioEnabled(_ enabled: Bool) async {
        guard captureAudio != enabled else { return }
        captureAudio = enabled
        guard let stream else { return }

        let config = buildConfiguration(width: activeWidth, height: activeHeight, fps: activeFPS, captureAudio: enabled)
        if enabled {
            let aEnc = OpusAudioEncoder()
            aEnc.onPacket = { [weak self] packet in self?.onAudioPacket?(packet) }
            audioQueue.sync {
                audioEncoder?.invalidate()
                audioEncoder = aEnc
            }
            do {
                if !audioOutputAdded {
                    try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
                    audioOutputAdded = true
                }
                try await stream.updateConfiguration(config)
                hostLog("[Capture] audio capture enabled")
            } catch {
                hostLog("[Capture] updateConfiguration(audio=true) failed (\(error)); restarting stream")
                try? await restartStream()
            }
        } else {
            if audioOutputAdded {
                try? stream.removeStreamOutput(self, type: .audio)
                audioOutputAdded = false
            }
            try? await stream.updateConfiguration(config)
            audioQueue.sync {
                audioEncoder?.invalidate()
                audioEncoder = nil
            }
            hostLog("[Capture] audio capture disabled")
        }
    }

    func refreshAfterDisplayModeChange() async {
        guard let stream else { return }
        let config = buildConfiguration(width: activeWidth, height: activeHeight, fps: activeFPS, captureAudio: captureAudio)
        try? await stream.updateConfiguration(config)
        requestKeyframe()
    }

    func stop() async {
        stopping = true
        streamGeneration &+= 1
        if let stream {
            if audioOutputAdded {
                try? stream.removeStreamOutput(self, type: .audio)
                audioOutputAdded = false
            }
            try? await stream.stopCapture()
        }
        stream = nil
        sampleQueue.sync {
            encoder?.invalidate()
            encoder = nil
            lastPixelBuffer = nil
        }
        audioQueue.sync {
            audioEncoder?.invalidate()
            audioEncoder = nil
        }
    }

    /// A still screen produces no new frames, so a keyframe request re-encodes the last frame.
    func requestKeyframe() {
        sampleQueue.async {
            guard let encoder = self.encoder else { return }
            encoder.requestKeyframe()
            if let pb = self.lastPixelBuffer {
                var now = CMClockGetTime(CMClockGetHostTimeClock())
                if now <= self.lastFrameTime { now = self.lastFrameTime + CMTime(value: 1, timescale: 1000) }
                self.lastFrameTime = now
                encoder.encode(pb, pts: now)
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        if type == .audio {
            audioEncoder?.process(sampleBuffer)
            return
        }
        guard type == .screen else { return }
        let statusRaw = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]])?.first?[.status] as? Int
        if !loggedFirstSample {
            loggedFirstSample = true
            hostLog("[Capture] first screen sample (status \(statusRaw.map(String.init) ?? "nil"), image \(CMSampleBufferGetImageBuffer(sampleBuffer) != nil))")
        }
        if statusRaw != lastLoggedStatus {
            if let raw = statusRaw, raw != SCFrameStatus.complete.rawValue {
                // 1 idle, 2 blank, 3 suspended, 4 started, 5 stopped
                hostLog("[Capture] frame status \(raw)")
            } else if lastLoggedStatus != nil {
                hostLog("[Capture] frame status back to complete")
            }
            lastLoggedStatus = statusRaw
        }
        if let statusRaw, let status = SCFrameStatus(rawValue: statusRaw), status == .suspended {
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if !pts.isValid { pts = CMClockGetTime(CMClockGetHostTimeClock()) }
        if pts <= lastFrameTime { pts = lastFrameTime + CMTime(value: 1, timescale: 1000) }
        lastFrameTime = pts
        lastPixelBuffer = pixelBuffer
        encoder?.encode(pixelBuffer, pts: pts)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        hostLog("[Capture] stream stopped: \(error.localizedDescription)")
        guard !stopping, activeDisplayID != 0, restartAttempts < 5 else { return }
        restartAttempts += 1
        let attempt = restartAttempts
        let gen = streamGeneration
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, !self.stopping, self.streamGeneration == gen else { return }
            hostLog("[Capture] restarting stream (attempt \(attempt))")
            try? await self.restartStream()
        }
    }

    private func restartStream() async throws {
        if let old = stream {
            try? await old.stopCapture()
            stream = nil
        }
        try await startInternal(displayID: activeDisplayID, width: activeWidth, height: activeHeight,
                                fps: activeFPS, codec: activeCodec, captureAudio: captureAudio)
    }

    private func buildConfiguration(width: Int, height: Int, fps: Int, captureAudio: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        // Slightly below 1/fps (Sunshine sc_capture.mm): avoids beating against WindowServer's refresh clock.
        config.minimumFrameInterval = CMTime(value: 9, timescale: CMTimeScale(max(fps, 1) * 10))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.queueDepth = 8
        config.captureResolution = .best
        config.preservesAspectRatio = true
        config.showsCursor = true
        config.colorSpaceName = CGColorSpace.sRGB
        config.capturesAudio = captureAudio
        if captureAudio {
            config.excludesCurrentProcessAudio = true
            config.sampleRate = AudioFormat.sampleRate
            config.channelCount = AudioFormat.channels
        }
        return config
    }
}
