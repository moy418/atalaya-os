import UIKit
import AVFoundation
import CoreMedia
import GameController
import AtalayaKit

/// Shows the Mac's video and turns touches, pointer and keyboard into InputEvents.
///
/// Touch model ("direct"):
///   tap = click (taps in quick succession = double/triple click), two-finger tap = right click,
///   one/two-finger pan = scroll with momentum, press-and-hold then move = drag,
///   pointer hover (iPad trackpad/mouse) = move, secondary click = right click.
final class RemoteScreenView: UIView, UIKeyInput {
    var onInput: ((InputEvent) -> Void)?
    /// Called (debounced) with the view's size in pixels when it changes, e.g. on rotation.
    var onPixelSizeChange: ((Int, Int) -> Void)?
    private(set) var lastReportedSize = CGSize.zero
    /// Swipe up from the bottom edge, like going home on iPhone.
    var onHomeGesture: (() -> Void)?
    private var sizeReportWork: DispatchWorkItem?
    var onNeedKeyframe: (() -> Void)?

    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    /// Captured once on the main thread; the video queue must not touch UIView.layer.
    private var displayLayer: AVSampleBufferDisplayLayer!

    private let videoQueue = DispatchQueue(label: "atalaya.video", qos: .userInteractive)
    private var formatDescription: CMVideoFormatDescription?
    private var codec: VideoCodec = .h264
    private var waitingForKeyframe = true
    private(set) var videoSize = CGSize(width: 16, height: 10)

    // Gesture state
    private var lastTapTime: CFTimeInterval = 0
    private var lastTapPoint = CGPoint(x: -1, y: -1)
    private var clickCount = 1
    private var momentum: CADisplayLink?
    private var momentumVelocity = CGPoint.zero
    private var momentumPoint = CGPoint.zero

