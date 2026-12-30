import SwiftUI
import AppKit

/// Le animazioni di tutta l'app (2.6): poche curve, sempre le stesse, e spente con «Riduci movimento».
/// Regola: si anima solo ciò che spiega qualcosa (un passo che cambia, un lavoro finito, un errore).
/// Mai le righe degli elenchi: con migliaia di file rallenterebbero.
enum Motion {
    /// Risposta a un clic: pulsanti, frecce, spunte.
    static let quick = Animation.snappy(duration: 0.2)
    /// Un passo che lascia il posto al successivo, un riquadro che si apre. Frena in fondo, senza rimbalzo.
    static let step = Animation.smooth(duration: 0.34)
    /// Un lavoro finito: arriva con un rimbalzo appena accennato.
    static let settle = Animation.spring(duration: 0.5, bounce: 0.22)
    /// Al posto di tutte le altre con «Riduci movimento»: solo dissolvenza.
    static let fade = Animation.easeOut(duration: 0.15)

    /// Solo per la prova dell'interfaccia: decide lei, qualunque sia l'impostazione del Mac di prova.
    @MainActor static var forced: Bool?
    /// «Riduci movimento» in Impostazioni > Accessibilità.
    @MainActor static var reduced: Bool { forced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @MainActor static func pick(_ a: Animation) -> Animation { reduced ? fade : a }

    @MainActor static func run(_ a: Animation = Motion.step, _ change: () -> Void) {
        withAnimation(pick(a), change)
    }
}

extension AnyTransition {
    /// Il passo nuovo sale di poco mentre compare, quello vecchio sfuma.
    @MainActor static var step: AnyTransition {
        Motion.reduced ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity)
    }
    /// Le barre in basso entrano dal bordo.
    @MainActor static var bar: AnyTransition {
        Motion.reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }
}

extension View {
    /// Anima solo quando cambia questo valore, rispettando «Riduci movimento».
    @MainActor func motion<V: Equatable>(_ a: Animation = Motion.step, value: V) -> some View {
        animation(Motion.pick(a), value: value)
    }
    /// Numeri che scorrono invece di saltare.
    @MainActor func rolling<V: Equatable>(_ value: V) -> some View {
        contentTransition(Motion.reduced ? .opacity : .numericText()).animation(Motion.pick(Motion.step), value: value)
    }
    /// Una scossa breve quando arriva un errore.
    @MainActor func shake(on trigger: Int) -> some View { modifier(Shake(trigger: trigger)) }
}

/// La sezione appena aperta compare con una dissolvenza breve.
/// Non è una transizione fra due viste: la vecchia sparisce subito, così non restano mai due elenchi lunghi insieme.
struct Arrive: ViewModifier {
    @State private var here = false
    func body(content: Content) -> some View {
        content
            .opacity(here ? 1 : 0)
            .offset(y: here || Motion.reduced ? 0 : 8)
            .onAppear { Motion.run(Motion.quick) { here = true } }
    }
}

/// Il pulsante cede un poco sotto il clic.
struct Press: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.scaleEffect(on && !Motion.reduced ? 0.97 : 1).motion(Motion.quick, value: on)
    }
}

/// Scossa orizzontale che si smorza. Idea e ampiezza da «ShakeEffect» di Pow (Emerge Tools, licenza MIT,
/// github.com/EmergeTools/Pow, vedi LICENZE.md), riscritta con i keyframe di macOS 14: niente timer sempre acceso.
struct Shake: ViewModifier {
    let trigger: Int
    func body(content: Content) -> some View {
        if Motion.reduced {
            content
        } else {
            content.keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { v, x in
                v.offset(x: x)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(-8, duration: 0.07)
                    CubicKeyframe(6, duration: 0.09)
                    CubicKeyframe(-3, duration: 0.09)
                    SpringKeyframe(0, duration: 0.2, spring: .smooth)
                }
            }
        }
    }
}
