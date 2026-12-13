import SwiftUI
import UIKit

/// The one portrait cache of the watch app (#1149 v7): the carousel, the list, the chat's bar and the bot menu draw the
/// same decoded image, each at its own size. A portrait view asks for its image when it appears (`WatchRemoteAvatar`).
enum WatchAvatarImages {
    @MainActor static let shared = WatchAvatarLoader<UIImage>(decode: { UIImage(data: $0) })
}

/// A bot's face from a file (or an address): the initial until the image is there, then the image; a read that failed
/// is tried again (`WatchAvatarLoader`), and a face that arrives later replaces the initial.
struct WatchRemoteAvatar<Placeholder: View>: View {
    let url: URL
    @ViewBuilder let placeholder: () -> Placeholder
    private let loader = WatchAvatarImages.shared

    var body: some View {
        Group {
            if let image = loader.image(for: url) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: "\(loader.generation)|\(url.path)") { loader.request(url) }
    }
}
