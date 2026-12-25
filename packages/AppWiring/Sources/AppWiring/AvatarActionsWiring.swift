import AvatarEditorUI
import LoomCore
import SettingsUI
import SwiftSignalKit
import TelegramContext

/// The states of a video made for a profile photo, as the settings page listens to them: each one with the picture of its
/// thumbnail, so that the page can show it while the film is cut and converted.
public func settingsAvatarVideoImages(_ signal: Signal<VideoAvatarGeneratorState, NoError>) -> Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError> {
    prepareAvatarVideoImages(signal, includeCompleted: true) |> map { (value: (VideoAvatarGeneratorState, LoomPixelImage?)) -> (SettingsAvatarVideoState, LoomPixelImage?) in
        let (state, image) = value
        switch state {
        case let .start(thumb): return (.start(thumb: thumb), image)
        case let .progress(value): return (.progress(value), image)
        case let .complete(thumb, video, keyFrame): return (.complete(thumb: thumb, video: video, keyFrame: keyFrame), image)
        case .error: return (.error, image)
        }
    }
}

/// "Create avatar" and a film as the profile photo: the two actions that the settings page asks for, the same for every app.
public func registerAvatarAppActions() {
    AppActions.register(.settingsSelectVideoAvatar) { context, input in
        selectVideoAvatar(context: context, path: input.0, localize: input.1, signal: { input.2(settingsAvatarVideoImages($0)) })
    }
    AppActions.register(.settingsShowAvatarConstructor) { context, input in
        presentAvatarConstructor(context: context, for: input.0) { object in
            input.1(SettingsAvatarConstructorSelection { updatePhoto, updateVideo in
                makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: { updateVideo(settingsAvatarVideoImages($0)) })
            })
        }
    }
}
