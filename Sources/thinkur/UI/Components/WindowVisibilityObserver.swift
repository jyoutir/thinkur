import AppKit
import SwiftUI

/// Observes whether the hosting `NSWindow` is currently visible, unminiaturized,
/// unhidden, and not fully occluded so idle animations and background timers can
/// pause without burning main-thread CPU.
struct WindowVisibilityObserver: NSViewRepresentable {
    let onVisibilityChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onVisibilityChange = onVisibilityChange
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onVisibilityChange = onVisibilityChange
    }

    final class ObserverView: NSView {
        var onVisibilityChange: ((Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private weak var observedWindow: NSWindow?
        private var lastReportedVisibility: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if observedWindow !== window {
                attach(to: window)
            } else {
                reportVisibility()
            }
        }

        deinit {
            removeObservers()
        }

        private func attach(to newWindow: NSWindow?) {
            removeObservers()
            observedWindow = newWindow

            let center = NotificationCenter.default
            if let window = newWindow {
                observers.append(center.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.reportVisibility()
                })
                observers.append(center.addObserver(
                    forName: NSWindow.didDeminiaturizeNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.reportVisibility()
                })
                observers.append(center.addObserver(
                    forName: NSWindow.didMiniaturizeNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.reportVisibility(forceHidden: true)
                })
                observers.append(center.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.reportVisibility(forceHidden: true)
                })
                observers.append(center.addObserver(
                    forName: NSApplication.didHideNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.reportVisibility(forceHidden: true)
                })
                observers.append(center.addObserver(
                    forName: NSApplication.didUnhideNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.reportVisibility()
                })
            }

            reportVisibility()
        }

        private func removeObservers() {
            let center = NotificationCenter.default
            for observer in observers {
                center.removeObserver(observer)
            }
            observers.removeAll()
        }

        private func reportVisibility(forceHidden: Bool = false) {
            let isVisible: Bool
            if forceHidden {
                isVisible = false
            } else if let window = observedWindow {
                isVisible = window.isVisible
                    && !window.isMiniaturized
                    && (!NSApp.isHidden || window is NSPanel)
                    && window.occlusionState.contains(.visible)
            } else {
                isVisible = false
            }

            guard lastReportedVisibility != isVisible else { return }
            lastReportedVisibility = isVisible

            let callback = onVisibilityChange
            DispatchQueue.main.async {
                callback?(isVisible)
            }
        }
    }
}

extension View {
    func onWindowVisibilityChange(_ handler: @escaping (Bool) -> Void) -> some View {
        background(
            WindowVisibilityObserver(onVisibilityChange: handler)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }
}
