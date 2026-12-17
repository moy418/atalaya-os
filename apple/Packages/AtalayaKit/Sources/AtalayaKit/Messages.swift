import Foundation

public let atalayaProtocolVersion = 1
public let atalayaServiceType = "_atalaya._tcp"
public let atalayaDefaultPort: UInt16 = 47700

/// One byte on the wire, right after the 4-byte length.
/// Handshake types travel in the clear; everything else is sealed with ChaChaPoly.
public enum MessageType: UInt8 {
    // Plaintext handshake
    case hello = 1
    case helloAck = 2
    case authFailed = 6

    // Encrypted
    case auth = 3
    case sessionConfig = 5
    case video = 10
    case audio = 11
    case requestKeyframe = 12
    case audioControl = 13
    /// Viewer -> host: the viewer's microphone (`AudioPacket`, Opus 48 kHz mono, 20 ms). Only if SessionConfig.micInput.
    case micAudio = 14
    case input = 20
    case screenSize = 22
    case textFocus = 23
    case displayScale = 24
    case systemAction = 25
    case clipboard = 30
    case clipboardRequest = 31
    case appListRequest = 32
    case appList = 33
    case focusApp = 34
    case menuRequest = 35
    case menuBar = 36
    case menuPick = 37
    case frontApp = 38
    /// La computadora se bloqueó o se desbloqueó (`{"locked": bool}`). Por ahora solo lo manda el host Linux.
    case lockState = 39
    case agentState = 40
    case agentRequest = 41
    case agentDecision = 42
    case pause = 43
    case resume = 44
    case agentActivity = 45
    case watch = 46
    case agentSetup = 47
    case releaseControl = 48
    case installedAppsRequest = 60
    case installedApps = 61
    case launchApp = 62
    case ping = 50
    case pong = 51

    public var isPlaintext: Bool {
        self == .hello || self == .helloAck || self == .authFailed
    }
}

public enum VideoCodec: String, Codable {
    case h264
    case hevc
}

// MARK: - Handshake

/// Viewer -> host, first message.
public struct Hello: Codable {
    public var version: Int
    public var deviceName: String
    public var ephemeralKey: Data      // Curve25519 key agreement public key
    public var identityKey: Data       // Curve25519 signing public key (long-term)
    public var screenPixelWidth: Int
    public var screenPixelHeight: Int
    public var maxFPS: Int
    public var codecs: [VideoCodec]
    /// Pixels per point on the Mac display: 2 = large text (Retina), 1.5 = medium, 1 = small/more space.
    public var density: Double?
    /// "phone" | "tablet" | "tv" | "desktop" (opcional). El host de Linux lo usa para escoger pantalla propia o espejo;
    /// los hosts viejos lo ignoran (JSON).
    public var deviceKind: String?
    public var audioCodecs: [String]?
    public var householdProof: Data?

    public static let validDeviceKinds: Set<String> = ["phone", "tablet", "tv", "desktop"]

    public init(version: Int = atalayaProtocolVersion, deviceName: String, ephemeralKey: Data, identityKey: Data,
                screenPixelWidth: Int, screenPixelHeight: Int, maxFPS: Int, codecs: [VideoCodec], density: Double? = nil,
                deviceKind: String? = nil, audioCodecs: [String]? = nil, householdProof: Data? = nil) {
        self.version = version
        self.deviceName = deviceName
        self.ephemeralKey = ephemeralKey
        self.identityKey = identityKey
        self.screenPixelWidth = screenPixelWidth
        self.screenPixelHeight = screenPixelHeight
        self.maxFPS = maxFPS
        self.codecs = codecs
        self.density = density
        self.deviceKind = deviceKind
        self.audioCodecs = audioCodecs
        self.householdProof = householdProof
    }

    /// Resolves the device kind from explicit `deviceKind` or infers it from name and screen dimensions,
    /// matching `Hello.kind()` in `ref/python-host/atalaya_host/protocol.py`.
    public func resolvedDeviceKind() -> String {
        if let kind = deviceKind, Self.validDeviceKinds.contains(kind) {
            return kind
        }
        let name = deviceName.lowercased()
        let words = name
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .split { $0.isWhitespace }
            .map(String.init)
        if words.contains("tv") || words.contains("tele") || name.contains("television") {
            return "tv"
        }
        if name.contains("ipad") || name.contains("tablet") {
            return "tablet"
        }
        if name.contains("iphone") || name.contains("phone") {
            return "phone"
        }
        let longSide = max(screenPixelWidth, screenPixelHeight)
        if screenPixelWidth > screenPixelHeight && longSide >= 3000 && (density ?? 0) >= 2.5 {
            return "tv"
        }
        return min(screenPixelWidth, screenPixelHeight) >= 1400 ? "tablet" : "phone"
    }
}

