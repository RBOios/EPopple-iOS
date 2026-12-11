import SwiftUI
import UIKit
import GameController

/// v4.217: physical Bluetooth controller support (Xbox / PlayStation /
/// Switch Pro / Joy-Con pair — all expose GCExtendedGamepad on iOS 15).
///
/// One shared manager owns every connected extended gamepad, aggregates
/// their state (so two pads, or a pad plus touch, never clear each other
/// on release), and forwards events to whichever screen is current:
/// title, intro/ending, or gameplay. Screens install a handler set on
/// appear and clear it by token on disappear; handlers form a stack, so
/// a full-screen cover (ending) temporarily replaces the gameplay
/// handler and clearing an older token never removes a newer screen's.
///
/// Button events fire only on aggregate transitions: holding A on one
/// pad and pressing A on another does not repeat the press, and a button
/// already held when a screen appears does not fire into that screen
/// (e.g. the A press that starts the game does not also jump).
enum GamepadButton: CaseIterable {
    case a, b, x, y, leftShoulder, rightShoulder, menu
}

enum GamepadDirection: CaseIterable {
    case up, down, left, right
}

struct GamepadHandlers {
    var move: (CGVector) -> Void = { _ in }
    var buttonDown: (GamepadButton) -> Void = { _ in }
    var buttonUp: (GamepadButton) -> Void = { _ in }
    var direction: (GamepadDirection) -> Void = { _ in }
    /// A controller disconnected: cancel anything a held button started
    /// (e.g. the item long-press timer) without a synthetic button-up.
    var reset: () -> Void = {}
}

final class GamepadManager: ObservableObject {
    static let shared = GamepadManager()

    /// True while at least one extended-gamepad controller is connected.
    /// ArenaView uses this to auto-hide the virtual pad.
    @Published private(set) var isConnected = false

    private struct ControllerState {
        var stick = CGVector.zero          // deadzoned left thumbstick
        var dpad = CGVector.zero
        var buttons: Set<GamepadButton> = []
        var stickDirections: Set<GamepadDirection> = []   // hysteresis-latched, for title menus
        var dpadDirections: Set<GamepadDirection> = []
    }

    private var states: [ObjectIdentifier: ControllerState] = [:]
    private var configured: Set<ObjectIdentifier> = []
    private var handlerStack: [(id: UUID, handlers: GamepadHandlers)] = []
    private var observers: [NSObjectProtocol] = []

