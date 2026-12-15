import Foundation
import GameController

/// Turns game controller buttons into launcher moves.
@MainActor
final class ControllerInput {
    private var handler: ((LauncherInput) -> Void)?
    private var observer: NSObjectProtocol?

    func start(_ handler: @escaping (LauncherInput) -> Void) {
        stop()
        self.handler = handler
        GCController.controllers().forEach(bind)
        observer = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { GCController.controllers().forEach { self?.bind($0) } }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        handler = nil
    }

    private func bind(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        press(pad.dpad.left, .left)
        press(pad.dpad.right, .right)
        press(pad.dpad.up, .up)
        press(pad.dpad.down, .down)
        press(pad.leftThumbstick.left, .left)
        press(pad.leftThumbstick.right, .right)
        press(pad.leftThumbstick.up, .up)
        press(pad.leftThumbstick.down, .down)
        press(pad.buttonA, .select)
        press(pad.buttonB, .back)
        press(pad.buttonX, .move)
        press(pad.buttonY, .favorite)
        press(pad.leftShoulder, .previousTab)
        press(pad.rightShoulder, .nextTab)
        press(pad.buttonMenu, .layout)
    }

    private func press(_ button: GCControllerButtonInput, _ input: LauncherInput) {
        button.pressedChangedHandler = { [weak self] _, _, pressed in
            guard pressed else { return }
            // Controller events arrive on the main queue unless told otherwise.
            MainActor.assumeIsolated { self?.handler?(input) }
        }
    }
}