/// Host -> viewer. `signature` is the host identity signing the handshake transcript.
public struct HelloAck: Codable {
    public var version: Int
    public var hostName: String
    public var hostID: String
    public var ephemeralKey: Data
    public var identityKey: Data
    public var signature: Data
    /// True when the viewer is not paired yet: the 6-digit code shown on the Mac is mixed into the session keys.
    public var needsCode: Bool

    public init(version: Int = atalayaProtocolVersion, hostName: String, hostID: String, ephemeralKey: Data,
                identityKey: Data, signature: Data, needsCode: Bool) {
        self.version = version
        self.hostName = hostName
        self.hostID = hostID
        self.ephemeralKey = ephemeralKey
        self.identityKey = identityKey
        self.signature = signature
        self.needsCode = needsCode
    }
}

/// Viewer -> host, first encrypted message. Proves possession of the identity key (and of the code, implicitly).
public struct Auth: Codable {
    public var signature: Data
    public init(signature: Data) { self.signature = signature }
}

public struct AuthFailed: Codable {
    public var reason: String
    public init(reason: String) { self.reason = reason }
}

/// Host -> viewer once authenticated.
public struct SessionConfig: Codable {
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var fps: Int
    public var codec: VideoCodec
    /// True while the stream shows the agent's own display instead of the person's workspace.
    public var agentDisplay: Bool?
    public var audioCodec: String?
    public var audioSampleRate: Int?
    public var audioChannels: Int?
    public var audioFrameMs: Int?
    public var workspace: Bool?
    public var displayScale: Double?
    /// The host can take the viewer's microphone (MIC_AUDIO) and offers it to its apps as a microphone.
    public var micInput: Bool?

    public init(pixelWidth: Int, pixelHeight: Int, fps: Int, codec: VideoCodec, agentDisplay: Bool? = nil,
                audioCodec: String? = nil, audioSampleRate: Int? = nil, audioChannels: Int? = nil,
                audioFrameMs: Int? = nil, workspace: Bool? = nil, displayScale: Double? = nil, micInput: Bool? = nil) {
        self.micInput = micInput
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fps = fps
        self.codec = codec
        self.agentDisplay = agentDisplay
        self.audioCodec = audioCodec
        self.audioSampleRate = audioSampleRate
        self.audioChannels = audioChannels
        self.audioFrameMs = audioFrameMs
        self.workspace = workspace
        self.displayScale = displayScale
    }
}

/// Viewer -> host: mute or unmute audio streaming without reconnecting.
public struct AudioControl: Codable {
    public var enabled: Bool
    public init(enabled: Bool) { self.enabled = enabled }
}

/// Viewer <-> host: requested/applied workspace display scale (1.0...2.0).
public struct DisplayScale: Codable {
    public var scale: Double
    public init(scale: Double) { self.scale = scale }
}

/// Viewer -> host: system gesture action (`closeWindow`, `nextWorkspace`, `prevWorkspace`,
/// `fullscreen`, `launcher`, `minimize`). Stored as String so unknown actions can be ignored gracefully.
public struct SystemAction: Codable {
    public var action: String
    public init(action: String) { self.action = action }
}

/// Viewer -> host when the device rotates or its window changes size.
public struct ScreenSize: Codable {
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var density: Double?
    public init(pixelWidth: Int, pixelHeight: Int, density: Double? = nil) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.density = density
    }
}

/// A running Mac app the viewer can switch to.
public struct RemoteApp: Codable, Identifiable, Equatable {
    public var id: Int32          // process id
    public var name: String
    public var icon: Data?        // small PNG
    public var onWorkspace: Bool  // has a window on the shared display
    public var title: String?
    public var address: String?
    public init(id: Int32, name: String, icon: Data?, onWorkspace: Bool,
                title: String? = nil, address: String? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.onWorkspace = onWorkspace
        self.title = title
        self.address = address
    }
}

/// An app installed on the Mac, for the app drawer. `id` is its path.
public struct InstalledApp: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var icon: Data?
    public init(id: String, name: String, icon: Data?) {
        self.id = id
        self.name = name
        self.icon = icon
    }
}

public struct InstalledApps: Codable {
    public var apps: [InstalledApp]
    public init(apps: [InstalledApp]) { self.apps = apps }
}

public struct LaunchApp: Codable {
    public var path: String
    public init(path: String) { self.path = path }
}

public struct AppList: Codable {
    public var apps: [RemoteApp]
    public init(apps: [RemoteApp]) { self.apps = apps }
}

