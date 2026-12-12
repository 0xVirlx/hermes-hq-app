#if DEBUG
import Foundation

/// DEBUG launch argument `-WatchDemoScreen <screen>`: production views on the demo fixtures, for repeatable
/// screenshots. Compiled out of Release. Without it, a launch starts with no gateway (`WatchStore.launch`).
enum WatchDemoScreen: String, CaseIterable {
    /// The demo bots list.
    case bots
    case chat, details, thread, working, streaming, approval
    /// No gateway from the iPhone yet.
    case empty
    /// The iPhone has only gateways it reaches through SSH.
    case emptySSH

    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "-WatchDemoScreen"), arguments.indices.contains(flag + 1) else { return nil }
        self.init(rawValue: arguments[flag + 1])
    }

    var appState: WatchAppState {
        switch self {
        case .empty: .noGateway
        case .emptySSH: .sshOnly
        case .bots, .chat, .details, .thread, .working, .streaming, .approval: .bots
        }
    }
}
#endif
