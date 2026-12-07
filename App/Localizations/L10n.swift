import Foundation

enum L10n {
    static var language: String { UserDefaults.standard.string(forKey: "interfaceLanguage") ?? "zh-Hans" }
    static func text(_ key: String) -> String {
        if let path = Bundle.main.path(forResource: language, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: nil)
        }
        return key
    }
}
