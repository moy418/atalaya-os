import Foundation
import AtalayaKit

/// Who drives the workspace display. Agents must ask; the person can pause them at any moment
/// (touching the viewer or pressing Pause) and resume them later.
final class ControlArbiter {
    enum Mode { case none, agent, paused }

    var onChange: ((AgentState) -> Void)?
    /// Shows a request to the person (on the viewer, or on the Mac when no viewer is connected).
    var askPermission: ((AgentRequest) -> Void)?

    private let lock = NSLock()
    private var _mode = Mode.none
    private var agentName: String?
    private var reason: String?
    private var pending: [String: CheckedContinuation<Bool, Never>] = [:]
    private var approvedSensitiveApps = Set<String>()

    static let requestTimeout: TimeInterval = 60

    var mode: Mode { lock.withLock { _mode } }

    var state: AgentState {
        lock.withLock {
            AgentState(controlling: _mode != .none, paused: _mode == .paused, agentName: agentName, reason: reason)
        }
    }

    var currentAgent: String? { lock.withLock { agentName } }

    // MARK: Requests

    func requestControl(agent: String, reason: String) async -> Bool {
        if lock.withLock({ _mode != .none && agentName == agent }) { return true }
        let ok = await ask(AgentRequest(id: UUID().uuidString, agentName: agent, reason: reason))
        guard ok else { return false }
        lock.withLock {
            _mode = .agent
            agentName = agent
            self.reason = reason
            approvedSensitiveApps = []
        }
        notify()
        return true
    }

    /// Terminal, password managers and similar apps need their own yes, once per grant.
    func confirmSensitiveApp(_ appName: String, bundleID: String, agent: String) async -> Bool {
        if lock.withLock({ approvedSensitiveApps.contains(bundleID) }) { return true }
        let ok = await ask(AgentRequest(id: UUID().uuidString, agentName: agent,
                                        reason: "wants to work in \(appName)"))
        if ok { _ = lock.withLock { approvedSensitiveApps.insert(bundleID) } }
        return ok
    }

    private func ask(_ request: AgentRequest) async -> Bool {
        guard let askPermission else { return false }
        return await withCheckedContinuation { continuation in
            lock.withLock { pending[request.id] = continuation }
            askPermission(request)
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.requestTimeout) { [weak self] in
                self?.resolve(id: request.id, allow: false)
            }
        }
    }

    func resolve(id: String, allow: Bool) {
        let continuation = lock.withLock { pending.removeValue(forKey: id) }
        continuation?.resume(returning: allow)
    }

    // MARK: Transitions

    func release() {
        lock.withLock {
            _mode = .none
            agentName = nil
            reason = nil
        }
        notify()
    }

    func pause() {
        let changed = lock.withLock { () -> Bool in
            guard _mode == .agent else { return false }
            _mode = .paused
            return true
        }
        if changed { notify() }
    }

    func resume() {
        let changed = lock.withLock { () -> Bool in
            guard _mode == .paused else { return false }
            _mode = .agent
            return true
        }
        if changed { notify() }
    }

    private func notify() {
        onChange?(state)
    }
}
