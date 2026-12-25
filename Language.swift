import Foundation

enum AppLanguage: String, CaseIterable {
    case system, korean, english
    static let key = "preferredLanguage"
    static var current: Self {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    func usesKorean(_ languages: [String]) -> Bool {
        switch self {
        case .korean: return true
        case .english: return false
        case .system: return languages.first?.split(separator: "-").first == "ko"
        }
    }
    var isKorean: Bool { usesKorean(Locale.preferredLanguages) }
}

func L(_ ko: String, _ en: String) -> String {
    AppLanguage.current.isKorean ? ko : en
}

enum Links {
    static let repo = "https://github.com/ZinfromK/MacMode"
    static var guide: String { AppLanguage.current.isKorean ? repo + "#readme" : repo + "/blob/main/README.en.md" }
    static let feedback = repo + "/issues/new/choose"
}
