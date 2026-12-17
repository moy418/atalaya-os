import SwiftUI
import AtalayaKit

struct SessionView: View {
    @ObservedObject var model: ViewerModel

    private var agentActive: Bool { model.agent.controlling && !model.agent.paused }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Vertical: los controles en una barra bajo la pantalla. Horizontal: la pantalla a todo lo ancho y los
            // controles flotan a la derecha, translúcidos, solo cuando se piden (FloatingControls).
            GeometryReader { geo in
                let landscape = geo.size.width > geo.size.height
                // Trackpad: abajo de la pantalla en vertical, al lado en horizontal (iPhone y iPad).
                // Con el teclado de pantalla arriba, se hace chico y flota sobre el teclado (abajo).
                let pad = model.trackpadPad && !model.keyboardVisible && !model.watchingAgent
                if landscape {
                    HStack(spacing: 0) {
                        macArea.ignoresSafeArea(edges: pad ? [.leading, .top, .bottom] : .all)
                        if pad {
                            TrackpadPanel(model: model).frame(width: min(max(geo.size.width * 0.32, 240), 420))
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if !model.controlsHidden { FloatingControls(model: model) }
                    }
                } else {
                    VStack(spacing: 0) {
                        macArea
                        if pad {
                            TrackpadPanel(model: model).frame(height: min(max(geo.size.height * 0.34, 200), 380))
                        }
                        if !model.controlsHidden {
                            ControlBar(model: model, vertical: false)
                        }
                    }
                }
            }
            .ignoresSafeArea(.keyboard)

            // Only these float, and only while you are typing or dictating.
            VStack(spacing: 0) {
                Spacer()
                DictationPill(dictation: model.dictation)
                if model.keyboardVisible && model.trackpadPad && !model.watchingAgent {
                    TrackpadPanel(model: model, compact: true).frame(height: 130)
                }
                if model.keyboardVisible { KeyBar(model: model) }
            }
        }
        .sheet(isPresented: $model.showAgent) {
            AgentSheet(model: model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $model.showMenus) {
            MenuSheet(model: model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $model.showGestures) {
            GesturesSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $model.showHome) {
            HomeScreen(model: model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .defersSystemGestures(on: .bottom)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .alert(item: $model.agentRequest) { request in
            Alert(title: Text("\(request.agentName) \(request.reason.hasPrefix("wants") ? request.reason : "quiere controlar tu computadora")"),
                  message: Text(request.reason.hasPrefix("wants") ? "" : request.reason),
                  primaryButton: .default(Text("Permitir")) { model.decide(request, allow: true) },
                  secondaryButton: .cancel(Text("No permitir")) { model.decide(request, allow: false) })
        }
    }
}

extension SessionView {
    /// The Mac's picture, with the app keys under it when they are on.
    private var macArea: some View {
        VStack(spacing: 0) {
            RemoteScreen(view: model.screenView)
                .clipped()   // el zoom local no se sale de su área
                .overlay {
                    if agentActive {
                        AgentGlow().allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .top) {
                    if model.micOn {
                        MicLivePill(model: model)
                            .padding(.top, 10)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.spring(duration: 0.3), value: model.micOn)
                .overlay(alignment: .top) {
                    if let toast = model.gestureToast {
                        Text(toast)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(.ultraThinMaterial, in: Capsule())
                            .environment(\.colorScheme, .dark)
                            .padding(.top, model.micOn ? 62 : 18)
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .allowsHitTesting(false)
                    }
                }
                .animation(.spring(duration: 0.3), value: model.gestureToast)
                .overlay(alignment: .bottom) {
                    if model.hostLocked { LockedBanner().transition(.move(edge: .bottom).combined(with: .opacity)) }
                }
                .animation(.spring(duration: 0.35), value: model.hostLocked)
            if model.showAppKeys && !model.watchingAgent { AppKeyBar(model: model) }
        }
    }
}

/// Horizontal: los controles flotan sobre la orilla derecha de la pantalla, translúcidos. Cerrados queda solo una
/// rayita; al tocarla salen, y se esconden solos a los 8 s sin usarlos (o con la flecha de arriba). No se esconden
/// con una hoja abierta, dictando o con el teclado arriba.
struct FloatingControls: View {
    @ObservedObject var model: ViewerModel
    @State private var open = false
    @State private var lastUse = Date()

    private var busy: Bool {
        model.showAgent || model.showMenus || model.showHome || model.showGestures || model.dictation.active || model.keyboardVisible
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if open {
                ControlBar(model: model, vertical: true, floating: true) { open = false }
                    .simultaneousGesture(TapGesture().onEnded { lastUse = Date() })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                Button { lastUse = Date(); open = true } label: {
                    Capsule().fill(.white.opacity(0.5))
                        .frame(width: 5, height: 56)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                        .frame(width: 30, height: 140)   // se toca fácil aunque la rayita sea delgada
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Mostrar controles")
                .transition(.opacity)
            }
        }
        .padding(.trailing, 8)
        .animation(.spring(duration: 0.3), value: open)
        .task(id: open ? lastUse : nil) {
            guard open else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                if Task.isCancelled { return }
                if !busy { open = false; return }
                lastUse = Date()   // con algo abierto, espera otra vuelta
            }
        }
    }
}

/// Atalaya's own controls, in a strip of their own below the Mac (portrait).

/// Aviso encima del video cuando la computadora está en su pantalla de bloqueo (LOCK_STATE=39, como en la tele).
/// No tapa los toques: se puede seguir tecleando la contraseña en la computadora desde aquí.
struct LockedBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.title3).foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Computadora bloqueada").font(.headline)
                Text("Desbloquéala para continuar").font(.subheadline).foregroundStyle(.white.opacity(0.75))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .environment(\.colorScheme, .dark)
        .padding(.bottom, 22)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
