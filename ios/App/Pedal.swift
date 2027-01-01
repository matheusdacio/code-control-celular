import Foundation
import GameController

/// O pedal é um teclado Bluetooth. A página só recebe teclas quando está em foco; por aqui elas chegam sempre que o app está aberto.
final class Pedal {
    private let tell: ([String: Any]) -> Void
    private var watch: NSObjectProtocol?
    private let keys: [GCKeyCode: String] = [
        .spacebar: " ", .returnOrEnter: "Enter", .keypadEnter: "Enter",
        .rightArrow: "ArrowRight", .leftArrow: "ArrowLeft", .downArrow: "ArrowDown", .upArrow: "ArrowUp",
        .pageDown: "PageDown", .pageUp: "PageUp",
    ]

    init(tell: @escaping ([String: Any]) -> Void) { self.tell = tell }

    func start() {
        guard watch == nil else { return }
        watch = NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in self?.listen() }
        listen()
    }

    private func listen() {
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { [weak self] _, _, code, pressed in
            guard pressed, let self, let key = self.keys[code] else { return }
            DispatchQueue.main.async { self.tell(["type": "key", "key": key]) }
        }
    }
}