    /// Sticky modifiers from the on-screen key bar, applied to the next typed key.
    var stickyModifiers: KeyModifiers = []
    var onStickyModifiersChange: ((KeyModifiers) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        displayLayer = (layer as! AVSampleBufferDisplayLayer)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
        isMultipleTouchEnabled = true
        setUpGestures()
        observeKeyboard()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Video

    func configure(_ config: SessionConfig) {
        videoQueue.async {
            self.codec = config.codec
            self.formatDescription = nil
            self.waitingForKeyframe = true
            self.displayLayer.flush()
        }
        videoSize = CGSize(width: config.pixelWidth, height: config.pixelHeight)
    }

    func enqueue(_ packet: VideoPacket) {
        videoQueue.async { self.decode(packet) }
    }

    private func decode(_ packet: VideoPacket) {
        if packet.isKeyframe, !packet.parameterSets.isEmpty {
            formatDescription = makeFormat(packet.parameterSets)
            waitingForKeyframe = false
        }
        guard !waitingForKeyframe, let format = formatDescription else {
            DispatchQueue.main.async { self.onNeedKeyframe?() }
            return
        }
        if displayLayer.status == .failed {
            displayLayer.flush()
            waitingForKeyframe = true
            DispatchQueue.main.async { self.onNeedKeyframe?() }
            return
        }
        guard let sample = makeSampleBuffer(packet, format: format) else { return }
        displayLayer.enqueue(sample)
    }

    private func makeFormat(_ sets: [Data]) -> CMVideoFormatDescription? {
        let datas = sets.map { $0 as NSData }
        let pointers = datas.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
        let sizes = datas.map { $0.length }
        var format: CMVideoFormatDescription?
        let status: OSStatus = withExtendedLifetime(datas) {
            if codec == .hevc {
                return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: pointers.count,
                    parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4,
                    extensions: nil, formatDescriptionOut: &format)
            } else {
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: pointers.count,
                    parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4,
                    formatDescriptionOut: &format)
            }
        }
        if status != noErr { NSLog("[Video] format description failed: \(status)") }
        return format
    }

    private func makeSampleBuffer(_ packet: VideoPacket, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        let length = packet.sampleData.count
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: length, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = packet.sampleData.withUnsafeBytes { raw -> OSStatus in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                                          dataLength: length)
        }
        guard copied == noErr else { return nil }

        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(value: CMTimeValue(packet.ptsMicros), timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var sizes = [length]
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &sizes,
                                        sampleBufferOut: &sample) == noErr, let sample else { return nil }

        // Show each frame as soon as it is decoded; there is no playback clock.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let px = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard px.width > 0, px.height > 0, px != lastReportedSize else { return }
        lastReportedSize = px
        sizeReportWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onPixelSizeChange?(Int(px.width), Int(px.height)) }
        sizeReportWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: Geometry

    private var videoRect: CGRect { AVMakeRect(aspectRatio: videoSize, insideRect: bounds) }

    private func normalized(_ p: CGPoint) -> CGPoint {
        let r = videoRect
        guard r.width > 0, r.height > 0 else { return .zero }
        return CGPoint(x: min(max((p.x - r.minX) / r.width, 0), 1), y: min(max((p.y - r.minY) / r.height, 0), 1))
    }

    // MARK: Gestures

    /// Whole screen works like a Mac trackpad: a finger moves the pointer, a tap clicks where it is.
    var trackpadMode = false
    /// Four-finger tap.
    var onToggleControls: (() -> Void)?
    /// Gestos de 3 dedos: (acción SYSTEM_ACTION o "apps", texto del aviso).
    var onSystemGesture: ((String, String) -> Void)?
    /// Mientras se reconoce un gesto de 3 dedos no se mandan clics, scroll ni arrastres.
    private var threeFingerActive = false
    private var threeStartSpread: CGFloat = 0
    private var threeFired = false
    private weak var scrollPan: UIPanGestureRecognizer?
    private weak var holdGesture: UILongPressGestureRecognizer?
    // Zoom local con 2 dedos (no se manda a la computadora).
    private var zoomScale: CGFloat = 1
    private var zoomOffset = CGPoint.zero
    private var zoomAnchor = CGPoint.zero      // punto del video bajo los dedos, en coordenadas de la vista
    private var slideShift: CGFloat = 0
    /// Pointer position in trackpad mode, normalized.
    private var cursor = CGPoint(x: 0.5, y: 0.5)
    private var holdLast = CGPoint.zero
    private var pinchAnchor: CGFloat = 1

    private func setUpGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        addGestureRecognizer(tap)

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(secondaryTapped(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        addGestureRecognizer(twoFingerTap)

        let threeFingerTap = UITapGestureRecognizer(target: self, action: #selector(middleTapped(_:)))
        threeFingerTap.numberOfTouchesRequired = 3
        addGestureRecognizer(threeFingerTap)

        let fourFingerTap = UITapGestureRecognizer(target: self, action: #selector(controlsTapped(_:)))
        fourFingerTap.numberOfTouchesRequired = 4
        addGestureRecognizer(fourFingerTap)

        tap.require(toFail: twoFingerTap)
        twoFingerTap.require(toFail: threeFingerTap)
        threeFingerTap.require(toFail: fourFingerTap)

        let secondaryClick = UITapGestureRecognizer(target: self, action: #selector(secondaryTapped(_:)))
        secondaryClick.buttonMaskRequired = .secondary
        // Only a real mouse/trackpad: on a touch screen the button mask is ignored and every tap would match.
        secondaryClick.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        addGestureRecognizer(secondaryClick)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 2
        pan.allowedScrollTypesMask = .all   // trackpad two-finger scroll on iPad
        addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        addGestureRecognizer(pinch)

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.3
        addGestureRecognizer(hold)
        scrollPan = pan
        holdGesture = hold

        // 3 dedos: pellizcar = cerrar, abrir = pantalla completa, deslizar = escritorios / apps / minimizar.
        let three = UIPanGestureRecognizer(target: self, action: #selector(threeFinger(_:)))
        three.minimumNumberOfTouches = 3
        three.maximumNumberOfTouches = 3
        addGestureRecognizer(three)
        threeFingerTap.require(toFail: three)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        addGestureRecognizer(hover)

        let home = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(homeSwipe(_:)))
        home.edges = .bottom
        addGestureRecognizer(home)
        pan.require(toFail: home)
    }

    /// Where a touch acts: under the finger, or at the pointer in trackpad mode.
    private func target(_ g: UIGestureRecognizer) -> CGPoint {
        trackpadMode ? cursor : normalized(g.location(in: self))
    }

    private func moveCursor(by t: CGPoint) {
        let r = videoRect
        guard r.width > 0, r.height > 0 else { return }
        // A little acceleration: slow moves are precise, fast ones cross the screen.
        let speed = 1.0 + min(hypot(t.x, t.y) / 12, 1.5)
        cursor.x = min(max(cursor.x + t.x * speed / r.width, 0), 1)
        cursor.y = min(max(cursor.y + t.y * speed / r.height, 0), 1)
        onInput?(.pointerMove(x: cursor.x, y: cursor.y))
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        stopMomentum()
        let n = target(g)
        let now = CACurrentMediaTime()
        if now - lastTapTime < 0.35, hypot(n.x - lastTapPoint.x, n.y - lastTapPoint.y) < 0.03 {
            clickCount = min(clickCount + 1, 3)
        } else {
            clickCount = 1
        }
        lastTapTime = now
        lastTapPoint = n
        click(at: n, button: .left, count: clickCount)
    }

    @objc private func secondaryTapped(_ g: UITapGestureRecognizer) {
        click(at: target(g), button: .right, count: 1)
    }

    @objc private func middleTapped(_ g: UITapGestureRecognizer) {
        click(at: target(g), button: .middle, count: 1)
    }

    @objc private func controlsTapped(_ g: UITapGestureRecognizer) {
        onToggleControls?()
    }

    private func click(at n: CGPoint, button: MouseButton, count: Int) {
        cursor = n   // el trackpad sigue desde donde tocaste
        // The Mac snaps taps that land just beside a control onto it.
        onInput?(.tap(x: n.x, y: n.y, button: button, clickCount: count))
    }

    // MARK: Trackpad aparte (panel de vidrio): mismo cursor y mismos eventos, en relativo con aceleración.

    /// Mueve el puntero lo que se movió el dedo en el panel (puntos), con aceleración.
    func padMove(dx: CGFloat, dy: CGFloat) {
        stopMomentum()
        moveCursor(by: CGPoint(x: dx * 1.3, y: dy * 1.3))
    }

    /// Clic donde está el puntero (count 2 = doble clic).
    func padClick(_ button: MouseButton, count: Int = 1) {
        stopMomentum()
        onInput?(.tap(x: cursor.x, y: cursor.y, button: button, clickCount: count))
    }

    /// Botón apretado o soltado donde está el puntero (arrastrar, clic sostenido).
    func padButton(_ button: MouseButton, down: Bool) {
        stopMomentum()
        onInput?(.pointerButton(x: cursor.x, y: cursor.y, button: button, down: down, clickCount: 1))
    }

    /// Scroll con dos dedos en el panel (puntos; positivo = contenido hacia abajo, como en la pantalla).
    func padScroll(dx: CGFloat, dy: CGFloat) {
        let r = videoRect
        guard r.width > 0, r.height > 0 else { return }
        onInput?(.scroll(x: cursor.x, y: cursor.y, dx: -dx / r.width, dy: -dy / r.height))
    }

    /// Pellizco con 2 dedos: zoom local de la imagen (1×–4×), anclado bajo los dedos. No se manda a la computadora.
    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if threeFingerActive || g.numberOfTouches > 2 { return }
        guard let superview else { return }
        switch g.state {
        case .began:
            stopMomentum()
            pinchAnchor = zoomScale
            zoomAnchor = g.location(in: self)
        case .changed:
            let s = min(max(pinchAnchor * g.scale, 1), 4)
            let finger = g.location(in: superview)
            let c = center
            // Pantalla = centro + offset + s·(p − centro de bounds): el punto que tocaste se queda bajo los dedos.
            let p = CGPoint(x: zoomAnchor.x - bounds.midX, y: zoomAnchor.y - bounds.midY)
            zoomScale = s
            zoomOffset = CGPoint(x: finger.x - c.x - s * p.x, y: finger.y - c.y + slideShift - s * p.y)
            clampZoom()
            applyTransform()
        case .ended, .cancelled, .failed:
            if zoomScale < 1.08 {
                zoomScale = 1; zoomOffset = .zero
                UIView.animate(withDuration: 0.2) { self.applyTransform() }
            }
        default:
            break
        }
    }

    private func clampZoom() {
        let mx = (zoomScale - 1) * bounds.width / 2, my = (zoomScale - 1) * bounds.height / 2
        zoomOffset.x = min(max(zoomOffset.x, -mx), mx)
        zoomOffset.y = min(max(zoomOffset.y, -my), my)
    }

    private func applyTransform() {
        transform = CGAffineTransform(translationX: zoomOffset.x, y: zoomOffset.y - slideShift)
            .scaledBy(x: zoomScale, y: zoomScale)
    }

    /// Vuelve al tamaño normal (p. ej. desde la hoja de gestos o al reconectar).
    func resetZoom() {
        zoomScale = 1; zoomOffset = .zero
        UIView.animate(withDuration: 0.2) { self.applyTransform() }
    }

    // MARK: Gestos de 3 dedos

    private func spread(_ g: UIGestureRecognizer) -> CGFloat {
        let n = g.numberOfTouches
        guard n >= 3 else { return 0 }
        let pts = (0..<n).map { g.location(ofTouch: $0, in: superview ?? self) }
        let cx = pts.map(\.x).reduce(0, +) / CGFloat(n), cy = pts.map(\.y).reduce(0, +) / CGFloat(n)
        return pts.map { hypot($0.x - cx, $0.y - cy) }.reduce(0, +) / CGFloat(n)
    }

    @objc private func threeFinger(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            threeFingerActive = true
            threeFired = false
            threeStartSpread = spread(g)
            stopMomentum()
            // Que el scroll de 2 dedos y el arrastre no sigan con el tercer dedo puesto.
            for r in [scrollPan, holdGesture].compactMap({ $0 }) { r.isEnabled = false; r.isEnabled = true }
        case .changed:
            guard !threeFired, g.numberOfTouches >= 3, threeStartSpread > 0 else { return }
            let ratio = spread(g) / threeStartSpread
            let t = g.translation(in: superview ?? self)
            if ratio < 0.6 {
                fire("closeWindow", "Cerrar ventana")
            } else if ratio > 1.6 {
                fire("fullscreen", "Pantalla completa")
            } else if ratio > 0.8, ratio < 1.25, max(abs(t.x), abs(t.y)) > 120 {
                if abs(t.x) > abs(t.y) {
                    // Como en la Mac: deslizar a la izquierda trae el escritorio de la derecha.
                    if t.x < 0 { fire("nextWorkspace", "Escritorio →") } else { fire("prevWorkspace", "← Escritorio") }
                } else if t.y < 0 {
                    fire("apps", "Apps")
                } else {
                    fire("minimize", "Minimizar")
                }
            }
        default:
            threeFingerActive = false
        }
    }

    private func fire(_ action: String, _ label: String) {
        threeFired = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onSystemGesture?(action, label)
    }

    /// Los gestos de edición de iPadOS (3 dedos = copiar/pegar/deshacer) chocarían con los nuestros.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        if threeFingerActive { return }
        let r = videoRect
        guard r.width > 0 else { return }
        let oneFingerPointer = trackpadMode && g.numberOfTouches < 2 && g.state != .ended
        switch g.state {
        case .began:
            stopMomentum()
        case .changed:
            let t = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            if oneFingerPointer {
                moveCursor(by: t)
                movedPointer = true
            } else {
                let n = target(g)
                movedPointer = false
                onInput?(.scroll(x: n.x, y: n.y, dx: -t.x / r.width, dy: -t.y / r.height))
            }
        case .ended:
            if trackpadMode && movedPointer { movedPointer = false; return }
            momentumVelocity = g.velocity(in: self)
            momentumPoint = target(g)
            startMomentum()
        default:
            break
        }
    }
    private var movedPointer = false

    private func startMomentum() {
        guard hypot(momentumVelocity.x, momentumVelocity.y) > 200 else { return }
        let link = CADisplayLink(target: self, selector: #selector(momentumStep(_:)))
        link.add(to: .main, forMode: .common)
        momentum = link
    }

    @objc private func momentumStep(_ link: CADisplayLink) {
        let r = videoRect
        let dt = link.targetTimestamp - link.timestamp
        let dx = momentumVelocity.x * dt, dy = momentumVelocity.y * dt
        onInput?(.scroll(x: momentumPoint.x, y: momentumPoint.y, dx: -dx / r.width, dy: -dy / r.height))
        let decay = pow(0.95, dt * 60)
        momentumVelocity = CGPoint(x: momentumVelocity.x * decay, y: momentumVelocity.y * decay)
        if hypot(momentumVelocity.x, momentumVelocity.y) < 30 { stopMomentum() }
    }

    private func stopMomentum() {
        momentum?.invalidate()
        momentum = nil
    }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        let location = g.location(in: self)
        if trackpadMode {
            // Hold, then move: drags from where the pointer is.
            switch g.state {
            case .began:
                stopMomentum()
                holdLast = location
                onInput?(.pointerButton(x: cursor.x, y: cursor.y, button: .left, down: true, clickCount: 1))
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .changed:
                moveCursor(by: CGPoint(x: location.x - holdLast.x, y: location.y - holdLast.y))
                holdLast = location
            case .ended, .cancelled, .failed:
                onInput?(.pointerButton(x: cursor.x, y: cursor.y, button: .left, down: false, clickCount: 1))
            default:
                break
            }
            return
        }
        let n = normalized(location)
        switch g.state {
        case .began:
            stopMomentum()
            onInput?(.pointerMove(x: n.x, y: n.y))
            onInput?(.pointerButton(x: n.x, y: n.y, button: .left, down: true, clickCount: 1))
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .changed:
            onInput?(.pointerMove(x: n.x, y: n.y))
        case .ended, .cancelled, .failed:
            onInput?(.pointerButton(x: n.x, y: n.y, button: .left, down: false, clickCount: 1))
        default:
            break
        }
    }

    // MARK: Keeping the typing spot above the keyboard

    private var keyboardTop: CGFloat?      // in window coordinates
    private var focusY: Double?            // normalized height to keep visible
    /// Height of the bars SwiftUI draws above the keyboard (key bar, app keys).
    var barsHeight: CGFloat = 60 { didSet { updateSlide() } }

    private func observeKeyboard() {
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(suspendKeyboard(_:)),
                                               name: Notification.Name("AtalayaKeyboardSuspend"), object: nil)
    }

    @objc private func keyboardChanged(_ note: Notification) {
        guard let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let screenHeight = window?.screen.bounds.height ?? UIScreen.main.bounds.height
        keyboardTop = frame.minY >= screenHeight - 1 ? nil : frame.minY
        updateSlide()
    }

    /// Called when the Mac reports a tap in a text field (or out of one).
    func keepVisible(_ y: Double?) {
        focusY = y
        updateSlide()
    }

    private func updateSlide() {
        var shift: CGFloat = 0
        if let keyboardTop, let focusY, let superview {
            // Position without the current transform: center and bounds stay valid under a translation.
            let originY = superview.convert(CGPoint(x: 0, y: center.y - bounds.height / 2), to: nil).y
            let r = videoRect
            // Con zoom, el punto se mueve por la escala y el offset del zoom.
            let localY = r.minY + CGFloat(focusY) * r.height
            let pointY = originY + bounds.height / 2 + zoomOffset.y + zoomScale * (localY - bounds.height / 2)
            shift = max(0, pointY + 16 - (keyboardTop - barsHeight))
        }
        guard abs(slideShift - shift) > 0.5 else { return }
        slideShift = shift
        UIView.animate(withDuration: 0.25) { self.applyTransform() }
    }

    @objc private func homeSwipe(_ g: UIScreenEdgePanGestureRecognizer) {
        if g.state == .ended, g.translation(in: self).y < -60 {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onHomeGesture?()
        }
    }

    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let n = normalized(g.location(in: self))
        cursor = n
        onInput?(.pointerMove(x: n.x, y: n.y))
    }

    // MARK: Keyboard

    override var canBecomeFirstResponder: Bool { !keyboardSuspended }

    /// La app que contiene el visor manda "AtalayaKeyboardSuspend" (object: true/false) mientras muestra el Deck encima: sin esto el
    /// teclado de iOS de Atalaya se queda arriba y tapa el Deck.
    private var keyboardSuspended = false
    @objc private func suspendKeyboard(_ note: Notification) {
        keyboardSuspended = (note.object as? Bool) ?? false
        if keyboardSuspended {
            if isFirstResponder { resignFirstResponder() }
        } else if window != nil {
            becomeFirstResponder()
        }
    }

    /// Always first responder so hardware keys arrive; the on-screen keyboard only shows when asked.
    private let noKeyboard = UIView(frame: .zero)
    private var softwareKeyboard = false
    override var inputView: UIView? { softwareKeyboard ? nil : noKeyboard }

    func setSoftwareKeyboard(_ on: Bool) {
        softwareKeyboard = on
        if keyboardSuspended { return }
        if isFirstResponder { reloadInputViews() } else { becomeFirstResponder() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { DispatchQueue.main.async { self.becomeFirstResponder() } }
    }
    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var keyboardType: UIKeyboardType = .asciiCapable

    var hardwareKeyboard: Bool { GCKeyboard.coalesced != nil }

    /// On-screen keyboard text. Hardware keyboards are handled in pressesBegan instead.
    func insertText(_ text: String) {
        if hardwareKeyboard { return }
        if !stickyModifiers.isEmpty, text.count == 1, let code = MacKeys.byName[text.lowercased()] {
            let mods = stickyModifiers.union(text != text.lowercased() ? [.shift] : [])
            tapKey(code, modifiers: mods)
            stickyModifiers = []
            onStickyModifiersChange?(stickyModifiers)
            return
        }
        onInput?(.text(text))
    }

    func deleteBackward() {
        if hardwareKeyboard { return }
        tapKey(51, modifiers: stickyModifiers)
    }

    func tapKey(_ code: UInt16, modifiers: KeyModifiers = []) {
        onInput?(.key(code: code, down: true, modifiers: modifiers))
        onInput?(.key(code: code, down: false, modifiers: modifiers))
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !forward(presses, down: true) { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !forward(presses, down: false) { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !forward(presses, down: false) { super.pressesCancelled(presses, with: event) }
    }

    /// Sends hardware keys straight through as Mac key codes, with their modifiers.
    private func forward(_ presses: Set<UIPress>, down: Bool) -> Bool {
        var handled = false
        for press in presses {
            guard let key = press.key, let code = MacKeys.fromHIDUsage(key.keyCode.rawValue) else { continue }
            var mods: KeyModifiers = []
            if key.modifierFlags.contains(.shift) { mods.insert(.shift) }
            if key.modifierFlags.contains(.control) { mods.insert(.control) }
            if key.modifierFlags.contains(.alternate) { mods.insert(.option) }
            if key.modifierFlags.contains(.command) { mods.insert(.command) }
            onInput?(.key(code: code, down: down, modifiers: mods))
            handled = true
        }
        return handled
    }
}
