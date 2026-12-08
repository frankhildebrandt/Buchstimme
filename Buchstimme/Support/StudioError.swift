import Foundation

enum StudioError: LocalizedError {
    case message(String)
    case localized(String)

    var errorDescription: String? {
        switch self {
        case .message(let description): description
        case .localized(let key): L10n.text(key)
        }
    }
}