    private var currentMove = CGVector.zero
    private var currentButtons: Set<GamepadButton> = []
    private var currentDirections: Set<GamepadDirection> = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            if let controller = note.object as? GCController { self?.configure(controller) }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            if let controller = note.object as? GCController { self?.disconnect(controller) }
        })
        // Controllers already paired/connected before launch.
        for controller in GCController.controllers() { configure(controller) }
    }

    // MARK: handler stack

    @discardableResult
    func setHandlers(_ handlers: GamepadHandlers) -> UUID {
        let id = UUID()
        handlerStack.last?.handlers.move(.zero)   // covered screen must not keep a stale stick vector
        handlerStack.append((id: id, handlers: handlers))
        handlers.move(currentMove)   // sync a stick already held across the screen change
        return id
    }

    func clearHandlers(_ id: UUID?) {
        guard let id = id, let index = handlerStack.firstIndex(where: { $0.id == id }) else { return }
        let removed = handlerStack.remove(at: index)
        removed.handlers.move(.zero)   // never leave a stale stick vector in the old screen
        handlerStack.last?.handlers.move(currentMove)
    }

    // MARK: controller setup

    private func configure(_ controller: GCController) {
        let id = ObjectIdentifier(controller)
        guard !configured.contains(id), let pad = controller.extendedGamepad else { return }
        configured.insert(id)
        states[id] = ControllerState()
        GameLog.log("GAMEPAD connected \(controller.vendorName ?? "controller")")

        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            self?.onMain { self?.updateStick(id: id, x: CGFloat(x), y: CGFloat(y)) }
        }
        pad.dpad.valueChangedHandler = { [weak self] _, x, y in
            self?.onMain { self?.updateDpad(id: id, x: CGFloat(x), y: CGFloat(y)) }
        }
        let buttons: [(GCControllerButtonInput, GamepadButton)] = [
            (pad.buttonA, .a), (pad.buttonB, .b), (pad.buttonX, .x), (pad.buttonY, .y),
            (pad.leftShoulder, .leftShoulder), (pad.rightShoulder, .rightShoulder),
            (pad.buttonMenu, .menu),
        ]
        for (input, button) in buttons {
            input.pressedChangedHandler = { [weak self] _, _, pressed in
                self?.onMain { self?.updateButton(id: id, button: button, pressed: pressed) }
            }
        }
        publish()
    }

    private func disconnect(_ controller: GCController) {
        let id = ObjectIdentifier(controller)
        guard configured.contains(id) else { return }
        configured.remove(id)
        states[id] = nil
        GameLog.log("GAMEPAD disconnected \(controller.vendorName ?? "controller")")
        // Held buttons simply vanish: no synthetic button-up (releasing X
        // by unplugging must not use an item), but let the screen cancel
        // anything the held state started.
        handlerStack.last?.handlers.reset()
        publish(suppressReleaseEvents: true)
    }

    // MARK: per-controller state

    private func updateStick(id: ObjectIdentifier, x: CGFloat, y: CGFloat) {
        guard var state = states[id] else { return }
        // Radial deadzone 0.25, rescaled so full tilt is still magnitude 1
        // (the touch joystick sends magnitude 0...1; the scene treats
        // >0.15 as moving and >0.5 as running for jump kind).
        let magnitude = hypot(x, y)
        if magnitude <= 0.25 {
            state.stick = .zero
        } else {
            let scaled = min(1, (magnitude - 0.25) / 0.75) / magnitude
            state.stick = CGVector(dx: x * scaled, dy: y * scaled)
        }
        // Menu directions latch with hysteresis so a held stick fires once.
        var directions = state.stickDirections
        if y > 0.55 { directions.insert(.up) } else if y < 0.35 { directions.remove(.up) }
        if y < -0.55 { directions.insert(.down) } else if y > -0.35 { directions.remove(.down) }
        if x < -0.55 { directions.insert(.left) } else if x > -0.35 { directions.remove(.left) }
        if x > 0.55 { directions.insert(.right) } else if x < 0.35 { directions.remove(.right) }
        state.stickDirections = directions
        states[id] = state
        publish()
    }

    private func updateDpad(id: ObjectIdentifier, x: CGFloat, y: CGFloat) {
        guard var state = states[id] else { return }
        state.dpad = CGVector(dx: x, dy: y)
        var directions: Set<GamepadDirection> = []
        if y > 0.5 { directions.insert(.up) }
        if y < -0.5 { directions.insert(.down) }
        if x < -0.5 { directions.insert(.left) }
        if x > 0.5 { directions.insert(.right) }
        state.dpadDirections = directions
        states[id] = state
        publish()
    }

    private func updateButton(id: ObjectIdentifier, button: GamepadButton, pressed: Bool) {
        guard var state = states[id] else { return }
        if pressed { state.buttons.insert(button) } else { state.buttons.remove(button) }
        states[id] = state
        publish()
    }

    // MARK: aggregation

    private func publish(suppressReleaseEvents: Bool = false) {
        var move = CGVector.zero
        var buttons: Set<GamepadButton> = []
        var directions: Set<GamepadDirection> = []
        for state in states.values {
            move.dx += state.stick.dx + state.dpad.dx
            move.dy += state.stick.dy + state.dpad.dy
            buttons.formUnion(state.buttons)
            directions.formUnion(state.stickDirections)
            directions.formUnion(state.dpadDirections)
        }
        let magnitude = hypot(move.dx, move.dy)
        if magnitude > 1 { move.dx /= magnitude; move.dy /= magnitude }

        let handlers = handlerStack.last?.handlers
        if move != currentMove {
            currentMove = move
            handlers?.move(move)
        }
        for button in GamepadButton.allCases {
            let was = currentButtons.contains(button)
            let isNow = buttons.contains(button)
            if isNow && !was { handlers?.buttonDown(button) }
            if was && !isNow && !suppressReleaseEvents { handlers?.buttonUp(button) }
        }
        currentButtons = buttons
        for direction in GamepadDirection.allCases where directions.contains(direction) && !currentDirections.contains(direction) {
            handlers?.direction(direction)
        }
        currentDirections = directions
        let connected = !states.isEmpty
        if connected != isConnected { isConnected = connected }
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}

/// v4.217: passive whole-window touch observation for virtual-pad
/// auto-hide. A non-cancelling, simultaneous gesture recognizer on the
/// window reports first-touch-down / last-touch-up without stealing
/// touches from the joystick, buttons, or the SpriteKit scene (warp tap).
/// The representable view itself never hit-tests.
struct TouchActivityTracker: UIViewRepresentable {
    var onTouchBegan: () -> Void
    var onTouchEnded: () -> Void

    func makeUIView(context: Context) -> TouchTrackerView {
        let view = TouchTrackerView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.recognizer.onTouchBegan = onTouchBegan
        view.recognizer.onTouchEnded = onTouchEnded
        return view
    }

    func updateUIView(_ view: TouchTrackerView, context: Context) {
        view.recognizer.onTouchBegan = onTouchBegan
        view.recognizer.onTouchEnded = onTouchEnded
    }

    static func dismantleUIView(_ view: TouchTrackerView, coordinator: ()) {
        view.detach()
    }
}

final class TouchTrackerView: UIView {
    let recognizer = PassiveTouchRecognizer()
    private weak var hostWindow: UIWindow?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        if let window = window {
            hostWindow = window
            window.addGestureRecognizer(recognizer)
        }
    }

    func detach() {
        if let hostWindow = hostWindow {
            hostWindow.removeGestureRecognizer(recognizer)
            self.hostWindow = nil
        }
        recognizer.resetTouches()
    }
}

final class PassiveTouchRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onTouchBegan: (() -> Void)?
    var onTouchEnded: (() -> Void)?
    private var active: Set<ObjectIdentifier> = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    convenience init() { self.init(target: nil, action: nil) }

    func resetTouches() {
        if !active.isEmpty {
            active.removeAll()
            onTouchEnded?()
        }
        if state == .began || state == .changed { state = .cancelled }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let wasEmpty = active.isEmpty
        for touch in touches { active.insert(ObjectIdentifier(touch)) }
        if wasEmpty {
            state = .began
            onTouchBegan?()
        } else if state == .began {
            state = .changed
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .began { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
    }

    private func finish(_ touches: Set<UITouch>) {
        for touch in touches { active.remove(ObjectIdentifier(touch)) }
        if active.isEmpty {
            state = .ended
            onTouchEnded?()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
