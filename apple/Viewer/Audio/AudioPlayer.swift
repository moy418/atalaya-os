import Foundation
import AVFoundation
import AtalayaKit

#if os(tvOS)
/// The TV has no microphone to send: the player only needs to know it is never active.
enum MicStreamer { static let active = false }
#endif

// MARK: - Audio (Opus 48 kHz estéreo, cuadros de 20 ms)

/// Decodifica Opus con AVAudioConverter y lo toca con AVAudioEngine. Arranca con ~60 ms en cola;
/// si la cola pasa de ~200 ms (red con ráfagas) tira cuadros para no ir atrasado.
final class AudioPlayer {
    private let queue = DispatchQueue(label: "atalaya.audio", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private let outputFormat = AVAudioFormat(standardFormatWithSampleRate: Double(AudioFormat.sampleRate),
                                             channels: AVAudioChannelCount(AudioFormat.channels))!
    private var queued = 0          // cuadros agendados que no han sonado (solo en `queue`)
    private var started = false
    private var running = false
    private let startFrames = 3     // 60 ms
    private let maxFrames = 10      // 200 ms

    func start() {
        queue.async { [self] in
            guard !running else { return }
            var asbd = AudioStreamBasicDescription(mSampleRate: Double(AudioFormat.sampleRate), mFormatID: kAudioFormatOpus,
                                                   mFormatFlags: 0, mBytesPerPacket: 0,
                                                   mFramesPerPacket: UInt32(AudioFormat.frameSamples), mBytesPerFrame: 0,
                                                   mChannelsPerFrame: UInt32(AudioFormat.channels), mBitsPerChannel: 0, mReserved: 0)
            guard let inFmt = AVAudioFormat(streamDescription: &asbd),
                  let conv = AVAudioConverter(from: inFmt, to: outputFormat) else {
                NSLog("[Audio] no hay decodificador Opus"); return
            }
            inputFormat = inFmt; converter = conv
            let session = AVAudioSession.sharedInstance()
            // .playback: suena con el interruptor de silencio; mixWithOthers: no corta la música de otras apps.
            if !MicStreamer.active { try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers]) }
            try? session.setActive(true)
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: outputFormat)
            do { try engine.start() } catch { NSLog("[Audio] engine: \(error)"); return }
            queued = 0; started = false; running = true
        }
    }

    func stop() {
        queue.async { [self] in
            guard running else { return }
            running = false
            node.stop(); engine.stop()
            engine.detach(node)
            converter = nil
            if !MicStreamer.active { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }

    func enqueue(_ packet: AudioPacket) {
        queue.async { [self] in
            guard running, let converter, let inputFormat, !packet.payload.isEmpty else { return }
            if queued >= maxFrames { return }   // atrasado: este cuadro se tira
            let compressed = AVAudioCompressedBuffer(format: inputFormat, packetCapacity: 1,
                                                     maximumPacketSize: max(packet.payload.count, 1500))
            packet.payload.withUnsafeBytes { raw in
                compressed.data.copyMemory(from: raw.baseAddress!, byteCount: packet.payload.count)
            }
            compressed.byteLength = UInt32(packet.payload.count)
            compressed.packetCount = 1
            compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
                mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.payload.count))
            guard let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat,
                                             frameCapacity: AVAudioFrameCount(AudioFormat.frameSamples)) else { return }
            var fed = false
            var err: NSError?
            let status = converter.convert(to: pcm, error: &err) { _, outStatus in
                if fed { outStatus.pointee = .noDataNow; return nil }
                fed = true
                outStatus.pointee = .haveData
                return compressed
            }
            guard status != .error, pcm.frameLength > 0 else { return }
            queued += 1
            node.scheduleBuffer(pcm) { [weak self] in
                self?.queue.async { if let self, self.queued > 0 { self.queued -= 1 } }
            }
            if !started, queued >= startFrames { started = true; node.play() }
        }
    }
}

#if !os(tvOS)
// MARK: - Micrófono del visor → computadora (MIC_AUDIO)

/// Graba el micrófono del iPad/iPhone, lo pasa a Opus 48 kHz mono en cuadros de 20 ms y entrega cada cuadro en
/// `onPacket`. En la computadora sale como "Micrófono de Atalaya". Usa el modo de voz del sistema (cancela eco y ruido).
final class MicStreamer {
    /// Mientras graba, el reproductor no cambia la sesión de audio a solo reproducción.
    static private(set) var active = false

    var onPacket: ((AudioPacket) -> Void)?
    private let queue = DispatchQueue(label: "atalaya.mic", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(MicFormat.sampleRate),
                                          channels: AVAudioChannelCount(MicFormat.channels), interleaved: false)!
    private var resampler: AVAudioConverter?
    private var encoder: MicOpusEncoder?
    private var fifo: [Float] = []
    private var seq: UInt32 = 0
    private var monoFormat: AVAudioFormat?
    /// Paquetes mandados desde que se prendió (para avisar si no sale nada).
    private(set) var sent = 0
    /// Nivel de 0 a 1 (unas 10 veces por segundo) para el indicador.
    var onLevel: ((Float) -> Void)?
    private var levelPeak: Float = 0
    private var levelFrames = 0