public struct FocusApp: Codable {
    public var pid: Int32
    public var address: String?
    public init(pid: Int32, address: String? = nil) {
        self.pid = pid
        self.address = address
    }
}

// MARK: - Input

public enum MouseButton: String, Codable {
    case left, right, middle
}

public struct KeyModifiers: OptionSet, Codable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let shift = KeyModifiers(rawValue: 1)
    public static let control = KeyModifiers(rawValue: 2)
    public static let option = KeyModifiers(rawValue: 4)
    public static let command = KeyModifiers(rawValue: 8)
}

/// Positions are normalized to the shared display (0...1, origin top-left).
public enum InputEvent: Codable {
    case pointerMove(x: Double, y: Double)
    case pointerButton(x: Double, y: Double, button: MouseButton, down: Bool, clickCount: Int)
    /// dx/dy are fractions of the display width/height. dy > 0 reveals content further down.
    case scroll(x: Double, y: Double, dx: Double, dy: Double)
    /// macOS virtual key code.
    case key(code: UInt16, down: Bool, modifiers: KeyModifiers)
    case text(String)
    /// A finger tap: the host may move it onto the nearest control (touch targets are bigger than Mac buttons).
    case tap(x: Double, y: Double, button: MouseButton, clickCount: Int)
}

// MARK: - Clipboard and agents

public struct ClipboardPayload: Codable {
    public var text: String
    public init(text: String) { self.text = text }
}

public struct AgentState: Codable, Equatable {
    public var controlling: Bool
    public var paused: Bool
    public var agentName: String?
    public var reason: String?
    /// The agent works on a display of its own, which the viewer can switch to.
    public var hasOwnDisplay: Bool?
    public init(controlling: Bool = false, paused: Bool = false, agentName: String? = nil, reason: String? = nil,
                hasOwnDisplay: Bool? = nil) {
        self.controlling = controlling
        self.paused = paused
        self.agentName = agentName
        self.reason = reason
        self.hasOwnDisplay = hasOwnDisplay
    }
}

public struct AgentRequest: Codable, Identifiable, Equatable {
    public var id: String
    public var agentName: String
    public var reason: String
    public init(id: String, agentName: String, reason: String) {
        self.id = id
        self.agentName = agentName
        self.reason = reason
    }
}

public struct AgentDecision: Codable {
    public var id: String
    public var allow: Bool
    public init(id: String, allow: Bool) {
        self.id = id
        self.allow = allow
    }
}

// MARK: - Focus, front app, agent activity

/// Host -> viewer after a tap: whether it landed in a text field, so the keyboard can come up.
/// `y` is the normalized height (0 top, 1 bottom) the viewer should keep visible above the keyboard.
public struct TextFocus: Codable {
    public var focused: Bool
    public var y: Double?
    public init(focused: Bool, y: Double? = nil) {
        self.focused = focused
        self.y = y
    }
}

public struct LockState: Codable, Equatable {
    public var locked: Bool
    public init(locked: Bool) { self.locked = locked }
}

public struct FrontApp: Codable, Equatable {
    public var bundleID: String
    public var name: String
    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public struct AgentActivity: Codable {
    public var lines: [String]
    public init(lines: [String]) { self.lines = lines }
}

/// Viewer -> host: show the agent's display, or go back to the workspace.
public struct Watch: Codable {
    public var agent: Bool
    public init(agent: Bool) { self.agent = agent }
}

// MARK: - Menus

/// One item of the frontmost Mac app's menu bar, sent so the viewer can show it as a native menu.
public struct RemoteMenuItem: Codable, Identifiable, Hashable {
    public var path: [Int]
    public var title: String
    public var enabled: Bool
    public var checked: Bool
    public var shortcut: String?
    public var isSeparator: Bool
    public var children: [RemoteMenuItem]?
    public var id: String { path.map(String.init).joined(separator: ".") }

    public init(path: [Int], title: String, enabled: Bool, checked: Bool, shortcut: String?,
                isSeparator: Bool, children: [RemoteMenuItem]?) {
        self.path = path
        self.title = title
        self.enabled = enabled
        self.checked = checked
        self.shortcut = shortcut
        self.isSeparator = isSeparator
        self.children = children
    }
}

public struct RemoteMenuBar: Codable {
    public var appName: String
    public var menus: [RemoteMenuItem]
    public init(appName: String, menus: [RemoteMenuItem]) {
        self.appName = appName
        self.menus = menus
    }
}

public struct MenuPick: Codable {
    public var path: [Int]
    public init(path: [Int]) { self.path = path }
}

// MARK: - JSON helpers

public enum Wire {
    public static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    public static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}
