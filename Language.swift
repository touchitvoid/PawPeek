import Foundation

let languageOptions: [(code: String, name: String)] = [
    ("system", ""), ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"),
    ("en", "English"), ("ja", "日本語"), ("ko", "한국어")
]

let translations: [String: [String: String]] = {
    guard let file = Bundle.main.url(forResource: "Locales", withExtension: "json"),
          let data = try? Data(contentsOf: file),
          let messages = try? JSONDecoder().decode([String: [String: String]].self, from: data)
    else { return [:] }
    return messages
}()

func supportedLanguage(_ identifier: String) -> String {
    let language = Locale.Language(identifier: identifier)
    switch language.languageCode?.identifier {
    case "zh": return language.script?.identifier == "Hant" ? "zh-Hant" : "zh-Hans"
    case "ja": return "ja"
    case "ko": return "ko"
    default: return "en"
    }
}

let savedLanguage = languageOptions.first { $0.code == UserDefaults.standard.string(forKey: "language") }?.code ?? "system"
let systemLanguage = supportedLanguage(Locale.preferredLanguages.first ?? "en")
var currentLanguage = savedLanguage == "system" ? systemLanguage : savedLanguage

func tr(_ key: String) -> String {
    translations[currentLanguage]?[key] ?? key
}