    var running: Bool { MicStreamer.active }

    func start() throws {
        guard !MicStreamer.active else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .mixWithOthers])
        try session.setActive(true)
        let input = engine.inputNode
        try? input.setVoiceProcessingEnabled(true)
        let inFormat = input.outputFormat(forBus: 0)
        // Con procesamiento de voz la entrada puede traer varios canales: se toma el primero y luego se pasa a 48 kHz.
        guard inFormat.sampleRate > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFormat.sampleRate, channels: 1, interleaved: false),
              let rs = AVAudioConverter(from: mono, to: pcmFormat),
              let enc = MicOpusEncoder(pcmFormat: pcmFormat) else {
            throw NSError(domain: "Atalaya", code: 1, userInfo: [NSLocalizedDescriptionKey: "No se pudo abrir el micrófono."])
        }
        monoFormat = mono
        resampler = rs; encoder = enc; fifo = []; seq = 0; sent = 0
        input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, _ in
            self?.queue.async { self?.take(buffer) }
        }
        engine.prepare()
        try engine.start()
        MicStreamer.active = true
    }

    func stop() {
        guard MicStreamer.active else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        MicStreamer.active = false
        queue.async { [self] in resampler = nil; encoder = nil; fifo = [] }
        // Vuelve a "solo reproducir" para que el sonido de la computadora siga con el interruptor de silencio.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        guard let resampler, let encoder, let monoFormat, buffer.frameLength > 0,
              let src = buffer.floatChannelData?[0],
              let monoBuf = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength) else { return }
        monoBuf.frameLength = buffer.frameLength
        monoBuf.floatChannelData![0].update(from: src, count: Int(buffer.frameLength))
        var peak: Float = 0
        for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(src[i])) }
        levelPeak = max(levelPeak, peak); levelFrames += Int(buffer.frameLength)
        if levelFrames >= Int(monoFormat.sampleRate / 10) {
            onLevel?(min(1, levelPeak)); levelPeak = 0; levelFrames = 0
        }
        let ratio = pcmFormat.sampleRate / monoFormat.sampleRate
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        resampler.convert(to: out, error: &err) { _, st in
            if fed { st.pointee = .noDataNow; return nil }
            fed = true; st.pointee = .haveData; return monoBuf
        }
        guard out.frameLength > 0, let ch = out.floatChannelData?[0] else { return }
        fifo.append(contentsOf: UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        let n = MicFormat.frameSamples
        while fifo.count >= n {
            let frame = Array(fifo[0..<n]); fifo.removeFirst(n)
            guard let opus = encoder.encode(frame) else { continue }
            let pts = UInt64(CACurrentMediaTime() * 1_000_000)
            onPacket?(AudioPacket(seq: seq, ptsMicros: pts, payload: opus))
            seq &+= 1
            sent += 1
        }
        if fifo.count > n * 10 { fifo.removeAll(keepingCapacity: true) }   // atrasado: mejor tirar que acumular
    }
}

/// Opus con AVAudioConverter (sin bibliotecas de fuera): 960 muestras mono Float32 → un cuadro Opus.
final class MicOpusEncoder {
    private let pcmFormat: AVAudioFormat
    private let opusFormat: AVAudioFormat
    private let converter: AVAudioConverter

    init?(pcmFormat: AVAudioFormat) {
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(MicFormat.sampleRate), mFormatID: kAudioFormatOpus,
                                               mFormatFlags: 0, mBytesPerPacket: 0,
                                               mFramesPerPacket: UInt32(MicFormat.frameSamples), mBytesPerFrame: 0,
                                               mChannelsPerFrame: UInt32(MicFormat.channels), mBitsPerChannel: 0, mReserved: 0)
        guard let opus = AVAudioFormat(streamDescription: &asbd),
              let conv = AVAudioConverter(from: pcmFormat, to: opus) else { return nil }
        conv.bitRate = MicFormat.bitrate
        self.pcmFormat = pcmFormat; opusFormat = opus; converter = conv
    }

    func encode(_ samples: [Float]) -> Data? {
        guard let pcm = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        pcm.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in pcm.floatChannelData![0].update(from: src.baseAddress!, count: samples.count) }
        let out = AVAudioCompressedBuffer(format: opusFormat, packetCapacity: 1,
                                          maximumPacketSize: max(converter.maximumOutputPacketSize, 1500))
        var fed = false
        var err: NSError?
        let status = converter.convert(to: out, error: &err) { _, st in
            if fed { st.pointee = .noDataNow; return nil }
            fed = true; st.pointee = .haveData; return pcm
        }
        guard status != .error, out.byteLength > 0 else { return nil }
        return Data(bytes: out.data, count: Int(out.byteLength))
    }
}
#endif
