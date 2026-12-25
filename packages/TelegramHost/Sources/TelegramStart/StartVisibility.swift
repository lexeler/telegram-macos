import Foundation
import LoomUI
import LottiePlayer
import SwiftSignalKit

func drawOnlyWhileVisible(_ changes: [Notification.Name], in center: NotificationCenter = .default, isVisible: @escaping () -> Bool) -> Disposable {
    let observers = changes.map { name in
        center.addObserver(forName: name, object: nil, queue: nil) { _ in
            let isVisible = isVisible()
            LoomScreenFrames.shared.isForeground = isVisible
            setLottieRenderingSuspended(!isVisible)
        }
    }
    return ActionDisposable { observers.forEach(center.removeObserver) }
}
