import Foundation

enum InspectorTab: String, CaseIterable, Identifiable {
    case voice = "Stimme"
    case book = "Buch"
    case export = "Export"
    var id: Self { self }

    func label(in language: AppLanguage) -> String { language.text(rawValue) }
}

/// Chapter states while an audiobook is being spoken.
struct RenderState {
    var current: UUID?
    var finished: Set<UUID> = []
    var preparing: UUID?
    var preparationDetail: ((AppLanguage) -> String)?
    var spokenFraction: Double?
}
