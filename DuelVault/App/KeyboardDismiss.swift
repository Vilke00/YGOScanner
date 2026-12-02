import UIKit

/// App-wide: tapping anywhere outside a text field closes the keyboard (number pads have no
/// return key, and many forms had no way to hide it). Installed once on each window; taps still
/// reach buttons and lists normally.
final class KeyboardDismisser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismisser()
    private var installed = Set<ObjectIdentifier>()

    @MainActor
    func installOnAllWindows() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            // Only app windows: the keyboard lives in its own higher-level window and must keep its taps.
            for window in windowScene.windows where window.windowLevel == .normal && !installed.contains(ObjectIdentifier(window)) {
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
                tap.cancelsTouchesInView = false
                tap.delegate = self
                window.addGestureRecognizer(tap)
                installed.insert(ObjectIdentifier(window))
            }
        }
    }

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        tap.view?.endEditing(true)
    }

    // Taps on a text field / text view keep the keyboard (moving the cursor, selecting text).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let v = view {
            if v is UITextField || v is UITextView || v is UISearchBar { return false }
            view = v.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
