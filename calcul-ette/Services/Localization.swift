//
//  Localization_V43.swift
//  calcul'ette
//
//  V4.4 (bêta) : langue de l'interface, traduite LOCALEMENT (aucune connexion).
//
//  - Le texte source de l'app est le français. Un dictionnaire embarqué (ci-dessous) donne
//    la traduction de chaque texte de l'interface, y compris les textes à trous
//    (« %@ vidéos », « reste %@ min »…) et les textes composés (« A · B »).
//  - Les composants UIKit (libellés, boutons, barres, alertes, menus, champs…) passent par
//    `Localizer.translate` au moment où l'app leur donne un texte : rien à modifier écran
//    par écran, et les titres des vidéos (inconnus du dictionnaire) restent intacts.
//  - Option séparée : traduire les titres des vidéos via Internet (Google Traduction),
//    désactivée par défaut.
//

import ObjectiveC
import UIKit

// MARK: - Langue

enum AppLanguage: String, CaseIterable {
    case system
    case french = "fr"
    case english = "en"
    case german = "de"
    case spanish = "es"
    case italian = "it"
    case portuguese = "pt"
    case dutch = "nl"
    case polish = "pl"
    case russian = "ru"
    case ukrainian = "uk"
    case turkish = "tr"
    case arabic = "ar"
    case chinese = "zh"
    case japanese = "ja"
    case korean = "ko"
    case chineseTraditional = "zh-Hant"
    case portuguesePT = "pt-PT"
    case catalan = "ca"
    case swedish = "sv"
    case danish = "da"
    case norwegian = "nb"
    case finnish = "fi"
    case czech = "cs"
    case slovak = "sk"
    case croatian = "hr"
    case romanian = "ro"
    case hungarian = "hu"
    case greek = "el"
    case hebrew = "he"
    case hindi = "hi"
    case thai = "th"
    case vietnamese = "vi"
    case indonesian = "id"
    case malay = "ms"

    static let storageKey = "app_language_v44"

    static var stored: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }

    /// Langue réellement utilisée (« Système » → langue de l'iPhone si elle est disponible, sinon anglais).
    var resolved: AppLanguage {
        guard self == .system else { return self }
        for pref in Locale.preferredLanguages {
            let lower = pref.lowercased()
            if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-mo") {
                return .chineseTraditional
            }
            if lower.hasPrefix("pt-pt") { return .portuguesePT }
            if lower.hasPrefix("no") || lower.hasPrefix("nn") { return .norwegian }
            if lower.hasPrefix("iw") { return .hebrew }
            if lower.hasPrefix("in-") || lower == "in" { return .indonesian }
            let p = String(lower.prefix(2))
            if let l = AppLanguage(rawValue: p) { return l }
        }
        return .english
    }

    /// Nom affiché (toujours dans sa propre langue, comme dans Réglages iOS).
    var nativeName: String {
        switch self {
        case .system: return "Système"
        case .french: return "Français"
        case .english: return "English"
        case .german: return "Deutsch"
        case .spanish: return "Español"
        case .italian: return "Italiano"
        case .portuguese: return "Português"
        case .dutch: return "Nederlands"
        case .polish: return "Polski"
        case .russian: return "Русский"
        case .ukrainian: return "Українська"
        case .turkish: return "Türkçe"
        case .arabic: return "العربية"
        case .chinese: return "中文（简体）"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .chineseTraditional: return "中文（繁體）"
        case .portuguesePT: return "Português (Portugal)"
        case .catalan: return "Català"
        case .swedish: return "Svenska"
        case .danish: return "Dansk"
        case .norwegian: return "Norsk"
        case .finnish: return "Suomi"
        case .czech: return "Čeština"
        case .slovak: return "Slovenčina"
        case .croatian: return "Hrvatski"
        case .romanian: return "Română"
        case .hungarian: return "Magyar"
        case .greek: return "Ελληνικά"
        case .hebrew: return "עברית"
        case .hindi: return "हिन्दी"
        case .thai: return "ไทย"
        case .vietnamese: return "Tiếng Việt"
        case .indonesian: return "Bahasa Indonesia"
        case .malay: return "Bahasa Melayu"
        }
    }

    /// Code de langue (titres traduits, tables).
    var code: String {
        switch resolved {
        case .chinese: return "zh-CN"
        case .chineseTraditional: return "zh-TW"
        case .hebrew: return "iw"
        case .norwegian: return "no"
        default: return resolved.rawValue
        }
    }

    /// Langues où le pluriel français « s » s'écrit aussi en ajoutant « s ».
    var usesSuffixS: Bool { [.english, .spanish, .portuguese, .portuguesePT, .french].contains(resolved) }
}

// MARK: - Traducteur local

final class Localizer {
    static let shared = Localizer()

    private struct Template {
        let regex: NSRegularExpression
        let output: String
        let weight: Int
        /// Peu de texte fixe (« %@ vidéo%@ ») : les trous doivent être courts et chiffrés,
        /// pour ne jamais toucher un titre de vidéo qui contiendrait ce mot.
        let strict: Bool
    }

    private let lock = NSLock()
    private var loadedFor: AppLanguage?
    private var exact: [String: String] = [:]
    private var templatesByPrefix: [String: [Template]] = [:]
    private var templatesAnyStart: [Template] = []
    private let cache = NSCache<NSString, NSString>()
    private(set) var language: AppLanguage = AppLanguage.stored.resolved

    private init() {
        cache.countLimit = 4000
    }

    var isActive: Bool { language != .french }

    func reloadLanguage() {
        lock.lock()
        language = AppLanguage.stored.resolved
        cache.removeAllObjects()
        lock.unlock()
    }

    private func ensureLoaded() {
        guard loadedFor != language else { return }
        loadedFor = language
        exact = [:]
        templatesByPrefix = [:]
        templatesAnyStart = []
        guard language != .french, let table = LocalizationTables.values[language.rawValue] else { return }
        let keys = LocalizationTables.keys.components(separatedBy: "\n")
        let values = table.components(separatedBy: "\n")
        for (i, rawKey) in keys.enumerated() where i < values.count {
            let key = Self.unescape(rawKey)
            let value = Self.unescape(values[i])
            guard !key.isEmpty, !value.isEmpty, key != value else { continue }
            if key.contains("%@") {
                addTemplate(key: key, value: value)
            } else {
                exact[key] = value
            }
        }
        for k in templatesByPrefix.keys { templatesByPrefix[k]?.sort { $0.weight > $1.weight } }
        templatesAnyStart.sort { $0.weight > $1.weight }
    }

    private static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = ""
        var it = s.makeIterator()
        while let c = it.next() {
            if c == "\\", let n = it.next() {
                switch n {
                case "n": out.append("\n")
                case "t": out.append("\t")
                default: out.append(n)
                }
            } else {
                out.append(c)
            }
        }
        return out
    }

    private func addTemplate(key: String, value: String) {
        let pieces = key.components(separatedBy: "%@")
        let pattern = "^" + pieces.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "(.*?)") + "$"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return }
        let weight = pieces.reduce(0) { $0 + $1.count }
        let t = Template(regex: re, output: value, weight: weight, strict: weight < 10 && !key.contains(":") && !key.contains("«"))
        if let first = pieces.first, first.count >= 2 {
            templatesByPrefix[String(first.prefix(2)), default: []].append(t)
        } else {
            templatesAnyStart.append(t)
        }
    }

    /// Traduit un texte de l'interface (inchangé s'il est inconnu : titres de vidéos, noms…).
    func translate(_ s: String) -> String {
        guard isActive, !s.isEmpty else { return s }
        let key = s as NSString
        if let hit = cache.object(forKey: key) { return hit as String }
        lock.lock()
        ensureLoaded()
        let result = lookup(s, depth: 0) ?? composite(s) ?? s
        lock.unlock()
        cache.setObject(result as NSString, forKey: key)
        return result
    }

    private func lookup(_ s: String, depth: Int) -> String? {
        if let v = exact[s] { return v }
        // Espaces autour (libellés « pilule »)
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if trimmed != s, !trimmed.isEmpty, let v = exact[trimmed] {
            return s.replacingOccurrences(of: trimmed, with: v)
        }
        guard depth < 2, s.count < 600 else { return nil }
        var candidates: [Template] = []
        if s.count >= 2, let list = templatesByPrefix[String(s.prefix(2))] { candidates += list }
        candidates += templatesAnyStart
        let ns = s as NSString
        for t in candidates {
            guard let m = t.regex.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { continue }
            var values: [String] = []
            var acceptable = true
            for i in 1..<m.numberOfRanges {
                let r = m.range(at: i)
                let v = r.location == NSNotFound ? "" : ns.substring(with: r)
                if t.strict {
                    let short = v.count <= 16
                    let numeric = v.isEmpty || v.rangeOfCharacter(from: .decimalDigits) != nil || ["s", "e", "es"].contains(v)
                    if !(short && numeric) { acceptable = false; break }
                }
                values.append(lookup(v, depth: depth + 1) ?? v)
            }
            guard acceptable else { continue }
            // Marques de pluriel / féminin françaises (« vidéo%@ » → « s ») : gardées seulement
            // dans les langues qui forment aussi le pluriel avec « s ».
            let suffixS = language.usesSuffixS
            values = values.map { v in
                switch v {
                case "s", "es": return suffixS ? "s" : ""
                case "e": return ""
                default: return v
                }
            }
            return Self.fill(t.output, values)
        }
        return nil
    }

    /// Remplit « %@ » (dans l'ordre) et « %2$@ » (position explicite).
    private static func fill(_ format: String, _ values: [String]) -> String {
        var out = ""
        var seq = 0
        let chars = Array(format)
        var i = 0
        while i < chars.count {
            if chars[i] == "%" {
                if i + 1 < chars.count, chars[i + 1] == "@" {
                    out += seq < values.count ? values[seq] : ""
                    seq += 1
                    i += 2
                    continue
                }
                var j = i + 1
                var num = 0
                while j < chars.count, let d = chars[j].wholeNumberValue { num = num * 10 + d; j += 1 }
                if j > i + 1, j + 1 < chars.count, chars[j] == "$", chars[j + 1] == "@" {
                    out += (num >= 1 && num <= values.count) ? values[num - 1] : ""
                    i = j + 2
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    /// « Partie A · Partie B » ou plusieurs lignes : chaque morceau est traduit séparément.
    private func composite(_ s: String) -> String? {
        for sep in ["\n", " · ", " — ", " › "] where s.contains(sep) {
            let parts = s.components(separatedBy: sep)
            var changed = false
            let out = parts.map { p -> String in
                if let v = lookup(p, depth: 0) { changed = true; return v }
                if let v = composite(p) { changed = true; return v }
                return p
            }
            if changed { return out.joined(separator: sep) }
        }
        return nil
    }

    func translate(_ s: String?) -> String? {
        guard let s = s else { return nil }
        return translate(s)
    }

    func translate(_ a: NSAttributedString?) -> NSAttributedString? {
        guard isActive, let a = a, a.length > 0 else { return a }
        let src = a.string
        let dst = translate(src)
        guard dst != src else { return a }
        // Attributs du premier caractère (les textes de l'app sont presque toujours uniformes)
        let attrs = a.attributes(at: 0, effectiveRange: nil)
        return NSAttributedString(string: dst, attributes: attrs)
    }
}

// MARK: - Branchement sur UIKit

enum LocalizationSwizzler {
    private static var installed = false

    static func installIfNeeded() {
        Localizer.shared.reloadLanguage()
        guard Localizer.shared.isActive, !installed else { return }
        installed = true

        swap(UILabel.self, #selector(setter: UILabel.text), #selector(UILabel.l10n_setText(_:)))
        swap(UILabel.self, #selector(setter: UILabel.attributedText), #selector(UILabel.l10n_setAttributedText(_:)))
        swap(UIButton.self, #selector(UIButton.setTitle(_:for:)), #selector(UIButton.l10n_setTitle(_:for:)))
        swap(UIBarButtonItem.self, #selector(setter: UIBarItem.title), #selector(UIBarItem.l10n_setTitle(_:)))
        swap(UITabBarItem.self, #selector(setter: UIBarItem.title), #selector(UIBarItem.l10n_setTitle(_:)))
        swap(UITabBar.self, #selector(UITabBar.setItems(_:animated:)), #selector(UITabBar.l10n_setItems(_:animated:)))
        swap(UINavigationItem.self, #selector(setter: UINavigationItem.title), #selector(UINavigationItem.l10n_setTitle(_:)))
        swap(UINavigationItem.self, #selector(setter: UINavigationItem.backButtonTitle), #selector(UINavigationItem.l10n_setBackButtonTitle(_:)))
        swap(UIViewController.self, #selector(setter: UIViewController.title), #selector(UIViewController.l10n_setTitle(_:)))
        swap(UITextField.self, #selector(setter: UITextField.placeholder), #selector(UITextField.l10n_setPlaceholder(_:)))
        swap(UISearchBar.self, #selector(setter: UISearchBar.placeholder), #selector(UISearchBar.l10n_setPlaceholder(_:)))
        swap(UISegmentedControl.self, #selector(UISegmentedControl.setTitle(_:forSegmentAt:)), #selector(UISegmentedControl.l10n_setTitle(_:forSegmentAt:)))
        swap(UISegmentedControl.self, #selector(UISegmentedControl.insertSegment(withTitle:at:animated:)), #selector(UISegmentedControl.l10n_insertSegment(withTitle:at:animated:)))
        swap(UISegmentedControl.self, #selector(UIView.didMoveToWindow), #selector(UISegmentedControl.l10n_didMoveToWindow))
        swap(UIAlertController.self, #selector(UIViewController.viewWillAppear(_:)), #selector(UIAlertController.l10n_viewWillAppear(_:)))

        swapClass(UIAlertAction.self, NSSelectorFromString("actionWithTitle:style:handler:"),
                  #selector(UIAlertAction.l10n_action(title:style:handler:)))
        swapClass(UIAction.self, NSSelectorFromString("actionWithTitle:image:identifier:handler:"),
                  #selector(UIAction.l10n_action(title:image:identifier:handler:)))
        swapClass(UIMenu.self, NSSelectorFromString("menuWithTitle:image:identifier:options:children:"),
                  #selector(UIMenu.l10n_menu(title:image:identifier:options:children:)))
        swapClass(UIContextualAction.self, NSSelectorFromString("contextualActionWithStyle:title:handler:"),
                  #selector(UIContextualAction.l10n_contextual(style:title:handler:)))
        installButtonConfiguration()
    }

    private static func swap(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let a0 = class_getInstanceMethod(cls, original),
              let b0 = class_getInstanceMethod(cls, replacement) else { return }
        // Les deux méthodes peuvent être héritées : on les rattache d'abord à la classe visée
        // (sinon l'échange toucherait aussi les classes sœurs).
        class_addMethod(cls, replacement, method_getImplementation(b0), method_getTypeEncoding(b0))
        guard let b = class_getInstanceMethod(cls, replacement) else { return }
        if class_addMethod(cls, original, method_getImplementation(b), method_getTypeEncoding(a0)) {
            class_replaceMethod(cls, replacement, method_getImplementation(a0), method_getTypeEncoding(a0))
        } else if let a = class_getInstanceMethod(cls, original) {
            method_exchangeImplementations(a, b)
        }
    }

    private static func swapClass(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let meta = object_getClass(cls),
              let a = class_getClassMethod(cls, original),
              let b = class_getClassMethod(cls, replacement) else { return }
        if class_addMethod(meta, original, method_getImplementation(b), method_getTypeEncoding(b)) {
            class_replaceMethod(meta, replacement, method_getImplementation(a), method_getTypeEncoding(a))
        } else {
            method_exchangeImplementations(a, b)
        }
    }

    /// `UIButton.Configuration` (titre / sous-titre) : remplacé via un bloc, sans dépendre du pont Swift.
    private static func installButtonConfiguration() {
        let sel = NSSelectorFromString("setConfiguration:")
        guard let m = class_getInstanceMethod(UIButton.self, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { button, cfg in
            var value = cfg
            if Localizer.shared.isActive, let obj = cfg as? NSObject, let copy = obj.copy() as? NSObject {
                if copy.responds(to: NSSelectorFromString("title")), let t = copy.value(forKey: "title") as? String {
                    let tt = Localizer.shared.translate(t)
                    if tt != t { copy.setValue(tt, forKey: "title") }
                }
                if copy.responds(to: NSSelectorFromString("subtitle")), let t = copy.value(forKey: "subtitle") as? String {
                    let tt = Localizer.shared.translate(t)
                    if tt != t { copy.setValue(tt, forKey: "subtitle") }
                }
                value = copy
            }
            original(button, sel, value)
        }
        method_setImplementation(m, imp_implementationWithBlock(block))
    }
}

extension UILabel {
    @objc func l10n_setText(_ t: String?) { l10n_setText(Localizer.shared.translate(t)) }
    @objc func l10n_setAttributedText(_ t: NSAttributedString?) { l10n_setAttributedText(Localizer.shared.translate(t)) }
}

extension UITabBar {
    @objc func l10n_setItems(_ items: [UITabBarItem]?, animated: Bool) {
        if Localizer.shared.isActive {
            for item in items ?? [] {
                if let t = item.title { let tt = Localizer.shared.translate(t); if tt != t { item.title = tt } }
            }
        }
        l10n_setItems(items, animated: animated)
    }
}

extension UIButton {
    @objc func l10n_setTitle(_ t: String?, for state: UIControl.State) { l10n_setTitle(Localizer.shared.translate(t), for: state) }
}

extension UIBarItem {
    @objc func l10n_setTitle(_ t: String?) { l10n_setTitle(Localizer.shared.translate(t)) }
}

extension UINavigationItem {
    @objc func l10n_setTitle(_ t: String?) { l10n_setTitle(Localizer.shared.translate(t)) }
    @objc func l10n_setBackButtonTitle(_ t: String?) { l10n_setBackButtonTitle(Localizer.shared.translate(t)) }
}

extension UIViewController {
    @objc func l10n_setTitle(_ t: String?) { l10n_setTitle(Localizer.shared.translate(t)) }
}

extension UITextField {
    @objc func l10n_setPlaceholder(_ t: String?) { l10n_setPlaceholder(Localizer.shared.translate(t)) }
}

extension UISearchBar {
    @objc func l10n_setPlaceholder(_ t: String?) { l10n_setPlaceholder(Localizer.shared.translate(t)) }
}

extension UISegmentedControl {
    @objc func l10n_setTitle(_ t: String?, forSegmentAt i: Int) { l10n_setTitle(Localizer.shared.translate(t), forSegmentAt: i) }
    @objc func l10n_insertSegment(withTitle t: String?, at i: Int, animated: Bool) {
        l10n_insertSegment(withTitle: Localizer.shared.translate(t), at: i, animated: animated)
    }
    @objc func l10n_didMoveToWindow() {
        l10n_didMoveToWindow()
        guard window != nil, Localizer.shared.isActive else { return }
        for i in 0..<numberOfSegments {
            if let t = titleForSegment(at: i) {
                let tt = Localizer.shared.translate(t)
                if tt != t { setTitle(tt, forSegmentAt: i) }
            }
        }
    }
}

extension UIAlertController {
    @objc func l10n_viewWillAppear(_ animated: Bool) {
        if Localizer.shared.isActive {
            if let t = title { let tt = Localizer.shared.translate(t); if tt != t { title = tt } }
            if let m = message { let mm = Localizer.shared.translate(m); if mm != m { message = mm } }
        }
        l10n_viewWillAppear(animated)
    }
}

extension UIAlertAction {
    @objc class func l10n_action(title: String?, style: UIAlertAction.Style, handler: ((UIAlertAction) -> Void)?) -> UIAlertAction {
        l10n_action(title: Localizer.shared.translate(title), style: style, handler: handler)
    }
}

extension UIAction {
    @objc class func l10n_action(title: String, image: UIImage?, identifier: UIAction.Identifier?,
                                 handler: @escaping UIActionHandler) -> UIAction {
        l10n_action(title: Localizer.shared.translate(title), image: image, identifier: identifier, handler: handler)
    }
}

extension UIMenu {
    @objc class func l10n_menu(title: String, image: UIImage?, identifier: UIMenu.Identifier?,
                               options: UIMenu.Options, children: [UIMenuElement]) -> UIMenu {
        l10n_menu(title: Localizer.shared.translate(title), image: image, identifier: identifier, options: options, children: children)
    }
}

extension UIContextualAction {
    @objc class func l10n_contextual(style: UIContextualAction.Style, title: String?,
                                     handler: @escaping UIContextualAction.Handler) -> UIContextualAction {
        l10n_contextual(style: style, title: Localizer.shared.translate(title), handler: handler)
    }
}

// MARK: - Titres des vidéos (option, via Internet)

final class TitleTranslator {
    static let shared = TitleTranslator()
    static let enabledKey = "translate_video_titles_v44"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    private let cache = NSCache<NSString, NSString>()
    private var inFlight: [String: [(String) -> Void]] = [:]
    private var session: URLSession = TitleTranslator.makeSession()

    private static func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.httpMaximumConnectionsPerHost = 4
        TorService.apply(to: c, route: .api)
        return URLSession(configuration: c)
    }

    private func rebuildSession() {
        let old = session
        session = TitleTranslator.makeSession()
        old.finishTasksAndInvalidate()
    }

    private init() {
        NotificationCenter.default.addObserver(forName: .torStateChanged, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildSession()
        }
    }

    /// Affiche le titre (traduit si disponible), puis le remplace par la traduction dès qu'elle arrive.
    func apply(_ original: String, to label: UILabel) {
        label.text = original
        guard Self.isEnabled, !original.isEmpty else { return }
        let lang = AppLanguage.stored.code
        let key = "\(lang)|\(original)" as NSString
        if let hit = cache.object(forKey: key) {
            label.text = hit as String
            return
        }
        translate(original, to: lang) { [weak label] translated in
            guard let label = label, label.text == original else { return }
            label.text = translated
        }
    }

    private func translate(_ text: String, to lang: String, completion: @escaping (String) -> Void) {
        let id = "\(lang)|\(text)"
        if inFlight[id] != nil { inFlight[id]?.append(completion); return }
        inFlight[id] = [completion]
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        comps.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: lang),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: String(text.prefix(400)))
        ]
        guard let url = comps.url else { return }
        session.dataTask(with: url) { [weak self] data, _, _ in
            var result = text
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
               let sentences = json.first as? [Any] {
                let joined = sentences.compactMap { ($0 as? [Any])?.first as? String }.joined()
                if !joined.isEmpty { result = joined }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.cache.setObject(result as NSString, forKey: id as NSString)
                let waiters = self.inFlight.removeValue(forKey: id) ?? []
                waiters.forEach { $0(result) }
            }
        }.resume()
    }
}

// MARK: - Données

enum LocalizationTables {
    /// Textes sources (français), un par ligne. Les tables ci-dessous suivent le même ordre.
    static let keys = #"""
\n%@ disponibles sur l'iPhone
  Membre  
  🏆 Primé  
 (non pris en charge)
 (recommandé)
 Touchez ✓ pour valider.
 · données réduites
 · par défaut
%@ Ko/s
%@ Mo
%@ Mo/s
%@ k vues
%@ M vues
%@ Mo
%@ Mo/s
%@ Go
%@ (tampon)
%@ abonnés
%@ affichées
%@ bloqué · glisse ↓ pour revenir à 1×
%@ bloqué · rappuie + glisse ↓ pour 1×
%@ bêta (%@)
%@ chiffres
%@ connexions
%@ en attente
%@ en cours
%@ en cours (%@)
%@ en pause
%@ enregistrement%@ · %@
%@ seront libérés.
%@ seront libérés. Action définitive.
%@ sur %@ chiffres saisis
%@ verrouillé · toucher pour annuler
%@ vidéo%@
%@ vidéo%@ dans la liste · ne touche pas aux vidéos hors ligne
%@ vidéo%@ disponible%@ sans connexion.
%@ vidéo%@ · %@ utilisés
%@ vidéos
%@ vidéos lues pendant l'enregistrement, dans l'ordre. Touchez une vidéo pour ouvrir sa fiche.
%@ vues
%@ · %@ — Compte › Mes enregistrements
%@ · délai dépassé
%@ · glisser ↓ pour verrouiller
%@ · nouvel essai dans %@ s
%@ · touchez pour mettre en pause
%@ élément%@ · %@ seront libérés.
%@ — touchez pour reprendre.
%@ — échec après %@ essais, touchez pour reprendre.
%@p · maintenir pour choisir la qualité
1 (désactivé)
1 Go (max)
1 caméra
100 % native iOS · 0 WebView
100 Mo
1× · vitesse normale
250 Mo
2× bloqué · rappuie + glisse ↓ pour 1×
2× · glisse ↓ pour bloquer
480p (Économie)
500 Mo
720p : bon compromis entre qualité et place (≈ 150–300 Mo pour 10 min).
Abonnements
Abonné à %@
Abonné ✓
Abonnés
Accueil
Accès refusé
Accès à la caméra refusé. Autorisez-le dans Réglages › calcul'ette › Appareil photo.
Activer ou couper le son
Additionner
Adresse e-mail du compte
Afficher l'aperçu
Afficher ou masquer le mot de passe
Ajout impossible
Ajout refusé par le serveur.
Ajoute l'image de la vidéo en cours dans l'enregistrement final.
Ajouter aux favoris
Ajouter à une playlist
Ajouté aux favoris
Ajouté aux vidéos enregistrées
Ajouté à « %@ »
Ajouté à « À regarder plus tard »
Alerte après le déverrouillage si le VPN est déconnecté
Alerter si le VPN se coupe
Annuler
Annuler le téléchargement
Aperçu : affiché
Aperçu : masqué
Aperçu de la caméra. Toucher pour agrandir, glisser pour déplacer.
Apparence
Après 1 minute
Après 5 minutes
Après une coupure, une erreur ou la fermeture de l'app, le téléchargement reprend là où il s'est arrêté.
Arrière
Arrêter l'enregistrement
Arrêter l'enregistrement caméra
Arrêter à la fin de la vidéo
Assemblage impossible
Astuce : maintenez le côté gauche ou droit de la vidéo pour passer en 2×, puis glissez vers le bas pour verrouiller.
Au moins %@ chiffres.
Aucun Shortie disponible pour le moment.
Aucun VPN actif
Aucun VPN externe actif (Mullvad, NordVPN, Proton…). Votre connexion n'est pas protégée.
Aucun abonnement trouvé sur votre compte.
Aucun contenu dans cette section.
Aucun enregistrement
Aucun enregistrement.
Aucun flux trouvé
Aucun profil trouvé.
Aucun résultat vidéo. Vérifiez la connexion ou changez de terme.
Aucun tunnel VPN détecté · touchez pour revérifier
Aucune connexion internet. Téléchargez des vidéos pour les regarder hors ligne.
Aucune donnée reçue
Aucune suggestion trouvée pour le moment.
Aucune tendance disponible pour le moment.
Aucune vidéo
Aucune vidéo dans cette playlist.
Aucune vidéo hors ligne
Aucune vidéo hors ligne.
Aucune vidéo lancée récemment.\nUne vidéo n'est ajoutée à l'historique que lorsque vous lancez sa lecture.
Aucune vidéo notée
Aucune vidéo notée pour cet enregistrement
Aucune vidéo trouvée pour ce profil.
Aussi dans cette vidéo · %@ compte%@
Auto (720p recommandé)
Automatique (selon la connexion)
Autoriser Face ID / Touch ID
Autorisez l'ajout de photos dans Réglages › calcul'ette › Photos.
Avancer de 1 min
Avancer de 10 s
Avant
Bandeau « Vous êtes hors ligne »
Barres rouges, « Reprendre » et « Continuer à regarder »
Bleu iOS
Bouton ou jeton d'abonnement introuvable pour ce profil.
Bouton 🎥 dans le lecteur
Cache d'images vidé.
Calcul du temps restant…
Caméra
Caméra %@ indisponible.
Caméra %@ introuvable.
Caméra arrière
Caméra avant
Caméra par défaut
Caméra pendant la lecture
Catégorie
Catégorie : %@
Catégories : %@
Ce membre est privé et n'accepte pas d'abonnements.
Cellulaire
Cet enregistrement a été fait sans vidéo identifiée.
Cet iPhone ne peut pas filmer avec les deux caméras en ce moment.
Changer de thème
Chaque vidéo MP4 est découpée en morceaux téléchargés en parallèle. Si le serveur refuse, l'app repasse seule à une connexion et réduit le nombre si le serveur sature. S'applique aux prochains téléchargements.
Chargement de la playlist…
Chargement de vos playlists…
Chargement des suggestions…
Chargement des tendances…
Chargement du profil complet…
Chargement…
Chaînes
Chiffre %@
Chiffrement des fichiers
Choisir un code
Cinq
Clair
Code actif · %@
Code actuel
Code d'accès
Code de vérification
Code incorrect. Réessayez.
Code invalide.
Comme un selfie
Compte
Compte connecté : %@\nVos vidéos enregistrées localement seront conservées.
Compte déconnecté.
Comptes
Confidentialité
Confirmer le code
Confirmez votre code actuel pour désactiver le verrouillage.
Connectez-vous avec l'adresse e-mail et le mot de passe de votre compte pour retrouver vos favoris, playlists, abonnements et historique.
Connectez-vous pour accéder à cette section.
Connectez-vous à votre compte dans l'onglet Compte pour vous abonner à %@.
Connectez-vous à votre compte pour vous abonner à %@.
Connecté
Connecté avec succès.
Connecté · %@
Connexion
Connexion en cours…
Connexion impossible à la caméra %@.
Connexion indisponible.\nVérifiez votre réseau et réessayez.
Connexion lente, le téléchargement continue…
Connexion perdue
Connexion requise
Connexions par vidéo
Conserve votre code d'accès et votre compte
Continuer
Continuer à regarder
Copier
Copier le lien
Couleur d'accentuation
Coupe le son par défaut à l'ouverture du lecteur
Créateur
Création impossible
Créer (Privée)
Créer (Publique)
Créez une playlist privée et ajoutez-y cette vidéo.
D'accord, on vous en montrera moins.
Dans cette vidéo · %@ compte%@
Dans le rendu final : %@
De nouveau en ligne
Demande confirmation avant de télécharger hors Wi-Fi
Deux
Disponible hors ligne
Disponible hors ligne ✓
Disponibles hors ligne
Disponibles hors ligne · sans VPN
Diviser
Données %@
Données mobiles
Durée %@
Durée min : %@ min
Durée minimale
Début
Début à %@
Déchiffrement de la vidéo.
Déchiffrement des deux caméras.
Déchiffrement et assemblage des deux caméras.
Décodage : %@
Déconnecté
Déjà disponible dans Compte › Vidéos hors ligne
Déjà disponible hors ligne
Démarre en 480p pour éviter les coupures
Démarre la vidéo dès l'ouverture du lecteur
Désabonné de %@
Désactivé
Désactivé : « Filmer » reste dans le menu (maintenir le centre)
Déverrouiller avec Face ID ou Touch ID
Déverrouiller l'application
Effacer la progression de lecture
Effacer la saisie
Effacer le dernier chiffre
Effet miroir (caméra avant)
En attente
En attente (lecture en cours)
En attente du réseau — reprise automatique
En attente du réseau…
En cours
En file d'attente
En pause pendant la lecture — reprise automatique
En pause · %@
Enregistrement du %@
Enregistrement en cours, %@
Enregistrement non sauvegardé
Enregistrement sauvegardé
Enregistrements supprimés.
Enregistrer
Enregistrer dans Photos
Enregistrer dans Photos ?
Enregistrer le son (micro)
Enregistré dans Photos
Entrez le code à 6 chiffres envoyé à %@.
Erreur
Erreur HTTP %@
Erreur de lecture du flux
Erreur réseau (%@)
Espace de stockage insuffisant pour filmer (moins de 500 Mo libres).
Espace de stockage insuffisant — libérez de la place puis touchez pour reprendre.
Exiger le code
Export impossible
Expression précédente
Favori
Favori impossible : %@
Favori ✓
Favoris
Fermer
Fiche
Fichier chiffré illisible
Fichier introuvable — touchez pour retélécharger.
Fichier téléchargé introuvable
Filaire
Filmer : %@
Filmer avec les deux caméras en même temps n'est pas pris en charge sur cet iPhone (iPhone XS / XR ou plus récent).
Filmer pendant la lecture
Filmer pendant la lecture — la caméra s'allume seulement maintenant
Filtres
Floute l'écran lorsque vous quittez l'application
Fluidifie le défilement des grilles
Flux vidéo indisponible.
Garder cette vitesse pour tous les Shorties
Gestes (lecteur et Shorties) : maintenez un côté de la vidéo → 2×. Sans lâcher, glissez vers le bas → 2× bloqué. Une fois bloqué, re-maintenir ne change rien ; re-maintenir puis glisser vers le bas → retour à 1×. Maintenez le centre → menu vitesse. Lecteur : double-tap à gauche/droite → −10 s / +10 s (cumulable), double-tap au centre → remplir l'écran. Shorties : glissez vers la gauche → profil du créateur.
HD : activé
HD : désactivé
HLS: aucun flux
Historique
Hors ligne
Hors ligne · aucune connexion nécessaire
Hors ligne · vos vidéos téléchargées
Huit
Identifiant de playlist invalide.
Identifiants invalides.
Image dans l'image (PiP)
Impossible d'ouvrir la caméra %@.
Impossible de charger ce profil.\nTirez vers le bas pour réessayer.
Impossible de charger les Shorties.\nVérifiez votre connexion.
Impossible de créer la playlist.
Impossible de joindre le serveur de connexion.
Impossible de récupérer le flux vidéo. %@
Inclure la vidéo regardée
Inclure la vidéo regardée : %@
Incrustation
Interrompu par iOS
Jeton de sécurité introuvable sur la page de connexion.
La caméra n'a pas pu démarrer.
La caméra s'allume seulement après ton choix.
La liste « Enregistrées » est déjà vide.
La requête d'authentification a échoué.
La vidéo en cours de lecture est ajoutée en direct à votre enregistrement (tout reste dans l'app). S'applique au prochain enregistrement.
La vidéo n'a pas pu être ajoutée.
La vidéo n'a pas pu être préparée.
La vidéo sera copiée dans la photothèque de l'iPhone : elle ne sera plus protégée par le verrouillage de calcul'ette.
La vidéo était trop courte ou la caméra a été interrompue.
Lancer les vidéos en sourdine
Le fichier de cette vidéo est introuvable.
Le fichier est découpé en morceaux téléchargés en même temps (comme Prism / IDM). Plus rapide quand le serveur limite chaque connexion.
Le fichier est introuvable.
Le mode connexion faible (Paramètres) force 480p.
Le serveur a refusé l'opération.
Le serveur a refusé le favori.
Le serveur refuse le téléchargement par morceaux
Lecture automatique
Lecture hors ligne impossible. %@
Lecture impossible
Lecture impossible. %@
Lecture vidéo
Les %@ vidéo%@ enregistrée%@ localement sur cet appareil seront retirées (vos favoris en ligne ne sont pas touchés).
Les deux
Les deux caméras
Les deux caméras : non pris en charge sur cet iPhone
Les deux codes ne correspondent pas. Recommencez.
Les mieux notées
Les options de lecture et d'affichage reviendront à leurs valeurs par défaut. Votre code d'accès et votre compte resteront intacts.
Les plus vus
Les téléchargements continuent normalement.
Les vidéos téléchargées se lisent sans connexion depuis Compte › Vidéos hors ligne. Elles restent dans l'app (invisibles dans Photos), chiffrées (AES-256) sous des noms neutres, et protégées par le verrouillage. Téléchargements intelligents : ils continuent en arrière-plan, reprennent seuls après une coupure ou si l'app est fermée, et laissent la priorité à la vidéo que vous regardez (un seul à la fois en priorité basse, ou en pause si la connexion est faible). Multi-connexions : chaque vidéo est téléchargée en plusieurs morceaux à la fois pour aller plus vite.
Libre
Libre · %@ chiffres
Libère %@
Libère la mémoire RAM et le cache disque
Lien copié
Lien d'abonnement indisponible pour ce profil.
Lien de playlist indisponible.
Lien expiré (HTTP %@)
Lien expiré, nouveau lien demandé
Lire
Lire depuis le début
Lire et filmer
Lire hors ligne
Lire la vidéo
Longueur du code
Longueur libre : de %@ à %@ chiffres, puis touchez ✓. À l'ouverture, il faudra aussi toucher ✓.
Masque même l'écran de saisie du code au lancement
Masquer dans le multitâche iOS
Masquer ou afficher l'aperçu
Mes enregistrements
Mes vidéos hors ligne
Mettre en pause
Micro refusé : la vidéo sera enregistrée sans le son.
Mieux notées
Miniatures recommandées · défilement infini
Mode connexion faible
Modifier le code d'accès
Modèles
Mon compte
Mot de passe
Multiplier
Ne rien changer
Neuf
Nom de la playlist
Non
Non connecté
Non pris en charge sur cet iPhone
Non, caméra seule
Note
Note min : %@
Note minimale
Nouveau lien
Nouveau lien…
Nouveautés du jour
Nouvelle
Nouvelle playlist
Ouverture…
Ouvrir Réglages
Ouvrir directement sur la Calculatrice
Ouvrir la fiche
Ouvrir la fiche de la vidéo
Ouvrir la vidéo
Ouvrir le profil de %@
Ouvrir les réglages VPN d'iOS
Page vidéo : %@.
Page vidéo indisponible.
Page vidéo ou jeton indisponible.
Par défaut
Paramètres
Partager
Partager…
Pas de connexion
Pas de connexion internet
Pas intéressé
Passer automatiquement au suivant
Pendant %@ vidéos
Pendant (ou juste avant) une vidéo, touchez le bouton 🎥 pour filmer avec la caméra avant, arrière ou les deux. La caméra ne s'allume que lorsque vous le demandez.
Pendant l'utilisation de l'app
Pendant une lecture
Pendant « %@ »
Pertinence
Petite fenêtre déplaçable pendant l'enregistrement
Playlist rapide du compte
Plus long
Plus longues
Plus ou moins
Plus récent
Plus vues
Populaires
Pour toi
Pourcentage
Privé
Profil de @%@
Progression de lecture effacée.
Propose vos vidéos téléchargées quand la connexion est perdue
Proposé sur l'écran de code uniquement
Proposée en premier dans le menu 🎥. La caméra ne s'allume que lorsque vous touchez « Filmer ».
Protéger l'ouverture de l'application
Pré-téléchargement
Pré-téléchargement (tampon)
Préchargement des miniatures
Préférences réinitialisées.
Préparation des connexions…
Préparation du téléchargement…
Préparation…
Prévenir en données mobiles
Publiée le %@
Qualité : %@p
Qualité : 480p (connexion faible)
Qualité : Auto
Qualité d'enregistrement
Qualité des Shorties
Qualité des téléchargements
Qualité du téléchargement
Qualité vidéo préférée
Quand vous lancez une vidéo, les téléchargements hors ligne laissent la priorité à la lecture puis reprennent seuls.
Quantité maximale de vidéo téléchargée à l'avance et gardée sur l'appareil. Plus c'est grand, moins il y a de coupures sur une connexion lente.
Quatre
Rafraîchir la session
Rafraîchir les Shorties
Ralenti pendant la lecture
Ralentir
Rang
Recadrage 16:9 des bandes noires
Recherche
Rechercher vidéos, stars, chaînes…
Recherches suggérées
Recommencer depuis le début
Reconnectez-vous à internet pour reprendre ce téléchargement.
Reculer de 10 s
Remplir l'écran
Renommer
Reprend chaque vidéo à la dernière position (bouton Recommencer)
Reprendre
Reprendre du début
Reprendre là où je me suis arrêté
Reprendre à %@
Reprise après fermeture de l'app…
Reprise automatique
Reprise à %@ · Recommencer
Reprise…
Retire les barres noires sur les miniatures 4:3
Retirer des favoris
Retiré des favoris
Retiré des vidéos enregistrées
Retour
Retours haptiques
Retélécharger
Revérifier
Rouge corail
Réaction
Récentes
Réessayer
Réglages
Réglages VPN
Réinitialiser
Réinitialiser les préférences
Réinitialiser les préférences ?
Réponse inattendue du serveur de connexion.
Réseau instable
Résultat
S'abonner
S'applique à une seule caméra. Avec les deux caméras : 720p maximum.
Saisie du code
Saisissez d'abord votre code actuel.
Saisissez un code de %@ chiffres. Il sera validé automatiquement.
Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.
Saisissez votre code pour ouvrir l'application.
Saisissez votre code puis touchez ✓.
Saisissez à nouveau vos %@ chiffres.
Saisissez à nouveau votre code puis touchez ✓.
Sauvegarde…
Se connecter
Se connecter à un compte
Se déconnecter
Se déconnecter ?
Se déconnecter du compte
Se désabonner
Se reconnecter
Segments pré-téléchargés (max %@)
Sept
Serveur : HTTP %@
Serveur occupé (HTTP %@)
Session et cookies synchronisés.
Session expirée — reconnectez-vous dans l'onglet Compte.
Sombre
Son coupé
Son du micro
Son du micro : activé
Son du micro : coupé
Sortie vidéo indisponible (caméra %@).
Soustraire
Stars et modèles
Suit le réglage de l'appareil
Supprimer
Supprimer cet enregistrement ?
Supprimer le téléchargement
Supprimer le téléchargement ?
Supprimer les vidéos enregistrées ?
Supprimer tous les enregistrements
Supprimer tous les enregistrements ?
Supprimer toutes les vidéos hors ligne
Supprimer toutes les vidéos hors ligne ?
Sur la fiche d'une vidéo, touchez « Télécharger hors ligne » (maintenez pour choisir la qualité). Dans les Shorties : maintenez le centre de l'écran › « Télécharger hors ligne ».\n\nLes vidéos téléchargées se lisent sans connexion.
Système
Tags : %@
Tampon vidéo vidé.
Tendances
Tendances du jour
Tester la Calculatrice leurre
Touchez la vidéo pour ouvrir sa fiche.
Touchez pour lire sans connexion · glissez vers la gauche pour supprimer · maintenez pour plus d'options.
Touchez pour mettre en pause
Touchez pour reprendre
Toujours en mode clair
Toujours en mode sombre
Tous
Tous les téléchargements sont suspendus pendant la lecture puis reprennent seuls.
Tout effacer
Tout mettre en pause
Tout reprendre
Tout supprimer
Toutes
Tri : %@
Trier par
Trois
Télécharge la suite de la vidéo à l'avance — idéal pour les connexions faibles
Téléchargement HLS impossible sur cet appareil.
Téléchargement annulé
Téléchargement déjà en cours
Téléchargement interrompu — touchez pour reprendre.
Téléchargement lancé · Compte › Vidéos hors ligne
Téléchargement lancé · retrouvez-le dans Compte › Vidéos hors ligne
Téléchargement supprimé
Téléchargements pendant une lecture
Téléchargement… %@
Télécharger
Télécharger hors ligne
Télécharger hors ligne (%@p)
Téléchargées · %@
URL d'authentification invalide.
URL de connexion invalide.
URL de favori invalide.
URL invalide
Un
Un seul téléchargement à la fois, en priorité basse, pendant la lecture.
Une seule connexion…
Uniquement les vidéos HD par défaut
Utilisez l'adresse e-mail de votre compte (et non le pseudo) pour vous connecter.
VPN connecté
VPN connecté ✓
VPN coupé
VPN déconnecté
VPN déconnecté · vidéos hors ligne disponibles
VPN externe
Validation à deux facteurs requise.
Valider
Valider le code
Verrouillage par code
Verrouillage par code désactivé.
Verrouiller maintenant
Veuillez donner un titre à la playlist.
Veuillez saisir l'adresse e-mail associée à votre compte (et non le pseudo).
Veuillez saisir le code reçu.
Veuillez saisir votre adresse e-mail et votre mot de passe.
Vider la liste « Enregistrées »
Vider le cache d'images
Vider le tampon vidéo
Vidéo
Vidéo ajoutée à la playlist
Vidéo d'origine
Vidéo en grand + caméra en vignette
Vidéo en incrustation
Vidéo hors ligne
Vidéo indisponible
Vidéo téléchargée
Vidéos
Vidéos d'origine
Vidéos du profil
Vidéos hors ligne
Vidéos hors ligne supprimées.
Vidéos hors ligne, enregistrements, miniatures et cache chiffrés (AES-256) avec une clé gardée dans le trousseau de cet iPhone. Noms de fichiers neutres : rien n'est lisible en fouillant les fichiers de l'app.
Vidéos locales supprimées.
Vidéos, stars, modèles, chaînes…
Violet
Virgule décimale
Vitesse
Vitesse de lecture
Vitesse et options
Voir
Voir la fiche
Voir la vidéo d'origine
Voir le profil
Voir les vidéos d'origine (%@)
Voir mes vidéos hors ligne
Vos vidéos enregistrées apparaîtront ici.\nConnectez-vous pour retrouver vos favoris du compte.
Vos vidéos enregistrées localement et votre code d'accès seront conservés.
Vos vidéos enregistrées localement seront conservées.
Votre VPN externe vient de se déconnecter. Votre connexion n'est plus protégée.
Votre connexion passe de nouveau par le VPN.
Vous n'êtes pas en Wi-Fi. Télécharger quand même ?
Vous n'êtes pas en Wi-Fi. Une vidéo en 720p pèse souvent 150 à 300 Mo. Télécharger quand même ?
Vous êtes hors ligne
Vous êtes hors ligne — vos vidéos téléchargées restent disponibles.
Vues
Vérification…
Vérifier à l'ouverture
Wi-Fi rapide : un seul téléchargement en priorité basse. Connexion faible, cellulaire ou vidéo qui charge : pause, reprise à la fin de la lecture.
Zéro
arrière
calcul du temps restant…
calcul'ette vérifie qu'un VPN externe est actif (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). La vérification se fait en arrière-plan dès l'ouverture, avant même le déverrouillage ; l'alerte s'affiche juste après le déverrouillage. Aucun message si le VPN est connecté.
chaînes
déjà
lecture en cours
reste %@ min
reste %@ min %@ s
reste %@ s
reste %@ h %@
reste plus d'un jour
vidéo
vidéos
À chaque ouverture
À la une
À propos
À regarder plus tard
Échec
Échec : %@
Échec de la connexion.
Échec de la vérification du code.
Échec du téléchargement
Échec flux
Échec — Réessayer
Écriture impossible (espace de stockage ?) — touchez pour reprendre.
Égal
Émeraude
État
État du VPN
État du compte
▶︎ %@ vidéos d'origine
▶︎ 1 vidéo d'origine
🔒 La caméra et le micro ne s'allument JAMAIS tout seuls : uniquement quand vous touchez 🎥 « Filmer » (avant ou pendant une vidéo). Une pastille rouge REC reste visible tant qu'ils sont actifs, et l'enregistrement s'arrête automatiquement si vous quittez la vidéo, si l'app passe en arrière-plan ou se verrouille. Les vidéos restent dans l'app, chiffrées, hors iCloud, jamais envoyées sur Internet ni ajoutées à Photos sans votre accord.
🔒 Privés : stockés uniquement dans l'app, chiffrés par iOS, jamais envoyés sur Internet ni ajoutés à Photos sans votre accord, et protégés par le verrouillage.
Langue de l'interface
Langue
Traduire les titres des vidéos
Les titres des vidéos sont traduits via Internet (Google Traduction). Le reste de l'interface est traduit localement, sans connexion.
Changer la langue
Appliquer
Langue appliquée.
Français
Système (%@)
L'interface est traduite localement (aucune connexion nécessaire). Seuls les titres des vidéos peuvent être traduits via Internet si l'option est activée.
Auto
Normal
Pause
Playlist
Playlists
Suggestions
Version
Top
Shorties
Shortie
Stars
Soutenir le projet
Me soutenir sur Ko-fi
Mon GitHub
Merci pour votre soutien ❤️
"""#

    static let values: [String: String] = [
        "en": #"""
\n%@ available on the iPhone
  Member  
  🏆 Award-winning  
 (not supported)
 (recommended)
 Tap ✓ to confirm.
 · reduced data
 · default
%@ KB/s
%@ MB
%@ MB/s
%@k views
%@M views
%@ MB
%@ MB/s
%@ GB
%@ (buffer)
%@ subscribers
%@ shown
%@ locked · swipe ↓ to return to 1×
%@ locked · press again + swipe ↓ for 1×
%@ beta (%@)
%@ digits
%@ connections
%@ waiting
%@ in progress
%@ in progress (%@)
%@ paused
%@ recording%@ · %@
%@ will be freed.
%@ will be freed. This cannot be undone.
%@ of %@ digits entered
%@ locked · tap to cancel
%@ video%@
%@ video%@ in the list · offline videos are not affected
%@ video%@ available without a connection.
%@ video%@ · %@ used
%@ videos
%@ videos played during the recording, in order. Tap a video to open its page.
%@ views
%@ · %@ — Account › My recordings
%@ · timed out
%@ · swipe ↓ to lock
%@ · retrying in %@ s
%@ · tap to pause
%@ item%@ · %@ will be freed.
%@ — tap to resume.
%@ — failed after %@ attempts, tap to resume.
%@p · hold to choose the quality
1 (off)
1 GB (max)
1 camera
100% native iOS · 0 WebView
100 MB
1× · normal speed
250 MB
2× locked · press again + swipe ↓ for 1×
2× · swipe ↓ to lock
480p (Data saver)
500 MB
720p: a good balance between quality and space (≈ 150–300 MB for 10 min).
Subscriptions
Subscribed to %@
Subscribed ✓
Subscribers
Home
Access denied
Camera access denied. Allow it in Settings › calcul'ette › Camera.
Turn sound on or off
Add
Account email address
Show preview
Show or hide the password
Couldn't add
The server refused to add it.
Adds the picture of the current video to the final recording.
Add to favorites
Add to a playlist
Added to favorites
Added to saved videos
Added to “%@”
Added to “Watch later”
Alert after unlocking if the VPN is disconnected
Alert if the VPN drops
Cancel
Cancel download
Preview: shown
Preview: hidden
Camera preview. Tap to enlarge, drag to move.
Appearance
After 1 minute
After 5 minutes
After a drop-out, an error or closing the app, the download resumes where it stopped.
Back
Stop recording
Stop camera recording
Stop at the end of the video
Couldn't assemble the file
Tip: hold the left or right side of the video for 2×, then swipe down to lock it.
At least %@ digits.
No Shorties available right now.
No active VPN
No external VPN active (Mullvad, NordVPN, Proton…). Your connection is not protected.
No subscriptions found on your account.
Nothing in this section.
No recordings
No recordings.
No stream found
No profile found.
No video results. Check your connection or try another term.
No VPN tunnel detected · tap to check again
No internet connection. Download videos to watch them offline.
No data received
No suggestions found right now.
No trends available right now.
No videos
No videos in this playlist.
No offline videos
No offline videos.
No recently played videos.\nA video is added to the history only when you start playing it.
No videos noted
No videos noted for this recording
No videos found for this profile.
Also in this video · %@ account%@
Auto (720p recommended)
Automatic (based on the connection)
Allow Face ID / Touch ID
Allow adding photos in Settings › calcul'ette › Photos.
Forward 1 min
Forward 10 s
Front
“You're offline” banner
Red bars, “Resume” and “Continue watching”
iOS Blue
Subscribe button or token not found for this profile.
🎥 button in the player
Image cache cleared.
Calculating time remaining…
Camera
%@ camera unavailable.
%@ camera not found.
Back camera
Front camera
Default camera
Camera during playback
Category
Category: %@
Categories: %@
This member is private and doesn't accept subscriptions.
Cellular
This recording was made without an identified video.
This iPhone can't film with both cameras right now.
Change theme
Each MP4 video is split into pieces downloaded in parallel. If the server refuses, the app switches back to one connection by itself and lowers the number if the server is saturated. Applies to the next downloads.
Loading playlist…
Loading your playlists…
Loading suggestions…
Loading trends…
Loading full profile…
Loading…
Channels
Digit %@
File encryption
Choose a code
Five
Light
Code on · %@
Current code
Passcode
Verification code
Wrong code. Try again.
Invalid code.
Like a selfie
Account
Signed-in account: %@\nYour locally saved videos will be kept.
Account signed out.
Accounts
Privacy
Confirm the code
Confirm your current code to turn off the lock.
Sign in with your account email and password to get back your favorites, playlists, subscriptions and history.
Sign in to access this section.
Sign in to your account in the Account tab to subscribe to %@.
Sign in to your account to subscribe to %@.
Connected
Signed in successfully.
Connected · %@
Sign in
Signing in…
Couldn't connect to the %@ camera.
Connection unavailable.\nCheck your network and try again.
Slow connection, the download continues…
Connection lost
Sign-in required
Connections per video
Keeps your passcode and your account
Continue
Continue watching
Copy
Copy link
Accent color
Mutes sound by default when the player opens
Creator
Couldn't create
Create (Private)
Create (Public)
Create a private playlist and add this video to it.
OK, we'll show you less of this.
In this video · %@ account%@
In the final video: %@
Back online
Asks for confirmation before downloading without Wi-Fi
Two
Available offline
Available offline ✓
Available offline
Available offline · no VPN
Divide
Data %@
Mobile data
Duration %@
Min. duration: %@ min
Minimum duration
Start
Start at %@
Decrypting the video.
Decrypting both cameras.
Decrypting and combining both cameras.
Decoding: %@
Disconnected
Already available in Account › Offline videos
Already available offline
Starts in 480p to avoid interruptions
Starts the video as soon as the player opens
Unsubscribed from %@
Off
Off: “Film” stays in the menu (hold the center)
Unlock with Face ID or Touch ID
Unlock the app
Clear playback progress
Clear entry
Delete the last digit
Mirror effect (front camera)
Waiting
Waiting (playback in progress)
Waiting for the network — will resume automatically
Waiting for the network…
In progress
Queued
Paused during playback — will resume automatically
Paused · %@
Recording of %@
Recording in progress, %@
Recording not saved
Recording saved
Recordings deleted.
Save
Save to Photos
Save to Photos?
Record sound (microphone)
Saved to Photos
Enter the 6-digit code sent to %@.
Error
HTTP error %@
Stream read error
Network error (%@)
Not enough storage to film (less than 500 MB free).
Not enough storage — free up space then tap to resume.
Require the code
Couldn't export
Previous expression
Favorite
Couldn't add favorite: %@
Favorite ✓
Favorites
Close
Details
Unreadable encrypted file
File not found — tap to download again.
Downloaded file not found
Wired
Film: %@
Filming with both cameras at once isn't supported on this iPhone (iPhone XS / XR or newer).
Film during playback
Film during playback — the camera turns on only now
Filters
Blurs the screen when you leave the app
Makes grid scrolling smoother
Video stream unavailable.
Keep this speed for all Shorties
Gestures (player and Shorties): hold one side of the video → 2×. Without letting go, swipe down → 2× locked. Once locked, holding again changes nothing; hold again then swipe down → back to 1×. Hold the center → speed menu. Player: double-tap left/right → −10 s / +10 s (adds up), double-tap the center → fill the screen. Shorties: swipe left → creator's profile.
HD: on
HD: off
HLS: no stream
History
Offline
Offline · no connection needed
Offline · your downloaded videos
Eight
Invalid playlist ID.
Invalid credentials.
Picture in Picture (PiP)
Couldn't open the %@ camera.
Couldn't load this profile.\nPull down to try again.
Couldn't load Shorties.\nCheck your connection.
Couldn't create the playlist.
Couldn't reach the sign-in server.
Couldn't get the video stream. %@
Include the watched video
Include the watched video: %@
Inset
Interrupted by iOS
Security token not found on the sign-in page.
The camera couldn't start.
The camera only turns on after you choose.
The “Saved” list is already empty.
The authentication request failed.
The video being played is added live to your recording (everything stays in the app). Applies to the next recording.
The video couldn't be added.
The video couldn't be prepared.
The video will be copied to the iPhone's photo library: it will no longer be protected by the calcul'ette lock.
The video was too short or the camera was interrupted.
Start videos muted
This video's file can't be found.
The file is split into pieces downloaded at the same time (like Prism / IDM). Faster when the server limits each connection.
The file can't be found.
Low-bandwidth mode (Settings) forces 480p.
The server refused the operation.
The server refused the favorite.
The server refuses piece-by-piece downloading
Autoplay
Offline playback failed. %@
Playback failed
Playback failed. %@
Video playback
The %@ video%@ saved locally on this device will be removed (your online favorites are not affected).
Both
Both cameras
Both cameras: not supported on this iPhone
The two codes don't match. Start again.
Top rated
Playback and display options will go back to their defaults. Your passcode and your account will stay intact.
Most viewed
Downloads continue normally.
Downloaded videos play without a connection from Account › Offline videos. They stay in the app (invisible in Photos), encrypted (AES-256) under neutral names, and protected by the lock. Smart downloads: they continue in the background, resume by themselves after a drop-out or if the app is closed, and give priority to the video you're watching (only one at a time at low priority, or paused if the connection is weak). Multi-connection: each video is downloaded in several pieces at once to go faster.
Free
Free · %@ digits
Frees %@
Frees RAM and disk cache
Link copied
Subscribe link unavailable for this profile.
Playlist link unavailable.
Link expired (HTTP %@)
Link expired, new link requested
Play
Play from the start
Play and film
Play offline
Play the video
Code length
Free length: from %@ to %@ digits, then tap ✓. When opening the app, you'll also need to tap ✓.
Hides even the code screen at launch
Hide in the iOS app switcher
Hide or show the preview
My recordings
My offline videos
Pause
Microphone denied: the video will be recorded without sound.
Top rated
Recommended thumbnails · infinite scrolling
Low-bandwidth mode
Change passcode
Models
My account
Password
Multiply
Change nothing
Nine
Playlist name
No
Not signed in
Not supported on this iPhone
No, camera only
Rating
Min. rating: %@
Minimum rating
New link
New link…
New today
New
New playlist
Opening…
Open Settings
Open directly on the Calculator
Open details
Open the video page
Open the video
Open %@'s profile
Open iOS VPN settings
Video page: %@.
Video page unavailable.
Video page or token unavailable.
Default
Settings
Share
Share…
No connection
No internet connection
Not interested
Autoplay next
For %@ videos
During (or just before) a video, tap the 🎥 button to film with the front, back or both cameras. The camera only turns on when you ask.
While using the app
During playback
During “%@”
Relevance
Small movable window while recording
Account quick playlist
Longest
Longest
Plus or minus
Newest
Most viewed
Popular
For you
Percent
Private
@%@'s profile
Playback progress cleared.
Suggests your downloaded videos when the connection is lost
Offered on the code screen only
Offered first in the 🎥 menu. The camera only turns on when you tap “Film”.
Protect opening the app
Pre-download
Pre-download (buffer)
Thumbnail preloading
Preferences reset.
Preparing connections…
Preparing download…
Preparing…
Warn on mobile data
Published on %@
Quality: %@p
Quality: 480p (weak connection)
Quality: Auto
Recording quality
Shorties quality
Download quality
Download quality
Preferred video quality
When you start a video, offline downloads give priority to playback and then resume by themselves.
Maximum amount of video downloaded in advance and kept on the device. The bigger it is, the fewer interruptions on a slow connection.
Four
Refresh session
Refresh Shorties
Slowed during playback
Slow down
Rank
16:9 crop of black bars
Search
Search videos, stars, channels…
Suggested searches
Start over from the beginning
Reconnect to the internet to resume this download.
Back 10 s
Fill the screen
Rename
Resumes each video at the last position (Start over button)
Resume
Resume from the start
Resume where I left off
Resume at %@
Resuming after the app was closed…
Automatic resume
Resuming at %@ · Start over
Resuming…
Removes black bars on 4:3 thumbnails
Remove from favorites
Removed from favorites
Removed from saved videos
Back
Haptic feedback
Download again
Check again
Coral red
Reaction
Recent
Try again
Settings
VPN settings
Reset
Reset preferences
Reset preferences?
Unexpected response from the sign-in server.
Unstable network
Result
Subscribe
Applies to a single camera. With both cameras: 720p maximum.
Code entry
First enter your current code.
Enter a %@-digit code. It will be confirmed automatically.
Enter a term or switch to “Accounts” to explore stars, models and channels.
Enter your code to open the app.
Enter your code then tap ✓.
Enter your %@ digits again.
Enter your code again then tap ✓.
Saving…
Sign in
Sign in to an account
Sign out
Sign out?
Sign out of the account
Unsubscribe
Sign in again
Pre-downloaded segments (max %@)
Seven
Server: HTTP %@
Server busy (HTTP %@)
Session and cookies synced.
Session expired — sign in again in the Account tab.
Dark
Sound off
Microphone sound
Microphone sound: on
Microphone sound: off
Video output unavailable (%@ camera).
Subtract
Stars and models
Follows the device setting
Delete
Delete this recording?
Delete download
Delete download?
Delete saved videos?
Delete all recordings
Delete all recordings?
Delete all offline videos
Delete all offline videos?
On a video's page, tap “Download offline” (hold to choose the quality). In Shorties: hold the center of the screen › “Download offline”.\n\nDownloaded videos play without a connection.
System
Tags: %@
Video buffer cleared.
Trending
Today's trends
Test the decoy Calculator
Tap the video to open its page.
Tap to play offline · swipe left to delete · hold for more options.
Tap to pause
Tap to resume
Always light mode
Always dark mode
All
All downloads are suspended during playback, then resume by themselves.
Clear all
Pause all
Resume all
Delete all
All
Sort: %@
Sort by
Three
Downloads the rest of the video in advance — ideal for weak connections
HLS download isn't possible on this device.
Download cancelled
Download already in progress
Download interrupted — tap to resume.
Download started · Account › Offline videos
Download started · find it in Account › Offline videos
Download deleted
Downloads during playback
Downloading… %@
Download
Download offline
Download offline (%@p)
Downloaded · %@
Invalid authentication URL.
Invalid sign-in URL.
Invalid favorite URL.
Invalid URL
One
Only one download at a time, at low priority, during playback.
Single connection…
HD videos only by default
Use your account email address (not your username) to sign in.
VPN connected
VPN connected ✓
VPN dropped
VPN disconnected
VPN disconnected · offline videos available
External VPN
Two-factor verification required.
Confirm
Confirm the code
Passcode lock
Passcode lock turned off.
Lock now
Please give the playlist a title.
Please enter the email address linked to your account (not your username).
Please enter the code you received.
Please enter your email address and password.
Empty the “Saved” list
Clear image cache
Clear video buffer
Video
Video added to the playlist
Original video
Large video + camera thumbnail
Video inset
Offline video
Video unavailable
Video downloaded
Videos
Original videos
Profile videos
Offline videos
Offline videos deleted.
Offline videos, recordings, thumbnails and cache encrypted (AES-256) with a key kept in this iPhone's keychain. Neutral file names: nothing is readable by browsing the app's files.
Local videos deleted.
Videos, stars, models, channels…
Purple
Decimal point
Speed
Playback speed
Speed and options
View
View details
View the original video
View profile
View the original videos (%@)
View my offline videos
Your saved videos will appear here.\nSign in to get back your account favorites.
Your locally saved videos and your passcode will be kept.
Your locally saved videos will be kept.
Your external VPN just disconnected. Your connection is no longer protected.
Your connection goes through the VPN again.
You're not on Wi-Fi. Download anyway?
You're not on Wi-Fi. A 720p video often weighs 150 to 300 MB. Download anyway?
You're offline
You're offline — your downloaded videos are still available.
Views
Checking…
Check at launch
Fast Wi-Fi: only one download at low priority. Weak connection, cellular or loading video: paused, resumed at the end of playback.
Zero
back
calculating time remaining…
calcul'ette checks that an external VPN is active (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). The check runs in the background as soon as the app opens, even before unlocking; the alert appears right after unlocking. No message if the VPN is connected.
channels
already
playing
%@ min left
%@ min %@ s left
%@ s left
%@ h %@ left
more than a day left
video
videos
Every time the app opens
Featured
About
Watch later
Failed
Failed: %@
Sign-in failed.
Code verification failed.
Download failed
Stream failed
Failed — Try again
Couldn't write (storage space?) — tap to resume.
Equals
Emerald
Status
VPN status
Account status
▶︎ %@ original videos
▶︎ 1 original video
🔒 The camera and microphone NEVER turn on by themselves: only when you tap 🎥 “Film” (before or during a video). A red REC dot stays visible while they're active, and recording stops automatically if you leave the video, if the app goes to the background or locks. Videos stay in the app, encrypted, out of iCloud, never sent over the Internet or added to Photos without your consent.
🔒 Private: stored only in the app, encrypted by iOS, never sent over the Internet or added to Photos without your consent, and protected by the lock.
Interface language
Language
Translate video titles
Video titles are translated over the Internet (Google Translate). The rest of the interface is translated locally, without a connection.
Change language
Apply
Language applied.
Français
System (%@)
The interface is translated locally (no connection needed). Only video titles can be translated over the Internet if the option is turned on.
Auto
Normal
Pause
Playlist
Playlists
Suggestions
Version
Top
Shorties
Shortie
Stars
Support the project
Support me on Ko-fi
My GitHub
Thank you for your support ❤️
"""#,
        "de": #"""
\n%@ verfügbar auf dem iPhone
  Mitglied  
  🏆 Preisgekrönt  
 (nicht unterstützt)
 (empfohlen)
 Tippen Sie zur Bestätigung auf ✓.
 · reduzierte Daten
 · Standard
%@ KB/s
%@ MB
%@ MB/s
%@k Aufrufe
%@M. Aufrufe
%@ MB
%@ MB/s
%@ GB
%@ (Puffer)
%@ Abonnenten
%@ angezeigt
%@ gesperrt · Wischen Sie mit ↓, um zu 1× zurückzukehren
%@ gesperrt · erneut drücken + 1× ↓ wischen
%@ Beta (%@)
%@ Ziffern
%@ Verbindungen
%@ wartet
%@ in Bearbeitung
%@ in Bearbeitung (%@)
%@ pausierte
%@ Aufnahme%@ · %@
%@ wird freigegeben.
%@ wird freigegeben. Dies kann nicht rückgängig gemacht werden.
%@ von %@ Ziffern eingegeben
%@ gesperrt · Zum Abbrechen tippen
%@Video%@
%@ Video%@ in der Liste · Offline-Videos sind nicht betroffen
%@Video%@ verfügbar%@ ohne Verbindung.
%@ Video%@ · %@ verwendet
%@ Videos
%@ Videos, die während der Aufnahme abgespielt wurden, in der Reihenfolge. Tippen Sie auf ein Video, um dessen Seite zu öffnen.
%@ Aufrufe
%@ · %@ – Konto › Meine Aufnahmen
%@ · Zeitüberschreitung
%@ · Wischen Sie zum Sperren mit ↓
%@ · Wiederholung in %@ s
%@ · Zum Anhalten tippen
%@ Artikel%@ · %@ wird freigegeben.
%@ – tippen Sie, um fortzufahren.
%@ – nach %@ Versuchen fehlgeschlagen, tippen Sie zum Fortfahren.
%@p · gedrückt halten, um die Qualität auszuwählen
1 (aus)
1 GB (maximal)
1 Kamera
100 % natives iOS · 0 WebView
100 MB
1× · normale Geschwindigkeit
250 MB
2× gesperrt · erneut drücken + 1× über ↓ streichen
2× · Wischen Sie zum Sperren mit ↓
480p (Datensparmodus)
500 MB
720p: ein gutes Gleichgewicht zwischen Qualität und Speicherplatz (≈ 150–300 MB für 10 Minuten).
Abonnements
Abonniert für %@
Abonniert ✓
Abonnenten
Startseite
Zugriff verweigert
Kamerazugriff verweigert. Erlauben Sie es in den Einstellungen › calcul'ette › Kamera.
Schalten Sie den Ton ein oder aus
Hinzufügen
E-Mail-Adresse des Kontos
Vorschau anzeigen
Passwort ein- oder ausblenden
Konnte nicht hinzugefügt werden
Der Server weigerte sich, es hinzuzufügen.
Fügt das Bild des aktuellen Videos zur endgültigen Aufnahme hinzu.
Zu Favoriten hinzufügen
Zu einer Playlist hinzufügen
Zu den Favoriten hinzugefügt
Zu den gespeicherten Videos hinzugefügt
Hinzugefügt zu „%@“
Zu „Später ansehen“ hinzugefügt
Warnung nach dem Entsperren, wenn die VPN-Verbindung getrennt wird
Benachrichtigen Sie, wenn das VPN ausfällt
Abbrechen
Download abbrechen
Vorschau: angezeigt
Vorschau: ausgeblendet
Kameravorschau. Zum Vergrößern tippen, zum Verschieben ziehen.
Aussehen
Nach 1 Minute
Nach 5 Minuten
Nach einem Abbruch, einem Fehler oder dem Schließen der App wird der Download dort fortgesetzt, wo er gestoppt wurde.
Rückkamera
Stoppen Sie die Aufnahme
Stoppen Sie die Kameraaufzeichnung
Stoppen Sie am Ende des Videos
Die Datei konnte nicht assembliert werden
Tipp: Halten Sie die linke oder rechte Seite des Videos 2x gedrückt und wischen Sie dann nach unten, um es zu sperren.
Mindestens %@ Ziffern.
Derzeit ist kein Shorties verfügbar.
Kein aktives VPN
Kein externes VPN aktiv (Mullvad, NordVPN, Proton…). Ihre Verbindung ist nicht geschützt.
Für Ihr Konto wurden keine Abonnements gefunden.
Nichts in diesem Abschnitt.
Keine Aufnahmen
Keine Aufnahmen.
Kein Stream gefunden
Kein Profil gefunden.
Keine Videoergebnisse. Überprüfen Sie Ihre Verbindung oder versuchen Sie es mit einem anderen Begriff.
Kein VPN-Tunnel erkannt · Tippen Sie, um die Überprüfung erneut durchzuführen
Keine Internetverbindung. Laden Sie Videos herunter, um sie offline anzusehen.
Keine Daten empfangen
Im Moment wurden keine Vorschläge gefunden.
Derzeit sind keine Trends verfügbar.
Keine Videos
Keine Videos in dieser Playlist.
Keine Offline-Videos
Keine Offline-Videos.
Keine kürzlich abgespielten Videos.\nEin Video wird dem Verlauf erst hinzugefügt, wenn Sie mit der Wiedergabe beginnen.
Keine Videos notiert
Für diese Aufnahme sind keine Videos vorhanden
Für dieses Profil wurden keine Videos gefunden.
Auch in diesem Video · %@Konto%@
Automatisch (720p empfohlen)
Automatisch (basierend auf der Verbindung)
Erlauben Face ID / Touch ID
Erlauben Sie das Hinzufügen von Fotos in den Einstellungen › calcul'ette › Fotos.
1 Minute vorwärts
10 s vorwärts
Frontkamera
„Du bist offline“-Banner
Rote Balken, „Fortsetzen“ und „Weiter ansehen“
iOS Blau
Für dieses Profil wurde weder die Schaltfläche „Abonnieren“ noch das Token gefunden.
🎥-Taste im Player
Bildcache geleert.
Verbleibende Zeit berechnen…
Kamera
%@ Kamera nicht verfügbar.
%@ Kamera nicht gefunden.
Rückkamera
Frontkamera
Standardkamera
Kamera während der Wiedergabe
Kategorie
Kategorie: %@
Kategorien: %@
Dieses Mitglied ist privat und akzeptiert keine Abonnements.
Mobilfunk
Diese Aufnahme wurde ohne identifiziertes Video erstellt.
Dieses iPhone kann derzeit nicht mit beiden Kameras filmen.
Thema ändern
Jedes MP4-Video wird in parallel heruntergeladene Teile aufgeteilt. Lehnt der Server ab, schaltet die App selbstständig auf eine Verbindung zurück und senkt die Anzahl, wenn der Server ausgelastet ist. Gilt für die nächsten Downloads.
Playlist wird geladen…
Deine Playlists werden geladen…
Vorschläge werden geladen…
Trends werden geladen…
Vollständiges Profil wird geladen…
Laden…
Kanäle
Ziffer %@
Dateiverschlüsselung
Wählen Sie einen Code
Fünf
Hell
Code auf · %@
Aktueller Code
Passcode
Bestätigungscode
Falscher Code. Versuchen Sie es erneut.
Ungültiger Code.
Wie ein Selfie
Konto
Angemeldetes Konto: %@\nIhre lokal gespeicherten Videos bleiben erhalten.
Konto abgemeldet.
Konten
Privatsphäre
Bestätigen Sie den Code
Bestätigen Sie Ihren aktuellen Code, um die Sperre zu deaktivieren.
Melden Sie sich mit der E-Mail-Adresse und dem Passwort Ihres Kontos an, um Ihre Favoriten, Playlists, Abonnements und Ihren Verlauf wiederherzustellen.
Melden Sie sich an, um auf diesen Abschnitt zuzugreifen.
Melden Sie sich auf der Registerkarte „Konto“ bei Ihrem Konto an, um %@ zu abonnieren.
Melden Sie sich bei Ihrem Konto an, um %@ zu abonnieren.
Verbunden
Erfolgreich angemeldet.
Verbunden · %@
Melden Sie sich an
Anmelden…
Es konnte keine Verbindung zur Kamera %@ hergestellt werden.
Verbindung nicht verfügbar.\nÜberprüfen Sie Ihr Netzwerk und versuchen Sie es erneut.
Langsame Verbindung, der Download wird fortgesetzt…
Verbindung verloren
Anmeldung erforderlich
Verbindungen pro Video
Behält Ihren Passcode und Ihr Konto
Weiter
Schauen Sie weiter
Kopieren
Link kopieren
Akzentfarbe
Schaltet den Ton standardmäßig stumm, wenn der Player geöffnet wird
Schöpfer
Konnte nicht erstellt werden
Erstellen (privat)
Erstellen (öffentlich)
Erstellen Sie eine private Playlist und fügen Sie dieses Video hinzu.
OK, wir zeigen Ihnen weniger davon.
In diesem Video · %@Konto%@
Im letzten Video: %@
Wieder online
Bittet vor dem Herunterladen ohne WLAN um Bestätigung
Zwei
Offline verfügbar
Offline verfügbar ✓
Offline verfügbar
Offline verfügbar · kein VPN
Teilen
Daten %@
Mobile Daten
Dauer %@
Min. Dauer: %@ Min
Mindestdauer
Starten
Beginnen Sie bei %@
Entschlüsseln des Videos.
Entschlüsselung beider Kameras.
Entschlüsseln und Kombinieren beider Kameras.
Dekodierung: %@
Nicht verbunden
Bereits verfügbar im Konto › Offline-Videos
Bereits offline verfügbar
Beginnt in 480p, um Unterbrechungen zu vermeiden
Startet das Video, sobald der Player geöffnet wird
Von %@ abgemeldet
Aus
Aus: „Film“ bleibt im Menü (mitte gedrückt halten)
Mit Face ID oder Touch ID entsperren
Entsperren Sie die App
Wiedergabefortschritt löschen
Eintrag löschen
Löschen Sie die letzte Ziffer
Spiegeleffekt (Frontkamera)
Warten
Warten (Wiedergabe läuft)
Warten auf das Netzwerk – wird automatisch fortgesetzt
Warten auf das Netzwerk…
In Bearbeitung
In der Warteschlange
Während der Wiedergabe angehalten – wird automatisch fortgesetzt
Angehalten · %@
Aufnahme von %@
Aufnahme läuft, %@
Aufnahme nicht gespeichert
Aufnahme gespeichert
Aufnahmen gelöscht.
Speichern
Unter Fotos speichern
In Fotos speichern?
Ton aufnehmen (Mikrofon)
Unter Fotos gespeichert
Geben Sie den 6-stelligen Code ein, der an %@ gesendet wurde.
Fehler
HTTP-Fehler %@
Stream-Lesefehler
Netzwerkfehler (%@)
Nicht genügend Speicherplatz zum Filmen (weniger als 500 MB frei).
Nicht genügend Speicherplatz – geben Sie Speicherplatz frei und tippen Sie dann auf, um fortzufahren.
Erfordern Sie den Code
Konnte nicht exportiert werden
Vorheriger Ausdruck
Favorit
Favorit konnte nicht hinzugefügt werden: %@
Favorit ✓
Favoriten
Schließen
Details
Unlesbare verschlüsselte Datei
Datei nicht gefunden – tippen Sie, um sie erneut herunterzuladen.
Heruntergeladene Datei nicht gefunden
Verkabelt
Film: %@
Das gleichzeitige Filmen mit beiden Kameras wird auf diesem iPhone (iPhone XS / XR oder neuer) nicht unterstützt.
Film während der Wiedergabe
Film während der Wiedergabe – die Kamera schaltet sich erst jetzt ein
Filter
Der Bildschirm wird unscharf, wenn Sie die App verlassen
Macht das Scrollen im Raster flüssiger
Videostream nicht verfügbar.
Behalten Sie diese Geschwindigkeit für alle bei Shorties
Gesten (Player und Shorties): Halten Sie eine Seite des Videos → 2×. Ohne loszulassen nach unten wischen → 2× gesperrt. Sobald die Sperre gesperrt ist, ändert sich durch erneutes Halten nichts. erneut gedrückt halten und dann nach unten wischen → zurück zu 1×. Halten Sie die Mitte gedrückt → Geschwindigkeitsmenü. Spieler: Doppeltippen Sie links/rechts → −10 s / +10 s (summiert sich), tippen Sie zweimal auf die Mitte → füllen Sie den Bildschirm aus. Shorties: nach links wischen → Profil des Erstellers.
HD: an
HD: aus
HLS: kein Stream
Verlauf
Offline
Offline · keine Verbindung erforderlich
Offline · Ihre heruntergeladenen Videos
Acht
Ungültige Playlist-ID.
Ungültige Anmeldeinformationen.
Bild in Bild (PiP)
Die Kamera %@ konnte nicht geöffnet werden.
Dieses Profil konnte nicht geladen werden.\nZiehen Sie nach unten, um es erneut zu versuchen.
Shorties konnte nicht geladen werden.\nÜberprüfen Sie Ihre Verbindung.
Die Playlist konnte nicht erstellt werden.
Der Anmeldeserver konnte nicht erreicht werden.
Der Videostream konnte nicht abgerufen werden. %@
Fügen Sie das angesehene Video hinzu
Fügen Sie das angesehene Video hinzu: %@
Einschub
Unterbrochen durch iOS
Sicherheitstoken wurde auf der Anmeldeseite nicht gefunden.
Die Kamera konnte nicht gestartet werden.
Die Kamera schaltet sich erst ein, nachdem Sie dies ausgewählt haben.
Die Liste „Gespeichert“ ist bereits leer.
Die Authentifizierungsanforderung ist fehlgeschlagen.
Das abgespielte Video wird live zu Ihrer Aufnahme hinzugefügt (alles bleibt in der App). Gilt für die nächste Aufnahme.
Das Video konnte nicht hinzugefügt werden.
Das Video konnte nicht vorbereitet werden.
Das Video wird in die Fotobibliothek des iPhones kopiert: Es ist nicht mehr durch die calcul'ette-Sperre geschützt.
Das Video war zu kurz oder die Kamera wurde unterbrochen.
Starten Sie Videos stummgeschaltet
Die Datei dieses Videos kann nicht gefunden werden.
Die Datei wird in Teile aufgeteilt, die gleichzeitig heruntergeladen werden (wie Prism/IDM). Schneller, wenn der Server jede Verbindung begrenzt.
Die Datei kann nicht gefunden werden.
Der Modus mit geringer Bandbreite (Einstellungen) erzwingt 480p.
Der Server hat den Vorgang abgelehnt.
Der Aufschläger lehnte den Favoriten ab.
Der Server verweigert das abschnittsweise Herunterladen
Autoplay
Die Offline-Wiedergabe ist fehlgeschlagen. %@
Die Wiedergabe ist fehlgeschlagen
Die Wiedergabe ist fehlgeschlagen. %@
Videowiedergabe
Das lokal auf diesem Gerät gespeicherte %@Video%@%@ wird entfernt (Ihre Online-Favoriten sind davon nicht betroffen).
Beides
Beide Kameras
Beide Kameras: werden auf diesem iPhone nicht unterstützt
Die beiden Codes stimmen nicht überein. Beginnen Sie erneut.
Bestbewertet
Die Wiedergabe- und Anzeigeoptionen werden auf ihre Standardeinstellungen zurückgesetzt. Ihr Passcode und Ihr Konto bleiben erhalten.
Am häufigsten angesehen
Die Downloads werden normal fortgesetzt.
Heruntergeladene Videos werden ohne Verbindung zum Konto abgespielt. › Offline-Videos. Sie bleiben in der App (in Fotos unsichtbar), unter neutralen Namen verschlüsselt (AES-256) und durch die Sperre geschützt. Intelligente Downloads: Sie laufen im Hintergrund weiter, werden nach einem Abbruch oder wenn die App geschlossen wird, von selbst fortgesetzt und geben dem Video, das Sie gerade ansehen, Vorrang (jeweils nur eines mit niedriger Priorität oder pausiert, wenn die Verbindung schwach ist). Mehrfachverbindung: Jedes Video wird in mehreren Teilen gleichzeitig heruntergeladen, um die Geschwindigkeit zu erhöhen.
Kostenlos
Frei · %@ Ziffern
Gibt %@ frei
Gibt RAM und Festplatten-Cache frei
Link kopiert
Der Abo-Link ist für dieses Profil nicht verfügbar.
Playlist-Link nicht verfügbar.
Link abgelaufen (HTTP %@)
Link abgelaufen, neuer Link angefordert
Spielen
Spielen Sie von Anfang an
Spielen und filmen
Offline spielen
Spielen Sie das Video ab
Codelänge
Freie Länge: von %@ bis %@ Ziffern, dann tippen Sie auf ✓. Beim Öffnen der App müssen Sie außerdem auf ✓ tippen.
Versteckt sogar den Codebildschirm beim Start
Im iOS-App-Umschalter ausblenden
Vorschau ein- oder ausblenden
Meine Aufnahmen
Meine Offline-Videos
Pause
Mikrofon verweigert: Das Video wird ohne Ton aufgenommen.
Bestbewertet
Empfohlene Miniaturansichten · Unendliches Scrollen
Modus mit geringer Bandbreite
Passcode ändern
Modelle
Mein Konto
Passwort
Multiplizieren
Ändere nichts
Neun
Name der Wiedergabeliste
Nein
Nicht angemeldet
Wird auf diesem iPhone nicht unterstützt
Nein, nur Kamera
Bewertung
Min. Bewertung: %@
Mindestbewertung
Neuer Link
Neuer Link…
Heute neu
Neu
Neue Playlist
Eröffnung…
Öffnen Sie Einstellungen
Direkt auf dem Rechner öffnen
Details öffnen
Öffnen Sie die Videoseite
Öffnen Sie das Video
Öffnen Sie das Profil von %@
Öffnen Sie die iOS-VPN-Einstellungen
Videoseite: %@.
Videoseite nicht verfügbar.
Videoseite oder Token nicht verfügbar.
Standard
Einstellungen
Teilen
Teilen…
Keine Verbindung
Keine Internetverbindung
Kein Interesse
Als nächstes Autoplay
Für %@ Videos
Tippen Sie während (oder kurz vor) eines Videos auf die Schaltfläche 🎥, um mit der Vorder-, Rück- oder beiden Kameras zu filmen. Die Kamera schaltet sich nur ein, wenn Sie danach fragen.
Während der Nutzung der App
Während der Wiedergabe
Während „%@“
Relevanz
Kleines bewegliches Fenster während der Aufnahme
Schnelle Playlist für Ihr Konto
Am längsten
Am längsten
Plus oder Minus
Neueste
Am häufigsten angesehen
Beliebt
Für dich
Prozent
Privat
@%@s Profil
Wiedergabefortschritt gelöscht.
Schlägt Ihre heruntergeladenen Videos vor, wenn die Verbindung unterbrochen wird
Wird nur auf dem Codebildschirm angeboten
Wird zuerst im 🎥-Menü angeboten. Die Kamera schaltet sich erst ein, wenn Sie auf „Film“ tippen.
Schützen Sie das Öffnen der App
Vorab herunterladen
Vorab-Download (Puffer)
Vorabladen von Miniaturansichten
Einstellungen zurückgesetzt.
Verbindungen vorbereiten…
Download wird vorbereitet…
Vorbereiten…
Warnung vor mobilen Daten
Veröffentlicht am %@
Qualität: %@S
Qualität: 480p (schwache Verbindung)
Qualität: Automatisch
Aufnahmequalität
Shorties Qualität
Download-Qualität
Download-Qualität
Bevorzugte Videoqualität
Wenn Sie ein Video starten, geben Offline-Downloads der Wiedergabe Vorrang und werden dann von selbst fortgesetzt.
Maximale Menge an Videos, die im Voraus heruntergeladen und auf dem Gerät gespeichert werden. Je größer es ist, desto weniger Unterbrechungen gibt es bei einer langsamen Verbindung.
Vier
Sitzung aktualisieren
Aktualisieren Shorties
Verlangsamt während der Wiedergabe
Machen Sie langsamer
Rang
16:9-Ausschnitt aus schwarzen Balken
Suchen
Suchen Sie nach Videos, Stars, Kanälen ...
Vorgeschlagene Suchanfragen
Beginnen Sie noch einmal von vorne
Stellen Sie erneut eine Verbindung zum Internet her, um den Download fortzusetzen.
10 s zurück
Füllen Sie den Bildschirm
Umbenennen
Setzt jedes Video an der letzten Position fort (Schaltfläche „Neu starten“)
Lebenslauf
Von Anfang an fortfahren
Machen Sie dort weiter, wo ich aufgehört habe
Fortsetzen bei %@
Wird fortgesetzt, nachdem die App geschlossen wurde…
Automatischer Lebenslauf
Fortsetzung bei %@ · Beginnen Sie von vorne
Fortsetzung...
Entfernt schwarze Balken auf 4:3-Miniaturansichten
Aus Favoriten entfernen
Aus den Favoriten entfernt
Aus gespeicherten Videos entfernt
Geh zurück
Haptisches Feedback
Nochmals herunterladen
Überprüfen Sie es noch einmal
Korallenrot
Reaktion
Neu
Versuchen Sie es erneut
Einstellungen
VPN-Einstellungen
Zurücksetzen
Einstellungen zurücksetzen
Einstellungen zurücksetzen?
Unerwartete Antwort vom Anmeldeserver.
Instabiles Netzwerk
Ergebnis
Abonnieren
Gilt für eine einzelne Kamera. Bei beiden Kameras: maximal 720p.
Code-Eingabe
Geben Sie zunächst Ihren aktuellen Code ein.
Geben Sie einen %@-stelligen Code ein. Es wird automatisch bestätigt.
Geben Sie einen Begriff ein oder wechseln Sie zu „Konten“, um Stars, Models und Kanäle zu erkunden.
Geben Sie Ihren Code ein, um die App zu öffnen.
Geben Sie Ihren Code ein und tippen Sie dann auf ✓.
Geben Sie Ihre %@-Ziffern erneut ein.
Geben Sie Ihren Code erneut ein und tippen Sie dann auf ✓.
Sparen…
Melden Sie sich an
Melden Sie sich bei einem Konto an
Abmelden
Abmelden?
Melden Sie sich vom Konto ab
Abmelden
Melden Sie sich erneut an
Vorab heruntergeladene Segmente (max. %@)
Sieben
Server: HTTP %@
Server ausgelastet (HTTP %@)
Sitzung und Cookies synchronisiert.
Sitzung abgelaufen – melden Sie sich auf der Registerkarte „Konto“ erneut an.
Dunkel
Ton aus
Mikrofonton
Mikrofonton: ein
Mikrofonton: aus
Videoausgabe nicht verfügbar (%@ Kamera).
Subtrahieren
Stars und Models
Folgt der Geräteeinstellung
Löschen
Diese Aufnahme löschen?
Download löschen
Download löschen?
Gespeicherte Videos löschen?
Alle Aufnahmen löschen
Alle Aufnahmen löschen?
Löschen Sie alle Offline-Videos
Alle Offline-Videos löschen?
Tippen Sie auf der Seite eines Videos auf „Offline herunterladen“ (halten Sie gedrückt, um die Qualität auszuwählen). In Shorties: Halten Sie die Mitte des Bildschirms gedrückt › „Offline herunterladen“.\n\nHeruntergeladene Videos werden ohne Verbindung abgespielt.
System
Schlagworte: %@
Videopuffer gelöscht.
Im Trend
Die aktuellen Trends
Testen Sie den Lockrechner
Tippen Sie auf das Video, um seine Seite zu öffnen.
Tippen Sie, um offline abzuspielen. Streichen Sie nach links, um zu löschen. Halten Sie die Taste gedrückt, um weitere Optionen anzuzeigen.
Zum Anhalten tippen
Tippen Sie, um fortzufahren
Immer Lichtmodus
Immer dunkler Modus
Alle
Alle Downloads werden während der Wiedergabe angehalten und dann von selbst fortgesetzt.
Alles löschen
Alles pausieren
Alles fortsetzen
Alles löschen
Alle
Sortieren: %@
Sortieren nach
Drei
Lädt den Rest des Videos im Voraus herunter – ideal für schwache Verbindungen
Der Download von HLS ist auf diesem Gerät nicht möglich.
Download abgebrochen
Download läuft bereits
Download unterbrochen – tippen Sie, um fortzufahren.
Download gestartet · Konto › Offline-Videos
Der Download wurde gestartet. Finden Sie ihn unter „Konto“ > „Offline-Videos“.
Download gelöscht
Downloads während der Wiedergabe
Herunterladen… %@
Herunterladen
Offline herunterladen
Offline herunterladen (%@p)
Heruntergeladen · %@
Ungültige Authentifizierungs-URL.
Ungültige Anmelde-URL.
Ungültige Lieblings-URL.
Ungültige URL
Eins
Während der Wiedergabe kann jeweils nur ein Download mit niedriger Priorität durchgeführt werden.
Einzelverbindung…
Standardmäßig nur HD-Videos
Verwenden Sie zum Anmelden die E-Mail-Adresse Ihres Kontos (nicht Ihren Benutzernamen).
VPN verbunden
VPN verbunden ✓
VPN wurde unterbrochen
VPN getrennt
VPN getrennt · Offline-Videos verfügbar
Externes VPN
Zwei-Faktor-Verifizierung erforderlich.
Bestätigen
Bestätigen Sie den Code
Passcode-Sperre
Passcode-Sperre deaktiviert.
Jetzt sperren
Bitte geben Sie der Playlist einen Titel.
Bitte geben Sie die mit Ihrem Konto verknüpfte E-Mail-Adresse ein (nicht Ihren Benutzernamen).
Bitte geben Sie den Code ein, den Sie erhalten haben.
Bitte geben Sie Ihre E-Mail-Adresse und Ihr Passwort ein.
Leeren Sie die Liste „Gespeichert“.
Bildcache löschen
Videopuffer löschen
Video
Video zur Playlist hinzugefügt
Originalvideo
Große Video- und Kamera-Miniaturansicht
Videoeinschub
Offline-Video
Video nicht verfügbar
Video heruntergeladen
Videos
Originalvideos
Profilvideos
Offline-Videos
Offline-Videos gelöscht.
Offline-Videos, Aufzeichnungen, Miniaturansichten und Cache verschlüsselt (AES-256) mit einem Schlüssel, der im Schlüsselbund dieses iPhones aufbewahrt wird. Neutrale Dateinamen: Beim Durchsuchen der Dateien der App ist nichts lesbar.
Lokale Videos gelöscht.
Videos, Stars, Models, Kanäle…
Lila
Dezimalpunkt
Geschwindigkeit
Wiedergabegeschwindigkeit
Geschwindigkeit und Optionen
Ansicht
Details anzeigen
Sehen Sie sich das Originalvideo an
Profil ansehen
Sehen Sie sich die Originalvideos an (%@)
Sehen Sie sich meine Offline-Videos an
Ihre gespeicherten Videos werden hier angezeigt.\nMelden Sie sich an, um Ihre Kontofavoriten wiederherzustellen.
Ihre lokal gespeicherten Videos und Ihr Passcode bleiben erhalten.
Ihre lokal gespeicherten Videos bleiben erhalten.
Ihr externes VPN wurde gerade getrennt. Ihre Verbindung ist nicht mehr geschützt.
Ihre Verbindung läuft wieder über das VPN.
Sie nutzen kein WLAN. Trotzdem herunterladen?
Sie nutzen kein WLAN. Ein 720p-Video wiegt oft 150 bis 300 MB. Trotzdem herunterladen?
Du bist offline
Sie sind offline – Ihre heruntergeladenen Videos sind weiterhin verfügbar.
Ansichten
Überprüfen…
Überprüfen Sie es beim Start
Schnelles WLAN: nur ein Download mit niedriger Priorität. Schwache Verbindung, Mobilfunk oder Video wird geladen: Angehalten, am Ende der Wiedergabe fortgesetzt.
Null
Rückkamera
Berechnen der verbleibenden Zeit…
calcul'ette prüft, ob ein externes VPN aktiv ist (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Die Prüfung läuft im Hintergrund ab, sobald die App geöffnet wird, also bereits vor dem Entsperren; Die Warnung erscheint direkt nach dem Entsperren. Keine Meldung, wenn das VPN verbunden ist.
Kanäle
schon
spielen
Noch %@ Min. übrig
Noch %@ Minuten, noch %@
%@ ist übrig
%@ Std. %@ übrig
mehr als ein Tag übrig
Video
Videos
Jedes Mal, wenn die App geöffnet wird
Hervorgehoben
Über
Später ansehen
Fehlgeschlagen
Fehlgeschlagen: %@
Die Anmeldung ist fehlgeschlagen.
Die Codeüberprüfung ist fehlgeschlagen.
Der Download ist fehlgeschlagen
Der Stream ist fehlgeschlagen
Fehlgeschlagen – Versuchen Sie es erneut
Konnte nicht schreiben (Speicherplatz?) – tippen Sie, um fortzufahren.
Gleich
Smaragd
Status
VPN-Status
Kontostatus
▶︎ %@ Originalvideos
▶︎ 1 Originalvideo
🔒 Die Kamera und das Mikrofon schalten sich NIEMALS von selbst ein: nur, wenn Sie auf 🎥 „Filmen“ tippen (vor oder während eines Videos). Ein roter REC-Punkt bleibt sichtbar, während sie aktiv sind, und die Aufnahme stoppt automatisch, wenn Sie das Video verlassen, wenn die App in den Hintergrund wechselt oder gesperrt wird. Videos bleiben in der App, verschlüsselt, außerhalb von iCloud, werden niemals ohne Ihre Zustimmung über das Internet gesendet oder zu Fotos hinzugefügt.
🔒 Privat: Nur in der App gespeichert, von iOS verschlüsselt, niemals ohne Ihre Zustimmung über das Internet gesendet oder zu Fotos hinzugefügt und durch die Sperre geschützt.
Schnittstellensprache
Sprache
Übersetzen Sie Videotitel
Videotitel werden über das Internet übersetzt (Google Translate). Der Rest der Schnittstelle wird lokal übersetzt, ohne Verbindung.
Sprache ändern
Bewerben
Angewendete Sprache.
Französisch
System (%@)
Die Schnittstelle wird lokal übersetzt (keine Verbindung erforderlich). Wenn die Option aktiviert ist, können nur Videotitel über das Internet übersetzt werden.
Automatisch
Normal
Pause
Wiedergabeliste
Wiedergabelisten
Vorschläge
Version
Top
Shorties
Shortie
Sterne
Projekt unterstützen
Unterstütze mich auf Ko-fi
Mein GitHub
Danke für deine Unterstützung ❤️
"""#,
        "es": #"""
\n%@ disponible en el iPhone
  Miembro  
  🏆 Premiado  
 (no compatible)
 (recomendado)
 Toque ✓ para confirmar.
 · datos reducidos
 · predeterminado
%@ KB/s
%@ MB
%@ MB/s
%@k vistas
%@M vistas
%@ MB
%@ MB/s
%@ GB
%@ (búfer)
%@ suscriptores
%@ mostrado
%@ bloqueado · desliza ↓ para volver a 1×
%@ bloqueado · presiona nuevamente + desliza ↓ por 1×
%@ beta (%@)
%@ dígitos
%@ conexiones
%@ esperando
%@ en progreso
%@ en curso (%@)
%@ en pausa
%@ grabación%@ · %@
%@ será liberado.
%@ será liberado. Esto no se puede deshacer.
%@ de %@ dígitos ingresados
%@ bloqueado · toca para cancelar
%@ vídeo%@
%@ vídeo%@ en la lista · los vídeos sin conexión no se ven afectados
%@ vídeo%@ disponible%@ sin conexión.
%@ vídeo%@ · %@ usado
%@ vídeos
%@ vídeos reproducidos durante la grabación, en orden. Toca un vídeo para abrir su página.
%@ vistas
%@ · %@ — Cuenta › Mis grabaciones
%@ · tiempo de espera agotado
%@ · desliza ↓ para bloquear
%@ · reintentando en %@ s
%@ · toque para pausar
Se liberará %@ elemento%@ · %@.
%@: toca para reanudar.
%@: falló después de %@ intentos, toca para reanudar.
%@p · mantén pulsado para elegir la calidad
1 (apagado)
1 GB (máx.)
1 cámara
iOS 100% nativo · 0 WebView
100 MB
1× · velocidad normal
250 MB
2× bloqueado · presione nuevamente + deslice ↓ para 1×
2× · desliza ↓ para bloquear
480p (ahorro de datos)
500 MB
720p: un buen equilibrio entre calidad y espacio (≈ 150-300 MB durante 10 min).
Suscripciones
Suscrito a %@
Suscrito ✓
Suscriptores
Inicio
Acceso denegado
Acceso a la cámara denegado. Permitirlo en Configuración › calcul'ette › Cámara.
Activar o desactivar el sonido
Añadir
Dirección de correo electrónico de la cuenta
Mostrar vista previa
Mostrar u ocultar la contraseña
No se pudo agregar
El servidor se negó a agregarlo.
Agrega la imagen del video actual a la grabación final.
Añadir a favoritos
Agregar a una lista de reproducción
Añadido a favoritos
Agregado a videos guardados
Agregado a "%@"
Agregado a "Ver más tarde"
Alerta después del desbloqueo si la VPN está desconectada
Alerta si la VPN se cae
Cancelar
Cancelar descarga
Vista previa: mostrado
Vista previa: oculta
Vista previa de la cámara. Toque para ampliar, arrastre para mover.
Apariencia
Después de 1 minuto
Después de 5 minutos
Después de una caída, un error o el cierre de la aplicación, la descarga se reanuda donde se detuvo.
Trasera
Dejar de grabar
Detener la grabación de la cámara
Deténgase al final del vídeo.
No se pudo ensamblar el archivo
Consejo: mantén presionado el lado izquierdo o derecho del video 2 veces y luego deslízalo hacia abajo para bloquearlo.
Al menos %@ dígitos.
No hay Shorties disponible en este momento.
Sin VPN activa
No hay ninguna VPN externa activa (Mullvad, NordVPN, Proton…). Tu conexión no está protegida.
No se encontraron suscripciones en su cuenta.
Nada en esta sección.
Sin grabaciones
Sin grabaciones.
No se encontró ninguna transmisión
No se encontró ningún perfil.
No hay resultados de vídeo. Comprueba tu conexión o prueba con otro término.
No se detectó ningún túnel VPN · toque para verificar nuevamente
Sin conexión a Internet. Descarga vídeos para verlos sin conexión.
No se recibieron datos
No se encontraron sugerencias en este momento.
No hay tendencias disponibles en este momento.
Sin vídeos
No hay vídeos en esta lista de reproducción.
Sin vídeos sin conexión
Sin vídeos sin conexión.
No hay vídeos reproducidos recientemente.\nUn video se agrega al historial solo cuando comienzas a reproducirlo.
No se han observado vídeos
No hay vídeos destacados para esta grabación.
No se encontraron vídeos para este perfil.
También en este vídeo · %@ cuenta%@
Automático (se recomienda 720p)
Automático (según la conexión)
Permitir Face ID / Touch ID
Permitir agregar fotos en Configuración › calcul'ette › Fotos.
Adelante 1 minuto
Adelante 10 s
Frontal
Banner "Estás desconectado"
Barras rojas, "Reanudar" y "Continuar viendo"
iOS azul
Botón o token de suscripción no encontrado para este perfil.
🎥 botón en el reproductor
Caché de imágenes borrado.
Calculando el tiempo restante...
Cámara
%@ cámara no disponible.
%@ cámara no encontrada.
Cámara trasera
Cámara frontal
Cámara predeterminada
Cámara durante la reproducción
Categoría
Categoría: %@
Categorías: %@
Este miembro es privado y no acepta suscripciones.
Celular
Esta grabación se realizó sin un video identificado.
Este iPhone no puede filmar con ambas cámaras en este momento.
Cambiar tema
Cada MP4 vídeo se divide en partes descargadas en paralelo. Si el servidor se niega, la aplicación vuelve a una conexión por sí sola y reduce el número si el servidor está saturado. Aplica para las próximas descargas.
Cargando lista de reproducción…
Cargando tus listas de reproducción…
Cargando sugerencias…
Cargando tendencias…
Cargando perfil completo…
Cargando…
Canales
Dígito %@
Cifrado de archivos
Elige un código
Cinco
Claro
Código en · %@
Código actual
Código de acceso
Código de verificación
Código incorrecto. Intentar otra vez.
Código no válido.
Como una selfie
Cuenta
Cuenta iniciada: %@\nSe conservarán sus videos guardados localmente.
Cuenta cerrada.
Cuentas
Privacidad
Confirma el código
Confirme su código actual para desactivar el bloqueo.
Inicie sesión con el correo electrónico y la contraseña de su cuenta para recuperar sus favoritos, listas de reproducción, suscripciones e historial.
Inicia sesión para acceder a esta sección.
Inicie sesión en su cuenta en la pestaña Cuenta para suscribirse a %@.
Inicie sesión en su cuenta para suscribirse a %@.
Conectado
Iniciaste sesión exitosamente.
Conectado · %@
Iniciar sesión
Iniciando sesión…
No se pudo conectar a la cámara %@.
Conexión no disponible.\nVerifique su red e inténtelo nuevamente.
Conexión lenta, la descarga continúa…
Conexión perdida
Es necesario iniciar sesión
Conexiones por video
Mantiene su contraseña y su cuenta
Continuar
Seguir viendo
Copiar
Copiar enlace
Color de acento
Silencia el sonido de forma predeterminada cuando se abre el reproductor.
Creador
No se pudo crear
Crear (Privado)
Crear (público)
Crea una lista de reproducción privada y agrégale este vídeo.
Bien, te mostraremos menos de esto.
En este vídeo · %@ cuenta%@
En el vídeo final: %@
De nuevo en línea
Pide confirmación antes de descargar sin Wi-Fi
Dos
Disponible sin conexión
Disponible sin conexión ✓
Disponible sin conexión
Disponible sin conexión · sin VPN
Dividir
Datos %@
Datos móviles
Duración %@
Mín. duración: %@ minutos
Duración mínima
Empezar
Empezar en %@
Descifrando el vídeo.
Descifrando ambas cámaras.
Descifrando y combinando ambas cámaras.
Decodificación: %@
Desconectado
Ya disponible en Cuenta › Vídeos sin conexión
Ya disponible sin conexión
Comienza en 480p para evitar interrupciones.
Comienza el vídeo tan pronto como se abre el reproductor.
Cancelar suscripción de %@
Apagado
Apagado: “Película” permanece en el menú (mantenga presionado el centro)
Desbloquear con Face ID o Touch ID
Desbloquear la aplicación
Borrar el progreso de la reproducción
Borrar entrada
Eliminar el último dígito
Efecto espejo (cámara frontal)
Esperando
Esperando (reproducción en curso)
Esperando la red: se reanudará automáticamente
Esperando la red...
En progreso
En cola
En pausa durante la reproducción: se reanudará automáticamente
En pausa · %@
Grabación de %@
Grabación en curso, %@
Grabación no guardada
Grabación guardada
Grabaciones eliminadas.
Guardar
Guardar en Fotos
¿Guardar en Fotos?
Grabar sonido (micrófono)
Guardado en fotos
Ingrese el código de 6 dígitos enviado a %@.
Error
Error HTTP %@
Error de lectura de secuencia
Error de red (%@)
No hay suficiente almacenamiento para filmar (menos de 500 MB libres).
No hay suficiente almacenamiento: libera espacio y luego toca para reanudar.
Requerir el código
No se pudo exportar
Expresión anterior
Favorito
No se pudo agregar favorito: %@
Favorito ✓
Favoritos
Cerrar
Detalles
Archivo cifrado ilegible
Archivo no encontrado: toque para descargar nuevamente.
Archivo descargado no encontrado
Cableado
Película: %@
No se admite filmar con ambas cámaras a la vez en este iPhone (iPhone XS/XR o posterior).
Película durante la reproducción
Película durante la reproducción: la cámara se enciende recién ahora
Filtros
La pantalla se vuelve borrosa al salir de la aplicación.
Hace que el desplazamiento por la cuadrícula sea más fluido
Transmisión de vídeo no disponible.
Mantenga esta velocidad para todos Shorties
Gestos (jugador y Shorties): mantén presionado un lado del video → 2×. Sin soltarte, desliza hacia abajo → 2× bloqueado. Una vez bloqueado, mantener presionado nuevamente no cambia nada; mantén presionado nuevamente y luego desliza hacia abajo → regresa a 1×. Mantenga presionado el menú central → velocidad. Reproductor: toque dos veces izquierda/derecha → −10 s / +10 s (suma), toque dos veces el centro → llene la pantalla. Shorties: desliza hacia la izquierda → perfil del creador.
HD: encendido
HD: apagado
HLS: sin transmisión
Historial
Sin conexión
Sin conexión · no se necesita conexión
Sin conexión · tus vídeos descargados
Ocho
ID de lista de reproducción no válido.
Credenciales no válidas.
Imagen en imagen (PiP)
No se pudo abrir la cámara %@.
No se pudo cargar este perfil.\nTire hacia abajo para intentarlo de nuevo.
No se pudo cargar Shorties.\nComprueba tu conexión.
No se pudo crear la lista de reproducción.
No se pudo acceder al servidor de inicio de sesión.
No se pudo obtener la transmisión del video. %@
Incluir el vídeo visto
Incluya el vídeo visto: %@
Recuadro
Interrumpido por iOS
Token de seguridad no encontrado en la página de inicio de sesión.
La cámara no pudo iniciarse.
La cámara solo se enciende después de que usted elija.
La lista "Guardados" ya está vacía.
La solicitud de autenticación falló.
El vídeo que se está reproduciendo se agrega en vivo a tu grabación (todo permanece en la aplicación). Se aplica a la siguiente grabación.
No se pudo agregar el video.
No se pudo preparar el vídeo.
El vídeo se copiará a la biblioteca de fotos del iPhone: ya no estará protegido por el bloqueo calcul'ette.
El vídeo fue demasiado corto o la cámara fue interrumpida.
Iniciar vídeos silenciados
No se puede encontrar el archivo de este vídeo.
El archivo se divide en partes descargadas al mismo tiempo (como Prism/IDM). Más rápido cuando el servidor limita cada conexión.
No se puede encontrar el archivo.
El modo de ancho de banda bajo (Configuración) fuerza 480p.
El servidor rechazó la operación.
El servidor rechazó el favorito.
El servidor rechaza la descarga pieza por pieza
Reproducción automática
La reproducción sin conexión falló. %@
Error de reproducción
La reproducción falló. %@
Reproducción de vídeo
El %@ vídeo%@ guardado%@ localmente en este dispositivo se eliminará (tus favoritos en línea no se verán afectados).
Ambos
Ambas cámaras
Ambas cámaras: no compatibles con este iPhone
Los dos códigos no coinciden. Empezar de nuevo.
Mejor valorados
Las opciones de reproducción y visualización volverán a sus valores predeterminados. Su contraseña y su cuenta permanecerán intactas.
Lo más visto
Las descargas continúan normalmente.
Los videos descargados se reproducen sin conexión desde Cuenta › Videos sin conexión. Permanecen en la aplicación (invisibles en Fotos), cifrados (AES-256) con nombres neutrales y protegidos por el candado. Descargas inteligentes: continúan en segundo plano, se reanudan solas después de una caída o si se cierra la aplicación y dan prioridad al vídeo que estás viendo (solo uno a la vez con prioridad baja, o en pausa si la conexión es débil). Multiconexión: cada vídeo se descarga en varios trozos a la vez para ir más rápido.
Gratis
Gratis · %@ dígitos
Libera %@
Libera RAM y caché de disco
Enlace copiado
El enlace de suscripción no está disponible para este perfil.
El enlace de la lista de reproducción no está disponible.
Enlace caducado (HTTP %@)
Enlace caducado, se solicita un nuevo enlace
Jugar
Juega desde el principio
Jugar y filmar
Juega sin conexión
Reproduce el vídeo
Longitud del código
Longitud libre: de %@ a %@ dígitos, luego toque ✓. Al abrir la aplicación, también deberás tocar ✓.
Oculta incluso la pantalla de código al iniciar
Ocultarse en el selector de aplicaciones de iOS
Ocultar o mostrar la vista previa
Mis grabaciones
Mis vídeos sin conexión
Pausa
Micrófono denegado: el vídeo se grabará sin sonido.
Mejor valorados
Miniaturas recomendadas · desplazamiento infinito
Modo de ancho de banda bajo
Cambiar contraseña
Modelos
Mi cuenta
Contraseña
Multiplicar
No cambiar nada
Nueve
Nombre de la lista de reproducción
No
No iniciado sesión
No es compatible con este iPhone
No, solo cámara
Calificación
Mín. calificación: %@
Calificación mínima
Nuevo enlace
Nuevo enlace…
Nuevo hoy
Nuevo
Nueva lista de reproducción
Abriendo…
Abrir configuración
Abrir directamente en la Calculadora
Abrir detalles
Abre la página del vídeo
Abre el vídeo
Abrir el perfil de %@
Abra la configuración de VPN de iOS
Página de vídeo: %@.
La página del vídeo no está disponible.
La página de vídeo o el token no están disponibles.
Predeterminado
Configuración
Compartir
Comparte…
Sin conexión
Sin conexión a internet
No interesado
Reproducción automática siguiente
Para %@ vídeos
Durante (o justo antes) un video, toque el botón 🎥 para filmar con la cámara frontal, trasera o ambas. La cámara solo se enciende cuando lo pides.
Mientras usa la aplicación
Durante la reproducción
Durante “%@”
Relevancia
Pequeña ventana móvil durante la grabación.
Lista de reproducción rápida de la cuenta
Más largo
Más largo
Más o menos
Lo más nuevo
Lo más visto
Populares
Para ti
Porcentaje
Privado
Perfil de @%@
Se borró el progreso de la reproducción.
Sugiere tus videos descargados cuando se pierde la conexión.
Ofrecido solo en la pantalla de código
Ofrecido primero en el menú 🎥. La cámara solo se enciende cuando tocas "Película".
Proteger la apertura de la aplicación
Predescarga
Descarga previa (búfer)
Precarga de miniaturas
Restablecer preferencias.
Preparando conexiones…
Preparando descarga…
Preparando…
Avisar sobre datos móviles
Publicado el %@
Calidad: %@p
Calidad: 480p (conexión débil)
Calidad: Automático
Calidad de grabación
Shorties calidad
Calidad de descarga
Calidad de descarga
Calidad de vídeo preferida
Cuando inicias un vídeo, las descargas sin conexión dan prioridad a la reproducción y luego se reanudan por sí solas.
Cantidad máxima de video descargado por adelantado y guardado en el dispositivo. Cuanto mayor sea, menos interrupciones habrá en una conexión lenta.
Cuatro
Actualizar sesión
Actualizar Shorties
Ralentizado durante la reproducción
Más despacio
Rango
Recorte 16:9 de barras negras
Buscar
Busca vídeos, estrellas, canales…
Búsquedas sugeridas
Empezar desde el principio
Vuelva a conectarse a Internet para reanudar esta descarga.
Atrás 10 s
Llena la pantalla
Cambiar nombre
Reanuda cada vídeo en la última posición (botón Comenzar de nuevo)
Currículum
Reanudar desde el principio
Continuar donde lo dejé
Reanudar en %@
Reanudando después de que se cerró la aplicación...
Currículum automático
Reanudar en %@ · Empezar de nuevo
Reanudando...
Elimina barras negras en miniaturas 4:3
Quitar de favoritos
Eliminado de favoritos
Eliminado de videos guardados
Volver
Retroalimentación háptica
Descargar de nuevo
Comprobar de nuevo
Rojo coral
Reacción
Reciente
Inténtalo de nuevo
Configuración
Configuración de VPN
Reiniciar
Restablecer preferencias
¿Restablecer preferencias?
Respuesta inesperada del servidor de inicio de sesión.
Red inestable
Resultado
Suscríbete
Aplica para una sola cámara. Con ambas cámaras: 720p máximo.
Entrada de código
Primero ingrese su código actual.
Ingrese un código de %@ dígitos. Se confirmará automáticamente.
Ingrese un término o cambie a "Cuentas" para explorar estrellas, modelos y canales.
Ingrese su código para abrir la aplicación.
Ingrese su código y luego toque ✓.
Ingrese sus %@ dígitos nuevamente.
Ingrese su código nuevamente y luego toque ✓.
Guardando…
Iniciar sesión
Iniciar sesión en una cuenta
Cerrar sesión
¿Cerrar sesión?
Cerrar sesión en la cuenta
Darse de baja
Iniciar sesión nuevamente
Segmentos predescargados (máx. %@)
Siete
Servidor: HTTP %@
Servidor ocupado (HTTP %@)
Sesión y cookies sincronizadas.
La sesión expiró: inicie sesión nuevamente en la pestaña Cuenta.
Oscuro
Sonido apagado
Sonido del micrófono
Sonido del micrófono: activado
Sonido del micrófono: apagado
Salida de vídeo no disponible (cámara %@).
Restar
Estrellas y modelos
Sigue la configuración del dispositivo
Eliminar
¿Eliminar esta grabación?
Eliminar descarga
¿Eliminar descarga?
¿Eliminar vídeos guardados?
Eliminar todas las grabaciones
¿Eliminar todas las grabaciones?
Eliminar todos los videos sin conexión
¿Eliminar todos los videos sin conexión?
En la página de un video, toque "Descargar sin conexión" (mantenga presionado para elegir la calidad). En Shorties: mantén presionado el centro de la pantalla › “Descargar sin conexión”.\n\nLos vídeos descargados se reproducen sin conexión.
Sistema
Etiquetas: %@
Búfer de vídeo borrado.
Tendencia
Las tendencias de hoy
Pruebe la calculadora del señuelo
Toca el vídeo para abrir su página.
Toque para jugar sin conexión · deslice hacia la izquierda para eliminar · mantenga presionado para ver más opciones.
Toca para pausar
Toca para reanudar
Modo siempre ligero
Modo siempre oscuro
Todos
Todas las descargas se suspenden durante la reproducción y luego se reanudan por sí solas.
Borrar todo
Pausar todo
Reanudar todo
Eliminar todo
Todos
Ordenar: %@
Ordenar por
Tres
Descarga el resto del vídeo por adelantado: ideal para conexiones débiles
La descarga de HLS no es posible en este dispositivo.
Descarga cancelada
Descarga ya en progreso
Descarga interrumpida: toque para reanudar.
Descarga iniciada · Cuenta › Vídeos sin conexión
Descarga iniciada · encuéntrala en Cuenta › Videos sin conexión
Descargar eliminado
Descargas durante la reproducción
Descargando... %@
Descargar
Descargar sin conexión
Descargar sin conexión (%@p)
Descargado · %@
URL de autenticación no válida.
URL de inicio de sesión no válida.
URL favorita no válida.
URL no válida
Uno
Sólo una descarga a la vez, con prioridad baja, durante la reproducción.
Conexión única…
Vídeos HD solo por defecto
Utilice la dirección de correo electrónico de su cuenta (no su nombre de usuario) para iniciar sesión.
VPN conectada
VPN conectada ✓
VPN caída
VPN desconectada
VPN desconectada · vídeos sin conexión disponibles
VPN externa
Se requiere verificación de dos factores.
Confirmar
Confirma el código
Bloqueo con contraseña
Bloqueo con contraseña desactivado.
Bloquear ahora
Por favor, dale un título a la lista de reproducción.
Ingrese la dirección de correo electrónico vinculada a su cuenta (no su nombre de usuario).
Por favor ingresa el código que recibiste.
Por favor ingrese su dirección de correo electrónico y contraseña.
Vaciar la lista "Guardados"
Borrar caché de imágenes
Borrar buffer de video
Vídeo
Vídeo añadido a la lista de reproducción.
Vídeo original
Video grande + miniatura de cámara
Inserto de video
Vídeo sin conexión
Vídeo no disponible
Vídeo descargado
Vídeos
Vídeos originales
Vídeos de perfil
Vídeos sin conexión
Vídeos sin conexión eliminados.
Vídeos, grabaciones, miniaturas y caché sin conexión cifrados (AES-256) con una clave guardada en el llavero de este iPhone. Nombres de archivos neutros: nada se puede leer al explorar los archivos de la aplicación.
Vídeos locales eliminados.
Vídeos, estrellas, modelos, canales…
Púrpura
Punto decimal
Velocidad
Velocidad de reproducción
Velocidad y opciones
Ver
Ver detalles
Ver el vídeo original
Ver perfil
Ver los vídeos originales (%@)
Ver mis videos sin conexión
Tus videos guardados aparecerán aquí.\nInicia sesión para recuperar los favoritos de tu cuenta.
Se conservarán sus videos guardados localmente y su contraseña.
Se conservarán sus videos guardados localmente.
Tu VPN externa acaba de desconectarse. Tu conexión ya no está protegida.
Tu conexión vuelve a pasar por la VPN.
No estás conectado a Wi-Fi. ¿Descargar de todos modos?
No estás conectado a Wi-Fi. Un vídeo de 720p suele pesar entre 150 y 300 MB. ¿Descargar de todos modos?
Estás desconectado
Estás desconectado: tus videos descargados todavía están disponibles.
Vistas
Comprobando…
Comprobar en el lanzamiento
Wi-Fi rápido: solo una descarga con prioridad baja. Conexión débil, celular o cargando video: pausado, reanudado al final de la reproducción.
Cero
trasera
calculando el tiempo restante...
calcul'ette comprueba que una VPN externa esté activa (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). La verificación se ejecuta en segundo plano tan pronto como se abre la aplicación, incluso antes de desbloquearla; la alerta aparece justo después del desbloqueo. No hay mensaje si la VPN está conectada.
canales
ya
jugando
Quedan %@ minutos
Quedan %@ minutos: %@ s
%@ queda
%@ queda %@
queda más de un día
vídeo
vídeos
Cada vez que se abre la aplicación
Destacado
Acerca de
Ver más tarde
Fallido
Error: %@
Error al iniciar sesión.
La verificación del código falló.
Descarga fallida
La transmisión falló
Error: inténtalo de nuevo
No se pudo escribir (¿espacio de almacenamiento?): toque para reanudar.
Igual
Esmeralda
Estado
Estado de VPN
Estado de la cuenta
▶︎ %@ vídeos originales
▶︎ 1 vídeo original
🔒 La cámara y el micrófono NUNCA se encienden solos: solo cuando tocas 🎥 “Película” (antes o durante un video). Un punto REC rojo permanece visible mientras están activos y la grabación se detiene automáticamente si abandonas el video, si la aplicación pasa a segundo plano o se bloquea. Los videos permanecen en la aplicación, cifrados, fuera de iCloud, nunca se envían a través de Internet ni se agregan a Fotos sin su consentimiento.
🔒 Privado: almacenado solo en la aplicación, cifrado por iOS, nunca enviado a través de Internet ni agregado a Fotos sin su consentimiento y protegido por candado.
Idioma de la interfaz
Idioma
Traducir títulos de vídeos
Los títulos de los vídeos se traducen a través de Internet (Google Translate). El resto de la interfaz se traduce localmente, sin conexión.
Cambiar idioma
Aplicar
Lenguaje aplicado.
Francés
Sistema (%@)
La interfaz se traduce localmente (no se necesita conexión). Sólo los títulos de los vídeos se pueden traducir a través de Internet si la opción está activada.
Automático
Normales
Pausa
Lista de reproducción
Listas de reproducción
Sugerencias
Versión
Arriba
Shorties
Shortie
Estrellas
Apoyar el proyecto
Apóyame en Ko-fi
Mi GitHub
Gracias por tu apoyo ❤️
"""#,
        "it": #"""
\n%@ disponibile su iPhone
  Membro  
  🏆 Pluripremiato  
 (non supportato)
 (consigliato)
 Tocca ✓ per confermare.
 · dati ridotti
 · predefinito
%@ KB/s
%@ MB
%@ MB/s
%@k visualizzazioni
%@M visualizzazioni
%@ MB
%@ MB/s
%@ GB
%@ (buffer)
%@ abbonati
%@ mostrato
%@ bloccato · scorrere ↓ per tornare a 1×
%@ bloccato · premere nuovamente + scorrere ↓ per 1×
%@ versione beta (%@)
%@ cifre
%@ connessioni
%@ in attesa
%@ in corso
%@ in corso (%@)
%@ in pausa
%@ registrazione%@ · %@
%@ verrà liberato.
%@ verrà liberato. Questa operazione non può essere annullata.
%@ di %@ cifre immesse
%@ bloccato · tocca per annullare
%@video%@
%@ video%@ nell'elenco · i video offline non sono interessati
%@ video%@ disponibile%@ senza connessione.
%@ video%@ · %@ utilizzato
%@ video
%@ video riprodotti durante la registrazione, in ordine. Tocca un video per aprire la relativa pagina.
%@ visualizzazioni
%@ · %@ — Account › Le mie registrazioni
%@ · scaduto
%@ · scorri ↓ per bloccare
%@ · nuovo tentativo tra %@ s
%@ · tocca per mettere in pausa
%@ elemento%@ · %@ verrà liberato.
%@: tocca per riprendere.
%@: errore dopo %@ tentativi, tocca per riprendere.
%@p · tieni premuto per scegliere la qualità
1 (spento)
1 GB (massimo)
1 fotocamera
iOS nativo al 100% · 0 WebView
100 MB
1× · velocità normale
250 MB
bloccato 2× · premere nuovamente + scorrere ↓ per 1×
2× · scorrere ↓ per bloccare
480p (risparmio dati)
500 MB
720p: un buon equilibrio tra qualità e spazio (≈ 150–300 MB per 10 minuti).
Abbonamenti
Iscritto a %@
Iscritto ✓
Abbonati
Home
Accesso negato
Accesso alla telecamera negato. Consentilo in Impostazioni › calcul'ette › Fotocamera.
Attiva o disattiva l'audio
Aggiungi
Indirizzo e-mail dell'account
Mostra anteprima
Mostra o nascondi la password
Impossibile aggiungere
Il server ha rifiutato di aggiungerlo.
Aggiunge l'immagine del video corrente alla registrazione finale.
Aggiungi ai preferiti
Aggiungi a una playlist
Aggiunto ai preferiti
Aggiunto ai video salvati
Aggiunto a "%@"
Aggiunto a “Guarda più tardi”
Avviso dopo lo sblocco se la VPN è disconnessa
Avvisa se la VPN cade
Annulla
Annulla il download
Anteprima: mostrata
Anteprima: nascosta
Anteprima della fotocamera. Tocca per ingrandire, trascina per spostare.
Aspetto
Dopo 1 minuto
Dopo 5 minuti
Dopo un abbandono, un errore o la chiusura dell'app, il download riprende dal punto in cui si era interrotto.
Posteriore
Interrompi la registrazione
Interrompe la registrazione della videocamera
Fermati alla fine del video
Impossibile assemblare il file
Suggerimento: tieni premuto il lato sinistro o destro del video per 2×, quindi scorri verso il basso per bloccarlo.
Almeno %@ cifre.
Nessun Shorties disponibile al momento.
Nessuna VPN attiva
Nessuna VPN esterna attiva (Mullvad, NordVPN, Proton…). La tua connessione non è protetta.
Nessun abbonamento trovato nel tuo account.
Niente in questa sezione.
Nessuna registrazione
Nessuna registrazione.
Nessun flusso trovato
Nessun profilo trovato.
Nessun risultato video. Controlla la connessione o prova un altro termine.
Nessun tunnel VPN rilevato · toccare per verificare nuovamente
Nessuna connessione Internet. Scarica video per guardarli offline.
Nessun dato ricevuto
Nessun suggerimento trovato in questo momento.
Nessuna tendenza disponibile al momento.
Nessun video
Nessun video in questa playlist.
Nessun video offline
Nessun video offline.
Nessun video riprodotto di recente.\nUn video viene aggiunto alla cronologia solo quando inizi a riprodurlo.
Nessun video annotato
Nessun video annotato per questa registrazione
Nessun video trovato per questo profilo.
Anche in questo video · %@ account%@
Automatico (consigliato 720p)
Automatico (in base alla connessione)
Consenti Face ID / Touch ID
Consenti l'aggiunta di foto in Impostazioni › calcul'ette › Foto.
Avanti 1 minuto
Avanti 10 secondi
Frontale
Banner "Sei offline".
Barre rosse, “Riprendi” e “Continua a guardare”
iOS Blu
Pulsante o token Iscriviti non trovato per questo profilo.
🎥 pulsante nel lettore
Cache delle immagini cancellata.
Calcolo del tempo rimanente…
Fotocamera
%@ fotocamera non disponibile.
%@ fotocamera non trovata.
Fotocamera posteriore
Fotocamera frontale
Fotocamera predefinita
Fotocamera durante la riproduzione
Categoria
Categoria: %@
Categorie: %@
Questo membro è privato e non accetta abbonamenti.
Cellulare
Questa registrazione è stata effettuata senza un video identificato.
Al momento questo iPhone non può filmare con entrambe le fotocamere.
Cambia tema
Ogni video MP4 è suddiviso in parti scaricate in parallelo. Se il server rifiuta, l'app torna da sola a una connessione e abbassa il numero se il server è saturo. Si applica ai prossimi download.
Caricamento playlist…
Caricamento delle tue playlist…
Caricamento suggerimenti…
Caricamento tendenze…
Caricamento profilo completo…
Caricamento…
Canali
Cifra %@
Crittografia dei file
Scegli un codice
Cinque
Chiaro
Codice su · %@
Codice attuale
Codice di accesso
Codice di verifica
Codice sbagliato. Riprova.
Codice non valido.
Come un selfie
Account
Account registrato: %@\nI tuoi video salvati localmente verranno conservati.
Account disconnesso.
Conti
Privacy
Conferma il codice
Conferma il tuo codice attuale per disattivare il blocco.
Accedi con l'e-mail e la password del tuo account per recuperare i tuoi preferiti, playlist, abbonamenti e cronologia.
Registrati per accedere a questa sezione.
Accedi al tuo account nella scheda Account per iscriverti a %@.
Accedi al tuo account per iscriverti a %@.
Connesso
Accesso effettuato con successo.
Connesso · %@
Accedi
Accesso…
Impossibile connettersi alla fotocamera %@.
Connessione non disponibile.\nControlla la tua rete e riprova.
Connessione lenta, il download continua...
Connessione persa
È richiesto l'accesso
Connessioni per video
Conserva il tuo passcode e il tuo account
Continua
Continua a guardare
Copia
Copia collegamento
Colore accento
Disattiva l'audio per impostazione predefinita all'apertura del lettore
Creatore
Impossibile creare
Crea (privato)
Crea (pubblico)
Crea una playlist privata e aggiungici questo video.
OK, ti mostreremo meno di questo.
In questo video · %@ account%@
Nel video finale: %@
Di nuovo in linea
Chiede conferma prima di scaricare senza Wi-Fi
Due
Disponibile offline
Disponibile offline ✓
Disponibile offline
Disponibile offline · nessuna VPN
Dividere
Dati %@
Dati mobili
Durata %@
Minimo durata: %@ min
Durata minima
Inizia
Inizia alle %@
Decifrare il video.
Decifrare entrambe le fotocamere.
Decifrare e combinare entrambe le fotocamere.
Decodifica: %@
Disconnesso
Già disponibile in Account › Video offline
Già disponibile offline
Inizia a 480p per evitare interruzioni
Avvia il video non appena si apre il lettore
Annullata l'iscrizione a %@
Spento
Spento: “Film” rimane nel menu (tieni premuto il centro)
Sblocca con Face ID o Touch ID
Sblocca l'app
Cancella l'avanzamento della riproduzione
Cancella immissione
Elimina l'ultima cifra
Effetto specchio (fotocamera frontale)
In attesa
In attesa (riproduzione in corso)
In attesa della rete: riprenderà automaticamente
In attesa della rete...
In corso
In coda
In pausa durante la riproduzione: riprenderà automaticamente
In pausa · %@
Registrazione di %@
Registrazione in corso, %@
Registrazione non salvata
Registrazione salvata
Registrazioni cancellate.
Salva
Salva in Foto
Salvare in Foto?
Registra l'audio (microfono)
Salvato in Foto
Inserisci il codice di 6 cifre inviato a %@.
Errore
Errore HTTP %@
Errore di lettura del flusso
Errore di rete (%@)
Spazio di archiviazione insufficiente per filmare (meno di 500 MB liberi).
Spazio di archiviazione insufficiente: libera spazio, quindi tocca per riprendere.
Richiedi il codice
Impossibile esportare
Espressione precedente
Preferito
Impossibile aggiungere preferito: %@
Preferito ✓
Preferiti
Chiudi
Dettagli
File crittografato illeggibile
File non trovato: tocca per scaricarlo di nuovo.
File scaricato non trovato
Cablato
Pellicola: %@
Le riprese con entrambe le fotocamere contemporaneamente non sono supportate su questo iPhone (iPhone XS/XR o successivo).
Film durante la riproduzione
Film durante la riproduzione: la fotocamera si accende solo adesso
Filtri
Sfoca lo schermo quando esci dall'app
Rende lo scorrimento della griglia più fluido
Flusso video non disponibile.
Mantieni questa velocità per tutti Shorties
Gesti (lettore e Shorties): tieni un lato del video → 2×. Senza lasciare andare, scorri verso il basso → 2× bloccato. Una volta bloccato, tenerlo premuto nuovamente non cambia nulla; tieni premuto di nuovo quindi scorri verso il basso → torna a 1×. Tieni premuto il tasto centrale → menu rapido. Giocatore: tocca due volte sinistra/destra → −10 s / +10 s (somma), tocca due volte il centro → riempi lo schermo. Shorties: scorri verso sinistra → profilo dell'autore.
HD: acceso
HD: spento
HLS: nessun flusso
Cronologia
Non in linea
Offline · nessuna connessione necessaria
Offline · i tuoi video scaricati
Otto
ID playlist non valido.
Credenziali non valide.
Immagine nell'immagine (PiP)
Impossibile aprire la fotocamera %@.
Impossibile caricare questo profilo.\nTirare verso il basso per riprovare.
Impossibile caricare Shorties.\nControlla la tua connessione.
Impossibile creare la playlist.
Impossibile raggiungere il server di accesso.
Impossibile ottenere lo streaming video. %@
Includi il video guardato
Includi il video guardato: %@
Inserto
Interrotto da iOS
Token di sicurezza non trovato nella pagina di accesso.
Impossibile avviare la fotocamera.
La fotocamera si accende solo dopo la tua scelta.
L'elenco "Salvati" è già vuoto.
La richiesta di autenticazione non è riuscita.
Il video riprodotto viene aggiunto in tempo reale alla tua registrazione (tutto rimane nell'app). Si applica alla registrazione successiva.
Impossibile aggiungere il video.
Non è stato possibile preparare il video.
Il video verrà copiato nella libreria foto dell'iPhone: non sarà più protetto dal blocco calcul'ette.
Il video era troppo breve o la telecamera era interrotta.
Avvia i video disattivati
Impossibile trovare il file di questo video.
Il file viene suddiviso in parti scaricate contemporaneamente (come Prism/IDM). Più veloce quando il server limita ogni connessione.
Impossibile trovare il file.
La modalità a larghezza di banda ridotta (Impostazioni) impone 480p.
Il server ha rifiutato l'operazione.
Il server ha rifiutato il preferito.
Il server rifiuta il download pezzo per pezzo
Riproduzione automatica
La riproduzione offline non è riuscita. %@
La riproduzione non è riuscita
La riproduzione non è riuscita. %@
Riproduzione video
Il %@ video%@ salvato%@ localmente su questo dispositivo verrà rimosso (i tuoi preferiti online non saranno interessati).
Entrambi
Entrambe le fotocamere
Entrambe le fotocamere: non supportate su questo iPhone
I due codici non corrispondono. Ricominciare.
I più votati
Le opzioni di riproduzione e visualizzazione torneranno ai valori predefiniti. Il tuo passcode e il tuo account rimarranno intatti.
I più visti
I download continuano normalmente.
I video scaricati vengono riprodotti senza connessione dall'Account › Video offline. Rimangono nell'app (invisibili in Foto), crittografati (AES-256) con nomi neutri e protetti dal lucchetto. Download intelligenti: continuano in background, riprendono da soli dopo un'interruzione o se l'app viene chiusa, e danno priorità al video che stai guardando (solo uno alla volta a bassa priorità, o in pausa se la connessione è debole). Connessione multipla: ogni video viene scaricato in più parti contemporaneamente per andare più veloce.
Gratuito
Libero · %@ cifre
Libera %@
Libera RAM e cache del disco
Collegamento copiato
Link di iscrizione non disponibile per questo profilo.
Collegamento alla playlist non disponibile.
Collegamento scaduto (HTTP %@)
Collegamento scaduto, nuovo collegamento richiesto
Gioca
Gioca dall'inizio
Gioca e filma
Gioca offline
Riproduci il video
Lunghezza del codice
Lunghezza libera: da %@ a %@ cifre, quindi toccare ✓. Quando apri l'app, dovrai anche toccare ✓.
Nasconde anche la schermata del codice al momento del lancio
Nasconditi nel commutatore dell'app iOS
Nascondi o mostra l'anteprima
Le mie registrazioni
I miei video offline
Pausa
Microfono negato: il video verrà registrato senza audio.
I più votati
Miniature consigliate · scorrimento infinito
Modalità a larghezza di banda ridotta
Cambia codice di accesso
Modelli
Il mio conto
Parola d'ordine
Moltiplicare
Non cambiare nulla
Nove
Nome della playlist
No
Non ho effettuato l'accesso
Non supportato su questo iPhone
No, solo fotocamera
Valutazione
Minimo valutazione: %@
Voto minimo
Nuovo collegamento
Nuovo collegamento...
Nuovo oggi
Nuovo
Nuova playlist
Apertura…
Apri Impostazioni
Apri direttamente sulla Calcolatrice
Apri i dettagli
Apri la pagina del video
Apri il filmato
Apri il profilo di %@
Apri le impostazioni VPN iOS
Pagina video: %@.
Pagina video non disponibile.
Pagina video o token non disponibile.
Predefinito
Impostazioni
Condividi
Condividi…
Nessuna connessione
Nessuna connessione Internet
Non interessato
Riproduzione automatica successiva
Per %@ video
Durante (o subito prima) un video, tocca il pulsante 🎥 per filmare con la fotocamera anteriore, posteriore o entrambe. La fotocamera si accende solo quando lo chiedi.
Durante l'utilizzo dell'app
Durante la riproduzione
Durante "%@"
Rilevanza
Piccola finestra mobile durante la registrazione
Playlist rapida dell'account
Il più lungo
Il più lungo
Più o meno
Più recente
I più visti
Popolare
Per te
Percentuale
Privato
Il profilo di @%@
L'avanzamento della riproduzione è stato cancellato.
Suggerisce i video scaricati quando la connessione viene persa
Offerto solo nella schermata del codice
Offerto per primo nel menù 🎥. La fotocamera si accende solo quando tocchi "Film".
Proteggi l'apertura dell'app
Pre-scaricamento
Pre-download (buffer)
Precaricamento delle miniature
Ripristino delle preferenze.
Preparazione delle connessioni…
Preparazione download…
Preparazione…
Avvisa sui dati mobili
Pubblicato il %@
Qualità: %@p
Qualità: 480p (connessione debole)
Qualità: automatica
Qualità di registrazione
Shorties qualità
Scarica la qualità
Scarica la qualità
Qualità video preferita
Quando avvii un video, i download offline danno la priorità alla riproduzione e poi riprendono da soli.
Quantità massima di video scaricata in anticipo e conservata sul dispositivo. Più è grande, minori saranno le interruzioni su una connessione lenta.
Quattro
Aggiorna sessione
Aggiorna Shorties
Rallentato durante la riproduzione
Rallenta
Rango
Ritaglio 16:9 di barre nere
Cerca
Cerca video, star, canali...
Ricerche suggerite
Ricominciare dall'inizio
Riconnettiti a Internet per riprendere il download.
Indietro di 10 secondi
Riempi lo schermo
Rinominare
Riprende ogni video dall'ultima posizione (pulsante Ricomincia)
Riprendi
Riprendere dall'inizio
Riprendi da dove avevo interrotto
Riprendi alle %@
Ripresa dopo la chiusura dell'app…
Riprendi automatico
Ripresa alle %@ · Ricomincia da capo
Riprendendo...
Rimuove le barre nere sulle miniature 4:3
Rimuovi dai preferiti
Rimosso dai preferiti
Rimosso dai video salvati
Torna indietro
Feedback tattile
Scarica di nuovo
Controlla di nuovo
Rosso corallo
Reazione
Recente
Riprova
Impostazioni
Impostazioni VPN
Ripristina
Reimposta le preferenze
Reimpostare le preferenze?
Risposta imprevista dal server di accesso.
Rete instabile
Risultato
Iscriviti
Si applica a una singola fotocamera. Con entrambe le fotocamere: massimo 720p.
Inserimento del codice
Per prima cosa inserisci il tuo codice attuale.
Inserisci un codice di %@ cifre. Verrà confermato automaticamente.
Inserisci un termine o passa a "Account" per esplorare star, modelli e canali.
Inserisci il tuo codice per aprire l'app.
Inserisci il tuo codice quindi tocca ✓.
Inserisci nuovamente le tue %@ cifre.
Inserisci nuovamente il codice, quindi tocca ✓.
Salvataggio…
Accedi
Accedi a un account
Esci
Uscire?
Esci dall'account
Annulla l'iscrizione
Accedi di nuovo
Segmenti pre-scaricati (max %@)
Sette
Server: HTTP %@
Server occupato (HTTP %@)
Sessione e cookie sincronizzati.
Sessione scaduta: accedi nuovamente nella scheda Account.
Scuro
Suono disattivato
Suono del microfono
Suono del microfono: attivo
Suono del microfono: spento
Uscita video non disponibile (%@ telecamera).
Sottrarre
Stelle e modelle
Segue l'impostazione del dispositivo
Elimina
Eliminare questa registrazione?
Elimina download
Eliminare il download?
Eliminare i video salvati?
Elimina tutte le registrazioni
Eliminare tutte le registrazioni?
Elimina tutti i video offline
Eliminare tutti i video offline?
Nella pagina di un video, tocca "Scarica offline" (tieni premuto per scegliere la qualità). In Shorties: tieni premuto il centro dello schermo › “Scarica offline”.\n\nI video scaricati vengono riprodotti senza connessione.
Sistema
Tag: %@
Buffer video cancellato.
Tendenza
Le tendenze di oggi
Prova il calcolatore dell'esca
Tocca il video per aprire la relativa pagina.
Tocca per giocare offline · scorri verso sinistra per eliminare · tieni premuto per ulteriori opzioni.
Tocca per mettere in pausa
Tocca per riprendere
Modalità sempre luminosa
Modalità sempre oscura
Tutto
Tutti i download vengono sospesi durante la riproduzione, quindi riprendono da soli.
Cancella tutto
Metti tutto in pausa
Riprendi tutto
Elimina tutto
Tutto
Ordina: %@
Ordina per
Tre
Scarica il resto del video in anticipo: ideale per connessioni deboli
Il download di HLS non è possibile su questo dispositivo.
Download annullato
Download già in corso
Download interrotto: tocca per riprendere.
Download avviato · Account › Video offline
Download avviato · lo trovi in Account › Video offline
Download eliminato
Download durante la riproduzione
Download in corso... %@
Scarica
Scarica offline
Scarica offline (%@p)
Scaricato · %@
URL di autenticazione non valido.
URL di accesso non valido.
URL preferito non valido.
URL non valido
Uno
Un solo download alla volta, a bassa priorità, durante la riproduzione.
Connessione singola...
Solo video HD per impostazione predefinita
Utilizza l'indirizzo email del tuo account (non il tuo nome utente) per accedere.
VPN connessa
VPN connessa ✓
VPN interrotta
VPN disconnessa
VPN disconnessa · video offline disponibili
VPN esterna
È richiesta la verifica a due fattori.
Conferma
Conferma il codice
Blocco con codice
Blocco con codice disattivato.
Blocca adesso
Dai un titolo alla playlist.
Inserisci l'indirizzo email collegato al tuo account (non il tuo nome utente).
Inserisci il codice che hai ricevuto.
Inserisci il tuo indirizzo email e la password.
Svuota l'elenco "Salvati".
Cancella la cache delle immagini
Cancella buffer video
Video
Video aggiunto alla playlist
Video originale
Video grande + miniatura della fotocamera
Inserto video
Video offline
Video non disponibile
Video scaricato
Video
Video originali
Video del profilo
Video offline
Video offline eliminati.
Video offline, registrazioni, miniature e cache crittografati (AES-256) con una chiave conservata nel portachiavi di questo iPhone. Nomi dei file neutri: nulla è leggibile sfogliando i file dell'app.
Video locali eliminati.
Video, star, modelle, canali...
Viola
Punto decimale
Velocità
Velocità di riproduzione
Velocità e opzioni
Visualizza
Visualizza i dettagli
Guarda il video originale
Visualizza profilo
Visualizza i video originali (%@)
Guarda i miei video offline
I tuoi video salvati verranno visualizzati qui.\nAccedi per ripristinare i preferiti del tuo account.
I tuoi video salvati localmente e il tuo passcode verranno conservati.
I tuoi video salvati localmente verranno conservati.
La tua VPN esterna si è appena disconnessa. La tua connessione non è più protetta.
La tua connessione passa nuovamente attraverso la VPN.
Non sei connesso al Wi-Fi. Scaricarlo comunque?
Non sei connesso al Wi-Fi. Un video a 720p pesa spesso dai 150 ai 300 MB. Scaricarlo comunque?
Sei offline
Sei offline: i video scaricati sono ancora disponibili.
Viste
Controllo…
Controllo al lancio
Wi-Fi veloce: solo un download a bassa priorità. Connessione debole, cellulare o caricamento video: messo in pausa, ripreso al termine della riproduzione.
Zero
posteriore
calcolo del tempo rimanente...
calcul'ette verifica che sia attiva una VPN esterna (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Il controllo viene eseguito in background non appena l'app si apre, anche prima dello sblocco; l'avviso appare subito dopo lo sblocco. Nessun messaggio se la VPN è connessa.
canali
già
giocando
%@ minuti rimasti
Mancano %@ minuti e %@
Restano %@
%@ h %@ rimaste
manca più di un giorno
video
video
Ogni volta che si apre l'app
In primo piano
Circa
Guarda più tardi
Fallito
Non riuscito: %@
Accesso non riuscito.
La verifica del codice non è riuscita.
Download non riuscito
Lo streaming non è riuscito
Non riuscito: riprova
Impossibile scrivere (spazio di archiviazione?): tocca per riprendere.
Uguali
Smeraldo
Stato
Stato della VPN
Stato dell'account
▶︎ %@ video originali
▶︎ 1 video originale
🔒 La fotocamera e il microfono non si accendono MAI da soli: solo quando tocchi 🎥 "Film" (prima o durante un video). Un punto REC rosso rimane visibile mentre sono attivi e la registrazione si interrompe automaticamente se esci dal video, se l'app va in background o si blocca. I video rimangono nell'app, crittografati, fuori da iCloud, mai inviati su Internet o aggiunti a Foto senza il tuo consenso.
🔒 Privato: archiviato solo nell'app, crittografato da iOS, mai inviato su Internet o aggiunto a Foto senza il tuo consenso e protetto dal blocco.
Linguaggio dell'interfaccia
Lingua
Traduci i titoli dei video
I titoli dei video vengono tradotti su Internet (Google Translate). Il resto dell'interfaccia è tradotto localmente, senza connessione.
Cambia lingua
Applicare
Lingua applicata.
Francese
Sistema (%@)
L'interfaccia è tradotta localmente (non è necessaria alcuna connessione). Solo i titoli video possono essere tradotti su Internet se l'opzione è attivata.
Automatico
Normale
Pausa
Playlist
Playlist
Suggerimenti
Versione
In alto
Shorties
Shortie
Stelle
Sostieni il progetto
Sostienimi su Ko-fi
Il mio GitHub
Grazie per il tuo supporto ❤️
"""#,
        "pt": #"""
\n%@ disponível no iPhone
  Membro  
  🏆 Premiado  
 (não suportado)
 (recomendado)
 Toque em ✓ para confirmar.
 · dados reduzidos
 · padrão
%@ KB/s
%@ MB
%@ MB/s
%@mil visualizações
%@M de visualizações
%@ MB
%@ MB/s
%@ GB
%@ (buffer)
%@ assinantes
%@ mostrado
%@ bloqueado · deslize ↓ para retornar a 1×
%@ bloqueado · pressione novamente + deslize ↓ por 1×
%@ beta (%@)
%@ dígitos
%@ conexões
%@ esperando
%@ em andamento
%@ em andamento (%@)
%@ pausado
%@ gravação%@ · %@
%@ será liberado.
%@ será liberado. Isto não pode ser desfeito.
%@ de %@ dígitos inseridos
%@ bloqueado · toque para cancelar
%@ vídeo%@
%@ vídeo%@ na lista · vídeos off-line não são afetados
%@ vídeo%@ disponível%@ sem conexão.
%@ vídeo%@ · %@ usado
%@ vídeos
%@ vídeos reproduzidos durante a gravação, em ordem. Toque em um vídeo para abrir sua página.
%@ visualizações
%@ · %@ — Conta › Minhas gravações
%@ · expirou
%@ · deslize ↓ para bloquear
%@ · tentando novamente em %@ s
%@ · toque para pausar
%@ item%@ · %@ será liberado.
%@ — toque para continuar.
%@ — falhou após %@ tentativas, toque para retomar.
%@p · segure para escolher a qualidade
1 (desligado)
1GB (máx.)
1 câmera
iOS 100% nativo · 0 WebView
100 MB
1× · velocidade normal
250 MB
2× bloqueado · pressione novamente + deslize ↓ por 1×
2× · deslize ↓ para bloquear
480p (economia de dados)
500 MB
720p: um bom equilíbrio entre qualidade e espaço (≈ 150–300 MB por 10 min).
Assinaturas
Inscrito em %@
Inscrito ✓
Assinantes
Início
Acesso negado
Acesso à câmera negado. Permita em Configurações › calcul'ette › Câmera.
Ativar ou desativar o som
Adicionar
Endereço de e-mail da conta
Mostrar visualização
Mostrar ou ocultar a senha
Não foi possível adicionar
O servidor se recusou a adicioná-lo.
Adiciona a imagem do vídeo atual à gravação final.
Adicionar aos favoritos
Adicionar a uma lista de reprodução
Adicionado aos favoritos
Adicionado aos vídeos salvos
Adicionado a “%@”
Adicionado a “Assistir mais tarde”
Alerta após desbloquear se a VPN estiver desconectada
Alertar se a VPN cair
Cancelar
Cancelar download
Visualização: mostrada
Visualização: oculta
Visualização da câmera. Toque para ampliar, arraste para mover.
Aparência
Depois de 1 minuto
Depois de 5 minutos
Após uma desistência, erro ou fechamento do aplicativo, o download é retomado de onde parou.
Traseira
Pare de gravar
Pare a gravação da câmera
Pare no final do vídeo
Não foi possível montar o arquivo
Dica: segure o lado esquerdo ou direito do vídeo por 2× e deslize para baixo para bloqueá-lo.
Pelo menos %@ dígitos.
Nenhum Shorties disponível no momento.
Nenhuma VPN ativa
Nenhuma VPN externa ativa (Mullvad, NordVPN, Proton…). Sua conexão não está protegida.
Nenhuma assinatura encontrada em sua conta.
Nada nesta seção.
Sem gravações
Sem gravações.
Nenhum fluxo encontrado
Nenhum perfil encontrado.
Nenhum resultado de vídeo. Verifique sua conexão ou tente outro termo.
Nenhum túnel VPN detectado · toque para verificar novamente
Sem conexão com a internet. Baixe vídeos para assisti-los offline.
Nenhum dado recebido
Nenhuma sugestão encontrada no momento.
Nenhuma tendência disponível no momento.
Nenhum vídeo
Não há vídeos nesta playlist.
Nenhum vídeo off-line
Sem vídeos off-line.
Nenhum vídeo reproduzido recentemente.\nUm vídeo é adicionado ao histórico somente quando você começa a reproduzi-lo.
Nenhum vídeo anotado
Nenhum vídeo anotado para esta gravação
Nenhum vídeo encontrado para este perfil.
Também neste vídeo · %@ conta%@
Automático (720p recomendado)
Automático (com base na conexão)
Permitir Face ID/Touch ID
Permitir adicionar fotos em Configurações › calcul'ette › Fotos.
Avançar 1 minuto
Avançar 10 s
Frontal
Banner “Você está off-line”
Barras vermelhas, “Retomar” e “Continuar assistindo”
iOS Azul
Botão de inscrição ou token não encontrado para este perfil.
🎥 botão no player
Cache de imagens limpo.
Calculando o tempo restante…
Câmera
%@ câmera indisponível.
%@ câmera não encontrada.
Câmera traseira
Câmera frontal
Câmera padrão
Câmera durante a reprodução
Categoria
Categoria: %@
Categorias: %@
Este membro é privado e não aceita assinaturas.
Celular
Esta gravação foi feita sem vídeo identificado.
Este iPhone não pode filmar com ambas as câmeras no momento.
Alterar tema
Cada vídeo MP4 é dividido em partes baixadas em paralelo. Se o servidor recusar, o aplicativo volta para uma conexão sozinho e diminui o número se o servidor estiver saturado. Aplica-se aos próximos downloads.
Carregando lista de reprodução…
Carregando suas playlists…
Carregando sugestões…
Carregando tendências…
Carregando perfil completo…
Carregando…
Canais
Dígito %@
Criptografia de arquivo
Escolha um código
Cinco
Claro
Código em · %@
Código atual
Senha
Código de verificação
Código errado. Tente novamente.
Código inválido.
Como uma selfie
Conta
Conta conectada: %@\nSeus vídeos salvos localmente serão mantidos.
Conta desconectada.
Contas
Privacidade
Confirme o código
Confirme seu código atual para desligar o bloqueio.
Faça login com o e-mail e a senha da sua conta para recuperar seus favoritos, playlists, assinaturas e histórico.
Faça login para acessar esta seção.
Faça login em sua conta na guia Conta para assinar %@.
Faça login em sua conta para assinar %@.
Conectado
Login realizado com sucesso.
Conectado · %@
Faça login
Fazendo login…
Não foi possível conectar-se à câmera %@.
Conexão indisponível.\nVerifique sua rede e tente novamente.
Conexão lenta, o download continua…
Conexão perdida
É necessário fazer login
Conexões por vídeo
Mantém sua senha e sua conta
Continuar
Continuar assistindo
Copiar
Copiar link
Cor de destaque
Silencia o som por padrão quando o player abre
Criador
Não foi possível criar
Criar (Privado)
Criar (Público)
Crie uma lista de reprodução privada e adicione este vídeo a ela.
OK, mostraremos menos disso.
Neste vídeo · %@ conta%@
No vídeo final: %@
De volta on-line
Pede confirmação antes de baixar sem Wi-Fi
Dois
Disponível off-line
Disponível off-line ✓
Disponível off-line
Disponível off-line · sem VPN
Dividir
Dados %@
Dados móveis
Duração %@
Min. duração: %@ min
Duração mínima
Começar
Comece em %@
Descriptografando o vídeo.
Descriptografando ambas as câmeras.
Descriptografando e combinando ambas as câmeras.
Decodificação: %@
Desconectado
Já disponível em Conta › Vídeos off-line
Já disponível off-line
Começa em 480p para evitar interrupções
Inicia o vídeo assim que o player abre
Inscrição cancelada em %@
Desligado
Desligado: “Filme” permanece no menu (mantenha pressionado o centro)
Desbloqueie com Face ID ou Touch ID
Desbloqueie o aplicativo
Apagar o progresso da reprodução
Limpar entrada
Exclua o último dígito
Efeito espelho (câmera frontal)
Esperando
Aguardando (reprodução em andamento)
Aguardando a rede — será retomado automaticamente
Esperando pela rede…
Em andamento
Na fila
Pausado durante a reprodução — será retomado automaticamente
Pausado · %@
Gravação de %@
Gravação em andamento, %@
Gravação não salva
Gravação salva
Gravações excluídas.
Salvar
Salvar em fotos
Salvar em fotos?
Gravar som (microfone)
Salvo em fotos
Insira o código de 6 dígitos enviado para %@.
Erro
Erro HTTP %@
Erro de leitura de fluxo
Erro de rede (%@)
Armazenamento insuficiente para filmar (menos de 500 MB livres).
Armazenamento insuficiente – libere espaço e toque para retomar.
Exigir o código
Não foi possível exportar
Expressão anterior
Favorito
Não foi possível adicionar favorito: %@
Favorito ✓
Favoritos
Fechar
Detalhes
Arquivo criptografado ilegível
Arquivo não encontrado — toque para baixar novamente.
Arquivo baixado não encontrado
Com fio
Filme: %@
Filmar com as duas câmeras ao mesmo tempo não é compatível com este iPhone (iPhone XS/XR ou mais recente).
Filme durante a reprodução
Filme durante a reprodução — a câmera só liga agora
Filtros
Desfoca a tela quando você sai do aplicativo
Torna a rolagem da grade mais suave
Stream de vídeo indisponível.
Mantenha esta velocidade para todos Shorties
Gestos (player e Shorties): segure um lado do vídeo → 2×. Sem soltar, deslize para baixo → 2× bloqueado. Uma vez bloqueado, segurar novamente não muda nada; segure novamente e deslize para baixo → de volta para 1×. Segure o centro → menu rápido. Jogador: toque duas vezes para a esquerda/direita → −10 s / +10 s (soma), toque duas vezes no centro → preencha a tela. Shorties: deslize para a esquerda → perfil do criador.
Alta definição: ativado
HD: desligado
HLS: sem transmissão
Histórico
Off-line
Off-line · sem necessidade de conexão
Off-line · seus vídeos baixados
Oito
ID da lista de reprodução inválido.
Credenciais inválidas.
Imagem em imagem (PiP)
Não foi possível abrir a câmera %@.
Não foi possível carregar este perfil.\nPuxe para baixo para tentar novamente.
Não foi possível carregar Shorties.\nVerifique sua conexão.
Não foi possível criar a lista de reprodução.
Não foi possível acessar o servidor de login.
Não foi possível obter o stream de vídeo. %@
Incluir o vídeo assistido
Incluir o vídeo assistido: %@
Inserção
Interrompido pelo iOS
Token de segurança não encontrado na página de login.
A câmera não pôde iniciar.
A câmera só liga depois que você escolhe.
A lista “Salvos” já está vazia.
A solicitação de autenticação falhou.
O vídeo reproduzido é adicionado ao vivo à sua gravação (tudo permanece no aplicativo). Aplica-se à próxima gravação.
Não foi possível adicionar o vídeo.
O vídeo não pôde ser preparado.
O vídeo será copiado para a biblioteca de fotos do iPhone: não estará mais protegido pelo bloqueio calcul'ette.
O vídeo era muito curto ou a câmera foi interrompida.
Iniciar vídeos silenciados
O arquivo deste vídeo não foi encontrado.
O arquivo é dividido em partes baixadas ao mesmo tempo (como Prism/IDM). Mais rápido quando o servidor limita cada conexão.
O arquivo não pode ser encontrado.
O modo de baixa largura de banda (Configurações) força 480p.
O servidor recusou a operação.
O servidor recusou o favorito.
O servidor recusa o download peça por peça
Reprodução automática
Falha na reprodução off-line. %@
Falha na reprodução
Falha na reprodução. %@
Reprodução de vídeo
O %@ vídeo%@ salvo localmente%@ neste dispositivo será removido (seus favoritos on-line não serão afetados).
Ambos
Ambas as câmeras
Ambas as câmeras: não suportadas neste iPhone
Os dois códigos não coincidem. Comece de novo.
Melhor avaliado
As opções de reprodução e exibição voltarão aos padrões. Sua senha e sua conta permanecerão intactas.
Mais vistos
Os downloads continuam normalmente.
Os vídeos baixados são reproduzidos sem conexão em Conta › Vídeos off-line. Eles permanecem no aplicativo (invisíveis em Fotos), criptografados (AES-256) sob nomes neutros e protegidos pelo cadeado. Downloads inteligentes: eles continuam em segundo plano, são retomados sozinhos após uma interrupção ou se o aplicativo for fechado e dão prioridade ao vídeo que você está assistindo (apenas um de cada vez em baixa prioridade ou pausados ​​se a conexão estiver fraca). Multiconexão: cada vídeo é baixado em vários pedaços ao mesmo tempo para ser mais rápido.
Grátis
Grátis · %@ dígitos
Libera %@
Libera RAM e cache de disco
Link copiado
Link de inscrição indisponível para este perfil.
Link da lista de reprodução indisponível.
O link expirou (HTTP %@)
Link expirou, novo link solicitado
Jogar
Jogue desde o início
Brincar e filmar
Jogue off-line
Reproduza o vídeo
Comprimento do código
Comprimento livre: de %@ a %@ dígitos e toque em ✓. Ao abrir o aplicativo, você também precisará tocar em ✓.
Oculta até a tela de código no lançamento
Ocultar no alternador de aplicativos iOS
Ocultar ou mostrar a visualização
Minhas gravações
Meus vídeos off-line
Pausa
Microfone negado: o vídeo será gravado sem som.
Melhor avaliado
Miniaturas recomendadas · rolagem infinita
Modo de baixa largura de banda
Alterar senha
Modelos
Minha conta
Senha
Multiplicar
Não mude nada
Nove
Nome da lista de reprodução
Não
Não conectado
Não compatível com este iPhone
Não, apenas câmera
Avaliação
Min. classificação: %@
Classificação mínima
Novo link
Nova ligação…
Novidade hoje
Novo
Nova lista de reprodução
Abrindo…
Abra Configurações
Abra diretamente na Calculadora
Abrir detalhes
Abra a página do vídeo
Abra o vídeo
Abra o perfil de %@
Abra as configurações de VPN do iOS
Página de vídeo: %@.
Página de vídeo indisponível.
Página de vídeo ou token indisponível.
Padrão
Configurações
Compartilhar
Compartilhe…
Sem conexão
Sem conexão com a internet
Não estou interessado
Reprodução automática a seguir
Para %@ vídeos
Durante (ou pouco antes) de um vídeo, toque no botão 🎥 para filmar com a câmera frontal, traseira ou ambas. A câmera só liga quando você pede.
Ao usar o aplicativo
Durante a reprodução
Durante “%@”
Relevância
Pequena janela móvel durante a gravação
Playlist rápida da conta
Mais longo
Mais longo
Mais ou menos
Mais recente
Mais vistos
Populares
Para você
Porcentagem
Privado
Perfil de @%@
Progresso da reprodução apagado.
Sugere seus vídeos baixados quando a conexão é perdida
Oferecido apenas na tela de código
Oferecido primeiro no menu 🎥. A câmera só liga quando você toca em “Filme”.
Proteja a abertura do aplicativo
Pré-download
Pré-download (buffer)
Pré-carregamento de miniaturas
Preferências redefinidas.
Preparando conexões…
Preparando download…
Preparando…
Alertar sobre dados móveis
Publicado em %@
Qualidade: %@p
Qualidade: 480p (conexão fraca)
Qualidade: Automático
Qualidade de gravação
Shorties qualidade
Qualidade de download
Qualidade de download
Qualidade de vídeo preferida
Quando você inicia um vídeo, os downloads off-line dão prioridade à reprodução e depois são retomados sozinhos.
Quantidade máxima de vídeo baixado antecipadamente e mantido no dispositivo. Quanto maior, menos interrupções em uma conexão lenta.
Quatro
Atualizar sessão
Atualizar Shorties
Lentidão durante a reprodução
Desacelere
Classificação
Corte 16:9 de barras pretas
Pesquisar
Pesquise vídeos, estrelas, canais…
Pesquisas sugeridas
Recomeçar desde o início
Reconecte-se à Internet para retomar o download.
Voltar 10s
Preencha a tela
Renomear
Retoma cada vídeo na última posição (botão Reiniciar)
Currículo
Retomar desde o início
Retomar de onde parei
Retomar em %@
Retomando depois que o aplicativo foi fechado…
Currículo automático
Retomando em %@ · Recomeçar
Retomando…
Remove barras pretas em miniaturas 4:3
Remover dos favoritos
Removido dos favoritos
Removido dos vídeos salvos
Volte
Feedback tátil
Baixe novamente
Verifique novamente
Vermelho coral
Reação
Recente
Tente novamente
Configurações
Configurações de VPN
Redefinir
Redefinir preferências
Redefinir preferências?
Resposta inesperada do servidor de entrada.
Rede instável
Resultado
Inscrever-se
Aplica-se a uma única câmera. Com ambas as câmeras: máximo de 720p.
Entrada de código
Primeiro insira seu código atual.
Insira um código de %@ dígitos. Será confirmado automaticamente.
Insira um termo ou mude para “Contas” para explorar estrelas, modelos e canais.
Digite seu código para abrir o aplicativo.
Digite seu código e toque em ✓.
Insira seus %@ dígitos novamente.
Digite seu código novamente e toque em ✓.
Salvando…
Faça login
Faça login em uma conta
Sair
Sair?
Sair da conta
Cancelar inscrição
Faça login novamente
Segmentos pré-baixados (máx. %@)
Sete
Servidor: HTTP %@
Servidor ocupado (HTTP %@)
Sessão e cookies sincronizados.
Sessão expirada – faça login novamente na guia Conta.
Escuro
Som desligado
Som do microfone
Som do microfone: ligado
Som do microfone: desligado
Saída de vídeo indisponível (%@ câmera).
Subtrair
Estrelas e modelos
Segue a configuração do dispositivo
Excluir
Excluir esta gravação?
Excluir download
Excluir download?
Excluir vídeos salvos?
Exclua todas as gravações
Excluir todas as gravações?
Exclua todos os vídeos off-line
Excluir todos os vídeos off-line?
Na página de um vídeo, toque em “Baixar offline” (mantenha pressionado para escolher a qualidade). Em Shorties: segure o centro da tela › “Baixar off-line”.\n\nOs vídeos baixados são reproduzidos sem conexão.
Sistema
Tags: %@
Buffer de vídeo limpo.
Tendências
Tendências de hoje
Teste a calculadora isca
Toque no vídeo para abrir sua página.
Toque para jogar off-line · deslize para a esquerda para excluir · segure para obter mais opções.
Toque para pausar
Toque para retomar
Modo sempre claro
Modo sempre escuro
Todos
Todos os downloads são suspensos durante a reprodução e depois retomados sozinhos.
Limpar tudo
Pausar tudo
Retomar tudo
Excluir tudo
Todos
Classificar: %@
Classificar por
Três
Baixa o restante do vídeo com antecedência – ideal para conexões fracas
O download de HLS não é possível neste dispositivo.
Download cancelado
Download já em andamento
Download interrompido — toque para retomar.
Download iniciado · Conta › Vídeos off-line
Download iniciado · encontre-o em Conta › Vídeos off-line
Download excluído
Downloads durante a reprodução
Baixando… %@
Baixar
Baixar offline
Baixar off-line (%@p)
Baixado · %@
URL de autenticação inválida.
URL de login inválido.
URL favorito inválido.
URL inválido
Um
Apenas um download por vez, em baixa prioridade, durante a reprodução.
Conexão única…
Vídeos HD apenas por padrão
Use o endereço de e-mail da sua conta (não o seu nome de usuário) para fazer login.
VPN conectada
VPN conectada ✓
VPN caiu
VPN desconectada
VPN desconectada · vídeos off-line disponíveis
VPN externa
Verificação de dois fatores necessária.
Confirmar
Confirme o código
Bloqueio por senha
Bloqueio por senha desativado.
Bloquear agora
Por favor, dê um título à lista de reprodução.
Por favor, insira o endereço de e-mail vinculado à sua conta (não o seu nome de usuário).
Por favor, insira o código que você recebeu.
Por favor, digite seu endereço de e-mail e senha.
Esvazie a lista “Salvos”
Limpar cache de imagens
Limpar buffer de vídeo
Vídeo
Vídeo adicionado à playlist
Vídeo original
Vídeo grande + miniatura da câmera
Inserção de vídeo
Vídeo off-line
Vídeo indisponível
Vídeo baixado
Vídeos
Vídeos originais
Vídeos de perfil
Vídeos off-line
Vídeos off-line excluídos.
Vídeos offline, gravações, miniaturas e cache criptografados (AES-256) com uma chave guardada no chaveiro deste iPhone. Nomes de arquivos neutros: nada pode ser lido navegando nos arquivos do aplicativo.
Vídeos locais excluídos.
Vídeos, estrelas, modelos, canais…
Roxo
Ponto decimal
Velocidade
Velocidade de reprodução
Velocidade e opções
Ver
Ver detalhes
Veja o vídeo original
Ver perfil
Veja os vídeos originais (%@)
Ver meus vídeos off-line
Seus vídeos salvos aparecerão aqui.\nFaça login para recuperar os favoritos da sua conta.
Seus vídeos salvos localmente e sua senha serão mantidos.
Seus vídeos salvos localmente serão mantidos.
Sua VPN externa acabou de ser desconectada. Sua conexão não está mais protegida.
Sua conexão passa pela VPN novamente.
Você não está no Wi-Fi. Baixar mesmo assim?
Você não está no Wi-Fi. Um vídeo 720p geralmente pesa de 150 a 300 MB. Baixar mesmo assim?
Você está off-line
Você está off-line. Seus vídeos baixados ainda estão disponíveis.
Visualizações
Verificando…
Confira no lançamento
Wi-Fi rápido: apenas um download em baixa prioridade. Conexão fraca, celular ou carregamento de vídeo: pausado, retomado no final da reprodução.
Zero
traseira
calculando o tempo restante…
calcul'ette verifica se uma VPN externa está ativa (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). A verificação é executada em segundo plano assim que o app é aberto, antes mesmo do desbloqueio; o alerta aparece logo após o desbloqueio. Nenhuma mensagem se a VPN estiver conectada.
canais
já
jogando
Faltam %@ minutos
%@ min %@ s restantes
Faltam %@
Faltam %@ horas %@
falta mais de um dia
vídeo
vídeos
Cada vez que o aplicativo abre
Destaque
Sobre
Assistir mais tarde
Falha
Falha: %@
Falha no login.
A verificação do código falhou.
Falha no download
Falha na transmissão
Falha — Tente novamente
Não foi possível escrever (espaço de armazenamento?) — toque para continuar.
Igual
Esmeralda
Estado
Estado da VPN
Status da conta
▶︎ %@ vídeos originais
▶︎ 1 vídeo original
🔒 A câmera e o microfone NUNCA ligam sozinhos: somente quando você toca em 🎥 “Filme” (antes ou durante um vídeo). Um ponto REC vermelho permanece visível enquanto eles estão ativos e a gravação é interrompida automaticamente se você sair do vídeo, se o aplicativo for para segundo plano ou for bloqueado. Os vídeos ficam no aplicativo, criptografados, fora do iCloud, nunca são enviados pela Internet ou adicionados ao Fotos sem o seu consentimento.
🔒 Privado: armazenado apenas no aplicativo, criptografado pelo iOS, nunca enviado pela Internet ou adicionado às Fotos sem o seu consentimento e protegido pelo cadeado.
Idioma da interface
Idioma
Traduzir títulos de vídeos
Os títulos dos vídeos são traduzidos pela Internet (Google Translate). O resto da interface é traduzido localmente, sem conexão.
Alterar idioma
Aplicar
Linguagem aplicada.
Francês
Sistema (%@)
A interface é traduzida localmente (sem necessidade de conexão). Somente títulos de vídeos podem ser traduzidos pela Internet se a opção estiver ativada.
Automático
Normais
Pausa
Lista de reprodução
Listas de reprodução
Sugestões
Versão
Superior
Shorties
Shortie
Estrelas
Apoiar o projeto
Me apoie no Ko-fi
Meu GitHub
Obrigado pelo seu apoio ❤️
"""#,
        "nl": #"""
\n%@ beschikbaar op de iPhone
  Lid  
  🏆 Bekroond  
 (niet ondersteund)
 (aanbevolen)
 Tik op ✓ om te bevestigen.
 · verminderde gegevens
 · standaard
%@ KB/s
%@ MB
%@ MB/s
%@k weergaven
%@M weergaven
%@ MB
%@ MB/s
%@ GB
%@ (buffer)
%@ abonnees
%@ getoond
%@ vergrendeld · veeg ↓ om terug te keren naar 1×
%@ vergrendeld · druk opnieuw + veeg ↓ 1×
%@ bèta (%@)
%@ cijfers
%@ verbindingen
%@ wachten
%@ in uitvoering
%@ in uitvoering (%@)
%@ is onderbroken
%@ opname%@ · %@
%@ wordt vrijgelaten.
%@ wordt vrijgelaten. Dit kan niet ongedaan worden gemaakt.
%@ van %@ cijfers ingevoerd
%@ vergrendeld · tik om te annuleren
%@ video%@
%@ video%@ in de lijst · offline video's worden niet beïnvloed
%@ video%@ beschikbaar%@ zonder verbinding.
%@ video%@ · %@ gebruikt
%@ video's
%@ video's afgespeeld tijdens de opname, in volgorde. Tik op een video om de bijbehorende pagina te openen.
%@ weergaven
%@ · %@ — Account › Mijn opnamen
%@ · time-out
%@ · veeg ↓ om te vergrendelen
%@ · opnieuw proberen over %@ s
%@ · tik om te pauzeren
%@ item%@ · %@ wordt vrijgegeven.
%@ — tik om te hervatten.
%@ — mislukt na %@ pogingen, tik om te hervatten.
%@p · houd ingedrukt om de kwaliteit te kiezen
1 (uit)
1 GB (max.)
1 camera
100% native iOS · 0 WebView
100 MB
1× · normale snelheid
250 MB
2× vergrendeld · nogmaals drukken + veeg ↓ 1×
2× · veeg ↓ om te vergrendelen
480p (gegevensbesparing)
500 MB
720p: een goede balans tussen kwaliteit en ruimte (≈ 150–300 MB gedurende 10 min.).
Abonnementen
Geabonneerd op %@
Geabonneerd ✓
Abonnees
Start
Toegang geweigerd
Cameratoegang geweigerd. Sta dit toe via Instellingen › calcul'ette › Camera.
Zet het geluid aan of uit
Toevoegen
E-mailadres van account
Voorbeeld weergeven
Toon of verberg het wachtwoord
Kan niet toevoegen
De server weigerde het toe te voegen.
Voegt de afbeelding van de huidige video toe aan de uiteindelijke opname.
Toevoegen aan favorieten
Toevoegen aan een afspeellijst
Toegevoegd aan favorieten
Toegevoegd aan opgeslagen video's
Toegevoegd aan “%@”
Toegevoegd aan “Later bekijken”
Waarschuw na het ontgrendelen als de VPN-verbinding is verbroken
Waarschuw als de VPN wegvalt
Annuleer
Downloaden annuleren
Voorbeeld: getoond
Voorbeeld: verborgen
Cameravoorbeeld. Tik om te vergroten, sleep om te verplaatsen.
Uiterlijk
Na 1 minuut
Na 5 minuten
Na een uitval, een fout of het afsluiten van de app gaat de download verder waar deze gestopt was.
Achter
Stop met opnemen
Camera-opname stoppen
Stop aan het einde van de video
Kan het bestand niet samenstellen
Tip: houd de linker- of rechterkant van de video 2× vast en veeg vervolgens naar beneden om deze te vergrendelen.
Minimaal %@ ​​cijfers.
Momenteel geen Shorties beschikbaar.
Geen actieve VPN
Geen externe VPN actief (Mullvad, NordVPN, Proton…). Uw verbinding is niet beveiligd.
Er zijn geen abonnementen gevonden in uw account.
Niets in deze sectie.
Geen opnames
Geen opnames.
Geen stroom gevonden
Geen profiel gevonden.
Geen videoresultaten. Controleer uw verbinding of probeer een andere term.
Geen VPN-tunnel gedetecteerd · tik om opnieuw te controleren
Geen internetverbinding. Download video's om ze offline te bekijken.
Geen gegevens ontvangen
Er zijn momenteel geen suggesties gevonden.
Er zijn momenteel geen trends beschikbaar.
Geen video's
Geen video's in deze afspeellijst.
Geen offline video's
Geen offline video's.
Geen recent afgespeelde video's.\nEen video wordt pas aan de geschiedenis toegevoegd wanneer u deze begint af te spelen.
Geen video's opgemerkt
Er zijn geen video's genoteerd voor deze opname
Er zijn geen video's gevonden voor dit profiel.
Ook in deze video · %@ account%@
Automatisch (720p aanbevolen)
Automatisch (gebaseerd op de verbinding)
Toestaan Face ID / Touch ID
Sta het toevoegen van foto's toe in Instellingen › calcul'ette › Foto's.
1 minuut vooruit
10 seconden vooruit
Voor
Banner met de tekst 'Je bent offline'
Rode balken, “Hervatten” en “Doorgaan met kijken”
iOS-blauw
Abonneerknop of token niet gevonden voor dit profiel.
🎥-knop in de speler
Afbeeldingscache gewist.
Resterende tijd berekenen…
Camera
%@ camera niet beschikbaar.
%@ camera niet gevonden.
Achtercamera
Camera aan de voorkant
Standaardcamera
Camera tijdens afspelen
Categorie
Categorie: %@
Categorieën: %@
Dit lid is privé en accepteert geen abonnementen.
Mobiel
Deze opname is gemaakt zonder een geïdentificeerde video.
Deze iPhone kan momenteel niet met beide camera's filmen.
Verander thema
Elke MP4 video wordt opgesplitst in stukken die parallel worden gedownload. Als de server weigert, schakelt de app vanzelf terug naar één verbinding en verlaagt het aantal als de server verzadigd is. Geldt voor de volgende downloads.
Afspeellijst laden…
Je afspeellijsten laden…
Suggesties laden…
Trends laden…
Volledig profiel laden…
Laden...
Kanalen
Cijfer %@
Bestandsversleuteling
Kies een code
Vijf
Licht
Codeer op · %@
Huidige code
Toegangscode
Verificatiecode
Verkeerde code. Probeer het opnieuw.
Ongeldige code.
Zoals een selfie
Account
Ingelogd account: %@\nJe lokaal opgeslagen video's blijven behouden.
Account uitgelogd.
Rekeningen
Privacy
Bevestig de code
Bevestig uw huidige code om het slot uit te schakelen.
Meld u aan met het e-mailadres en wachtwoord van uw account om uw favorieten, afspeellijsten, abonnementen en geschiedenis terug te krijgen.
Meld u aan om toegang te krijgen tot deze sectie.
Meld u aan bij uw account op het tabblad Account om u te abonneren op %@.
Meld u aan bij uw account om u te abonneren op %@.
Verbonden
Succesvol ingelogd.
Verbonden · %@
Log in
Inloggen…
Kan geen verbinding maken met de %@-camera.
Verbinding niet beschikbaar.\nControleer uw netwerk en probeer het opnieuw.
Trage verbinding, het downloaden gaat door…
Verbinding verbroken
Inloggen vereist
Verbindingen per video
Behoudt uw toegangscode en uw account
Ga door
Blijf kijken
Kopieer
Kopieer link
Accentkleur
Dempt standaard het geluid wanneer de speler wordt geopend
Schepper
Kan niet maken
Maken (privé)
Maken (openbaar)
Maak een privéafspeellijst en voeg deze video eraan toe.
Oké, we laten je hier minder van zien.
In deze video · %@ account%@
In de laatste video: %@
Terug online
Vraagt om bevestiging alvorens te downloaden zonder Wi-Fi
Twee
Offline beschikbaar
Offline beschikbaar ✓
Offline beschikbaar
Offline beschikbaar · geen VPN
Verdeel
Gegevens %@
Mobiele gegevens
Duur %@
Min. duur: %@ min
Minimale duur
Begin
Begin om %@
De video ontsleutelen.
Beide camera's ontsleutelen.
Het decoderen en combineren van beide camera's.
Decodering: %@
Verbinding verbroken
Al beschikbaar in Account › Offline video's
Offline al beschikbaar
Start in 480p om onderbrekingen te voorkomen
Start de video zodra de speler wordt geopend
Afgemeld van %@
Uit
Uit: “Film” blijft in het menu (midden vasthouden)
Ontgrendel met Face ID of Touch ID
Ontgrendel de app
Wis de voortgang van het afspelen
Duidelijke invoer
Verwijder het laatste cijfer
Spiegeleffect (camera aan de voorkant)
Wachten
Wachten (afspelen bezig)
Wachten op het netwerk — wordt automatisch hervat
Wachten op het netwerk…
In uitvoering
In de wachtrij
Gepauzeerd tijdens afspelen — wordt automatisch hervat
Onderbroken · %@
Opname van %@
Opname bezig, %@
Opname niet opgeslagen
Opname opgeslagen
Opnames verwijderd.
Opslaan
Opslaan in Foto's
Opslaan in foto's?
Geluid opnemen (microfoon)
Opgeslagen in Foto's
Voer de zescijferige code in die naar %@ is verzonden.
Fout
HTTP-fout %@
Stream-leesfout
Netwerkfout (%@)
Niet genoeg opslagruimte om te filmen (minder dan 500 MB vrij).
Onvoldoende opslagruimte: maak ruimte vrij en tik vervolgens om door te gaan.
Vraag de code aan
Kan niet exporteren
Vorige uitdrukking
Favoriet
Kan favoriet niet toevoegen: %@
Favoriet ✓
Favorieten
Sluiten
Details
Onleesbaar gecodeerd bestand
Bestand niet gevonden: tik om opnieuw te downloaden.
Gedownload bestand niet gevonden
Bedraad
Film: %@
Filmen met beide camera's tegelijk wordt niet ondersteund op deze iPhone (iPhone XS/XR of nieuwer).
Filmen tijdens het afspelen
Film tijdens het afspelen: de camera wordt nu pas ingeschakeld
Filters
Vervaagt het scherm wanneer u de app verlaat
Maakt het scrollen van het raster soepeler
Videostream niet beschikbaar.
Houd deze snelheid aan voor iedereen Shorties
Gebaren (speler en Shorties): houd één kant van de video vast → 2×. Veeg zonder los te laten naar beneden → 2× vergrendeld. Eenmaal vergrendeld verandert het opnieuw vasthouden niets; houd nogmaals ingedrukt en veeg omlaag → terug naar 1×. Houd het middelste → snelheidsmenu ingedrukt. Speler: dubbeltik op links/rechts → −10 s / +10 s (opgeteld), dubbeltik op het midden → vul het scherm. Shorties: veeg naar links → profiel van de maker.
HD: aan
HD: uit
HLS: geen stream
Geschiedenis
Offline
Offline · geen verbinding nodig
Offline · uw gedownloade video's
Acht
Ongeldige afspeellijst-ID.
Ongeldige inloggegevens.
Beeld-in-beeld (PiP)
Kan de camera van %@ niet openen.
Kan dit profiel niet laden.\nTrek naar beneden om het opnieuw te proberen.
Kan Shorties niet laden.\nControleer uw verbinding.
Kan de afspeellijst niet maken.
Kan de inlogserver niet bereiken.
Kan de videostream niet ophalen. %@
Voeg de bekeken video toe
Voeg de bekeken video toe: %@
Inzet
Onderbroken door iOS
Beveiligingstoken niet gevonden op de inlogpagina.
De camera kon niet starten.
De camera gaat pas aan nadat jij dat hebt gekozen.
De lijst “Opgeslagen” is al leeg.
Het authenticatieverzoek is mislukt.
De afgespeelde video wordt live toegevoegd aan je opname (alles blijft in de app). Geldt voor de volgende opname.
De video kan niet worden toegevoegd.
De video kon niet worden voorbereid.
De video wordt gekopieerd naar de fotobibliotheek van de iPhone: deze wordt niet langer beveiligd door het calcul'ette-slot.
De video was te kort of de camera werd onderbroken.
Start video's gedempt
Het bestand van deze video kan niet worden gevonden.
Het bestand wordt in stukken gesplitst die tegelijkertijd worden gedownload (zoals Prism / IDM). Sneller wanneer de server elke verbinding beperkt.
Het bestand kan niet worden gevonden.
Modus met lage bandbreedte (Instellingen) dwingt 480p af.
De server weigerde de bewerking.
De server weigerde de favoriet.
De server weigert stuk voor stuk downloaden
Automatisch afspelen
Offline afspelen mislukt. %@
Afspelen mislukt
Afspelen mislukt. %@
Video afspelen
De %@ video%@ die lokaal op dit apparaat is opgeslagen%@ wordt verwijderd (uw online favorieten worden niet beïnvloed).
Beide
Beide camera's
Beide camera's: niet ondersteund op deze iPhone
De twee codes komen niet overeen. Begin opnieuw.
Hoogst gewaardeerd
De afspeel- en weergaveopties keren terug naar hun standaardwaarden. Uw toegangscode en uw account blijven intact.
Meest bekeken
Downloads gaan normaal door.
Gedownloade video's worden zonder verbinding afgespeeld via Account › Offline video's. Ze blijven in de app (onzichtbaar in Foto's), gecodeerd (AES-256) onder neutrale namen en beschermd door het slot. Slimme downloads: ze gaan door op de achtergrond, worden vanzelf hervat na een onderbreking of als de app wordt gesloten, en geven voorrang aan de video die je bekijkt (slechts één tegelijk met lage prioriteit, of gepauzeerd als de verbinding zwak is). Multi-verbinding: elke video wordt in meerdere delen tegelijk gedownload om sneller te gaan.
Gratis
Gratis · %@ cijfers
Bevrijdt %@
Maakt RAM en schijfcache vrij
Link gekopieerd
Abonneerlink is niet beschikbaar voor dit profiel.
Link naar afspeellijst niet beschikbaar.
Link verlopen (HTTP %@)
Link verlopen, nieuwe link aangevraagd
Spelen
Speel vanaf het begin
Spelen en filmen
Speel offline
Speel de video af
Codelengte
Vrije lengte: van %@ tot %@ cijfers, tik vervolgens op ✓. Wanneer je de app opent, moet je ook op ✓ tikken.
Verbergt zelfs het codescherm bij het opstarten
Verbergen in de iOS-app-switcher
Verberg of toon het voorbeeld
Mijn opnames
Mijn offline video's
Pauze
Microfoon geweigerd: de video wordt zonder geluid opgenomen.
Hoogst gewaardeerd
Aanbevolen miniaturen · oneindig scrollen
Modus met lage bandbreedte
Wachtwoord wijzigen
Modellen
Mijn rekening
Wachtwoord
Vermenigvuldig
Verander niets
Negen
Naam van afspeellijst
Nee
Niet aangemeld
Niet ondersteund op deze iPhone
Nee, alleen camera
Beoordeling
Min. beoordeling: %@
Minimale beoordeling
Nieuwe koppeling
Nieuwe koppeling…
Nieuw vandaag
Nieuw
Nieuwe afspeellijst
Openen…
Instellingen openen
Open direct op de rekenmachine
Details openen
Open de videopagina
Open de video
Open het profiel van %@
Open iOS VPN-instellingen
Videopagina: %@.
Videopagina niet beschikbaar.
Videopagina of token niet beschikbaar.
Standaard
Instellingen
Deel
Deel…
Geen verbinding
Geen internetverbinding
Niet geïnteresseerd
Volgende automatisch afspelen
Voor %@ video's
Tijdens (of vlak voor) een video tik je op de 🎥-knop om te filmen met de camera aan de voorkant, achterkant of beide. De camera gaat alleen aan als je erom vraagt.
Tijdens het gebruik van de app
Tijdens het afspelen
Tijdens “%@”
Relevantie
Klein beweegbaar venster tijdens het opnemen
Account snelle afspeellijst
Langste
Langste
Plus of min
Nieuwste
Meest bekeken
Populair
Voor jou
Procent
Privé
@%@'s profiel
Afspeelvoortgang gewist.
Stelt uw gedownloade video's voor wanneer de verbinding is verbroken
Alleen aangeboden op het codescherm
Als eerste aangeboden in het 🎥 menu. De camera gaat alleen aan als je op ‘Film’ tikt.
Bescherm het openen van de app
Vooraf downloaden
Vooraf downloaden (buffer)
Miniatuur vooraf laden
Voorkeuren opnieuw ingesteld.
Verbindingen voorbereiden…
Downloaden voorbereiden…
Voorbereiden…
Waarschuw voor mobiele data
Gepubliceerd op %@
Kwaliteit: %@p
Kwaliteit: 480p (zwakke verbinding)
Kwaliteit: automatisch
Opnamekwaliteit
Shorties kwaliteit
Downloadkwaliteit
Downloadkwaliteit
Voorkeur videokwaliteit
Wanneer u een video start, geven offline downloads voorrang aan het afspelen en worden ze vervolgens vanzelf hervat.
Maximale hoeveelheid video die vooraf is gedownload en op het apparaat wordt bewaard. Hoe groter deze is, hoe minder onderbrekingen bij een langzame verbinding.
Vier
Sessie vernieuwen
Vernieuwen Shorties
Vertraagd tijdens het afspelen
Vertragen
Rang
16:9-uitsnede van zwarte balken
Zoeken
Zoek video's, sterren, kanalen...
Voorgestelde zoekopdrachten
Begin opnieuw vanaf het begin
Maak opnieuw verbinding met internet om deze download te hervatten.
Terug 10 sec
Vul het scherm
Hernoemen
Hervat elke video op de laatste positie (knop Opnieuw beginnen)
Hervatten
Hervat vanaf het begin
Ga verder waar ik was gebleven
Hervatten op %@
Hervatten nadat de app was gesloten...
Automatisch hervatten
Hervat om %@ · Begin opnieuw
Hervatten…
Verwijdert zwarte balken op 4:3-thumbnails
Verwijderen uit favorieten
Verwijderd uit favorieten
Verwijderd uit opgeslagen video's
Ga terug
Haptische feedback
Opnieuw downloaden
Controleer opnieuw
Koraal rood
Reactie
Recent
Probeer het opnieuw
Instellingen
VPN-instellingen
Opnieuw instellen
Voorkeuren opnieuw instellen
Voorkeuren opnieuw instellen?
Onverwachte reactie van de aanmeldingsserver.
Onstabiel netwerk
Resultaat
Abonneer je
Geldt voor één camera. Met beide camera's: maximaal 720p.
Code-invoer
Voer eerst uw huidige code in.
Voer een code van %@ cijfers in. Het wordt automatisch bevestigd.
Voer een term in of ga naar 'Accounts' om sterren, modellen en kanalen te verkennen.
Voer uw code in om de app te openen.
Voer uw code in en tik vervolgens op ✓.
Voer uw %@ cijfers opnieuw in.
Voer uw code opnieuw in en tik vervolgens op ✓.
Opslaan…
Log in
Log in op een account
Meld u af
Uitloggen?
Meld u af bij het account
Afmelden
Meld u opnieuw aan
Vooraf gedownloade segmenten (max. %@)
Zeven
Server: HTTP %@
Server bezet (HTTP %@)
Sessie en cookies gesynchroniseerd.
Sessie verlopen: meld u opnieuw aan op het tabblad Account.
Donker
Geluid uit
Microfoon geluid
Microfoongeluid: aan
Microfoongeluid: uit
Video-uitvoer niet beschikbaar (%@ camera).
Aftrekken
Sterren en modellen
Volgt de apparaatinstelling
Verwijderen
Deze opname verwijderen?
Downloaden verwijderen
Downloaden verwijderen?
Opgeslagen video's verwijderen?
Verwijder alle opnames
Alle opnames verwijderen?
Verwijder alle offline video's
Alle offline video's verwijderen?
Tik op de pagina van een video op 'Offline downloaden' (houd ingedrukt om de kwaliteit te kiezen). In Shorties: houd het midden van het scherm vast › “Offline downloaden”.\n\nGedownloade video's worden zonder verbinding afgespeeld.
Systeem
Labels: %@
Videobuffer gewist.
Populair
De trends van vandaag
Test de lokaascalculator
Tik op de video om de pagina te openen.
Tik om offline te spelen · veeg naar links om te verwijderen · houd vast voor meer opties.
Tik om te pauzeren
Tik om te hervatten
Altijd lichte modus
Altijd donkere modus
Allemaal
Alle downloads worden tijdens het afspelen opgeschort en vervolgens vanzelf hervat.
Alles wissen
Pauzeer alles
Hervat alles
Alles verwijderen
Allemaal
Sorteren: %@
Sorteer op
Drie
Downloadt de rest van de video vooraf — ideaal voor zwakke verbindingen
HLS downloaden is niet mogelijk op dit apparaat.
Downloaden geannuleerd
Het downloaden is al bezig
Download onderbroken: tik om te hervatten.
Download gestart · Account › Offline video's
Downloaden gestart · vind het in Account › Offline video's
Downloaden verwijderd
Downloads tijdens het afspelen
Downloaden... %@
Downloaden
Offline downloaden
Offline downloaden (%@p)
Gedownload · %@
Ongeldige authenticatie-URL.
Ongeldige inlog-URL.
Ongeldige favoriete URL.
Ongeldige URL
Eén
Slechts één download tegelijk, met lage prioriteit, tijdens het afspelen.
Enkele verbinding…
Standaard alleen HD-video's
Gebruik het e-mailadres van uw account (niet uw gebruikersnaam) om u aan te melden.
VPN verbonden
VPN verbonden ✓
VPN is gevallen
VPN-verbinding verbroken
VPN-verbinding verbroken · offline video's beschikbaar
Externe VPN
Tweefactorauthenticatie vereist.
Bevestig
Bevestig de code
Wachtwoordslot
Wachtwoordvergrendeling uitgeschakeld.
Vergrendel nu
Geef de afspeellijst een titel.
Voer het e-mailadres in dat aan uw account is gekoppeld (niet uw gebruikersnaam).
Voer de code in die u heeft ontvangen.
Voer uw e-mailadres en wachtwoord in.
Maak de lijst “Opgeslagen” leeg
Wis de afbeeldingscache
Duidelijke videobuffer
Video
Video toegevoegd aan de afspeellijst
Origineel filmpje
Grote video- en cameraminiatuur
Video-inzet
Offlinevideo
Video niet beschikbaar
Video gedownload
Video's
Originele video's
Profielvideo's
Offline video's
Offline video's verwijderd.
Offline video's, opnamen, thumbnails en cache gecodeerd (AES-256) met een sleutel bewaard in de sleutelhanger van deze iPhone. Neutrale bestandsnamen: niets is leesbaar door door de bestanden van de app te bladeren.
Lokale video's verwijderd.
Video's, sterren, modellen, kanalen...
Paars
Decimale punt
Snelheid
Afspeelsnelheid
Snelheid en opties
Bekijk
Bekijk details
Bekijk de originele video
Bekijk profiel
Bekijk de originele video's (%@)
Bekijk mijn offline video's
Je opgeslagen video's worden hier weergegeven.\nMeld u aan om uw accountfavorieten terug te krijgen.
Uw lokaal opgeslagen video's en uw toegangscode blijven behouden.
Je lokaal opgeslagen video's blijven behouden.
Uw externe VPN heeft zojuist de verbinding verbroken. Uw verbinding is niet langer beveiligd.
Je verbinding verloopt opnieuw via de VPN.
Je hebt geen wifi. Toch downloaden?
Je hebt geen wifi. Een 720p-video weegt vaak 150 tot 300 MB. Toch downloaden?
Je bent offline
Je bent offline: je gedownloade video's zijn nog steeds beschikbaar.
Bekeken
Controleren…
Controleer bij de lancering
Snelle wifi: slechts één download met lage prioriteit. Zwakke verbinding, mobiel of video wordt geladen: gepauzeerd, hervat aan het einde van het afspelen.
Nul
achter
resterende tijd berekenen...
calcul'ette controleert of een externe VPN actief is (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN...). De controle wordt op de achtergrond uitgevoerd zodra de app wordt geopend, zelfs vóór het ontgrendelen; de waarschuwing verschijnt direct na het ontgrendelen. Geen bericht als de VPN is verbonden.
kanalen
al
spelen
Nog %@ min. te gaan
%@ min %@ s resterend
Er zijn nog %@ over
%@ u %@ over
nog ruim een dag
filmpje
video's
Elke keer dat de app wordt geopend
Uitgelicht
Over
Bekijk later
Mislukt
Mislukt: %@
Inloggen is mislukt.
Codeverificatie mislukt.
Downloaden mislukt
Streamen is mislukt
Mislukt — Probeer het opnieuw
Kon niet schrijven (opslagruimte?) - tik om door te gaan.
Gelijk aan
Smaragd
Status
VPN-status
Accountstatus
▶︎ %@ originele video's
▶︎ 1 originele video
🔒 De camera en microfoon gaan NOOIT vanzelf aan: alleen als je op 🎥 “Film” tikt (voor of tijdens een video). Een rode REC-punt blijft zichtbaar terwijl ze actief zijn, en de opname stopt automatisch als je de video verlaat, als de app naar de achtergrond gaat of vergrendelt. Video's blijven in de app, gecodeerd, buiten iCloud, worden nooit zonder uw toestemming via internet verzonden of aan Foto's toegevoegd.
🔒 Privé: alleen opgeslagen in de app, gecodeerd door iOS, nooit zonder uw toestemming via internet verzonden of aan Foto's toegevoegd, en beschermd door het slot.
Interfacetaal
Taal
Vertaal videotitels
Videotitels worden via internet vertaald (Google Translate). De rest van de interface wordt lokaal vertaald, zonder verbinding.
Taal wijzigen
Toepassen
Taal toegepast.
Frans
Systeem (%@)
De interface wordt lokaal vertaald (geen verbinding nodig). Alleen videotitels kunnen via internet worden vertaald als de optie is ingeschakeld.
Automatisch
Normaal
Pauze
Afspeellijst
Afspeellijsten
Suggesties
Versie
Boven
Shorties
Shortie
Sterren
Steun het project
Steun me op Ko-fi
Mijn GitHub
Bedankt voor je steun ❤️
"""#,
        "pl": #"""
\n%@ dostępny na iPhonie
  Członek  
  🏆 Wielokrotnie nagradzany  
 (nieobsługiwane)
 (zalecane)
 Dotknij ✓, aby potwierdzić.
 · zmniejszone dane
 · domyślny
%@ KB/s
%@ MB
%@ MB/s
%@tys. wyświetleń
%@M wyświetleń
%@ MB
%@ MB/s
%@ GB
%@ (bufor)
%@ subskrybentów
Pokazano %@
%@ zablokowane · przesuń ↓, aby powrócić do 1×
%@ zablokowane · naciśnij ponownie + przesuń ↓ 1×
%@ wersja beta (%@)
%@ cyfr
%@ połączeń
%@ czekam
%@ w toku
%@ w toku (%@)
%@ wstrzymał
%@ nagranie%@ · %@
%@ zostanie zwolniony.
%@ zostanie zwolniony. Tego nie można cofnąć.
Wprowadzono %@ z %@ cyfr
%@ zablokowane · dotknij, aby anulować
%@ wideo%@
%@ wideo%@ na liście · nie ma to wpływu na filmy offline
%@ wideo%@ dostępne%@ bez połączenia.
Wykorzystano %@ wideo%@ · %@
%@ filmy
Filmy odtwarzane podczas nagrywania (w kolejności: %@). Kliknij film, aby otworzyć jego stronę.
%@ wyświetleń
%@ · %@ — Konto › Moje nagrania
%@ · przekroczono limit czasu
%@ · przesuń ↓, aby zablokować
%@ · ponowna próba za %@ s
%@ · dotknij, aby wstrzymać
%@ element%@ · %@ zostanie zwolniony.
%@ — dotknij, aby wznowić.
%@ — nie powiodło się po %@ próbach, dotknij, aby wznowić.
%@p · przytrzymaj, aby wybrać jakość
1 (wyłączone)
1 GB (maks.)
1 kamera
100% natywny iOS · 0 WebView
100 MB
1× · normalna prędkość
250 MB
2× zablokowane · naciśnij ponownie + przesuń ↓, aby 1×
2× · przesuń ↓, aby zablokować
480p (Oszczędzanie danych)
500 MB
720p: dobra równowaga między jakością a przestrzenią (≈ 150–300 MB przez 10 minut).
Subskrypcje
Zasubskrybowano %@
Subskrybowano ✓
Abonenci
Strona główna
Odmowa dostępu
Odmowa dostępu do aparatu. Zezwól na to w Ustawieniach › calcul'ette › Aparat.
Włącz lub wyłącz dźwięk
Dodaj
Adres e-mail konta
Pokaż podgląd
Pokaż lub ukryj hasło
Nie udało się dodać
Serwer odmówił dodania tego.
Dodaje obraz bieżącego wideo do końcowego nagrania.
Dodaj do ulubionych
Dodaj do listy odtwarzania
Dodano do ulubionych
Dodano do zapisanych filmów
Dodano do „%@”
Dodano do „Obejrzyj później”
Powiadomienie po odblokowaniu, jeśli VPN zostanie rozłączony
Ostrzegaj, jeśli VPN spadnie
Anuluj
Anuluj pobieranie
Podgląd: pokazano
Podgląd: ukryty
Podgląd kamery. Stuknij, aby powiększyć, przeciągnij, aby przenieść.
Wygląd
Po 1 minucie
Po 5 minutach
Po porzuceniu, błędzie lub zamknięciu aplikacji pobieranie zostanie wznowione w miejscu, w którym zostało zatrzymane.
Tylna
Zatrzymaj nagrywanie
Zatrzymaj nagrywanie z kamery
Zatrzymaj się na końcu filmu
Nie udało się złożyć pliku
Wskazówka: przytrzymaj lewą lub prawą stronę filmu 2×, a następnie przesuń w dół, aby go zablokować.
Co najmniej %@ cyfr.
Obecnie nie jest dostępny żaden Shorties.
Brak aktywnej sieci VPN
Brak aktywnej zewnętrznej sieci VPN (Mullvad, NordVPN, Proton…). Twoje połączenie nie jest chronione.
Na Twoim koncie nie znaleziono żadnych subskrypcji.
Nic w tej sekcji.
Brak nagrań
Brak nagrań.
Nie znaleziono strumienia
Nie znaleziono profilu.
Brak wyników wideo. Sprawdź połączenie lub wypróbuj inny termin.
Nie wykryto tunelu VPN · dotknij, aby sprawdzić ponownie
Brak połączenia z Internetem. Pobierz filmy, aby oglądać je offline.
Nie otrzymano żadnych danych
W tej chwili nie znaleziono żadnych sugestii.
W tej chwili nie są dostępne żadne trendy.
Brak filmów
Brak filmów na tej liście odtwarzania.
Brak filmów offline
Brak filmów offline.
Brak ostatnio odtwarzanych filmów.\nFilm zostanie dodany do historii dopiero wtedy, gdy zaczniesz go odtwarzać.
Nie zanotowano żadnych filmów
Dla tego nagrania nie zapisano żadnych filmów
Nie znaleziono filmów dla tego profilu.
Również w tym filmie · %@konto%@
Automatycznie (zalecane 720p)
Automatyczny (w zależności od połączenia)
Zezwalaj na Face ID / Touch ID
Zezwól na dodawanie zdjęć w Ustawieniach › calcul'ette › Zdjęcia.
Do przodu 1 min
Do przodu 10 s
Przednia
Baner „Jesteś offline”.
Czerwone paski, „Wznów” i „Kontynuuj oglądanie”
Niebieski iOS
Nie znaleziono przycisku subskrypcji lub tokena dla tego profilu.
przycisk 🎥 w odtwarzaczu
Pamięć podręczna obrazów została wyczyszczona.
Obliczanie pozostałego czasu…
Kamera
Kamera %@ niedostępna.
Nie znaleziono kamery %@.
Tylny aparat
Przedni aparat
Domyślny aparat
Kamera podczas odtwarzania
Kategoria
Kategoria: %@
Kategorie: %@
Ten członek jest prywatny i nie akceptuje subskrypcji.
Komórkowy
To nagranie zostało wykonane bez zidentyfikowanego materiału wideo.
Ten iPhone nie może obecnie nagrywać filmów obydwoma aparatami.
Zmień motyw
Każdy film MP4 jest podzielony na części pobierane równolegle. Jeśli serwer odmówi, aplikacja sama przełączy się z powrotem na jedno połączenie i zmniejszy jego liczbę w przypadku zapełnienia serwera. Dotyczy kolejnych pobrań.
Ładowanie playlisty…
Ładuję Twoje playlisty…
Ładowanie sugestii…
Ładowanie trendów…
Ładowanie pełnego profilu…
Ładowanie…
Kanały
Cyfra %@
Szyfrowanie plików
Wybierz kod
Pięć
Jasny
Kod włączony · %@
Aktualny kod
Hasło
Kod weryfikacyjny
Zły kod. Spróbuj ponownie.
Nieprawidłowy kod.
Jak selfie
Konto
Zalogowane konto: %@\nTwoje lokalnie zapisane filmy zostaną zachowane.
Konto wylogowane.
Konta
Prywatność
Potwierdź kod
Potwierdź swój aktualny kod, aby wyłączyć blokadę.
Zaloguj się za pomocą adresu e-mail i hasła do swojego konta, aby odzyskać ulubione, playlisty, subskrypcje i historię.
Zaloguj się, aby uzyskać dostęp do tej sekcji.
Zaloguj się na swoje konto w zakładce Konto, aby subskrybować usługę %@.
Zaloguj się na swoje konto, aby subskrybować usługę %@.
Połączono
Zalogowano się pomyślnie.
Połączono · %@
Zaloguj się
Logowanie…
Nie można połączyć się z kamerą %@.
Połączenie niedostępne.\nSprawdź swoją sieć i spróbuj ponownie.
Wolne połączenie, pobieranie trwa…
Połączenie utracone
Wymagane logowanie
Połączenia na wideo
Przechowuje Twoje hasło i Twoje konto
Kontynuuj
Kontynuuj oglądanie
Kopiuj
Skopiuj link
Kolor akcentujący
Domyślnie wycisza dźwięk po otwarciu odtwarzacza
Twórca
Nie udało się utworzyć
Utwórz (prywatny)
Utwórz (publiczne)
Utwórz prywatną playlistę i dodaj do niej ten film.
OK, pokażemy Ci mniej tego.
W tym filmie · %@konto%@
W ostatnim filmie: %@
Powrót do Internetu
Prosi o potwierdzenie przed pobraniem bez Wi-Fi
Dwa
Dostępne w trybie offline
Dostępne w trybie offline ✓
Dostępne w trybie offline
Dostępne w trybie offline · brak VPN
Podziel
Dane %@
Dane mobilne
Czas trwania %@
Min. czas trwania: %@ min
Minimalny czas trwania
Zacznij
Zacznij od %@
Odszyfrowywanie wideo.
Odszyfrowanie obu kamer.
Odszyfrowanie i połączenie obu kamer.
Dekodowanie: %@
Rozłączony
Już dostępne w Koncie › Filmy offline
Już dostępny offline
Rozpoczyna się w rozdzielczości 480p, aby uniknąć przerw
Uruchamia wideo natychmiast po otwarciu odtwarzacza
Anulowano subskrypcję od %@
Wyłączone
Wył.: „Film” pozostaje w menu (przytrzymaj środek)
Odblokuj za pomocą Face ID lub Touch ID
Odblokuj aplikację
Usuń postęp odtwarzania
Wyczyść wpis
Usuń ostatnią cyfrę
Efekt lustra (przedni aparat)
Czekam
Oczekiwanie (odtwarzanie w toku)
Oczekiwanie na sieć — zostanie wznowione automatycznie
Czekam na sieć…
W toku
W kolejce
Wstrzymane podczas odtwarzania — zostanie wznowione automatycznie
Wstrzymano · %@
Nagranie %@
Trwa nagrywanie, %@
Nagranie nie zostało zapisane
Nagranie zapisane
Nagrania usunięte.
Zapisz
Zapisz w Zdjęciach
Zapisać w Zdjęciach?
Nagraj dźwięk (mikrofon)
Zapisano w Zdjęciach
Wprowadź 6-cyfrowy kod wysłany na adres %@.
Błąd
Błąd HTTP %@
Błąd odczytu strumienia
Błąd sieci (%@)
Za mało miejsca na film (mniej niż 500 MB wolnego miejsca).
Za mało miejsca — zwolnij miejsce, a następnie dotknij, aby wznowić.
Wymagaj kodu
Nie udało się wyeksportować
Poprzednie wyrażenie
Ulubiony
Nie można dodać ulubionego: %@
Ulubiony ✓
Ulubione
Zamknij
Szczegóły
Nieczytelny zaszyfrowany plik
Nie znaleziono pliku — dotknij, aby pobrać ponownie.
Nie znaleziono pobranego pliku
Przewodowy
Film: %@
Filmowanie obydwoma aparatami jednocześnie nie jest obsługiwane na tym iPhonie (iPhone XS / XR lub nowszy).
Film podczas odtwarzania
Film w trakcie odtwarzania — aparat włącza się dopiero teraz
Filtry
Rozmywa ekran po wyjściu z aplikacji
Sprawia, że przewijanie siatki jest płynniejsze
Strumień wideo niedostępny.
Utrzymuj tę prędkość dla wszystkich Shorties
Gesty (odtwarzacz i Shorties): przytrzymaj jedną stronę wideo → 2×. Nie puszczając, przesuń w dół → 2× zablokowane. Po zablokowaniu, ponowne przytrzymanie niczego nie zmienia; przytrzymaj ponownie, a następnie przesuń w dół → z powrotem do 1×. Przytrzymaj środek → menu prędkości. Gracz: kliknij dwukrotnie w lewo/prawo → −10 s / +10 s (sumuje), kliknij dwukrotnie środek → wypełnij ekran. Shorties: przesuń w lewo → profil twórcy.
HD: włączone
HD: wyłączone
HLS: brak strumienia
Historia
Nieaktywny
Offline · nie wymaga połączenia
Offline · pobrane filmy
Osiem
Nieprawidłowy identyfikator listy odtwarzania.
Nieprawidłowe dane uwierzytelniające.
Obraz w obrazie (PiP)
Nie można otworzyć kamery %@.
Nie udało się wczytać tego profilu.\nPociągnij w dół, aby spróbować ponownie.
Nie można załadować Shorties.\nSprawdź swoje połączenie.
Nie udało się utworzyć playlisty.
Nie udało się połączyć z serwerem logowania.
Nie udało się uzyskać strumienia wideo. %@
Dołącz obejrzany film
Dołącz obejrzany film: %@
Wstawka
Przerwane przez iOS
Na stronie logowania nie znaleziono tokenu zabezpieczającego.
Nie można uruchomić aparatu.
Kamera włącza się dopiero po dokonaniu wyboru.
Lista „Zapisane” jest już pusta.
Żądanie uwierzytelnienia nie powiodło się.
Odtwarzany film jest dodawany na żywo do Twojego nagrania (wszystko pozostaje w aplikacji). Dotyczy następnego nagrania.
Nie udało się dodać filmu.
Nie udało się przygotować filmu.
Film zostanie skopiowany do biblioteki zdjęć iPhone'a: ​​nie będzie już chroniony blokadą calcul'ette.
Film był za krótki lub praca kamery została przerwana.
Rozpocznij wyciszenie filmów
Nie można znaleźć pliku tego filmu.
Plik jest dzielony na części pobierane w tym samym czasie (jak Prism / IDM). Szybciej, gdy serwer ogranicza każde połączenie.
Nie można znaleźć pliku.
Tryb niskiej przepustowości (Ustawienia) wymusza 480p.
Serwer odmówił wykonania operacji.
Kelner odmówił ulubionemu.
Serwer odmawia pobierania fragmentów
Autoodtwarzanie
Odtwarzanie offline nie powiodło się. %@
Odtwarzanie nie powiodło się
Odtwarzanie nie powiodło się. %@
Odtwarzanie wideo
%@Film%@ zapisany%@ lokalnie na tym urządzeniu zostanie usunięty (nie ma to wpływu na Twoje ulubione online).
Obydwa
Obydwa aparaty
Obydwa aparaty: nieobsługiwane w tym iPhonie
Te dwa kody nie pasują do siebie. Zacznij od nowa.
Najwyżej oceniane
Opcje odtwarzania i wyświetlania powrócą do ustawień domyślnych. Twoje hasło i Twoje konto pozostaną nienaruszone.
Najczęściej oglądane
Pobieranie jest kontynuowane normalnie.
Pobrane filmy odtwarzają się bez połączenia z Kontem › Filmy offline. Pozostają w aplikacji (niewidoczne w Zdjęciach), szyfrowane (AES-256) pod neutralnymi nazwami i chronione blokadą. Inteligentne pobieranie: jest kontynuowane w tle, samoczynnie wznawiane po przerwaniu pobierania lub zamknięciu aplikacji i daje pierwszeństwo oglądanemu filmowi (tylko jednorazowo z niskim priorytetem lub wstrzymywane, jeśli połączenie jest słabe). Wiele połączeń: każdy film jest pobierany w kilku fragmentach jednocześnie, aby działać szybciej.
Bezpłatny
Wolny · %@ cyfr
Uwalnia %@
Zwalnia pamięć RAM i pamięć podręczną dysku
Link skopiowany
Link do subskrypcji niedostępny dla tego profilu.
Link do playlisty jest niedostępny.
Link wygasł (HTTP %@)
Link wygasł, zażądano nowego linku
Zagraj
Graj od początku
Graj i filmuj
Graj offline
Odtwórz wideo
Długość kodu
Długość dowolna: od %@ do %@ cyfr, następnie dotknij ✓. Otwierając aplikację, musisz także dotknąć ✓.
Ukrywa nawet ekran kodu podczas uruchamiania
Ukryj w przełączniku aplikacji na iOS
Ukryj lub pokaż podgląd
Moje nagrania
Moje filmy offline
Pauza
Odmowa mikrofonu: wideo zostanie nagrane bez dźwięku.
Najwyżej oceniane
Zalecane miniatury · nieskończone przewijanie
Tryb niskiej przepustowości
Zmień hasło
Modele
Moje konto
Hasło
Pomnóż
Nic nie zmieniaj
Dziewięć
Nazwa playlisty
Nie
Nie zalogowany
Nieobsługiwane na tym iPhonie
Nie, tylko aparat
Ocena
Min. ocena: %@
Minimalna ocena
Nowe łącze
Nowe połączenie…
Nowość dzisiaj
Nowy
Nowa playlista
Otwieranie…
Otwórz Ustawienia
Otwórz bezpośrednio w kalkulatorze
Otwórz szczegóły
Otwórz stronę wideo
Otwórz wideo
Otwórz profil %@
Otwórz ustawienia VPN na iOS
Strona wideo: %@.
Strona wideo niedostępna.
Strona wideo lub token są niedostępne.
Domyślne
Ustawienia
Udostępnij
Udostępnij…
Brak połączenia
Brak połączenia z Internetem
Nie jestem zainteresowany
Następnie gra automatyczna
Dla %@ filmów
W trakcie (lub tuż przed) filmem dotknij przycisku 🎥, aby filmować przednią, tylną lub obiema kamerami. Kamera włącza się tylko wtedy, gdy o to poprosisz.
Podczas korzystania z aplikacji
Podczas odtwarzania
Podczas „%@”
Trafność
Małe ruchome okienko podczas nagrywania
Szybka playlista konta
Najdłuższy
Najdłuższy
Plus lub minus
Najnowszy
Najczęściej oglądane
Popularne
Dla ciebie
Procent
Prywatny
Profil @%@
Postęp odtwarzania został usunięty.
Sugeruje pobrane filmy w przypadku utraty połączenia
Oferowane wyłącznie na ekranie kodu
Oferowane jako pierwsze w menu 🎥. Aparat włącza się dopiero po dotknięciu „Film”.
Chroń otwieranie aplikacji
Pobierz wstępnie
Pobranie wstępne (bufor)
Wstępne ładowanie miniatur
Preferencje zresetowane.
Przygotowuję połączenia…
Przygotowuję pobieranie…
Przygotowanie…
Ostrzegaj o komórkowej transmisji danych
Opublikowano w dniu %@
Jakość: %@str
Jakość: 480p (słabe połączenie)
Jakość: automatyczna
Jakość nagrywania
Jakość
Jakość pobierania
Jakość pobierania
Preferowana jakość wideo
Gdy rozpoczynasz odtwarzanie wideo, pobieranie w trybie offline daje pierwszeństwo odtwarzaniu, a następnie samoistnie wznawia.
Maksymalna ilość plików wideo pobranych wcześniej i przechowywanych na urządzeniu. Im jest większy, tym mniej zakłóceń na wolnym łączu.
Cztery
Odśwież sesję
Odśwież Shorties
Zwolnione podczas odtwarzania
Zwolnij
Ranga
Przycięcie czarnych pasków w formacie 16:9
Szukaj
Szukaj filmów, gwiazd, kanałów…
Sugerowane wyszukiwania
Zacznij od początku
Aby wznowić pobieranie, połącz się ponownie z Internetem.
Wstecz 10 s
Wypełnij ekran
Zmień nazwę
Wznawia każdy film od ostatniej pozycji (przycisk Zacznij od początku)
Wznów
Wznów od początku
Wznów tam, gdzie skończyłem
Wznów o %@
Wznawianie po zamknięciu aplikacji…
Automatyczne wznowienie
Wznawianie o %@ · Zacznij od nowa
Wznawianie…
Usuwa czarne paski z miniatur 4:3
Usuń z ulubionych
Usunięto z ulubionych
Usunięto z zapisanych filmów
Wróć
Opinia dotykowa
Pobierz ponownie
Sprawdź ponownie
Koralowa czerwień
Reakcja
Najnowsze
Spróbuj ponownie
Ustawienia
Ustawienia VPN
Zresetuj
Zresetuj preferencje
Zresetować preferencje?
Nieoczekiwana odpowiedź z serwera logowania.
Niestabilna sieć
Wynik
Subskrybuj
Dotyczy pojedynczego aparatu. Z obiema kamerami: maksymalnie 720p.
Wpis kodu
Najpierw wpisz swój aktualny kod.
Wprowadź %@-cyfrowy kod. Zostanie to potwierdzone automatycznie.
Wpisz termin lub przejdź do „Konta”, aby przeglądać gwiazdy, modele i kanały.
Wpisz swój kod, aby otworzyć aplikację.
Wpisz swój kod, a następnie dotknij ✓.
Wprowadź ponownie cyfry %@.
Wprowadź swój kod ponownie, a następnie dotknij ✓.
Zapisuję…
Zaloguj się
Zaloguj się na konto
Wyloguj się
Wylogować się?
Wyloguj się z konta
Zrezygnuj z subskrypcji
Zaloguj się ponownie
Wstępnie pobrane segmenty (maks. %@)
Siedem
Serwer: HTTP %@
Serwer zajęty (HTTP %@)
Sesja i pliki cookie zsynchronizowane.
Sesja wygasła — zaloguj się ponownie w zakładce Konto.
Ciemny
Wyłącz dźwięk
Dźwięk mikrofonu
Dźwięk mikrofonu: włączony
Dźwięk mikrofonu: wyłączony
Wyjście wideo niedostępne (kamera %@).
Odejmij
Gwiazdy i modele
Podąża za ustawieniami urządzenia
Usuń
Usunąć to nagranie?
Usuń pobieranie
Usunąć pobieranie?
Usunąć zapisane filmy?
Usuń wszystkie nagrania
Usunąć wszystkie nagrania?
Usuń wszystkie filmy offline
Usunąć wszystkie filmy offline?
Na stronie filmu kliknij „Pobierz offline” (przytrzymaj, aby wybrać jakość). W Shorties: przytrzymaj środek ekranu › „Pobierz offline”.\n\nPobrane filmy odtwarzają się bez połączenia.
Systemu
Tagi: %@
Bufor wideo został wyczyszczony.
Trendy
Dzisiejsze trendy
Przetestuj kalkulator wabika
Kliknij film, aby otworzyć jego stronę.
Stuknij, aby grać w trybie offline · przesuń w lewo, aby usunąć · przytrzymaj, aby uzyskać więcej opcji.
Kliknij, aby wstrzymać
Kliknij, aby wznowić
Zawsze tryb jasny
Zawsze tryb ciemny
Wszystko
Wszystkie pobieranie zostaje zawieszone podczas odtwarzania, a następnie samoczynnie wznowione.
Wyczyść wszystko
Wstrzymaj wszystko
Wznów wszystko
Usuń wszystko
Wszystko
Sortuj: %@
Sortuj według
Trzy
Pobiera resztę filmu z wyprzedzeniem — idealne rozwiązanie w przypadku słabych połączeń
Pobieranie aplikacji HLS nie jest możliwe na tym urządzeniu.
Pobieranie anulowane
Pobieranie już trwa
Pobieranie przerwane — dotknij, aby wznowić.
Rozpoczęto pobieranie · Konto › Filmy offline
Pobieranie rozpoczęte · znajdź je w Koncie › Filmy offline
Pobierz usunięte
Pobieranie podczas odtwarzania
Pobieram… %@
Pobierz
Pobierz offline
Pobierz offline (%@p)
Pobrano · %@
Nieprawidłowy adres URL uwierzytelniania.
Nieprawidłowy adres URL logowania.
Nieprawidłowy ulubiony adres URL.
Nieprawidłowy adres URL
Jeden
Tylko jedno pobieranie na raz, z niskim priorytetem, podczas odtwarzania.
Pojedyncze połączenie…
Domyślnie tylko filmy HD
Aby się zalogować, użyj adresu e-mail swojego konta (nie nazwy użytkownika).
Połączono z VPN
Połączenie VPN ✓
VPN spadł
VPN rozłączony
VPN rozłączony · dostępne filmy offline
Zewnętrzna sieć VPN
Wymagana weryfikacja dwuczynnikowa.
Potwierdź
Potwierdź kod
Blokada hasłem
Blokada hasłem wyłączona.
Zablokuj teraz
Podaj tytuł playlisty.
Wprowadź adres e-mail powiązany z Twoim kontem (nie nazwę użytkownika).
Wpisz otrzymany kod.
Proszę podać swój adres e-mail i hasło.
Opróżnij listę „Zapisanych”.
Wyczyść pamięć podręczną obrazów
Wyczyść bufor wideo
Wideo
Film dodany do playlisty
Oryginalne wideo
Duży film + miniatura kamery
Wstawka wideo
Wideo w trybie offline
Film niedostępny
Film pobrany
Filmy
Oryginalne filmy
Filmy profilowe
Filmy offline
Usunięto filmy offline.
Filmy, nagrania, miniatury i pamięć podręczna zaszyfrowane w trybie offline (AES-256) za pomocą klucza przechowywanego w pęku kluczy tego iPhone'a. Neutralne nazwy plików: przeglądanie plików aplikacji nic nie da się odczytać.
Lokalne filmy wideo zostały usunięte.
Filmy, gwiazdy, modele, kanały…
Fioletowy
Punkt dziesiętny
Prędkość
Szybkość odtwarzania
Szybkość i opcje
Zobacz
Zobacz szczegóły
Zobacz oryginalny film
Zobacz profil
Zobacz oryginalne filmy (%@)
Obejrzyj moje filmy offline
Tutaj pojawią się Twoje zapisane filmy.\nZaloguj się, aby odzyskać ulubione konta.
Twoje lokalnie zapisane filmy i hasło zostaną zachowane.
Twoje lokalnie zapisane filmy zostaną zachowane.
Twoja zewnętrzna sieć VPN właśnie się rozłączyła. Twoje połączenie nie jest już chronione.
Twoje połączenie ponownie przechodzi przez VPN.
Nie masz połączenia Wi-Fi. Pobrać mimo to?
Nie masz połączenia Wi-Fi. Film 720p często waży od 150 do 300 MB. Pobrać mimo to?
Jesteś offline
Jesteś offline — pobrane filmy są nadal dostępne.
Widoki
Sprawdzam…
Sprawdź przy uruchomieniu
Szybkie Wi-Fi: tylko jedno pobranie z niskim priorytetem. Słabe połączenie, komórkowe lub ładowanie wideo: wstrzymane, wznowione po zakończeniu odtwarzania.
Zero
tylna
obliczanie pozostałego czasu…
calcul'ette sprawdza, czy zewnętrzna sieć VPN jest aktywna (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Kontrola działa w tle zaraz po otwarciu aplikacji, nawet przed odblokowaniem; alert pojawia się zaraz po odblokowaniu. Brak komunikatu, jeśli VPN jest podłączony.
kanały
już
grać
Pozostało %@ min
Pozostało %@ min %@ s
Pozostało %@
Pozostało %@ godz. %@
pozostał ponad dzień
wideo
filmy
Za każdym razem, gdy aplikacja się otwiera
Polecane
O
Obejrzyj później
Nie udało się
Niepowodzenie: %@
Logowanie nie powiodło się.
Weryfikacja kodu nie powiodła się.
Pobieranie nie powiodło się
Transmisja nie powiodła się
Nie udało się — spróbuj ponownie
Nie można zapisać (miejsce w pamięci?) — dotknij, aby wznowić.
Równe
Szmaragd
Stan
Stan VPN
Stan konta
▶︎ %@ oryginalne filmy
▶︎ 1 oryginalny film
🔒 Kamera i mikrofon NIGDY nie włączają się same: tylko po dotknięciu 🎥 „Film” (przed filmem lub w jego trakcie). Czerwona kropka REC pozostaje widoczna, gdy są one aktywne, a nagrywanie zatrzymuje się automatycznie, jeśli opuścisz wideo, aplikacja przejdzie w tło lub się zablokuje. Filmy pozostają w aplikacji, zaszyfrowane, poza iCloud, nigdy nie są wysyłane przez Internet ani dodawane do Zdjęć bez Twojej zgody.
🔒 Prywatne: przechowywane tylko w aplikacji, szyfrowane przez iOS, nigdy nie wysyłane przez Internet ani nie dodawane do Zdjęć bez Twojej zgody i chronione blokadą.
Język interfejsu
Język
Tłumacz tytuły filmów
Tytuły filmów są tłumaczone przez Internet (Tłumacz Google). Pozostała część interfejsu jest tłumaczona lokalnie, bez połączenia.
Zmień język
Zastosuj
Zastosowano język.
Francuski
Systemowe (%@)
Interfejs jest tłumaczony lokalnie (nie wymaga połączenia). Tylko tytuły wideo mogą być tłumaczone przez Internet, jeśli opcja jest włączona.
Automat
Normalne
Pauza
Lista odtwarzania
Listy odtwarzania
Sugestie
Wersja
Góra
Shorties
Shortie
Gwiazdy
Wesprzyj projekt
Wesprzyj mnie na Ko-fi
Mój GitHub
Dziękuję za wsparcie ❤️
"""#,
        "ru": #"""
\n%@ доступен на iPhone
  Член  
  🏆 Отмеченный наградами  
 (не поддерживается)
 (рекомендуется)
 Нажмите ✓ для подтверждения.
 · уменьшенные данные
 · по умолчанию
%@ KB/s
%@ MB
%@ MB/s
%@ тыс. просмотров
%@миллионов просмотров
%@ MB
%@ MB/s
%@ GB
%@ (буфер)
%@ подписчиков
%@ показано
%@ заблокирован · проведите пальцем по ↓, чтобы вернуться к 1×
%@ заблокирован · нажмите еще раз + проведите по ↓ 1×
%@ бета (%@)
%@ цифр
%@ соединений
%@ ждёт
%@ в разработке
%@ в разработке (%@)
%@ приостановлено
%@ запись%@ · %@
%@ будет освобожден.
%@ будет освобожден. Это невозможно отменить.
Введено %@ из %@ цифр
%@ заблокирован · нажмите, чтобы отменить
%@ видео%@
%@ видео%@ в списке · офлайн-видео не затрагивается
%@ видео%@ доступно%@ без подключения.
%@ видео%@ · использовано %@
%@ видео
%@ видео, воспроизводимых во время записи, по порядку. Коснитесь видео, чтобы открыть его страницу.
%@ просмотров
%@ · %@ — Аккаунт › Мои записи
%@ · истекло время ожидания
%@ · проведите ↓, чтобы заблокировать
%@ · повторная попытка через %@ с.
%@ · нажмите, чтобы приостановить
%@ элемент%@ · %@ будет освобожден.
%@ — нажмите, чтобы возобновить.
%@ — неудачно после %@ попыток. Нажмите, чтобы возобновить.
%@p · удерживайте, чтобы выбрать качество
1 (выкл.)
1 ГБ (макс.)
1 камера
100% нативная версия iOS · 0 WebView
100 MB
1× · нормальная скорость
250 MB
2× заблокировано · нажмите еще раз + проведите по экрану ↓, чтобы 1×
2× · проведите пальцем по ↓, чтобы заблокировать
480p (экономия данных)
500 MB
720p: хороший баланс качества и места (≈ 150–300 МБ на 10 мин).
Подписки
Подписан на %@
Подписался ✓
Подписчики
Главная
Доступ запрещен
Доступ к камере запрещен. Разрешите это в Настройки › calcul'ette › Камера.
Включить или выключить звук
Добавить
Адрес электронной почты аккаунта
Показать предварительный просмотр
Показать или скрыть пароль
Не удалось добавить
Сервер отказался его добавить.
Добавляет изображение текущего видео к окончательной записи.
Добавить в избранное
Добавить в плейлист
Добавлено в избранное
Добавлено в сохраненные видео.
Добавлено в «%@»
Добавлено в «Посмотреть позже»
Оповещение после разблокировки, если VPN отключен
Оповещение, если VPN отключится
Отмена
Отменить загрузку
Предварительный просмотр: показано
Предварительный просмотр: скрыто
Предварительный просмотр камеры. Нажмите, чтобы увеличить, перетащите, чтобы переместить.
Внешний вид
Через 1 минуту
Через 5 минут
После прерывания, ошибки или закрытия приложения загрузка возобновляется с того места, где она была остановлена.
Задняя
Остановить запись
Остановить запись камеры
Остановитесь в конце видео
Не удалось собрать файл
Совет: удерживайте левую или правую сторону видео в два раза больше, затем проведите пальцем вниз, чтобы заблокировать его.
Минимум %@ цифр.
На данный момент Shorties нет в наличии.
Нет активного VPN
Внешний VPN не активен (Mullvad, NordVPN, Proton…). Ваше соединение не защищено.
В вашем аккаунте не обнаружено подписок.
В этом разделе ничего нет.
Нет записей
Никаких записей.
Поток не найден
Профиль не найден.
Нет результатов видео. Проверьте подключение или попробуйте другой термин.
VPN-туннель не обнаружен · нажмите, чтобы проверить еще раз
Нет подключения к Интернету. Загрузите видео, чтобы смотреть их офлайн.
Данные не получены
На данный момент предложений не найдено.
На данный момент трендов нет.
Нет видео
В этом плейлисте нет видео.
Нет офлайн-видео
Нет офлайн-видео.
Нет недавно воспроизведенных видео.\nВидео добавляется в историю только тогда, когда вы начинаете его воспроизводить.
Видео не отмечено
Для этой записи не отмечено видео
Для этого профиля видео не найдено.
Также в этом видео · %@аккаунт%@
Авто (рекомендуется 720p)
Автоматически (в зависимости от соединения)
Разрешить Face ID / Touch ID
Разрешите добавление фотографий в Настройки › calcul'ette › Фотографии.
Вперед на 1 мин.
Вперед 10 с
Фронтальная
Баннер «Вы офлайн»
Красные полосы: «Возобновить» и «Продолжить просмотр».
iOS Синий
Кнопка подписки или токен не найдены для этого профиля.
🎥 кнопка в плеере
Кэш изображений очищен.
Вычисление оставшегося времени…
Камера
%@ камера недоступна.
%@ камера не найдена.
Задняя камера
Фронтальная камера
Камера по умолчанию
Камера во время воспроизведения
Категория
Категория: %@
Категории: %@
Этот участник является частным и не принимает подписки.
Сотовая связь
Эта запись была сделана без идентифицированного видео.
Этот iPhone сейчас не может снимать обеими камерами.
Изменить тему
Каждое видео MP4 разделено на части, загружаемые параллельно. Если сервер отказывает, приложение само переключается обратно на одно соединение и уменьшает количество, если сервер перегружен. Применяется к следующим загрузкам.
Загрузка плейлиста…
Загрузка плейлистов…
Загрузка предложений…
Загрузка тенденций…
Загрузка полного профиля…
Загрузка…
Каналы
Цифра %@
Шифрование файлов
Выберите код
Пять
Светлая
Код на · %@
Текущий код
Код доступа
Код подтверждения
Неправильный код. Попробуйте еще раз.
Неверный код.
Как селфи
Аккаунт
Вошедший аккаунт: %@\nВаши локально сохраненные видео будут сохранены.
Аккаунт вышел из аккаунта.
Счета
Конфиденциальность
Подтвердите код
Подтвердите свой текущий код, чтобы отключить блокировку.
Войдите в систему, используя адрес электронной почты и пароль своей учетной записи, чтобы получить доступ к избранному, плейлистам, подпискам и истории.
Войдите, чтобы получить доступ к этому разделу.
Войдите в свою учетную запись на вкладке «Учетная запись», чтобы подписаться на %@.
Войдите в свою учетную запись, чтобы подписаться на %@.
Подключено
Вы вошли в систему успешно.
Подключено · %@
Войти
Вход в систему…
Не удалось подключиться к камере %@.
Соединение недоступно.\nПроверьте свою сеть и повторите попытку.
Медленное соединение, загрузка продолжается…
Соединение потеряно
Требуется вход
Соединений на видео
Сохраняет ваш пароль и вашу учетную запись
Продолжить
Продолжить просмотр
Копировать
Копировать ссылку
Акцентный цвет
Отключает звук по умолчанию при открытии плеера
Создатель
Не удалось создать
Создать (Частный)
Создать (публичный)
Создайте личный плейлист и добавьте в него это видео.
Хорошо, мы покажем вам это меньше.
В этом видео · %@аккаунт%@
В финальном видео: %@
Вернуться в онлайн
Запрашивает подтверждение перед загрузкой без Wi-Fi.
Два
Доступно офлайн
Доступно офлайн ✓
Доступно офлайн
Доступно офлайн · без VPN
Разделить
Данные %@
Мобильные данные
Продолжительность %@
Мин. продолжительность: %@ мин.
Минимальная продолжительность
Старт
Начать с %@
Расшифровка видео.
Расшифровка обеих камер.
Расшифровка и объединение обеих камер.
Декодирование: %@
Отключено
Уже доступно в Аккаунте › Офлайн-видео
Уже доступно офлайн
Запускается в разрешении 480p, чтобы избежать прерываний
Запускает видео сразу после открытия плеера
Отменил подписку на %@
Выкл.
Выкл.: «Фильм» остается в меню (удерживайте центр)
Разблокируйте с помощью Face ID или Touch ID
Разблокировать приложение
Стереть прогресс воспроизведения
Очистить запись
Удалить последнюю цифру
Зеркальный эффект (передняя камера)
Ожидание
Ожидание (идет воспроизведение)
Ожидание сети — возобновится автоматически
Ожидание сети…
В процессе
В очереди
Приостановлено во время воспроизведения — возобновится автоматически
Приостановлено · %@
Запись %@
Идет запись, %@
Запись не сохранена
Запись сохранена.
Записи удалены.
Сохранить
Сохранить в фотографии
Сохранить в фотографии?
Запись звука (микрофон)
Сохранено в фотографиях
Введите 6-значный код, отправленный на номер %@.
Ошибка
Ошибка HTTP %@
Ошибка чтения потока
Ошибка сети (%@)
Недостаточно места для видео (менее 500 МБ свободно).
Недостаточно места. Освободите место и нажмите, чтобы продолжить.
Требовать код
Не удалось экспортировать
Предыдущее выражение
Любимый
Не удалось добавить в избранное: %@
Любимое ✓
Избранное
Закрыть
Подробности
Нечитаемый зашифрованный файл
Файл не найден — нажмите, чтобы загрузить еще раз.
Загруженный файл не найден
Проводной
Фильм: %@
Съемка на обе камеры одновременно не поддерживается на этом iPhone (iPhone XS/XR или новее).
Фильм во время воспроизведения
Фильм во время воспроизведения — камера включается только сейчас
Фильтры
Размывает экран, когда выходишь из приложения
Делает прокрутку сетки более плавной
Видеопоток недоступен.
Держите эту скорость все время Shorties
Жесты (плеер и Shorties): удерживайте одну сторону видео → 2×. Не отпуская, проведите пальцем вниз → 2× заблокировано. После блокировки повторное удерживание ничего не меняет; удерживайте еще раз, затем проведите пальцем вниз → назад к 1×. Удерживайте центр → меню скорости. Игрок: дважды нажмите влево/вправо → −10 с / +10 с (суммируется), дважды коснитесь центра → заполните экран. Shorties: смахните влево → профиль автора.
HD: включено
HD: выкл.
HLS: нет потока
История
Оффлайн
Оффлайн · подключение не требуется
Офлайн · загруженные вами видео
Восемь
Неверный идентификатор плейлиста.
Неверные учетные данные.
Картинка в картинке (PiP)
Не удалось открыть камеру %@.
Не удалось загрузить этот профиль.\nПотяните вниз, чтобы повторить попытку.
Не удалось загрузить Shorties.\nПроверьте свое соединение.
Не удалось создать плейлист.
Не удалось связаться с сервером входа.
Не удалось получить видеопоток. %@
Включить просмотренное видео
Включить просмотренное видео: %@
Вставка
Прервано iOS
Токен безопасности не найден на странице входа.
Камера не могла запуститься.
Камера включается только после вашего выбора.
Список «Сохраненные» уже пуст.
Запрос аутентификации не выполнен.
Воспроизводимое видео добавляется в вашу запись в реальном времени (все остается в приложении). Применяется к следующей записи.
Видео не удалось добавить.
Видео не удалось подготовить.
Видео будет скопировано в библиотеку фотографий iPhone: оно больше не будет защищено блокировкой calcul'ette.
Видео было слишком коротким или работа камеры была прервана.
Начать видео с отключенным звуком
Файл этого видео не найден.
Файл разбит на загружаемые одновременно части (как Prism/IDM). Быстрее, когда сервер ограничивает каждое соединение.
Файл не найден.
Режим низкой пропускной способности (Настройки) обеспечивает разрешение 480p.
Сервер отказался выполнить операцию.
Сервер отказал фавориту.
Сервер отказывается скачивать по частям
Автозапуск
Офлайн-воспроизведение не удалось. %@
Воспроизведение не удалось
Воспроизведение не удалось. %@
Воспроизведение видео
%@ Видео,%@ сохраненное%@ локально на этом устройстве, будет удалено (ваше избранное в Интернете это не повлияет).
Оба
Обе камеры
Обе камеры: не поддерживаются на этом iPhone.
Два кода не совпадают. Начни заново.
Лучшие по рейтингу
Параметры воспроизведения и отображения вернутся к значениям по умолчанию. Ваш пароль и ваша учетная запись останутся нетронутыми.
Самые просматриваемые
Загрузки продолжаются нормально.
Загруженные видео воспроизводятся без подключения из Аккаунта › Видео в автономном режиме. Они остаются в приложении (невидимые в фотографиях), зашифрованы (AES-256) под нейтральными именами и защищены блокировкой. Умные загрузки: они продолжаются в фоновом режиме, возобновляются самостоятельно после отключения или закрытия приложения и отдают приоритет видео, которое вы смотрите (только по одному с низким приоритетом или приостанавливаются, если соединение слабое). Мультиподключение: каждое видео загружается сразу по несколько частей, чтобы идти быстрее.
Бесплатно
Бесплатно · %@ цифр
Бесплатно %@
Освобождает оперативную память и кэш диска
Ссылка скопирована
Ссылка на подписку недоступна для этого профиля.
Ссылка на плейлист недоступна.
Срок действия ссылки истек (HTTP %@)
Срок действия ссылки истек, запрошена новая ссылка
Играть
Играйте с самого начала
Играть и снимать
Играть оффлайн
Воспроизвести видео
Длина кода
Свободная длина: от %@ до %@ цифр, затем нажмите ✓. При открытии приложения вам также нужно будет нажать ✓.
Скрывает даже экран кода при запуске
Скрыть в переключателе приложений iOS
Скрыть или показать предварительный просмотр
Мои записи
Мои оффлайн видео
Пауза
Микрофон отключен: видео будет записываться без звука.
Лучшие по рейтингу
Рекомендуемые миниатюры · бесконечная прокрутка
Режим низкой пропускной способности
Изменить пароль
Модели
Мой аккаунт
Пароль
Умножить
Ничего не менять
Девять
Название плейлиста
Нет
Не авторизован
Не поддерживается на этом iPhone
Нет, только камера
Рейтинг
Мин. рейтинг: %@
Минимальный рейтинг
Новая ссылка
Новая ссылка…
Новое сегодня
Новый
Новый плейлист
Открытие…
Открыть настройки
Открыть прямо на калькуляторе
Открыть детали
Откройте страницу видео
Откройте видео
Открыть профиль %@
Откройте настройки iOS VPN
Страница видео: %@.
Страница видео недоступна.
Страница видео или токен недоступны.
По умолчанию
Настройки
Поделиться
Поделиться…
Нет связи
Нет подключения к Интернету
Не интересно
Автовоспроизведение дальше
Для %@ видео
Во время видео (или непосредственно перед ним) нажмите кнопку 🎥, чтобы снимать видео передней, задней или обеими камерами. Камера включается только тогда, когда вы просите.
Во время использования приложения
Во время воспроизведения
Во время «%@»
Актуальность
Небольшое подвижное окошко во время записи
Быстрый плейлист аккаунта
Самый длинный
Самый длинный
Плюс или минус
Новейший
Самые просматриваемые
Популярный
Для тебя
Процент
Частный
Профиль @%@
Ход воспроизведения очищен.
Предлагает загруженные видео при потере соединения.
Предлагается только на экране кода
Предлагается первым в 🎥 меню. Камера включается только при нажатии «Снимать».
Защитите открытие приложения
Предварительная загрузка
Предварительная загрузка (буфер)
Предварительная загрузка миниатюр
Настройки сброшены.
Подготовка соединений…
Подготовка загрузки…
Подготовка…
Предупреждать о мобильных данных
Опубликовано %@
Качество: %@р
Качество: 480p (слабая связь)
Качество: Авто
Качество записи
Shorties качество
Качество загрузки
Качество загрузки
Предпочтительное качество видео
Когда вы запускаете видео, автономная загрузка отдает приоритет воспроизведению, а затем возобновляется сама собой.
Максимальный объем видео, заранее загруженного и сохраненного на устройстве. Чем он больше, тем меньше прерываний на медленном соединении.
Четыре
Обновить сеанс
Обновить Shorties
Замедлено во время воспроизведения
Помедленнее
Ранг
Обрезка черных полос 16:9
Поиск
Поиск видео, звезд, каналов…
Предлагаемые поисковые запросы
Начни сначала
Повторно подключитесь к Интернету, чтобы возобновить загрузку.
Назад 10 с
Заполните экран
Переименовать
Возобновляет каждое видео с последней позиции (кнопка «Начать сначала»)
Резюме
Возобновить с самого начала
Возобновить с того места, где я остановился
Возобновить работу в %@
Возобновление после закрытия приложения…
Автоматическое резюме
Возобновление в %@ · Начать заново
Возобновление…
Удаляет черные полосы на миниатюрах формата 4:3.
Удалить из избранного
Удалено из избранного
Удалено из сохраненных видео.
Вернуться назад
Тактильная обратная связь
Загрузите еще раз
Проверьте еще раз
Кораллово-красный
Реакция
Недавние
Попробуйте еще раз
Настройки
Настройки VPN
Сброс
Сбросить настройки
Сбросить настройки?
Неожиданный ответ от сервера входа.
Нестабильная сеть
Результат
Подписаться
Применяется к одной камере. С обеими камерами: максимум 720p.
Ввод кода
Сначала введите текущий код.
Введите %@-значный код. Это будет подтверждено автоматически.
Введите термин или переключитесь на «Аккаунты», чтобы просмотреть звезд, моделей и каналы.
Введите свой код, чтобы открыть приложение.
Введите свой код, затем нажмите ✓.
Введите цифры %@ еще раз.
Введите свой код еще раз, затем нажмите ✓.
Сохранение…
Войти
Войдите в учетную запись
Выйти
Выйти?
Выйти из аккаунта
Отписаться
Войдите снова
Предварительно загруженные сегменты (максимум %@)
Семь
Сервер: HTTP %@
Сервер занят (HTTP %@)
Сеанс и файлы cookie синхронизированы.
Срок действия сеанса истек — войдите снова во вкладке «Аккаунт».
Тёмная
Звук выключен
Звук микрофона
Звук микрофона: включен
Звук микрофона: выключен
Видеовыход недоступен (камера %@).
Вычесть
Звезды и модели
Соответствует настройке устройства
Удалить
Удалить эту запись?
Удалить загрузку
Удалить загрузку?
Удалить сохраненные видео?
Удалить все записи
Удалить все записи?
Удалить все офлайн-видео
Удалить все офлайн-видео?
На странице видео нажмите «Скачать офлайн» (удерживайте, чтобы выбрать качество). В Shorties: удерживайте центр экрана › «Загрузить в автономном режиме».\n\nЗагруженные видео воспроизводятся без подключения.
Система
Теги: %@
Видеобуфер очищен.
Тенденции
Сегодняшние тенденции
Проверьте калькулятор приманки
Коснитесь видео, чтобы открыть его страницу.
Нажмите, чтобы играть в автономном режиме · проведите пальцем влево, чтобы удалить · удерживайте, чтобы увидеть дополнительные параметры.
Нажмите, чтобы приостановить
Нажмите, чтобы возобновить
Всегда светлый режим
Всегда темный режим
Все
Все загрузки приостанавливаются во время воспроизведения, а затем возобновляются сами собой.
Очистить все
Приостановить все
Возобновить все
Удалить все
Все
Сортировать: %@
Сортировать по
Три
Заранее загружает остальную часть видео — идеально для слабого соединения.
Загрузка HLS на этом устройстве невозможна.
Загрузка отменена
Загрузка уже идет
Загрузка прервана — нажмите, чтобы возобновить.
Загрузка началась · Аккаунт › Офлайн-видео
Загрузка началась · найти его в Аккаунте › Офлайн-видео
Загрузка удалена
Загрузки во время воспроизведения
Загрузка… %@
Скачать
Скачать офлайн
Скачать офлайн (%@p)
Загружено · %@
Неверный URL-адрес аутентификации.
Неверный URL-адрес для входа.
Неверный избранный URL.
Неверный URL-адрес
Один
Только одна загрузка за раз, с низким приоритетом, во время воспроизведения.
Одно подключение…
HD-видео только по умолчанию
Для входа используйте адрес электронной почты своей учетной записи (а не имя пользователя).
VPN подключено
VPN подключен ✓
VPN отключен
VPN отключен
VPN отключен · доступны офлайн-видео
Внешний VPN
Требуется двухфакторная верификация.
Подтвердить
Подтвердите код
Блокировка паролем
Блокировка паролем отключена.
Заблокировать сейчас
Пожалуйста, дайте название плейлисту.
Пожалуйста, введите адрес электронной почты, связанный с вашей учетной записью (а не ваше имя пользователя).
Пожалуйста, введите полученный код.
Пожалуйста, введите свой адрес электронной почты и пароль.
Очистить список «Сохраненные»
Очистить кеш изображений
Очистить видеобуфер
Видео
Видео добавлено в плейлист
Оригинальное видео
Большой значок видео + камеры
Видео-вставка
Оффлайн видео
Видео недоступно
Видео скачано
Видео
Оригинальные видео
Видео профиля
Оффлайн видео
Офлайн-видео удалены.
Автономные видео, записи, миниатюры и кэш зашифрованы (AES-256) с помощью ключа, хранящегося в связке ключей этого iPhone. Нейтральные имена файлов: ничего не читается при просмотре файлов приложения.
Локальные видео удалены.
Видео, звезды, модели, каналы…
Фиолетовый
Десятичная точка
Скорость
Скорость воспроизведения
Скорость и возможности
Посмотреть
Посмотреть детали
Посмотреть оригинальное видео
Посмотреть профиль
Посмотреть оригинальные видео (%@)
Посмотреть мои офлайн-видео
Здесь появятся сохраненные вами видео.\nВойдите, чтобы вернуть избранное в свой аккаунт.
Ваши локально сохраненные видео и ваш пароль будут сохранены.
Ваши локально сохраненные видео будут сохранены.
Ваш внешний VPN только что отключился. Ваше соединение больше не защищено.
Ваше соединение снова осуществляется через VPN.
Вы не подключены к Wi-Fi. Все равно скачать?
Вы не подключены к Wi-Fi. Видео 720p часто весит от 150 до 300 МБ. Все равно скачать?
Вы оффлайн
Вы не в сети — загруженные вами видео по-прежнему доступны.
Просмотры
Проверка…
Проверьте при запуске
Быстрый Wi-Fi: только одна загрузка с низким приоритетом. Слабое соединение, сотовая связь или загрузка видео: пауза, возобновление в конце воспроизведения.
Ноль
задняя
расчет оставшегося времени…
calcul'ette проверяет, активен ли внешний VPN (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Проверка запускается в фоновом режиме, как только приложение открывается, даже до его разблокировки; предупреждение появляется сразу после разблокировки. Нет сообщения, если VPN подключен.
каналы
уже
играя
осталось %@ мин.
Осталось %@ мин. %@ с.
%@ осталось
%@ ч. осталось %@
осталось больше суток
видео
видео
Каждый раз, когда приложение открывается
Рекомендуемые
О
Посмотреть позже
Не удалось
Не удалось: %@
Не удалось войти в систему.
Проверка кода не удалась.
Загрузка не удалась
Трансляция не удалась
Не удалось — попробуйте еще раз
Не удалось написать (место для хранения данных?) — нажмите, чтобы продолжить.
Равно
Изумрудный
Статус
Статус VPN
Статус аккаунта
▶︎ %@ оригинальных видео
▶︎ 1 оригинальное видео
🔒 Камера и микрофон НИКОГДА не включаются сами по себе: только при нажатии 🎥 «Снимать» (до или во время видео). Красная точка REC остается видимой, пока они активны, и запись автоматически останавливается, если вы выходите из видео, если приложение переходит в фоновый режим или блокируется. Видео остаются в приложении в зашифрованном виде, вне iCloud, никогда не отправляются через Интернет и не добавляются в «Фото» без вашего согласия.
🔒 Частное: хранится только в приложении, зашифровано iOS, никогда не отправляется через Интернет и не добавляется в фотографии без вашего согласия и защищено блокировкой.
Язык интерфейса
Язык
Перевести названия видео
Названия видео переведены через Интернет (Google Translate). Остальной интерфейс транслируется локально, без подключения.
Изменить язык
Применить
Язык применен.
Франсэ
Система (%@)
Интерфейс переводится локально (подключение не требуется). Если эта опция включена, через Интернет можно переводить только заголовки видео.
Авто
Нормальный
Пауза
Плейлист
Плейлисты
Предложения
Версия
Топ
Shorties
Shortie
Звезды
Поддержать проект
Поддержите меня на Ko-fi
Мой GitHub
Спасибо за вашу поддержку ❤️
"""#,
        "uk": #"""
\n%@ доступний на iPhone
  Член  
  🏆 Удостоєний нагород  
 (не підтримується)
 (рекомендовано)
 Натисніть ✓, щоб підтвердити.
 · зменшені дані
 · за замовчуванням
%@ KB/s
%@ MB
%@ MB/s
%@k переглядів
%@M переглядів
%@ MB
%@ MB/s
%@ GB
%@ (буфер)
%@ передплатників
Показано %@
%@ заблоковано · проведіть ↓, щоб повернутися до 1×
%@ заблоковано · натисніть знову + проведіть ↓ для 1×
%@ бета (%@)
%@ цифр
%@ підключень
%@ очікує
Виконується %@
Виконується %@ (%@)
%@ призупинено
%@ запис%@ · %@
%@ буде звільнено.
%@ буде звільнено. Це неможливо скасувати.
Введено %@ з %@ цифр
%@ заблоковано · торкніться, щоб скасувати
%@ відео%@
%@ відео%@ у списку · офлайн-відео не впливає
%@ відео%@ доступне%@ без підключення.
%@ відео%@ · %@ використано
%@ відео
%@ відео, відтворених під час запису, по порядку. Торкніться відео, щоб відкрити його сторінку.
Переглядів: %@
%@ · %@ — Обліковий запис › Мої записи
%@ · минув час очікування
%@ · проведіть ↓, щоб заблокувати
%@ · повторна спроба через %@ с
%@ · торкніться, щоб призупинити
%@ елемент%@ · %@ буде звільнено.
%@ — торкніться, щоб продовжити.
%@ — не вдалося після %@ спроб, торкніться, щоб продовжити.
%@p · утримуйте, щоб вибрати якість
1 (вимкнено)
1 Гб (макс.)
1 камера
100% рідна iOS · 0 WebView
100 MB
1× · нормальна швидкість
250 MB
2× заблоковано · натисніть знову + проведіть ↓ для 1×
2× · проведіть ↓, щоб заблокувати
480p (заощадження даних)
500 MB
720p: хороший баланс між якістю та простором (≈ 150–300 МБ на 10 хв).
Підписки
Підписано на %@
Підписався ✓
Підписники
Головна
Доступ заборонено
Доступ до камери заборонено. Дозвольте це в налаштуваннях › calcul'ette › Камера.
Увімкніть або вимкніть звук
Додати
Електронна адреса облікового запису
Показати попередній перегляд
Показати або приховати пароль
Не вдалося додати
Сервер відмовився його додати.
Додає зображення поточного відео до остаточного запису.
Додати в обране
Додати до списку відтворення
Додано до обраних
Додано до збережених відео
Додано до “%@”
Додано до «Переглянути пізніше»
Сповіщення після розблокування, якщо VPN відключено
Сповіщати, якщо VPN переривається
Скасувати
Скасувати завантаження
Попередній перегляд: показано
Попередній перегляд: приховано
Попередній перегляд камери. Торкніться, щоб збільшити, перетягніть, щоб перемістити.
Зовнішній вигляд
Через 1 хв
Через 5 хв
Після випадання, помилки або закриття програми завантаження відновлюється там, де воно було зупинено.
Задня
Зупинити запис
Зупинити запис камери
Зупиніться в кінці відео
Не вдалося зібрати файл
Порада: утримуйте ліву або праву сторону відео 2×, а потім проведіть пальцем униз, щоб заблокувати його.
Принаймні %@ цифр.
Зараз немає Shorties.
Немає активного VPN
Немає активних зовнішніх VPN (Mullvad, NordVPN, Proton…). Ваше з'єднання не захищено.
У вашому обліковому записі не знайдено підписок.
У цьому розділі нічого немає.
Немає записів
Немає записів.
Потік не знайдено
Профіль не знайдено.
Немає результатів відео. Перевірте підключення або спробуйте інший термін.
Тунель VPN не виявлено · натисніть, щоб перевірити знову
Немає підключення до Інтернету. Завантажуйте відео, щоб переглядати їх офлайн.
Немає даних
Зараз не знайдено пропозицій.
Зараз немає доступних трендів.
Немає відео
У цьому списку відтворення немає відео.
Немає офлайн-відео
Немає офлайн-відео.
Немає нещодавно відтворених відео.\nВідео додається в історію лише тоді, коли ви починаєте його відтворювати.
Відео не помічено
Немає відео для цього запису
Для цього профілю не знайдено відео.
Також у цьому відео · %@ обліковий запис%@
Авто (рекомендовано 720p)
Автоматично (на основі підключення)
Дозволити Face ID / Touch ID
Дозвольте додавати фотографії в налаштуваннях › calcul'ette › фотографії.
Вперед на 1 хв
Вперед 10 с
Фронтальна
Банер «Ви поза мережею».
Червоні смуги, «Продовжити» та «Продовжити перегляд»
iOS Blue
Для цього профілю не знайдено кнопку або маркер підписки.
🎥 кнопка в плеєрі
Кеш зображень очищено.
Розрахунок часу, що залишився…
Камера
Камера %@ недоступна.
Камера %@ не знайдена.
Задня камера
Фронтальна камера
Камера за замовчуванням
Камера під час відтворення
Категорія
Категорія: %@
Категорії: %@
Цей учасник є приватним і не приймає підписки.
Стільниковий
Цей запис зроблено без ідентифікованого відео.
Цей iPhone зараз не може знімати обома камерами.
Змінити тему
Кожне MP4 відео розбивається на частини, які завантажуються паралельно. Якщо сервер відмовляється, програма сама повертається до одного підключення та зменшує кількість, якщо сервер насичений. Застосовується до наступних завантажень.
Завантаження списку відтворення…
Завантаження списків відтворення…
Завантаження пропозицій…
Завантаження тенденцій…
Завантаження повного профілю…
Завантаження…
Канали
Цифра %@
Шифрування файлів
Виберіть код
П'ять
Світла
Код на · %@
Поточний код
Пароль
Код підтвердження
Неправильний код. Спробуйте знову.
Невірний код.
Як селфі
Акаунт
Ви ввійшли в обліковий запис: %@\nВаші локально збережені відео будуть збережені.
Ви вийшли з облікового запису.
Облікові записи
Конфіденційність
Підтвердьте код
Щоб вимкнути блокування, підтвердьте поточний код.
Увійдіть, використовуючи адресу електронної пошти та пароль свого облікового запису, щоб повернути свої улюблені, списки відтворення, підписки та історію.
Увійдіть, щоб отримати доступ до цього розділу.
Увійдіть у свій обліковий запис на вкладці «Обліковий запис», щоб підписатися на %@.
Увійдіть до свого облікового запису, щоб підписатися на %@.
Підключено
Успішно ввійшли.
Підключено · %@
Увійдіть
Вхід…
Не вдалося підключитися до камери %@.
Підключення недоступне.\nПеревірте мережу та повторіть спробу.
Повільне з’єднання, завантаження триває…
З'єднання втрачено
Потрібен вхід
Підключення до відео
Зберігає ваш пароль і обліковий запис
Продовжити
Продовжити перегляд
Копія
Копіювати посилання
Акцентний колір
За умовчанням вимикає звук, коли відкривається плеєр
Творець
Не вдалося створити
Створити (приватне)
Створити (загальнодоступний)
Створіть приватний список відтворення та додайте до нього це відео.
Добре, ми будемо показувати вам менше цього.
У цьому відео · %@ обліковий запис%@
У останньому відео: %@
Знову онлайн
Запитує підтвердження перед завантаженням без Wi-Fi
Два
Доступний офлайн
Доступно офлайн ✓
Доступний офлайн
Доступно офлайн · без VPN
Розділити
Дані %@
Мобільні дані
Тривалість %@
Мін. тривалість: %@ хв
Мінімальна тривалість
Старт
Початок о %@
Розшифровка відео.
Розшифровка обох камер.
Розшифровка та об'єднання обох камер.
Декодування: %@
Відключено
Уже доступно в обліковому записі › Офлайн-відео
Уже доступний офлайн
Починається з роздільною здатністю 480p, щоб уникнути перерв
Запускає відео, щойно відкривається плеєр
Скасовано підписку на %@
Вимкнено
Вимкнено: «Фільм» залишається в меню (утримуйте центр)
Розблокувати за допомогою Face ID або Touch ID
Розблокуйте програму
Стерти прогрес відтворення
Очистити запис
Видалити останню цифру
Дзеркальний ефект (фронтальна камера)
Очікування
Очікування (відтворення триває)
Очікування мережі — відновиться автоматично
Очікування мережі…
В роботі
У черзі
Призупинено під час відтворення — відновиться автоматично
Призупинено · %@
Запис %@
Триває запис, %@
Запис не збережено
Запис збережено
Записи видалено.
Зберегти
Зберегти до фотографій
Зберегти у фото?
Запис звуку (мікрофон)
Збережено у фото
Введіть 6-значний код, надісланий на номер %@.
Помилка
Помилка HTTP %@
Помилка читання потоку
Помилка мережі (%@)
Недостатньо місця для зйомки (вільно менше 500 МБ).
Недостатньо пам’яті — звільніть місце та торкніться, щоб продовжити.
Вимагати код
Не вдалося експортувати
Попередній вираз
Улюблений
Не вдалося додати до вибраного: %@
Улюблений ✓
Вибране
Закрити
Подробиці
Нечитабельний зашифрований файл
Файл не знайдено — натисніть, щоб завантажити знову.
Завантажений файл не знайдено
Провідний
Фільм: %@
Зйомка обома камерами одночасно не підтримується на цьому iPhone (iPhone XS / XR або новіше).
Фільм під час відтворення
Фільм під час відтворення — камера включається тільки зараз
Фільтри
Розмиває екран, коли ви виходите з програми
Робить прокручування сітки більш плавним
Відеопотік недоступний.
Зберігайте цю швидкість для всіх Shorties
Жести (програвач і Shorties): тримайте одну сторону відео → 2×. Не відпускаючи, проведіть пальцем вниз → 2× заблоковано. Після блокування повторне утримання нічого не змінює; утримуйте ще раз, а потім проведіть пальцем вниз → назад до 1×. Утримуйте центр → меню швидкості. Гравець: двічі торкніться ліворуч/праворуч → −10 с / +10 с (додається), двічі торкніться центру → заповніть екран. Shorties: проведіть ліворуч → профіль творця.
HD: увімкнено
HD: вимкнено
HLS: немає потоку
Історія
Офлайн
Офлайн · підключення не потрібне
Офлайн · завантажені відео
Вісім
Недійсний ідентифікатор списку відтворення.
Недійсні облікові дані.
Картинка в картинці (PiP)
Не вдалося відкрити камеру %@.
Не вдалося завантажити цей профіль.\nПотягніть вниз, щоб повторити спробу.
Не вдалося завантажити Shorties.\nПеревірте підключення.
Не вдалося створити список відтворення.
Не вдалося підключитися до сервера входу.
Не вдалося отримати відеопотік. %@
Включити переглянуте відео
Включити переглянуте відео: %@
Врізка
Перервано iOS
Маркер безпеки не знайдено на сторінці входу.
Не вдалося запустити камеру.
Камера вмикається лише після вибору.
Список «Збережено» вже порожній.
Запит на автентифікацію не виконано.
Відео, яке відтворюється, додається до вашого запису в реальному часі (все залишається в додатку). Застосовується до наступного запису.
Не вдалося додати відео.
Не вдалося підготувати відео.
Відео буде скопійовано в бібліотеку фотографій iPhone: воно більше не буде захищене блокуванням calcul'ette.
Відео було занадто коротким, або камера переривалася.
Почати відео без звуку
Не вдається знайти файл цього відео.
Файл розбивається на частини, які завантажуються одночасно (наприклад, Prism / IDM). Швидше, коли сервер обмежує кожне з’єднання.
Файл не знайдено.
Режим низької пропускної здатності (Налаштування) примусово вмикає 480p.
Сервер відмовив у виконанні операції.
Сервер відмовив фавориту.
Сервер відмовляється від поштучного завантаження
Автовідтворення
Помилка офлайн-відтворення. %@
Помилка відтворення
Помилка відтворення. %@
Відтворення відео
%@Відео%@, збережене%@ локально на цьому пристрої, буде видалено (це не вплине на ваші онлайн-вибрані).
Обидва
Обидві камери
Обидві камери: не підтримуються на цьому iPhone
Два коди не збігаються. Почніть знову.
Найвищий рейтинг
Параметри відтворення та відображення повернуться до стандартних значень. Ваш пароль і обліковий запис залишаться недоторканими.
Найпопулярніші
Завантаження тривають у звичайному режимі.
Завантажені відео відтворюються без з’єднання з облікового запису › Офлайн-відео. Вони залишаються в програмі (невидимі у Photos), зашифровані (AES-256) під нейтральними іменами та захищені замком. Інтелектуальні завантаження: вони тривають у фоновому режимі, відновлюються самостійно після вимкнення чи закриття програми та надають пріоритет відео, яке ви переглядаєте (лише по одному за низьким пріоритетом або призупиняється, якщо з’єднання слабке). Мультиз'єднання: кожне відео завантажується відразу кількома частинами, щоб швидше.
Безкоштовно
Безкоштовно · %@ цифр
Звільняє %@
Звільняє оперативну пам'ять і дисковий кеш
Посилання скопійовано
Посилання для підписки недоступне для цього профілю.
Посилання на список відтворення недоступне.
Термін дії посилання закінчився (HTTP %@)
Термін дії посилання закінчився, запит на нове посилання
Грати
Грайте з самого початку
Грати і знімати
Грати офлайн
Відтворити відео
Довжина коду
Вільна довжина: від %@ до %@ цифр, потім натисніть ✓. Відкриваючи програму, вам також потрібно торкнутися ✓.
Приховує навіть екран коду під час запуску
Сховати в перемикачі програм iOS
Сховати або показати попередній перегляд
Мої записи
Мої офлайн відео
Пауза
Відмовлено в мікрофоні: відео буде записане без звуку.
Найвищий рейтинг
Рекомендовані мініатюри · нескінченна прокрутка
Режим низької пропускної здатності
Змінити пароль
Моделі
Мій рахунок
Пароль
Помножити
Нічого не змінювати
Дев'ять
Назва списку відтворення
Немає
Ви не ввійшли
Не підтримується на цьому iPhone
Ні, тільки камера
Рейтинг
Мін. рейтинг: %@
Мінімальний рейтинг
Нове посилання
Нове посилання…
Нове сьогодні
Новий
Новий список відтворення
Відкриття…
Відкрийте налаштування
Відкрийте безпосередньо в калькуляторі
Відкрити деталі
Відкрийте сторінку відео
Відкрийте відео
Відкрийте профіль %@
Відкрийте налаштування iOS VPN
Сторінка відео: %@.
Сторінка відео недоступна.
Сторінка відео або маркер недоступні.
За замовчуванням
Налаштування
Поділіться
Поділитися…
Немає зв'язку
Немає підключення до Інтернету
Не цікавить
Далі автовідтворення
Для %@ відео
Під час (або безпосередньо перед) відео торкніться кнопки 🎥, щоб знімати за допомогою передньої, задньої або обох камер. Камера вмикається лише тоді, коли ви запитуєте.
Під час використання програми
Під час відтворення
Під час “%@”
Актуальність
Невелике рухоме вікно під час запису
Швидкий плейлист облікового запису
Найдовший
Найдовший
Плюс-мінус
Найновіший
Найпопулярніші
Популярний
Для тебе
Відсоток
Приватний
профіль @%@
Хід відтворення стерто.
Пропонує завантажені відео, коли з’єднання втрачено
Пропонується лише на екрані коду
Пропонується першим у 🎥 меню. Камера вмикається лише тоді, коли ви натискаєте «Фільм».
Захистити відкриття програми
Попереднє завантаження
Попереднє завантаження (буфер)
Попереднє завантаження мініатюр
Скидання налаштувань.
Підготовка підключень…
Підготовка завантаження…
Підготовка…
Попереджати про мобільні дані
Опубліковано %@
Якість: %@стор
Якість: 480p (слабке з'єднання)
Якість: Авто
Якість запису
Shorties якість
Якість завантаження
Якість завантаження
Бажана якість відео
Коли ви починаєте відео, офлайн-завантаження надають пріоритет відтворенню, а потім відновлюються самостійно.
Максимальний обсяг відео, завантажений заздалегідь і збережений на пристрої. Чим він більший, тим менше переривань при повільному з'єднанні.
Чотири
Оновити сеанс
Оновити Shorties
Сповільнюється під час відтворення
Сповільнити
Ранг
16:9 кадрування чорних смуг
Пошук
Пошук відео, зірок, каналів…
Пропоновані пошуки
Почніть спочатку з початку
Повторно підключіться до Інтернету, щоб відновити це завантаження.
Назад 10 с
Заповнити весь екран
Перейменувати
Відновлення кожного відео з останньої позиції (кнопка «Почати спочатку»)
Резюме
Відновити з самого початку
Відновити там, де я зупинився
Відновити в %@
Відновлення після закриття програми…
Автоматичне резюме
Відновлення о %@ · Почніть спочатку
Відновлення...
Усуває чорні смуги на мініатюрах 4:3
Видалити з вибраного
Видалено з вибраного
Видалено зі збережених відео
Іди назад
Тактильний зворотний зв'язок
Завантажте знову
Перевірте ще раз
Коралово-червоний
Реакція
Останні
Спробуйте знову
Налаштування
Налаштування VPN
Скинути
Скинути налаштування
Скинути налаштування?
Неочікувана відповідь від сервера входу.
Нестабільна мережа
Результат
Підпишіться
Застосовується до однієї камери. З обома камерами: максимум 720p.
Введення коду
Спочатку введіть поточний код.
Введіть %@-значний код. Це буде підтверджено автоматично.
Введіть термін або перейдіть до «Облікових записів», щоб досліджувати зірок, моделей і канали.
Введіть свій код, щоб відкрити програму.
Введіть свій код і натисніть ✓.
Введіть свої %@ цифри ще раз.
Введіть код ще раз і торкніться ✓.
Збереження…
Увійдіть
Увійдіть в обліковий запис
Вийти
Вийти?
Вийти з облікового запису
Відписатися
Увійдіть знову
Попередньо завантажені сегменти (макс. %@)
Сім
Сервер: HTTP %@
Сервер зайнятий (HTTP %@)
Сеанс і файли cookie синхронізовано.
Сеанс закінчився — увійдіть ще раз на вкладці Обліковий запис.
Темна
Звук вимкнено
Звук мікрофона
Звук мікрофона: увімк
Звук мікрофона: вимкнено
Відеовихід недоступний (%@ камера).
Відняти
Зірки та моделі
Слідкує за налаштуваннями пристрою
Видалити
Видалити цей запис?
Видалити завантаження
Видалити завантаження?
Видалити збережені відео?
Видалити всі записи
Видалити всі записи?
Видалити всі офлайн-відео
Видалити всі офлайн-відео?
На сторінці відео натисніть «Завантажити офлайн» (утримуйте, щоб вибрати якість). У Shorties: утримуйте центр екрана › «Завантажити офлайн».\n\nЗавантажені відео відтворюються без підключення.
Система
Теги: %@
Буфер відео очищено.
В тренді
Сучасні тренди
Перевірте калькулятор приманки
Торкніться відео, щоб відкрити його сторінку.
Торкніться, щоб грати офлайн · проведіть пальцем ліворуч, щоб видалити · утримуйте, щоб отримати додаткові параметри.
Торкніться, щоб призупинити
Торкніться, щоб відновити
Завжди легкий режим
Завжди темний режим
Все
Усі завантаження призупиняються під час відтворення, а потім відновлюються самостійно.
Очистити все
Призупинити все
Відновити все
Видалити все
Все
Сортувати: %@
Сортувати за
Три
Завантажує решту відео заздалегідь — ідеально підходить для слабких з’єднань
HLS завантаження неможливе на цьому пристрої.
Завантаження скасовано
Завантаження вже триває
Завантаження перервано — торкніться, щоб продовжити.
Завантаження розпочато · Обліковий запис › Офлайн-відео
Завантаження розпочато · знайдіть його в обліковому записі › Офлайн-відео
Завантаження видалено
Завантаження під час відтворення
Завантаження… %@
Завантажити
Завантажити офлайн
Завантажити офлайн (%@p)
Завантажено · %@
Недійсна URL-адреса автентифікації.
Недійсна URL-адреса входу.
Недійсна URL-адреса вибраного.
Недійсний URL
Один
Лише одне завантаження за раз, із низьким пріоритетом, під час відтворення.
Єдине підключення…
Лише HD відео за замовчуванням
Для входу використовуйте електронну адресу свого облікового запису (а не ім’я користувача).
VPN підключено
VPN підключено ✓
VPN перервано
VPN відключено
VPN відключено · доступні офлайн-відео
Зовнішній VPN
Необхідна двофакторна перевірка.
Підтвердити
Підтвердьте код
Блокування паролем
Блокування паролем вимкнено.
Заблокуйте зараз
Будь ласка, дайте назву списку відтворення.
Введіть адресу електронної пошти, пов’язану з вашим обліковим записом (а не ім’я користувача).
Будь ласка, введіть отриманий код.
Будь ласка, введіть адресу електронної пошти та пароль.
Очистіть список «Збережені».
Очистити кеш зображень
Очистити буфер відео
Відео
Відео додано до списку відтворення
Оригінальне відео
Велике відео + мініатюра камери
Відео вставка
Офлайн відео
Відео недоступне
Відео завантажено
Відео
Оригінальні відео
Профільне відео
Офлайн відео
Офлайн-відео видалено.
Офлайн-відео, записи, мініатюри та кеш зашифровано (AES-256) за допомогою ключа, який зберігається в брелоку цього iPhone. Нейтральні імена файлів: нічого не читається під час перегляду файлів програми.
Місцеві відео видалено.
Відео, зірки, моделі, канали…
Фіолетовий
Десяткова точка
Швидкість
Швидкість відтворення
Швидкість і параметри
Переглянути
Переглянути деталі
Переглянути оригінальне відео
Переглянути профіль
Переглянути оригінальні відео (%@)
Переглянути мої офлайн-відео
Тут з’являться ваші збережені відео.\nУвійдіть, щоб повернутися до вибраного облікового запису.
Ваші локально збережені відео та ваш пароль буде збережено.
Ваші локально збережені відео будуть збережені.
Ваш зовнішній VPN щойно від’єднався. Ваше з'єднання більше не захищене.
Ваше з’єднання знову відбувається через VPN.
Ви не підключені до Wi-Fi. Все одно завантажити?
Ви не підключені до Wi-Fi. Відео 720p часто важить від 150 до 300 Мб. Все одно завантажити?
Ви офлайн
Ви офлайн — завантажені відео все ще доступні.
Перегляди
Перевірка…
Перевірте при запуску
Швидкий Wi-Fi: лише одне завантаження з низьким пріоритетом. Слабке з’єднання, стільниковий зв’язок або завантаження відео: призупинено, відновлено в кінці відтворення.
Нуль
задня
розрахунок часу, що залишився...
calcul'ette перевіряє, чи активна зовнішня VPN (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Перевірка виконується у фоновому режимі, щойно програма відкривається, навіть до розблокування; сповіщення з'являється одразу після розблокування. Немає повідомлення, якщо VPN підключено.
канали
вже
граючи
Залишилося %@ хв
Залишилося %@ хв %@ с
Залишилося %@
Залишилося %@ год %@
залишилось більше доби
відео
відео
Щоразу, коли програма відкривається
Рекомендовані
Про
Дивитися пізніше
Не вдалося
Помилка: %@
Помилка входу.
Не вдалося перевірити код.
Помилка завантаження
Потік не вдалося
Не вдалося — спробуйте ще раз
Не вдалося записати (місце для зберігання?) — торкніться, щоб продовжити.
Дорівнює
Смарагдовий
Статус
Статус VPN
Статус рахунку
▶︎ %@ оригінальних відео
▶︎ 1 оригінальне відео
🔒 Камера та мікрофон НІКОЛИ не вмикаються самі по собі: лише коли ви натискаєте 🎥 «Фільм» (перед або під час відео). Червона крапка REC залишається видимою, поки вони активні, а запис припиняється автоматично, якщо ви залишаєте відео, якщо програма переходить у фоновий режим або блокується. Відео залишаються в програмі, зашифровані, поза iCloud, ніколи не надсилаються через Інтернет і не додаються до фотографій без вашої згоди.
🔒 Приватне: зберігається лише в програмі, зашифровано iOS, ніколи не надсилається через Інтернет і не додається до фотографій без вашої згоди та захищено замком.
Мова інтерфейсу
Мова
Перекласти назви відео
Назви відео перекладаються через Інтернет (Google Translate). Решта інтерфейсу перекладається локально, без підключення.
Змінити мову
Застосувати
Мова застосована.
Français
Система (%@)
Інтерфейс перекладається локально (підключення не потрібне). Якщо цю опцію ввімкнено, через Інтернет можна перекладати лише заголовки відео.
Авто
Нормальний
Пауза
Список відтворення
Списки відтворення
Пропозиції
Версія
Топ
Shorties
Shortie
Зірки
Підтримати проєкт
Підтримайте мене на Ko-fi
Мій GitHub
Дякую за вашу підтримку ❤️
"""#,
        "tr": #"""
\n%@ iPhone'da mevcut
  Üye  
  🏆 Ödüllü  
 (desteklenmiyor)
 (önerilir)
 Onaylamak için ✓'ye dokunun.
 · azaltılmış veriler
 · varsayılan
%@ KB/s
%@ MB
%@ MB/s
%@k görüntüleme
%@M görüntüleme
%@ MB
%@ MB/s
%@ GB
%@ (arabellek)
%@ abone
%@ gösterildi
%@ kilitli · 1×'e dönmek için ↓ kaydırın
%@ kilitli · tekrar basın + 1× boyunca ↓ kaydırın
%@ beta (%@)
%@ rakam
%@ bağlantı
%@ bekliyor
%@ devam ediyor
%@ devam ediyor (%@)
%@ duraklatıldı
%@ kayıt%@ · %@
%@ serbest bırakılacak.
%@ serbest bırakılacak. Bu geri alınamaz.
%2$@ basamaktan %1$@ tanesi girildi
%@ kilitli · iptal etmek için dokunun
%@ video%@
Listedeki %@ video%@ · çevrimdışı videolar etkilenmez
Bağlantı olmadan %@ video%@ kullanılabilir%@.
%@ video%@ · %@ kullanıldı
%@ video
Kayıt sırasında sırayla %@ video oynatıldı. Sayfasını açmak için bir videoya dokunun.
%@ görüntüleme
%@ · %@ — Hesap › Kayıtlarım
%@ · zaman aşımına uğradı
%@ · kilitlemek için ↓ kaydırın
%@ · %@ saniye içinde yeniden deneniyor
%@ · duraklatmak için dokunun
%@ öğe%@ · %@ serbest bırakılacak.
%@ — devam etmek için dokunun.
%@ — %@ denemeden sonra başarısız oldu, devam etmek için dokunun.
%@p · kaliteyi seçmek için basılı tutun
1 (kapalı)
1 GB (maks.)
1 kamera
%100 yerel iOS · 0 WebView
100 MB
1× · normal hız
250 MB
2× kilitli · tekrar basın + 1× için ↓ kaydırın
2× · kilitlemek için ↓ kaydırın
480p (Veri tasarrufu)
500 MB
720p: kalite ve alan arasında iyi bir denge (10 dakika boyunca ≈ 150–300 MB).
Abonelikler
%@ abonesi olundu
Abone olundu ✓
Aboneler
Ana sayfa
Erişim reddedildi
Kamera erişimi reddedildi. Buna Ayarlar › calcul'ette › Kamera bölümünden izin verin.
Sesi aç veya kapat
Ekle
Hesap e-posta adresi
Önizlemeyi göster
Şifreyi göster veya gizle
Eklenemedi
Sunucu eklemeyi reddetti.
Geçerli videonun resmini son kayda ekler.
Favorilere ekle
Çalma listesine ekle
Favorilere eklendi
Kaydedilen videolara eklendi
“%@” öğesine eklendi
"Sonra izle" listesine eklendi
VPN bağlantısı kesilirse kilit açıldıktan sonra uyarı
VPN düşerse uyar
İptal
İndirmeyi iptal et
Önizleme: gösterildi
Önizleme: gizli
Kamera önizlemesi. Büyütmek için dokunun, taşımak için sürükleyin.
Görünüm
1 dakika sonra
5 dakika sonra
Bir kesinti, bir hata veya uygulamanın kapatılmasından sonra indirme işlemi kaldığı yerden devam eder.
Arka
Kaydı durdur
Kamera kaydını durdur
Videonun sonunda dur
Dosya birleştirilemedi
İpucu: Videonun sol veya sağ tarafını 2× basılı tutun, ardından kilitlemek için aşağı kaydırın.
En az %@ rakam.
Şu anda Shorties mevcut değil.
Etkin VPN yok
Aktif harici VPN yok (Mullvad, NordVPN, Proton…). Bağlantınız korunmuyor.
Hesabınızda abonelik bulunamadı.
Bu bölümde hiçbir şey yok.
Kayıt yok
Kayıt yok.
Akış bulunamadı
Profil bulunamadı.
Video sonucu yok. Bağlantınızı kontrol edin veya başka bir terim deneyin.
VPN tüneli algılanmadı · tekrar kontrol etmek için dokunun
İnternet bağlantısı yok. Çevrimdışı izlemek için videoları indirin.
Veri alınmadı
Şu anda hiçbir öneri bulunamadı.
Şu anda mevcut trend yok.
Video yok
Bu oynatma listesinde video yok.
Çevrimdışı video yok
Çevrimdışı video yok.
Yakın zamanda oynatılan video yok.\nBir video yalnızca oynatmaya başladığınızda geçmişe eklenir.
Hiçbir video belirtilmedi
Bu kayıt için herhangi bir video belirtilmedi
Bu profil için video bulunamadı.
Bu videoda ayrıca · %@ hesap%@
Otomatik (720p önerilir)
Otomatik (bağlantıya göre)
Face ID / Touch ID'e izin ver
Ayarlar › calcul'ette › Fotoğraflar'a giderek fotoğraf eklemeye izin verin.
1 dakika ileri sar
10 saniye ileri
Ön
"Çevrimdışısınız" banner'ı
Kırmızı çubuklar, "Devam Et" ve "İzlemeye devam et"
iOS Mavi
Bu profil için abone ol düğmesi veya belirteci bulunamadı.
🎥 oynatıcıdaki düğme
Resim önbelleği temizlendi.
Kalan süre hesaplanıyor…
Kamera
%@ kamera kullanılamıyor.
%@ kamera bulunamadı.
Arka kamera
Ön kamera
Varsayılan kamera
Oynatma sırasında kamera
Kategori
Kategori: %@
Kategoriler: %@
Bu üye özeldir ve abonelik kabul etmemektedir.
Hücresel
Bu kayıt, kimliği belirlenen bir video olmadan yapılmıştır.
Bu iPhone şu anda her iki kamerayla da çekim yapamıyor.
Temayı değiştir
Her MP4 video paralel olarak indirilen parçalara bölünür. Sunucu reddederse uygulama kendi başına tek bağlantıya geri döner ve sunucu doygunluğa ulaşmışsa sayıyı düşürür. Sonraki indirmeler için geçerlidir.
Oynatma listesi yükleniyor…
Çalma listeleriniz yükleniyor…
Öneriler yükleniyor…
Trendler yükleniyor…
Tam profil yükleniyor…
Yükleniyor…
Kanallar
%@ rakamı
Dosya şifreleme
Bir kod seçin
Beş
Açık
Kod açık · %@
Geçerli kod
Şifre
Doğrulama kodu
Yanlış kod. Tekrar deneyin.
Geçersiz kod.
Bir selfie gibi
Hesap
Oturum açılmış hesap: %@\nYerel olarak kaydedilen videolarınız saklanacaktır.
Hesap oturumu kapatıldı.
Hesaplar
Gizlilik
Kodu onayla
Kilidi kapatmak için mevcut kodunuzu onaylayın.
Favorilerinizi, çalma listelerinizi, aboneliklerinizi ve geçmişinizi geri almak için hesap e-postanız ve şifrenizle oturum açın.
Bu bölüme erişmek için oturum açın.
%@'e abone olmak için Hesap sekmesinde hesabınızda oturum açın.
%@'e abone olmak için hesabınızda oturum açın.
Bağlı
Başarıyla oturum açıldı.
Bağlandı · %@
Oturum aç
Oturum açılıyor…
%@ kamerasına bağlanılamadı.
Bağlantı kullanılamıyor.\nAğınızı kontrol edip tekrar deneyin.
Bağlantı yavaş, indirme işlemi devam ediyor…
Bağlantı kesildi
Oturum açmanız gerekiyor
Video başına bağlantı
Şifrenizi ve hesabınızı korur
Devam et
İzlemeye devam et
Kopyala
Bağlantıyı kopyala
Vurgu rengi
Oynatıcı açıldığında sesi varsayılan olarak kapatır
Yaratıcı
Oluşturulamadı
Oluştur (Özel)
Oluştur (Genel)
Özel bir oynatma listesi oluşturun ve bu videoyu buna ekleyin.
Tamam, size bundan daha azını göstereceğiz.
Bu videoda · %@ hesap%@
Son videoda: %@
Tekrar çevrimiçi
Wi-Fi olmadan indirmeden önce onay ister
İki
Çevrimdışı kullanılabilir
Çevrimdışı kullanılabilir ✓
Çevrimdışı kullanılabilir
Çevrimdışı kullanılabilir · VPN yok
Böl
Veri %@
Mobil veri
Süre %@
Min. süre: %@ dk.
Minimum süre
Başlat
%@'da başlayın
Videonun şifresi çözülüyor.
Her iki kameranın şifresi çözülüyor.
Her iki kameranın şifresi çözülüyor ve birleşiyor.
Kod çözme: %@
Bağlantı kesildi
Zaten Hesap'ta mevcut › Çevrimdışı videolar
Zaten çevrimdışı kullanılabilir
Kesintileri önlemek için 480p'de başlar
Oynatıcı açılır açılmaz videoyu başlatır
%@ aboneliğinden çıkıldı
Kapalı
Kapalı: “Film” menüde kalır (ortayı basılı tutun)
Face ID veya Touch ID ile kilidi açın
Uygulamanın kilidini açın
Oynatma ilerlemesini sil
Girişi temizle
Son rakamı sil
Ayna efekti (ön kamera)
Bekliyor
Bekliyor (oynatma devam ediyor)
Ağ bekleniyor — otomatik olarak devam edecek
Ağ bekleniyor…
Devam ediyor
Sıraya alındı
Oynatma sırasında duraklatıldı — otomatik olarak devam edecek
Duraklatıldı · %@
%@ kaydı
Kayıt devam ediyor, %@
Kayıt kaydedilmedi
Kayıt kaydedildi
Kayıtlar silindi.
Kaydet
Fotoğraflara Kaydet
Fotoğraflar'a kaydedilsin mi?
Ses kaydetme (mikrofon)
Fotoğraflar'a kaydedildi
%@'a gönderilen 6 haneli kodu girin.
Hata
HTTP hatası %@
Akış okuma hatası
Ağ hatası (%@)
Film çekmek için yeterli depolama alanı yok (500 MB'tan az boş alan).
Yeterli depolama alanı yok; yer açın ve devam etmek için dokunun.
Kodu gerektir
Dışa aktarılamadı
Önceki ifade
Favori
Favori eklenemedi: %@
Favori ✓
Favoriler
Kapat
Ayrıntılar
Okunamayan şifreli dosya
Dosya bulunamadı — tekrar indirmek için dokunun.
İndirilen dosya bulunamadı
Kablolu
Film: %@
Her iki kamerayla aynı anda çekim yapmak bu iPhone'da (iPhone XS / XR veya daha yenisi) desteklenmiyor.
Oynatma sırasında film
Oynatma sırasında film — fotoğraf makinesi yalnızca şimdi açılıyor
Filtreler
Uygulamadan çıktığınızda ekranı bulanıklaştırıyor
Izgara kaydırmayı daha düzgün hale getirir
Video akışı kullanılamıyor.
Bu hızı herkes için koruyun Shorties
Hareketler (oynatıcı ve Shorties): videonun bir tarafını tutun → 2×. Bırakmadan aşağı kaydırın → 2× kilitli. Kilitlendikten sonra tekrar basılı tutmak hiçbir şeyi değiştirmez; tekrar basılı tutun, ardından aşağı kaydırın → 1×'e geri dönün. Orta → hız menüsünü basılı tutun. Oynatıcı: sola/sağa iki kez dokunun → −10 sn / +10 sn (toplanır), ortaya iki kez dokunun → ekranı doldurun. Shorties: sola kaydırın → yaratıcının profili.
HD: açık
HD: kapalı
HLS: akış yok
Geçmiş
Çevrimdışı
Çevrimdışı · bağlantıya gerek yok
Çevrimdışı · indirdiğiniz videolar
Sekiz
Geçersiz oynatma listesi kimliği.
Geçersiz kimlik bilgileri.
Resim İçinde Resim (PiP)
%@ kamerası açılamadı.
Bu profil yüklenemedi.\nTekrar denemek için aşağı çekin.
Shorties yüklenemedi.\nBağlantınızı kontrol edin.
Çalma listesi oluşturulamadı.
Oturum açma sunucusuna ulaşılamadı.
Video akışı alınamadı. %@
İzlenen videoyu dahil et
İzlenen videoyu ekleyin: %@
Ek
IOS tarafından kesintiye uğradı
Oturum açma sayfasında güvenlik belirteci bulunamadı.
Kamera başlatılamadı.
Kamera yalnızca siz seçim yaptıktan sonra açılır.
“Kaydedilenler” listesi zaten boş.
Kimlik doğrulama isteği başarısız oldu.
Oynatılan video, kaydınıza canlı olarak eklenir (her şey uygulamada kalır). Sonraki kayıt için geçerlidir.
Video eklenemedi.
Video hazırlanamadı.
Video iPhone'un fotoğraf kitaplığına kopyalanacak: artık calcul'ette kilidiyle korunmayacaktır.
Video çok kısaydı veya kamera kesintiye uğradı.
Videoları sessize alarak başlat
Bu videonun dosyası bulunamıyor.
Dosya aynı anda indirilen parçalara bölünür (Prism / IDM gibi). Sunucu her bağlantıyı sınırladığında daha hızlıdır.
Dosya bulunamıyor.
Düşük bant genişliği modu (Ayarlar) 480p'yi zorlar.
Sunucu işlemi reddetti.
Sunucu favoriyi reddetti.
Sunucu parça parça indirmeyi reddediyor
Otomatik oynatma
Çevrimdışı oynatma başarısız oldu. %@
Oynatma başarısız oldu
Oynatma başarısız oldu. %@
Video oynatma
Bu cihaza yerel olarak kaydedilen %@video%@kaldırılacak%@ (çevrimiçi favorileriniz etkilenmeyecektir).
Her ikisi de
Her iki kamera
Her iki kamera da: bu iPhone'da desteklenmiyor
İki kod eşleşmiyor. Tekrar başla.
En çok oy alan
Oynatma ve görüntüleme seçenekleri varsayılan değerlerine geri dönecektir. Şifreniz ve hesabınız bozulmadan kalacaktır.
En çok görüntülenen
İndirmeler normal şekilde devam ediyor.
İndirilen videolar, Hesap › Çevrimdışı videolar seçeneğinden bağlantı olmadan oynatılır. Uygulamada kalırlar (Fotoğraflarda görünmez), tarafsız adlar altında şifrelenirler (AES-256) ve kilitle korunurlar. Akıllı indirmeler: arka planda devam eder, bir kesinti sonrasında veya uygulama kapatıldığında kendi kendine devam eder ve izlediğiniz videoya öncelik verir (her seferinde yalnızca bir tane düşük öncelikli olarak veya bağlantı zayıfsa duraklatılır). Çoklu bağlantı: Daha hızlı ilerlemek için her video aynı anda birkaç parça halinde indirilir.
Ücretsiz
Ücretsiz · %@ hane
%@'i serbest bırakır
RAM ve disk önbelleğini boşaltır
Bağlantı kopyalandı
Bu profil için abone olma bağlantısı mevcut değil.
Oynatma listesi bağlantısı mevcut değil.
Bağlantının süresi doldu (HTTP %@)
Bağlantının süresi doldu, yeni bağlantı istendi
Oyna
Baştan itibaren oyna
Oyna ve film çek
Çevrimdışı oyna
Videoyu oynat
Kod uzunluğu
Serbest uzunluk: %@ ile %@ hane arasında, ardından ✓'ye dokunun. Uygulamayı açarken ayrıca ✓ simgesine de dokunmanız gerekir.
Başlangıçta kod ekranını bile gizler
IOS uygulama değiştiricide gizle
Önizlemeyi gizle veya göster
Kayıtlarım
Çevrimdışı videolarım
Duraklat
Mikrofon reddedildi: video sessiz olarak kaydedilecek.
En çok oy alan
Önerilen küçük resimler · sonsuz kaydırma
Düşük bant genişliği modu
Şifreyi değiştir
Modeller
Hesabım
Şifre
Çarp
Hiçbir şeyi değiştirme
Dokuz
Oynatma listesi adı
Hayır
Oturum açılmadı
Bu iPhone'da desteklenmiyor
Hayır, yalnızca kamera
Derecelendirme
Min. derecelendirme: %@
Minimum derecelendirme
Yeni bağlantı
Yeni bağlantı…
Bugün yeni
Yeni
Yeni oynatma listesi
Açılıyor…
Ayarları Aç
Doğrudan Hesap Makinesinde açın
Ayrıntıları aç
Video sayfasını aç
Videoyu aç
%@ adlı kişinin profilini aç
İOS VPN ayarlarını aç
Video sayfası: %@.
Video sayfası kullanılamıyor.
Video sayfası veya jeton kullanılamıyor.
Varsayılan
Ayarlar
Paylaş
Paylaş…
Bağlantı yok
İnternet bağlantısı yok
İlgilenmiyorum
Sonraki otomatik oynatma
%@ video için
Bir video sırasında (veya hemen öncesinde), ön, arka veya her iki kamerayla çekim yapmak için 🎥 düğmesine dokunun. Kamera yalnızca siz istediğinizde açılır.
Uygulamayı kullanırken
Oynatma sırasında
“%@” sırasında
Alaka düzeyi
Kayıt sırasında küçük hareketli pencere
Hesabın hızlı oynatma listesi
En uzun
En uzun
Artı veya eksi
En yeni
En çok görüntülenen
Popüler
Senin için
Yüzde
Özel
@%@'in profili
Oynatma ilerlemesi temizlendi.
Bağlantı kesildiğinde indirdiğiniz videoları önerir
Yalnızca kod ekranında sunulur
🎥 menüsünde ilk olarak sunulmaktadır. Kamera yalnızca “Film” öğesine dokunduğunuzda açılır.
Uygulamayı açmayı koruyun
Ön indirme
Ön indirme (arabellek)
Küçük resim önyüklemesi
Tercihler sıfırlandı.
Bağlantılar hazırlanıyor…
İndirmeye hazırlanıyor…
Hazırlanıyor…
Mobil veride uyar
%@ tarihinde yayınlandı
Kalite: %@p
Kalite: 480p (zayıf bağlantı)
Kalite: Otomatik
Kayıt kalitesi
Shorties kalite
İndirme kalitesi
İndirme kalitesi
Tercih edilen video kalitesi
Bir videoyu başlattığınızda, çevrimdışı indirmeler oynatmaya öncelik verir ve ardından kendiliğinden devam ettirilir.
Önceden indirilen ve cihazda saklanan maksimum video miktarı. Ne kadar büyük olursa, yavaş bir bağlantıda o kadar az kesinti olur.
Dört
Oturumu yenile
Yenile Shorties
Oynatma sırasında yavaşladı
Yavaşla
Sıra
16:9 oranında siyah çubuklar kırpıntısı
Ara
Videoları, yıldızları, kanalları arayın…
Önerilen aramalar
En baştan başla
Bu indirme işlemine devam etmek için internete yeniden bağlanın.
10 saniye geri
Ekranı doldur
Yeniden adlandır
Her videoyu son konumdan sürdürür (Baştan başlat düğmesi)
Devam et
Baştan devam et
Kaldığım yerden devam ediyorum
%@ itibarıyla devam ettir
Uygulama kapatıldıktan sonra devam ettiriliyor…
Otomatik devam etme
%@ itibarıyla devam ediliyor · Yeniden başla
Sürdürülüyor…
4:3 küçük resimlerdeki siyah çubukları kaldırır
Favorilerden kaldır
Favorilerden kaldırıldı
Kaydedilen videolardan kaldırıldı
Geri dön
Dokunsal geribildirim
Tekrar indir
Tekrar kontrol et
Mercan kırmızısı
Tepki
Son
Tekrar dene
Ayarlar
VPN ayarları
Sıfırla
Tercihleri sıfırla
Tercihler sıfırlansın mı?
Oturum açma sunucusundan beklenmeyen yanıt.
Kararsız ağ
Sonuç
Abone ol
Tek bir kamera için geçerlidir. Her iki kamerayla: Maksimum 720p.
Kod girişi
Öncelikle mevcut kodunuzu girin.
%@ haneli bir kod girin. Otomatik olarak onaylanacaktır.
Yıldızları, modelleri ve kanalları keşfetmek için bir terim girin veya "Hesaplar"a geçin.
Uygulamayı açmak için kodunuzu girin.
Kodunuzu girin ve ardından ✓ öğesine dokunun.
%@ rakamınızı tekrar girin.
Kodunuzu tekrar girin ve ✓ öğesine dokunun.
Kaydediliyor…
Oturum aç
Bir hesapta oturum açın
Oturumu kapat
Oturum kapatılsın mı?
Hesaptan çıkış yapın
Abonelikten çık
Tekrar oturum açın
Önceden indirilen segmentler (maks. %@)
Yedi
Sunucu: HTTP %@
Sunucu meşgul (HTTP %@)
Oturum ve çerezler senkronize edildi.
Oturumun süresi doldu; Hesap sekmesinde tekrar oturum açın.
Koyu
Ses kapalı
Mikrofon sesi
Mikrofon sesi: açık
Mikrofon sesi: kapalı
Video çıkışı kullanılamıyor (%@ kamera).
Çıkar
Yıldızlar ve modeller
Cihaz ayarını takip eder
Sil
Bu kayıt silinsin mi?
İndirmeyi sil
İndirme silinsin mi?
Kaydedilen videolar silinsin mi?
Tüm kayıtları sil
Tüm kayıtlar silinsin mi?
Tüm çevrimdışı videoları sil
Tüm çevrimdışı videolar silinsin mi?
Bir video sayfasında “Çevrimdışı indir”e dokunun (kaliteyi seçmek için basılı tutun). Shorties'de: ekranın ortasını tutun › “Çevrimdışı indir”.\n\nİndirilen videolar bağlantı olmadan oynatılır.
Sistem
Etiketler: %@
Video arabelleği temizlendi.
Trend olan
Bugünün trendleri
Tuzak Hesaplayıcıyı test edin
Sayfasını açmak için videoya dokunun.
Çevrimdışı oynamak için dokunun, silmek için sola kaydırın, daha fazla seçenek için basılı tutun.
Duraklatmak için dokunun
Devam etmek için dokunun
Her zaman ışık modu
Her zaman karanlık mod
Hepsi
Tüm indirmeler oynatma sırasında askıya alınır ve daha sonra kendiliğinden devam ettirilir.
Tümünü temizle
Tümünü duraklat
Tümünü devam ettir
Tümünü sil
Hepsi
Sırala: %@
Sırala
Üç
Videonun geri kalanını önceden indirir; zayıf bağlantılar için idealdir
Bu cihazda HLS indirme mümkün değil.
İndirme iptal edildi
İndirme işlemi zaten devam ediyor
İndirme işlemi kesintiye uğradı; devam etmek için dokunun.
İndirme başladı · Hesap › Çevrimdışı videolar
İndirme işlemi başladı · Hesap'ta bulun › Çevrimdışı videolar
İndirilenler silindi
Oynatma sırasında indirilenler
İndiriliyor… %@
İndir
Çevrimdışı indir
Çevrimdışı indir (%@p)
İndirildi · %@
Geçersiz kimlik doğrulama URL'si.
Geçersiz oturum açma URL'si.
Geçersiz favori URL.
Geçersiz URL
Bir
Oynatma sırasında aynı anda yalnızca bir indirme, düşük öncelikli.
Tek bağlantı…
Yalnızca varsayılan olarak HD videolar
Oturum açmak için hesap e-posta adresinizi (kullanıcı adınızı değil) kullanın.
VPN bağlandı
VPN bağlandı ✓
VPN düştü
VPN bağlantısı kesildi
VPN bağlantısı kesildi · çevrimdışı videolar mevcut
Harici VPN
İki faktörlü doğrulama gerekli.
Onayla
Kodu onayla
Şifre kilidi
Parola kilidi kapatıldı.
Şimdi kilitle
Lütfen oynatma listesine bir başlık verin.
Lütfen hesabınıza bağlı e-posta adresinizi girin (kullanıcı adınızı değil).
Lütfen aldığınız kodu giriniz.
Lütfen e-posta adresinizi ve şifrenizi girin.
“Kaydedilenler” listesini boşaltın
Resim önbelleğini temizle
Video arabelleğini temizle
Video
Video oynatma listesine eklendi
Orijinal video
Büyük video + kamera küçük resmi
Video eki
Çevrimdışı video
Video kullanılamıyor
Video indirildi
Videolar
Orijinal videolar
Profil videoları
Çevrimdışı videolar
Çevrimdışı videolar silindi.
Çevrimdışı videolar, kayıtlar, küçük resimler ve önbellek, bu iPhone'un anahtarlığında saklanan bir anahtarla şifrelenir (AES-256). Tarafsız dosya adları: Uygulamanın dosyalarına göz atıldığında hiçbir şey okunamaz.
Yerel videolar silindi.
Videolar, yıldızlar, modeller, kanallar…
Mor
Ondalık nokta
Hız
Oynatma hızı
Hız ve seçenekler
Görüntüle
Ayrıntıları görüntüle
Orijinal videoyu görüntüle
Profili görüntüle
Orijinal videoları görüntüleyin (%@)
Çevrimdışı videolarımı görüntüle
Kaydedilen videolarınız burada görünecek.\nHesabınızın favorilerini geri almak için oturum açın.
Yerel olarak kayıtlı videolarınız ve şifreniz saklanacaktır.
Yerel olarak kaydedilen videolarınız saklanacaktır.
Harici VPN'nizin bağlantısı yeni kesildi. Bağlantınız artık korunmuyor.
Bağlantınız tekrar VPN üzerinden geçiyor.
Wi-Fi'a bağlı değilsiniz. Yine de indirilsin mi?
Wi-Fi'a bağlı değilsiniz. 720p videonun ağırlığı genellikle 150 ila 300 MB arasındadır. Yine de indirilsin mi?
Çevrimdışısınız
Çevrimdışısınız; indirdiğiniz videolar hâlâ kullanılabilir durumda.
Görünümler
Kontrol ediliyor…
Başlatma sırasında kontrol edin
Hızlı Wi-Fi: Düşük öncelikli yalnızca bir indirme. Zayıf bağlantı, hücresel veya video yükleniyor: duraklatıldı, oynatmanın sonunda devam ettirildi.
Sıfır
arka
kalan süre hesaplanıyor...
calcul'ette harici bir VPN'in etkin olup olmadığını kontrol eder (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Kontrol, uygulama açılır açılmaz, hatta kilit açılmadan önce arka planda çalışır; uyarı, kilit açıldıktan hemen sonra görünür. VPN bağlıysa mesaj yok.
kanallar
zaten
oynuyor
%@ dakika kaldı
%@ dakika %@ sn kaldı
%@ kaldı
%@ sa %@ kaldı
bir günden fazla süre kaldı
video
videolar
Uygulama her açıldığında
Öne Çıkanlar
Hakkında
Daha sonra izle
Başarısız
Başarısız oldu: %@
Oturum açma başarısız oldu.
Kod doğrulaması başarısız oldu.
İndirme başarısız oldu
Akış başarısız oldu
Başarısız oldu — Tekrar deneyin
Yazılamadı (depolama alanı?) — devam etmek için dokunun.
Eşittir
Zümrüt
Durum
VPN durumu
Hesap durumu
▶︎ %@ orijinal video
︎ 1 orijinal video
🔒 Kamera ve mikrofon ASLA kendiliğinden açılmaz: yalnızca 🎥 “Film” seçeneğine dokunduğunuzda (videodan önce veya video sırasında). Kırmızı bir REC noktası aktif oldukları sürece görünür kalır ve videodan ayrılırsanız, uygulama arka plana giderse veya kilitlenirse kayıt otomatik olarak durdurulur. Videolar uygulamada kalır, şifrelenir, iCloud'un dışında kalır, izniniz olmadan asla İnternet üzerinden gönderilmez veya Fotoğraflar'a eklenmez.
🔒 Özel: yalnızca uygulamada saklanır, iOS tarafından şifrelenir, izniniz olmadan asla İnternet üzerinden gönderilmez veya Fotoğraflar'a eklenmez ve kilitle korunur.
Arayüz dili
Dil
Video başlıklarını çevirin
Video başlıkları İnternet üzerinden çevrilir (Google Translate). Arayüzün geri kalanı bağlantı olmadan yerel olarak çevrilir.
Dili değiştir
Uygula
Dil uygulandı.
Fransızca
Sistem (%@)
Arayüz yerel olarak çevrilmiştir (bağlantıya gerek yoktur). Bu seçenek açıksa yalnızca video başlıkları İnternet üzerinden çevrilebilir.
Otomatik
Normal
Duraklat
Çalma listesi
Çalma listeleri
Öneriler
Sürüm
Üst
Shorties
Shortie
Yıldızlar
Projeyi destekle
Ko-fi'de beni destekle
GitHub hesabım
Desteğin için teşekkürler ❤️
"""#,
        "ar": #"""
\n%@ متاح على iPhone
  عضو  
  🏆 حائز على جائزة  
 (غير معتمد)
 (مستحسن)
 اضغط ✓ للتأكيد.
 · انخفاض البيانات
 · الافتراضي
%@ KB/s
%@ MB
%@ MB/s
%@ألف مشاهدة
%@مليون مشاهدة
%@ MB
%@ MB/s
%@ GB
%@ (مخزن مؤقت)
%@ مشتركين
%@ معروض
%@ مقفل · اسحب ↓ للعودة إلى 1×
%@ مقفل · اضغط مرة أخرى + اسحب ↓ لمدة 1×
%@ بيتا (%@)
%@ رقم
%@ اتصالات
%@ في انتظار
%@ قيد التقدم
%@ قيد التقدم (%@)
%@ متوقف مؤقتًا
%@ التسجيل%@ · %@
سيتم تحرير %@.
سيتم تحرير %@. لا يمكن التراجع عن هذا.
تم إدخال %@ من %@ رقم
%@ مقفل · انقر للإلغاء
%@ فيديو%@
%@ فيديو%@ في القائمة · لا تتأثر مقاطع الفيديو غير المتصلة بالإنترنت
%@ فيديو%@ متاح%@ بدون اتصال.
%@ فيديو%@ · %@ مستخدم
%@ فيديو
%@ مقاطع الفيديو التي تم تشغيلها أثناء التسجيل بالترتيب. اضغط على مقطع فيديو لفتح صفحته.
%@ مشاهدات
%@ · %@ — الحساب › تسجيلاتي
%@ · انتهت المهلة
%@ · اسحب ↓ للقفل
%@ · إعادة المحاولة خلال %@ ثانية
%@ · اضغط للإيقاف المؤقت
%@ عنصر%@ · سيتم تحرير %@.
%@ — انقر للاستئناف.
%@ — فشل بعد %@ من المحاولات، انقر للاستئناف.
%@ع · اضغط باستمرار لاختيار الجودة
1 (إيقاف)
1 جيجابايت (كحد أقصى)
1 كاميرا
نظام iOS أصلي 100% · 0 WebView
100 MB
1× · السرعة العادية
250 MB
2× مغلق · اضغط مرة أخرى + اسحب ↓ لمدة 1×
2× · اسحب ↓ للقفل
480 بكسل (موفر البيانات)
500 MB
720 بكسل: توازن جيد بين الجودة والمساحة (≈ 150–300 ميجابايت لمدة 10 دقائق).
الاشتراكات
مشترك في %@
تم الاشتراك ✓
المشتركين
الرئيسية
تم رفض الوصول
تم رفض الوصول إلى الكاميرا. اسمح بذلك في الإعدادات › calcul'ette › الكاميرا.
تشغيل الصوت أو إيقافه
أضف
عنوان البريد الإلكتروني للحساب
إظهار المعاينة
إظهار أو إخفاء كلمة المرور
لا يمكن الإضافة
رفض الخادم إضافتها.
لإضافة صورة الفيديو الحالي إلى التسجيل النهائي.
أضف إلى المفضلة
أضف إلى قائمة التشغيل
تمت إضافتها إلى المفضلة
تمت إضافته إلى مقاطع الفيديو المحفوظة
تمت الإضافة إلى "%@"
تمت الإضافة إلى "المشاهدة لاحقًا"
تنبيه بعد إلغاء القفل إذا تم قطع اتصال VPN
تنبيه في حالة انقطاع VPN
إلغاء
إلغاء التنزيل
المعاينة: معروضة
المعاينة: مخفية
معاينة الكاميرا. انقر للتكبير، اسحب للتحرك.
المظهر
بعد 1 دقيقة
بعد 5 دقائق
بعد الانقطاع أو حدوث خطأ أو إغلاق التطبيق، يتم استئناف التنزيل من حيث توقف.
الخلفية
توقف عن التسجيل
إيقاف تسجيل الكاميرا
توقف عند نهاية الفيديو
تعذر تجميع الملف
نصيحة: اضغط مع الاستمرار على الجانب الأيسر أو الأيمن من الفيديو لمدة 2×، ثم اسحب لأسفل لقفله.
%@ رقمًا على الأقل.
لا يوجد Shorties متاح الآن.
لا يوجد VPN نشط
لا توجد شبكة VPN خارجية نشطة (Mullvad، NordVPN، Proton...). اتصالك غير محمي.
لم يتم العثور على أي اشتراكات في حسابك.
لا شيء في هذا القسم.
لا توجد تسجيلات
لا توجد تسجيلات.
لم يتم العثور على تيار
لم يتم العثور على ملف تعريف.
لا توجد نتائج الفيديو. تحقق من اتصالك أو حاول استخدام مصطلح آخر.
لم يتم اكتشاف نفق VPN · انقر للتحقق مرة أخرى
لا يوجد اتصال بالإنترنت. قم بتنزيل مقاطع الفيديو لمشاهدتها في وضع عدم الاتصال.
لم يتم تلقي أي بيانات
لم يتم العثور على أي اقتراحات الآن.
لا توجد اتجاهات متاحة الآن.
لا توجد مقاطع فيديو
لا توجد مقاطع فيديو في قائمة التشغيل هذه.
لا توجد مقاطع فيديو بلا إنترنت
لا توجد مقاطع فيديو بلا إنترنت.
لم يتم تشغيل أي مقاطع فيديو مؤخرًا.\nتتم إضافة مقطع فيديو إلى السجل فقط عند بدء تشغيله.
لم يتم ملاحظة أي مقاطع فيديو
لم يتم ملاحظة أي مقاطع فيديو لهذا التسجيل
لم يتم العثور على مقاطع فيديو لهذا الملف الشخصي.
في هذا الفيديو أيضًا · حساب %@%@
تلقائي (يوصى بدقة 720 بكسل)
تلقائي (على أساس الاتصال)
السماح Face ID / Touch ID
السماح بإضافة الصور في الإعدادات › calcul'ette › الصور.
إلى الأمام 1 دقيقة
إلى الأمام 10 ثانية
الأمامية
شعار "أنت غير متصل بالإنترنت".
الأشرطة الحمراء و"استئناف" و"مواصلة المشاهدة"
دائرة الرقابة الداخلية الأزرق
لم يتم العثور على زر الاشتراك أو الرمز المميز لهذا الملف الشخصي.
🎥 الزر الموجود في المشغل
تم مسح ذاكرة التخزين المؤقت للصورة.
جارٍ حساب الوقت المتبقي…
الكاميرا
%@ الكاميرا غير متاحة.
%@ لم يتم العثور على الكاميرا.
الكاميرا الخلفية
الكاميرا الأمامية
الكاميرا الافتراضية
الكاميرا أثناء التشغيل
الفئة
الفئة: %@
الفئات: %@
هذا العضو خاص ولا يقبل الاشتراكات.
الخلوية
تم إجراء هذا التسجيل بدون مقطع فيديو محدد.
لا يستطيع جهاز iPhone هذا التصوير باستخدام كلتا الكاميرتين في الوقت الحالي.
تغيير الموضوع
يتم تقسيم كل MP4 مقطع فيديو إلى أجزاء يتم تنزيلها بالتوازي. إذا رفض الخادم، يعود التطبيق إلى اتصال واحد بمفرده ويخفض الرقم إذا كان الخادم مشبعًا. ينطبق على التنزيلات القادمة.
جارٍ تحميل قائمة التشغيل…
جارٍ تحميل قوائم التشغيل...
جارٍ تحميل الاقتراحات…
جارٍ تحميل الاتجاهات…
جارٍ تحميل الملف الشخصي الكامل…
جارٍ التحميل…
القنوات
الرقم %@
تشفير الملفات
اختر رمزًا
خمسة
فاتح
الرمز على · %@
الرمز الحالي
رمز المرور
رمز التحقق
رمز خاطئ. حاول ثانية.
رمز غير صالح.
مثل صورة شخصية
الحساب
حساب مسجل الدخول: %@\nسيتم الاحتفاظ بمقاطع الفيديو المحفوظة محليًا.
تم تسجيل الخروج من الحساب.
الحسابات
الخصوصية
قم بتأكيد الرمز
قم بتأكيد الرمز الحالي الخاص بك لإيقاف القفل.
قم بتسجيل الدخول باستخدام البريد الإلكتروني وكلمة المرور لحسابك لاستعادة المفضلة وقوائم التشغيل والاشتراكات والسجل.
قم بتسجيل الدخول للوصول إلى هذا القسم.
قم بتسجيل الدخول إلى حسابك في علامة التبويب "الحساب" للاشتراك في %@.
قم بتسجيل الدخول إلى حسابك للاشتراك في %@.
متصل
تم تسجيل الدخول بنجاح.
متصل · %@
تسجيل الدخول
تسجيل الدخول...
تعذر الاتصال بالكاميرا %@.
الاتصال غير متاح.\nتحقق من شبكتك وحاول مرة أخرى.
الاتصال بطيء، التنزيل مستمر...
تم فقدان الاتصال
تسجيل الدخول مطلوب
اتصالات لكل فيديو
يحافظ على رمز المرور الخاص بك وحسابك
متابعة
مواصلة المشاهدة
نسخ
انسخ الرابط
لون مميز
كتم الصوت بشكل افتراضي عند فتح المشغل
الخالق
تعذر الإنشاء
إنشاء (خاص)
إنشاء (عام)
أنشئ قائمة تشغيل خاصة وأضف هذا الفيديو إليها.
حسنًا، سنعرض لك القليل من هذا.
في هذا الفيديو · حساب واحد (%@)%@
في الفيديو الأخير: %@
العودة على الانترنت
يطلب التأكيد قبل التنزيل بدون شبكة Wi-Fi
اثنان
متاح حاليا
متاح حاليا ✓
متاح حاليا
متاح حاليا · لا يوجد VPN
قسمة
البيانات %@
بيانات الجوال
المدة %@
دقيقة. المدة: %@ دقيقة
الحد الأدنى للمدة
ابدأ
البدء في %@
فك تشفير الفيديو.
فك تشفير كلتا الكاميرتين.
فك التشفير والجمع بين الكاميرتين.
فك التشفير: %@
غير متصل
متوفر بالفعل في الحساب › مقاطع الفيديو بلا اتصال
متاحة حاليا حاليا
يبدأ بدقة 480 بكسل لتجنب الانقطاعات
يبدأ تشغيل الفيديو بمجرد فتح المشغل
تم إلغاء الاشتراك من %@
إيقاف
إيقاف: يبقى "فيلم" في القائمة (اضغط مع الاستمرار على المنتصف)
افتح القفل بـ Face ID أو Touch ID
فتح التطبيق
محو التقدم في التشغيل
دخول واضح
احذف الرقم الأخير
تأثير المرآة (الكاميرا الأمامية)
في انتظار
في انتظار (التشغيل قيد التقدم)
في انتظار الشبكة — سيتم استئنافها تلقائيًا
في انتظار الشبكة...
قيد التقدم
في قائمة الانتظار
تم الإيقاف مؤقتًا أثناء التشغيل — سيتم استئنافه تلقائيًا
متوقف مؤقتًا · %@
تسجيل %@
التسجيل قيد التقدم، %@
لم يتم حفظ التسجيل
تم حفظ التسجيل
تم حذف التسجيلات.
حفظ
حفظ في الصور
هل تريد الحفظ في الصور؟
تسجيل الصوت (الميكروفون)
تم الحفظ في الصور
أدخل الرمز المكون من 6 أرقام المرسل إلى %@.
خطأ
خطأ HTTP %@
خطأ في قراءة الدفق
خطأ في الشبكة (%@)
مساحة التخزين غير كافية للتصوير (أقل من 500 ميجابايت مجانًا).
مساحة التخزين غير كافية - قم بإخلاء مساحة ثم انقر للاستئناف.
تتطلب الرمز
لا يمكن التصدير
التعبير السابق
المفضلة
لا يمكن إضافة المفضلة: %@
المفضلة ✓
المفضلة
إغلاق
التفاصيل
ملف مشفر غير قابل للقراءة
لم يتم العثور على الملف — انقر للتنزيل مرة أخرى.
لم يتم العثور على الملف الذي تم تنزيله
سلكي
الفيلم: %@
التصوير باستخدام الكاميرتين في وقت واحد غير مدعوم على جهاز iPhone هذا (iPhone XS / XR أو الأحدث).
الفيلم أثناء التشغيل
تصوير الفيلم أثناء التشغيل — يتم تشغيل الكاميرا الآن فقط
المرشحات
يطمس الشاشة عند مغادرة التطبيق
يجعل تمرير الشبكة أكثر سلاسة
دفق الفيديو غير متاح.
حافظ على هذه السرعة للجميع Shorties
الإيماءات (المشغل وShorties): أمسك جانبًا واحدًا من الفيديو → 2×. بدون ترك أي شيء، اسحب لأسفل → 2× مغلق. بمجرد القفل، فإن الضغط مرة أخرى لا يغير شيئًا؛ استمر في الضغط مرة أخرى ثم اسحب لأسفل → العودة إلى 1 ×. اضغط على المركز → قائمة السرعة. اللاعب: اضغط مرتين على اليسار/اليمين ← −10 ثانية / +10 ثانية (للإضافة)، اضغط مرتين على المركز ← املأ الشاشة. Shorties: اسحب لليسار ← الملف الشخصي للمنشئ.
عالية الدقة: على
عالية الدقة: إيقاف
HLS: لا يوجد دفق
السجل
غير متصل
غير متصل · لا حاجة للاتصال
غير متصل · مقاطع الفيديو التي تم تنزيلها
ثمانية
معرف قائمة التشغيل غير صالح.
بيانات اعتماد غير صالحة.
صورة داخل صورة (PiP)
لا يمكن فتح الكاميرا %@.
تعذر تحميل هذا الملف الشخصي.\nاسحب لأسفل للمحاولة مرة أخرى.
تعذر تحميل Shorties.\nتحقق من اتصالك.
تعذر إنشاء قائمة التشغيل.
تعذر الوصول إلى خادم تسجيل الدخول.
تعذر الحصول على دفق الفيديو. %@
قم بتضمين الفيديو الذي تمت مشاهدته
تضمين الفيديو الذي تمت مشاهدته: %@
أقحم
تمت مقاطعته بواسطة iOS
لم يتم العثور على رمز الأمان في صفحة تسجيل الدخول.
تعذر تشغيل الكاميرا.
يتم تشغيل الكاميرا فقط بعد اختيارك.
القائمة "المحفوظة" فارغة بالفعل.
فشل طلب المصادقة.
تتم إضافة الفيديو الذي يتم تشغيله مباشرة إلى التسجيل الخاص بك (يبقى كل شيء في التطبيق). ينطبق على التسجيل التالي.
لا يمكن إضافة الفيديو.
لا يمكن إعداد الفيديو.
سيتم نسخ الفيديو إلى مكتبة صور iPhone: ولن يكون محميًا بقفل calcul'ette.
كان الفيديو قصيرًا جدًا أو تم مقاطعة الكاميرا.
ابدأ تشغيل مقاطع الفيديو مع كتم الصوت
لا يمكن العثور على ملف هذا الفيديو.
يتم تقسيم الملف إلى أجزاء يتم تنزيلها في نفس الوقت (مثل Prism/IDM). أسرع عندما يحد الخادم من كل اتصال.
لا يمكن العثور على الملف.
وضع النطاق الترددي المنخفض (الإعدادات) يفرض 480 بكسل.
رفض الخادم العملية.
رفض الخادم المفضل.
يرفض الخادم التنزيل قطعة قطعة
التشغيل التلقائي
فشل التشغيل دون اتصال. %@
فشل التشغيل
فشل التشغيل. %@
تشغيل الفيديو
ستتم إزالة %@ الفيديو%@ المحفوظ%@ محليًا على هذا الجهاز (لن تتأثر المفضلة عبر الإنترنت).
كلاهما
كلا الكاميرات
كلتا الكاميرتين: غير مدعومتين على هذا iPhone
الرمزان غير متطابقين. ابدأ مرة أخرى.
أعلى تصنيف
ستعود خيارات التشغيل والعرض إلى إعداداتها الافتراضية. سيظل رمز المرور الخاص بك وحسابك سليمين.
الأكثر مشاهدة
تستمر التنزيلات بشكل طبيعي.
يتم تشغيل مقاطع الفيديو التي تم تنزيلها بدون اتصال من الحساب › مقاطع الفيديو غير المتصلة بالإنترنت. وتظل في التطبيق (غير مرئية في الصور)، ومشفرة (AES-256) بأسماء محايدة، ومحمية بالقفل. التنزيلات الذكية: تستمر في الخلفية، وتستأنف من تلقاء نفسها بعد الانقطاع عن التطبيق أو في حالة إغلاق التطبيق، وتعطي الأولوية للفيديو الذي تشاهده (فيديو واحد فقط في كل مرة بأولوية منخفضة، أو تتوقف مؤقتًا إذا كان الاتصال ضعيفًا). اتصال متعدد: يتم تنزيل كل مقطع فيديو على عدة أجزاء مرة واحدة ليصبح أسرع.
مجاني
مجاني · %@ رقم
حر %@
يحرر ذاكرة الوصول العشوائي وذاكرة التخزين المؤقت على القرص
تم نسخ الرابط
رابط الاشتراك غير متاح لهذا الملف الشخصي.
رابط قائمة التشغيل غير متاح.
انتهت صلاحية الرابط (HTTP %@)
انتهت صلاحية الرابط، وطلب رابط جديد
العب
العب من البداية
اللعب والسينما
العب دون اتصال بالإنترنت
تشغيل الفيديو
طول الكود
الطول الحر: من %@ إلى %@ رقم، ثم اضغط على ✓. عند فتح التطبيق، ستحتاج أيضًا إلى الضغط على ✓.
يخفي حتى شاشة التعليمات البرمجية عند الإطلاق
إخفاء في مبدل تطبيق iOS
إخفاء أو إظهار المعاينة
تسجيلاتي
مقاطع الفيديو الخاصة بي دون اتصال بالإنترنت
وقفة
تم رفض الميكروفون: سيتم تسجيل الفيديو بدون صوت.
أعلى تصنيف
الصور المصغرة الموصى بها · التمرير اللانهائي
وضع النطاق الترددي المنخفض
تغيير رمز المرور
نماذج
حسابي
كلمة المرور
اضرب
لا تغير شيئا
تسعة
اسم قائمة التشغيل
لا
لم يتم تسجيل الدخول
غير مدعوم على هذا iPhone
لا، الكاميرا فقط
التقييم
دقيقة. التقييم: %@
الحد الأدنى للتقييم
رابط جديد
رابط جديد…
جديد اليوم
جديد
قائمة تشغيل جديدة
الافتتاح…
افتح الإعدادات
افتح مباشرة على الآلة الحاسبة
افتح التفاصيل
افتح صفحة الفيديو
افتح الفيديو
افتح الملف الشخصي لـ %@.
افتح إعدادات iOS VPN
صفحة الفيديو: %@.
صفحة الفيديو غير متاحة.
صفحة الفيديو أو الرمز المميز غير متاحين.
الافتراضي
الإعدادات
شارك
مشاركة…
لا يوجد اتصال
لا يوجد اتصال بالإنترنت
غير مهتم
التشغيل التلقائي التالي
بالنسبة إلى %@ مقطع فيديو
أثناء (أو قبل) مقطع فيديو، اضغط على الزر 🎥 للتصوير باستخدام الكاميرا الأمامية أو الخلفية أو كلتيهما. يتم تشغيل الكاميرا فقط عندما تطلب ذلك.
أثناء استخدام التطبيق
أثناء التشغيل
خلال "%@"
الصلة
نافذة صغيرة متحركة أثناء التسجيل
قائمة التشغيل السريعة للحساب
الأطول
الأطول
زائد أو ناقص
الأحدث
الأكثر مشاهدة
شعبية
بالنسبة لك
نسبة مئوية
خاص
الملف الشخصي لـ@%@.
تم مسح تقدم التشغيل.
يقترح مقاطع الفيديو التي تم تنزيلها عند فقدان الاتصال
عرضت على شاشة الكود فقط
يُعرض أولاً في قائمة 🎥. يتم تشغيل الكاميرا فقط عند النقر على "فيلم".
حماية فتح التطبيق
التحميل المسبق
التنزيل المسبق (المخزن المؤقت)
التحميل المسبق للصور المصغرة
إعادة تعيين التفضيلات.
جارٍ تحضير الاتصالات…
جارٍ التحضير للتنزيل…
جارٍ التحضير…
تحذير على بيانات الجوال
تم النشر بتاريخ %@
الجودة: %@ص
الجودة: 480p (اتصال ضعيف)
الجودة: تلقائية
جودة التسجيل
Shorties الجودة
جودة التنزيل
جودة التنزيل
جودة الفيديو المفضلة
عند بدء تشغيل مقطع فيديو، تعطي التنزيلات دون اتصال بالإنترنت الأولوية للتشغيل ثم استئنافه من تلقاء نفسه.
الحد الأقصى لمقدار الفيديو الذي تم تنزيله مسبقًا والاحتفاظ به على الجهاز. كلما كان حجمه أكبر، قلت الانقطاعات في الاتصال البطيء.
أربعة
تحديث الجلسة
تحديث Shorties
تباطأ أثناء التشغيل
ابطئ
رتبة
16:9 محصول من القضبان السوداء
بحث
ابحث عن مقاطع الفيديو والنجوم والقنوات ...
عمليات البحث المقترحة
ابدأ من جديد من البداية
أعد الاتصال بالإنترنت لاستئناف هذا التنزيل.
العودة 10 ثانية
ملء الشاشة
إعادة تسمية
استئناف كل فيديو في الموضع الأخير (زر البدء من جديد)
استئناف
استئناف من البداية
استئناف حيث توقفت
استئناف في %@
يتم الاستئناف بعد إغلاق التطبيق…
السيرة الذاتية التلقائية
الاستئناف عند %@ · البدء من جديد
جارٍ الاستئناف…
إزالة الأشرطة السوداء في الصور المصغرة بنسبة 4:3
إزالة من المفضلة
تمت الإزالة من المفضلة
تمت إزالتها من مقاطع الفيديو المحفوظة
ارجع
ردود الفعل اللمسية
قم بالتنزيل مرة أخرى
تحقق مرة أخرى
أحمر مرجاني
رد فعل
الأخيرة
حاول مرة أخرى
الإعدادات
إعدادات VPN
إعادة تعيين
إعادة تعيين التفضيلات
هل تريد إعادة ضبط التفضيلات؟
استجابة غير متوقعة من خادم تسجيل الدخول.
شبكة غير مستقرة
النتيجة
اشترك
ينطبق على كاميرا واحدة. مع كلتا الكاميرتين: 720 بكسل كحد أقصى.
إدخال الرمز
أدخل الرمز الحالي الخاص بك أولاً.
أدخل رمزًا مكونًا من %@ رقم. سيتم تأكيده تلقائيا.
أدخل مصطلحًا أو قم بالتبديل إلى "الحسابات" لاستكشاف النجوم والعارضات والقنوات.
أدخل الرمز الخاص بك لفتح التطبيق.
أدخل الرمز الخاص بك ثم اضغط على ✓.
أدخل أرقامك الـ %@ مرة أخرى.
أدخل الرمز الخاص بك مرة أخرى ثم اضغط على ✓.
جارٍ الحفظ…
تسجيل الدخول
تسجيل الدخول إلى حساب
تسجيل الخروج
تسجيل الخروج؟
تسجيل الخروج من الحساب
إلغاء الاشتراك
قم بتسجيل الدخول مرة أخرى
المقاطع التي تم تنزيلها مسبقًا (الحد الأقصى %@)
سبعة
الخادم: HTTP %@
الخادم مشغول (HTTP %@)
تمت مزامنة الجلسة وملفات تعريف الارتباط.
انتهت صلاحية الجلسة - قم بتسجيل الدخول مرة أخرى في علامة التبويب "الحساب".
داكن
الصوت معطل
صوت الميكروفون
صوت الميكروفون: تشغيل
صوت الميكروفون: مغلق
إخراج الفيديو غير متاح (%@ الكاميرا).
اطرح
نجوم ونماذج
يتبع إعداد الجهاز
حذف
هل تريد حذف هذا التسجيل؟
حذف التحميل
هل تريد حذف التنزيل؟
هل تريد حذف مقاطع الفيديو المحفوظة؟
حذف كافة التسجيلات
هل تريد حذف جميع التسجيلات؟
حذف جميع مقاطع الفيديو غير المتصلة بالإنترنت
هل تريد حذف جميع مقاطع الفيديو بلا إنترنت؟
في صفحة الفيديو، انقر على "التنزيل بلا إنترنت" (اضغط مع الاستمرار لاختيار الجودة). في Shorties: اضغط مع الاستمرار على منتصف الشاشة › "التنزيل دون اتصال بالإنترنت".\n\nيتم تشغيل مقاطع الفيديو التي تم تنزيلها دون اتصال.
النظام
العلامات: %@
تم مسح المخزن المؤقت للفيديو.
تتجه
اتجاهات اليوم
اختبر الآلة الحاسبة الخادعة
اضغط على الفيديو لفتح صفحته.
انقر للعب في وضع عدم الاتصال · اسحب لليسار للحذف · اضغط مع الاستمرار لمزيد من الخيارات.
انقر للإيقاف المؤقت
انقر للاستئناف
وضع الضوء دائمًا
الوضع المظلم دائمًا
الكل
يتم تعليق جميع التنزيلات أثناء التشغيل، ثم يتم استئنافها من تلقاء نفسها.
مسح الكل
وقفة الكل
استئناف الكل
احذف الكل
الكل
فرز: %@
الترتيب حسب
ثلاثة
قم بتنزيل بقية الفيديو مسبقًا - وهو مثالي للاتصالات الضعيفة
HLS التنزيل غير ممكن على هذا الجهاز.
تم إلغاء التنزيل
التنزيل قيد التقدم بالفعل
تمت مقاطعة التنزيل — انقر للاستئناف.
بدأ التنزيل · الحساب › مقاطع الفيديو غير المتصلة بالإنترنت
بدأ التنزيل · يمكنك العثور عليه في الحساب › مقاطع الفيديو غير المتصلة بالإنترنت
تم حذف التنزيل
التنزيلات أثناء التشغيل
جارٍ التنزيل… %@
تحميل
تنزيل للمشاهدة دون اتصال
التنزيل بلا اتصال (%@ص)
تم التنزيل · %@
عنوان URL للمصادقة غير صالح.
عنوان URL لتسجيل الدخول غير صالح.
عنوان URL المفضل غير صالح.
عنوان URL غير صالح
واحد
تنزيل واحد فقط في كل مرة، بأولوية منخفضة، أثناء التشغيل.
اتصال واحد…
مقاطع الفيديو عالية الدقة فقط بشكل افتراضي
استخدم عنوان البريد الإلكتروني لحسابك (وليس اسم المستخدم الخاص بك) لتسجيل الدخول.
اتصال VPN
VPN متصل ✓
انخفض VPN
تم قطع اتصال VPN
تم قطع اتصال VPN · تتوفر مقاطع فيديو غير متصلة بالإنترنت
VPN خارجي
مطلوب التحقق الثنائي.
تأكيد
قم بتأكيد الرمز
قفل رمز المرور
تم إيقاف قفل رمز المرور.
قفل الآن
يرجى إعطاء قائمة التشغيل عنوانا.
الرجاء إدخال عنوان البريد الإلكتروني المرتبط بحسابك (وليس اسم المستخدم الخاص بك).
الرجاء إدخال الرمز الذي تلقيته.
الرجاء إدخال عنوان البريد الإلكتروني وكلمة المرور.
إفراغ القائمة "المحفوظة".
مسح ذاكرة التخزين المؤقت للصورة
مسح المخزن المؤقت للفيديو
فيديو
تمت إضافة الفيديو إلى قائمة التشغيل
الفيديو الأصلي
فيديو كبير + صورة مصغرة للكاميرا
أقحم الفيديو
فيديو دون اتصال
الفيديو غير متاح
تم تنزيل الفيديو
فيديوهات
مقاطع الفيديو الأصلية
مقاطع الفيديو الشخصية
مقاطع فيديو بلا إنترنت
تم حذف مقاطع الفيديو بلا اتصال.
يتم تشفير مقاطع الفيديو والتسجيلات والصور المصغرة وذاكرة التخزين المؤقت غير المتصلة بالإنترنت (AES-256) باستخدام مفتاح محفوظ في سلسلة مفاتيح iPhone هذه. أسماء ملفات محايدة: لا شيء يمكن قراءته من خلال تصفح ملفات التطبيق.
تم حذف مقاطع الفيديو المحلية.
فيديوهات، نجوم، عارضات أزياء، قنوات...
أرجواني
النقطة العشرية
السرعة
سرعة التشغيل
السرعة والخيارات
عرض
عرض التفاصيل
شاهد الفيديو الأصلي
عرض الملف الشخصي
عرض مقاطع الفيديو الأصلية (%@)
عرض مقاطع الفيديو الخاصة بي دون اتصال بالإنترنت
ستظهر مقاطع الفيديو المحفوظة هنا.\nقم بتسجيل الدخول لاستعادة المفضلة لحسابك.
سيتم الاحتفاظ بمقاطع الفيديو المحفوظة محليًا ورمز المرور الخاص بك.
سيتم الاحتفاظ بمقاطع الفيديو المحفوظة محليًا.
تم قطع اتصال VPN الخارجي الخاص بك للتو. اتصالك لم يعد محميًا.
سيمر اتصالك عبر VPN مرة أخرى.
أنت لست متصلاً بشبكة Wi-Fi. هل تريد التنزيل على أي حال؟
أنت لست متصلاً بشبكة Wi-Fi. غالبًا ما يتراوح حجم الفيديو بدقة 720 بكسل ما بين 150 إلى 300 ميجابايت. هل تريد التنزيل على أي حال؟
أنت غير متصل بالإنترنت
أنت غير متصل بالإنترنت، ولا تزال مقاطع الفيديو التي تم تنزيلها متاحة.
وجهات النظر
جارٍ التحقق…
تحقق عند الإطلاق
شبكة Wi-Fi سريعة: تنزيل واحد فقط بأولوية منخفضة. اتصال ضعيف أو شبكة خلوية أو تحميل فيديو: متوقف مؤقتًا، ويتم استئنافه في نهاية التشغيل.
صفر
الخلفية
حساب الوقت المتبقي...
calcul'ette يتحقق من أن شبكة VPN خارجية نشطة (Mullvad، NordVPN، Proton VPN، Surfshark، ExpressVPN، CyberGhost، PIA، IVPN، Windscribe، WireGuard، OpenVPN...). يتم تشغيل الفحص في الخلفية بمجرد فتح التطبيق، حتى قبل إلغاء القفل؛ يظهر التنبيه مباشرة بعد فتح القفل. لا توجد رسالة إذا كان VPN متصلاً.
القنوات
بالفعل
اللعب
%@ دقيقة متبقية
%@ دقيقة %@ ثانية متبقية
%@ متبقي
%@ ح %@ يسار
بقي أكثر من يوم
فيديو
أشرطة الفيديو
في كل مرة يفتح التطبيق
مميز
حول
شاهد لاحقا
فشل
فشل: %@
فشل تسجيل الدخول.
فشل التحقق من الرمز.
فشل التنزيل
فشل الدفق
فشل - حاول مرة أخرى
لا أستطيع الكتابة (مساحة التخزين؟) — انقر للاستئناف.
يساوي
الزمرد
الحالة
حالة VPN
حالة الحساب
◀︎ %@ مقاطع فيديو أصلية
◀︎ 1 فيديو أصلي
🔒 لا يتم تشغيل الكاميرا والميكروفون من تلقاء أنفسهم أبدًا: فقط عند النقر على 🎥 "فيلم" (قبل الفيديو أو أثناءه). تظل نقطة REC الحمراء مرئية أثناء نشاطها، ويتوقف التسجيل تلقائيًا إذا تركت الفيديو، أو إذا انتقل التطبيق إلى الخلفية أو تم قفله. تبقى مقاطع الفيديو في التطبيق، مشفرة، خارج iCloud، ولا يتم إرسالها مطلقًا عبر الإنترنت أو إضافتها إلى الصور دون موافقتك.
🔒 خاص: يتم تخزينه فقط في التطبيق، ويتم تشفيره بواسطة iOS، ولا يتم إرساله مطلقًا عبر الإنترنت أو إضافته إلى الصور دون موافقتك، ومحمي بالقفل.
لغة الواجهة
اللغة
ترجمة عناوين الفيديو
تتم ترجمة عناوين الفيديو عبر الإنترنت (ترجمة جوجل). تتم ترجمة بقية الواجهة محليًا، دون اتصال.
تغيير اللغة
تطبيق
اللغة المطبقة.
الفرنسية
النظام (%@)
تتم ترجمة الواجهة محليًا (لا حاجة للاتصال). يمكن فقط ترجمة عناوين الفيديو عبر الإنترنت إذا تم تشغيل هذا الخيار.
تلقائي
عادي
وقفة
قائمة التشغيل
قوائم التشغيل
اقتراحات
الإصدار
أعلى
Shorties
Shortie
النجوم
ادعم المشروع
ادعمني على Ko-fi
حسابي على GitHub
شكرًا على دعمك ❤️
"""#,
        "zh": #"""
\n%@ 在 iPhone 上可用
  会员  
  🏆 获奖  
 （不支持）
 （推荐）
 点击 ✓ 确认。
 · 减少数据
 · 默认
%@ KB/s
%@ MB
%@ MB/s
%@k 次观看
%@M 次观看
%@ MB
%@ MB/s
%@ GB
%@（缓冲区）
%@ 个订阅者
显示%@
%@已锁定 · 滑动 ↓ 返回 1×
%@已锁定 · 再按一次 + 滑动 ↓ 1×
%@ 测试版 (%@)
%@ 位数字
%@ 个连接
%@等待
%@正在进行中
%@ 正在进行 (%@)
%@已暂停
%@录音%@ · %@
%@ 将被释放。
%@ 将被释放。此操作无法撤消。
输入了 %@ 个数字，共 %@ 个数字
%@已锁定·点按即可取消
%@视频%@
列表中的%@视频%@ · 离线视频不受影响
无需连接即可%@观看视频%@。%@
使用了 %@ 个视频%@ · %@
%@ 个视频
录制期间按顺序播放了 %@ 个视频。点击视频即可打开其页面。
%@ 次观看
%@ · %@ — 帐户 › 我的录音
%@ · 超时
%@ · 滑动 ↓ 锁定
%@ · %@ 秒后重试
%@ · 点按即可暂停
%@ 项%@ · %@ 将被释放。
%@ — 点按即可继续。
%@ — 尝试 %@ 次后失败，点按即可恢复。
%@p · 按住选择质量
1（关闭）
1 GB（最大）
1台相机
100% 原生 iOS · 0 WebView
100 MB
1×·正常速度
250 MB
2× 锁定 · 再按 + 滑动 ↓ 1×
2×·滑动↓锁定
480p（数据节省）
500 MB
720p：质量和空间之间的良好平衡（约 150–300 MB，持续 10 分钟）。
订阅
订阅了%@
已订阅 ✓
订阅者
首页
访问被拒绝
相机访问被拒绝。在设置 › calcul'ette › 相机中允许它。
打开或关闭声音
添加
帐户电子邮件地址
显示预览
显示或隐藏密码
无法添加
服务器拒绝添加它。
将当前视频的图片添加到最终录制中。
添加到收藏夹
添加到播放列表
已添加至收藏夹
添加到保存的视频
添加到“%@”
添加到“稍后观看”
解锁后VPN断线提醒
VPN 掉线时发出警报
取消
取消下载
预览：显示
预览：隐藏
相机预览。点击放大，拖动移动。
外观
1分钟后
5分钟后
发生退出、错误或关闭应用程序后，下载会从停止处继续。
后置
停止录音
停止摄像头录制
停在视频末尾
无法组装文件
提示：按住视频左侧或右侧2×，然后向下滑动即可锁定。
至少 %@ 位。
目前没有可用的Shorties。
没有活动的 VPN
没有活动的外部 VPN（Mullvad、NordVPN、Proton...）。您的连接不受保护。
在您的帐户中找不到订阅。
本节中没有任何内容。
没有录音
没有录音。
未找到流
未找到个人资料。
没有视频结果。检查您的连接或尝试其他术语。
未检测到 VPN 隧道 · 点击再次检查
没有互联网连接。下载视频以离线观看。
没有收到数据
目前没有找到建议。
目前没有可用的趋势。
没有视频
此播放列表中没有视频。
没有离线视频
没有离线视频。
没有最近播放的视频。\n仅当您开始播放视频时，视频才会添加到历史记录中。
没有注明视频
没有记录此录音的视频
找不到该个人资料的视频。
也在该视频中 · %@ 帐户%@
自动（推荐 720p）
自动（基于连接）
允许 Face ID / Touch ID
允许在设置 › calcul'ette › 照片中添加照片。
前进1分钟
前进 10 秒
前置
“您已离线”横幅
红条、“继续”和“继续观看”
iOS 蓝色
找不到此配置文件的订阅按钮或令牌。
播放器中的🎥 按钮
图像缓存已清除。
正在计算剩余时间...
相机
%@相机不可用。
未找到 %@ 相机。
后置摄像头
前置摄像头
默认相机
播放期间的相机
类别
类别：%@
类别：%@
该会员是私人会员，不接受订阅。
蜂窝网络
这段录音是在没有识别视频的情况下录制的。
这款 iPhone 目前无法使用两个摄像头进行拍摄。
更改主题
每个 MP4 视频都被分成并行下载的片段。如果服务器拒绝，应用程序会自行切换回一个连接，并在服务器饱和时降低连接数。适用于下次下载。
正在加载播放列表...
正在加载您的播放列表...
正在加载建议...
加载趋势...
正在加载完整资料...
加载中...
渠道
数字 %@
文件加密
选择代码
五
浅色
代码在 · %@
当前代码
密码
验证码
代码错误。再试一次。
代码无效。
就像自拍一样
账户
登录帐户：%@\n您本地保存的视频将被保留。
帐户已退出。
账户
隐私
确认代码
确认您当前的密码以关闭锁。
使用您的帐户电子邮件和密码登录，以取回您的收藏夹、播放列表、订阅和历史记录。
登录以访问此部分。
在“帐户”选项卡中登录您的帐户以订阅 %@。
登录您的帐户以订阅 %@。
已连接
登录成功。
已连接·%@
登录
正在登录...
无法连接到 %@ 相机。
连接不可用。\n检查您的网络并重试。
连接速度慢，下载继续...
连接丢失
需要登录
每个视频的连接数
保留您的密码和帐户
继续
继续观看
复制
复制链接
强调色
播放器打开时默认静音
创作者
无法创建
创建（私人）
创建（公共）
创建私人播放列表并将该视频添加到其中。
好的，我们将向您展示更少的内容。
在此视频中 · %@ 帐户%@
在最终视频中：%@
重新上线
在没有 Wi-Fi 的情况下下载前要求确认
二
离线可用
离线可用 ✓
离线可用
离线可用 · 无需 VPN
划分
数据%@
移动数据
持续时间%@
分钟。持续时间：%@ 分钟
最短持续时间
开始
从%@开始
解密视频。
解密两个摄像头。
解密并组合两个相机。
解码：%@
已断开连接
已在帐户中使用 › 离线视频
已经可以离线使用
以 480p 开始以避免中断
播放器一打开就开始播放视频
取消订阅 %@
关闭
关闭：“电影”保留在菜单中（按住中心）
使用 Face ID 或 Touch ID 解锁
解锁应用程序
删除播放进度
清除条目
删除最后一位数字
镜面效果（前置摄像头）
等待
等待（播放中）
等待网络 — 将自动恢复
等待网络...
进行中
排队
播放期间暂停 — 将自动恢复
已暂停·%@
录制%@
正在录制，%@
录音未保存
录音已保存
录音已删除。
保存
保存到照片
保存到照片？
录制声音（麦克风）
保存到照片
输入发送至 %@ 的 6 位数代码。
错误
HTTP 错误%@
流读取错误
网络错误 (%@)
没有足够的存储空间来拍摄（可用空间少于 500 MB）。
存储空间不足 - 释放空间，然后点击即可恢复。
需要代码
无法导出
以前的表达
最爱
无法添加收藏夹：%@
收藏 ✓
收藏夹
关闭
详情
加密文件无法读取
未找到文件 — 点击即可再次下载。
找不到下载的文件
有线
电影：%@
此 iPhone（iPhone XS / XR 或更新版本）不支持同时使用两个摄像头进行拍摄。
播放期间拍摄影片
播放期间拍摄 — 相机现在才打开
过滤器
当您离开应用程序时屏幕变得模糊
使网格滚动更加平滑
视频流不可用。
所有人都保持这个速度Shorties
手势（播放器和 Shorties）：按住视频的一侧 → 2×。不松手，向下滑动 → 2× 锁定。一旦锁定，再次按住不会改变；再次按住，然后向下滑动 → 返回 1×。按住中心→速度菜单。玩家：双击左/右 → −10 s / +10 s（相加），双击中心 → 填满屏幕。 Shorties：向左滑动 → 创建者的个人资料。
高清：开
高清：关闭
HLS：无流
历史记录
离线
离线·无需连接
离线·您下载的视频
八
播放列表 ID 无效。
凭证无效。
画中画 (PiP)
无法打开 %@ 相机。
无法加载此配置文件。\n拉下来再试一次。
无法加载Shorties。\n检查您的连接。
无法创建播放列表。
无法访问登录服务器。
无法获取视频流。 %@
包含观看过的视频
包括观看的视频：%@
插图
被 iOS 中断
在登录页面上找不到安全令牌。
相机无法启动。
相机仅在您选择后才会打开。
“已保存”列表已经为空。
身份验证请求失败。
正在播放的视频会实时添加到您的录音中（所有内容都保留在应用程序中）。适用于下一次录音。
无法添加视频。
无法准备视频。
视频将被复制到 iPhone 的照片库：它将不再受 calcul'ette 锁的保护。
视频太短或摄像机被中断。
开始视频静音
找不到该视频的文件。
该文件被分成同时下载的多个部分（如 Prism / IDM）。当服务器限制每个连接时速度更快。
找不到该文件。
低带宽模式（设置）强制 480p。
服务器拒绝该操作。
服务器拒绝了最喜欢的。
服务器拒绝分段下载
自动播放
离线播放失败。 %@
播放失败
播放失败。 %@
视频播放
此设备上本地保存的%@视频%@将被删除（您的在线收藏夹不受影响）。%@
两者都
两台相机
两个摄像头：此 iPhone 不支持
两个代码不匹配。重新开始。
评价最高
播放和显示选项将恢复为默认值。您的密码和帐户将保持不变。
观看次数最多的
下载继续正常进行。
下载的视频无需通过帐户连接即可播放 › 离线视频。它们保留在应用程序中（在照片中不可见），以中性名称加密 (AES-256)，并受锁保护。智能下载：它们在后台继续，在退出后或应用程序关闭后自行恢复，并优先播放您正在观看的视频（一次仅播放一个，优先级较低，如果连接较弱则暂停）。多连接：每个视频一次下载为多个片段，以加快下载速度。
免费
免费 · %@ 位
释放%@
释放 RAM 和磁盘缓存
链接已复制
此个人资料的订阅链接不可用。
播放列表链接不可用。
链接已过期（HTTP %@）
链接已过期，请求新链接
玩
从头开始玩
玩耍和电影
离线玩
播放视频
代码长度
自由长度：从 %@ 到 %@ 位，然后点按 ✓。打开应用程序时，您还需要点击 ✓。
甚至在启动时隐藏代码屏幕
隐藏在 iOS 应用程序切换器中
隐藏或显示预览
我的录音
我的离线视频
暂停
麦克风被拒绝：录制的视频将没有声音。
评价最高
推荐缩略图·无限滚动
低带宽模式
更改密码
型号
我的帐户
密码
乘法
什么都不改变
九
播放列表名称
否
未登录
此 iPhone 不支持
不，只有相机
评级
分钟。评级：%@
最低评级
新链接
新链接...
今天新
新
新播放列表
开幕…
打开设置
直接在计算器上打开
打开详情
打开视频页面
打开视频
打开%@的个人资料
打开 iOS VPN 设置
视频页面：%@。
视频页面不可用。
视频页面或令牌不可用。
默认
设置
分享
分享...
无连接
没有互联网连接
不感兴趣
自动播放下一个
对于 %@ 个视频
在视频期间（或之前），点击 🎥 按钮可使用前置、后置或两个摄像头进行拍摄。相机仅在您要求时才会打开。
使用应用程序时
播放期间
在“%@”期间
相关性
录音时可移动的小窗口
帐户快速播放列表
最长
最长
加或减
最新
观看次数最多的
热门
为你
百分比
私人
@%@的个人资料
播放进度清零。
连接断开时建议您下载的视频
仅在代码屏幕上提供
首先在🎥菜单中提供。仅当您点击“拍摄”时相机才会打开。
保护打开应用程序
预下载
预下载（缓冲区）
缩略图预加载
偏好设置重置。
正在准备连接...
正在准备下载...
正在准备……
移动数据警告
发布于 %@
质量：%@p
质量：480p（弱连接）
质量：汽车
录音质量
Shorties 质量
下载质量
下载质量
首选视频质量
当您启动视频时，离线下载会优先播放，然后自行恢复。
提前下载并保存在设备上的最大视频量。它越大，慢速连接造成的中断就越少。
四
刷新会话
刷新Shorties
播放时速度减慢
慢下来
排名
16:9 黑条裁剪
搜索
搜索视频、明星、频道...
建议的搜索
从头开始
重新连接到互联网以恢复此下载。
后10秒
填满屏幕
重命名
在最后位置恢复每个视频（重新开始按钮）
简历
从头开始
从我上次停下的地方继续
于 %@ 继续
应用程序关闭后恢复...
自动恢复
%@ 继续 · 重新开始
正在恢复…
删除 4:3 缩略图上的黑条
从收藏夹中删除
已从收藏夹中删除
已从保存的视频中删除
返回
触觉反馈
再次下载
再次检查
珊瑚红
反应
最近
再试一次
设置
VPN 设置
重置
重置偏好设置
重置偏好设置？
登录服务器出现意外响应。
网络不稳定
结果
订阅
适用于单台相机。使用两台摄像头：最高 720p。
代码输入
首先输入您当前的代码。
输入 %@ 位代码。它将自动确认。
输入术语或切换到“帐户”以探索明星、模特和频道。
输入您的代码以打开应用程序。
输入您的代码，然后点击 ✓。
再次输入您的 %@ 位数字。
再次输入您的代码，然后点击 ✓。
正在保存...
登录
登录帐户
退出
退出？
退出帐户
退订
重新登录
预下载片段（最多 %@）
七
服务器：HTTP %@
服务器繁忙（HTTP %@）
会话和 cookie 已同步。
会话已过期 — 在“帐户”选项卡中重新登录。
深色
声音关闭
麦克风声音
麦克风声音：开
麦克风声音：关闭
视频输出不可用（%@ 摄像头）。
减去
明星和模特
遵循设备设置
删除
删除这段录音吗？
删除下载
删除下载？
删除保存的视频？
删除所有录音
删除所有录音？
删除所有离线视频
删除所有离线视频？
在视频页面上，点击“离线下载”（按住可选择质量）。在 Shorties 中：按住屏幕中央 › “离线下载”。\n\n下载的视频无需连接即可播放。
系统
标签：%@
视频缓冲区已清除。
流行趋势
当今的趋势
测试诱饵计算器
点击视频以打开其页面。
点击可离线播放·向左滑动可删除·按住可查看更多选项。
点击暂停
点击恢复
常亮模式
始终黑暗模式
全部
所有下载在播放期间都会暂停，然后自行恢复。
全部清除
全部暂停
恢复全部
全部删除
全部
排序：%@
排序依据
三
提前下载视频的其余部分 - 非常适合弱连接
HLS 无法在此设备上下载。
下载已取消
下载已在进行中
下载中断 — 点击即可恢复。
下载已开始 · 帐户 › 离线视频
已开始下载 · 在帐户中找到它 › 离线视频
下载已删除
播放期间下载
正在下载...%@
下载
离线下载
离线下载 (%@p)
已下载·%@
验证 URL 无效。
登录 URL 无效。
收藏夹 URL 无效。
无效网址
一
播放期间一次仅以低优先级下载一项。
单连接...
默认情况下仅播放高清视频
使用您的帐户电子邮件地址（而不是您的用户名）登录。
VPN已连接
VPN 连接 ✓
VPN 掉线
VPN 已断开
VPN已断开·可离线观看视频
外部VPN
需要进行两因素验证。
确认
确认代码
密码锁
密码锁已关闭。
立即锁定
请给播放列表一个标题。
请输入与您的帐户关联的电子邮件地址（不是您的用户名）。
请输入您收到的代码。
请输入您的电子邮件地址和密码。
清空“已保存”列表
清除图像缓存
清除视频缓冲区
视频
视频已添加到播放列表
原创视频
大视频+相机缩略图
视频插图
离线视频
视频不可用
视频已下载
视频
原创视频
简介视频
离线视频
离线视频已删除。
离线视频、录音、缩略图和缓存均使用此 iPhone 钥匙串中保存的密钥进行加密 (AES-256)。中性文件名：浏览应用程序的文件无法读取任何内容。
本地视频已删除。
视频、明星、模特、频道……
紫色
小数点
速度
播放速度
速度和选项
查看
查看详情
查看原视频
查看个人资料
查看原始视频 (%@)
查看我的离线视频
您保存的视频将显示在此处。\n登录以取回您的帐户收藏夹。
您本地保存的视频和密码将被保留。
您本地保存的视频将被保留。
您的外部 VPN 刚刚断开连接。您的连接不再受到保护。
您的连接再次通过 VPN。
您没有使用 Wi-Fi。还下载吗？
您没有使用 Wi-Fi。 720p 视频的大小通常为 150 到 300 MB。还下载吗？
你离线了
您处于离线状态 - 您下载的视频仍然可用。
意见
正在检查...
启动时检查
快速 Wi-Fi：仅以低优先级下载一次。连接弱、蜂窝网络或正在加载视频：暂停、播放结束时恢复。
零
后置
计算剩余时间...
calcul'ette 检查外部 VPN 是否处于活动状态（Mullvad、NordVPN、Proton VPN、Surfshark、ExpressVPN、CyberGhost、PIA、IVPN、Windscribe、WireGuard、OpenVPN...）。应用程序一打开，甚至在解锁之前，检查就会在后台运行；解锁后立即出现警报。如果连接了 VPN，则不会显示任何消息。
渠道
已经
玩
还剩 %@ 分钟
还剩 %@ 分钟 %@ 秒
还剩 %@ 秒
还剩 %@ 小时 %@
还剩一天多
视频
视频
每次打开应用程序时
精选
关于
稍后观看
失败
失败：%@
登录失败。
代码验证失败。
下载失败
串流失败
失败 - 再试一次
无法写入（存储空间？） — 点击即可恢复。
等于
祖母绿
状态
VPN状态
账户状态
▶︎ %@个原创视频
▶︎ 1个原创视频
🔒 摄像头和麦克风永远不会自行打开：仅当您点击 🎥“电影”（在视频之前或期间）时。红色 REC 点在活动时保持可见，如果您离开视频、应用程序进入后台或锁定，录制会自动停止。视频保留在应用程序中，经过加密，不在 iCloud 中，未经您的同意，绝不会通过互联网发送或添加到照片中。
🔒 私人：仅存储在应用程序中，由 iOS 加密，未经您的同意绝不会通过互联网发送或添加到照片中，并受锁保护。
界面语言
语言
翻译视频标题
视频标题通过互联网进行翻译（谷歌翻译）。接口的其余部分在本地进行翻译，无需连接。
更改语言
申请
应用语言。
法国人
系统 (%@)
接口在本地进行翻译（无需连接）。如果打开该选项，则只能通过 Internet 翻译视频标题。
汽车
正常
暂停
播放列表
播放列表
建议
版本
顶部
Shorties
Shortie
星星
支持本项目
在 Ko-fi 上支持我
我的 GitHub
感谢你的支持 ❤️
"""#,
        "ja": #"""
\n%@ は iPhone で利用可能です
  メンバー  
  🏆受賞歴のある  
 (サポートされていません)
 (推奨)
 ✓ をタップして確認します。
 · データの削減
 · デフォルト
%@ KB/s
%@ MB
%@ MB/s
%@k 回の再生回数
%@M 回の再生回数
%@ MB
%@ MB/s
%@ GB
%@ (バッファ)
%@ 人の購読者
%@ を表示
%@ がロックされています · ↓にスワイプして 1x に戻ります
%@ がロックされています · もう一度押して、↓を 1 回スワイプします
%@ ベータ版 (%@)
%@ 桁
%@ 個の接続
%@ が待っています
%@ が進行中です
%@ が進行中 (%@)
%@ が一時停止されました
%@ 録音%@ · %@
%@ は解放されます。
%@ は解放されます。これを元に戻すことはできません。
%2$@ 桁中 %1$@ 桁が入力されました
%@ がロックされています · タップしてキャンセルします
%@ビデオ%@
リスト内の %@ 動画%@ · オフライン動画は影響を受けません
接続なしでも%@ビデオ%@を利用できます%@。
%@ ビデオ%@ · %@ を使用
%@ 本の動画
%@ 個のビデオが録画中に順番に再生されました。ビデオをタップしてページを開きます。
%@ 回のビュー
%@ · %@ — アカウント › 私の録音
%@ · タイムアウトしました
%@ · ↓にスワイプしてロックします
%@ · %@ 秒後に再試行します
%@ · タップして一時停止します
%@ アイテム%@ · %@ が解放されます。
%@ — タップして再開します。
%@ - %@ 回の試行後に失敗しました。タップして再開します。
%@p · 長押しして品質を選択します
1 (オフ)
1 GB (最大)
1台のカメラ
100% ネイティブ iOS · 0 WebView
100 MB
1倍・通常速度
250 MB
2 回ロック · もう一度押し + ↓ にスワイプして 1 回
2×・↓にスワイプしてロックします
480p (データセーバー)
500 MB
720p: 品質と容量のバランスが取れています (10 分間で約 150 ～ 300 MB)。
定期購入
%@ を購読しました
購読済み ✓
購読者
ホーム
アクセスが拒否されました
カメラへのアクセスが拒否されました。 [設定] › calcul'ette › カメラで許可します。
サウンドをオンまたはオフにする
追加
アカウントのメールアドレス
プレビューを表示
パスワードを表示または非表示にする
追加できませんでした
サーバーは追加を拒否しました。
現在のビデオの画像を最終録画に追加します。
お気に入りに追加
プレイリストに追加する
お気に入りに追加されました
保存されたビデオに追加されました
「%@」に追加されました
「後で見る」に追加しました
VPN が切断された場合はロック解除後にアラートを表示
VPN が切断された場合に警告する
キャンセル
ダウンロードをキャンセルする
プレビュー: 表示
プレビュー: 非表示
カメラのプレビュー。タップすると拡大、ドラッグすると移動します。
外観
1分後
5分後
ドロップアウト、エラー、またはアプリの終了後、ダウンロードは停止したところから再開されます。
背面
録音を停止する
カメラの録画を停止する
動画の最後で停止
ファイルをアセンブルできませんでした
ヒント: ビデオの左側または右側を 2 倍長押しし、下にスワイプしてロックします。
少なくとも %@ 桁。
現在利用可能な Shorties はありません。
アクティブな VPN がありません
アクティブな外部 VPN (Mullvad、NordVPN、Proton…) がありません。接続は保護されていません。
アカウントにサブスクリプションが見つかりません。
このセクションには何もありません。
録音なし
録音はありません。
ストリームが見つかりません
プロフィールが見つかりませんでした。
ビデオ結果はありません。接続を確認するか、別の用語を試してください。
VPN トンネルが検出されませんでした · タップして再度確認してください
インターネット接続がありません。ビデオをダウンロードしてオフラインで視聴します。
データを受信しませんでした
現在提案は見つかりません。
現在利用できるトレンドはありません。
動画はありません
このプレイリストには動画がありません。
オフラインビデオはありません
オフラインビデオはありません。
最近再生した動画はありません。\nビデオは再生を開始したときにのみ履歴に追加されます。
注目されたビデオはありません
この録画に記録されたビデオはありません
このプロフィールの動画は見つかりませんでした。
この動画にも含まれています · %@ アカウント%@
自動 (720p 推奨)
自動 (接続に基づく)
Face ID / Touch ID を許可する
[設定] › calcul'ette › [写真] で写真の追加を許可します。
1分進む
10秒進む
前面
「オフラインです」バナー
赤いバー、「再開」と「視聴を続ける」
iOS ブルー
このプロファイルの購読ボタンまたはトークンが見つかりません。
プレーヤーの🎥ボタン
画像キャッシュがクリアされました。
残り時間を計算中…
カメラ
%@ カメラが利用できません。
%@ カメラが見つかりません。
バックカメラ
フロントカメラ
デフォルトのカメラ
再生中のカメラ
カテゴリ
カテゴリ: %@
カテゴリ: %@
このメンバーは非公開であり、購読を受け付けていません。
携帯電話
この録画は特定のビデオなしで行われました。
この iPhone は現在、両方のカメラで撮影することができません。
テーマの変更
各 MP4 ビデオは、並行してダウンロードされる部分に分割されます。サーバーが拒否した場合、アプリは自動的に 1 つの接続に戻り、サーバーが飽和している場合は接続数を減らします。次回のダウンロードに適用されます。
プレイリストを読み込み中…
プレイリストをロードしています…
提案を読み込んでいます…
トレンドを読み込んでいます…
完全なプロフィールを読み込み中…
読み込み中…
チャンネル
数字 %@
ファイルの暗号化
コードを選択してください
五
ライト
コード · %@
現在のコード
パスコード
認証コード
コードが間違っています。もう一度やり直してください。
無効なコードです。
セルフィーのように
アカウント
サインインしているアカウント: %@\nローカルに保存されたビデオは保持されます。
アカウントがサインアウトしました。
アカウント
プライバシー
コードを確認してください
現在のコードを確認してロックをオフにします。
アカウントの電子メールとパスワードを使用してサインインすると、お気に入り、プレイリスト、サブスクリプション、履歴を取り戻すことができます。
このセクションにアクセスするにはサインインしてください。
[アカウント] タブでアカウントにサインインして、%@ を購読します。
アカウントにサインインして、%@ を購読します。
接続済み
正常にサインインしました。
接続済み · %@
サインイン
サインイン中…
%@ カメラに接続できませんでした。
接続できません。\nネットワークを確認して、もう一度試してください。
接続が遅いため、ダウンロードが続行されます…
接続が失われました
サインインが必要です
ビデオごとの接続数
パスコードとアカウントを保持します
続ける
視聴を続ける
コピー
リンクをコピー
アクセントカラー
プレーヤーを開いたときにデフォルトでサウンドをミュートします
クリエイター
作成できませんでした
作成（プライベート）
作成(パブリック)
プライベート プレイリストを作成し、このビデオをそれに追加します。
OK、これについてはあまり紹介しません。
この動画では · %@ アカウント%@
最後のビデオ: %@
オンラインに戻る
Wi-Fi なしでダウンロードする前に確認を求めます
二
オフラインで利用可能
オフラインでも利用可能 ✓
オフラインで利用可能
オフラインで利用可能・VPNなし
分ける
データ %@
モバイルデータ
期間%@
分。継続時間: %@ 分
最小期間
スタート
%@ から開始
ビデオを復号化します。
両方のカメラを復号化しています。
両方のカメラを復号化して結合します。
デコード: %@
切断されました
アカウントですでに利用可能 › オフラインビデオ
すでにオフラインで利用可能
中断を避けるために 480p で開始します
プレーヤーが開くとすぐにビデオが開始されます
%@ からの購読を解除しました
オフ
オフ：「フィルム」はメニューに残ります（中央を長押し）
Face ID または Touch ID でロックを解除します
アプリのロックを解除する
再生の進行状況を消去する
エントリをクリアする
最後の桁を削除
ミラー効果（フロントカメラ）
待っています
待機中（再生中）
ネットワークを待機中 — 自動的に再開されます
ネットワークを待っています…
進行中
キューに入れられました
再生中に一時停止 - 自動的に再開します
一時停止中 · %@
%@の記録
録音中です、%@
録音が保存されませんでした
録音が保存されました
録音が削除されました。
保存
写真に保存
写真に保存しますか?
音声を録音する（マイク）
写真に保存しました
%@ に送信された 6 桁のコードを入力してください。
エラー
HTTP エラー %@
ストリーム読み取りエラー
ネットワークエラー (%@)
撮影するのに十分なストレージがありません (空き容量が 500 MB 未満)。
ストレージが不十分です - スペースを解放してから、タップして再開してください。
コードを要求する
エクスポートできませんでした
前の式
お気に入り
お気に入りを追加できませんでした: %@
お気に入り ✓
お気に入り
閉じる
詳細
読めない暗号化ファイル
ファイルが見つかりません — タップして再度ダウンロードします。
ダウンロードしたファイルが見つかりません
有線
映画: %@
この iPhone (iPhone XS / XR 以降) では、両方のカメラで同時に撮影することはできません。
再生中のフィルム
再生中のフィルム — カメラは今だけオンになります
フィルター
アプリを終了すると画面がぼやける
グリッドのスクロールをよりスムーズにします
ビデオ ストリームが利用できません。
すべてのShortiesに対してこの速度を維持してください
ジェスチャー (プレーヤーと Shorties): ビデオの片側を長押し → 2 回。手を放さずに下にスワイプ→2回ロックします。一度ロックされると、再度押し続けても何も変わりません。もう一度長押ししてから下にスワイプ→1倍に戻ります。中央を長押し→スピードメニュー。プレイヤー: 左/右をダブルタップ → -10 秒 / +10 秒 (加算)、中央をダブルタップ → 画面いっぱいに。 Shorties: 左にスワイプ → 作成者のプロフィール。
HD: オン
HD: オフ
HLS: ストリームなし
履歴
オフライン
オフライン - 接続は必要ありません
オフライン · ダウンロードしたビデオ
八
プレイリストIDが無効です。
無効な資格情報です。
ピクチャー・イン・ピクチャー (PiP)
%@ カメラを開けませんでした。
このプロファイルを読み込めませんでした。\n下に引き下げて再試行してください。
Shortiesをロードできませんでした。\n接続を確認してください。
プレイリストを作成できませんでした。
サインイン サーバーにアクセスできませんでした。
ビデオ ストリームを取得できませんでした。 %@
視聴したビデオを含める
視聴したビデオを含めます: %@
挿入図
IOSによって中断されました
サインイン ページにセキュリティ トークンが見つかりません。
カメラを起動できませんでした。
カメラは選択した後でのみオンになります。
「保存済み」リストはすでに空です。
認証リクエストが失敗しました。
再生中のビデオは録画にライブで追加されます (すべてがアプリ内に残ります)。次回の録画に適用されます。
動画を追加できませんでした。
ビデオを準備できませんでした。
ビデオは iPhone の写真ライブラリにコピーされます。calcul'ette ロックによる保護は解除されます。
ビデオが短すぎるか、カメラが中断されました。
ビデオをミュートして開始する
このビデオのファイルが見つかりません。
ファイルは同時にダウンロードされる部分に分割されます (Prism / IDM など)。サーバーが各接続を制限すると高速になります。
ファイルが見つかりません。
低帯域幅モード (設定) では、480p が強制されます。
サーバーが操作を拒否しました。
サーバーはお気に入りを拒否しました。
サーバーは部分ごとのダウンロードを拒否します
自動再生
オフライン再生に失敗しました。 %@
再生に失敗しました
再生に失敗しました。 %@
ビデオの再生
このデバイスにローカルに保存されている%@動画%@%@は削除されます (オンラインのお気に入りは影響を受けません)。
両方
両方のカメラ
両方のカメラ: この iPhone ではサポートされていません
2 つのコードが一致しません。もう一度始めてください。
最高評価
再生および表示オプションはデフォルトに戻ります。パスコードとアカウントはそのまま残ります。
最も閲覧された
ダウンロードは通常どおり続行されます。
ダウンロードしたビデオは、アカウント › オフライン ビデオから接続なしで再生されます。これらはアプリ内に保持され (写真には表示されません)、中立的な名前で暗号化され (AES-256)、ロックで保護されます。スマート ダウンロード: バックグラウンドで続行され、ドロップアウト後またはアプリが閉じられた場合に自動的に再開され、視聴中のビデオが優先されます (優先順位が低く、一度に 1 つだけ、または接続が弱い場合は一時停止されます)。マルチ接続: 高速化するために、各ビデオは一度に複数の部分に分けてダウンロードされます。
無料
無料 · %@ 桁
%@を解放します
RAMとディスクキャッシュを解放します
リンクがコピーされました
このプロファイルでは購読リンクを使用できません。
プレイリストのリンクは利用できません。
リンクの有効期限が切れました (HTTP %@)
リンクの有効期限が切れました。新しいリンクが要求されました
遊ぶ
最初からプレイする
遊んだり映画を撮ったり
オフラインでプレイする
ビデオを再生する
コード長
自由長: %@ 桁から %@ 桁までを選択し、✓ をタップします。アプリを開くときに、「✓」をタップする必要もあります。
起動時にコード画面も非表示にします
IOSアプリスイッチャーに隠す
プレビューを表示または非表示にする
私の録音
私のオフラインビデオ
一時停止
マイクが拒否されました: ビデオは音声なしで録画されます。
最高評価
おすすめサムネイル・無限スクロール
低帯域幅モード
パスコードを変更する
モデル
私のアカウント
パスワード
乗算する
何も変更しない
九
プレイリスト名
いいえ
サインインしていません
このiPhoneではサポートされていません
いいえ、カメラのみです
評価
分。評価: %@
最低評価
新しいリンク
新しいリンク…
今日の新しい
新しい
新しいプレイリスト
オープニング…
設定を開く
電卓で直接開く
詳細を開く
動画ページを開く
ビデオを開く
%@ のプロフィールを開く
IOS VPN設定を開く
動画ページ: %@。
ビデオページは利用できません。
ビデオ ページまたはトークンが利用できません。
デフォルト
設定
シェアする
シェア…
接続がありません
インターネット接続がありません
興味がない
次に自動再生
%@ 動画の場合
ビデオの再生中 (または直前)、🎥 ボタンをタップして、前面、背面、または両方のカメラで撮影します。あなたが尋ねたときだけカメラがオンになります。
アプリ使用中
再生中
「%@」中
関連性
録画中の小さな可動ウィンドウ
アカウントのクイックプレイリスト
最長
最長
プラスかマイナスか
最新の
最も閲覧された
人気のある
あなたのために
パーセント
プライベート
@%@ さんのプロフィール
再生の進行状況がクリアされました。
接続が失われたときにダウンロードしたビデオを提案します
コード画面のみで提供されます
🎥メニューの最初に提供されます。 「フィルム」をタップした場合にのみカメラがオンになります。
アプリを開いたときの保護
事前ダウンロード
事前ダウンロード（バッファ）
サムネイルのプリロード
環境設定がリセットされました。
接続を準備しています…
ダウンロードを準備しています…
準備中…
モバイルデータ通信に関する警告
%@ に公開
品質: %@p
品質: 480p (弱い接続)
品質: 自動
録音品質
Shorties品質
ダウンロード品質
ダウンロード品質
好みのビデオ品質
ビデオを開始すると、オフライン ダウンロードでは再生が優先され、その後自動的に再開されます。
事前にダウンロードしてデバイスに保存するビデオの最大量。大きいほど、低速接続時の中断が少なくなります。
四
リフレッシュセッション
リフレッシュ Shorties
再生中に速度が遅くなる
速度を落としてください
ランク
黒バーの 16:9 クロップ
検索
ビデオ、スター、チャンネルを検索…
提案された検索
最初からやり直す
このダウンロードを再開するには、インターネットに再接続します。
10秒戻る
画面いっぱいに表示
名前の変更
各ビデオを最後の位置から再開します ([やり直し] ボタン)
再開
最初から再開する
中断したところから再開
%@ から再開
アプリを閉じた後に再開します…
自動再開
%@ から再開 · 最初からやり直します
再開中…
4:3 サムネイルの黒帯を除去します
お気に入りから削除
お気に入りから削除されました
保存されたビデオから削除されました
戻る
触覚フィードバック
再度ダウンロードする
もう一度確認してください
コーラルレッド
反応
最近の
もう一度試してください
設定
VPN設定
リセット
設定をリセットする
設定をリセットしますか?
サインイン サーバーからの予期しない応答。
不安定なネットワーク
結果
購読する
単一のカメラに適用されます。両方のカメラの場合: 最大 720p。
コード入力
まず現在のコードを入力します。
%@ 桁のコードを入力してください。自動的に確認されます。
用語を入力するか、「アカウント」に切り替えて、スター、モデル、チャンネルを調べてください。
コードを入力してアプリを開きます。
コードを入力し、「✓」をタップします。
%@ 桁をもう一度入力してください。
コードをもう一度入力し、「✓」をタップします。
保存中…
サインイン
アカウントにサインインする
サインアウト
サインアウトしますか?
アカウントからサインアウトする
購読を解除する
再度サインインしてください
事前にダウンロードされたセグメント (最大 %@)
七
サーバー: HTTP %@
サーバーがビジー状態 (HTTP %@)
セッションと Cookie が同期されました。
セッションの有効期限が切れました - [アカウント] タブで再度サインインします。
ダーク
サウンドオフ
マイクの音
マイク音：オン
マイク音：オフ
ビデオ出力は利用できません (%@ カメラ)。
減算
スターとモデル
デバイスの設定に従います
削除
この録音を削除しますか?
ダウンロードの削除
ダウンロードを削除しますか?
保存した動画を削除しますか?
すべての録音を削除する
すべての録音を削除しますか?
すべてのオフラインビデオを削除する
オフラインビデオをすべて削除しますか?
動画のページで、「オフラインでダウンロード」をタップします（長押しして品質を選択します）。 Shorties の場合: 画面の中央を長押し › 「オフラインでダウンロード」。\n\nダウンロードしたビデオは接続なしで再生されます。
システム
タグ: %@
ビデオバッファがクリアされました。
トレンド
今日のトレンド
おとり計算機をテストする
ビデオをタップしてページを開きます。
タップしてオフラインで再生します。左にスワイプして削除します。長押しするとその他のオプションが表示されます。
タップして一時停止します
タップして再開
常時点灯モード
常にダークモード
すべて
すべてのダウンロードは再生中に一時停止され、その後自動的に再開されます。
すべてクリア
すべて一時停止する
すべて再開
すべて削除
すべて
並べ替え: %@
並べ替え順
三
ビデオの残りの部分を事前にダウンロードします - 弱い接続に最適です
このデバイスでは HLS をダウンロードできません。
ダウンロードがキャンセルされました
ダウンロードはすでに進行中です
ダウンロードが中断されました — 再開するにはタップしてください。
ダウンロードが開始されました · アカウント › オフラインビデオ
ダウンロードが開始されました · アカウントで見つけます › オフラインビデオ
ダウンロードが削除されました
再生中のダウンロード
ダウンロード中… %@
ダウンロード
オフライン用にダウンロード
オフラインでダウンロード (%@p)
ダウンロード済み · %@
認証 URL が無効です。
サインイン URL が無効です。
お気に入りの URL が無効です。
無効な URL
一
再生中は、優先度が低く、一度に 1 つのダウンロードのみが行われます。
単一接続…
デフォルトでは HD ビデオのみ
(ユーザー名ではなく) アカウントの電子メール アドレスを使用してサインインします。
VPN接続済み
VPN接続済み ✓
VPN がドロップされました
VPNが切断されました
VPN が切断されました · オフラインビデオが利用可能
外部VPN
2要素認証が必要です。
確認する
コードを確認してください
パスコードロック
パスコードロックがオフになりました。
今すぐロックする
プレイリストにタイトルを付けてください。
アカウントにリンクされているメール アドレスを入力してください (ユーザー名ではありません)。
受け取ったコードを入力してください。
メールアドレスとパスワードを入力してください。
「保存済み」リストを空にする
画像キャッシュをクリアする
ビデオバッファをクリアする
ビデオ
動画がプレイリストに追加されました
オリジナルビデオ
大きなビデオ + カメラのサムネイル
ビデオ挿入
オフラインビデオ
ビデオが利用できません
ダウンロードされたビデオ
動画
オリジナルビデオ
プロフィールビデオ
オフラインビデオ
オフライン動画が削除されました。
オフライン ビデオ、録画、サムネイル、キャッシュは、この iPhone のキーチェーンに保持されているキーを使用して暗号化されています (AES-256)。中立的なファイル名: アプリのファイルを参照しても何も読み取ることができません。
ローカルビデオが削除されました。
ビデオ、スター、モデル、チャンネル…
紫
小数点
速度
再生速度
速度とオプション
見る
詳細を見る
元のビデオを見る
プロフィールを見る
元のビデオを表示 (%@)
私のオフラインビデオを見る
保存したビデオがここに表示されます。\nサインインしてアカウントのお気に入りを取り戻します。
ローカルに保存されたビデオとパスコードは保持されます。
ローカルに保存されたビデオは保持されます。
外部 VPN が切断されました。接続は保護されなくなりました。
接続は再び VPN を経由します。
Wi-Fi に接続していません。とにかくダウンロードしますか？
Wi-Fi に接続していません。 720p ビデオの重さは 150 ～ 300 MB になることがよくあります。とにかくダウンロードしますか？
オフラインです
あなたはオフラインです - ダウンロードしたビデオはまだ利用できます。
ビュー
確認中…
起動時にチェックする
高速 Wi-Fi: 優先度の低い 1 つのダウンロードのみ。接続が弱い、携帯電話またはビデオの読み込み中: 一時停止され、再生の最後に再開されます。
ゼロ
背面
残り時間を計算中…
calcul'ette は、外部 VPN (Mullvad、NordVPN、Proton VPN、Surfshark、ExpressVPN、CyberGhost、PIA、IVPN、Windscribe、WireGuard、OpenVPN…) がアクティブであることを確認します。チェックは、ロックを解除する前であっても、アプリが開くとすぐにバックグラウンドで実行されます。ロックを解除した直後にアラートが表示されます。 VPN が接続されている場合はメッセージは表示されません。
チャンネル
すでに
遊んでいる
残り %@ 分
残り %@ 分 %@ 秒
残り %@ 秒
残り %@ 時間 %@
残り1日以上
ビデオ
ビデオ
アプリを開くたびに
注目の
について
後で見る
失敗しました
失敗しました: %@
サインインに失敗しました。
コードの検証に失敗しました。
ダウンロードに失敗しました
ストリームが失敗しました
失敗しました - 再試行してください
書き込みできませんでした (ストレージ スペース?) — タップして再開します。
等しい
エメラルド
ステータス
VPN ステータス
アカウントのステータス
▶︎ オリジナル動画 %@ 件
▶︎ オリジナル動画 1本
🔒 カメラとマイクが自動的にオンになることはありません。🎥「フィルム」をタップしたときのみ (ビデオの前または最中に)。アクティブな間は赤い REC ドットが表示され、ビデオから離れるか、アプリがバックグラウンドに移行するかロックされると、録画は自動的に停止します。ビデオはアプリ内に暗号化されて iCloud の外に保存され、ユーザーの同意なしにインターネット経由で送信されたり、写真に追加されたりすることはありません。
🔒 プライベート: アプリ内にのみ保存され、iOS によって暗号化され、同意なしにインターネット経由で送信されたり、写真に追加されたりすることはなく、ロックによって保護されます。
インターフェース言語
言語
動画のタイトルを翻訳する
ビデオのタイトルはインターネット (Google 翻訳) 経由で翻訳されます。インターフェイスの残りの部分は、接続せずにローカルに変換されます。
言語を変更する
申し込む
言語が適用されました。
フランセ
システム (%@)
インターフェイスはローカルに変換されます (接続は必要ありません)。このオプションがオンになっている場合、インターネット経由で翻訳できるのはビデオ タイトルのみです。
自動
ノーマル
一時停止
プレイリスト
プレイリスト
提案
バージョン
トップへ
Shorties
Shortie
星
プロジェクトを応援
Ko-fiで応援する
私のGitHub
ご支援ありがとうございます ❤️
"""#,
        "ko": #"""
\niPhone에서 %@ 사용 가능
  회원  
  🏆 수상 경력  
 (지원되지 않음)
 (권장)
 ✓를 눌러 확인하세요.
 · 데이터 감소
 · 기본값
%@ KB/s
%@ MB
%@ MB/s
%@회 조회수
%@조회수 백만 회
%@ MB
%@ MB/s
%@ GB
%@(버퍼)
%@ subscribers
%@ 표시됨
%@ 잠김 · 1×로 돌아가려면 ↓로 스와이프하세요.
%@ 잠김 · 다시 누르기 + 1× 스와이프 ↓
%@ 베타 (%@)
%@자리
%@ 연결
%@ 대기 중
%@ 진행 중
%@ 진행 중(%@)
%@ 일시중지됨
%@ 녹음%@ · %@
%@이(가) 해제됩니다.
%@이(가) 해제됩니다. 이 작업은 취소할 수 없습니다.
%2$@자리 중 %1$@자리 입력됨
%@ 잠김 · 취소하려면 탭하세요
%@ 동영상%@
목록에 있는 %@개의 동영상%@ · 오프라인 동영상은 영향을 받지 않습니다.
연결 없이도 %@동영상%@을 사용할 수 있습니다%@.
%@ 동영상%@ · %@ 사용됨
%@ 동영상
녹화 중에 %@개의 동영상이 순서대로 재생되었습니다. 비디오를 탭하여 해당 페이지를 엽니다.
조회수 %@회
%@ · %@ — 계정 › 내 녹음
%@ · 시간 초과됨
%@ · 잠그려면 ↓로 스와이프하세요.
%@ · %@초 후에 재시도 중
%@ · 일시중지하려면 탭하세요.
%@ 항목%@ · %@이(가) 해제됩니다.
%@ — 재개하려면 탭하세요.
%@ — %@회 시도 후 실패했습니다. 다시 시작하려면 탭하세요.
%@p · 품질을 선택하려면 길게 누르세요.
1(꺼짐)
1GB(최대)
카메라 1대
100% 네이티브 iOS · 0 WebView
100 MB
1× · 정상 속도
250 MB
2× 잠김 · 다시 누르기 + 1× 스와이프 ↓
2× · ↓로 스와이프하여 잠그기
480p(데이터 세이버)
500 MB
720p: 품질과 공간 간의 적절한 균형(10분 동안 150~300MB).
구독
%@을(를) 구독했습니다
구독 ✓
구독자
홈
액세스가 거부되었습니다.
카메라 액세스가 거부되었습니다. 설정 › calcul'ette › 카메라에서 허용하세요.
소리 켜기 또는 끄기
추가
계정 이메일 주소
미리보기 표시
비밀번호 표시 또는 숨기기
추가할 수 없습니다.
서버가 추가를 거부했습니다.
현재 영상의 사진을 최종 녹화물에 추가합니다.
즐겨찾기에 추가
재생목록에 추가
즐겨찾기에 추가됨
저장된 동영상에 추가됨
“%@”에 추가됨
'나중에 보기'에 추가됨
VPN 연결이 끊어진 경우 잠금 해제 후 경고
VPN이 중단되면 경고
취소
다운로드 취소
미리보기: 표시됨
미리보기: 숨김
카메라 미리보기. 확대하려면 탭하고 이동하려면 드래그하세요.
외관
1분 후
5분 후
중단, 오류 또는 앱 종료 후 다운로드가 중지된 위치에서 다시 시작됩니다.
후면
녹음 중지
카메라 녹화 중지
영상이 끝나면 멈춰주세요
파일을 조립할 수 없습니다.
팁: 비디오의 왼쪽 또는 오른쪽을 2×로 누른 다음 아래로 스와이프하여 잠급니다.
최소 %@자리입니다.
지금은 Shorties을(를) 사용할 수 없습니다.
활성 VPN 없음
외부 VPN이 활성화되어 있지 않습니다(Mullvad, NordVPN, Proton…). 연결이 보호되지 않습니다.
귀하의 계정에서 구독을 찾을 수 없습니다.
이 섹션에는 아무것도 없습니다.
녹음 없음
녹음이 없습니다.
스트림을 찾을 수 없습니다.
프로필을 찾을 수 없습니다.
동영상 검색결과가 없습니다. 연결을 확인하거나 다른 용어를 사용해 보세요.
VPN 터널이 감지되지 않았습니다. 다시 확인하려면 탭하세요.
인터넷에 연결되어 있지 않습니다. 비디오를 다운로드하여 오프라인으로 시청하세요.
데이터가 수신되지 않았습니다.
지금은 제안사항을 찾을 수 없습니다.
현재 사용 가능한 트렌드가 없습니다.
동영상 없음
이 재생목록에는 동영상이 없습니다.
오프라인 동영상 없음
오프라인 동영상이 없습니다.
최근 재생한 동영상이 없습니다.\n동영상은 재생을 시작할 때만 기록에 추가됩니다.
언급된 동영상 없음
이 녹화에 대해 언급된 동영상이 없습니다.
이 프로필에 대한 동영상을 찾을 수 없습니다.
또한 이 동영상에는 · %@ 계정%@이 포함되어 있습니다.
자동(720p 권장)
자동(연결 기준)
Face ID / Touch ID 허용
설정 › calcul'ette › 사진에서 사진 추가를 허용합니다.
1분 앞으로
10초 앞으로
전면
'오프라인 상태입니다' 배너
빨간색 막대, '재개' 및 '계속 시청'
iOS 블루
이 프로필에 대한 구독 버튼 또는 토큰을 찾을 수 없습니다.
🎥 플레이어의 버튼
이미지 캐시가 삭제되었습니다.
남은 시간을 계산하는 중…
카메라
%@ 카메라를 사용할 수 없습니다.
%@ 카메라를 찾을 수 없습니다.
후면 카메라
전면 카메라
기본 카메라
재생 중 카메라
카테고리
카테고리: %@
카테고리: %@
이 회원은 비공개 회원이며 구독을 허용하지 않습니다.
셀룰러
이 녹화는 신원 확인된 영상 없이 이루어졌습니다.
이 아이폰은 현재 두 카메라로 촬영할 수 없습니다.
테마 변경
각 MP4 비디오는 병렬로 다운로드되는 조각으로 분할됩니다. 서버가 거부하면 앱은 자체적으로 하나의 연결로 다시 전환하고 서버가 포화되면 연결 수를 낮춥니다. 다음 다운로드에 적용됩니다.
재생목록 로드 중…
재생목록 로드 중…
제안 로드 중…
트렌드 로드 중…
전체 프로필 로드 중…
로드 중…
채널
숫자 %@
파일 암호화
코드를 선택하세요
오
라이트
코드: · %@
현재 코드
비밀번호
인증코드
코드가 잘못되었습니다. 다시 시도해 보세요.
코드가 잘못되었습니다.
셀카처럼
계정
로그인된 계정: %@\n로컬에 저장된 비디오는 보관됩니다.
계정이 로그아웃되었습니다.
계정
개인정보 보호
코드를 확인하세요
잠금을 해제하려면 현재 코드를 확인하세요.
즐겨찾기, 재생 목록, 구독 및 기록을 다시 얻으려면 계정 이메일과 비밀번호로 로그인하세요.
이 섹션에 액세스하려면 로그인하세요.
%@을(를) 구독하려면 계정 탭에서 귀하의 계정에 로그인하세요.
%@을(를) 구독하려면 계정에 로그인하세요.
연결됨
로그인되었습니다.
연결됨 · %@
로그인
로그인 중…
%@ 카메라에 연결할 수 없습니다.
연결할 수 없습니다.\n네트워크를 확인하고 다시 시도하세요.
연결이 느려지고 다운로드가 계속됩니다…
연결 끊김
로그인이 필요합니다
비디오당 연결
귀하의 비밀번호와 계정을 유지합니다
계속
계속 시청
복사
링크 복사
악센트 색상
플레이어가 열릴 때 기본적으로 소리를 음소거합니다.
크리에이터
만들 수 없습니다.
만들기(비공개)
만들기(공개)
비공개 재생목록을 만들고 이 동영상을 추가하세요.
알겠습니다. 간략하게 보여드리겠습니다.
이 동영상의 내용 · %@ 계정%@
최종 동영상: %@
온라인으로 돌아오다
Wi-Fi 없이 다운로드하기 전에 확인을 요청합니다.
이
오프라인으로 이용 가능
오프라인 사용 가능 ✓
오프라인으로 이용 가능
오프라인으로 사용 가능 · VPN 없음
나누기
데이터 %@
모바일 데이터
기간 %@
최소 지속 시간: %@분
최소 기간
시작
%@에 시작
영상을 해독합니다.
두 카메라의 암호를 해독합니다.
두 카메라의 암호를 해독하고 결합합니다.
디코딩: %@
연결이 끊김
계정 › 오프라인 동영상에서 이미 사용 가능
이미 오프라인에서 사용 가능
방해를 피하기 위해 480p로 시작합니다.
플레이어가 열리자마자 비디오를 시작합니다
%@ 구독 취소됨
끄기
끄기: "영화"가 메뉴에 유지됩니다(가운데를 누르세요).
Face ID 또는 Touch ID로 잠금 해제
앱 잠금 해제
재생 진행 상황 삭제
항목 지우기
마지막 숫자 삭제
거울효과(전면카메라)
대기 중
대기 중(재생 진행 중)
네트워크 대기 중 - 자동으로 재개됩니다.
네트워크를 기다리는 중…
진행 중
대기 중
재생 중 일시 중지됨 - 자동으로 다시 시작됩니다.
일시중지됨 · %@
%@ 녹음
녹음 진행 중, %@
녹음이 저장되지 않았습니다.
녹음이 저장되었습니다
녹음이 삭제되었습니다.
저장
사진에 저장
포토에 저장하시겠습니까?
소리 녹음(마이크)
포토에 저장됨
%@(으)로 전송된 6자리 코드를 입력하세요.
오류
HTTP 오류 %@
스트림 읽기 오류
네트워크 오류(%@)
촬영할 저장 공간이 부족합니다(500MB 미만의 여유 공간).
저장 공간이 부족합니다. 여유 공간을 확보한 후 다시 시작하려면 탭하세요.
코드가 필요합니다
내보낼 수 없습니다.
이전 표현
즐겨찾기
즐겨찾기를 추가할 수 없습니다: %@
즐겨찾기 ✓
즐겨찾기
닫기
세부정보
읽을 수 없는 암호화된 파일
파일을 찾을 수 없습니다. 다시 다운로드하려면 탭하세요.
다운로드한 파일을 찾을 수 없습니다
유선
영화: %@
이 iPhone(iPhone XS/XR 이상)에서는 두 카메라를 동시에 사용하여 촬영하는 기능이 지원되지 않습니다.
재생 중인 영화
재생 중 필름 — 카메라는 지금만 켜집니다.
필터
앱을 종료하면 화면이 흐려집니다.
그리드 스크롤을 더 부드럽게 만듭니다.
비디오 스트림을 사용할 수 없습니다.
모든 사람에게 이 속도를 유지하세요. Shorties
제스처(플레이어 및 Shorties): 동영상의 한쪽 면을 잡습니다 → 2×. 놓지 않은 채 아래로 스와이프 → 2× 잠김. 잠긴 후에 다시 눌러도 아무 것도 변경되지 않습니다. 다시 길게 누른 다음 아래로 스와이프 → 다시 1×로 돌아갑니다. 중앙 → 속도 메뉴를 누르세요. 플레이어: 왼쪽/오른쪽 두 번 탭 → −10 s / +10 s(합산), 중앙을 두 번 탭 → 화면 채우기. Shorties: 왼쪽으로 스와이프 → 작성자 프로필.
HD: 켜짐
HD: 꺼짐
HLS: 스트림 없음
기록
오프라인
오프라인 · 연결 필요 없음
오프라인 · 다운로드한 동영상
팔
재생목록 ID가 잘못되었습니다.
자격 증명이 잘못되었습니다.
PiP(화면 속 화면)
%@ 카메라를 열 수 없습니다.
이 프로필을 로드할 수 없습니다.\n아래로 당겨 다시 시도해 보세요.
Shorties을(를) 로드할 수 없습니다.\n연결을 확인하세요.
재생목록을 만들 수 없습니다.
로그인 서버에 연결할 수 없습니다.
비디오 스트림을 가져올 수 없습니다. %@
시청한 동영상 포함
시청한 동영상 포함: %@
삽입
IOS에 의해 중단됨
로그인 페이지에서 보안 토큰을 찾을 수 없습니다.
카메라를 시작할 수 없습니다.
선택한 후에만 카메라가 켜집니다.
"저장됨" 목록이 이미 비어 있습니다.
인증 요청에 실패했습니다.
재생 중인 비디오는 녹화물에 실시간으로 추가됩니다(모든 내용은 앱에 유지됩니다). 다음 녹화에 적용됩니다.
동영상을 추가할 수 없습니다.
영상을 준비하지 못했습니다.
비디오는 iPhone의 사진 라이브러리에 복사되며 더 이상 calcul'ette 잠금으로 보호되지 않습니다.
영상이 너무 짧거나 카메라가 중단되었습니다.
음소거된 동영상 시작
이 동영상의 파일을 찾을 수 없습니다.
파일은 동시에 다운로드된 조각으로 분할됩니다(예: Prism/IDM). 서버가 각 연결을 제한하면 더 빨라집니다.
파일을 찾을 수 없습니다.
낮은 대역폭 모드(설정)는 480p를 강제합니다.
서버가 작업을 거부했습니다.
서버가 즐겨찾기를 거부했습니다.
서버가 개별 다운로드를 거부합니다.
자동재생
오프라인 재생에 실패했습니다. %@
재생 실패
재생에 실패했습니다. %@
비디오 재생
이 기기에 로컬로 저장된 %@동영상%@은%@ 삭제됩니다(온라인 즐겨찾기는 영향을 받지 않습니다).
둘 다
두 카메라 모두
두 카메라 모두: 이 iPhone에서는 지원되지 않습니다.
두 코드가 일치하지 않습니다. 다시 시작하세요.
최고 평점
재생 및 디스플레이 옵션이 기본값으로 돌아갑니다. 귀하의 비밀번호와 계정은 그대로 유지됩니다.
가장 많이 본
다운로드는 정상적으로 계속됩니다.
다운로드한 동영상은 계정 › 오프라인 동영상에 연결하지 않고도 재생됩니다. 앱에 남아 있고(사진에 표시되지 않음) 중립 이름으로 암호화되어(AES-256) 잠금 장치로 보호됩니다. 스마트 다운로드: 백그라운드에서 계속되고, 앱이 종료되거나 앱이 닫힌 경우 자동으로 다시 시작되며, 시청 중인 비디오에 우선 순위를 부여합니다(낮은 우선 순위에서는 한 번에 하나만, 연결이 약한 경우 일시 중지됨). 다중 연결: 각 비디오는 더 빠르게 진행하기 위해 한 번에 여러 조각으로 다운로드됩니다.
무료
무료 · %@ 자리
%@ 해제
RAM 및 디스크 캐시를 확보합니다.
링크가 복사되었습니다
이 프로필에는 구독 링크를 사용할 수 없습니다.
재생목록 링크를 사용할 수 없습니다.
링크가 만료되었습니다(HTTP %@).
링크가 만료되었습니다. 새 링크가 요청되었습니다.
플레이
처음부터 플레이하세요
연극과 영화
오프라인으로 플레이
비디오 재생
코드 길이
무료 길이: %@부터 %@자리까지, 그런 다음 ✓를 탭하세요. 앱을 열 때 ✓도 탭해야 합니다.
실행 시 코드 화면도 숨깁니다.
IOS 앱 전환기에서 숨기기
미리보기 숨기기 또는 표시
내 녹음
내 오프라인 동영상
일시중지
마이크 거부됨: 동영상이 소리 없이 녹화됩니다.
최고 평점
추천 썸네일 · 무한 스크롤
낮은 대역폭 모드
비밀번호 변경
모델
내 계정
비밀번호
곱하기
아무것도 바꾸지 마세요
구
재생목록 이름
아니요
로그인되지 않음
이 iPhone에서는 지원되지 않습니다.
아니요, 카메라만 해당됩니다.
등급
최소 평가: %@
최소 등급
새 링크
새로운 링크…
오늘의 새로운
새로운
새 재생목록
여는 중…
설정 열기
계산기에서 직접 열기
세부정보 열기
비디오 페이지 열기
영상을 열어보세요
%@의 프로필 열기
IOS VPN 설정 열기
비디오 페이지: %@.
비디오 페이지를 사용할 수 없습니다.
비디오 페이지 또는 토큰을 사용할 수 없습니다.
기본값
설정
공유
공유…
연결되지 않음
인터넷에 연결되어 있지 않음
관심 없음
다음 자동 재생
%@ 동영상의 경우
동영상 재생 중(또는 직전)에 🎥 버튼을 탭하면 전면, 후면 또는 두 카메라 모두로 촬영할 수 있습니다. 카메라는 사용자가 요청할 때만 켜집니다.
앱을 사용하는 동안
재생 중
“%@” 동안
관련성
녹음하는 동안 움직일 수 있는 작은 창
계정 빠른 재생목록
가장 긴
가장 긴
플러스 또는 마이너스
최신
가장 많이 본
인기
당신을 위해
퍼센트
비공개
@%@의 프로필
재생 진행 상황이 지워졌습니다.
연결이 끊어지면 다운로드한 동영상을 제안합니다.
코드 화면에서만 제공
🎥 메뉴에서 먼저 제공됩니다. 카메라는 "영화"를 탭할 때만 켜집니다.
앱 열기 보호
사전 다운로드
사전 다운로드(버퍼)
썸네일 사전 로드
환경설정이 재설정되었습니다.
연결 준비 중…
다운로드 준비 중…
준비 중…
모바일 데이터에 대해 경고
%@에 게시됨
품질: %@p
품질: 480p(연결이 약함)
품질: 자동
녹음 품질
Shorties 품질
다운로드 품질
다운로드 품질
선호하는 비디오 품질
비디오를 시작하면 오프라인 다운로드가 재생에 우선순위를 부여한 후 자동으로 다시 시작됩니다.
미리 다운로드하여 기기에 보관할 수 있는 최대 동영상 양입니다. 크기가 클수록 느린 연결로 인한 중단이 줄어듭니다.
사
세션 새로 고침
새로고침 Shorties
재생 중 속도가 느려짐
천천히
순위
16:9 검정 막대 자르기
검색
동영상, 스타, 채널 검색…
추천 검색어
처음부터 다시 시작하세요
다운로드를 재개하려면 인터넷에 다시 연결하세요.
10초 뒤로
화면을 가득 채우세요
이름 바꾸기
마지막 위치에서 각 비디오를 다시 시작합니다(다시 시작 버튼).
이력서
처음부터 다시 시작
중단한 부분부터 다시 시작
%@에 재개
앱 종료 후 재개 중…
자동 이력서
%@에 재개 · 다시 시작
재개 중…
4:3 축소판에서 검은색 막대를 제거합니다.
즐겨찾기에서 제거
즐겨찾기에서 삭제됨
저장된 동영상에서 삭제되었습니다.
돌아가기
햅틱 피드백
다시 다운로드
다시 확인하세요
산호빛 레드
반응
최근
다시 시도하세요
설정
VPN 설정
재설정
환경설정 재설정
환경설정을 재설정하시겠습니까?
로그인 서버에서 예기치 않은 응답이 발생했습니다.
불안정한 네트워크
결과
구독
단일 카메라에 적용됩니다. 두 카메라 모두 사용 시: 최대 720p.
코드 입력
먼저 현재 코드를 입력하세요.
%@자리 코드를 입력하세요. 자동으로 확인됩니다.
스타, 모델, 채널을 탐색하려면 용어를 입력하거나 '계정'으로 전환하세요.
코드를 입력하여 앱을 엽니다.
코드를 입력한 후 ✓를 탭하세요.
%@자리 숫자를 다시 입력하세요.
코드를 다시 입력한 후 ✓를 탭하세요.
저장 중…
로그인
계정에 로그인
로그아웃
로그아웃하시겠습니까?
계정에서 로그아웃
구독 취소
다시 로그인
사전 다운로드된 세그먼트(최대 %@개)
칠
서버: HTTP %@
서버 사용 중(HTTP %@)
세션과 쿠키가 동기화되었습니다.
세션이 만료되었습니다. 계정 탭에서 다시 로그인하세요.
다크
소리 끄기
마이크 소리
마이크 소리: 켜짐
마이크 소리: 꺼짐
비디오 출력을 사용할 수 없습니다(%@ 카메라).
빼기
스타와 모델
장치 설정을 따릅니다.
삭제
이 녹음을 삭제하시겠습니까?
다운로드 삭제
다운로드를 삭제하시겠습니까?
저장된 동영상을 삭제하시겠습니까?
모든 녹음 삭제
모든 녹음을 삭제하시겠습니까?
모든 오프라인 동영상 삭제
오프라인 동영상을 모두 삭제하시겠습니까?
동영상 페이지에서 '오프라인 다운로드'를 탭하세요(품질을 선택하려면 길게 누르세요). Shorties에서: 화면 중앙을 길게 누르세요. › "오프라인 다운로드".\n\n다운로드한 동영상은 연결 없이 재생됩니다.
시스템
태그: %@
비디오 버퍼가 지워졌습니다.
인기 급상승
오늘날의 트렌드
미끼 계산기 테스트
비디오를 탭하여 해당 페이지를 엽니다.
오프라인으로 재생하려면 탭하세요. 삭제하려면 왼쪽으로 스와이프하세요. 더 많은 옵션을 보려면 길게 누르세요.
일시중지하려면 탭하세요.
재개하려면 탭하세요.
항상 밝은 모드
항상 어두운 모드
모두
재생 중에는 모든 다운로드가 일시 중지된 후 자동으로 다시 시작됩니다.
모두 지우기
모두 일시중지
모두 재개
모두 삭제
모두
정렬: %@
정렬 기준
삼
나머지 비디오를 미리 다운로드합니다. 연결이 약한 경우에 적합합니다.
이 기기에서는 HLS 다운로드가 불가능합니다.
다운로드가 취소되었습니다.
이미 다운로드가 진행 중입니다.
다운로드가 중단되었습니다. 다시 시작하려면 탭하세요.
다운로드 시작됨 · 계정 › 오프라인 동영상
다운로드 시작됨 · 계정에서 찾으세요 › 오프라인 동영상
다운로드가 삭제되었습니다.
재생 중 다운로드
다운로드 중… %@
다운로드
오프라인 저장
오프라인으로 다운로드(%@p)
다운로드됨 · %@
인증 URL이 잘못되었습니다.
로그인 URL이 잘못되었습니다.
즐겨찾기 URL이 잘못되었습니다.
잘못된 URL
일
재생 중에는 낮은 우선순위로 한 번에 하나만 다운로드할 수 있습니다.
단일 연결…
기본적으로 HD 비디오만
로그인하려면 계정 이메일 주소(사용자 이름 아님)를 사용하세요.
VPN 연결됨
VPN 연결됨 ✓
VPN이 끊어졌습니다.
VPN 연결이 끊어졌습니다.
VPN 연결 끊김 · 오프라인 동영상 사용 가능
외부 VPN
2단계 검증이 필요합니다.
확인
코드를 확인하세요
비밀번호 잠금
비밀번호 잠금이 꺼졌습니다.
지금 잠그세요
재생목록에 제목을 지정하세요.
귀하의 계정에 연결된 이메일 주소(사용자 이름 아님)를 입력하세요.
받은 코드를 입력하세요.
이메일 주소와 비밀번호를 입력해주세요.
"저장된" 목록 비우기
이미지 캐시 지우기
비디오 버퍼 지우기
비디오
재생목록에 동영상이 추가되었습니다.
원본 영상
대형 비디오 + 카메라 썸네일
비디오 삽입
오프라인 비디오
영상을 볼 수 없습니다
동영상이 다운로드됨
비디오
원본 동영상
프로필 동영상
오프라인 동영상
오프라인 동영상이 삭제되었습니다.
오프라인 비디오, 녹화물, 썸네일 및 캐시는 이 iPhone의 키체인에 보관된 키로 암호화됩니다(AES-256). 중립 파일 이름: 앱의 파일을 찾아보면 아무것도 읽을 수 없습니다.
로컬 동영상이 삭제되었습니다.
동영상, 스타, 모델, 채널…
보라색
소수점
속도
재생 속도
속도 및 옵션
보기
세부정보 보기
원본 영상 보기
프로필 보기
원본 동영상 보기(%@)
내 오프라인 동영상 보기
저장된 동영상이 여기에 표시됩니다.\n계정 즐겨찾기를 다시 받으려면 로그인하세요.
로컬에 저장된 동영상과 비밀번호는 그대로 유지됩니다.
로컬에 저장된 비디오는 보관됩니다.
외부 VPN 연결이 방금 끊어졌습니다. 귀하의 연결은 더 이상 보호되지 않습니다.
연결이 VPN을 다시 통과합니다.
Wi-Fi를 사용할 수 없습니다. 그래도 다운로드하시겠습니까?
Wi-Fi를 사용할 수 없습니다. 720p 비디오의 무게는 대개 150~300MB입니다. 그래도 다운로드하시겠습니까?
오프라인 상태입니다
오프라인 상태입니다. 다운로드한 동영상을 계속 볼 수 있습니다.
조회수
확인 중…
출시 시 확인
고속 Wi-Fi: 낮은 우선순위에서는 한 번만 다운로드됩니다. 약한 연결, 셀룰러 또는 비디오 로드 중: 일시 중지되고 재생이 끝나면 다시 시작됩니다.
영
후면
남은 시간 계산 중…
calcul'ette은 외부 VPN(Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…)이 활성화되어 있는지 확인합니다. 잠금 해제 전이라도 앱이 열리자마자 백그라운드에서 확인이 실행됩니다. 잠금 해제 직후에 경고가 나타납니다. VPN이 연결되어 있으면 메시지가 표시되지 않습니다.
채널
이미
연주하다
%@분 남음
%@분 %@초 남음
%@초 남음
%@시간 %@ 남음
하루 이상 남았습니다
비디오
비디오
앱이 열릴 때마다
추천
소개
나중에 시청하기
실패
실패: %@
로그인에 실패했습니다.
코드 확인에 실패했습니다.
다운로드 실패
스트리밍 실패
실패 — 다시 시도
쓸 수 없습니다(저장 공간?). 다시 시작하려면 탭하세요.
같음
에메랄드
상태
VPN 상태
계정 상태
▶︎ 원본 동영상 %@개
▶︎ 원본 영상 1개
🔒 카메라와 마이크는 절대로 자동으로 켜지지 않습니다. 🎥 "영화"(동영상 재생 전 또는 도중)를 탭할 때만 켜집니다. 빨간색 REC 점이 활성화된 동안 계속 표시되며, 동영상에서 나가거나 앱이 백그라운드로 전환되거나 잠기면 녹화가 자동으로 중지됩니다. 비디오는 암호화되어 iCloud 외부에 보관되며, 귀하의 동의 없이는 절대 인터넷을 통해 전송되거나 사진에 추가되지 않습니다.
🔒 비공개: 앱에만 저장되고 iOS로 암호화되며 동의 없이는 인터넷을 통해 전송되거나 사진에 추가되지 않으며 잠금으로 보호됩니다.
인터페이스 언어
언어
동영상 제목 번역
동영상 제목은 인터넷(Google 번역)을 통해 번역됩니다. 인터페이스의 나머지 부분은 연결 없이 로컬로 변환됩니다.
언어 변경
적용
언어가 적용되었습니다.
프랑세즈
시스템(%@)
인터페이스는 로컬로 변환됩니다(연결이 필요하지 않음). 옵션이 켜져 있으면 비디오 타이틀만 인터넷을 통해 번역될 수 있습니다.
자동
보통
일시중지
재생목록
재생목록
제안
버전
탑
Shorties
Shortie
별
프로젝트 후원
Ko-fi에서 후원하기
내 GitHub
후원해 주셔서 감사합니다 ❤️
"""#,
        "zh-Hant": #"""
\n%@ 可在 iPhone 上使用
  成員  
  🏆 獲獎  
 （不支持）
 （受到推崇的）
 觸摸 ✓ 進行確認。
 · 減少數據
 · 預設情況下
%@ KB/秒
%@ MB
%@ MB/秒
%@ 次觀看
%@ M 次觀看
%@ MB
%@ MB/秒
%@去
%@（緩衝區）
%@ 個訂閱者
顯示%@
%@被阻止·滑動↓返回1×
%@ 被阻止 · 按 + 滑動 ↓ 1×
%@ 測試版 (%@)
%@ 號碼
%@ 個連接
%@等待
%@正在進行中
%@ 正在進行中 (%@)
%@ 暫停
%@ 筆記錄%@ · %@
%@將會被釋放。
%@將會被釋放。果斷行動。
輸入了 %@ 個數字，共 %@ 個數字
%@已鎖定·觸摸即可取消
%@影片%@
清單中的 %@ 個視頻%@ · 不要觸摸離線視頻
無需連接即可%@觀看影片%@。 %@
使用了 %@ 個影片%@ · %@
%@ 個視頻
錄製過程中依序播放了 %@ 個影片。點擊影片以開啟其文件。
%@ 次觀看
%@ · %@ — 帳號 › 我的錄音
%@ · 超出截止日期
%@ · 滑動 ↓ 鎖定
%@ · %@ 秒內的新嘗試
%@·點按即可暫停
%@ 元素%@ · %@ 將會被釋放。
%@ — 觸摸即可恢復。
%@ — 嘗試 %@ 次後失敗，觸碰即可恢復。
%@p · 保持選擇品質
1（禁用）
1 GB（最大）
1台相機
100% 原生 iOS · 0 WebView
100MB
1×·正常速度
250MB
2× 阻擋 · 按 + 滑動 ↓ 為 1×
2×·滑動↓進行格擋
480p（經濟）
500MB
720p：品質與空間之間的良好折衷（約 150–300 MB，10 分鐘）。
訂閱
訂閱了%@
訂閱者 ✓
訂閱者
歡迎
拒絕訪問
相機訪問被拒絕。在“設定”>“計算器”>“相機”中授權。
開啟或關閉聲音
添加
帳戶電子郵件地址
顯示預覽
顯示或隱藏密碼
無法新增
新增被伺服器拒絕。

加入收藏夾
新增到播放列表
已加入至收藏夾

添加到“%@”

解鎖後如果 VPN 斷開則發出警報

取消
取消下載

預覽：隱藏

外貌
1分鐘後
5分鐘後
中斷、錯誤或關閉應用程式後，下載將從中斷處繼續。
後退
停止錄音
停止攝影機錄製
停在影片末尾
無法組裝
提示：按住影片的左側或右側可切換至 2 倍，然後向下滑動可鎖定。
Au moins %@ chiffres.

沒有活動的 VPN
沒有活動的外部 VPN（Mullvad、NordVPN、Proton...）。您的連線不受保護。


無錄音
沒有錄音。

未找到設定檔。
没有视频结果。檢查連接或更改術語。
未偵測到 VPN 隧道·點擊進行雙重檢查
没有互联网连接。下載影片以供離線觀看。
沒有收到數據


沒有視頻

沒有離線視頻
沒有離線視訊。
最近沒有啟動任何影片。 \n影片僅在您開始播放時才會新增至歷史記錄。
沒有視頻評級

找不到該個人資料的影片。
Aussi dans cette vidéo · %@ compte%@
自動（建議 720p）


允許在“設定”>“計算器”>“照片”中新增照片。

向前移動 10 秒
前
「您已離線」橫幅


找不到此設定檔的訂閱按鈕或令牌。

圖像快取已清除。
正在計算剩餘時間...
相機
Caméra %@ indisponible.
Caméra %@ introuvable.
後置攝像頭
前置鏡頭
預設相機
播放期間的相機
類別
分類：%@
分類：%@

蜂窩網路
這段錄音是在沒有辨識影片的情況下錄製的。
這款 iPhone 目前無法同時使用兩個相機進行拍攝。
更改主題
每个 MP4 视频都被分成并行下载的片段。如果服务器拒绝，应用程序将返回到单独的连接，并在服务器饱和时减少数量。適用於將來的下載。

正在加載您的播放清單...
正在加載建議...
加載趨勢...
正在載入完整資料...
載入中…
鏈條
號碼%@
文件加密
選擇代碼
五
清除
有效代碼 · %@
目前程式碼
訪問代碼
驗證碼
代碼不正確。再試一次。
代碼無效。
就像自拍一樣
帳戶
關聯的帳戶：%@\n您本機儲存的影片將保留。
帳戶已中斷連線。
帳戶
保密性
確認碼

使用您的帳戶電子郵件地址和密碼登錄，尋找您的收藏夾、播放清單、訂閱和歷史記錄。
登入以存取此部分。
在「帳戶」標籤中登入您的帳戶以訂閱 %@。
登入您的帳戶以訂閱 %@。
已連接
連線成功。
已連接·%@
聯繫
連接正在進行中...
無法連接到相機 %@。
連接不可用。 \n请检查您的网络，然后重试。
連線速度慢，下載繼續...
連線遺失
需要登入
視訊連線
保留您的存取代碼和帳戶
繼續
繼續觀看
複製
複製連結
強調色

創作者
無法創建
創建（私人）
創建（公共）
建立私人播放清單並將該影片新增至其中。
好吧，我們會少展示一些。
在此影片中 · %@ 帳號%@
最終渲染：%@
重新上線

二
離線可用
離線可用 ✓
離線可用
離線可用 · 無需 VPN
劃分
數據%@
行動數據
持續時間%@
最短持續時間：%@ 分鐘
最短持續時間
開始
從%@開始
視訊解密。
兩台相機的解密。
兩個攝影機的解密和組裝。
解碼：%@
已斷開連接
已在帳戶中使用 › 離線視頻
已經可以離線使用
從 480p 開始以避免剪輯
播放器一打開就開始播放視頻
取消訂閱 %@
殘障人士
停用：「電影」保留在選單中（按住中心）
使用 Face ID 或 Touch ID 解鎖
解鎖應用程式
清晰的閱讀進度
清除條目
清除最後一位數字
鏡面效果（前置鏡頭）
等候接聽
等待中（正在播放）
等待網路-自動恢復
等待網路...
進行中
在隊列中
播放期間暫停 - 自動恢復
暫停中·%@
註冊%@
註冊正在進行中，%@
錄音未保存
儲存的錄音
已刪除記錄。
節省
儲存到照片
保存到照片？
錄製聲音（麥克風）
保存在照片中
輸入發送至 %@ 的 6 位數代碼。
錯誤
HTTP 錯誤 %@
讀取流時出錯
網路錯誤 (%@)
拍攝儲存空間不足（可用空間少於 500 MB）。
儲存空間不足 — 釋放空間，然後點擊即可恢復。
需要程式碼
無法匯出
以前的表達
最喜歡的
不可能的最愛：%@
收藏 ✓
收藏夾
關閉
形式
加密檔案無法讀取
未找到檔案 — 觸碰即可重新下載。
找不到下載的文件
有線
電影：%@

邊玩邊拍
播放期間拍攝 — 相機現在只打開
過濾器
退出應用程式時螢幕模糊
讓網格滾動更加順暢
視訊串流不可用。
讓所有矮個子保持這個速度
手勢（玩家和 Shorties）：按住影片的一側 → 2×。不放手，向下滑動→2×受阻。一旦被阻擋，再次按住不會改變任何東西；重新按住然後向下滑動 → 返回到 1×。按住中心→速度選單。玩家：雙擊左/右 → −10 s / +10 s（累計），雙擊中心 → 填滿螢幕。短褲：向左滑動→創作者個人檔案。
高清：已啟用
高畫質：已停用
HLS：無流量
歷史
離線
離線·無需連接

八

憑證無效。
畫中畫 (PiP)
Impossible d'ouvrir la caméra %@.
無法載入此設定檔。 \n下拉以重試。
無法載入 Shorties。 \n請檢查您的連線。
無法建立播放清單。

無法檢索視訊串流。 %@
包括觀看的視頻
Inclure la vidéo regardée : %@
鑲嵌
被 iOS 中斷
在登入頁面上找不到安全令牌。
相機無法啟動。
相機僅在您選擇後才會開啟。


当前播放的视频会实时添加到您的录音中（所有内容都保留在应用程序中）。適用於下一次錄音。
無法新增影片。
無法準備影片。


靜音播放視頻
找不到該影片的檔案。
文件被分成同时上传的块（如 Prism/IDM）。當伺服器限制每個連線時速度更快。
找不到該文件。
低連線模式（設定）強制 480p。

服務生拒絕了最喜歡的。
伺服器拒絕分段下載
自動播放
無法離線播放。 %@
無法閱讀
無法閱讀。 %@
影片播放
在此裝置上本地儲存的%@個影片%@將被刪除（您的線上收藏夾不受影響）。 %@
兩個都
兩台相機
雙鏡頭：此 iPhone 不支援
兩個代碼不符。重新開始。
評價最高
播放和顯示選項將恢復為預設值。您的存取代碼和帳戶將保持不變。
觀看次數最多的
下載繼續正常進行。
下載的影片可以透過帳號 › 離線影片離線播放。它們保留在應用程式中（在照片中不可見），以中性名稱加密 (AES-256)，並受鎖保護。智慧電話： ils continuent en arrière-plan, reprennent seuls après une coupure ou si l'app est fermée, et laissent la Priorité à la vidéo que vousthoughtez (un seul à laal en, resleion lam en or respaion, seul faible)。多重連結：每個影片一次下載多個片段，以加快速度。
自由的
免費 · %@ 位
免費%@
釋放 RAM 內存和磁碟緩存
連結已複製
此設定檔的訂閱連結不可用。

連結已過期（HTTP %@）
鏈接已過期，請求新鏈接
讀
從頭開始讀
閱讀和電影
離線閱讀
播放影片
程式碼長度
自由長度：%@ 到 %@ 位，然後點選 ✓。打開時，您還需要觸摸✓。
甚至在啟動時隱藏代碼輸入螢幕
隱藏在 iOS 多工處理中
隱藏或顯示預覽
我的錄音
我的影片離線
暫停

最受好評
推薦縮圖·無限滾動
弱連結模式
更改密碼
型號
我的帳戶
密碼
乘
不要改變任何東西
九
播放清單名稱
不
未連接
此 iPhone 不支援
不，只有相機
筆記
最低評分：%@
最低分數
新連結
新連結...
今日新聞
新的
新播放列表
開幕…
開啟設定
直接在計算機上打開
開啟文件
開啟影片檔案
打開視頻
打開%@的個人資料
開啟 iOS VPN 設定
影片頁：%@。
影片頁面不可用。
視訊頁面或令牌不可用。
預設情況下
設定
分享
分享…
無連接
沒有網路連線
不感興趣
自動移動到下一個
在 %@ 個影片期間
During (or just before) a video, tap the 🎥 button to film with the front camera, rear camera, 或 both.相機僅在您要求時開啟。
使用應用程式時
讀書期間
在「%@」期間
關聯
錄音時可移動的小窗口
帳戶快速播放列表
更長
更長
或多或少
最近的
觀看次數最多的
受歡迎的
為你
百分比
私人的
@%@的個人資料
閱讀進度清零。
連接丟失時提供您下載的視頻
僅在代碼螢幕上提供
首先在選單中提供🎥。只有當您點擊「拍攝」時相機才會開啟。
保護應用程式打開
預先下載
預先下載（緩衝區）
預載縮圖
偏好設定重置。
正在準備連接...
正在準備下載...
準備…
防止使用行動數據
發佈於 %@
質量：%@p
質量：480p（弱連接）
品質：汽車
錄音品質
短褲的品質
下載品質
下載品質
首選視訊品質
當您啟動影片時，離線下載會保留播放優先級，然後自行恢復。
提前下載並保存在裝置上的最大影片量。它越大，慢速連線上的斷線就越少。
四
刷新會話
刷新短褲
播放時慢動作
放慢速度
秩
16:9 黑條裁剪
研究
搜尋影片、明星、頻道...
建議搜尋
從頭開始
重新連接到互聯網以恢復此下載。
返回 10 秒
填滿螢幕
重新命名
在最後位置恢復每個影片（重新開始按鈕）
恢復
從頭開始
從我上次停下的地方繼續
於 %@ 繼續
關閉應用程式後繼續...
自動恢復
在 %@ 繼續 · 重新開始
恢復…
刪除 4:3 縮圖上的黑條
從收藏夾中刪除
已從收藏夾中刪除
從錄製的影片中刪除
後退
觸覺回饋
重新下載
複查
珊瑚紅
反應
最近的
再試一次
設定
VPN 設定
重置
重置偏好設定
重置偏好設定？
連線伺服器出現意外回應。
網路不穩定
結果
訂閱
適用於單一相機。使用兩台攝影機：最高 720p。
代碼輸入
首先輸入您目前的代碼。
輸入 %@ 位數字的代碼。它將自動驗證。
輸入術語或滑動至「帳戶」以探索明星、模特兒和頻道。
輸入您的代碼以打開應用程式。
輸入您的代碼，然後點擊 ✓。
再次輸入您的 %@ 號碼。
再次輸入您的代碼，然後點擊 ✓。
備份...
登入
登入帳戶
退出
退出？
登出帳戶
退訂
重新連接
預下載片段（最多 %@）
七
伺服器：HTTP %@
伺服器繁忙（HTTP %@）
會話和 cookie 同步。
會話已過期 — 在「帳戶」標籤中重新登入。
黑暗的
音切
麥克風聲音
麥克風聲：開
麥克風聲音：靜音
視訊輸出不可用（攝影機 %@）。
減去
明星和模特兒
遵循設備設置
刪除
刪除這段錄音嗎？
刪除下載
刪除下載？
刪除錄製的影片？
刪除所有記錄
刪除所有記錄？
刪除所有離線視頻
離線刪除所有影片？
在視訊卡上，點選「離線下載」（按住可選擇品質）。在 Shorties 中：按住螢幕中央 ›「離線下載」。 \n\n無需連接即可播放下載的影片。
系統
標籤：%@
視訊緩衝區已清空。
趨勢
當今的趨勢
測試誘餌計算器
觸摸影片以開啟其文件。
輕觸離線閱讀·向左滑動刪除·按住查看更多選項。
觸摸暫停
觸摸即可恢復
始終處於清晰模式
始終處於深色模式
全部
所有下載都會在播放期間暫停，然後自行恢復。
全部清除
暫停一切
全部拿回來
全部刪除
全部
排序：%@
排序方式
三
提前下載影片的其餘部分 - 非常適合弱連接

下載已取消
下載已正在進行中
下載中斷 — 點選即可恢復。
下載已開始 · 帳戶 › 離線視頻
已開始下載 · 在帳戶中找到它 › 離線視頻
下載已刪除
邊玩邊下載
下載...%@
下載
離線下載
離線下載 (%@p)
已下載·%@
驗證 URL 無效。
登入網址無效。
書籤 URL 無效。
無效網址
一個
播放期間一次只下載一項，優先順序低。
只需一個連接...


連接VPN
連接 VPN ✓
VPN 切斷
VPN 已斷開
VPN已斷開·可離線觀看視頻
外部VPN
需要兩因素驗證。
驗證
驗證程式碼
密碼鎖
代碼鎖定已停用。
立即鎖定
請給播放清單一個標題。


請輸入您的電子郵件地址和密碼。
清空“已儲存”列表
清除圖像快取
清除視訊緩衝區
影片
影片已新增至播放列表
原創影片

拉取視頻
離線影片
影片不可用
影片已上傳
影片
原創影片
簡介影片
離線影片
離線影片已刪除。

本地影片已刪除。
影片、明星、模特兒、頻道…
紫色的
小數點
速度
閱讀速度
速度和選項
看
查看文件
觀看原始視頻
查看個人資料
Voir les vidéos d'origine (%@)
離線觀看我的視頻
您儲存的影片將顯示在此。 \n登入以尋找您帳戶中最喜愛的影片。

您本地保存的影片將被保留。
您的外部 VPN 剛剛斷開連線。您的連線不再受到保護。
您的連線再次透過 VPN。
您沒有使用 Wi-Fi。還下載嗎？
您沒有使用 Wi-Fi。 720p 影片的大小通常為 150 到 300 MB。還是下載吧？
您離線
您處於離線狀態 - 您下載的影片仍然可用。
意見
確認…
打開後檢查
快速 Wi-Fi：低優先順序的單次下載。連線弱、蜂窩網路或影片載入：暫停、播放結束時恢復。
零
後退
計算剩餘時間...
calcul'ette 檢查外部 VPN 是否處於活動狀態（Mullvad、NordVPN、Proton VPN、Surfshark、ExpressVPN、Cyber​​Ghost、PIA、IVPN、Windscribe、WireGuard、OpenVPN 等）。打開時甚至解鎖之前都會在背景進行驗證；解鎖後立即顯示警報。如果連接了 VPN，則不會顯示任何訊息。
鏈條
已經
目前正在閱讀
還剩 %@ 分鐘
剩餘時間 %@ 分 %@ 秒
餘數%@
餘數 %@ 小時 %@
停留超過一天
影片
影片
每次開場時
精選
關於
稍後觀看
失敗
失敗：%@
登入失敗。
程式碼驗證失敗。
下載失敗
流動失敗
失敗——再試一次
無法寫入（儲存空間？）－觸摸即可恢復。
平等的
翠
狀態
VPN 狀態
帳戶狀態
▶︎ %@個原創視頻
▶︎ 1個原創視頻
🔒 相機和麥克風永遠不會自行打開：僅當您觸摸 🎥“電影”（在視頻之前或期間）時。當它們處於活動狀態時，紅色 REC 徽章仍然可見，如果您退出影片、應用程式進入背景或鎖定，錄製會自動停止。影片保留在應用程式中，經過加密，位於 iCloud 之外，未經您的同意，絕不會透過網路發送或添加到照片中。
🔒 私人：僅儲存在應用程式中，由 iOS 加密，未經您的同意絕不會透過網路傳送或新增至照片中，並受鎖保護。
介面語言
語言
翻譯影片標題
影片標題透過網路翻譯（Google翻譯）。介面的其餘部分是本地翻譯的，沒有連接。
更改語言
申請
應用語言。
法語
系統（%@）
介面在本地進行翻譯（無需登入）。如果啟用該選項，則只能透過 Internet 翻譯影片標題。
汽車
普通的
休息
播放清單
播放清單
建議
版本
頂部
短褲
短褲
星星
支持本專案
在 Ko-fi 上支持我
我的 GitHub
感謝你的支持 ❤️
"""#,
        "pt-PT": #"""
\n%@ disponível no iPhone
  Membro  
  🏆 Premiado  
 (não suportado)
 (recomendado)
 Toque em ✓ para confirmar.
 · dados reduzidos
 · por defeito
%@ KB/s
%@MB
%@MB/s
%@ mil visualizações
%@ milhões de visualizações
%@MB
%@MB/s
%@ Vá
%@ (buffer)
%@ inscritos
%@ apresentado
%@ bloqueado · deslize ↓ para voltar a 1×
%@ bloqueado · pressione + deslize ↓ durante 1×
%@ beta (%@)
%@ números
%@ ligações
%@ à espera
%@ em curso
%@ em curso (%@)
%@ em pausa
%@ registo%@ · %@
%@ será lançado.
%@ será lançado. Ação definitiva.
%@ de %@ dígitos introduzidos
%@ bloqueado · toque para cancelar
%@ vídeo%@
%@ vídeo%@ na lista · não toque em vídeos offline
%@ vídeo%@ disponível%@ sem ligação.
%@ vídeo%@ · %@ utilizado
%@ vídeos
%@ vídeos reproduzidos durante a gravação, por ordem. Toque num vídeo para abrir o seu ficheiro.
%@ visualizações
%@ · %@ — Conta › As minhas gravações
%@ · prazo excedido
%@ · deslize ↓ para bloquear
%@ · nova tentativa em %@ s
%@ · toque para pausar
%@ elemento%@ · %@ será libertado.
%@ — toque em para continuar.
%@ — falhou após %@ tentativas, toque para retomar.
%@p · manter para escolher a qualidade
1 (desativado)
1GB (máx.)
1 câmara
iOS 100% nativo · 0 WebView
100MB
1× · velocidade normal
250MB
2× bloqueado · pressione + deslize ↓ durante 1×
2× · deslizar ↓ para bloquear
480p (Economia)
500MB
720p: bom compromisso entre qualidade e espaço (≈ 150–300 MB durante 10 min).
Assinaturas
Inscrito em %@
Subscritor ✓
Assinantes
Bem-vindo
Acesso negado
Acesso à câmara negado. Autorize-o em Definições › Calculadora › Câmara.
Ligar ou desligar o som
Adicionar
Endereço de e-mail da conta
Mostrar visualização
Mostrar ou ocultar palavra-passe
Não foi possível adicionar
Adição recusada pelo servidor.
Adiciona o fotograma de vídeo atual à gravação final.
Adicionar aos favoritos
Adicionar a uma lista de reprodução
Adicionado aos favoritos
Adicionado aos vídeos gravados
Adicionado a “%@”
Adicionado a “Ver mais tarde”
Alerta após desbloquear se a VPN estiver desligada
Alertar se a VPN for interrompida
Cancelar
Cancelar download
Visualização: apresentada
Visualização: oculta
Visão geral da câmara. Toque para ampliar, arraste para mover.
Aparência
Após 1 minuto
Depois de 5 minutos
Após uma interrupção, erro ou fecho da aplicação, o download continua de onde parou.
Voltar
Pare de gravar
Pare a gravação da câmara
Pare no final do vídeo
Não é possível montar
Dica: segure o lado esquerdo ou direito do vídeo para alternar para 2x e deslize para baixo para bloquear.
Pelo menos %@ dígitos.
Não existem Shorties disponíveis de momento.
Nenhuma VPN ativa
Sem VPN externa ativa (Mullvad, NordVPN, Proton…). A sua ligação não está protegida.
Nenhuma assinatura encontrada na sua conta.
Nenhum conteúdo nesta secção.
Sem gravação
Sem gravação.
Nenhuma transmissão encontrada
Nenhum perfil encontrado.
Sem resultado de vídeo. Verifique a ligação ou altere o termo.
Nenhum túnel VPN detetado · toque para verificar novamente
Sem ligação à internet. Descarregue vídeos para assistir offline.
Nenhum dado recebido
Nenhuma sugestão encontrada ainda.
Sem tendência disponível no momento.
Nenhum vídeo
Não há vídeos nesta playlist.
Nenhum vídeo offline
Sem vídeos offline.
Nenhum vídeo lançado recentemente.\nUm vídeo só é adicionado ao histórico quando se começa a reproduzi-lo.
Nenhum vídeo avaliado
Nenhum vídeo classificado para esta gravação
Não foram encontrados vídeos para este perfil.
Também neste vídeo · %@ conta%@
Automático (720p recomendado)
Automático (dependendo da ligação)
Permitir Face ID/Touch ID
Permitir a adição de fotografias em Definições › calculadora › Fotografias.
Vá em frente 1 minuto
Avance 10 segundos
Antes
Banner “Está offline”
Barras vermelhas, “Retomar” e “Continuar a ver”
iOS azul
Botão ou token de assinatura não encontrado para este perfil.
🎥 botão no player
Cache de imagens limpa.
Calculando o tempo restante…
Câmera
Câmara %@ indisponível.
Câmara %@ não encontrada.
Câmera traseira
Câmara frontal
Câmera padrão
Câmara durante a reprodução
Categoria
Categoria: %@
Categorias: %@
Este membro é privado e não aceita assinaturas.
Celular
Esta gravação foi feita sem vídeo identificado.
Este iPhone não pode fotografar com as duas câmaras neste momento.
Alterar tema
Cada vídeo MP4 está dividido em partes descarregadas em paralelo. Se o servidor recusar, a aplicação volta à ligação sozinha e reduz o número se o servidor saturar. Aplica-se a downloads futuros.
A carregar a lista de reprodução…
A carregar as suas playlists…
Carregando sugestões…
Tendências de carregamento…
Carregando perfil completo…
Carregando…
Correntes
Número %@
Encriptação de arquivo
Escolha um código
Cinco
Claro
Código ativo · %@
Código atual
Código de acesso
Código de verificação
Código incorreto. Tente novamente.
Código inválido.
Como uma selfie
Conta
Conta ligada: %@\nos seus vídeos guardados localmente serão retidos.
Conta desligada.
Contas
Confidencialidade
Confirmar código
Confirme o seu código atual para desativar o bloqueio.
Faça login com o endereço de e-mail e a palavra-passe da sua conta para encontrar os seus favoritos, listas de reprodução, subscrições e histórico.
Faça login para aceder a esta secção.
Faça login na sua conta no separador Conta para subscrever %@.
Faça login na sua conta para subscrever %@.
Conectado
Ligado com sucesso.
Ligado · %@
Conexão
Ligação em andamento…
Não foi possível ligar à câmara %@.
Ligação indisponível.\nVerifique a sua rede e tente novamente.
Ligação lenta, o download continua…
Conexão perdida
Login necessário
Ligações de vídeo
Guarde o seu código de acesso e a sua conta
Continuar
Continuar a assistir
Cópia
Copiar link
Cor de destaque
Silencia o som por defeito ao abrir o player
Criador
Não foi possível criar
Criar (Privado)
Criar (Público)
Crie uma lista de reprodução privada e adicione-lhe este vídeo.
Ok, vamos mostrar menos.
Neste vídeo · %@ conta%@
Na renderização final: %@
De volta on-line
Peça confirmação antes de descarregar fora do Wi-Fi
Dois
Disponível offline
Disponível offline ✓
Disponível offline
Disponível offline · sem VPN
Dividir
Dados %@
Dados móveis
Duração %@
Duração mínima: %@ min
Duração mínima
Começo
Começa em %@
Desencriptação de vídeo.
Desencriptação de ambas as câmaras.
Desencriptação e montagem das duas câmaras.
Descodificação: %@
Desconectado
Já disponível em Conta › Vídeos offline
Já disponível offline
Começa nos 480p para evitar cortes
Inicia o vídeo assim que o player abre
Cancelar subscrição em %@
Desabilitado
Desativado: “Filme” permanece no menu (manter o centro premido)
Desbloquear com Face ID ou Touch ID
Desbloqueie a aplicação
Limpar o progresso da leitura
Limpar entrada
Limpar último dígito
Efeito espelho (câmara frontal)
Em espera
Esperando (atualmente a jogar)
Aguarda rede – retoma automática
À espera pela rede…
Em curso
Na fila
Pausado durante a reprodução – retoma automática
Em pausa · %@
Registo de %@
Registo em curso, %@
Gravação não guarda
Gravação guardada
Registos excluídos.
Salvar
Guardar em fotos
Guardar em fotos?
Gravar som (microfone)
Guardado em fotos
Introduza o código de 6 dígitos enviado para %@.
Erro
Erro HTTP %@
Erro ao ler fluxo
Erro de rede (%@)
Espaço de armazenamento insuficiente para filmagens (menos de 500 MB livres).
Espaço de armazenamento insuficiente — liberte espaço e toque para retomar.
Exigir código
Não foi possível exportar
Expressão anterior
Favorito
Favorito impossível: %@
Favorito ✓
Favoritos
Fechar
Forma
Ficheiro criptografado ilegível
Ficheiro não encontrado — toque para descarregar novamente.
Ficheiro descarregado não encontrado
Com fio
Filme: %@
Filmar com as duas câmaras ao mesmo tempo não é compatível com este iPhone (iPhone XS/XR ou mais recente).
Filme enquanto joga
Filme durante a reprodução – a câmara só liga agora
Filtros
Desfoca o ecrã quando sai do aplicativo
Torna a deslocação pelas grades mais suave
Stream de vídeo indisponível.
Mantenha esta velocidade para todos os Shorties
Gestos (player e Shorties): segurar um dos lados do vídeo → 2×. Sem soltar, deslize para baixo → 2× bloqueado. Uma vez bloqueado, voltar a segurar não muda nada; segure novamente e deslize para baixo → de volta para 1×. Manter o centro → menu rápido. Jogador: toque duas vezes para a esquerda/direita → −10 s / +10 s (cumulativo), toque duas vezes no centro → preencha o ecrã. Shorties: Deslize para a esquerda → perfil do criador.
HD: ativado
HD: desativado
HLS: sem fluxo
Histórico
Off-line
Off-line · sem necessidade de ligação
Off-line · os seus vídeos descarregados
Oito
ID da lista de reprodução inválido.
Credenciais inválidas.
Imagem em imagem (PiP)
Não foi possível abrir a câmara %@.
Não foi possível carregar este perfil.\nDeslize para baixo para tentar novamente.
Não foi possível carregar o Shorties.\nVerifique a sua ligação.
Não foi possível criar a lista de reprodução.
Não foi possível aceder ao servidor de ligação.
Não foi possível recuperar o stream de vídeo. %@
Incluir o vídeo assistido
Incluir o vídeo visualizado: %@
Embutimento
Interrompido pelo iOS
Token de segurança não encontrado na página de início de sessão.
A câmara não conseguiu iniciar.
A câmara liga apenas após a sua escolha.
A lista “Registados” já está vazia.
O pedido de autenticação falhou.
O vídeo que está a ser reproduzido no momento é adicionado ao vivo à sua gravação (tudo permanece na aplicação). Aplica-se à gravação seguinte.
Não foi possível adicionar o vídeo.
O vídeo não pôde ser preparado.
O vídeo será copiado para a fototeca do iPhone: deixará de estar protegido pelo bloqueio da calculadora.
O vídeo era demasiado curto ou a câmara foi interrompida.
Reproduzir vídeos no modo de silêncio
O ficheiro deste vídeo não foi encontrado.
O ficheiro é dividido em partes carregadas ao mesmo tempo (como o Prism/IDM). Mais rápido quando o servidor limita cada ligação.
O ficheiro não foi encontrado.
O modo de ligação baixa (Definições) força 480p.
O servidor recusou a operação.
O empregado recusou o favorito.
Servidor recusa download aos bocados
Reprodução automática
A reprodução offline não é possível. %@
Não é possível ler
Não é possível ler. %@
Reprodução de vídeo
Os %@ vídeos%@ guardados%@ localmente neste dispositivo serão removidos (os seus favoritos online não serão afetados).
Ambos
As duas câmaras
Câmaras duplas: não suportadas neste iPhone
Os dois códigos não coincidem. Comece de novo.
Melhor avaliado
As opções de reprodução e de visualização voltarão aos valores padrão. O seu código de acesso e a sua conta permanecerão intactos.
Mais vistos
Os downloads continuam normalmente.
Os vídeos descarregados podem ser reproduzidos offline em Conta › Vídeos offline. Permanecem na aplicação (invisíveis em Fotos), encriptados (AES-256) com nomes neutros e protegidos pelo cadeado. Downloads inteligentes: continuam em segundo plano, retomam sozinhos após um intervalo ou se a aplicação for fechada e dão prioridade ao vídeo que está a ver (apenas um de cada vez em baixa prioridade ou pausados ​​se a ligação estiver fraca). Multiligações: cada vídeo é descarregado em vários pedaços de cada vez para ser mais rápido.
Livre
Gratuito · %@ dígitos
Grátis %@
Liberta memória RAM e cache de disco
Link copiado
Link de inscrição indisponível para este perfil.
Link da lista de reprodução indisponível.
O link expirou (HTTP %@)
Link expirou, novo link solicitado
Ler
Leia desde o início
Ler e filmar
Ler offline
Reproduzir vídeo
Comprimento do código
Comprimento livre: %@ a %@ dígitos e toque em ✓. Ao abrir, também terá de tocar em ✓.
Até oculta o ecrã de entrada de código na inicialização
Ocultar na multitarefa do iOS
Ocultar ou mostrar visualização
As minhas gravações
Os meus vídeos off-line
Pausa
Microfone recusado: o vídeo será gravado sem som.
Melhor avaliado
Miniaturas recomendadas · scroll infinito
Modo de ligação fraco
Alterar palavra-passe
Modelos
A minha conta
Senha
Multiplicar
Não mude nada
Nove
Nome da lista de reprodução
Não
Não conectado
Não compatível com este iPhone
Não, apenas câmara
Observação
Classificação mínima: %@
Pontuação mínima
Novo link
Nova ligação…
Notícias de hoje
Novo
Nova lista de reprodução
Abertura…
Abra as Configurações
Abrir diretamente na Calculadora
Abra o ficheiro
Abra o ficheiro de vídeo
Abrir vídeo
Abra o perfil de %@
Abra as definições de VPN do iOS
Página de vídeo: %@.
Página de vídeo indisponível.
Página de vídeo ou token indisponível.
Por defeito
Configurações
Compartilhar
Partilhar…
Sem ligação
Sem ligação à internet
Não estou interessado
Mover automaticamente para o próximo
Durante %@ vídeos
Durante (ou pouco antes) de um vídeo, toque no botão 🎥 para filmar com a câmara frontal, traseira ou ambas. A câmara só liga quando você pede.
Ao utilizar o aplicativo
Durante uma leitura
Durante “%@”
Relevância
Pequena janela móvel durante a gravação
Lista de reprodução rápida da conta
Mais longo
Mais longo
Mais ou menos
Mais recente
Mais vistos
Popular
Para si
Percentagem
Privado
Perfil de @%@
Progresso da leitura apagado.
Oferece os seus vídeos descarregados quando a ligação é perdida
Oferecido apenas no ecrã de código
Oferecido primeiro no menu 🎥. A câmara só liga quando toca em “Filme”.
Proteja a abertura da aplicação
Pré-download
Pré-download (buffer)
Pré-carregamento de miniaturas
Preferências repostas.
Preparar conexões…
Preparar para baixar…
Preparação…
Evite o uso de dados móveis
Publicado em %@
Qualidade: %@p
Qualidade: 480p (ligação fraca)
Qualidade: Automático
Qualidade de gravação
Qualidade dos mais pequenos
Qualidade dos downloads
Qualidade de download
Qualidade de vídeo preferencial
Quando inicia um vídeo, os downloads offline deixam a prioridade de reprodução e depois são retomados por conta própria.
Quantidade máxima de vídeo descarregado antecipadamente e mantido no dispositivo. Quanto maior for, menos gotas haverá numa ligação lenta.
Quatro
Atualizar sessão
Atualizar shortinhos
Câmara lenta durante a reprodução
Para abrandar
Classificação
Corte 16:9 de barras pretas
Pesquisar
Pesquise vídeos, estrelas, canais…
Pesquisas sugeridas
Comece do início
Volte a ligar-se à Internet para retomar o download.
Voltar 10 segundos atrás
Preencha o ecrã
Renomear
Retoma cada vídeo na última posição (botão Reiniciar)
Para retomar
Comece do início
Continue de onde parei
Retomar em %@
Retomar depois de fechar a aplicação…
Retomada automática
Retomar em %@ · Começar de novo
Retomada…
Remover barras pretas em miniaturas 4:3
Remover dos favoritos
Removido dos favoritos
Removido dos vídeos gravados
Voltar
Feedback tátil
Baixar novamente
Verifique novamente
Vermelho coral
Reação
Recente
Tente novamente
Configurações
Configurações VPN
Reiniciar
Redefinir preferências
Redefinir as preferências?
Resposta inesperada do servidor de ligação.
Rede instável
Resultado
Inscrever-se
Aplica-se a uma única câmara. Com ambas as câmaras: máximo de 720p.
Entrada de código
Primeiro insira o seu código atual.
Introduza um código de %@ dígitos. Será validado automaticamente.
Introduza um termo ou deslize até “Contas” para explorar estrelas, modelos e canais.
Introduza o seu código para abrir a aplicação.
Introduza o seu código e toque em ✓.
Introduza novamente os seus %@ números.
Introduza novamente o seu código e toque em ✓.
Backup…
Conecte-se
Faça login numa conta
Sair
Sair?
Sair da conta
Cancelar inscrição
Reconectar
Segmentos pré-descarregados (máx. %@)
Sete
Servidor: HTTP %@
Servidor ocupado (HTTP %@)
Sessão e cookies sincronizados.
Sessão expirada – inicie sessão novamente no separador Conta.
Escuro
Corte de som
Som do microfone
Som do microfone: ligado
Som do microfone: silenciado
Saída de vídeo indisponível (câmara %@).
Subtrair
Estrelas e modelos
Segue a configuração do dispositivo
EXCLUIR
Apagar esta gravação?
Apagar download
Apagar download?
Apagar vídeos gravados?
Apagar todos os registos
Apagar todos os registos?
Apague todos os vídeos offline
Apagar todos os vídeos offline?
Numa placa gráfica, toque em “Download Offline” (mantenha pressionado para escolher a qualidade). No Shorties: mantenha pressionado o centro do ecrã › “Descarregar offline”.\n\nOs vídeos descarregados podem ser reproduzidos sem ligação.
Sistema
Etiquetas: %@
Buffer de vídeo esvaziado.
Tendências
Tendências de hoje
Teste a calculadora de isco
Toque no vídeo para abrir o seu ficheiro.
Toque para ler offline · deslize para a esquerda para eliminar · mantenha pressionado para obter mais opções.
Toque para pausar
Toque para retomar
Sempre no modo claro
Sempre em modo escuro
Todos
Todos os downloads são colocados em pausa durante a reprodução e retomados por conta própria.
Limpar tudo
Pausar tudo
Leve tudo de volta
Apagar tudo
Todos
Classificar: %@
ordenar por
Três
Descarregue o resto do vídeo com antecedência – ideal para ligações fracas
O download do HLS não é possível neste dispositivo.
Download cancelado
Download já em curso
Download interrompido — toque para retomar.
Download iniciado · Conta › Vídeos offline
Download iniciado · encontre-o em Conta › Vídeos offline
Download excluído
Downloads durante o jogo
Download… %@
Download
Baixar offline
Download offline (%@p)
Descarregado · %@
URL de autenticação inválido.
URL de login inválido.
URL de favorito inválido.
URL inválido
UM
Apenas um download de cada vez, baixa prioridade, durante a reprodução.
Apenas uma ligação…
Apenas vídeos HD por defeito
Utilize o endereço de e-mail da sua conta (não o nickname) para iniciar sessão.
VPN ligada
VPN ligada ✓
Corte de VPN
VPN desconectada
VPN desligada · vídeos offline disponíveis
VPN externa
É necessária a validação de dois fatores.
Para validar
Valide o código
Bloqueio de código
Bloqueio de código desativado.
Bloquear agora
Por favor, dê um título à lista de reprodução.
Introduza o endereço de e-mail associado à sua conta (e não o nickname).
Por favor insira o código recebido.
Por favor, introduza o seu endereço de e-mail e palavra-passe.
Esvazie a lista “Salvos”
Limpar cache de imagens
Limpar buffer de vídeo
Vídeo
Vídeo adicionado à playlist
Vídeo original
Vídeo grande + câmara em miniatura
Vídeo In-Pull
Vídeo offline
Vídeo indisponível
Vídeo enviado
Vídeos
Vídeos originais
Vídeos de perfil
Vídeos offline
Vídeos offline removidos.
Vídeos offline, gravações, miniaturas e cache encriptadas (AES-256) com uma chave guardada no porta-chaves deste iPhone. Nomes de ficheiros neutros: nada pode ser lido pesquisando os ficheiros da aplicação.
Vídeos locais removidos.
Vídeos, estrelas, modelos, canais…
Roxo
Ponto decimal
Velocidade
Velocidade de leitura
Velocidade e opções
Ver
Veja o ficheiro
Assista ao vídeo original
Ver perfil
Ver vídeos originais (%@)
Ver os meus vídeos offline
Os seus vídeos guardados aparecerão aqui.\nFaça login para encontrar os favoritos da sua conta.
Os seus vídeos e senha guardados localmente serão mantidos.
Os seus vídeos guardados localmente serão preservados.
A sua VPN externa acabou de ser desligada. A sua ligação não está mais protegida.
A sua ligação passa pela VPN novamente.
Não está no Wi-Fi. Download mesmo assim?
Não está no Wi-Fi. Um vídeo 720p pesa geralmente 150 a 300 MB. Baixar mesmo assim?
Você está offline
Está off-line. Os seus vídeos descarregados permanecem disponíveis.
Visualizações
Verificação…
Confira na abertura
Wi-Fi rápido: download único com baixa prioridade. Ligação fraca, carregamento de telemóvel ou vídeo: pausar, retomar no final da reprodução.
Zero
voltar
cálculo do tempo restante...
calcul'ette verifica se uma VPN externa está ativa (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN, etc.). A verificação é feita em segundo plano na abertura, mesmo antes do desbloqueio; o alerta é apresentado logo após o desbloqueio. Nenhuma mensagem se a VPN estiver ligada.
correntes
Já
atualmente a ler
%@ minutos restantes
restante %@ min %@ s
resto %@s
restante %@h %@
ficar mais de um dia
vídeo
vídeos
A cada abertura
Apresentou
Sobre
Assistir mais tarde
Falha
Falha: %@
Falha no login.
A verificação do código falhou.
Falha no download
Falha de fluxo
Falha – Tente novamente
Não é possível escrever (espaço de armazenamento?) — toque para continuar.
Igual
Esmeralda
Estado
Estado da VPN
Estado da conta
▶︎ %@ vídeos originais
▶︎ 1 vídeo original
🔒 A câmara e o microfone NUNCA se ligam sozinhos: apenas quando toca em 🎥 “Filme” (antes ou durante um vídeo). Um emblema REC vermelho permanece visível enquanto estão ativos e a gravação é interrompida automaticamente se sair do vídeo, a aplicação entrar em segundo plano ou for bloqueada. Os vídeos ficam na aplicação, encriptados, fora do iCloud, nunca são enviados pela internet ou adicionados ao Fotografias sem o seu consentimento.
🔒 Privado: Armazenado apenas na aplicação, encriptado pelo iOS, nunca enviado pela internet ou adicionado às Fotos sem o seu consentimento e protegido pelo cadeado.
Idioma da interface
Linguagem
Traduzir títulos de vídeos
Os títulos dos vídeos são traduzidos através da Internet (Google Translate). O resto da interface é traduzido localmente, sem ligação.
Alterar idioma
Aplicar
Linguagem aplicada.
Francês
Sistema (%@)
A interface é traduzida localmente (não é necessário fazer login). Apenas os títulos dos vídeos podem ser traduzidos através da Internet se a opção estiver ativada.
Auto
Normal
Quebrar
Lista de reprodução
Listas de reprodução
Sugestões
Versão
Principal
Baixinhos
Baixinhos
Estrelas
Apoiar o projeto
Apoie-me no Ko-fi
O meu GitHub
Obrigado pelo seu apoio ❤️
"""#,
        "ca": #"""
\n%@ disponible a l'iPhone
  Membre  
  🏆 Premiats  
 (no compatible)
 (recomanat)
 Toqueu ✓ per confirmar.
 · dades reduïdes
 · per defecte
%@ KB/s
%@ MB
%@ MB/s
%@ k visualitzacions
%@ M visualitzacions
%@ MB
%@ MB/s
%@ Vés
%@ (búfer)
%@ subscriptors
Es mostra %@
%@ bloquejat · llisca ↓ per tornar a 1×
%@ bloquejat · premeu + llisca ↓ durant 1×
%@ beta (%@)
%@ números
%@ connexions
%@ esperant
%@ en curs
%@ en curs (%@)
%@ en pausa
%@ registre%@ · %@
%@ es publicarà.
%@ es publicarà. Acció definitiva.
S'han introduït %@ de %@ dígits
%@ bloquejat · toca per cancel·lar
%@ vídeo%@
%@ vídeo%@ a la llista · no toqueu vídeos fora de línia
%@ vídeo%@ disponible%@ sense connexió.
%@ vídeo%@ · %@ utilitzat
%@ vídeos
%@ vídeos reproduïts durant la gravació, per ordre. Toca un vídeo per obrir-ne el fitxer.
%@ visualitzacions
%@ · %@ — Compte › Els meus enregistraments
%@ · S'ha superat el termini
%@ · llisca ↓ per bloquejar
%@ · nou intent d'aquí a %@ s
%@ · toqueu per posar en pausa
%@ element%@ · %@ s'alliberarà.
%@: toqueu per reprendre.
%@: ha fallat després de %@ intents, toqueu per reprendre.
%@p · mantenir per triar la qualitat
1 (discapacitat)
1 GB (màxim)
1 càmera
iOS 100% natiu · 0 WebView
100 MB
1× · velocitat normal
250 MB
2× bloquejat · premeu + llisca ↓ durant 1×
2× · llisca ↓ per bloquejar
480p (Economia)
500 MB
720p: bon compromís entre qualitat i espai (≈ 150–300 MB durant 10 min).
Subscripcions
Subscrit a %@
Subscriptor ✓
Subscriptors
Benvingut
Accés denegat
S'ha denegat l'accés a la càmera. Autoritzeu-ho a Configuració › Calculadora › Càmera.
Activa o desactiva el so
Afegeix
Adreça de correu electrònic del compte
Mostra la vista prèvia
Mostra o amaga la contrasenya
No es pot afegir
Addició rebutjada pel servidor.
Afegeix el fotograma de vídeo actual a la gravació final.
Afegeix als preferits
Afegeix a una llista de reproducció
S'ha afegit als preferits
S'ha afegit als vídeos gravats
S'ha afegit a "%@"
S'ha afegit a "Mira més tard"
Alerta després del desbloqueig si la VPN està desconnectada
Alerta si la VPN es talla
Cancel·la
Cancel·la la descàrrega
Vista prèvia: es mostra
Vista prèvia: oculta
Visió general de la càmera. Toqueu per ampliar, arrossegueu per moure.
Aparença
Després d'1 minut
Després de 5 minuts
Després d'una interrupció, un error o tancar l'aplicació, la descàrrega continua on es va quedar.
Enrere
Atura la gravació
Atura la gravació de la càmera
Atureu-vos al final del vídeo
No es pot muntar
Consell: mantén premut el costat esquerre o dret del vídeo per canviar a 2x i després fes lliscar cap avall per bloquejar-lo.
Com a mínim %@ dígits.
No hi ha Shorties disponibles en aquest moment.
No hi ha VPN activa
No hi ha VPN externa activa (Mullvad, NordVPN, Proton...). La teva connexió no està protegida.
No s'han trobat subscripcions al vostre compte.
No hi ha contingut en aquesta secció.
Sense gravació
Sense gravació.
No s'han trobat fluxos
No s'han trobat perfils.
No hi ha resultats de vídeo. Comproveu la connexió o canvieu el terme.
No s'ha detectat cap túnel VPN · toqueu per comprovar-ho
Sense connexió a Internet. Baixeu vídeos per veure'ls fora de línia.
No s'han rebut dades
Encara no s'han trobat suggeriments.
No hi ha tendències disponibles de moment.
Cap vídeo
No hi ha cap vídeo en aquesta llista de reproducció.
No hi ha vídeos fora de línia
No hi ha vídeos fora de línia.
No s'ha llançat cap vídeo recentment.\nUn vídeo només s'afegeix a l'historial quan el comenceu a reproduir.
No s'ha classificat cap vídeo
No s'ha classificat cap vídeo per a aquesta gravació
No s'han trobat vídeos per a aquest perfil.
També en aquest vídeo · %@ compte%@
Automàtic (720p recomanat)
Automàtic (segons la connexió)
Permet Face ID/Touch ID
Permet afegir fotos a Configuració › calculadora › Fotos.
Avançar 1 min
Avançar 10 segons
Abans
Bàner "Estàs fora de línia".
Barres vermelles, "Reprèn" i "Continua mirant"
iOS blau
No s'ha trobat el botó o el testimoni de subscripció per a aquest perfil.
🎥 Botó al reproductor
S'ha esborrat la memòria cau d'imatges.
Calculant el temps restant...
Càmera
La càmera %@ no està disponible.
No s'ha trobat la càmera %@.
Càmera posterior
Càmera frontal
Càmera predeterminada
Càmera durant la reproducció
Categoria
Categoria: %@
Categories: %@
Aquest membre és privat i no accepta subscripcions.
Cel·lular
Aquesta gravació es va fer sense vídeo identificat.
Aquest iPhone no pot disparar amb les dues càmeres ara mateix.
Canvia el tema
Cada vídeo MP4 es divideix en peces baixades en paral·lel. Si el servidor es nega, l'aplicació torna a una connexió sola i redueix el nombre si el servidor es satura. S'aplica a futures descàrregues.
S'està carregant la llista de reproducció...
S'estan carregant les teves llistes de reproducció...
S'estan carregant els suggeriments...
S'estan carregant tendències…
S'està carregant el perfil complet…
S'està carregant…
Cadenes
Número %@
Xifratge de fitxers
Trieu un codi
Cinc
Clar
Codi actiu · %@
Codi actual
Codi d'accés
Codi de verificació
Codi incorrecte. Torna-ho a provar.
Codi no vàlid.
Com una selfie
Compte
Compte connectat: %@\nEls vostres vídeos desats localment es conservaran.
Compte desconnectat.
Comptes
Confidencialitat
Confirmeu el codi
Confirmeu el vostre codi actual per desactivar el bloqueig.
Inicieu sessió amb l'adreça electrònica i la contrasenya del vostre compte per trobar els vostres favorits, llistes de reproducció, subscripcions i historial.
Inicieu sessió per accedir a aquesta secció.
Inicieu la sessió al vostre compte a la pestanya Compte per subscriure-us a %@.
Inicieu la sessió al vostre compte per subscriure-us a %@.
Connectat
S'ha connectat correctament.
Connectat · %@
Connexió
Connexió en curs...
No es pot connectar a la càmera %@.
Connexió no disponible.\nComproveu la vostra xarxa i torneu-ho a provar.
Connexió lenta, la descàrrega continua...
Connexió perduda
Cal iniciar sessió
Connexions de vídeo
Conserveu el vostre codi d'accés i el vostre compte
Continua
Continua mirant
Còpia
Copia l'enllaç
Color d'accent
Silencia el so de manera predeterminada en obrir el reproductor
Creador
No es pot crear
Crea (privada)
Crea (públic)
Crea una llista de reproducció privada i afegeix-hi aquest vídeo.
D'acord, us mostrarem menys.
En aquest vídeo · %@ compte%@
A la representació final: %@
Torna en línia
Demaneu confirmació abans de descarregar-vos fora de la xarxa Wi-Fi
Dos
Disponible fora de línia
Disponible fora de línia ✓
Disponible fora de línia
Disponible fora de línia · sense VPN
Divideix
Dades %@
Dades mòbils
Durada %@
Durada mínima: %@ min
Durada mínima
Començament
Comença a les %@
Desxifrat de vídeo.
Desxifrat de les dues càmeres.
Desxifrat i muntatge de les dues càmeres.
Descodificació: %@
Desconnectat
Ja està disponible a Compte › Vídeos fora de línia
Ja està disponible fora de línia
Comença a 480p per evitar talls
Inicia el vídeo tan bon punt s'obre el reproductor
Cancel·la la subscripció de %@
Inhabilitat
Desactivat: "Pel·lícula" continua al menú (manteniu el centre)
Desbloqueja amb Face ID o Touch ID
Desbloqueja l'aplicació
Progrés clar de la lectura
Esborra l'entrada
Esborra l'últim dígit
Efecte mirall (càmera frontal)
En espera
Esperant (actualment jugant)
S'està esperant la xarxa: reinici automàtic
Esperant la xarxa...
En curs
A la cua
Pausa durant la reproducció: reinici automàtic
En pausa · %@
Registre de %@
Registre en curs, %@
Enregistrament no desat
Enregistrament desat
Registres eliminats.
Desa
Desa a Fotos
Desar a Fotos?
Grava so (micròfon)
Desat a Fotos
Introduïu el codi de 6 dígits enviat a %@.
Error
Error HTTP %@
S'ha produït un error en llegir el flux
Error de xarxa (%@)
Espai d'emmagatzematge insuficient per filmar (menys de 500 MB lliures).
Espai d'emmagatzematge insuficient: allibera espai i, a continuació, toca per reprendre.
Requereix codi
No es pot exportar
Expressió prèvia
Favorit
Preferit impossible: %@
Favorit ✓
Preferits
Tancar
Formulari
Fitxer xifrat il·legible
No s'ha trobat el fitxer: toqueu per tornar a baixar-lo.
No s'ha trobat el fitxer baixat
Amb cable
Pel·lícula: %@
En aquest iPhone (iPhone XS/XR o posterior) no s'admet la filmació amb les dues càmeres alhora.
Filma mentre juga
Pel·lícula durant la reproducció: la càmera només s'encén ara
Filtres
Desdibuixa la pantalla quan sortiu de l'aplicació
Fa que el desplaçament per les graelles sigui més suau
El flux de vídeo no està disponible.
Mantingueu aquesta velocitat per a tots els Shorties
Gestos (reproductor i Shorties): mantén premut un costat del vídeo → 2×. Sense deixar anar, llisca cap avall → 2 × bloquejat. Un cop bloquejat, tornar a prémer no canvia res; Manteniu premut i feu lliscar cap avall → torna a 1×. Manteniu premut el centre → menú de velocitat. Reproductor: fes doble toc a l'esquerra/dreta → −10 s / +10 s (acumulatiu), fes doble toc al centre → omple la pantalla. Shorties: llisca cap a l'esquerra → perfil del creador.
HD: activat
HD: desactivat
HLS: sense flux
Històric
Fora de línia
Fora de línia · no requereix connexió
Fora de línia · els teus vídeos baixats
Vuit
L'identificador de la llista de reproducció no és vàlid.
Credencials no vàlides.
Imatge en imatge (PiP)
No es pot obrir la càmera %@.
No es pot carregar aquest perfil.\nDesplega cap avall per tornar-ho a provar.
No es poden carregar Shorties.\nComproveu la vostra connexió.
No es pot crear la llista de reproducció.
No es pot arribar al servidor de connexió.
No es pot recuperar el flux de vídeo. %@
Incloeu el vídeo vist
Inclou el vídeo vist: %@
Incrustació
Interromput per iOS
No s'ha trobat el testimoni de seguretat a la pàgina d'inici de sessió.
La càmera no s'ha pogut iniciar.
La càmera s'encén només després de la vostra elecció.
La llista "Registrats" ja està buida.
La sol·licitud d'autenticació ha fallat.
El vídeo que es reprodueix actualment s'afegeix en directe a la vostra gravació (tot es queda a l'aplicació). S'aplica a la següent gravació.
No s'ha pogut afegir el vídeo.
No s'ha pogut preparar el vídeo.
El vídeo es copiarà a la biblioteca de fotos de l'iPhone: ja no estarà protegit pel bloqueig de la calculadora.
El vídeo era massa curt o la càmera s'havia interromput.
Reprodueix vídeos en silenci
No s'ha pogut trobar el fitxer d'aquest vídeo.
El fitxer es divideix en trossos que es pengen al mateix temps (com Prism/IDM). Més ràpid quan el servidor limita cada connexió.
No s'ha pogut trobar el fitxer.
El mode de connexió baixa (Configuració) força 480p.
El servidor va rebutjar l'operació.
El cambrer va rebutjar el favorit.
El servidor rebutja la descàrrega a trossos
Reproducció automàtica
No es pot reproduir fora de línia. %@
No es pot llegir
No es pot llegir. %@
Reproducció de vídeo
S'eliminaran %@ vídeos%@ desats%@ localment en aquest dispositiu (els vostres preferits en línia no es veuran afectats).
Tots dos
Les dues càmeres
Càmeres duals: no s'admeten en aquest iPhone
Els dos codis no coincideixen. Torna a començar.
Millor valorat
Les opcions de reproducció i visualització tornaran als seus valors predeterminats. El vostre codi d'accés i el vostre compte romandran intactes.
El més vist
Les descàrregues continuen amb normalitat.
Els vídeos baixats es poden reproduir fora de línia des de Compte › Vídeos fora de línia. Es mantenen a l'aplicació (invisibles a Fotos), xifrats (AES-256) amb noms neutres i protegits pel bloqueig. Descàrregues intel·ligents: continuen en segon pla, es reprenen soles després d'una pausa o si l'aplicació està tancada i deixen prioritat al vídeo que esteu veient (només un a la vegada amb una prioritat baixa o s'atura si la connexió és feble). Multiconnexions: cada vídeo es descarrega en diverses peces alhora per anar més ràpid.
Gratuït
Gratuït · %@ dígits
Gratuït %@
Allibera memòria RAM i memòria cau de disc
S'ha copiat l'enllaç
L'enllaç de subscripció no està disponible per a aquest perfil.
L'enllaç de la llista de reproducció no està disponible.
L'enllaç ha caducat (HTTP %@)
L'enllaç ha caducat, s'ha sol·licitat un enllaç nou
Llegeix
Llegeix des del principi
Llegir i filmar
Llegeix fora de línia
Reprodueix el vídeo
Longitud del codi
Longitud lliure: de %@ a %@ dígits i després toqueu ✓. En obrir, també hauràs de tocar ✓.
Fins i tot amaga la pantalla d'entrada del codi al llançament
Amaga a la multitasca d'iOS
Amaga o mostra la vista prèvia
Els meus enregistraments
Els meus vídeos fora de línia
Pausa
Micròfon rebutjat: el vídeo es gravarà sense so.
Millor valorat
Miniatures recomanades · desplaçament infinit
Mode de connexió feble
Canvia la contrasenya
Models
El meu compte
Contrasenya
Multiplicar
No canvieu res
Nou
Nom de la llista de reproducció
No
No connectat
No és compatible amb aquest iPhone
No, només càmera
Nota
Valoració mínima: %@
Puntuació mínima
Enllaç nou
Nou enllaç...
La notícia d'avui
Nou
Nova llista de reproducció
Obertura…
Obriu Configuració
Obriu directament a la calculadora
Obriu el fitxer
Obriu el fitxer de vídeo
Vídeo obert
Obre el perfil de %@
Obriu la configuració de VPN d'iOS
Pàgina de vídeo: %@.
La pàgina de vídeo no està disponible.
Pàgina de vídeo o testimoni no disponible.
Per defecte
Configuració
Comparteix
Comparteix…
Sense connexió
Sense connexió a Internet
No interessa
Passeu automàticament al següent
Durant %@ vídeos
Durant (o just abans) un vídeo, toqueu el botó 🎥 per filmar amb la càmera frontal, la càmera posterior o ambdues. La càmera només s'encén quan ho demanes.
Mentre s'utilitza l'aplicació
Durant una lectura
Durant "%@"
Rellevància
Petita finestra mòbil durant la gravació
Llista de reproducció ràpida del compte
Més llarg
Més llarg
Més o menys
El més recent
El més vist
Popular
Per a tu
Percentatge
Privat
Perfil de @%@
S'ha esborrat el progrés de la lectura.
Ofereix els teus vídeos baixats quan es perd la connexió
S'ofereix només a la pantalla del codi
S'ofereix primer al menú 🎥. La càmera només s'encén quan toqueu "Pel·lícula".
Protegiu l'obertura de l'aplicació
Descàrrega prèvia
Descàrrega prèvia (buffer)
Precàrrega de miniatures
Es restableixen les preferències.
S'estan preparant les connexions...
S'està preparant per descarregar...
Preparació…
Eviteu l'ús de dades mòbils
Publicat el %@
Qualitat: %@p
Qualitat: 480p (connexió feble)
Qualitat: Auto
Qualitat de gravació
Qualitat de Shorties
Qualitat de les descàrregues
Qualitat de descàrrega
Qualitat de vídeo preferida
Quan inicieu un vídeo, les baixades fora de línia deixen prioritat de reproducció i després es reprendran per si soles.
Quantitat màxima de vídeo baixada per endavant i conservada al dispositiu. Com més gran és, menys gotes hi ha en una connexió lenta.
Quatre
Sessió de refresc
Actualitza Shorties
A càmera lenta durant la reproducció
Per frenar
Classificació
Retall 16:9 de barres negres
Recerca
Cerca vídeos, estrelles, canals...
Cerques suggerides
Comença des del principi
Torneu a connectar-vos a Internet per reprendre aquesta baixada.
Torna 10 segons
Omple la pantalla
Canvia el nom
Reprèn cada vídeo a l'última posició (botó Tornar a començar)
Per reprendre
Comença des del principi
Reprèn on ho vaig deixar
Reprèn a les %@
Reprèn després de tancar l'aplicació...
Resum automàtic
Reprèn a les %@ · Torna a començar
Represa...
Elimina les barres negres de les miniatures 4:3
Elimina dels preferits
S'ha eliminat dels preferits
S'ha eliminat dels vídeos gravats
Enrere
Feedback hàptic
Torna a descarregar
Torneu a comprovar
Vermell corall
Reacció
Recent
Torna-ho a provar
Configuració
Configuració VPN
Restableix
Restableix les preferències
Vols restablir les preferències?
Resposta inesperada del servidor de connexió.
Xarxa inestable
Resultat
Subscriu-te
S'aplica a una única càmera. Amb les dues càmeres: 720p màxim.
Entrada de codi
Primer introduïu el vostre codi actual.
Introduïu un codi de %@ dígits. Es validarà automàticament.
Introduïu un terme o feu lliscar cap a "Comptes" per explorar estrelles, models i canals.
Introduïu el vostre codi per obrir l'aplicació.
Introduïu el vostre codi i després toqueu ✓.
Torneu a introduir els vostres %@ números.
Torna a introduir el teu codi i després toca ✓.
Còpia de seguretat...
Inicieu sessió
Inicieu la sessió en un compte
Tanca la sessió
Tancar la sessió?
Tanqueu la sessió del compte
Cancel·la la subscripció
Torna a connectar
Segments prebaixats (%@ màxim)
Set
Servidor: HTTP %@
Servidor ocupat (HTTP %@)
Sessió i cookies sincronitzades.
La sessió ha caducat: torneu a iniciar sessió a la pestanya Compte.
fosc
Tall de so
So de micròfon
So del micròfon: activat
So del micròfon: silenciat
La sortida de vídeo no està disponible (càmera %@).
Resta
Estrelles i models
Segueix la configuració del dispositiu
ELIMINAR
Vols suprimir aquesta gravació?
Suprimeix la descàrrega
Vols suprimir la baixada?
Vols suprimir els vídeos gravats?
Suprimeix tots els registres
Vols suprimir tots els registres?
Suprimeix tots els vídeos fora de línia
Vols suprimir tots els vídeos fora de línia?
En una targeta de vídeo, toqueu "Descarrega fora de línia" (prem per triar la qualitat). A Shorties: manteniu premut el centre de la pantalla › "Baixa fora de línia".\n\nEls vídeos baixats es poden reproduir sense connexió.
Sistema
Etiquetes: %@
La memòria intermèdia de vídeo s'ha buidat.
Tendències
Tendències d'avui
Prova la calculadora d'esquers
Toca el vídeo per obrir-ne el fitxer.
Toca per llegir fora de línia · llisca cap a l'esquerra per suprimir · mantén premut per veure més opcions.
Toca per posar en pausa
Toca per reprendre
Sempre en mode clar
Sempre en mode fosc
Tots
Totes les baixades es posen en pausa durant la reproducció i després es reprendran per si soles.
Esborra-ho tot
Posa-ho tot en pausa
Recupera-ho tot
Suprimeix-ho tot
Tots
Ordena: %@
ordenar per
Tres
Baixeu la resta del vídeo amb antelació, ideal per a connexions febles
No es pot baixar HLS en aquest dispositiu.
Descàrrega cancel·lada
Descàrrega ja en curs
Descàrrega interrompuda: toqueu per reprendre.
Baixa iniciada · Compte › Vídeos fora de línia
La baixada ha començat · cerca-la a Compte › Vídeos fora de línia
S'ha suprimit la baixada
Descàrregues mentre es juga
Baixa... %@
Descarregar
Baixeu fora de línia
Baixa fora de línia (%@p)
Descarregat · %@
URL d'autenticació no vàlid.
URL d'inici de sessió no vàlid.
L'URL d'adreces d'interès no és vàlid.
URL no vàlid
A
Només una baixada alhora, de baixa prioritat, durant la reproducció.
Només una connexió...
Només vídeos HD per defecte
Utilitzeu l'adreça electrònica del vostre compte (no el sobrenom) per iniciar sessió.
VPN connectada
VPN connectada ✓
VPN tallada
VPN desconnectada
VPN desconnectada · Vídeos fora de línia disponibles
VPN externa
Es requereix validació de dos factors.
Per validar
Valida el codi
Bloqueig de codi
Bloqueig de codi desactivat.
Bloqueja ara
Si us plau, posa un títol a la llista de reproducció.
Introduïu l'adreça de correu electrònic associada al vostre compte (no el sobrenom).
Introduïu el codi rebut.
Introduïu la vostra adreça de correu electrònic i contrasenya.
Buida la llista "Desada".
Esborra la memòria cau d'imatges
Esborra la memòria intermèdia de vídeo
Vídeo
Vídeo afegit a la llista de reproducció
Vídeo original
Vídeo gran + càmera de miniatures
Vídeo In-Pull
Vídeo fora de línia
Vídeo no disponible
Vídeo penjat
Vídeos
Vídeos originals
Vídeos de perfil
Vídeos fora de línia
S'han eliminat els vídeos fora de línia.
Vídeos fora de línia, enregistraments, miniatures i memòria cau encriptats (AES-256) amb una clau guardada al clauer d'aquest iPhone. Noms de fitxers neutrals: no es pot llegir res cercant els fitxers de l'aplicació.
S'han eliminat els vídeos locals.
Vídeos, estrelles, models, canals...
Lila
Punt decimal
Velocitat
Velocitat de lectura
Velocitat i opcions
Mireu
Veure el fitxer
Mira el vídeo original
Veure el perfil
Veure vídeos originals (%@)
Veure els meus vídeos fora de línia
Els vostres vídeos desats apareixeran aquí.\nInicieu la sessió per trobar els preferits del vostre compte.
Els teus vídeos i la contrasenya desats localment es conservaran.
Els teus vídeos desats localment es conservaran.
La vostra VPN externa s'acaba de desconnectar. La teva connexió ja no està protegida.
La vostra connexió torna a passar per la VPN.
No tens connexió Wi-Fi. Descarrega't de totes maneres?
No esteu connectat a Wi-Fi. Un vídeo de 720p sovint pesa entre 150 i 300 MB. Descarrega'l de totes maneres?
Estàs fora de línia
No tens connexió; els teus vídeos baixats continuen disponibles.
Vistes
Verificació...
Comprovar en obrir
Wi-Fi ràpid: baixada única amb baixa prioritat. Connexió feble, càrrega mòbil o de vídeo: posa en pausa, reprèn al final de la reproducció.
Zero
enrere
càlcul del temps restant...
calcul'ette comprova que una VPN externa estigui activa (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN, etc.). La verificació es fa en segon pla en obrir, fins i tot abans de desbloquejar; l'alerta es mostra just després del desbloqueig. Cap missatge si la VPN està connectada.
cadenes
Ja
llegint actualment
restants %@ min
resta %@ min %@ s
resta %@ s
resta %@ h %@
quedar-se més d'un dia
vídeo
vídeos
A cada obertura
Destacat
Sobre
Mira més tard
Fracàs
Ha fallat: %@
No s'ha pogut iniciar la sessió.
La verificació del codi ha fallat.
La baixada ha fallat
Falla de flux
Ha fallat: torna-ho a provar
No es pot escriure (espai d'emmagatzematge?): toca per reprendre.
Igual
Maragda
Estat
Estat VPN
Estat del compte
▶︎ %@ vídeos originals
▶︎ 1 vídeo original
🔒 La càmera i el micròfon MAI s'encenen sols: només quan toques 🎥 "Pel·lícula" (abans o durant un vídeo). Una insígnia REC vermella es manté visible mentre estan actius i la gravació s'atura automàticament si sortiu del vídeo, l'aplicació passa a un segon pla o es bloqueja. Els vídeos romanen a l'aplicació, encriptats, fora d'iCloud, mai s'envien per Internet ni s'afegeixen a Fotos sense el vostre consentiment.
🔒 Privat: emmagatzemat només a l'aplicació, xifrat per iOS, mai enviat per Internet ni afegit a Fotos sense el vostre consentiment i protegit pel bloqueig.
Llenguatge de la interfície
Llengua
Tradueix títols de vídeos
Els títols dels vídeos es tradueixen a través d'Internet (Google Translate). La resta de la interfície es tradueix localment, sense connexió.
Canvia l'idioma
Aplicar
Llenguatge aplicat.
francès
Sistema (%@)
La interfície es tradueix localment (no cal iniciar sessió). Només els títols de vídeo es poden traduir a Internet si l'opció està activada.
Automàtic
Normal
Trenca
Llista de reproducció
Llistes de reproducció
Suggeriments
Versió
A dalt
Shorts
Shorts
Estrelles
Dona suport al projecte
Dona'm suport a Ko-fi
El meu GitHub
Gràcies pel teu suport ❤️
"""#,
        "sv": #"""
\n%@ tillgängligt på iPhone
  Medlem  
  🏆 Prisbelönt  
 (stöds inte)
 (rekommenderad)
 Tryck på ✓ för att bekräfta.
 · minskad data
 · som standard
%@ KB/s
%@ MB
%@ MB/s
%@ k visningar
%@ miljoner visningar
%@ MB
%@ MB/s
%@ Gå
%@ (buffert)
%@ prenumeranter
%@ visas
%@ blockerad · skjut ↓ för att återgå till 1×
%@ blockerad · tryck på + skjut ↓ i 1×
%@ beta (%@)
%@ nummer
%@ anslutningar
%@ väntar
%@ pågår
%@ pågår (%@)
%@ på paus
%@ post%@ · %@
%@ kommer att släppas.
%@ kommer att släppas. Definitiv handling.
%@ av %@ siffror har angetts
%@ låst · tryck för att avbryta
%@ video%@
%@ video%@ i listan · rör inte offlinevideor
%@ video%@ tillgänglig%@ utan anslutning.
%@ video%@ · %@ använd
%@ videor
%@ videor spelade upp under inspelningen, i ordning. Tryck på en video för att öppna dess fil.
%@ visningar
%@ · %@ — Konto › Mina inspelningar
%@ · deadline har överskridits
%@ · skjut ↓ för att låsa
%@ · nytt försök om %@ s
%@ · tryck för att pausa
%@ element%@ · %@ kommer att frigöras.
%@ – tryck för att fortsätta.
%@ – misslyckades efter %@ försök, tryck för att återuppta.
%@p · underhålla för att välja kvalitet
1 (inaktiverad)
1 GB (max)
1 kamera
100 % inbyggt iOS · 0 WebView
100 MB
1× · normal hastighet
250 MB
2× blockerad · tryck + skjut ↓ i 1×
2× · skjut ↓ för att blockera
480p (ekonomi)
500 MB
720p: bra kompromiss mellan kvalitet och utrymme (≈ 150–300 MB i 10 min).
Prenumerationer
Prenumererar på %@
Prenumerant ✓
Prenumeranter
Välkomna
Åtkomst nekad
Kameraåtkomst nekad. Auktorisera det i Inställningar › Kalkylator › Kamera.
Slå på eller av ljudet
Tillägga
Kontots e-postadress
Visa förhandsvisning
Visa eller dölj lösenord
Det går inte att lägga till
Tillägg nekades av servern.
Lägger till den aktuella videoramen till den slutliga inspelningen.
Lägg till i favoriter
Lägg till i en spellista
Tillagd till favoriter
Läggs till i inspelade videor
Lades till i "%@"
Lades till i "Titta senare"
Varning efter upplåsning om VPN är frånkopplat
Varning om VPN stängs av
Avboka
Avbryt nedladdning
Förhandsgranskning: visas
Förhandsvisning: dold
Kameraöversikt. Tryck för att förstora, dra för att flytta.
Utseende
Efter 1 minut
Efter 5 minuter
Efter ett avbrott, ett fel eller stängning av appen fortsätter nedladdningen där den slutade.
Tillbaka
Sluta spela in
Stoppa kamerainspelning
Stopp i slutet av videon
Går inte att montera
Tips: Håll på vänster eller höger sida av videon för att växla till 2x och svep sedan nedåt för att låsa.
Minst %@ siffror.
Inga shorties tillgängliga för tillfället.
Inget aktivt VPN
Ingen aktiv extern VPN (Mullvad, NordVPN, Proton…). Din anslutning är inte skyddad.
Inga prenumerationer hittades på ditt konto.
Inget innehåll i det här avsnittet.
Ingen inspelning
Ingen inspelning.
Inga strömmar hittades
Inga profiler hittades.
Inga videoresultat. Kontrollera anslutningen eller ändra termen.
Ingen VPN-tunnel upptäckt · tryck för att dubbelkolla
Ingen internetuppkoppling. Ladda ner videor för att titta offline.
Ingen data mottagen
Inga förslag hittades ännu.
Inga trender tillgängliga för tillfället.
Ingen video
Inga videor i den här spellistan.
Inga offlinevideor
Inga offlinevideor.
Inga videor har lanserats nyligen.\nEn video läggs bara till i historiken när du börjar spela den.
Inga videor har betygsatts
Inga videor har klassificerats för den här inspelningen
Inga videor hittades för den här profilen.
Även i den här videon · %@ konto%@
Auto (720p rekommenderas)
Automatisk (beroende på anslutning)
Tillåt Face ID/Touch ID
Tillåt tillägg av foton i Inställningar › kalkylator › Foton.
Gå framåt 1 min
Gå framåt 10 sekunder
Före
Banner "Du är offline".
Röda staplar, "Fortsätt" och "Fortsätt titta"
Blå iOS
Prenumerationsknapp eller token hittades inte för den här profilen.
🎥-knapp i spelaren
Bildcachen rensades.
Beräknar återstående tid...
Kamera
Kamera %@ inte tillgänglig.
Kameran %@ hittades inte.
Bakre kamera
Främre kamera
Standardkamera
Kamera under uppspelning
Kategori
Kategori: %@
Kategorier: %@
Denna medlem är privat och accepterar inte prenumerationer.
Cellulär
Denna inspelning gjordes utan identifierad video.
Denna iPhone kan inte fotografera med båda kamerorna just nu.
Byt tema
Varje MP4-video delas upp i bitar som laddas ner parallellt. Om servern vägrar går appen tillbaka till enbart en anslutning och minskar antalet om servern mättas. Gäller framtida nedladdningar.
Laddar spellistan...
Laddar dina spellistor...
Laddar förslag...
Laddar trender...
Laddar hela profilen...
Belastning…
Kedjor
Nummer %@
Filkryptering
Välj en kod
Fem
Rensa
Aktiv kod · %@
Aktuell kod
Åtkomstkod
Verifieringskod
Felaktig kod. Försök igen.
Ogiltig kod.
Som en selfie
Konto
Anslutet konto: %@\nDina lokalt sparade videor kommer att behållas.
Kontot kopplat från.
konton
Sekretess
Bekräfta koden
Bekräfta din nuvarande kod för att avaktivera låset.
Logga in med ditt kontos e-postadress och lösenord för att hitta dina favoriter, spellistor, prenumerationer och historik.
Logga in för att komma åt det här avsnittet.
Logga in på ditt konto på fliken Konto för att prenumerera på %@.
Logga in på ditt konto för att prenumerera på %@.
Ansluten
Ansluten lyckades.
Ansluten · %@
Förbindelse
Anslutning pågår...
Det gick inte att ansluta till kameran %@.
Anslutningen är inte tillgänglig.\nKontrollera ditt nätverk och försök igen.
Långsam anslutning, nedladdningen fortsätter...
Anslutningen förlorad
Inloggning krävs
Videoanslutningar
Behåll din åtkomstkod och ditt konto
Fortsätta
Fortsätt titta
Kopiera
Kopiera länk
Accentfärg
Stänger av ljudet som standard när du öppnar spelaren
Skapare
Det går inte att skapa
Skapa (Privat)
Skapa (offentlig)
Skapa en privat spellista och lägg till den här videon.
Okej, vi ska visa dig mindre.
I det här videoklippet · %@ konto%@
I den slutliga renderingen: %@
Tillbaka online
Be om bekräftelse innan du laddar ner utanför Wi-Fi
Två
Tillgänglig offline
Tillgänglig offline ✓
Tillgänglig offline
Tillgänglig offline · utan VPN
Dela
Data %@
Mobildata
Varaktighet %@
Min varaktighet: %@ min
Minsta varaktighet
Början
Börja vid %@
Videodekryptering.
Dekryptering av båda kamerorna.
Dekryptering och montering av de två kamerorna.
Avkodning: %@
Osammanhängande
Redan tillgängligt i Konto › Offlinevideor
Redan tillgänglig offline
Börjar på 480p för att undvika skärsår
Startar videon så snart spelaren öppnas
Avsluta prenumeration från %@
Inaktiverad
Inaktiverad: "Film" finns kvar i menyn (håll i mitten)
Lås upp med Face ID eller Touch ID
Lås upp appen
Tydliga läsframsteg
Tydlig post
Rensa sista siffran
Spegeleffekt (främre kamera)
På is
Väntar (spelar just nu)
Väntar på nätverk — återuppta automatiskt
Väntar på nätverket...
Pågår
I kö
Pausad under uppspelning — automatisk återuppta
På paus · %@
Registrering av %@
Registrering pågår, %@
Inspelningen har inte sparats
Sparad inspelning
Raderade poster.
Spara
Spara till Foton
Spara till foton?
Spela in ljud (mikrofon)
Sparad i Foton
Ange den sexsiffriga koden som skickats till %@.
Fel
HTTP-fel %@
Fel vid läsning av ström
Nätverksfel (%@)
Otillräckligt lagringsutrymme för filmning (mindre än 500 MB ledigt).
Otillräckligt lagringsutrymme – frigör utrymme och tryck sedan för att fortsätta.
Kräv kod
Det går inte att exportera
Tidigare uttryck
Favorit
Omöjlig favorit: %@
Favorit ✓
Favoriter
Nära
Form
Oläsbar krypterad fil
Filen hittades inte – tryck för att ladda ner igen.
Den nedladdade filen hittades inte
Kabelansluten
Film: %@
Filmning med båda kamerorna samtidigt stöds inte på denna iPhone (iPhone XS/XR eller nyare).
Filma medan du spelar
Filma under uppspelning — kameran slås bara på nu
Filter
Gör skärmen suddig när du avslutar appen
Gör rullningen genom rutnäten smidigare
Videoströmmen är inte tillgänglig.
Håll denna hastighet för alla Shorties
Gester (spelare och shorties): håll ena sidan av videon → 2×. Utan att släppa taget, glid ner → 2× blockerad. När den väl är blockerad ändras ingenting om du håller igen. håll igen och skjut sedan nedåt → tillbaka till 1×. Håll i mitten → hastighetsmeny. Spelare: dubbeltryck vänster/höger → −10 s / +10 s (kumulativt), dubbeltryck i mitten → fyll skärmen. Shorties: Svep åt vänster → skaparprofil.
HD: aktiverad
HD: inaktiverad
HLS: inget flöde
Historisk
Off-line
Offline · ingen anslutning krävs
Offline · dina nedladdade videor
Åtta
Ogiltigt spellista-ID.
Ogiltiga användaruppgifter.
Bild i bild (PiP)
Det gick inte att öppna kameran %@.
Det gick inte att läsa in den här profilen.\nDra ned för att försöka igen.
Det gick inte att ladda Shorties.\nKontrollera din anslutning.
Det gick inte att skapa spellista.
Det gick inte att nå anslutningsservern.
Det gick inte att hämta videoström. %@
Inkludera videon du tittade på
Inkludera videon du tittade på: %@
Intarsia
Avbruten av iOS
Säkerhetstoken hittades inte på inloggningssidan.
Kameran kunde inte starta.
Kameran slås på först efter ditt val.
Listan "Registered" är redan tom.
Autentiseringsbegäran misslyckades.
Videon som spelas för närvarande läggs till live i din inspelning (allt finns kvar i appen). Gäller nästa inspelning.
Videon kunde inte läggas till.
Videon kunde inte förberedas.
Videon kommer att kopieras till iPhones fotobibliotek: den kommer inte längre att skyddas av kalkylatorlåset.
Videon var för kort eller så avbröts kameran.
Spela upp videor på tyst
Filen för den här videon kunde inte hittas.
Filen delas upp i bitar som laddas upp samtidigt (som Prism/IDM). Snabbare när servern begränsar varje anslutning.
Filen kunde inte hittas.
Låg anslutningsläge (inställningar) tvingar fram 480p.
Servern vägrade åtgärden.
Kyparen tackade nej till favoriten.
Servern vägrar ladda ner i bitar
Autouppspelning
Offlineuppspelning är inte möjlig. %@
Kan inte läsa
Kan inte läsa. %@
Videouppspelning
%@ videoklipp%@ som sparats%@ lokalt på den här enheten kommer att tas bort (dina onlinefavoriter påverkas inte).
Både
De två kamerorna
Dubbla kameror: stöds inte på denna iPhone
De två koderna matchar inte. Börja igen.
Högsta betyg
Uppspelnings- och visningsalternativen återgår till sina standardvärden. Din åtkomstkod och ditt konto förblir intakta.
Mest sedda
Nedladdningarna fortsätter som vanligt.
Nedladdade videor kan spelas upp offline från Konto › Offlinevideor. De finns kvar i appen (osynliga i foton), krypterade (AES-256) under neutrala namn och skyddade av låset. Smarta nedladdningar: De fortsätter i bakgrunden, återupptas på egen hand efter en paus eller om appen är stängd och lämnar prioritet till videon du tittar på (endast en i taget med låg prioritet, eller pausad om anslutningen är svag). Flera anslutningar: varje video laddas ner i flera delar åt gången för att gå snabbare.
Gratis
Gratis · %@ siffror
Gratis %@
Frigör RAM-minne och diskcache
Länken har kopierats
Prenumerationslänk är inte tillgänglig för den här profilen.
Länken till spellistan är inte tillgänglig.
Länken har löpt ut (HTTP %@)
Länken har löpt ut, ny länk begärd
Läsa
Läs från början
Läs och filma
Läs offline
Spela upp video
Kodens längd
Ledig längd: %@ till %@ ​​siffror och tryck sedan på ✓. När du öppnar måste du också trycka på ✓.
Döljer till och med kodinmatningsskärmen vid lansering
Göm i iOS multitasking
Dölj eller visa förhandsgranskning
Mina inspelningar
Mina videor offline
Paus
Mikrofon nekad: videon kommer att spelas in utan ljud.
Bäst betygsatt
Rekommenderade miniatyrer · oändlig rullning
Svagt anslutningsläge
Ändra lösenord
Modeller
Mitt konto
Lösenord
Multiplicera
Ändra ingenting
Nio
Spellistans namn
Inga
Ej ansluten
Stöds inte på denna iPhone
Nej, bara kamera
Notera
Minsta betyg: %@
Minsta poäng
Ny länk
Ny länk...
Dagens nyheter
Ny
Ny spellista
Öppning…
Öppna Inställningar
Öppna direkt på miniräknaren
Öppna filen
Öppna videofilen
Öppna video
Öppna profilen för %@
Öppna iOS VPN-inställningar
Videosida: %@.
Videosidan är inte tillgänglig.
Videosidan eller token är inte tillgänglig.
Som standard
Inställningar
Dela
Dela…
Ingen anslutning
Ingen internetuppkoppling
Inte intresserad
Flytta automatiskt till nästa
Under %@ videor
Under (eller strax före) en video, tryck på knappen 🎥 för att filma med den främre kameran, den bakre kameran eller båda. Kameran slås bara på när du ber om det.
När du använder appen
Under en läsning
Under "%@"
Relevans
Litet flyttbart fönster under inspelning
Konto snabbspellista
Längre
Längre
Mer eller mindre
Senaste
Mest sedda
Populär
För dig
Procentsats
Privat
Profil för @%@
Läsförloppet har raderats.
Erbjuder dina nedladdade videor när anslutningen bryts
Erbjuds endast på kodskärmen
Erbjuds först i menyn 🎥. Kameran slås bara på när du trycker på "Film".
Skydda applikationsöppningen
Förnedladdning
Förnedladdning (buffert)
Förladdar miniatyrer
Inställningar återställs.
Förbereder anslutningar...
Förbereder nedladdning...
Förberedelse…
Förhindra användning av mobildata
Publicerad den %@
Kvalitet: %@s
Kvalitet: 480p (svag anslutning)
Kvalitet: Auto
Inspelningskvalitet
Shorties kvalitet
Kvalitet på nedladdningar
Ladda ner kvalitet
Önskad videokvalitet
När du startar en video lämnar offlinenedladdningar uppspelningsprioritet och återupptas sedan av sig själva.
Maximal mängd video som laddas ner i förväg och lagras på enheten. Ju större den är, desto färre droppar finns det på en långsam anslutning.
Fyra
Uppdatera session
Uppdatera Shorties
Slow motion under uppspelning
Att sakta ner
Rang
16:9 skörd av svarta staplar
Forskning
Sök efter videor, stjärnor, kanaler...
Föreslagna sökningar
Börja från början
Återanslut till internet för att återuppta den här nedladdningen.
Gå tillbaka 10 sek
Fyll skärmen
Döpa om
Återupptar varje video vid den sista positionen (Börja om-knappen)
Att återuppta
Börja från början
Fortsätt där jag slutade
Återuppta kl. %@
Återuppta efter att du har stängt appen...
Automatisk återuppta
Fortsätt vid %@ · Börja igen
Återuppta...
Ta bort svarta fält på 4:3-miniatyrer
Ta bort från favoriter
Borttagen från favoriter
Borttagen från inspelade videor
Tillbaka
Haptisk feedback
Ladda ner igen
Kontrollera igen
Korallröd
Reaktion
Ny
Försök igen
Inställningar
VPN-inställningar
Återställa
Återställ inställningarna
Återställa inställningarna?
Oväntat svar från anslutningsservern.
Instabilt nätverk
Resultat
Prenumerera
Gäller en enda kamera. Med båda kamerorna: max 720p.
Kodinmatning
Ange först din nuvarande kod.
Ange en kod med %@ siffror. Det kommer att valideras automatiskt.
Ange en term eller svep till "Konton" för att utforska stjärnor, modeller och kanaler.
Ange din kod för att öppna appen.
Ange din kod och tryck sedan på ✓.
Ange dina %@ nummer igen.
Ange din kod igen och tryck sedan på ✓.
Säkerhetskopiering…
Logga in
Logga in på ett konto
Logga ut
Logga ut?
Logga ut från kontot
Avsluta prenumeration
Återanslut
Förnedladdade segment (max %@)
Sju
Server: HTTP %@
Server upptagen (HTTP %@)
Session och cookies synkroniserade.
Sessionen har löpt ut – logga in igen på fliken Konto.
Mörk
Ljud klippt
Mikrofonljud
Mikrofonljud: på
Mikrofonljud: avstängt
Videoutgång är inte tillgänglig (kamera %@).
Subtrahera
Stjärnor och modeller
Följer enhetsinställningen
RADERA
Vill du ta bort den här inspelningen?
Ta bort nedladdning
Vill du ta bort nedladdningen?
Ta bort inspelade videor?
Radera alla poster
Ta bort alla poster?
Ta bort alla offlinevideor
Vill du radera alla videor offline?
På ett grafikkort trycker du på "Ladda ner offline" (håll ned för att välja kvalitet). I Shorties: håll i mitten av skärmen › "Ladda ner offline".\n\nNedladdade videor kan spelas upp utan anslutning.
System
Taggar: %@
Videobuffert tömd.
Trender
Dagens trender
Testa Lure Calculator
Tryck på videon för att öppna dess fil.
Tryck för att läsa offline · svep åt vänster för att radera · håll ned för fler alternativ.
Tryck för att pausa
Tryck för att fortsätta
Alltid i klart läge
Alltid i mörkt läge
Alla
Alla nedladdningar pausas under uppspelning och återupptas sedan på egen hand.
Rensa alla
Pausa allt
Ta tillbaka allt
Ta bort alla
Alla
Sortera: %@
sortera efter
Tre
Ladda ner resten av videon i förväg — perfekt för svaga anslutningar
HLS-nedladdning är inte möjlig på den här enheten.
Nedladdningen avbröts
Nedladdning pågår redan
Nedladdningen avbröts – tryck för att fortsätta.
Ladda ner började · Konto › Offlinevideor
Ladda ner började · hitta det i Konto › Offlinevideor
Nedladdningen raderad
Nedladdningar medan du spelar
Ladda ned... %@
Ladda ner
Ladda ner offline
Ladda ner offline (%@p)
Nedladdat · %@
Ogiltig autentiserings-URL.
Ogiltig inloggningsadress.
Ogiltig webbadress för bokmärket.
Ogiltig webbadress
A
Endast en nedladdning åt gången, låg prioritet, under uppspelning.
Bara en anslutning...
Endast HD-videor som standard
Använd ditt kontos e-postadress (inte smeknamn) för att logga in.
Ansluten VPN
Ansluten VPN ✓
VPN-klipp
VPN frånkopplad
VPN frånkopplad · offlinevideor tillgängliga
Extern VPN
Tvåfaktorsvalidering krävs.
Att validera
Validera koden
Kodlås
Kodlås inaktiverat.
Lås nu
Ge spellistan en titel.
Ange e-postadressen som är kopplad till ditt konto (inte smeknamnet).
Vänligen ange den mottagna koden.
Vänligen ange din e-postadress och ditt lösenord.
Töm listan "Sparade".
Rensa bildcache
Rensa videobuffert
Video
Video har lagts till i spellistan
Originalvideo
Stor video + miniatyrkamera
In-Pull-video
Offline video
Videon är inte tillgänglig
Video laddad upp
Videor
Originalvideor
Profilvideor
Offlinevideor
Offlinevideor har tagits bort.
Offlinevideor, inspelningar, miniatyrer och cache krypterade (AES-256) med en nyckel som förvaras i nyckelringen på denna iPhone. Neutrala filnamn: ingenting är läsbart genom att söka i appfilerna.
Lokala videor har tagits bort.
Videor, stjärnor, modeller, kanaler...
Purpur
Decimalkomma
Hastighet
Läshastighet
Hastighet och alternativ
Se
Se filen
Se originalvideon
Visa profil
Visa originalvideor (%@)
Se mina videor offline
Dina sparade videoklipp visas här.\nLogga in för att hitta dina kontofavoriter.
Dina lokalt sparade videor och lösenord kommer att behållas.
Dina lokalt sparade videor kommer att bevaras.
Din externa VPN har just kopplats ur. Din anslutning är inte längre skyddad.
Din anslutning går via VPN igen.
Du är inte på Wi-Fi. Ladda ner ändå?
Du är inte på Wi-Fi. En 720p-video väger ofta 150 till 300 MB. Ladda ner den ändå?
Du är offline
Du är offline – dina nedladdade videor förblir tillgängliga.
Visningar
Kontroll…
Kontrollera vid öppning
Snabbt Wi-Fi: enkel nedladdning med låg prioritet. Svag anslutning, mobil- eller videoladdning: pausa, återuppta vid slutet av uppspelningen.
Noll
tillbaka
beräkning av återstående tid...
calcul'ette kontrollerar att en extern VPN är aktiv (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN, etc.). Verifieringen görs i bakgrunden vid öppning, även innan upplåsning; varningen visas direkt efter upplåsning. Inget meddelande om VPN är anslutet.
kedjor
Redan
läser just nu
återstående %@ min
återstoden %@ min %@ s
återstoden %@s
återstoden %@ h %@
stanna mer än en dag
video
videor
Vid varje öppning
Utvalda
Om
Titta senare
Fel
Misslyckades: %@
Inloggningen misslyckades.
Kodverifiering misslyckades.
Nedladdningen misslyckades
Flödesfel
Misslyckades – försök igen
Kan inte skriva (lagringsutrymme?) – tryck på för att fortsätta.
Lika
Smaragd
Ange
VPN-status
Kontostatus
▶︎ %@ originalvideor
▶︎ 1 originalvideo
🔒 Kameran och mikrofonen slås ALDRIG på av sig själva: endast när du trycker på 🎥 "Film" (före eller under en video). Ett rött REC-märke förblir synligt medan de är aktiva, och inspelningen stoppas automatiskt om du avslutar videon, appen går i bakgrunden eller låses. Videor stannar i appen, krypterade, utanför iCloud, skickas aldrig över internet eller läggs till i Foton utan ditt medgivande.
🔒 Privat: Lagras endast i appen, krypterad av iOS, skickas aldrig över internet eller läggs till i Foton utan ditt medgivande och skyddas av låset.
Gränssnittsspråk
Språk
Översätt videotitlar
Videotitlar översätts via Internet (Google Translate). Resten av gränssnittet översätts lokalt, utan anslutning.
Byt språk
Tillämpas
Tillämpat språk.
franska
System (%@)
Gränssnittet översätts lokalt (ingen inloggning krävs). Endast videotitlar kan översättas över Internet om alternativet är aktiverat.
Bil
Normal
Bryta
Spellista
Spellistor
Förslag
Version
Bästa
Shorties
Shorties
Stjärnor
Stöd projektet
Stöd mig på Ko-fi
Min GitHub
Tack för ditt stöd ❤️
"""#,
        "da": #"""
\n%@ tilgængelig på iPhone
  Medlem  
  🏆 Prisbelønnet  
 (ikke understøttet)
 (anbefales)
 Tryk på ✓ for at bekræfte.
 · reduceret data
 · som standard
%@ KB/s
%@ MB
%@ MB/s
%@ k visninger
%@ M visninger
%@ MB
%@ MB/s
%@ Gå
%@ (buffer)
%@ abonnenter
%@ vises
%@ blokeret · skub ↓ for at vende tilbage til 1×
%@ blokeret · tryk på + skub ↓ i 1×
%@ beta (%@)
%@ numre
%@ forbindelser
%@ venter
%@ i gang
%@ i gang (%@)
%@ på pause
%@ registrering%@ · %@
%@ frigives.
%@ frigives. Endelig handling.
%@ af %@ cifre indtastet
%@ låst · tryk for at annullere
%@ video%@
%@ video%@ på listen · rør ikke ved offlinevideoer
%@ video%@ tilgængelig%@ uden forbindelse.
%@ video%@ · %@ brugt
%@ videoer
%@ videoer afspillet under optagelse, i rækkefølge. Tryk på en video for at åbne dens fil.
%@ visninger
%@ · %@ — Konto › Mine optagelser
%@ · deadline overskredet
%@ · skub ↓ for at låse
%@ · nyt forsøg om %@ s
%@ · tryk for at sætte på pause
%@ element%@ · %@ frigives.
%@ — tryk for at genoptage.
%@ — mislykkedes efter %@ forsøg, tryk for at genoptage.
%@p · opretholde for at vælge kvalitet
1 (deaktiveret)
1 GB (maks.)
1 kamera
100 % native iOS · 0 WebView
100 MB
1× · normal hastighed
250 MB
2× blokeret · tryk på + skub ↓ i 1×
2× · skub ↓ for at blokere
480p (økonomi)
500 MB
720p: godt kompromis mellem kvalitet og plads (≈ 150–300 MB i 10 min).
Abonnementer
Abonnerer på %@
Abonnent ✓
Abonnenter
Velkomst
Adgang nægtet
Kameraadgang nægtet. Godkend det i Indstillinger › Lommeregner › Kamera.
Slå lyden til eller fra
Tilføje
Kontoens e-mailadresse
Vis forhåndsvisning
Vis eller skjul adgangskode
Kan ikke tilføjes
Tilføjelse afvist af serveren.
Tilføjer den aktuelle videoramme til den endelige optagelse.
Tilføj til favoritter
Føj til en afspilningsliste
Tilføjet til favoritter
Tilføjet til optagede videoer
Tilføjet til "%@"
Tilføjet til "Se senere"
Advarsel efter oplåsning, hvis VPN er afbrudt
Advarsel, hvis VPN'en afbrydes
Ophæve
Annuller download
Forhåndsvisning: vises
Forhåndsvisning: skjult
Kamera oversigt. Tryk for at forstørre, træk for at flytte.
Udseende
Efter 1 minut
Efter 5 minutter
Efter en afbrydelse, en fejl eller lukning af appen fortsætter downloadingen, hvor den slap.
Tilbage
Stop optagelsen
Stop kameraoptagelse
Stop i slutningen af ​​videoen
Kan ikke samles
Tip: Hold venstre eller højre side af videoen for at skifte til 2x, og stryg derefter ned for at låse.
Mindst %@ cifre.
Ingen shorties tilgængelige i øjeblikket.
Ingen aktiv VPN
Ingen aktiv ekstern VPN (Mullvad, NordVPN, Proton…). Din forbindelse er ikke beskyttet.
Der blev ikke fundet nogen abonnementer på din konto.
Intet indhold i dette afsnit.
Ingen optagelse
Ingen optagelse.
Ingen streams fundet
Ingen profiler fundet.
Ingen videoresultater. Tjek forbindelsen eller skift termen.
Ingen VPN-tunnel fundet · tryk for at dobbelttjekke
Ingen internetforbindelse. Download videoer for at se dem offline.
Ingen data modtaget
Ingen forslag fundet endnu.
Ingen tilgængelige trends i øjeblikket.
Ingen video
Ingen videoer på denne afspilningsliste.
Ingen offline videoer
Ingen offline videoer.
Ingen videoer blev lanceret for nylig.\nEn video føjes kun til historikken, når du begynder at afspille den.
Ingen videoer bedømt
Ingen videoer bedømt til denne optagelse
Der blev ikke fundet nogen videoer til denne profil.
Også i denne video · %@ konto%@
Auto (720p anbefales)
Automatisk (afhængig af forbindelse)
Tillad Face ID/Touch ID
Tillad tilføjelse af billeder i Indstillinger › lommeregner › Billeder.
Gå frem 1 min
Gå 10 sekunder frem
Før
"Du er offline" banner
Røde bjælker, "Genoptag" og "Fortsæt med at se"
Blå iOS
Abonnementsknap eller token blev ikke fundet for denne profil.
🎥 knap i afspiller
Billedcachen er ryddet.
Beregner den resterende tid...
Kamera
Kamera %@ er ikke tilgængeligt.
Kamera %@ ikke fundet.
Bagkamera
Forreste kamera
Standard kamera
Kamera under afspilning
Kategori
Kategori: %@
Kategorier: %@
Dette medlem er privat og accepterer ikke abonnementer.
Cellulær
Denne optagelse blev lavet uden identificeret video.
Denne iPhone kan ikke optage med begge kameraer lige nu.
Skift tema
Hver MP4-video er opdelt i stykker, der downloades parallelt. Hvis serveren nægter, går appen tilbage til en forbindelse alene og reducerer antallet, hvis serveren mættes. Gælder for fremtidige downloads.
Indlæser afspilningslisten...
Indlæser dine afspilningslister...
Indlæser forslag...
Indlæser trends...
Indlæser hele profilen...
Indlæser...
Kæder
Nummer %@
Filkryptering
Vælg en kode
Fem
Klar
Aktiv kode · %@
Nuværende kode
Adgangskode
Bekræftelseskode
Forkert kode. Prøv igen.
Ugyldig kode.
Som en selfie
Konto
Forbundet konto: %@\nDine lokalt gemte videoer vil blive bevaret.
Kontoen blev afbrudt.
Regnskaber
Fortrolighed
Bekræft kode
Bekræft din nuværende kode for at deaktivere låsen.
Log ind med din kontos e-mailadresse og adgangskode for at finde dine favoritter, afspilningslister, abonnementer og historie.
Log ind for at få adgang til denne sektion.
Log ind på din konto på fanen Konto for at abonnere på %@.
Log ind på din konto for at abonnere på %@.
Forbundet
Forbundet med succes.
Forbundet · %@
Forbindelse
Forbindelse i gang...
Kan ikke oprette forbindelse til kameraet %@.
Forbindelsen er ikke tilgængelig.\nTjek dit netværk, og prøv igen.
Langsom forbindelse, download fortsætter...
Forbindelse mistet
Login påkrævet
Videoforbindelser
Behold din adgangskode og din konto
Fortsætte
Fortsæt med at se
Kopi
Kopiér link
Accent farve
Slår lyden fra som standard, når afspilleren åbnes
Skaber
Kan ikke oprette
Opret (privat)
Opret (offentlig)
Opret en privat afspilningsliste, og føj denne video til den.
Okay, vi viser dig mindre.
I denne video · %@ konto%@
I den endelige gengivelse: %@
Tilbage online
Bed om bekræftelse, før du downloader uden for Wi-Fi
To
Tilgængelig offline
Tilgængelig offline ✓
Tilgængelig offline
Tilgængelig offline · uden VPN
Dele
Data %@
Mobil data
Varighed %@
Minimum varighed: %@ min
Minimum varighed
Begyndelse
Start ved %@
Video dekryptering.
Dekryptering af begge kameraer.
Dekryptering og samling af de to kameraer.
Afkodning: %@
Afbrudt
Allerede tilgængelig i Konto › Offlinevideoer
Allerede tilgængelig offline
Starter ved 480p for at undgå nedskæringer
Starter videoen, så snart afspilleren åbner
Afmeld %@
Handicappet
Deaktiveret: "Film" forbliver i menuen (hold i midten)
Lås op med Face ID eller Touch ID
Lås appen op
Klar læsefremgang
Ryd indtastning
Ryd sidste ciffer
Spejleffekt (frontkamera)
På hold
Venter (afspiller i øjeblikket)
Venter på netværk — genstart automatisk
Venter på netværket...
I gang
I kø
Pause under afspilning — automatisk genoptagelse
På pause · %@
Registrering af %@
Registrering i gang, %@
Optagelsen er ikke gemt
Gemt optagelse
Slettede poster.
Spare
Gem til Fotos
Vil du gemme i billeder?
Optag lyd (mikrofon)
Gemt i Fotos
Indtast den 6-cifrede kode, der er sendt til %@.
Fejl
HTTP-fejl %@
Fejl ved læsning af stream
Netværksfejl (%@)
Utilstrækkelig lagerplads til at filme (mindre end 500 MB ledig).
Utilstrækkelig lagerplads – frigør plads, og tryk derefter for at genoptage.
Kræv kode
Kan ikke eksporteres
Tidligere udtryk
Favorit
Umulig favorit: %@
Favorit ✓
Favoritter
Tæt
Form
Ulæselig krypteret fil
Filen blev ikke fundet – tryk på for at downloade igen.
Den downloadede fil blev ikke fundet
Kablet
Film: %@
Optagelser med begge kameraer på samme tid understøttes ikke på denne iPhone (iPhone XS/XR eller nyere).
Film mens du spiller
Film under afspilning — kameraet tænder kun nu
Filtre
Slører skærmen, når du afslutter appen
Gør det nemmere at rulle gennem gitre
Videostream er ikke tilgængelig.
Hold denne hastighed for alle Shorties
Gestik (afspiller og Shorties): hold den ene side af videoen → 2×. Uden at give slip, glid ned → 2× blokeret. Når først det er blokeret, ændrer det ikke noget at holde igen. hold igen og skub ned → tilbage til 1×. Hold i midten → hastighedsmenu. Afspiller: dobbelttryk til venstre/højre → −10 s / +10 s (kumulativ), dobbelttryk på midten → fyld skærmen. Shorties: Stryg til venstre → skaberprofil.
HD: aktiveret
HD: deaktiveret
HLS: ingen flow
Historisk
Offline
Offline · ingen forbindelse påkrævet
Offline · dine downloadede videoer
Otte
Ugyldigt playliste-id.
Ugyldige legitimationsoplysninger.
Billede i billede (PiP)
Kan ikke åbne kameraet %@.
Denne profil kunne ikke indlæses.\nTræk ned for at prøve igen.
Shorties kunne ikke indlæses.\nTjek din forbindelse.
Kan ikke oprette afspilningsliste.
Kan ikke nå forbindelsesserveren.
Kan ikke hente videostream. %@
Inkluder den sete video
Inkluder den sete video: %@
Indlæg
Afbrudt af iOS
Sikkerhedstoken blev ikke fundet på login-siden.
Kameraet kunne ikke starte.
Kameraet tænder kun efter dit valg.
Listen "Registreret" er allerede tom.
Godkendelsesanmodningen mislykkedes.
Den video, der afspilles i øjeblikket, føjes live til din optagelse (alt forbliver i appen). Gælder for næste optagelse.
Videoen kunne ikke tilføjes.
Videoen kunne ikke forberedes.
Videoen vil blive kopieret til iPhone-fotobiblioteket: den vil ikke længere være beskyttet af lommeregnerens lås.
Videoen var for kort, eller kameraet blev afbrudt.
Afspil videoer på mute
Filen til denne video kunne ikke findes.
Filen er opdelt i bidder, der uploades på samme tid (som Prism/IDM). Hurtigere, når serveren begrænser hver forbindelse.
Filen kunne ikke findes.
Lav forbindelsestilstand (Indstillinger) tvinger 480p.
Serveren afviste operationen.
Tjeneren afviste favoritten.
Server nægter download i stykker
Autoplay
Offline afspilning ikke mulig. %@
Kan ikke læse
Kan ikke læse. %@
Videoafspilning
%@ videoer%@ gemt%@ lokalt på denne enhed vil blive fjernet (dine online-favoritter påvirkes ikke).
Begge
De to kameraer
Dobbelte kameraer: understøttes ikke på denne iPhone
De to koder stemmer ikke overens. Start igen.
Top bedømte
Afspilnings- og visningsmulighederne vender tilbage til deres standardværdier. Din adgangskode og din konto forbliver intakte.
Mest set
Downloads fortsætter som normalt.
Downloadede videoer kan afspilles offline fra Konto › Offlinevideoer. De forbliver i appen (usynlige i Fotos), krypteret (AES-256) under neutrale navne og beskyttet af låsen. Smarte downloads: De fortsætter i baggrunden, genoptager af sig selv efter en pause, eller hvis appen er lukket, og giver prioritet til den video, du ser (kun én ad gangen med lav prioritet, eller sat på pause, hvis forbindelsen er svag). Multiforbindelser: hver video downloades i flere stykker ad gangen for at gå hurtigere.
Gratis
Gratis · %@ cifre
Gratis %@
Frigør RAM-hukommelse og diskcache
Linket er kopieret
Abonnementslinket er ikke tilgængeligt for denne profil.
Playlistelinket er ikke tilgængeligt.
Linket er udløbet (HTTP %@)
Link udløbet, nyt link anmodet
Læse
Læs fra begyndelsen
Læs og film
Læs offline
Afspil video
Kodens længde
Fri længde: %@ til %@ ​​cifre, og tryk derefter på ✓. Når du åbner, skal du også trykke på ✓.
Skjuler endda kodeindtastningsskærmen ved lancering
Skjul i iOS multitasking
Skjul eller vis forhåndsvisning
Mine optagelser
Mine videoer offline
Pause
Mikrofon nægtet: videoen vil blive optaget uden lyd.
Bedst vurderet
Anbefalede thumbnails · uendelig rul
Svag forbindelsestilstand
Skift adgangskode
Modeller
Min konto
Adgangskode
Gange
Ændre ikke noget
Ni
Afspilningslistenavn
Ingen
Ikke forbundet
Ikke understøttet på denne iPhone
Nej, kun kamera
Note
Min. bedømmelse: %@
Minimumsscore
Nyt link
Nyt link...
Dagens nyheder
Ny
Ny afspilningsliste
Åbning…
Åbn Indstillinger
Åbn direkte på lommeregneren
Åbn filen
Åbn videofilen
Åbn video
Åbn profilen for %@
Åbn iOS VPN-indstillinger
Videoside: %@.
Videosiden er ikke tilgængelig.
Videoside eller token er ikke tilgængelig.
Som standard
Indstillinger
Dele
Dele…
Ingen forbindelse
Ingen internetforbindelse
Ikke interesseret
Flyt automatisk til den næste
Under %@ videoer
Under (eller lige før) en video skal du trykke på knappen 🎥 for at filme med frontkameraet, bagkameraet eller begge dele. Kameraet tænder kun, når du beder det om det.
Mens du bruger appen
Under en læsning
Under "%@"
Relevans
Lille bevægeligt vindue under optagelse
Konto hurtig afspilningsliste
Længere
Længere
Mere eller mindre
Seneste
Mest set
Populær
For dig
Procent
Privat
Profil for @%@
Læsefremskridt ryddet.
Tilbyder dine downloadede videoer, når forbindelsen afbrydes
Tilbydes kun på kodeskærmen
Tilbydes først i menuen 🎥. Kameraet tænder kun, når du trykker på "Film".
Beskyt applikationens åbning
Forhåndsdownload
Forhåndsdownload (buffer)
Forudindlæser thumbnails
Præferencer nulstillet.
Forbereder forbindelser...
Forbereder download...
Forberedelse…
Undgå brug af mobildata
Udgivet den %@
Kvalitet: %@s
Kvalitet: 480p (svag forbindelse)
Kvalitet: Auto
Optagekvalitet
Shorties kvalitet
Kvaliteten af ​​downloads
Download kvalitet
Foretrukken videokvalitet
Når du starter en video, forlader offline downloads afspilningsprioritet og genoptages derefter af sig selv.
Maksimal mængde video downloadet på forhånd og opbevaret på enheden. Jo større den er, jo færre dråber er der på en langsom forbindelse.
Fire
Opdater session
Opdater Shorties
Slowmotion under afspilning
At sætte farten ned
Rang
16:9 beskæring af sorte bjælker
Forskning
Søg efter videoer, stjerner, kanaler...
Foreslåede søgninger
Start fra begyndelsen
Genopret forbindelse til internettet for at genoptage denne download.
Gå 10 sek tilbage
Fyld skærmen
Omdøb
Genoptager hver video på den sidste position (Start forfra-knap)
At genoptage
Start fra begyndelsen
Fortsæt hvor jeg slap
Genoptag kl. %@
Genoptag efter lukning af appen...
Auto Genoptag
Genoptag kl. %@ · Start igen
Genoptagelse...
Fjern sorte bjælker på 4:3-thumbnails
Fjern fra favoritter
Fjernet fra favoritter
Fjernet fra optagede videoer
Tilbage
Haptisk feedback
Gendownload
Tjek igen
Koralrød
Reaktion
Nylig
Prøv igen
Indstillinger
VPN-indstillinger
Nulstil
Nulstil præferencer
Vil du nulstille præferencer?
Uventet svar fra forbindelsesserveren.
Ustabilt netværk
Resultat
Abonner
Gælder for et enkelt kamera. Med begge kameraer: 720p maksimum.
Kodeindtastning
Indtast først din nuværende kode.
Indtast en kode på %@ cifre. Det vil blive valideret automatisk.
Indtast et udtryk, eller stryg til "Konti" for at udforske stjerner, modeller og kanaler.
Indtast din kode for at åbne appen.
Indtast din kode og tryk derefter på ✓.
Indtast dine %@-numre igen.
Indtast din kode igen og tryk derefter på ✓.
Sikkerhedskopier...
Log ind
Log ind på en konto
Log ud
Log ud?
Log ud af kontoen
Afmeld
Tilslut igen
Foruddownloadede segmenter (maks. %@)
Syv
Server: HTTP %@
Server optaget (HTTP %@)
Session og cookies synkroniseret.
Session udløbet - log ind igen på fanen Konto.
Mørk
Lydskåret
Mikrofon lyd
Mikrofonlyd: tændt
Mikrofonlyd: dæmpet
Videooutput er ikke tilgængelig (kamera %@).
Trække fra
Stjerner og modeller
Følger enhedsindstillingen
SLET
Vil du slette denne optagelse?
Slet download
Vil du slette download?
Vil du slette optagede videoer?
Slet alle poster
Vil du slette alle poster?
Slet alle offline videoer
Vil du slette alle videoer offline?
På et videokort skal du trykke på "Download offline" (hold nede for at vælge kvalitet). I Shorties: Hold midt på skærmen › "Download offline".\n\nDownloadede videoer kan afspilles uden forbindelse.
System
Tags: %@
Videobuffer tømt.
Trends
Dagens trends
Test Lure Calculator
Tryk på videoen for at åbne dens fil.
Tryk for at læse offline · stryg til venstre for at slette · hold for flere muligheder.
Tryk for at sætte på pause
Tryk for at genoptage
Altid i klar tilstand
Altid i mørk tilstand
Alle
Alle downloads sættes på pause under afspilning og genoptages derefter af sig selv.
Ryd alle
Sæt alt på pause
Tag det hele tilbage
Slet alle
Alle
Sorter: %@
sortere efter
Tre
Download resten af ​​videoen på forhånd - ideel til svage forbindelser
HLS-download er ikke mulig på denne enhed.
Download annulleret
Download er allerede i gang
Download afbrudt — tryk for at genoptage.
Download startede · Konto › Offline videoer
Download startede · find det i Konto › Offline videoer
Download slettet
Downloads, mens du spiller
Download... %@
Download
Download offline
Download offline (%@p)
Downloadet · %@
Ugyldig godkendelses-URL.
Ugyldig login-URL.
Ugyldig bogmærke-URL.
Ugyldig URL
EN
Kun én download ad gangen, lav prioritet, under afspilning.
Kun én forbindelse...
Kun HD-videoer som standard
Brug din konto-e-mailadresse (ikke kaldenavn) til at logge ind.
Tilsluttet VPN
Tilsluttet VPN ✓
VPN skæres
VPN afbrudt
VPN afbrudt · offline videoer tilgængelige
Ekstern VPN
To-faktor validering påkrævet.
At validere
Valider koden
Kodelås
Kodelås deaktiveret.
Lås nu
Giv spillelisten en titel.
Indtast venligst den e-mailadresse, der er knyttet til din konto (ikke kaldenavnet).
Indtast venligst den modtagne kode.
Indtast venligst din e-mailadresse og adgangskode.
Tøm listen "Gem".
Ryd billedcache
Ryd videobuffer
Video
Video tilføjet til afspilningslisten
Original video
Stort video + thumbnail kamera
In-Pull video
Offline video
Videoen er ikke tilgængelig
Video uploadet
Videoer
Originale videoer
Profil videoer
Offline videoer
Offlinevideoer er fjernet.
Offline videoer, optagelser, miniaturer og cache krypteret (AES-256) med en nøgle opbevaret i nøgleringen på denne iPhone. Neutrale filnavne: intet kan læses ved at søge i app-filerne.
Lokale videoer er fjernet.
Videoer, stjerner, modeller, kanaler...
Lilla
Decimalkomma
Hastighed
Læsehastighed
Hastighed og muligheder
Se
Se filen
Se den originale video
Se profil
Se originale videoer (%@)
Se mine videoer offline
Dine gemte videoer vises her.\nLog ind for at finde dine kontofavoritter.
Dine lokalt gemte videoer og adgangskode vil blive bevaret.
Dine lokalt gemte videoer vil blive bevaret.
Din eksterne VPN er netop afbrudt. Din forbindelse er ikke længere beskyttet.
Din forbindelse går gennem VPN igen.
Du er ikke på Wi-Fi. Download alligevel?
Du er ikke på Wi-Fi. En 720p-video vejer ofte 150 til 300 MB. Download det alligevel?
Du er offline
Du er offline – dine downloadede videoer forbliver tilgængelige.
Visninger
Verifikation…
Tjek ved åbning
Hurtig Wi-Fi: enkelt download med lav prioritet. Svag forbindelse, mobil- eller videoindlæsning: pause, genoptag ved slutningen af ​​afspilningen.
Nul
tilbage
beregning af resterende tid...
calcul'ette kontrollerer, at en ekstern VPN er aktiv (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN osv.). Verifikationen udføres i baggrunden ved åbning, selv før oplåsning; advarslen vises lige efter oplåsning. Ingen besked, hvis VPN er tilsluttet.
kæder
Allerede
læser i øjeblikket
resterende %@ min
resterende %@ min. %@ s
resterende %@s
resten %@ t. %@
blive mere end en dag
video
videoer
Ved hver åbning
Udvalgte
Om
Se senere
Fiasko
Mislykkedes: %@
Login mislykkedes.
Kodebekræftelse mislykkedes.
Download mislykkedes
Flow fejl
Mislykkedes – Prøv igen
Kan ikke skrive (lagerplads?) — tryk for at genoptage.
Lige
Smaragd
Tilstand
VPN-status
Kontostatus
▶︎ %@ originale videoer
▶︎ 1 original video
🔒 Kameraet og mikrofonen tænder ALDRIG af sig selv: kun når du trykker på 🎥 "Film" (før eller under en video). Et rødt REC-mærke forbliver synligt, mens de er aktive, og optagelsen stopper automatisk, hvis du afslutter videoen, appen går i baggrunden eller låser. Videoer forbliver i appen, krypteret, uden for iCloud, sendes aldrig over internettet eller føjes til Fotos uden dit samtykke.
🔒 Privat: Gemt kun i appen, krypteret af iOS, aldrig sendt over internettet eller tilføjet til Fotos uden dit samtykke og beskyttet af låsen.
Interface sprog
Sprog
Oversæt videotitler
Videotitler oversættes via internettet (Google Translate). Resten af ​​grænsefladen er oversat lokalt uden forbindelse.
Skift sprog
Anvende
Anvendt sprog.
fransk
System (%@)
Interfacet er oversat lokalt (ingen login påkrævet). Kun videotitler kan oversættes over internettet, hvis indstillingen er aktiveret.
Auto
Normal
Pause
Afspilningsliste
Afspilningslister
Forslag
Version
Top
Shorties
Shorties
Stjerner
Støt projektet
Støt mig på Ko-fi
Min GitHub
Tak for din støtte ❤️
"""#,
        "nb": #"""
\n%@ tilgjengelig på iPhone
  Medlem  
  🏆 Prisvinnende  
 (støttes ikke)
 (anbefalt)
 Trykk på ✓ for å bekrefte.
 · reduserte data
 · som standard
%@ KB/s
%@ MB
%@ MB/s
%@ k visninger
%@ millioner visninger
%@ MB
%@ MB/s
%@ Gå
%@ (buffer)
%@ abonnenter
%@ vises
%@ blokkert · skyv ↓ for å gå tilbake til 1×
%@ blokkert · trykk + skyv ↓ i 1×
%@ beta (%@)
%@ tall
%@ tilkoblinger
%@ venter
%@ pågår
%@ pågår (%@)
%@ på pause
%@ post%@ · %@
%@ vil bli utgitt.
%@ vil bli utgitt. Definitiv handling.
%@ av %@ sifre angitt
%@ låst · trykk for å avbryte
%@ video%@
%@ video%@ i listen · ikke berør frakoblede videoer
%@ video%@ tilgjengelig%@ uten tilkobling.
%@ video%@ · %@ brukt
%@ videoer
%@ videoer som ble spilt av under opptak, i rekkefølge. Trykk på en video for å åpne filen.
%@ visninger
%@ · %@ — Konto › Mine opptak
%@ · fristen er overskredet
%@ · skyv ↓ for å låse
%@ · nytt forsøk om %@ s
%@ · trykk for å sette på pause
%@ element%@ · %@ frigjøres.
%@ – trykk for å fortsette.
%@ – mislyktes etter %@ forsøk, trykk for å fortsette.
%@p · vedlikehold for å velge kvalitet
1 (deaktivert)
1 GB (maks.)
1 kamera
100 % opprinnelig iOS · 0 WebView
100 MB
1× · normal hastighet
250 MB
2× blokkert · trykk + skyv ↓ i 1×
2× · skyv ↓ for å blokkere
480p (økonomi)
500 MB
720p: godt kompromiss mellom kvalitet og plass (≈ 150–300 MB i 10 min).
Abonnementer
Abonner på %@
Abonnent ✓
Abonnenter
Velkomst
Tilgang nektet
Kameratilgang nektet. Autoriser det i Innstillinger › Kalkulator › Kamera.
Slå lyden på eller av
Legge til
Kontoens e-postadresse
Vis forhåndsvisning
Vis eller skjul passord
Kan ikke legge til
Tillegg nektet av serveren.
Legger til gjeldende videoramme til det endelige opptaket.
Legg til i favoritter
Legg til en spilleliste
Lagt til i favoritter
Lagt til innspilte videoer
Lagt til «%@»
Lagt til i «Se senere»
Varsle etter opplåsing hvis VPN er frakoblet
Varsle hvis VPN-en bryter ut
Kansellere
Avbryt nedlasting
Forhåndsvisning: vises
Forhåndsvisning: skjult
Kameraoversikt. Trykk for å forstørre, dra for å flytte.
Utseende
Etter 1 minutt
Etter 5 minutter
Etter et avbrudd, en feil eller lukking av appen, fortsetter nedlastingen der den slapp.
Tilbake
Stopp opptaket
Stopp kameraopptak
Stopp på slutten av videoen
Kan ikke monteres
Tips: Hold venstre eller høyre side av videoen for å bytte til 2x, og sveip ned for å låse.
Minst %@ sifre.
Ingen shorties tilgjengelig for øyeblikket.
Ingen aktiv VPN
Ingen aktiv ekstern VPN (Mullvad, NordVPN, Proton…). Tilkoblingen din er ikke beskyttet.
Finner ingen abonnementer på kontoen din.
Ingen innhold i denne delen.
Ingen opptak
Ingen opptak.
Ingen strømmer funnet
Ingen profiler funnet.
Ingen videoresultater. Sjekk tilkoblingen eller endre termen.
Ingen VPN-tunnel oppdaget · trykk for å dobbeltsjekke
Ingen internettforbindelse. Last ned videoer for å se offline.
Ingen data mottatt
Ingen forslag funnet ennå.
Ingen tilgjengelige trender for øyeblikket.
Ingen video
Ingen videoer i denne spillelisten.
Ingen offline videoer
Ingen offline videoer.
Ingen videoer ble lansert nylig.\nEn video legges bare til i loggen når du begynner å spille den.
Ingen videoer vurdert
Ingen videoer vurdert for dette opptaket
Fant ingen videoer for denne profilen.
Også i denne videoen · %@ konto%@
Auto (720p anbefalt)
Automatisk (avhengig av tilkobling)
Tillat Face ID/Touch ID
Tillat å legge til bilder i Innstillinger › kalkulator › Bilder.
Gå frem 1 min
Gå 10 sekunder fremover
Før
"Du er frakoblet" banner
Røde søyler, «Fortsett» og «Fortsett å se»
Blå iOS
Finner ikke abonnementsknapp eller token for denne profilen.
🎥-knapp i spilleren
Bildebufferen er tømt.
Beregner gjenværende tid …
Kamera
Kamera %@ utilgjengelig.
Kamera %@ ikke funnet.
Kamera bak
Frontkamera
Standard kamera
Kamera under avspilling
Kategori
Kategori: %@
Kategorier: %@
Dette medlemmet er privat og godtar ikke abonnement.
Mobil
Dette opptaket ble gjort uten identifisert video.
Denne iPhone kan ikke ta bilder med begge kameraene akkurat nå.
Bytt tema
Hver MP4-video er delt opp i deler som lastes ned parallelt. Hvis serveren nekter, går appen tilbake til en tilkobling alene og reduserer antallet hvis serveren mettes. Gjelder fremtidige nedlastinger.
Laster inn spillelisten …
Laster inn spillelistene dine …
Laster inn forslag …
Laster inn trender …
Laster inn hele profilen …
Laster inn …
Kjeder
Nummer %@
Filkryptering
Velg en kode
Fem
Klar
Aktiv kode · %@
Gjeldende kode
Tilgangskode
Bekreftelseskode
Feil kode. Prøv igjen.
Ugyldig kode.
Som en selfie
Konto
Tilkoblet konto: %@\nDe lokalt lagrede videoene dine beholdes.
Kontoen er frakoblet.
Kontoer
Konfidensialitet
Bekreft koden
Bekreft gjeldende kode for å deaktivere låsen.
Logg på med e-postadressen og passordet for kontoen din for å finne favorittene, spillelistene, abonnementene og historikken.
Logg inn for å få tilgang til denne delen.
Logg på kontoen din i Konto-fanen for å abonnere på %@.
Logg på kontoen din for å abonnere på %@.
Tilkoblet
Tilkoblet vellykket.
Tilkoblet · %@
Forbindelse
Tilkobling pågår …
Kan ikke koble til kameraet %@.
Tilkobling utilgjengelig.\nSjekk nettverket ditt og prøv igjen.
Treg tilkobling, nedlastingen fortsetter...
Forbindelsen mistet
Innlogging kreves
Videotilkoblinger
Behold tilgangskoden og kontoen din
Fortsette
Fortsett å se
Kopiere
Kopier lenken
Aksentfarge
Demper lyden som standard når du åpner spilleren
Skaper
Kan ikke opprette
Opprett (privat)
Opprett (offentlig)
Lag en privat spilleliste og legg til denne videoen.
Ok, vi viser deg mindre.
I denne videoen · %@ konto%@
I den endelige gjengivelsen: %@
Tilbake på nett
Be om bekreftelse før du laster ned utenfor Wi-Fi
To
Tilgjengelig offline
Tilgjengelig offline ✓
Tilgjengelig offline
Tilgjengelig offline · uten VPN
Dele
Data %@
Mobildata
Varighet %@
Min varighet: %@ min
Minimum varighet
Begynnelse
Start på %@
Videodekryptering.
Dekryptering av begge kameraene.
Dekryptering og montering av de to kameraene.
Dekoding: %@
Koblet fra
Allerede tilgjengelig i Konto › Videoer uten nett
Allerede tilgjengelig offline
Starter på 480p for å unngå kutt
Starter videoen så snart spilleren åpnes
Avslutt abonnementet på %@
Funksjonshemmet
Deaktivert: "Film" forblir i menyen (hold midt)
Lås opp med Face ID eller Touch ID
Lås opp appen
Klar lesefremgang
Slett oppføring
Fjern siste siffer
Speileffekt (frontkamera)
På vent
Venter (spiller for øyeblikket)
Venter på nettverk — gjenoppta automatisk
Venter på nettverket...
Pågår
I kø
Pause under avspilling — automatisk gjenoppta
På pause · %@
Registrering av %@
Registrering pågår, %@
Opptaket er ikke lagret
Lagret opptak
Slettede poster.
Spare
Lagre i Bilder
Lagre i Bilder?
Ta opp lyd (mikrofon)
Lagret i Bilder
Skriv inn den 6-sifrede koden sendt til %@.
Feil
HTTP-feil %@
Feil ved lesing av strømmen
Nettverksfeil (%@)
Utilstrekkelig lagringsplass for filming (mindre enn 500 MB ledig).
Ikke nok lagringsplass – frigjør plass, og trykk deretter for å fortsette.
Krev kode
Kan ikke eksportere
Tidligere uttrykk
Favoritt
Umulig favoritt: %@
Favoritt ✓
Favoritter
Lukke
Skjema
Uleselig kryptert fil
Filen ble ikke funnet – berør for å laste ned på nytt.
Finner ikke nedlastet fil
Kablet
Film: %@
Filming med begge kameraene samtidig støttes ikke på denne iPhone (iPhone XS/XR eller nyere).
Film mens du spiller
Film under avspilling — kameraet slås først på nå
Filtre
Gjør skjermen uskarp når du avslutter appen
Gjør rulling gjennom rutenettet jevnere
Videostrøm er ikke tilgjengelig.
Hold denne hastigheten for alle Shorties
Bevegelser (spiller og shorties): hold den ene siden av videoen → 2×. Skyv ned → 2× blokkert uten å gi slipp. Når den er blokkert, endrer ikke noe å holde igjen; hold igjen og skyv ned → tilbake til 1×. Hold midt → hastighetsmeny. Spiller: dobbelttrykk venstre/høyre → −10 s / +10 s (kumulativt), dobbelttrykk på midten → fyll skjermen. Shorties: Sveip til venstre → skaperprofil.
HD: aktivert
HD: deaktivert
HLS: ingen flyt
Historisk
Frakoblet
Frakoblet · ingen tilkobling kreves
Frakoblet · dine nedlastede videoer
Åtte
Ugyldig spilleliste-ID.
Ugyldig legitimasjon.
Bilde i bilde (PiP)
Kan ikke åpne kameraet %@.
Kan ikke laste inn denne profilen.\nTrekk ned for å prøve på nytt.
Kan ikke laste inn Shorties.\nSjekk tilkoblingen.
Kan ikke opprette spilleliste.
Kan ikke nå tilkoblingsserveren.
Kan ikke hente videostrøm. %@
Ta med videoen du har sett
Ta med videoen du har sett: %@
Innlegg
Avbrutt av iOS
Finner ikke sikkerhetstoken på påloggingssiden.
Kameraet kunne ikke starte.
Kameraet slår seg først på etter ditt valg.
"Registrert"-listen er allerede tom.
Autentiseringsforespørselen mislyktes.
Videoen som spilles for øyeblikket legges til live i opptaket ditt (alt forblir i appen). Gjelder neste opptak.
Videoen kunne ikke legges til.
Videoen kunne ikke forberedes.
Videoen vil bli kopiert til iPhone-bildebiblioteket: den vil ikke lenger være beskyttet av kalkulatorlåsen.
Videoen var for kort eller kameraet ble avbrutt.
Spill av videoer på mute
Filen for denne videoen ble ikke funnet.
Filen er delt opp i biter som lastes opp samtidig (som Prism/IDM). Raskere når serveren begrenser hver tilkobling.
Filen ble ikke funnet.
Lav tilkoblingsmodus (Innstillinger) tvinger 480p.
Serveren nektet operasjonen.
Kelneren nektet favoritten.
Server nekter nedlasting i stykker
Automatisk avspilling
Avspilling uten nett er ikke mulig. %@
Kan ikke lese
Kan ikke lese. %@
Videoavspilling
%@ videoer%@ lagret%@ lokalt på denne enheten vil bli fjernet (dine nettfavoritter påvirkes ikke).
Både
De to kameraene
Doble kameraer: støttes ikke på denne iPhone
De to kodene stemmer ikke overens. Start på nytt.
Topp karakter
Avspillings- og visningsalternativene vil gå tilbake til standardverdiene. Din tilgangskode og kontoen din forblir intakt.
Mest sett
Nedlastingene fortsetter som normalt.
Nedlastede videoer kan spilles av uten nett fra Konto › Frakoblede videoer. De forblir i appen (usynlig i bilder), kryptert (AES-256) under nøytrale navn og beskyttet av låsen. Smarte nedlastinger: De fortsetter i bakgrunnen, fortsetter av seg selv etter en pause eller hvis appen er stengt, og gir prioritet til videoen du ser på (kun én om gangen med lav prioritet, eller satt på pause hvis tilkoblingen er svak). Multi-tilkoblinger: hver video lastes ned i flere deler om gangen for å gå raskere.
Gratis
Gratis · %@ sifre
Gratis %@
Frigjør RAM-minne og diskbuffer
Linken er kopiert
Abonnementslenken er utilgjengelig for denne profilen.
Spillelistelinken er ikke tilgjengelig.
Koblingen er utløpt (HTTP %@)
Link utløpt, ny lenke forespurt
Lese
Les fra begynnelsen
Les og film
Les offline
Spill av video
Kodelengde
Ledig lengde: %@ til %@ ​​sifre, og trykk deretter på ✓. Når du åpner, må du også trykke på ✓.
Skjuler til og med kodeinntastingsskjermen ved lansering
Skjul i iOS multitasking
Skjul eller vis forhåndsvisning
Mine opptak
Mine videoer offline
Pause
Mikrofon nektet: videoen vil bli tatt opp uten lyd.
Best vurdert
Anbefalte miniatyrbilder · uendelig rulling
Svak tilkoblingsmodus
Endre passord
Modeller
Min konto
Passord
Multiplisere
Ikke endre noe
Ni
Spillelistenavn
Ingen
Ikke tilkoblet
Støttes ikke på denne iPhone
Nei, kun kamera
Note
Minste vurdering: %@
Minimum poengsum
Ny lenke
Ny link...
Dagens nyheter
Ny
Ny spilleliste
Åpning…
Åpne Innstillinger
Åpne direkte på kalkulatoren
Åpne filen
Åpne videofilen
Åpne video
Åpne profilen til %@
Åpne iOS VPN-innstillinger
Videoside: %@.
Videosiden er utilgjengelig.
Videoside eller token er utilgjengelig.
Som standard
Innstillinger
Dele
Dele…
Ingen forbindelse
Ingen internettforbindelse
Ikke interessert
Gå automatisk til neste
Under %@ videoer
Under (eller like før) en video, trykk på 🎥-knappen for å filme med frontkameraet, bakkameraet eller begge deler. Kameraet slår seg bare på når du ber det om det.
Mens du bruker appen
Under en lesning
Under «%@»
Relevans
Lite flyttbart vindu under opptak
Konto hurtigspilleliste
Lengre
Lengre
Mer eller mindre
Siste
Mest sett
Populær
For deg
Prosentdel
Privat
Profilen til @%@
Lesefremdriften er slettet.
Tilbyr de nedlastede videoene dine når tilkoblingen er brutt
Tilbys kun på kodeskjermen
Tilbys først i menyen 🎥. Kameraet slår seg bare på når du trykker på "Film".
Beskytt applikasjonsåpningen
Forhåndsnedlastning
Forhåndsnedlasting (buffer)
Forhåndslaster miniatyrbilder
Preferanser tilbakestilt.
Forbereder tilkoblinger …
Forbereder nedlasting …
Preparat…
Forhindre bruk av mobildata
Publisert på %@
Kvalitet: %@s
Kvalitet: 480p (svak tilkobling)
Kvalitet: Auto
Opptakskvalitet
Kvaliteten på Shorties
Kvaliteten på nedlastinger
Last ned kvalitet
Foretrukket videokvalitet
Når du starter en video, forlater nedlastinger uten nett avspillingsprioritet og fortsetter deretter av seg selv.
Maksimal mengde video lastet ned på forhånd og lagret på enheten. Jo større den er, jo færre dråper er det på en treg tilkobling.
Fire
Oppdater økten
Oppdater Shorties
Sakte film under avspilling
Å bremse ned
Rang
16:9 beskjæring av svarte søyler
Forske
Søk etter videoer, stjerner, kanaler...
Foreslåtte søk
Start fra begynnelsen
Koble til Internett igjen for å gjenoppta denne nedlastingen.
Gå tilbake 10 sek
Fyll skjermen
Gi nytt navn
Gjenopptar hver video ved siste posisjon (Start på nytt-knappen)
Å gjenoppta
Start fra begynnelsen
Fortsett der jeg slapp
Fortsett kl. %@
Fortsett etter at du har lukket appen...
Automatisk gjenoppta
Fortsett på %@ · Start på nytt
Gjenopptakelse...
Fjern svarte stolper på 4:3-miniatyrbilder
Fjern fra favoritter
Fjernet fra favoritter
Fjernet fra innspilte videoer
Tilbake
Haptisk tilbakemelding
Last ned på nytt
Sjekk på nytt
Korallrød
Reaksjon
Nylig
Prøv igjen
Innstillinger
VPN-innstillinger
Tilbakestill
Tilbakestill preferanser
Tilbakestille preferanser?
Uventet svar fra tilkoblingsserveren.
Ustabilt nettverk
Resultat
Abonner
Gjelder et enkelt kamera. Med begge kameraer: maksimalt 720p.
Kodeinntasting
Skriv først inn din nåværende kode.
Skriv inn en kode på %@ sifre. Det vil bli validert automatisk.
Skriv inn en term eller sveip til «Kontoer» for å utforske stjerner, modeller og kanaler.
Skriv inn koden din for å åpne appen.
Skriv inn koden og trykk på ✓.
Skriv inn %@-numrene dine på nytt.
Skriv inn koden på nytt og trykk deretter på ✓.
Sikkerhetskopier...
Logg inn
Logg på en konto
Logg ut
Logge ut?
Logg ut av kontoen
Avslutt abonnementet
Koble til på nytt
Forhåndsnedlastede segmenter (maks. %@)
Syv
Server: HTTP %@
Server opptatt (HTTP %@)
Økt og informasjonskapsler synkronisert.
Økt utløpt – logg på igjen i Konto-fanen.
Mørk
Lyd kuttet
Mikrofonlyd
Mikrofonlyd: på
Mikrofonlyd: dempet
Videoutgang utilgjengelig (kamera %@).
Subtrahere
Stjerner og modeller
Følger enhetsinnstillingen
SLETT
Vil du slette dette opptaket?
Slett nedlasting
Vil du slette nedlastingen?
Vil du slette innspilte videoer?
Slett alle poster
Vil du slette alle poster?
Slett alle frakoblede videoer
Vil du slette alle videoer uten nett?
På et skjermkort trykker du på "Last ned frakoblet" (hold inne for å velge kvalitet). I Shorties: hold midt på skjermen › «Last ned offline».\n\nNedlastede videoer kan spilles av uten tilkobling.
System
Tagger: %@
Videobuffer tømt.
Trender
Dagens trender
Test lokkekalkulatoren
Trykk på videoen for å åpne filen.
Trykk for å lese frakoblet · sveip til venstre for å slette · hold for flere alternativer.
Trykk for å sette på pause
Trykk for å fortsette
Alltid i klarmodus
Alltid i mørk modus
Alle
Alle nedlastinger settes på pause under avspilling og fortsetter deretter av seg selv.
Fjern alle
Sett alt på pause
Ta det hele tilbake
Slett alle
Alle
Sorter: %@
sortere etter
Tre
Last ned resten av videoen på forhånd - ideell for svake tilkoblinger
HLS-nedlasting er ikke mulig på denne enheten.
Nedlasting avbrutt
Nedlasting pågår allerede
Nedlasting avbrutt – trykk for å fortsette.
Nedlasting startet · Konto › Videoer uten nett
Last ned startet · finn den i Konto › Videoer uten nett
Nedlastingen er slettet
Laster ned mens du spiller
Last ned … %@
Last ned
Last ned offline
Last ned frakoblet (%@p)
Lastet ned · %@
Ugyldig autentiserings-URL.
Ugyldig påloggings-URL.
Ugyldig bokmerke-URL.
Ugyldig URL
EN
Kun én nedlasting om gangen, lav prioritet, under avspilling.
Bare én forbindelse...
Bare HD-videoer som standard
Bruk e-postadressen til kontoen din (ikke kallenavn) for å logge på.
Tilkoblet VPN
Tilkoblet VPN ✓
VPN kuttet
VPN koblet fra
VPN frakoblet · offline videoer tilgjengelig
Ekstern VPN
To-faktor validering kreves.
For å validere
Bekreft koden
Kodelås
Kodelås deaktivert.
Lås nå
Gi spillelisten en tittel.
Vennligst skriv inn e-postadressen knyttet til kontoen din (ikke kallenavnet).
Vennligst skriv inn koden mottatt.
Vennligst skriv inn din e-postadresse og passord.
Tøm "Lagret"-listen
Tøm bildebufferen
Tøm videobuffer
Video
Video lagt til spilleliste
Original video
Stort video + miniatyrbildekamera
In-Pull-video
Frakoblet video
Video utilgjengelig
Video lastet opp
Videoer
Originale videoer
Profilvideoer
Videoer uten nett
Frakoblede videoer er fjernet.
Frakoblede videoer, opptak, miniatyrbilder og cache kryptert (AES-256) med en nøkkel i nøkkelringen til denne iPhone. Nøytrale filnavn: ingenting er lesbart ved å søke i appfilene.
Lokale videoer er fjernet.
Videoer, stjerner, modeller, kanaler...
Lilla
Desimaltegn
Fart
Lesehastighet
Hastighet og alternativer
Se
Se filen
Se den originale videoen
Se profil
Se originale videoer (%@)
Se videoene mine uten nett
De lagrede videoene dine vises her.\nLogg på for å finne kontofavorittene.
Dine lokalt lagrede videoer og passord vil bli beholdt.
Dine lokalt lagrede videoer vil bli bevart.
Din eksterne VPN har nettopp koblet fra. Tilkoblingen din er ikke lenger beskyttet.
Forbindelsen din går gjennom VPN igjen.
Du er ikke på Wi-Fi. Last ned uansett?
Du er ikke på Wi-Fi. En 720p-video veier ofte 150 til 300 MB. Last ned den likevel?
Du er frakoblet
Du er frakoblet – de nedlastede videoene dine forblir tilgjengelige.
Visninger
Bekreftelse…
Sjekk ved åpning
Rask Wi-Fi: enkeltnedlasting med lav prioritet. Svak tilkobling, mobil- eller videoinnlasting: pause, gjenoppta ved slutten av avspillingen.
Null
tilbake
beregning av gjenværende tid...
calcul'ette sjekker at en ekstern VPN er aktiv (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN, etc.). Verifikasjonen gjøres i bakgrunnen ved åpning, selv før opplåsing; varselet vises rett etter opplåsing. Ingen melding hvis VPN er tilkoblet.
kjeder
Allerede
leser for øyeblikket
gjenværende %@ min
resten %@ min %@ s
resten %@s
resten %@ t %@
bli mer enn en dag
video
videoer
Ved hver åpning
Utvalgte
Om
Se senere
Feil
Mislyktes: %@
Innlogging mislyktes.
Kodebekreftelse mislyktes.
Nedlasting mislyktes
Strømningssvikt
Mislyktes – Prøv på nytt
Kan ikke skrive (lagringsplass?) – trykk for å fortsette.
Lik
Smaragd
Tilstand
VPN-status
Kontostatus
▶︎ %@ originale videoer
▶︎ 1 original video
🔒 Kameraet og mikrofonen slår seg ALDRI på av seg selv: bare når du trykker på 🎥 "Film" (før eller under en video). Et rødt REC-merke forblir synlig mens de er aktive, og opptaket stopper automatisk hvis du går ut av videoen, appen går i bakgrunnen eller låses. Videoer forblir i appen, kryptert, utenfor iCloud, aldri sendt over internett eller lagt til Bilder uten ditt samtykke.
🔒 Privat: Lagret kun i appen, kryptert av iOS, aldri sendt over internett eller lagt til Bilder uten ditt samtykke, og beskyttet av låsen.
Grensesnittspråk
Språk
Oversett videotitler
Videotitler oversettes via Internett (Google Translate). Resten av grensesnittet er oversatt lokalt, uten tilkobling.
Bytt språk
Søke
Anvendt språk.
fransk
System (%@)
Grensesnittet er oversatt lokalt (ingen pålogging nødvendig). Bare videotitler kan oversettes over Internett hvis alternativet er aktivert.
Auto
Normal
Brudd
Spilleliste
Spillelister
Forslag
Versjon
Topp
Shorties
Shorties
Stjerner
Støtt prosjektet
Støtt meg på Ko-fi
Min GitHub
Takk for støtten ❤️
"""#,
        "fi": #"""
\n%@ saatavilla iPhonessa
  Jäsen  
  🏆 Palkittu  
 (ei tuettu)
 (suositus)
 Vahvista koskettamalla ✓.
 · vähentynyt data
 · oletuksena
%@ kt/s
%@ Mt
%@ Mt/s
%@ k näyttökertaa
%@ M katselukertaa
%@ Mt
%@ Mt/s
%@ Mene
%@ (puskuri)
%@ tilaajaa
%@ näytetään
%@ estetty · liu'uta ↓ palataksesi 1×
%@ estetty · paina + liu'uta ↓ 1×
%@ beta (%@)
%@ numeroa
%@ yhteyttä
%@ odottaa
%@ käynnissä
%@ käynnissä (%@)
%@ tauolla
%@ tietue%@ · %@
%@ julkaistaan.
%@ julkaistaan. Lopullinen toiminta.
%@/%@ numeroa syötetty
%@ lukittu · peruuta koskettamalla
%@ video%@
%@ video%@ luettelossa · älä koske offline-videoihin
%@ video%@ saatavilla%@ ilman yhteyttä.
%@ video%@ · %@ käytetty
%@ videota
%@ videota toistettu tallennuksen aikana, järjestyksessä. Napauta videota avataksesi sen tiedoston.
%@ näyttökertaa
%@ · %@ — Tili › Omat tallenteet
%@ · määräaika ylitetty
%@ · Lukitse liu'uttamalla ↓
%@ · uusi yritys %@ s kuluttua
%@ · keskeytä napauttamalla
%@ elementti%@ · %@ vapautetaan.
%@ – jatka koskettamalla.
%@ – epäonnistui %@ yrityksen jälkeen. Jatka koskettamalla.
%@p · ylläpitää laadun valitsemiseksi
1 (pois käytöstä)
1 Gt (enintään)
1 kamera
100 % natiivi iOS · 0 WebView
100 Mt
1× · normaali nopeus
250 Mt
2× estetty · paina + liu'uta ↓ saadaksesi 1×
2× · liu'uta ↓ estääksesi
480p (taloudellinen)
500 Mt
720p: hyvä kompromissi laadun ja tilan välillä (≈ 150–300 Mt 10 minuutin ajan).
Tilaukset
Tilannut palvelun %@
Tilaaja ✓
Tilaajat
Tervetuloa
Käyttö estetty
Kameran käyttö estetty. Valtuuta se kohdassa Asetukset › Laskin › Kamera.
Kytke ääni päälle tai pois
Lisätä
Tilin sähköpostiosoite
Näytä esikatselu
Näytä tai piilota salasana
Ei voi lisätä
Palvelin hylkäsi lisäyksen.
Lisää nykyisen videokehyksen lopulliseen tallennukseen.
Lisää suosikkeihin
Lisää soittolistaan
Lisätty suosikkeihin
Lisätty tallennettuihin videoihin
Lisätty "%@"
Lisätty kohtaan "Katso myöhemmin"
Hälytys lukituksen avaamisen jälkeen, jos VPN-yhteys katkeaa
Ilmoita, jos VPN katkeaa
Peruuttaa
Peruuta lataus
Esikatselu: näytetään
Esikatselu: piilotettu
Kameran yleiskatsaus. Kosketa suurentaaksesi, vetämällä siirtääksesi.
Ulkonäkö
1 minuutin kuluttua
5 minuutin kuluttua
Keskeytyksen, virheen tai sovelluksen sulkemisen jälkeen lataus jatkuu siitä mihin se jäi.
Takaisin
Lopeta tallennus
Lopeta kameran tallennus
Pysähdy videon loppuun
Ei voida koota
Vinkki: Paina videon vasenta tai oikeaa reunaa vaihtaaksesi 2x-tilaan ja lukitse pyyhkäisemällä alas.
Vähintään %@ numeroa.
Shortseja ei ole tällä hetkellä saatavilla.
Ei aktiivista VPN:ää
Ei aktiivista ulkoista VPN:ää (Mullvad, NordVPN, Proton…). Yhteyttäsi ei ole suojattu.
Tililtäsi ei löytynyt tilauksia.
Ei sisältöä tässä osiossa.
Ei tallennusta
Ei tallennusta.
Virtoja ei löytynyt
Profiilia ei löytynyt.
Ei videotuloksia. Tarkista yhteys tai muuta termiä.
VPN-tunnelia ei havaittu · Tarkista kaksoisnapauttamalla
Ei internetyhteyttä. Lataa videoita katsottavaksi offline-tilassa.
Tietoja ei vastaanotettu
Ehdotuksia ei vielä löytynyt.
Tällä hetkellä trendejä ei ole saatavilla.
Ei videota
Tässä soittolistassa ei ole videoita.
Ei offline-videoita
Ei offline-videoita.
Videoita ei ole julkaistu äskettäin.\nVideo lisätään historiaan vasta, kun aloitat sen toistamisen.
Ei arvioituja videoita
Tälle tallenteelle ei ole arvioitu videoita
Tälle profiilille ei löytynyt videoita.
Myös tässä videossa · %@ tili%@
Automaattinen (suositus 720p)
Automaattinen (liitännästä riippuen)
Salli Face ID/Touch ID
Salli valokuvien lisääminen kohdassa Asetukset › Laskin › Valokuvat.
Siirry eteenpäin 1 min
Siirry eteenpäin 10 sekuntia
Ennen
"Olet offline-tilassa" -banneri
Punaiset palkit, "Jatka" ja "Jatka katsomista"
Sininen iOS
Tälle profiilille ei löydy tilauspainiketta tai -tunnusta.
🎥-painike soittimessa
Kuvavälimuisti tyhjennetty.
Lasketaan jäljellä olevaa aikaa…
Kamera
Kamera %@ ei ole käytettävissä.
Kameraa %@ ei löydy.
Takakamera
Etukamera
Oletuskamera
Kamera toiston aikana
Luokka
Luokka: %@
Luokat: %@
Tämä jäsen on yksityinen eikä hyväksy tilauksia.
Mobiili
Tämä tallenne on tehty ilman tunnistettua videota.
Tällä iPhonella ei voi kuvata molemmilla kameroilla juuri nyt.
Vaihda teemaa
Jokainen MP4-video jaetaan rinnakkain ladattuihin osiin. Jos palvelin kieltäytyy, sovellus palaa takaisin yhteyteen yksin ja vähentää määrää, jos palvelin kyllästyy. Koskee tulevia latauksia.
Ladataan soittolistaa…
Ladataan soittolistojasi…
Ladataan ehdotuksia…
Ladataan trendejä…
Ladataan koko profiilia…
Ladataan…
Ketjut
Numero %@
Tiedostojen salaus
Valitse koodi
Viisi
Selkeä
Aktiivinen koodi · %@
Nykyinen koodi
Pääsykoodi
Vahvistuskoodi
Väärä koodi. Yritä uudelleen.
Virheellinen koodi.
Kuin selfie
Tili
Yhdistetty tili: %@\nPaikallisesti tallennetut videosi säilytetään.
Tilin yhteys katkaistu.
Tilit
Luottamuksellisuus
Vahvista koodi
Vahvista nykyinen koodisi poistaaksesi lukon.
Kirjaudu sisään tilisi sähköpostiosoitteella ja salasanalla löytääksesi suosikkisi, soittolistasi, tilauksesi ja historiasi.
Kirjaudu sisään päästäksesi tähän osioon.
Kirjaudu sisään tiliisi Tili-välilehdellä tilataksesi %@.
Kirjaudu sisään tiliisi tilataksesi palvelun %@.
Yhdistetty
Yhteyden muodostaminen onnistui.
Yhdistetty · %@
Yhteys
Yhteyden muodostaminen käynnissä…
Ei voida muodostaa yhteyttä kameraan %@.
Yhteys ei ole käytettävissä.\nTarkista verkkosi ja yritä uudelleen.
Hidas yhteys, lataus jatkuu…
Yhteys katkesi
Kirjautuminen vaaditaan
Videoliitännät
Säilytä pääsykoodisi ja tilisi
Jatkaa
Jatka katsomista
Kopioida
Kopioi linkki
Aksenttiväri
Mykistää äänen oletuksena, kun soitin avataan
Luoja
Luominen ei onnistu
Luo (yksityinen)
Luo (julkinen)
Luo yksityinen soittolista ja lisää siihen tämä video.
Okei, näytämme sinulle vähemmän.
Tässä videossa · %@ tili%@
Lopullisessa renderöinnissa: %@
Takaisin verkkoon
Pyydä vahvistus ennen lataamista Wi-Fi-verkon ulkopuolella
Kaksi
Saatavilla offline-tilassa
Saatavilla offline-tilassa ✓
Saatavilla offline-tilassa
Saatavilla offline-tilassa · ilman VPN:ää
Jakaa
Tiedot %@
Mobiilidata
Kesto %@
Vähimmäiskesto: %@ min
Minimikesto
Alku
Aloita klo %@
Videon salauksen purku.
Molempien kameroiden salauksen purku.
Kahden kameran salauksen purku ja kokoaminen.
Dekoodaus: %@
Yhteys katkaistu
Saatavilla jo kohdassa Tili › Offline-videot
Saatavilla jo offline-tilassa
Alkaa 480p:stä leikkausten välttämiseksi
Aloittaa videon heti, kun soitin avautuu
Peru palvelun %@ tilaus
Ei käytössä
Pois käytöstä: "Film" pysyy valikossa (pidä painettuna)
Avaa lukitus Face ID:llä tai Touch ID:llä
Avaa sovelluksen lukitus
Selkeä lukemisen edistyminen
Tyhjennä sisääntulo
Tyhjennä viimeinen numero
Peiliefekti (etukamera)
Odotustilassa
Odottaa (tällä hetkellä pelissä)
Odotetaan verkkoa – automaattinen jatkaminen
Odotetaan verkkoa…
Käynnissä
jonossa
Keskeytetty toiston aikana — automaattinen jatkaminen
Taukotilassa · %@
Käyttäjän %@ rekisteröinti
Rekisteröinti käynnissä, %@
Tallennusta ei tallennettu
Tallennettu tallennus
Poistetut tietueet.
Tallentaa
Tallenna Kuviin
Tallennetaanko Kuviin?
Äänitä ääni (mikrofoni)
Tallennettu Kuviin
Anna numeroon %@ lähetetty 6-numeroinen koodi.
Virhe
HTTP-virhe %@
Virhe streamin lukemisessa
Verkkovirhe (%@)
Tallennustila ei riitä kuvaamiseen (alle 500 Mt vapaata).
Tallennustila ei riitä – vapauta tilaa ja jatka napauttamalla.
Vaadi koodi
Ei voi viedä
Edellinen ilmaisu
Suosikki
Mahdoton suosikki: %@
Suosikki ✓
Suosikit
Lähellä
Lomake
Lukematon salattu tiedosto
Tiedostoa ei löydy – kosketa ladataksesi uudelleen.
Ladattua tiedostoa ei löydy
Langallinen
Elokuva: %@
Tämä iPhone (iPhone XS/XR tai uudempi) ei tue kuvaamista molemmilla kameroilla samanaikaisesti.
Elokuva pelatessa
Kuvaa toiston aikana – kamera käynnistyy vasta nyt
Suodattimet
Sumentaa näytön, kun suljet sovelluksen
Tekee ruudukoiden vierittämisestä tasaisempaa
Videostream ei ole käytettävissä.
Pidä tämä nopeus kaikille shortseille
Eleet (soitin ja shortsit): pidä kiinni videon toisesta reunasta → 2×. Päästämättä liu'uta alas → 2× tukossa. Kerran estetty pitäminen uudelleen ei muuta mitään; pidä painettuna ja liu'uta alas → takaisin kohtaan 1×. Pidä keskellä → nopeusvalikko. Player: kaksoisnapauta vasenta/oikeaa → −10 s / +10 s (kumulatiivisesti), kaksoisnapauta keskustaa → täytä näyttö. Shortsit: Pyyhkäise vasemmalle → luojan profiili.
HD: käytössä
HD: pois käytöstä
HLS: ei virtausta
Historiallinen
Offline-tilassa
Offline · yhteyttä ei tarvita
Offline · ladatut videot
Kahdeksan
Virheellinen soittolistan tunnus.
Virheelliset kirjautumistiedot.
Kuva kuvassa (PiP)
Kameraa %@ ei voi avata.
Tätä profiilia ei voi ladata.\nVedä alas ja yritä uudelleen.
Shortiesin lataaminen ei onnistu.\nTarkista yhteys.
Soittolistan luominen epäonnistui.
Yhteyspalvelimeen ei saada yhteyttä.
Videovirtaa ei voi noutaa. %@
Sisällytä katsottu video
Sisällytä katsottu video: %@
Upotus
Keskeytti iOS
Suojaustunnusta ei löydy kirjautumissivulta.
Kamera ei käynnistynyt.
Kamera käynnistyy vasta valinnan jälkeen.
“Rekisteröityjen” lista on jo tyhjä.
Todennuspyyntö epäonnistui.
Parhaillaan toistettava video lisätään suorana tallenteeseen (kaikki pysyy sovelluksessa). Koskee seuraavaa tallennusta.
Videota ei voitu lisätä.
Videota ei voitu valmistella.
Video kopioidaan iPhonen valokuvakirjastoon: laskimen lukitus ei enää suojaa sitä.
Video oli liian lyhyt tai kamera keskeytettiin.
Toista videoita mykistettynä
Tämän videon tiedostoa ei löydy.
Tiedosto jaetaan osiin, jotka ladataan samanaikaisesti (kuten Prism/IDM). Nopeampi, kun palvelin rajoittaa jokaista yhteyttä.
Tiedostoa ei löytynyt.
Matala yhteystila (Asetukset) pakottaa 480p.
Palvelin kieltäytyi operaatiosta.
Tarjoilija kielsi suosikin.
Palvelin kieltäytyy lataamasta kappaleina
Automaattinen toisto
Offline-toisto ei ole mahdollista. %@
Ei osaa lukea
Ei osaa lukea. %@
Videon toisto
%@ videota%@, jotka on tallennettu%@ paikallisesti tälle laitteelle, poistetaan (ei vaikuta online-suosikkeihisi).
Molemmat
Kaksi kameraa
Kaksoiskamerat: ei tueta tässä iPhonessa
Nämä kaksi koodia eivät täsmää. Aloita uudelleen.
Parhaiten arvioitu
Toisto- ja näyttöasetukset palautuvat oletusarvoihinsa. Pääsykoodisi ja tilisi pysyvät ennallaan.
Katsotuimmat
Lataukset jatkuvat normaalisti.
Ladattuja videoita voi toistaa offline-tilassa kohdasta Tili › Offline-videot. Ne pysyvät sovelluksessa (näkymättömiä Kuvissa), salattuina (AES-256) neutraaleilla nimillä ja suojattu lukolla. Älykkäät lataukset: Ne jatkuvat taustalla, jatkuvat itsestään tauon jälkeen tai jos sovellus suljetaan ja jättävät katselemasi videon etusijalle (vain yksi kerrallaan alhaisella prioriteetilla tai keskeytetään, jos yhteys on heikko). Useita yhteyksiä: jokainen video ladataan useissa osissa kerrallaan, jotta se sujuu nopeammin.
Ilmainen
Ilmainen · %@ numeroa
Ilmainen %@
Vapauttaa RAM-muistia ja levyvälimuistia
Linkki kopioitu
Tilauslinkki ei ole käytettävissä tälle profiilille.
Soittolistan linkki ei ole käytettävissä.
Linkki vanhentunut (HTTP %@)
Linkki vanhentunut, uusi linkki pyydetty
Lukea
Lue alusta
Lue ja elokuva
Lue offline-tilassa
Toista video
Koodin pituus
Vapaa pituus: %@–%@ numeroa ja napauta sitten ✓. Avattaessa sinun on kosketettava myös ✓.
Jopa piilottaa koodinsyöttönäytön käynnistyksen yhteydessä
Piilota iOS-moniajossa
Piilota tai näytä esikatselu
Omat tallenteet
Omat videoni offline-tilassa
Tauko
Mikrofoni hylätty: video tallennetaan ilman ääntä.
Paras arvosana
Suositellut pikkukuvat · ääretön vieritys
Heikko yhteystila
Vaihda salasana
Mallit
Minun tilini
Salasana
Kerro
Älä muuta mitään
Yhdeksän
Soittolistan nimi
Ei
Ei yhdistetty
Ei tueta tässä iPhonessa
Ei, vain kamera
Huom
Vähimmäisarvio: %@
Minimipistemäärä
Uusi linkki
Uusi linkki…
Tämän päivän uutisia
Uusi
Uusi soittolista
Avataan…
Avaa Asetukset
Avaa suoraan laskimessa
Avaa tiedosto
Avaa videotiedosto
Avaa video
Avaa käyttäjän %@ profiili
Avaa iOS VPN -asetukset
Videosivu: %@.
Videosivu ei ole käytettävissä.
Videosivu tai tunnus ei ole saatavilla.
Oletuksena
Asetukset
Jakaa
Jakaa…
Ei yhteyttä
Ei internetyhteyttä
Ei kiinnosta
Siirry automaattisesti seuraavaan
%@ videon aikana
Napauta videon aikana (tai juuri ennen) 🎥-painiketta kuvataksesi etukameralla, takakameralla tai molemmilla. Kamera käynnistyy vain pyydettäessä.
Sovelluksen käytön aikana
Lukemisen aikana
"%@" aikana
Relevanssi
Pieni siirrettävä ikkuna tallennuksen aikana
Tilin pikasoittolista
pidempään
pidempään
Enemmän tai vähemmän
Viimeisin
Katsotuimmat
Suosittu
Sinulle
Prosenttiosuus
Yksityinen
Käyttäjän @%@ profiili
Lukemisen edistyminen tyhjennettiin.
Tarjoaa ladatut videot, kun yhteys katkeaa
Tarjotaan vain koodinäytöllä
Tarjotaan ensimmäisenä valikossa 🎥. Kamera käynnistyy vain, kun napautat "Film".
Suojaa sovelluksen aukko
Esilataus
Esilataus (puskuri)
Esiladataan pikkukuvia
Asetukset nollataan.
Valmistellaan yhteyksiä…
Valmistellaan latausta…
Valmistelu…
Estä mobiilidatan käyttö
Julkaistu %@
Laatu: %@s
Laatu: 480p (heikko yhteys)
Laatu: Auto
Tallennuksen laatu
Shortsien laatu
Latausten laatu
Latauksen laatu
Suositeltu videolaatu
Kun aloitat videon, offline-lataukset jättävät toiston prioriteetin ja jatkuvat sitten itsestään.
Ennakkoon ladatun ja laitteella säilytettävän videon enimmäismäärä. Mitä suurempi se on, sitä vähemmän pisaroita on hitaalla yhteydellä.
Neljä
Päivitä istunto
Päivitä shortsit
Hidastettu liike toiston aikana
Hidastaakseen
Sijoitus
16:9 mustien palkkien rajaus
Tutkimus
Hae videoita, tähtiä, kanavia…
Ehdotetut haut
Aloita alusta
Jatka latausta muodostamalla yhteys Internetiin.
Palaa 10 sekuntia taaksepäin
Täytä näyttö
Nimeä uudelleen
Jatkaa jokaista videota viimeisestä kohdasta (Aloita alusta -painike)
Jatkamaan
Aloita alusta
Jatka siitä mihin jäin
Jatka klo %@
Jatka sovelluksen sulkemisen jälkeen…
Automaattinen jatkaminen
Jatka klo %@ · Aloita uudelleen
Jatka…
Poista mustat palkit 4:3-pikkukuvista
Poista suosikeista
Poistettu suosikeista
Poistettu tallennetuista videoista
Takaisin
Haptinen palaute
Lataa uudelleen
Tarkista uudelleen
Korallin punainen
Reaktio
Viimeaikaiset
Yritä uudelleen
Asetukset
VPN-asetukset
Nollaa
Palauta asetukset
Nollataanko asetukset?
Odottamaton vastaus yhteyspalvelimelta.
Epävakaa verkko
Tulos
Tilaa
Koskee yhtä kameraa. Molemmilla kameroilla: enintään 720p.
Koodin syöttö
Syötä ensin nykyinen koodisi.
Anna %@ numeroinen koodi. Se vahvistetaan automaattisesti.
Syötä termi tai pyyhkäise kohtaan "Tilit" tutkiaksesi tähtiä, malleja ja kanavia.
Syötä koodisi avataksesi sovelluksen.
Syötä koodisi ja napauta sitten ✓.
Kirjoita %@-numerosi uudelleen.
Anna koodisi uudelleen ja napauta ✓.
Varmuuskopioi…
Kirjaudu sisään
Kirjaudu sisään tilille
Kirjaudu ulos
Kirjaudu ulos?
Kirjaudu ulos tililtä
Peruuta tilaus
Yhdistä uudelleen
Valmiiksi ladatut segmentit (enintään %@)
Seitsemän
Palvelin: HTTP %@
Palvelin varattu (HTTP %@)
Istunto ja evästeet synkronoitu.
Istunto vanhentunut — kirjaudu uudelleen sisään Tili-välilehdellä.
Tumma
Äänen leikkaus
Mikrofonin ääni
Mikrofonin ääni: päällä
Mikrofonin ääni: mykistetty
Videolähtö ei ole käytettävissä (kamera %@).
Vähentää
Tähdet ja mallit
Noudattaa laitteen asetuksia
POISTAA
Poistetaanko tämä tallenne?
Poista lataus
Poistetaanko lataus?
Poistetaanko tallennetut videot?
Poista kaikki tietueet
Poistetaanko kaikki tietueet?
Poista kaikki offline-videot
Poistetaanko kaikki videot offline-tilassa?
Napauta näytönohjaimella "Lataa offline-tilassa" (valitse laatu pitämällä painettuna). Shortiesissa: pidä näytön keskiosaa › "Lataa offline-tilassa".\n\nLadattuja videoita voidaan toistaa ilman yhteyttä.
Järjestelmä
Tunnisteet: %@
Videopuskuri tyhjennetty.
Trendit
Tämän päivän trendejä
Testaa viehelaskinta
Avaa video koskettamalla sen tiedostoa.
Kosketa lukeaksesi offline-tilassa · pyyhkäise vasemmalle poistaaksesi · pidä painettuna nähdäksesi lisää vaihtoehtoja.
Kosketa keskeyttääksesi
Jatka koskettamalla
Aina selkeässä tilassa
Aina pimeässä tilassa
Kaikki
Kaikki lataukset keskeytetään toiston aikana ja jatkuvat sitten itsestään.
Tyhjennä kaikki
Keskeytä kaikki
Ota kaikki takaisin
Poista kaikki
Kaikki
Lajittele: %@
lajitella
Kolme
Lataa loput videosta etukäteen – ihanteellinen heikoille yhteyksille
HLS-lataus ei ole mahdollista tällä laitteella.
Lataus peruutettu
Lataus on jo käynnissä
Lataus keskeytetty – jatka napauttamalla.
Lataus aloitettu · Tili › Offline-videot
Lataus aloitettu · Etsi se kohdasta Tili › Offline-videot
Lataus poistettu
Lataukset pelaamisen aikana
Lataa… %@
Lataa
Lataa offline-tilassa
Lataa offline-tilassa (%@p)
Ladattu · %@
Virheellinen todennus-URL-osoite.
Virheellinen kirjautumis-URL-osoite.
Virheellinen kirjanmerkin URL-osoite.
Virheellinen URL-osoite
A
Vain yksi lataus kerrallaan, alhainen prioriteetti, toiston aikana.
Vain yksi yhteys…
Oletuksena vain HD-videoita
Käytä tilisi sähköpostiosoitetta (ei lempinimeäsi) kirjautuaksesi sisään.
Yhdistetty VPN
Yhdistetty VPN ✓
VPN leikattu
VPN-yhteys katkaistu
VPN-yhteys katkaistu · offline-videoita saatavilla
Ulkoinen VPN
Kaksivaiheinen vahvistus vaaditaan.
Vahvistaaksesi
Vahvista koodi
Koodilukko
Koodilukko pois käytöstä.
Lukitse nyt
Anna soittolistalle otsikko.
Anna tiliisi liitetty sähköpostiosoite (ei lempinimeä).
Anna vastaanotettu koodi.
Anna sähköpostiosoitteesi ja salasanasi.
Tyhjennä "Tallennettu"-luettelo
Tyhjennä kuvavälimuisti
Tyhjennä videopuskuri
Video
Video lisätty soittolistaan
Alkuperäinen video
Suuri video + pikkukuvakamera
In-Pull Video
Offline-video
Video ei ole saatavilla
Video ladattu
Videot
Alkuperäiset videot
Profiilivideot
Offline-videot
Offline-videot poistettu.
Offline-videot, tallenteet, pikkukuvat ja välimuisti on salattu (AES-256) tämän iPhonen avaimenperässä olevalla avaimella. Neutraalit tiedostonimet: mitään ei voi lukea hakemalla sovellustiedostoja.
Paikalliset videot poistettu.
Videot, tähdet, mallit, kanavat…
Violetti
Desimaalipilkku
Nopeus
Lukunopeus
Nopeus ja vaihtoehdot
Katso
Katso tiedosto
Katso alkuperäinen video
Näytä profiili
Näytä alkuperäiset videot (%@)
Katso videoitani offline-tilassa
Tallennetut videosi näkyvät täällä.\nKirjaudu sisään löytääksesi tilisi suosikit.
Paikallisesti tallennetut videosi ja pääsykoodisi säilyvät.
Paikallisesti tallennetut videosi säilytetään.
Ulkoinen VPN-yhteys on juuri katkennut. Yhteytesi ei ole enää suojattu.
Yhteytesi kulkee jälleen VPN:n kautta.
Et ole Wi-Fi-yhteydessä. Lataa silti?
Et ole Wi-Fi-yhteydessä. 720p-video painaa usein 150-300 Mt. Lataa se silti?
Olet offline-tilassa
Olet offline-tilassa – lataamasi videot ovat edelleen saatavilla.
Näkymät
Vahvistus…
Tarkista avaamisen yhteydessä
Nopea Wi-Fi: yksi lataus matalalla prioriteetilla. Heikko yhteys, matkapuhelin tai videon lataus: tauko, jatka toiston lopussa.
Nolla
takaisin
jäljellä olevan ajan laskelma...
calcul'ette tarkistaa, että ulkoinen VPN on aktiivinen (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN jne.). Varmistus tehdään taustalla avattaessa, jopa ennen lukituksen avaamista; hälytys näytetään heti lukituksen avaamisen jälkeen. Ei viestiä, jos VPN on yhdistetty.
ketjut
Jo
parhaillaan lukemassa
jäljellä %@ min
loppu %@ min %@ s
loput %@ s
loppu %@ h %@
jäädä yli päiväksi
video
videoita
Jokaisessa avauksessa
Esittelyssä
Noin
Katso myöhemmin
Epäonnistuminen
Epäonnistui: %@
Kirjautuminen epäonnistui.
Koodin vahvistus epäonnistui.
Lataus epäonnistui
Virtaushäiriö
Epäonnistui – Yritä uudelleen
Ei voi kirjoittaa (tallennustila?) – Jatka koskettamalla.
Tasainen
Smaragdi
Osavaltio
VPN-tila
Tilin tila
▶︎ %@ alkuperäistä videota
▶︎ 1 alkuperäinen video
🔒 Kamera ja mikrofoni EIVAT KOSKAAN käynnisty itsestään: vain kun kosketat 🎥 ”Film” (ennen videota tai sen aikana). Punainen REC-merkki jää näkyviin, kun ne ovat aktiivisia, ja tallennus pysähtyy automaattisesti, jos poistut videosta, sovellus siirtyy taustalle tai lukittuu. Videot pysyvät sovelluksessa salattuina, iCloudin ulkopuolella, niitä ei koskaan lähetetä Internetin kautta tai lisätä Valokuviin ilman suostumustasi.
🔒 Yksityinen: tallennettu vain sovellukseen, iOS-salattu, ei koskaan lähetetty Internetin kautta tai lisätty Kuviin ilman lupaasi ja suojattu lukolla.
Käyttöliittymän kieli
Kieli
Käännä videoiden otsikot
Videoiden nimet käännetään Internetin kautta (Google Translate). Loput käyttöliittymästä käännetään paikallisesti ilman yhteyttä.
Vaihda kieli
Käytä
Sovellettu kieli.
ranskalainen
Järjestelmä (%@)
Käyttöliittymä käännetään paikallisesti (kirjautumista ei vaadita). Vain videoiden otsikot voidaan kääntää Internetin kautta, jos tämä vaihtoehto on käytössä.
Auto
Normaali
Tauko
Soittolista
Soittolistat
ehdotuksia
Versio
Ylös
Shortsit
Shortsit
Tähdet
Tue projektia
Tue minua Ko-fissa
GitHubini
Kiitos tuestasi ❤️
"""#,
        "cs": #"""
\n%@ k dispozici pro iPhone
  Člen  
  🏆 Oceněný  
 (nepodporováno)
 (doporučeno)
 Potvrďte stisknutím ✓.
 · snížená data
 · ve výchozím nastavení
%@ kB/s
%@ MB
%@ MB/s
%@ k zobrazení
%@ M zobrazení
%@ MB
%@ MB/s
%@ Přejít
%@ (vyrovnávací paměť)
Počet odběratelů: %@
%@ zobrazeno
%@ zablokováno · posunutím ↓ se vrátíte na 1×
%@ zablokováno · 1× stiskněte + posuňte ↓
%@ beta (%@)
%@ čísel
%@ připojení
%@ čeká
%@ probíhá
%@ probíhá (%@)
%@ je pozastaveno
%@ záznam%@ · %@
%@ bude uvolněn.
%@ bude uvolněn. Definitivní akce.
Zadáno %@ z %@ číslic
%@ uzamčeno · dotykem zrušíte
%@ video%@
%@ video%@ v seznamu · Nedotýkejte se videí offline
%@ video%@ dostupné%@ bez připojení.
%@ video%@ · Použité %@
Počet videí: %@
Počet videí přehraných během nahrávání: %@, v daném pořadí. Klepnutím na video otevřete jeho soubor.
%@ zobrazení
%@ · %@ — Účet › Moje nahrávky
%@ · termín byl překročen
%@ · posunutím ↓ uzamknete
%@ · nový pokus za %@ s
%@ · klepnutím pozastavíte
Prvek %@%@ · %@ bude uvolněn.
%@ – klepnutím obnovíte.
%@ – neúspěšné po %@ pokusech, dotkněte se pro pokračování.
%@p · udržovat, abyste si vybrali kvalitu
1 (vypnuto)
1 GB (max.)
1 fotoaparát
100% nativní iOS · 0 WebView
100 MB
1× · normální rychlost
250 MB
2× zablokováno · 1× stiskněte + posuňte ↓
2× · posunutím ↓ zablokujte
480p (ekonomický)
500 MB
720p: dobrý kompromis mezi kvalitou a prostorem (≈ 150–300 MB po dobu 10 minut).
Předplatné
Přihlášeno k odběru %@
Předplatitel ✓
Předplatitelé
Vítejte
Přístup odepřen
Přístup ke kameře odepřen. Autorizujte jej v Nastavení › Kalkulačka › Fotoaparát.
Zapněte nebo vypněte zvuk
Přidat
E-mailová adresa účtu
Zobrazit náhled
Zobrazit nebo skrýt heslo
Nelze přidat
Server odmítl přidání.
Přidá aktuální snímek videa do konečného záznamu.
Přidat k oblíbeným
Přidat do seznamu skladeb
Přidáno k oblíbeným
Přidáno k nahraným videím
Přidáno do „%@“
Přidáno do „Přehrát později“
Upozornit po odemknutí, pokud je VPN odpojena
Upozorněte, pokud se VPN přeruší
Zrušit
Zrušit stahování
Náhled: zobrazí se
Náhled: skrytý
Přehled fotoaparátu. Klepnutím zvětšíte, přetažením se přesunete.
Vzhled
Po 1 minutě
Po 5 minutách
Po přerušení, chybě nebo zavření aplikace stahování pokračuje tam, kde skončilo.
Zadní
Zastavit nahrávání
Zastavte záznam kamery
Zastavte se na konci videa
Nelze sestavit
Tip: Podržením levé nebo pravé strany videa přepnete na 2x a poté přejetím dolů uzamknete.
Minimální počet číslic: %@.
Momentálně nejsou k dispozici žádné Shorties.
Žádná aktivní VPN
Žádná aktivní externí VPN (Mullvad, NordVPN, Proton…). Vaše připojení není chráněno.
Na vašem účtu nebyla nalezena žádná předplatná.
V této sekci není žádný obsah.
Žádný záznam
Žádný záznam.
Nebyly nalezeny žádné streamy
Nebyly nalezeny žádné profily.
Žádné výsledky videí. Zkontrolujte připojení nebo změňte termín.
Nebyl zjištěn žádný tunel VPN · klepnutím znovu zkontrolujte
Žádné připojení k internetu. Stáhněte si videa ke sledování offline.
Nebyla přijata žádná data
Dosud nebyly nalezeny žádné návrhy.
Momentálně nejsou k dispozici žádné trendy.
Žádné video
V tomto seznamu nejsou žádná videa.
Žádná offline videa
Žádná offline videa.
V poslední době nebyla spuštěna žádná videa.\nVideo se do historie přidá, až když jej začnete přehrávat.
Žádná hodnocená videa
Pro tuto nahrávku nejsou hodnocena žádná videa
Pro tento profil nebyla nalezena žádná videa.
Také v tomto videu · %@účet%@
Auto (doporučeno 720p)
Automaticky (v závislosti na připojení)
Povolit Face ID/Touch ID
Povolte přidávání fotografií v Nastavení › Kalkulačka › Fotografie.
Jděte vpřed o 1 min
Posuňte se o 10 sekund dopředu
Před
Banner „Jste offline“.
Červené pruhy, „Pokračovat“ a „Pokračovat ve sledování“
Modrý iOS
Tlačítko odběru nebo token nebyl pro tento profil nalezen.
🎥 tlačítko v přehrávači
Mezipaměť obrázku byla vymazána.
Počítá se zbývající čas…
Fotoaparát
Fotoaparát %@ není k dispozici.
Fotoaparát %@ nebyl nalezen.
Zadní kamera
Přední kamera
Výchozí kamera
Fotoaparát během přehrávání
Kategorie
Kategorie: %@
Kategorie: %@
Tento člen je soukromý a nepřijímá předplatné.
Buněčný
Tento záznam byl pořízen bez identifikovaného videa.
Tento iPhone momentálně neumí natáčet oběma fotoaparáty.
Změnit téma
Každé video MP4 je rozděleno na části stažené paralelně. Pokud server odmítne, aplikace se vrátí k připojení sama a sníží počet, pokud se server nasytí. Platí pro budoucí stahování.
Načítání seznamu skladeb…
Načítání seznamů videí…
Načítání návrhů…
Načítání trendů…
Načítání celého profilu…
Načítání…
Řetězy
číslo %@
Šifrování souborů
Vyberte kód
Pět
Jasný
Aktivní kód · %@
Aktuální kód
Přístupový kód
Ověřovací kód
Nesprávný kód. Zkuste to znovu.
Neplatný kód.
Jako selfie
Účet
Připojený účet: %@\nVaše místně uložená videa budou zachována.
Účet odpojen.
Účty
Důvěrnost
Potvrďte kód
Pro deaktivaci zámku potvrďte svůj aktuální kód.
Přihlaste se pomocí e-mailové adresy a hesla svého účtu, abyste našli své oblíbené položky, seznamy skladeb, odběry a historii.
Pro přístup do této sekce se přihlaste.
Přihlaste se ke svému účtu na kartě Účet a přihlaste se k odběru %@.
Přihlaste se ke svému účtu a přihlaste se k odběru %@.
Připojeno
Úspěšně připojeno.
Připojeno · %@
Spojení
Probíhá připojení…
Nelze se připojit ke kameře %@.
Připojení není k dispozici.\nZkontrolujte síť a zkuste to znovu.
Pomalé připojení, stahování pokračuje…
Spojení ztraceno
Je vyžadováno přihlášení
Video připojení
Uschovejte si svůj přístupový kód a svůj účet
Pokračovat
Pokračujte ve sledování
Kopie
Zkopírujte odkaz
Barva přízvuku
Ve výchozím nastavení ztlumí zvuk při otevření přehrávače
Tvůrce
Nelze vytvořit
Vytvořit (soukromé)
Vytvořit (veřejné)
Vytvořte soukromý seznam videí a přidejte do něj toto video.
Dobře, ukážeme vám méně.
V tomto videu · %@účet%@
V konečném vykreslení: %@
Zpět online
Před stahováním mimo Wi-Fi si vyžádejte potvrzení
Dva
Dostupné offline
Dostupné offline ✓
Dostupné offline
Dostupné offline · bez VPN
Rozdělit
Údaje %@
Mobilní data
Doba trvání %@
Minimální trvání: %@ min
Minimální doba trvání
Začátek
Začít v %@
Dešifrování videa.
Dešifrování obou kamer.
Dešifrování a montáž dvou kamer.
Dekódování: %@
Odpojeno
Již k dispozici v části Účet › Offline videa
Již k dispozici offline
Začíná na 480p, aby se zabránilo střihům
Spustí video, jakmile se otevře přehrávač
Odhlásit odběr od uživatele %@
Zakázáno
Vypnuto: „Film“ zůstává v nabídce (uprostřed podržení)
Odemykání pomocí Face ID nebo Touch ID
Odemkněte aplikaci
Jasný průběh čtení
Vymazat zadání
Vymazat poslední číslici
Zrcadlový efekt (přední kamera)
Podrženo
Čekání (aktuálně se hraje)
Čekání na síť – automatické obnovení
Čekání na síť…
Probíhá
Ve frontě
Pozastaveno během přehrávání — automatické pokračování
Pozastaveno · %@
Registrace uživatele %@
Probíhá registrace, %@
Záznam nebyl uložen
Uložený záznam
Smazané záznamy.
Uložit
Uložit do Fotek
Uložit do Fotek?
Záznam zvuku (mikrofon)
Uloženo ve Fotkách
Zadejte 6místný kód odeslaný na číslo %@.
Chyba
Chyba HTTP %@
Chyba při čtení streamu
Chyba sítě (%@)
Nedostatek úložného prostoru pro natáčení (méně než 500 MB volného místa).
Nedostatek místa v úložišti – uvolněte místo a poté klepnutím pokračujte.
Vyžadovat kód
Nelze exportovat
Předchozí výraz
Oblíbený
Nemožné oblíbené: %@
Oblíbené ✓
Oblíbené
Blízko
Formulář
Nečitelný zašifrovaný soubor
Soubor nenalezen – klepnutím znovu stáhněte.
Stažený soubor nebyl nalezen
Kabelové
Film: %@
Natáčení oběma kamerami současně není na tomto iPhonu (iPhone XS/XR nebo novějším) podporováno.
Film při hraní
Film během přehrávání – fotoaparát se zapne až nyní
Filtry
Rozmaže obrazovku při ukončení aplikace
Umožňuje hladší procházení mřížkami
Video stream není k dispozici.
Udržujte tuto rychlost pro všechny Shorties
Gesta (přehrávač a Shorties): podržte jednu stranu videa → 2×. Aniž byste se pustili, sklouzněte dolů → 2× zablokováno. Po zablokování se opětovným přidržením nic nezmění; znovu podržte a posuňte dolů → zpět na 1×. Podržte střed → nabídka rychlosti. Přehrávač: dvojité klepnutí doleva/doprava → −10 s / +10 s (kumulativní), dvojité klepnutí na střed → vyplnění obrazovky. Shorties: Přejeďte doleva → profil tvůrce.
HD: povoleno
HD: zakázáno
HLS: žádný průtok
Historický
Offline
Offline · není vyžadováno připojení
Offline · vaše stažená videa
Osm
Neplatné ID seznamu videí.
Neplatné přihlašovací údaje.
Obraz v obraze (PiP)
Fotoaparát %@ nelze otevřít.
Tento profil nelze načíst.\nZatažením dolů to zkuste znovu.
Shorties nelze načíst.\nZkontrolujte připojení.
Nelze vytvořit seznam skladeb.
Nelze se připojit k připojovacímu serveru.
Nelze načíst stream videa. %@
Zahrnout sledované video
Zahrnout sledované video: %@
Intarzie
Přerušeno iOS
Bezpečnostní token nebyl nalezen na přihlašovací stránce.
Fotoaparát se nepodařilo spustit.
Kamera se zapne až po vaší volbě.
Seznam „Registrováno“ je již prázdný.
Požadavek na ověření se nezdařil.
Aktuálně přehrávané video se živě přidá do vašeho záznamu (vše zůstane v aplikaci). Platí pro další záznam.
Video se nepodařilo přidat.
Video se nepodařilo připravit.
Video bude zkopírováno do knihovny fotografií iPhone: již nebude chráněno zámkem kalkulačky.
Video bylo příliš krátké nebo byla kamera přerušena.
Přehrávejte videa s vypnutým zvukem
Soubor pro toto video nebyl nalezen.
Soubor je rozdělen na části nahrané ve stejnou dobu (jako Prism/IDM). Rychlejší, když server omezí každé připojení.
Soubor nebyl nalezen.
Režim nízkého připojení (Nastavení) vynutí 480p.
Server operaci odmítl.
Číšník oblíbeného odmítl.
Server odmítá stahování po částech
Automatické přehrávání
Přehrávání offline není možné. %@
Nelze číst
Nelze číst. %@
Přehrávání videa
%@ videí%@ uložených%@ místně v tomto zařízení bude odstraněno (vaše oblíbená online videa nebudou ovlivněna).
Obě
Dvě kamery
Duální fotoaparáty: tento iPhone nepodporuje
Tyto dva kódy se neshodují. Začněte znovu.
Nejlépe hodnocené
Možnosti přehrávání a zobrazení se vrátí na výchozí hodnoty. Váš přístupový kód a váš účet zůstanou nedotčeny.
Nejsledovanější
Stahování pokračuje jako obvykle.
Stažená videa lze přehrávat offline z účtu › Offline videa. Zůstanou v aplikaci (neviditelné ve Fotkách), zašifrované (AES-256) pod neutrálními názvy a chráněné zámkem. Chytré stahování: Pokračují na pozadí, obnoví se samo po přestávce nebo po zavření aplikace a ponechávají prioritu videu, které sledujete (pouze po jednom s nízkou prioritou nebo pozastaveno, pokud je připojení slabé). Vícenásobná připojení: každé video se stahuje po několika částech najednou, aby bylo rychlejší.
Uvolnit
Zdarma · %@ číslic
Zdarma %@
Uvolňuje paměť RAM a diskovou mezipaměť
Odkaz zkopírován
Odkaz k odběru pro tento profil není k dispozici.
Odkaz na seznam videí není k dispozici.
Platnost odkazu vypršela (HTTP %@)
Platnost odkazu vypršela, byl požadován nový odkaz
Číst
Čtěte od začátku
Čtěte a filmujte
Číst offline
Přehrát video
Délka kódu
Volná délka: %@ až %@ číslic, poté klepněte na ✓. Při otevírání se také budete muset dotknout ✓.
Dokonce skryje obrazovku pro zadání kódu při spuštění
Skrýt v multitaskingu iOS
Skrýt nebo zobrazit náhled
Moje nahrávky
Moje videa offline
Pauza
Mikrofon odmítnut: video bude nahráno bez zvuku.
Nejlépe hodnocené
Doporučené miniatury · nekonečné posouvání
Režim slabého připojení
Změňte přístupový kód
Modelky
Můj účet
Heslo
Násobit
Nic neměň
Devět
Název seznamu skladeb
Žádný
Nepřipojeno
Na tomto iPhone není podporováno
Ne, pouze fotoaparát
Poznámka
Minimální hodnocení: %@
Minimální skóre
Nový odkaz
Nový odkaz…
Dnešní novinky
Nový
Nový seznam skladeb
Otevírací…
Otevřete Nastavení
Otevřete přímo na kalkulačce
Otevřete soubor
Otevřete soubor videa
Otevřete video
Otevřít profil uživatele %@
Otevřete nastavení iOS VPN
Stránka videa: %@.
Stránka videa není k dispozici.
Stránka videa nebo token nejsou k dispozici.
Ve výchozím nastavení
Nastavení
Podíl
Podíl…
Žádné spojení
Žádné připojení k internetu
Nemám zájem
Automaticky přejít na další
Během %@ videí
Během videa (nebo těsně před ním) klepněte na tlačítko 🎥 a natáčejte pomocí přední kamery, zadní kamery nebo obou. Kamera se zapne, pouze když o to požádáte.
Při používání aplikace
Během čtení
Během „%@“
Relevance
Malé pohyblivé okénko během nahrávání
Rychlý seznam skladeb účtu
Delší
Delší
Víceméně
Nejnovější
Nejsledovanější
Populární
Pro tebe
Procento
Soukromé
Profil @%@
Průběh čtení byl vymazán.
Nabízí stažená videa při ztrátě připojení
Nabízeno pouze na obrazovce s kódem
Nabízeno jako první v nabídce 🎥. Fotoaparát se zapne pouze po klepnutí na „Film“.
Chraňte otevření aplikace
Předběžné stažení
Předběžné stažení (vyrovnávací paměť)
Předběžné načítání miniatur
Předvolby byly resetovány.
Příprava spojení…
Příprava na stažení…
Příprava…
Zabránit používání mobilních dat
Publikováno dne %@
Kvalita: %@str
Kvalita: 480p (slabé připojení)
Kvalita: Auto
Kvalita záznamu
Kvalita Shorties
Kvalita stahování
Kvalita stahování
Preferovaná kvalita videa
Když spustíte video, offline stahování ponechá prioritu přehrávání a poté se sama obnoví.
Maximální množství předem staženého videa a uloženého v zařízení. Čím větší je, tím méně kapek je na pomalém připojení.
Čtyři
Obnovit relaci
Osvěžující kalhotky
Zpomalený pohyb během přehrávání
Zpomalit
Pořadí
16:9 oříznutí černých pruhů
Výzkum
Hledat videa, hvězdy, kanály…
Doporučená vyhledávání
Začněte od začátku
Chcete-li stahování obnovit, znovu se připojte k internetu.
Vraťte se o 10 sekund zpět
Vyplňte obrazovku
Přejmenovat
Obnoví každé video na poslední pozici (tlačítko Začít znovu)
Chcete-li pokračovat
Začněte od začátku
Pokračuj tam, kde jsem skončil
Obnovit v %@
Obnovit po zavření aplikace…
Automatické obnovení
Obnovit v %@ · Začít znovu
Obnovení…
Odstraňte černé pruhy na miniaturách 4:3
Odebrat z oblíbených
Odebráno z oblíbených
Odebráno z nahraných videí
Zadní
Haptická zpětná vazba
Znovu stáhnout
Znovu zkontrolujte
Korálově červená
Reakce
Nedávné
Zkuste to znovu
Nastavení
Nastavení VPN
Resetovat
Obnovit předvolby
Resetovat předvolby?
Neočekávaná odpověď od připojovacího serveru.
Nestabilní síť
Výsledek
Upsat
Platí pro jeden fotoaparát. S oběma kamerami: maximálně 720p.
Zadání kódu
Nejprve zadejte svůj aktuální kód.
Zadejte kód o počtu %@ číslic. Bude automaticky ověřen.
Zadejte výraz nebo přejeďte na „Účty“ a prozkoumejte hvězdy, modely a kanály.
Chcete-li otevřít aplikaci, zadejte svůj kód.
Zadejte svůj kód a poté klepněte na ✓.
Zadejte znovu svá čísla %@.
Zadejte kód znovu a klepněte na ✓.
Zálohování…
Přihlaste se
Přihlaste se k účtu
Odhlaste se
Odhlásit se?
Odhlaste se z účtu
Odhlásit odběr
Znovu se připojte
Předem stažené segmenty (max. %@)
Sedm
Server: HTTP %@
Server zaneprázdněn (HTTP %@)
Relace a soubory cookie byly synchronizovány.
Relace vypršela — znovu se přihlaste v záložce Účet.
Tmavý
Zvukový řez
Zvuk mikrofonu
Zvuk mikrofonu: zapnutý
Zvuk mikrofonu: ztlumený
Video výstup není k dispozici (kamera %@).
Odčítat
Hvězdy a modely
Řídí se nastavením zařízení
VYMAZAT
Smazat tuto nahrávku?
Smazat stahování
Smazat stahování?
Smazat nahraná videa?
Smazat všechny záznamy
Smazat všechny záznamy?
Smažte všechna offline videa
Smazat všechna videa offline?
Na grafické kartě klepněte na „Stáhnout offline“ (podržením vyberte kvalitu). V Shorties: podržte střed obrazovky › „Stáhnout offline“.\n\nStažená videa lze přehrávat bez připojení.
Systém
Štítky: %@
Vyrovnávací paměť videa je vyprázdněna.
Trendy
Dnešní trendy
Otestujte kalkulačku návnady
Klepnutím na video otevřete jeho soubor.
Klepnutím čtete offline · přejetím doleva smažete · podržením zobrazíte další možnosti.
Dotykem pozastavíte
Klepnutím obnovíte
Vždy v čistém režimu
Vždy v tmavém režimu
Vše
Všechna stahování jsou během přehrávání pozastavena a poté se sama obnoví.
Vymazat vše
Vše pozastavit
Vezmi to všechno zpátky
Smazat vše
Vše
Řadit: %@
seřadit podle
Tři
Zbytek videa si stáhněte předem – ideální pro slabé připojení
Stažení HLS na tomto zařízení není možné.
Stahování zrušeno
Stahování již probíhá
Stahování bylo přerušeno – klepnutím obnovíte.
Stahování zahájeno · Účet › Offline videa
Stahování zahájeno · najděte jej v části Účet › Offline videa
Stahování smazáno
Stahování během hraní
Stáhnout… %@
Stáhnout
Stáhnout offline
Stáhnout offline (%@p)
Staženo · %@
Neplatná ověřovací adresa URL.
Neplatná přihlašovací adresa URL.
Neplatná adresa URL záložky.
Neplatná adresa URL
A
Pouze jedno stahování najednou, s nízkou prioritou, během přehrávání.
Jen jedno spojení…
Ve výchozím nastavení pouze HD videa
Pro přihlášení použijte e-mailovou adresu svého účtu (nikoli přezdívku).
Připojená VPN
Připojená VPN ✓
Přerušení VPN
VPN odpojena
VPN odpojena · k dispozici offline videa
Externí VPN
Vyžaduje se dvoufaktorová validace.
K ověření
Ověřte kód
Kódový zámek
Kódový zámek deaktivován.
Zamkněte hned
Zadejte název seznamu skladeb.
Zadejte prosím e-mailovou adresu spojenou s vaším účtem (nikoli přezdívku).
Zadejte přijatý kód.
Zadejte prosím svou e-mailovou adresu a heslo.
Vyprázdněte seznam „Uložené“.
Vymažte mezipaměť obrázků
Vymazat vyrovnávací paměť videa
Video
Video přidáno do seznamu videí
Originální video
Velká kamera pro video + náhledy
In-Pull Video
Offline video
Video není k dispozici
Video nahráno
videa
Originální videa
Profilová videa
Offline videa
Offline videa byla odstraněna.
Offline videa, nahrávky, miniatury a mezipaměť šifrované (AES-256) pomocí klíče uloženého v klíčence tohoto iPhone. Neutrální názvy souborů: při prohledávání souborů aplikace nelze nic přečíst.
Místní videa byla odstraněna.
Videa, hvězdy, modely, kanály…
Fialová
Desetinná čárka
Rychlost
Rychlost čtení
Rychlost a možnosti
Vidět
Viz soubor
Podívejte se na původní video
Zobrazit profil
Zobrazit původní videa (%@)
Zobrazit moje videa offline
Zde se zobrazí vaše uložená videa.\nPřihlaste se a vyhledejte svá oblíbená videa.
Vaše lokálně uložená videa a přístupový kód budou zachovány.
Vaše lokálně uložená videa budou zachována.
Vaše externí VPN se právě odpojila. Vaše připojení již není chráněno.
Vaše připojení opět prochází VPN.
Nejste na Wi-Fi. Přesto stáhnout?
Nejste na Wi-Fi. Video 720p často váží 150 až 300 MB. Stáhnout to přesto?
Jste offline
Jste offline – vaše stažená videa zůstanou k dispozici.
Pohledy
Ověření…
Při otevření zkontrolujte
Rychlé Wi-Fi: jednorázové stažení s nízkou prioritou. Slabé připojení, načítání mobilního telefonu nebo videa: pauza, pokračování na konci přehrávání.
Nula
zadní
výpočet zbývajícího času...
calcul'ette zkontroluje, zda je aktivní externí VPN (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN atd.). Ověření se provádí na pozadí při otevření, ještě před odemknutím; upozornění se zobrazí hned po odemknutí. Žádná zpráva, pokud je připojena VPN.
řetězy
Již
aktuálně čtení
zbývajících %@ min
zbytek %@ min %@ s
zbytek %@ s
zbytek %@ h %@
zůstat déle než jeden den
video
videa
Při každém otevření
Nejlepší
O
Podívejte se později
Selhání
Selhalo: %@
Přihlášení se nezdařilo.
Ověření kódu se nezdařilo.
Stahování se nezdařilo
Selhání průtoku
Selhalo – zkuste to znovu
Nelze zapisovat (úložný prostor?) – klepnutím obnovte.
rovná se
Smaragd
Stát
Stav VPN
Stav účtu
▶︎ %@ původních videí
▶︎ 1 originální video
🔒 Kamera a mikrofon se NIKDY nezapínají samy od sebe: pouze když se dotknete 🎥 „Film“ (před nebo během videa). Když jsou aktivní, zůstane viditelný červený odznak REC a nahrávání se automaticky zastaví, pokud ukončíte video, aplikace přejde na pozadí nebo se uzamkne. Videa zůstávají v aplikaci zašifrovaná, mimo iCloud, nikdy se neodesílají přes internet ani nepřidávají do Fotek bez vašeho souhlasu.
🔒 Soukromé: Uloženo pouze v aplikaci, zašifrováno systémem iOS, nikdy neodesílané přes internet ani nepřidané do Fotek bez vašeho souhlasu a chráněno zámkem.
Jazyk rozhraní
Jazyk
Přeložte názvy videí
Názvy videí jsou překládány přes internet (Google Translate). Zbytek rozhraní je přeložen lokálně, bez připojení.
Změnit jazyk
Použít
Aplikovaný jazyk.
francouzština
Systém (%@)
Rozhraní je přeloženo lokálně (nevyžaduje se přihlášení). Pokud je tato možnost povolena, lze přes internet překládat pouze video tituly.
Auto
Normální
Přerušení
Seznam skladeb
Playlisty
Návrhy
Verze
Nahoru
Šortky
Šortky
hvězdy
Podpořit projekt
Podpořte mě na Ko-fi
Můj GitHub
Děkuji za vaši podporu ❤️
"""#,
        "sk": #"""
\n%@ k dispozícii pre iPhone
  člen  
  🏆 Ocenený  
 (nepodporované)
 (odporúčané)
 Dotknite sa ✓ pre potvrdenie.
 · znížené údaje
 · predvolene
%@ kB/s
%@ MB
%@ MB/s
%@ k zobrazení
%@ M zobrazení
%@ MB
%@ MB/s
%@ Choďte
%@ (vyrovnávacia pamäť)
Počet odberateľov: %@
Zobrazuje sa %@
%@ zablokované · posunutím ↓ sa vrátite na 1×
%@ zablokované · 1× stlačte + posuňte ↓
%@ beta (%@)
%@ čísel
%@ spojení
%@ čaká
%@ prebieha
%@ prebieha (%@)
%@ je pozastavený
%@ záznam%@ · %@
%@ bude uvoľnený.
%@ bude uvoľnený. Definitívna akcia.
Zadané číslice: %@ z %@
%@ zamknuté · dotykom zrušíte
%@ video%@
%@ video%@ v zozname · nedotýkajte sa videí offline
%@ video%@ dostupné%@ bez pripojenia.
%@ video%@ · použité: %@
Počet videí: %@
Počet videí prehraných počas nahrávania: %@, v poradí. Klepnutím na video otvorte jeho súbor.
%@ zobrazení
%@ · %@ — Účet › Moje nahrávky
%@ · prekročený termín
%@ · posunutím ↓ uzamknite
%@ · nový pokus o %@ s
%@ · klepnutím pozastavíte
Prvok %@%@ · %@ bude uvoľnený.
%@ – dotknite sa pre pokračovanie.
%@ – zlyhalo po %@ pokusoch, dotknite sa pre pokračovanie.
%@p · udržiavať, aby ste si vybrali kvalitu
1 (zakázané)
1 GB (max.)
1 fotoaparát
100 % natívny iOS · 0 WebView
100 MB
1× · normálna rýchlosť
250 MB
2× zablokované · stlačte + posuňte ↓ pre 1×
2× · posunutím ↓ zablokujete
480p (ekonomické)
500 MB
720p: dobrý kompromis medzi kvalitou a priestorom (≈ 150–300 MB za 10 minút).
Predplatné
Prihlásený na odber %@
Predplatiteľ ✓
Predplatitelia
Vitajte
Prístup odmietnutý
Prístup k fotoaparátu bol odmietnutý. Autorizujte ho v Nastaveniach › Kalkulačka › Fotoaparát.
Zapnite alebo vypnite zvuk
Pridať
E-mailová adresa účtu
Zobraziť ukážku
Zobraziť alebo skryť heslo
Nedá sa pridať
Server odmietol pridanie.
Pridá aktuálnu snímku videa k finálnemu záznamu.
Pridať k obľúbeným
Pridať do zoznamu skladieb
Pridané medzi obľúbené
Pridané k nahraným videám
Pridané do „%@“
Pridané do zoznamu Pozrieť neskôr
Upozorniť po odomknutí, ak je VPN odpojená
Upozornite, ak sa VPN vypne
Zrušiť
Zrušiť sťahovanie
Náhľad: zobrazí sa
Náhľad: skrytý
Prehľad fotoaparátu. Dotykom zväčšíte, potiahnutím premiestnite.
Vzhľad
Po 1 minúte
Po 5 minútach
Po prerušení, chybe alebo zatvorení aplikácie sťahovanie pokračuje tam, kde bolo prerušené.
Späť
Zastavte nahrávanie
Zastavte nahrávanie kamery
Zastavte sa na konci videa
Nedá sa zostaviť
Tip: Podržaním ľavej alebo pravej strany videa prepnete na 2x a potom potiahnutím nadol uzamknete.
Minimálny počet číslic: %@.
Momentálne nie sú k dispozícii žiadne Shorties.
Žiadna aktívna sieť VPN
Žiadna aktívna externá sieť VPN (Mullvad, NordVPN, Proton…). Vaše pripojenie nie je chránené.
Vo vašom účte sa nenašli žiadne odbery.
V tejto sekcii nie je žiadny obsah.
Žiadny záznam
Žiadny záznam.
Nenašli sa žiadne streamy
Nenašli sa žiadne profily.
Žiadne výsledky videí. Skontrolujte pripojenie alebo zmeňte termín.
Nebol zistený žiadny tunel VPN · klepnutím znova skontrolujte
Žiadne internetové pripojenie. Stiahnite si videá na pozeranie offline.
Neboli prijaté žiadne údaje
Zatiaľ sa nenašli žiadne návrhy.
Momentálne nie sú k dispozícii žiadne trendy.
Žiadne video
V tomto zozname nie sú žiadne videá.
Žiadne offline videá
Žiadne offline videá.
V poslednej dobe neboli spustené žiadne videá.\nVideo sa do histórie pridá, až keď ho začnete prehrávať.
Žiadne hodnotené videá
Pre túto nahrávku nie sú hodnotené žiadne videá
Pre tento profil sa nenašli žiadne videá.
Aj v tomto videu · %@ účet%@
Automaticky (odporúča sa 720p)
Automaticky (v závislosti od pripojenia)
Povoliť Face ID/Touch ID
Povoľte pridávanie fotografií v časti Nastavenia › kalkulačka › Fotografie.
Choďte dopredu o 1 min
Posuňte sa o 10 sekúnd dopredu
Predtým
Banner „Ste offline“.
Červené pruhy, „Obnoviť“ a „Pokračovať v sledovaní“
Modrý iOS
Pre tento profil sa nenašlo tlačidlo odberu alebo token.
🎥 tlačidlo v prehrávači
Vyrovnávacia pamäť obrázka bola vymazaná.
Počítava sa zostávajúci čas…
Fotoaparát
Fotoaparát %@ nie je k dispozícii.
Fotoaparát %@ sa nenašiel.
Zadná kamera
Predná kamera
Predvolená kamera
Fotoaparát počas prehrávania
Kategória
Kategória: %@
Kategórie: %@
Tento člen je súkromný a neprijíma odbery.
Bunkový
Tento záznam bol urobený bez identifikovaného videa.
Tento iPhone momentálne nedokáže snímať oboma fotoaparátmi.
Zmeniť tému
Každé video MP4 je rozdelené na časti stiahnuté paralelne. Ak server odmietne, aplikácia sa vráti k pripojeniu sama a zníži počet, ak sa server nasýti. Vzťahuje sa na budúce sťahovanie.
Načítava sa zoznam skladieb…
Načítavajú sa vaše zoznamy skladieb…
Načítavajú sa návrhy…
Načítavajú sa trendy…
Načítava sa celý profil…
Načítava sa…
reťaze
číslo %@
Šifrovanie súborov
Vyberte kód
Päť
Jasné
Aktívny kód · %@
Aktuálny kód
Prístupový kód
Overovací kód
Nesprávny kód. Skúste to znova.
Neplatný kód.
Ako selfie
účtu
Prepojený účet: %@\nVaše miestne uložené videá sa zachovajú.
Účet bol odpojený.
účty
Dôvernosť
Potvrďte kód
Na deaktiváciu zámku potvrďte svoj aktuálny kód.
Prihláste sa pomocou svojej e-mailovej adresy a hesla účtu, aby ste našli svoje obľúbené položky, zoznamy skladieb, odbery a históriu.
Pre prístup do tejto sekcie sa prihláste.
Prihláste sa do svojho účtu na karte Účet a prihláste sa na odber služby %@.
Prihláste sa do svojho účtu a prihláste sa na odber %@.
Pripojené
Úspešne pripojené.
Pripojené · %@
Pripojenie
Prebieha pripojenie…
Nedá sa pripojiť ku kamere %@.
Pripojenie je nedostupné.\nSkontrolujte sieť a skúste to znova.
Pomalé pripojenie, sťahovanie pokračuje...
Spojenie sa stratilo
Vyžaduje sa prihlásenie
Video pripojenia
Uschovajte si prístupový kód a svoj účet
Pokračovať
Pokračujte v sledovaní
Kopírovať
Kopírovať odkaz
Farba akcentu
Predvolene stlmí zvuk pri otvorení prehrávača
Tvorca
Nedá sa vytvoriť
Vytvoriť (súkromné)
Vytvoriť (verejné)
Vytvorte si súkromný zoznam videí a pridajte doň toto video.
Dobre, ukážeme vám menej.
V tomto videu · %@ účet%@
V konečnom vykreslení: %@
Späť online
Pred stiahnutím mimo Wi-Fi požiadajte o potvrdenie
Dvaja
Dostupné offline
Dostupné offline ✓
Dostupné offline
Dostupné offline · bez VPN
Rozdeliť
Údaje %@
Mobilné dáta
Trvanie %@
Minimálne trvanie: %@ min
Minimálne trvanie
Začiatok
Začať o %@
Dešifrovanie videa.
Dešifrovanie oboch kamier.
Dešifrovanie a montáž dvoch kamier.
Dekódovanie: %@
Odpojené
Už je k dispozícii v časti Účet › Videá offline
Už je k dispozícii offline
Začína na 480p, aby sa predišlo rezom
Spustí video hneď po otvorení prehrávača
Zrušiť odber od %@
Zakázané
Vypnuté: „Film“ zostáva v ponuke (v strede podržania)
Odomknite pomocou Face ID alebo Touch ID
Odomknite aplikáciu
Jasný priebeh čítania
Vymazať zadanie
Vymazať poslednú číslicu
Zrkadlový efekt (predná kamera)
Podržané
Čaká (momentálne sa hrá)
Čaká sa na sieť – automatické obnovenie
Čaká sa na sieť…
Prebieha
V rade
Pozastavené počas prehrávania — automatické pokračovanie
Pozastavené · %@
Registrácia používateľa %@
Prebieha registrácia, %@
Záznam sa neuložil
Uložená nahrávka
Vymazané záznamy.
Uložiť
Uložiť do Fotiek
Uložiť do Fotiek?
Nahrať zvuk (mikrofón)
Uložené vo Fotkách
Zadajte 6-miestny kód odoslaný na číslo %@.
Chyba
Chyba HTTP %@
Chyba pri čítaní streamu
Chyba siete (%@)
Nedostatok úložného priestoru na filmovanie (menej ako 500 MB voľného miesta).
Nedostatok úložného priestoru – uvoľnite miesto a potom klepnutím pokračujte.
Vyžadovať kód
Nedá sa exportovať
Predchádzajúci výraz
Obľúbené
Nemožné obľúbené: %@
Obľúbené ✓
Obľúbené
Zavrieť
Formulár
Nečitateľný zašifrovaný súbor
Súbor sa nenašiel – dotykom ho znova stiahnete.
Stiahnutý súbor sa nenašiel
Drôtové
Film: %@
Tento iPhone (iPhone XS/XR alebo novší) nepodporuje filmovanie oboma fotoaparátmi súčasne.
Film počas prehrávania
Film počas prehrávania – fotoaparát sa zapne až teraz
Filtre
Po ukončení aplikácie sa obrazovka rozmaže
Umožňuje plynulejšie posúvanie v mriežkach
Videostream nie je k dispozícii.
Udržujte túto rýchlosť pre všetkých Shorties
Gestá (prehrávač a Shorties): podržte jednu stranu videa → 2×. Bez pustenia sa posuňte dole → 2× zablokované. Po zablokovaní sa opätovným podržaním nič nezmení; znovu podržte a potom posuňte nadol → späť na 1×. Podržte stred → ponuka rýchlosti. Prehrávač: dvakrát ťuknite doľava/doprava → −10 s / +10 s (kumulatívne), dvakrát ťuknite na stred → vyplňte obrazovku. Shorties: Potiahnite doľava → profil tvorcu.
HD: povolené
HD: vypnuté
HLS: žiadny prietok
Historický
Offline
Offline · nevyžaduje sa žiadne pripojenie
Offline · vaše stiahnuté videá
Osem
Neplatné ID zoznamu videí.
Neplatné poverenia.
Obraz v obraze (PiP)
Nie je možné otvoriť fotoaparát %@.
Tento profil nie je možné načítať.\nPotiahnutím nadol to skúste znova.
Nie je možné načítať Shorties.\nSkontrolujte pripojenie.
Nie je možné vytvoriť zoznam skladieb.
Nedá sa spojiť so serverom pripojenia.
Nedá sa načítať videostream. %@
Zahrňte prezreté video
Zahrnúť sledované video: %@
Inlay
Prerušené systémom iOS
Bezpečnostný token sa nenašiel na prihlasovacej stránke.
Fotoaparát sa nepodarilo spustiť.
Kamera sa zapne až po vašom výbere.
Zoznam „Registrovaní“ je už prázdny.
Žiadosť o overenie zlyhala.
Aktuálne prehrávané video sa naživo pridá do vašej nahrávky (všetko zostane v aplikácii). Platí pre nasledujúci záznam.
Video sa nepodarilo pridať.
Video sa nepodarilo pripraviť.
Video sa skopíruje do knižnice fotografií iPhone: už nebude chránené zámkom kalkulačky.
Video bolo príliš krátke alebo bola kamera prerušená.
Prehrávajte videá s vypnutým zvukom
Súbor pre toto video sa nepodarilo nájsť.
Súbor sa rozdelí na časti odovzdané súčasne (ako Prism/IDM). Rýchlejšie, keď server obmedzí každé pripojenie.
Súbor sa nepodarilo nájsť.
Režim nízkeho pripojenia (Nastavenia) vynúti 480p.
Server operáciu odmietol.
Čašník odmietol obľúbeného.
Server odmieta sťahovanie po častiach
Automatické prehrávanie
Offline prehrávanie nie je možné. %@
Nedá sa čítať
Nedá sa čítať. %@
Prehrávanie videa
Videá (%@)%@ uložené%@ lokálne v tomto zariadení budú odstránené (vaše obľúbené položky online nie sú ovplyvnené).
Obaja
Dve kamery
Duálne fotoaparáty: tento iPhone nepodporuje
Tieto dva kódy sa nezhodujú. Začnite znova.
Najlepšie hodnotené
Možnosti prehrávania a zobrazenia sa vrátia na predvolené hodnoty. Váš prístupový kód a váš účet zostanú nedotknuté.
Najsledovanejšie
Sťahovanie pokračuje ako zvyčajne.
Stiahnuté videá je možné prehrávať offline z účtu › Videá offline. Zostanú v aplikácii (neviditeľné vo Fotkách), zašifrované (AES-256) pod neutrálnymi názvami a chránené zámkom. Inteligentné sťahovanie: Pokračujú na pozadí, obnovia sa samy po prestávke alebo po zatvorení aplikácie a ponechajú prioritu videu, ktoré sledujete (len po jednom s nízkou prioritou alebo pozastavené, ak je pripojenie slabé). Viacnásobné pripojenia: každé video sa sťahuje po niekoľkých častiach naraz, aby bolo rýchlejšie.
Zadarmo
Zadarmo · %@ číslic
Zadarmo %@
Uvoľňuje pamäť RAM a vyrovnávaciu pamäť disku
Odkaz bol skopírovaný
Odkaz na odber pre tento profil nie je k dispozícii.
Odkaz na zoznam videí nie je k dispozícii.
Platnosť odkazu vypršala (HTTP %@)
Platnosť odkazu vypršala, požaduje sa nový odkaz
Prečítajte si
Čítajte od začiatku
Čítajte a filmujte
Čítajte offline
Prehrať video
Dĺžka kódu
Voľná ​​dĺžka: %@ až %@ číslic, potom klepnite na ✓. Pri otváraní sa tiež budete musieť dotknúť ✓.
Dokonca skryje obrazovku zadávania kódu pri spustení
Skryť v multitaskingu iOS
Skryť alebo zobraziť ukážku
Moje nahrávky
Moje videá offline
Pauza
Mikrofón odmietnutý: video sa nahrá bez zvuku.
Najlepšie hodnotené
Odporúčané miniatúry · nekonečné posúvanie
Režim slabého pripojenia
Zmeňte prístupový kód
Modelky
Môj účet
heslo
Vynásobte
Nič nemeňte
Deväť
Názov zoznamu skladieb
Nie
Nepripojené
Nie je podporované na tomto iPhone
Nie, iba fotoaparát
Poznámka
Minimálne hodnotenie: %@
Minimálne skóre
Nový odkaz
Nový odkaz…
Dnešné novinky
Nové
Nový zoznam skladieb
Otvára sa…
Otvorte Nastavenia
Otvorte priamo na kalkulačke
Otvorte súbor
Otvorte video súbor
Otvorte video
Otvoriť profil používateľa %@
Otvorte nastavenia iOS VPN
Stránka videa: %@.
Stránka videa je nedostupná.
Stránka videa alebo token nie sú k dispozícii.
Štandardne
Nastavenia
zdieľať
Zdieľať…
Žiadne spojenie
Žiadne internetové pripojenie
Nemám záujem
Automaticky prejsť na ďalšiu
Počas %@ videí
Počas videa (alebo tesne pred ním) klepnite na tlačidlo 🎥 a natáčajte pomocou predného fotoaparátu, zadného fotoaparátu alebo oboch. Kamera sa zapne iba vtedy, keď o to požiadate.
Počas používania aplikácie
Počas čítania
Počas „%@“
Relevantnosť
Malé pohyblivé okienko počas nahrávania
Rýchly zoznam skladieb účtu
Dlhšie
Dlhšie
Viac-menej
Najnovšie
Najsledovanejšie
Populárne
Pre teba
Percento
Súkromné
Profil @%@
Priebeh čítania bol vymazaný.
Ponúka stiahnuté videá pri strate pripojenia
Ponúkané iba na obrazovke s kódom
Ponúkané ako prvé v ponuke 🎥. Fotoaparát sa zapne len vtedy, keď klepnete na „Film“.
Chráňte otvorenie aplikácie
Predbežné stiahnutie
Predbežné stiahnutie (buffer)
Predbežné načítanie miniatúr
Predvoľby boli resetované.
Pripravujú sa spojenia…
Pripravuje sa sťahovanie…
Príprava…
Zabráňte používaniu mobilných dát
Zverejnené dňa %@
Kvalita: %@s
Kvalita: 480p (slabé pripojenie)
Kvalita: Auto
Kvalita záznamu
Kvalita Shorties
Kvalita sťahovania
Kvalita sťahovania
Preferovaná kvalita videa
Keď spustíte video, sťahovanie offline ponechá prioritu prehrávania a potom sa obnoví samostatne.
Maximálne množstvo vopred stiahnutého videa a uloženého v zariadení. Čím je väčšia, tým menej kvapiek je na pomalom pripojení.
Štyri
Obnoviť reláciu
Osviežujúce nohavice
Spomalený pohyb počas prehrávania
Na spomalenie
Poradie
Výrez čiernych pruhov v pomere 16:9
Výskum
Hľadať videá, hviezdy, kanály…
Navrhované vyhľadávania
Začnite od začiatku
Ak chcete obnoviť sťahovanie, znova sa pripojte k internetu.
Vráťte sa o 10 sekúnd späť
Vyplňte obrazovku
Premenovať
Obnoví každé video na poslednej pozícii (tlačidlo Začať odznova)
Ak chcete pokračovať
Začnite od začiatku
Pokračuj tam, kde som skončil
Obnoviť o %@
Obnoviť po zatvorení aplikácie…
Automatické obnovenie
Obnoviť o %@ · Začať znova
Obnovenie…
Odstráňte čierne pruhy na miniatúrach 4:3
Odstrániť z obľúbených
Odstránené z obľúbených
Odstránené z nahratých videí
Späť
Haptická spätná väzba
Znova stiahnuť
Znova skontrolujte
Koralovo červená
Reakcia
Nedávne
Skúste to znova
Nastavenia
Nastavenia VPN
Resetovať
Obnoviť predvoľby
Obnoviť predvoľby?
Neočakávaná odpoveď zo servera pripojenia.
Nestabilná sieť
Výsledok
Prihlásiť sa na odber
Platí pre jeden fotoaparát. S oboma kamerami: maximálne 720p.
Zadanie kódu
Najprv zadajte svoj aktuálny kód.
Zadajte kód pozostávajúci z %@ číslic. Bude automaticky overený.
Ak chcete preskúmať hviezdy, modely a kanály, zadajte výraz alebo prejdite prstom na položku Účty.
Ak chcete otvoriť aplikáciu, zadajte svoj kód.
Zadajte kód a potom klepnite na ✓.
Znova zadajte svoje čísla %@.
Zadajte kód znova a potom klepnite na ✓.
Zálohovať…
Prihláste sa
Prihláste sa do účtu
Odhláste sa
Odhlásiť sa?
Odhláste sa z účtu
Zrušte odber
Znovu sa pripojte
Vopred prevzaté segmenty (max. %@)
Sedem
Server: HTTP %@
Server je zaneprázdnený (HTTP %@)
Relácia a súbory cookie sú synchronizované.
Platnosť relácie vypršala — znova sa prihláste na karte Účet.
Tmavý
Zvukový rez
Zvuk mikrofónu
Zvuk mikrofónu: zapnutý
Zvuk mikrofónu: stlmený
Video výstup nie je k dispozícii (kamera %@).
Odčítať
Hviezdy a modely
Nasleduje nastavenie zariadenia
VYMAZAŤ
Odstrániť túto nahrávku?
Odstrániť sťahovanie
Odstrániť sťahovanie?
Odstrániť zaznamenané videá?
Vymažte všetky záznamy
Odstrániť všetky záznamy?
Odstráňte všetky offline videá
Odstrániť všetky videá offline?
Na grafickej karte klepnite na „Stiahnuť offline“ (podržaním vyberte kvalitu). V Shorties: podržte stred obrazovky › „Stiahnuť offline“.\n\nStiahnuté videá je možné prehrávať bez pripojenia.
Systém
Značky: %@
Medzipamäť videa je vyprázdnená.
Trendy
Dnešné trendy
Otestujte kalkulačku návnad
Klepnutím na video otvorte jeho súbor.
Dotknite sa pre čítanie offline · potiahnutím doľava odstránite · podržaním zobrazíte ďalšie možnosti.
Dotykom pozastavíte
Dotknite sa pre pokračovanie
Vždy v čistom režime
Vždy v tmavom režime
Všetky
Všetky sťahovanie sa počas prehrávania pozastaví a potom sa obnoví samostatne.
Vymazať všetko
Všetko pozastaviť
Vezmi to všetko späť
Vymazať všetky
Všetky
Zoradiť: %@
triediť podľa
Tri
Stiahnite si zvyšok videa vopred – ideálne pre slabé pripojenia
Sťahovanie HLS nie je na tomto zariadení možné.
Sťahovanie bolo zrušené
Sťahovanie už prebieha
Sťahovanie bolo prerušené – klepnutím obnovíte.
Sťahovanie sa začalo · Účet › Offline videá
Sťahovanie sa začalo · nájdite ho v časti Účet › Offline videá
Sťahovanie bolo odstránené
Sťahovanie počas hrania
Stiahnuť… %@
Stiahnuť
Stiahnuť offline
Stiahnuť offline (%@p)
Stiahnuté · %@
Neplatná overovacia adresa URL.
Neplatná prihlasovacia adresa URL.
Neplatná adresa URL záložky.
Neplatná adresa URL
A
Len jedno sťahovanie naraz, s nízkou prioritou, počas prehrávania.
Len jedno spojenie…
V predvolenom nastavení iba HD videá
Na prihlásenie použite e-mailovú adresu svojho účtu (nie prezývku).
Pripojená sieť VPN
Pripojená sieť VPN ✓
Rez VPN
VPN je odpojená
VPN je odpojená · k dispozícii sú offline videá
Externá VPN
Vyžaduje sa dvojfaktorové overenie.
Na overenie
Overte kód
Kódový zámok
Kódový zámok je vypnutý.
Zamknite teraz
Zadajte názov zoznamu skladieb.
Zadajte e-mailovú adresu priradenú k vášmu účtu (nie prezývku).
Zadajte prijatý kód.
Zadajte svoju e-mailovú adresu a heslo.
Vyprázdnite zoznam „Uložené“.
Vymažte vyrovnávaciu pamäť obrázkov
Vymazať vyrovnávaciu pamäť videa
Video
Video bolo pridané do zoznamu videí
Originálne video
Veľký fotoaparát s videom + náhľadmi
In-Pull Video
Offline video
Video je nedostupné
Video bolo nahrané
Videá
Originálne videá
Profilové videá
Offline videá
Offline videá boli odstránené.
Offline videá, nahrávky, miniatúry a vyrovnávacia pamäť sú šifrované (AES-256) s kľúčom uloženým v kľúčenke tohto iPhone. Neutrálne názvy súborov: pri prehľadávaní súborov aplikácie nie je nič čitateľné.
Miestne videá boli odstránené.
Videá, hviezdy, modely, kanály…
Fialová
Desatinná čiarka
Rýchlosť
Rýchlosť čítania
Rýchlosť a možnosti
Pozri
Pozrite si súbor
Pozrite si pôvodné video
Zobraziť profil
Zobraziť pôvodné videá (%@)
Pozrite si moje videá offline
Tu sa zobrazia vaše uložené videá.\nAk chcete nájsť obľúbené položky účtu, prihláste sa.
Vaše lokálne uložené videá a prístupový kód zostanú zachované.
Vaše lokálne uložené videá zostanú zachované.
Vaša externá sieť VPN sa práve odpojila. Vaše pripojenie už nie je chránené.
Vaše pripojenie opäť prechádza cez VPN.
Nie ste na Wi-Fi. Napriek tomu stiahnuť?
Nie ste na Wi-Fi. 720p video často váži 150 až 300 MB. Stiahnuť to napriek tomu?
Ste offline
Ste offline – vaše stiahnuté videá zostanú dostupné.
Zobrazenia
Overenie…
Pri otvorení skontrolujte
Rýchle Wi-Fi: jedno sťahovanie s nízkou prioritou. Slabé pripojenie, načítanie mobilného telefónu alebo videa: pozastavenie, pokračovanie na konci prehrávania.
nula
späť
výpočet zostávajúceho času...
calcul'ette skontroluje, či je aktívna externá VPN (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN atď.). Overenie sa vykonáva na pozadí pri otvorení, ešte pred odomknutím; upozornenie sa zobrazí hneď po odomknutí. Žiadna správa, ak je pripojená sieť VPN.
reťaze
Už
práve číta
zostávajúcich %@ min
zvyšok %@ min %@ s
zvyšok %@ s
zvyšok %@ h %@
zostať viac ako jeden deň
video
videá
Pri každom otvorení
Odporúčané
O
Pozrite si neskôr
Neúspech
Zlyhalo: %@
Prihlásenie zlyhalo.
Overenie kódu zlyhalo.
Sťahovanie zlyhalo
Porucha toku
Zlyhalo – skúste to znova
Nedá sa písať (úložný priestor?) — dotykom obnovte.
Rovnaký
Emerald
štátu
Stav VPN
Stav účtu
▶︎ %@ pôvodných videí
▶︎ 1 pôvodné video
🔒 Kamera a mikrofón sa NIKDY nezapínajú samé od seba: iba keď sa dotknete 🎥 „Film“ (pred alebo počas videa). Keď sú aktívne, zostane viditeľný červený odznak REC a nahrávanie sa automaticky zastaví, ak ukončíte video, aplikácia prejde do pozadia alebo sa uzamkne. Videá zostávajú v aplikácii, zašifrované, mimo iCloud, nikdy sa neodosielajú cez internet ani nepridávajú do Fotiek bez vášho súhlasu.
🔒 Súkromné: Uložené iba v aplikácii, zašifrované systémom iOS, nikdy sa neodosielajú cez internet ani nepridávajú do fotografií bez vášho súhlasu a sú chránené zámkom.
Jazyk rozhrania
Jazyk
Preložiť názvy videí
Názvy videí sa prekladajú cez internet (Google Translate). Zvyšok rozhrania je preložený lokálne, bez pripojenia.
Zmeniť jazyk
Použiť
Aplikovaný jazyk.
francúzsky
Systém (%@)
Rozhranie je preložené lokálne (nie je potrebné prihlásenie). Ak je táto možnosť povolená, cez internet možno prekladať iba videonázvy.
Auto
Normálne
Prestávka
Zoznam skladieb
zoznamy skladieb
Návrhy
Verzia
Hore
Šortky
Šortky
hviezdy
Podporiť projekt
Podporte ma na Ko-fi
Môj GitHub
Ďakujem za vašu podporu ❤️
"""#,
        "hr": #"""
\n%@ dostupno na iPhoneu
  Član  
  🏆 Nagrađeni  
 (nije podržano)
 (preporučeno)
 Dodirnite ✓ za potvrdu.
 · smanjeni podaci
 · prema zadanim postavkama
%@ KB/s
%@ MB
%@ MB/s
%@ k pregleda
%@ M pregleda
%@ MB
%@ MB/s
%@ Kreni
%@ (međuspremnik)
%@ pretplatnika
%@ prikazano
%@ blokirano · povucite ↓ za povratak na 1×
%@ blokiran · pritisnite + povucite ↓ za 1×
%@ beta (%@)
%@ brojeva
%@ veza
%@ na čekanju
%@ u tijeku
%@ u tijeku (%@)
%@ na pauzi
%@ zapis%@ · %@
%@ će biti objavljen.
%@ će biti objavljen. Definitivno djelovanje.
Uneseno je %@ od %@ znamenki
%@ zaključano · dodirnite za odustajanje
%@ video%@
%@ video%@ na popisu · ne dirajte izvanmrežne videozapise
%@ video%@ dostupan%@ bez veze.
%@ video%@ · Iskorišteno %@
%@ videozapisa
%@ videozapisa reproduciranih tijekom snimanja, redom. Dodirnite video da biste otvorili njegovu datoteku.
%@ prikaza
%@ · %@ — Račun › Moje snimke
%@ · rok prekoračen
%@ · pomaknite ↓ za zaključavanje
%@ · novi pokušaj za %@ s
%@ · dodirnite za pauziranje
%@ element%@ · %@ će biti oslobođen.
%@ — dodirnite za nastavak.
%@ — nije uspjelo nakon %@ pokušaja, dodirnite za nastavak.
%@p · održavanje za odabir kvalitete
1 (onemogućeno)
1 GB (maks.)
1 kamera
100% nativni iOS · 0 WebView
100 MB
1× · normalna brzina
250 MB
2× blokirano · pritisnite + pomaknite ↓ za 1×
2× · povucite ↓ za blokiranje
480p (ekonomična)
500 MB
720p: dobar kompromis između kvalitete i prostora (≈ 150–300 MB za 10 min).
Pretplate
Pretplaćeni ste na %@
Pretplatnik ✓
Pretplatnici
Dobrodošli
Pristup odbijen
Pristup kameri odbijen. Autorizirajte ga u Postavkama › Kalkulator › Kamera.
Uključite ili isključite zvuk
Dodati
Adresa e-pošte računa
Prikaži pregled
Prikaži ili sakrij lozinku
Nije moguće dodati
Poslužitelj je odbio dodavanje.
Dodaje trenutni video okvir konačnoj snimci.
Dodaj u favorite
Dodaj na popis za reprodukciju
Dodano u favorite
Dodano u snimljene videozapise
Dodano u “%@”
Dodano u "Gledat ću kasnije"
Upozorenje nakon otključavanja ako je VPN prekinut
Upozorenje ako se VPN prekine
Otkazati
Otkaži preuzimanje
Pregled: prikazano
Pregled: skriveno
Pregled kamere. Dodirnite za povećanje, povucite za pomicanje.
Izgled
Nakon 1 minute
Nakon 5 minuta
Nakon prekida, pogreške ili zatvaranja aplikacije, preuzimanje se nastavlja tamo gdje je stalo.
Nazad
Zaustavi snimanje
Zaustavi snimanje kamerom
Zaustavite se na kraju videa
Nije moguće sastaviti
Savjet: držite lijevu ili desnu stranu videozapisa za prebacivanje na 2x, zatim prijeđite prstom prema dolje za zaključavanje.
Najmanje %@ znamenki.
Trenutačno nema dostupnih kratkih gaćica.
Nema aktivnog VPN-a
Nema aktivnog vanjskog VPN-a (Mullvad, NordVPN, Proton…). Vaša veza nije zaštićena.
Na vašem računu nisu pronađene pretplate.
Nema sadržaja u ovom odjeljku.
Nema snimanja
Nema snimanja.
Nisu pronađeni streamovi
Nema pronađenih profila.
Nema video rezultata. Provjerite vezu ili promijenite termin.
Nije otkriven VPN tunel · dodirnite za ponovnu provjeru
Nema internetske veze. Preuzmite videozapise za gledanje izvan mreže.
Nema primljenih podataka
Još nije pronađen nijedan prijedlog.
Trenutno nema dostupnih trendova.
Nema videa
Nema videozapisa na ovom popisu za reprodukciju.
Nema izvanmrežnih videozapisa
Nema izvanmrežnih videozapisa.
Nema nedavno pokrenutih videozapisa.\nVideozapis se dodaje u povijest tek kada ga počnete reproducirati.
Nijedan videozapis nije ocijenjen
Nema videozapisa ocijenjenih za ovu snimku
Nije pronađen nijedan video za ovaj profil.
Također u ovom videu · %@ račun%@
Automatski (preporučuje se 720p)
Automatski (ovisno o vezi)
Dopusti Face ID/Touch ID
Dopustite dodavanje fotografija u Postavkama › kalkulator › Fotografije.
Idi naprijed 1 min
Pomaknite se naprijed 10 sekundi
Prije
Banner "Vi ste izvan mreže".
Crvene trake, "Nastavi" i "Nastavi gledati"
Plavi iOS
Gumb za pretplatu ili token nisu pronađeni za ovaj profil.
🎥 gumb u playeru
Predmemorija slika je izbrisana.
Izračunavanje preostalog vremena…
Fotoaparat
Kamera %@ nedostupna.
Kamera %@ nije pronađena.
Stražnja kamera
Prednja kamera
Zadana kamera
Kamera tijekom reprodukcije
Kategorija
Kategorija: %@
Kategorije: %@
Ovaj član je privatan i ne prihvaća pretplate.
Stanični
Ova snimka je napravljena bez identificiranog videa.
Ovaj iPhone trenutno ne može snimati s obje kamere.
Promjena teme
Svaki MP4 video je podijeljen na dijelove koji se preuzimaju paralelno. Ako poslužitelj odbije, aplikacija se vraća samo na vezu i smanjuje broj ako se poslužitelj zasiti. Primjenjuje se na buduća preuzimanja.
Učitavanje popisa za reprodukciju…
Učitavanje vaših popisa za reprodukciju…
Učitavanje prijedloga...
Učitavanje trendova...
Učitavanje punog profila…
učitavanje...
Lanci
Broj %@
Enkripcija datoteke
Odaberite šifru
Pet
Jasan
Aktivan kod · %@
Trenutni kod
Pristupni kod
Kontrolni kod
Neispravan kod. Pokušajte ponovno.
Neispravan kod.
Kao selfie
Račun
Povezani račun: %@\nVaši lokalno spremljeni videozapisi bit će zadržani.
Račun prekinut.
Računi
Povjerljivost
Potvrdite kod
Potvrdite svoj trenutni kod da deaktivirate zaključavanje.
Prijavite se s adresom e-pošte i lozinkom svog računa kako biste pronašli svoje favorite, popise za reprodukciju, pretplate i povijest.
Prijavite se za pristup ovom odjeljku.
Prijavite se na svoj račun na kartici Račun da biste se pretplatili na %@.
Prijavite se na svoj račun da biste se pretplatili na %@.
Povezan
Povezano uspješno.
Povezano · %@
Veza
Povezivanje u tijeku…
Nije moguće povezati se s kamerom %@.
Veza nije dostupna.\nProvjerite svoju mrežu i pokušajte ponovno.
Spora veza, preuzimanje se nastavlja…
Veza izgubljena
Potrebna prijava
Video veze
Sačuvajte svoju pristupnu šifru i svoj račun
Nastaviti
Nastavite gledati
Kopirati
Kopiraj vezu
Boja akcenta
Isključuje zvuk prema zadanim postavkama prilikom otvaranja playera
Stvoritelj
Nije moguće stvoriti
Stvori (Privatno)
Izradi (javno)
Napravite privatni popis za reprodukciju i dodajte mu ovaj videozapis.
U redu, pokazat ćemo vam manje.
U ovom videu · %@ račun%@
U konačnom prikazu: %@
Ponovno na mreži
Zatražite potvrdu prije preuzimanja izvan Wi-Fi mreže
Dva
Dostupno izvan mreže
Dostupno izvan mreže ✓
Dostupno izvan mreže
Dostupno izvan mreže · bez VPN-a
Podijeliti
Podaci %@
Mobilni podaci
Trajanje %@
Min. trajanje: %@ min
Minimalno trajanje
Početak
Početak u %@
Video dešifriranje.
Dešifriranje obje kamere.
Dešifriranje i sklapanje dvije kamere.
Dekodiranje: %@
Isključeno
Već dostupno u Account › Offline Videos
Već dostupno izvan mreže
Počinje od 480p kako bi se izbjegli rezovi
Pokreće video čim se otvori player
Otkaži pretplatu na %@
Onesposobljeno
Onemogućeno: "Film" ostaje u izborniku (zadrži središte)
Otključaj pomoću Face ID-a ili Touch ID-a
Otključajte aplikaciju
Jasan napredak u čitanju
Očistite unos
Očisti zadnju znamenku
Efekt zrcala (prednja kamera)
Na čekanju
Čeka se (trenutačno se igra)
Čeka se mreža — automatski nastavak
Čeka se mreža...
U tijeku
U redu čekanja
Pauzirano tijekom reprodukcije — automatski nastavak
Na pauzi · %@
Registracija %@
Registracija u tijeku, %@
Snimak nije spremljen
Spremljena snimka
Izbrisani zapisi.
Uštedjeti
Spremi u Fotografije
Spremiti u Fotografije?
Snimi zvuk (mikrofon)
Spremljeno u Fotografije
Unesite 6-znamenkasti kod poslan na %@.
Greška
HTTP pogreška %@
Pogreška pri čitanju streama
Mrežna pogreška (%@)
Nema dovoljno prostora za pohranu za snimanje (slobodno manje od 500 MB).
Nema dovoljno prostora za pohranu — oslobodite prostor, zatim dodirnite za nastavak.
Zahtijevaj kod
Nije moguće izvesti
Prethodni izraz
omiljena
Nemogući favorit: %@
Omiljeni ✓
Favoriti
Zatvoriti
Oblik
Nečitljiva šifrirana datoteka
Datoteka nije pronađena — dodirnite za ponovno preuzimanje.
Preuzeta datoteka nije pronađena
Ožičeno
Film: %@
Snimanje s obje kamere u isto vrijeme nije podržano na ovom iPhoneu (iPhone XS/XR ili noviji).
Snimajte dok svirate
Film tijekom reprodukcije — kamera se uključuje tek sada
Filteri
Zamućuje zaslon kada izađete iz aplikacije
Čini pomicanje kroz mreže glatkijim
Videostream nije dostupan.
Držite ovu brzinu za sve Shorties
Geste (igrač i Shorties): držite jednu stranu videa → 2×. Bez puštanja klizite prema dolje → 2× blokiran. Jednom blokirano, ponovno držanje ne mijenja ništa; ponovno zadržite pa klizite prema dolje → natrag na 1×. Držite središte → izbornik brzine. Igrač: dvaput dodirnite lijevo/desno → −10 s / +10 s (kumulativno), dvaput dodirnite središte → popunite zaslon. Shorties: Prijeđite prstom ulijevo → profil kreatora.
HD: omogućeno
HD: onemogućeno
HLS: nema protoka
Povijesni
Izvan mreže
Izvan mreže · nije potrebna veza
Offline · vaši preuzeti videozapisi
Osam
Nevažeći ID popisa za reprodukciju.
Nevažeće vjerodajnice.
Slika u slici (PiP)
Nije moguće otvoriti kameru %@.
Nije moguće učitati ovaj profil.\nPovucite prema dolje za ponovni pokušaj.
Nije moguće učitati Shorties.\nProvjerite vezu.
Nije moguće izraditi popis za reprodukciju.
Nije moguće doći do poslužitelja veze.
Nije moguće dohvatiti video stream. %@
Uključite pogledani video
Uključi pogledani videozapis: %@
Intarzija
Prekinuo iOS
Sigurnosni token nije pronađen na stranici za prijavu.
Kamera se nije uspjela pokrenuti.
Kamera se uključuje samo po vašem izboru.
Popis “Registrirani” je već prazan.
Zahtjev za autentifikaciju nije uspio.
Video koji se trenutno reproducira dodaje se uživo vašoj snimci (sve ostaje u aplikaciji). Primjenjuje se na sljedeće snimanje.
Nije moguće dodati videozapis.
Nije moguće pripremiti videozapis.
Videozapis će se kopirati u fototeku iPhonea: više neće biti zaštićen zaključavanjem kalkulatora.
Videozapis je bio prekratak ili je kamera bila u prekidu.
Reproduciraj videozapise bez zvuka
Nije moguće pronaći datoteku za ovaj video.
Datoteka je podijeljena u dijelove koji se učitavaju u isto vrijeme (kao što je Prism/IDM). Brže kada poslužitelj ograničava svaku vezu.
Datoteku nije moguće pronaći.
Način slabe veze (Postavke) forsira 480p.
Poslužitelj je odbio operaciju.
Konobar je odbio favorita.
Server odbija preuzimanje u komadima
Automatska reprodukcija
Izvanmrežna reprodukcija nije moguća. %@
Ne mogu čitati
Ne mogu čitati. %@
Video reprodukcija
%@ videozapisa%@ spremljenih%@ lokalno na ovom uređaju bit će uklonjeno (to ne utječe na vaše online favorite).
Oba
Dvije kamere
Dvostruke kamere: nije podržano na ovom iPhoneu
Dva koda se ne podudaraju. Počni ponovno.
Najbolje ocijenjeno
Opcije reprodukcije i prikaza vratit će se na zadane vrijednosti. Vaš pristupni kod i vaš račun ostat će netaknuti.
Najgledaniji
Preuzimanja se nastavljaju kao i obično.
Preuzeti videozapisi mogu se reproducirati izvanmrežno putem računa › Izvanmrežni videozapisi. Oni ostaju u aplikaciji (nevidljivi u Fotografijama), šifrirani (AES-256) pod neutralnim imenima i zaštićeni bravom. Pametna preuzimanja: nastavljaju se u pozadini, nastavljaju se samostalno nakon pauze ili ako je aplikacija zatvorena i ostavljaju prioritet videozapisu koji gledate (samo jedan po jedan s niskim prioritetom ili pauzirani ako je veza slaba). Višestruke veze: svaki se videozapis preuzima u nekoliko dijelova odjednom kako bi bio brži.
Besplatno
Besplatno · %@ znamenki
Besplatno %@
Oslobađa RAM memoriju i predmemoriju diska
Veza je kopirana
Veza za pretplatu nije dostupna za ovaj profil.
Veza popisa za reprodukciju nije dostupna.
Veza je istekla (HTTP %@)
Link je istekao, traži se novi link
čitati
Čitaj od početka
Čitajte i snimajte
Čitajte izvan mreže
Reproduciraj video
Duljina koda
Slobodna duljina: %@ do %@ znamenki, zatim dodirnite ✓. Prilikom otvaranja također ćete morati dodirnuti ✓.
Čak i skriva zaslon za unos koda pri pokretanju
Sakrij se u iOS multitaskingu
Sakrij ili prikaži pregled
Moje snimke
Moji videozapisi izvan mreže
Pauza
Mikrofon je odbijen: video će biti snimljen bez zvuka.
Najbolje ocijenjeno
Preporučene sličice · beskonačno pomicanje
Način rada slabe veze
Promjena šifre
Modeli
Moj račun
Lozinka
Pomnožiti
Ne mijenjaj ništa
Devet
Naziv popisa za reprodukciju
Ne
Nije povezano
Nije podržano na ovom iPhoneu
Ne, samo kamera
Bilješka
Min. ocjena: %@
Minimalni rezultat
Novi link
Novi link…
Današnje vijesti
Novi
Nova lista za reprodukciju
Otvor…
Otvorite postavke
Otvorite izravno na Kalkulatoru
Otvorite datoteku
Otvorite video datoteku
Otvori video
Otvorite profil korisnika %@
Otvorite iOS VPN postavke
Video stranica: %@.
Video stranica nije dostupna.
Video stranica ili token nisu dostupni.
Standardno
postavke
Udio
Udio…
Nema veze
Nema internetske veze
Ne zanima me
Automatski prijeđite na sljedeći
Tijekom %@ videozapisa
Tijekom (ili neposredno prije) videozapisa dodirnite gumb 🎥 za snimanje prednjom kamerom, stražnjom kamerom ili objema. Kamera se uključuje samo kada to zatražite.
Tijekom korištenja aplikacije
Tijekom čitanja
Tijekom “%@”
Relevantnost
Mali pomični prozor tijekom snimanja
Račun Quick Playlist
Više
Više
Više-manje
Najnoviji
Najgledaniji
Popularan
Za tebe
Postotak
Privatno
Profil od @%@
Napredak čitanja izbrisan.
Nudi vaše preuzete videozapise kada se veza izgubi
Nudi se samo na ekranu koda
U ponudi prvi u jelovniku 🎥. Kamera se uključuje samo kada dodirnete "Film".
Zaštitite otvaranje aplikacije
Prethodno preuzimanje
Prije preuzimanja (međuspremnik)
Prethodno učitavanje sličica
Postavke poništiti.
Priprema veza…
Priprema za preuzimanje...
priprema…
Spriječite korištenje mobilnih podataka
Objavljeno %@
Kvaliteta: %@str
Kvaliteta: 480p (slaba veza)
Kvaliteta: Automatski
Kvaliteta snimanja
Kvaliteta Shorties
Kvaliteta preuzimanja
Kvaliteta preuzimanja
Preferirana kvaliteta videa
Kada započnete videozapis, izvanmrežna preuzimanja napuštaju prioritet reprodukcije i nastavljaju se sama od sebe.
Maksimalna količina videozapisa preuzeta unaprijed i čuvana na uređaju. Što je veći, to je manje padova na sporoj vezi.
četiri
Osvježi sesiju
Osvježi Shorties
Usporena snimka tijekom reprodukcije
Usporiti
Rang
16:9 obrezivanje crnih traka
Istraživanje
Pretraživanje videa, zvijezda, kanala…
Predložena pretraživanja
Počni iz početka
Ponovno se povežite s internetom kako biste nastavili ovo preuzimanje.
Vrati se 10 sekundi unazad
Ispunite zaslon
Preimenovati
Nastavlja svaki video na zadnjoj poziciji (gumb Započni ispočetka)
Za nastavak
Počni iz početka
Nastavi tamo gdje sam stao
Nastavi u %@
Nastavi nakon zatvaranja aplikacije…
Automatski nastavak
Nastavi u %@ · Počni ponovno
Nastavak…
Uklonite crne trake na sličicama 4:3
Ukloni iz favorita
Uklonjeno iz favorita
Uklonjeno iz snimljenih videa
Nazad
Taktilna povratna informacija
Ponovno preuzimanje
Ponovno provjeri
Koraljno crvena
Reakcija
Nedavno
Pokušajte ponovno
postavke
VPN postavke
Resetiraj
Resetiraj postavke
Poništiti postavke?
Neočekivani odgovor poslužitelja veze.
Nestabilna mreža
Proizlaziti
Pretplatite se
Primjenjuje se na jednu kameru. S obje kamere: 720p maksimalno.
Unos koda
Prvo unesite svoj trenutni kod.
Unesite kôd od %@ znamenki. Automatski će se potvrditi.
Unesite pojam ili prijeđite prstom do "Računi" da istražite zvijezde, modele i kanale.
Unesite svoj kod za otvaranje aplikacije.
Unesite svoj kod i dodirnite ✓.
Ponovno unesite svoje %@ brojeve.
Ponovno unesite svoj kod, a zatim dodirnite ✓.
Sigurnosna kopija...
Prijavite se
Prijavite se na račun
Odjavi se
odjaviti se?
Odjavite se s računa
Odjavi pretplatu
Ponovno se spojite
Unaprijed preuzeti segmenti (maks. %@)
sedam
Poslužitelj: HTTP %@
Poslužitelj zauzet (HTTP %@)
Sesija i kolačići sinkronizirani.
Sesija je istekla — ponovno se prijavite na kartici Račun.
tamno
Zvučni rez
Zvuk mikrofona
Zvuk mikrofona: uključen
Zvuk mikrofona: isključen
Video izlaz nije dostupan (kamera %@).
Oduzeti
Zvijezde i modeli
Prati postavke uređaja
IZBRISATI
Izbrisati ovu snimku?
Izbriši preuzimanje
Izbrisati preuzimanje?
Izbrisati snimljene videozapise?
Izbriši sve zapise
Izbrisati sve zapise?
Izbriši sve izvanmrežne videozapise
Izbrisati sve videozapise izvan mreže?
Na video kartici dodirnite "Preuzmi izvan mreže" (držite za odabir kvalitete). U Shorties: držite središte zaslona › “Preuzmi izvanmrežno”.\n\nPreuzete videozapise moguće je reproducirati bez veze.
sustav
Oznake: %@
Video međuspremnik je ispražnjen.
Trendovi
Današnji trendovi
Testirajte Lure Calculator
Dodirnite video da biste otvorili njegovu datoteku.
Dodirnite za izvanmrežno čitanje · povucite lijevo za brisanje · držite za više opcija.
Dodirnite za pauzu
Dodirnite za nastavak
Uvijek u jasnom načinu rada
Uvijek u tamnom načinu rada
Sve
Sva se preuzimanja pauziraju tijekom reprodukcije, a zatim nastavljaju sama od sebe.
Obriši sve
Pauziraj sve
Uzmi sve natrag
Izbriši sve
Sve
Poredaj: %@
poredati po
Tri
Preuzmite ostatak videozapisa unaprijed — idealno za slabe veze
HLS preuzimanje nije moguće na ovom uređaju.
Preuzimanje otkazano
Preuzimanje je već u tijeku
Preuzimanje prekinuto — dodirnite za nastavak.
Preuzimanje je započelo · Račun › Izvanmrežni video zapisi
Preuzimanje je započelo · pronađite u Account › Offline videos
Preuzimanje izbrisano
Preuzimanja tijekom igranja
Preuzmi… %@
preuzimanje
Preuzmite offline
Preuzimanje izvan mreže (%@p)
Preuzeto · %@
Nevažeći URL za provjeru autentičnosti.
Nevažeći URL za prijavu.
Nevažeći URL oznake.
Nevažeći URL
A
Samo jedno preuzimanje odjednom, nizak prioritet, tijekom reprodukcije.
Samo jedna veza…
Prema zadanim postavkama samo HD videozapisi
Za prijavu upotrijebite svoju adresu e-pošte (ne nadimak).
Povezan VPN
Povezan VPN ✓
VPN rez
VPN prekinut
VPN prekinut · izvanmrežni videozapisi dostupni
Vanjski VPN
Potrebna je dvofaktorska validacija.
Za potvrdu
Potvrdite kod
Kodna brava
Zaključavanje kodom onemogućeno.
Zaključaj sada
Molimo dodijelite naslov popisu za reprodukciju.
Unesite adresu e-pošte povezanu s vašim računom (ne nadimak).
Molimo unesite primljeni kod.
Unesite svoju email adresu i lozinku.
Ispraznite popis "Spremljeno".
Očisti predmemoriju slika
Očisti video međuspremnik
Video
Video dodan na popis za reprodukciju
Izvorni video
Veliki video + kamera za sličice
In-Pull Video
Offline video
Videozapis nije dostupan
Video je prenesen
Video zapisi
Izvorni video zapisi
Videozapisi profila
Izvanmrežni videozapisi
Izvanmrežni videozapisi uklonjeni.
Izvanmrežni videozapisi, snimke, sličice i predmemorija šifrirani (AES-256) s ključem koji se čuva u privjesku za ključeve ovog iPhonea. Neutralni nazivi datoteka: ništa nije čitljivo pretraživanjem datoteka aplikacije.
Lokalni videozapisi uklonjeni.
Videi, zvijezde, modeli, kanali…
Ljubičasta
Decimalna točka
Ubrzati
Brzina čitanja
Brzina i opcije
Vidjeti
Pogledajte datoteku
Pogledajte originalni video
Pogledaj profil
Pogledajte izvorne videozapise (%@)
Pogledaj moje videozapise izvan mreže
Ovdje će se pojaviti vaši spremljeni videozapisi.\nPrijavite se da biste pronašli favorite svog računa.
Vaši lokalno spremljeni videozapisi i šifra bit će zadržani.
Vaši lokalno spremljeni videozapisi bit će sačuvani.
Vaš vanjski VPN upravo je prekinut. Vaša veza više nije zaštićena.
Vaša veza ponovno ide kroz VPN.
Niste na Wi-Fi. Svejedno preuzeti?
Niste na Wi-Fi. 720p video često teži 150 do 300 MB. Svejedno preuzeti?
Vi ste izvan mreže
Izvan mreže ste — vaši preuzeti videozapisi ostaju dostupni.
Pogledi
Provjera...
Provjerite prilikom otvaranja
Brzi Wi-Fi: jedno preuzimanje s niskim prioritetom. Slaba veza, učitavanje mobilnog ili videa: pauza, nastavak na kraju reprodukcije.
Nula
nazad
izračun preostalog vremena...
calcul'ette provjerava je li vanjski VPN aktivan (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN itd.). Provjera se vrši u pozadini pri otvaranju, čak i prije otključavanja; upozorenje se prikazuje odmah nakon otključavanja. Nema poruke ako je VPN povezan.
lanci
Već
trenutno čita
preostalih %@ min
ostatak %@ min %@ s
ostatak %@s
ostatak %@ h %@
ostati više od jednog dana
video
videa
Na svakom otvaranju
Istaknuto
Oko
Gledaj kasnije
Neuspjeh
Neuspjelo: %@
Prijava nije uspjela.
Provjera koda nije uspjela.
Preuzimanje nije uspjelo
Kvar protoka
Neuspješno — pokušajte ponovo
Nije moguće pisati (prostor za pohranu?) — dodirnite za nastavak.
Jednak
Smaragd
Stanje
VPN Status
Status računa
▶︎ %@ originalnih videozapisa
▶︎ 1 originalni video
🔒 Kamera i mikrofon NIKADA se ne uključuju sami od sebe: samo kada dodirnete 🎥 “Film” (prije ili tijekom videa). Crvena oznaka REC ostaje vidljiva dok su aktivni, a snimanje se automatski zaustavlja ako izađete iz videa, aplikacija ode u pozadinu ili se zaključa. Video zapisi ostaju u aplikaciji, šifrirani, izvan iClouda, nikad se ne šalju preko interneta niti dodaju u Fotografije bez vašeg pristanka.
🔒 Privatno: Pohranjuje se samo u aplikaciji, šifrira iOS, nikada se ne šalje preko interneta niti dodaje u Fotografije bez vašeg pristanka i zaštićeno je zaključavanjem.
Jezik sučelja
Jezik
Prevedite naslove videa
Naslovi videa prevode se putem interneta (Google Translate). Ostatak sučelja prevodi se lokalno, bez veze.
Promjena jezika
primijeniti
Primijenjeni jezik.
francuski
Sustav (%@)
Sučelje se prevodi lokalno (nije potrebna prijava). Preko interneta se mogu prevoditi samo video naslovi ako je opcija uključena.
Auto
Normalan
Pauza
Popis pjesama
Popisi pjesama
Prijedlozi
Verzija
Vrh
Kratkice
Kratkice
Zvijezde
Podrži projekt
Podrži me na Ko-fiju
Moj GitHub
Hvala na podršci ❤️
"""#,
        "ro": #"""
\n%@ disponibil pe iPhone
  Membru  
  🏆 Premiat  
 (nu este acceptat)
 (recomandat)
 Atingeți ✓ pentru a confirma.
 · date reduse
 · implicit
%@ KB/s
%@ MB
%@ MB/s
%@ k vizualizări
%@ M vizualizări
%@ MB
%@ MB/s
%@ Du-te
%@ (tampon)
%@ abonați
%@ afișat
%@ blocat · glisați ↓ pentru a reveni la 1×
%@ blocat · apăsați + glisați ↓ pentru 1×
%@ beta (%@)
%@ numere
%@ conexiuni
%@ în așteptare
%@ în curs
%@ în curs (%@)
%@ în pauză
%@ înregistrare%@ · %@
%@ va fi eliberat.
%@ va fi eliberat. Acțiune definitivă.
%@ din %@ cifre introduse
%@ blocat · atingeți pentru a anula
%@ videoclip%@
%@ videoclip%@ din listă · nu atingeți videoclipurile offline
%@ videoclip%@ disponibil%@ fără conexiune.
%@ videoclip%@ · %@ utilizat
%@ videoclipuri
%@ videoclipuri redate în timpul înregistrării, în ordine. Atingeți un videoclip pentru a-i deschide fișierul.
%@ vizualizări
%@ · %@ — Cont › Înregistrările mele
%@ · termen limită depășit
%@ · glisați ↓ pentru a bloca
%@ · încercare nouă în %@ s
%@ · atingeți pentru a întrerupe
%@ element%@ · %@ va fi eliberat.
%@ — atingeți pentru a relua.
%@ — a eșuat după %@ încercări, atingeți pentru a relua.
%@p · menţineţi pentru a alege calitatea
1 (dezactivat)
1 GB (maximum)
1 camera
100% nativ iOS · 0 WebView
100 MB
1× · viteză normală
250 MB
2× blocat · apăsați + glisați ↓ pentru 1×
2× · glisați ↓ pentru a bloca
480p (Economic)
500 MB
720p: compromis bun între calitate și spațiu (≈ 150–300 MB timp de 10 minute).
Abonamente
Abonat la %@
Abonat ✓
Abonați
Bun venit
Acces interzis
Accesul la cameră a fost interzis. Autorizați-l în Setări › Calculator › Cameră.
Porniți sau opriți sunetul
Adăuga
Adresa de e-mail a contului
Afișează previzualizarea
Afișează sau ascunde parola
Nu se poate adăuga
Adăugare refuzată de server.
Adaugă cadrul video curent la înregistrarea finală.
Adăugați la favorite
Adăugați la o listă de redare
Adăugat la favorite
Adăugat la videoclipurile înregistrate
Adăugat la „%@”
Adăugat la „Vizionați mai târziu”
Alertă după deblocare dacă VPN-ul este deconectat
Alertă dacă VPN-ul se întrerupe
Anula
Anulați descărcarea
Previzualizare: afișat
Previzualizare: ascuns
Prezentare generală a camerei. Atingeți pentru a mări, trageți pentru a muta.
Aspect
După 1 minut
După 5 minute
După o întrerupere, o eroare sau închiderea aplicației, descărcarea continuă acolo unde a rămas.
Spate
Opriți înregistrarea
Opriți înregistrarea camerei
Opriți-vă la sfârșitul videoclipului
Imposibil de asamblat
Sfat: țineți apăsată partea stângă sau dreaptă a videoclipului pentru a comuta la 2x, apoi glisați în jos pentru a bloca.
Cel puțin %@ cifre.
Nu există Shorties disponibile momentan.
Niciun VPN activ
Niciun VPN extern activ (Mullvad, NordVPN, Proton...). Conexiunea dvs. nu este protejată.
Nu s-au găsit abonamente în contul dvs.
Nu există conținut în această secțiune.
Nicio înregistrare
Nicio înregistrare.
Nu s-au găsit fluxuri
Nu s-au găsit profiluri.
Niciun rezultat video. Verificați conexiunea sau schimbați termenul.
Niciun tunel VPN detectat · atingeți pentru a verifica
Fără conexiune la internet. Descărcați videoclipuri pentru a le viziona offline.
Nu au primit date
Nu s-au găsit sugestii încă.
Nu există tendințe disponibile momentan.
Niciun videoclip
Niciun videoclip în această listă de redare.
Fără videoclipuri offline
Fără videoclipuri offline.
Niciun videoclip nu a fost lansat recent.\nUn videoclip este adăugat la istoric numai atunci când începeți să îl redați.
Niciun videoclip evaluat
Niciun videoclip nu a fost evaluat pentru această înregistrare
Nu s-au găsit videoclipuri pentru acest profil.
De asemenea, în acest videoclip · %@ cont%@
Auto (720p recomandat)
Automat (în funcție de conexiune)
Permite Face ID/Touch ID
Permiteți adăugarea de fotografii în Setări › calculator › Fotografii.
Mergeți înainte 1 min
Deplasați înainte cu 10 secunde
Înainte
Banner „Ești offline”.
Bare roșii, „Reluați” și „Continuați vizionarea”
Albastru iOS
Butonul de abonare sau simbolul nu a fost găsit pentru acest profil.
🎥 butonul din player
Cache-ul imaginii a fost golit.
Se calculează timpul rămas...
Camera foto
Camera %@ indisponibilă.
Camera %@ nu a fost găsită.
Camera spate
Cameră frontală
Cameră implicită
Camera foto în timpul redării
Categorie
Categorie: %@
Categorii: %@
Acest membru este privat și nu acceptă abonamente.
Celular
Această înregistrare a fost făcută fără videoclip identificat.
Acest iPhone nu poate filma cu ambele camere acum.
Schimbați tema
Fiecare videoclip MP4 este împărțit în bucăți descărcate în paralel. Dacă serverul refuză, aplicația revine numai la o conexiune și reduce numărul dacă serverul se saturează. Se aplică pentru descărcări viitoare.
Se încarcă lista de redare...
Se încarcă listele de redare...
Se încarcă sugestiile…
Se încarcă tendințele...
Se încarcă profilul complet...
Încărcare…
Lanţuri
Numărul %@
Criptarea fișierelor
Alegeți un cod
Cinci
Clar
Cod activ · %@
Cod curent
Cod de acces
Cod de verificare
Cod incorect. Încearcă din nou.
Cod nevalid.
Ca un selfie
Cont
Cont conectat: %@\nVideoclipurile dvs. salvate local vor fi păstrate.
Contul a fost deconectat.
Conturi
Confidențialitate
Confirmați codul
Confirmați codul actual pentru a dezactiva blocarea.
Conectați-vă cu adresa de e-mail și parola contului pentru a vă găsi favoritele, listele de redare, abonamentele și istoricul.
Conectați-vă pentru a accesa această secțiune.
Conectați-vă la contul dvs. în fila Cont pentru a vă abona la %@.
Conectați-vă la contul dvs. pentru a vă abona la %@.
Conectat
Conectat cu succes.
Conectat · %@
Conexiune
Conexiune în curs...
Nu se poate conecta la camera %@.
Conexiune indisponibilă.\nVerificați-vă rețeaua și încercați din nou.
Conexiune lentă, descărcarea continuă...
Conexiunea pierdută
Este necesară autentificarea
Conexiuni video
Păstrați codul de acces și contul dvs
Continua
Continuați să vizionați
Copie
Copiați linkul
Culoare de accent
Dezactivează sunetul în mod implicit la deschiderea playerului
Creator
Nu se poate crea
Creați (Privat)
Creați (public)
Creează o listă de redare privată și adaugă acest videoclip la el.
Bine, vă vom arăta mai puțin.
În acest videoclip · %@ cont%@
În randarea finală: %@
Înapoi online
Cereți confirmarea înainte de a descărca în afara rețelei Wi-Fi
Două
Disponibil offline
Disponibil offline ✓
Disponibil offline
Disponibil offline · fără VPN
Împărțiți
Date %@
Date mobile
Durata %@
Durată minimă: %@ min
Durata minima
Început
Începe la %@
Decriptare video.
Decriptarea ambelor camere.
Decriptarea și asamblarea celor două camere.
Decodare: %@
Deconectat
Deja disponibil în Cont › Videoclipuri offline
Deja disponibil offline
Începe de la 480p pentru a evita tăieturile
Pornește videoclipul imediat ce playerul se deschide
Dezabonați-vă de la %@
Dezactivat
Dezactivat: „Film” rămâne în meniu (ține în centru)
Deblocați cu Face ID sau Touch ID
Deblocați aplicația
Progresul clar al citirii
Ștergeți intrarea
Șterge ultima cifră
Efect de oglindă (camera frontală)
În așteptare
În așteptare (se joacă în prezent)
Se așteaptă rețea — reluare automată
În așteptarea rețelei...
În curs
La coadă
Întrerupt în timpul redării — reluare automată
În pauză · %@
Înregistrarea lui %@
Înregistrare în curs, %@
Înregistrarea nu a fost salvată
Înregistrare salvată
Înregistrări șterse.
Salva
Salvați în Fotografii
Salvați în Fotografii?
Înregistrați sunet (microfon)
Salvat în Fotografii
Introdu codul din 6 cifre trimis către %@.
Eroare
eroare HTTP %@
Eroare la citirea fluxului
Eroare de rețea (%@)
Spațiu de stocare insuficient pentru filmare (mai puțin de 500 MB liber).
Spațiu de stocare insuficient — eliberați spațiu, apoi atingeți pentru a relua.
Solicitați codul
Nu se poate exporta
Expresia anterioară
Favorit
Favorit imposibil: %@
Favorit ✓
Favorite
Aproape
Formă
Fișier criptat imposibil de citit
Fișierul nu a fost găsit - atingeți pentru a descărca din nou.
Fișierul descărcat nu a fost găsit
Cablat
Film: %@
Filmarea cu ambele camere în același timp nu este acceptată pe acest iPhone (iPhone XS/XR sau mai nou).
Filmați în timp ce jucați
Filmați în timpul redării — camera pornește doar acum
Filtre
estompează ecranul când ieși din aplicație
Face defilarea prin grile mai lină
Stream video indisponibil.
Păstrați această viteză pentru toți Shorties
Gesturi (player și Shorties): țineți o parte a videoclipului → 2×. Fără a da drumul, glisați în jos → 2× blocat. Odată blocat, menținerea din nou nu schimbă nimic; Țineți apăsat din nou, apoi glisați în jos → înapoi la 1×. Țineți apăsat centrul → meniul de viteză. Player: atingeți de două ori stânga/dreapta → −10 s / +10 s (cumulat), atingeți de două ori centrul → umpleți ecranul. Shorties: Glisați spre stânga → profilul creatorului.
HD: activat
HD: dezactivat
HLS: fără flux
Istoric
Offline
Offline · nu este necesară nicio conexiune
Offline · videoclipurile descărcate
Opt
ID playlist nevalid.
Acreditări nevalide.
Imagine în imagine (PiP)
Nu se poate deschide camera %@.
Nu se poate încărca acest profil.\nTrageți în jos pentru a încerca din nou.
Nu se pot încărca Shorties.\nVerificați-vă conexiunea.
Nu se poate crea lista de redare.
Nu se poate ajunge la serverul de conexiune.
Nu se poate prelua fluxul video. %@
Includeți videoclipul vizionat
Includeți videoclipul vizionat: %@
Mozaicar
Întrerupt de iOS
Indicatorul de securitate nu a fost găsit pe pagina de conectare.
Camera nu a pornit.
Camera se pornește numai după alegerea dvs.
Lista „Înregistrate” este deja goală.
Solicitarea de autentificare a eșuat.
Videoclipul redat în prezent este adăugat live la înregistrarea dvs. (totul rămâne în aplicație). Se aplică la următoarea înregistrare.
Videoclipul nu a putut fi adăugat.
Videoclipul nu a putut fi pregătit.
Videoclipul va fi copiat în biblioteca foto iPhone: nu va mai fi protejat de blocarea calculatorului.
Videoclipul a fost prea scurt sau camera a fost întreruptă.
Redați videoclipuri în dezactivare
Fișierul pentru acest videoclip nu a putut fi găsit.
Fișierul este împărțit în bucăți încărcate în același timp (cum ar fi Prism/IDM). Mai rapid atunci când serverul limitează fiecare conexiune.
Fișierul nu a putut fi găsit.
Modul de conexiune scăzută (Setări) forțează 480p.
Serverul a refuzat operațiunea.
Chelnerul a refuzat favoritul.
Serverul refuză descărcarea în bucăți
Redare automată
Redarea offline nu este posibilă. %@
Imposibil de citit
Imposibil de citit. %@
Redare video
%@ videoclipuri%@ salvate%@ local pe acest dispozitiv vor fi eliminate (preferatele dvs. online nu sunt afectate).
ambele
Cele două camere
Camere duble: nu sunt acceptate pe acest iPhone
Cele două coduri nu se potrivesc. Începe din nou.
Cel mai bine cotat
Opțiunile de redare și afișare vor reveni la valorile implicite. Codul dvs. de acces și contul dvs. vor rămâne intacte.
Cele mai vizionate
Descărcările continuă ca de obicei.
Videoclipurile descărcate pot fi redate offline din Cont › Videoclipuri offline. Acestea rămân în aplicație (invizibile în Fotografii), criptate (AES-256) sub nume neutre și protejate de blocare. Descărcări inteligente: continuă în fundal, se reiau singure după o pauză sau dacă aplicația este închisă și lasă prioritate videoclipului pe care îl vizionați (doar unul câte unul la prioritate scăzută sau întrerupt dacă conexiunea este slabă). Multi-conexiuni: fiecare videoclip este descărcat în mai multe bucăți simultan pentru a merge mai rapid.
Gratuit
Gratuit · %@ cifre
Gratuit %@
Eliberează memoria RAM și memoria cache pe disc
Link copiat
Linkul de abonament nu este disponibil pentru acest profil.
Link pentru lista de redare indisponibilă.
Link a expirat (HTTP %@)
Linkul a expirat, a fost solicitat un nou link
Citire
Citiți de la început
Citiți și filmați
Citiți offline
Redați videoclipul
Lungimea codului
Lungime liberă: de la %@ la %@ cifre, apoi atingeți ✓. La deschidere, va trebui să atingeți și ✓.
Chiar și ascunde ecranul de introducere a codului la lansare
Ascundeți în multitasking iOS
Ascunde sau afișează previzualizarea
Înregistrările mele
Videoclipurile mele offline
Pauză
Microfon refuzat: videoclipul va fi înregistrat fără sunet.
Cel mai bine cotat
Miniaturi recomandate · defilare infinită
Mod de conexiune slab
Schimbați codul de acces
Modele
Contul meu
Parolă
Multiplica
Nu schimba nimic
Nouă
Numele listei de redare
Nu
Nu este conectat
Nu este acceptat pe acest iPhone
Nu, doar camera
Nota
Evaluare minimă: %@
Scorul minim
Link nou
Link nou…
Știrile de azi
Nou
Playlist nou
Deschidere…
Deschide Setări
Deschideți direct pe Calculator
Deschideți fișierul
Deschideți fișierul video
Deschide videoclipul
Deschide profilul lui %@
Deschideți setările VPN iOS
Pagina video: %@.
Pagina video indisponibilă.
Pagina video sau indicativul indisponibil.
Implicit
Setări
Distribuie
Distribuie...
Nicio conexiune
Fără conexiune la internet
Nu sunt interesat
Treceți automat la următorul
În timpul %@ videoclipuri
În timpul (sau chiar înainte) unui videoclip, atingeți butonul 🎥 pentru a filma cu camera frontală, camera spate sau ambele. Camera se pornește doar când o cereți.
În timp ce utilizați aplicația
În timpul unei lecturi
În timpul „%@”
Relevanţă
Mică fereastră mobilă în timpul înregistrării
Listă de redare rapidă a contului
Mai lung
Mai lung
Mai mult sau mai puțin
Cel mai recent
Cele mai vizionate
Popular
Pentru dumneavoastră
Procent
Privat
Profilul lui @%@
Progresul citirii a fost anulat.
Oferă videoclipurile descărcate atunci când se pierde conexiunea
Oferit doar pe ecranul de cod
Oferit primul în meniu 🎥. Camera se pornește numai când atingeți „Film”.
Protejați deschiderea aplicației
Pre-descărcare
Pre-descărcare (buffer)
Preîncărcarea miniaturilor
Preferințe resetate.
Se pregătesc conexiunile...
Se pregătește descărcarea...
Pregătirea…
Preveniți utilizarea datelor mobile
Publicat pe %@
Calitate: %@p
Calitate: 480p (conexiune slabă)
Calitate: Auto
Calitatea inregistrarii
Calitatea pantalonilor scurti
Calitatea descărcărilor
Calitate descărcare
Calitate video preferată
Când începeți un videoclip, descărcările offline lasă prioritate de redare și apoi se reiau de la sine.
Cantitatea maximă de videoclipuri descărcate în avans și păstrate pe dispozitiv. Cu cât este mai mare, cu atât sunt mai puține picături pe o conexiune lentă.
Patru
Sesiune de reîmprospătare
Refresh Shorties
Mișcare lentă în timpul redării
A încetini
Rang
16:9 trunchi de bare negre
Cercetare
Căutați videoclipuri, vedete, canale...
Căutări sugerate
Începe de la început
Reconectați-vă la internet pentru a relua această descărcare.
Întoarce-te cu 10 sec
Umple ecranul
Redenumiți
Reia fiecare videoclip la ultima poziție (butonul Reîncepe)
Pentru a relua
Începe de la început
Reluați de unde am rămas
Reluați la %@
Reluați după închiderea aplicației...
Reluare automată
Reluați la %@ · Începeți din nou
Reluare…
Eliminați barele negre de pe miniaturile 4:3
Eliminați din favorite
Eliminat din favorite
Eliminat din videoclipurile înregistrate
Spate
Feedback haptic
Redescărcați
Verificați din nou
Roșu coral
Reacţie
Recent
Încearcă din nou
Setări
Setări VPN
Resetați
Resetați preferințele
Resetați preferințele?
Răspuns neașteptat de la serverul de conexiune.
Rețea instabilă
Rezultat
Abonați-vă
Se aplică unei singure camere. Cu ambele camere: 720p maxim.
Introducerea codului
Mai întâi introduceți codul dvs. actual.
Introduceți un cod de %@ cifre. Va fi validat automat.
Introduceți un termen sau glisați către „Conturi” pentru a explora vedete, modele și canale.
Introdu codul pentru a deschide aplicația.
Introdu codul, apoi atinge ✓.
Introduceți din nou numerele dvs. %@.
Introduceți codul din nou, apoi atingeți ✓.
Backup...
Log in
Conectați-vă la un cont
Deconectați-vă
Deconectați-vă?
Deconectați-vă din cont
Dezabonați-vă
Reconectați-vă
Segmente pre-descărcate (maximum %@)
Șapte
Server: HTTP %@
Server ocupat (HTTP %@)
Sesiune și cookie-uri sincronizate.
Sesiunea a expirat — conectați-vă din nou în fila Cont.
Întuneric
Sunet tăiat
Sunetul microfonului
Sunet microfon: activat
Sunet microfon: dezactivat
Ieșire video indisponibilă (camera %@).
Scădea
Vedete și modele
Urmează setarea dispozitivului
ŞTERGE
Ștergeți această înregistrare?
Șterge descărcarea
Ștergeți descărcarea?
Ștergeți videoclipurile înregistrate?
Ștergeți toate înregistrările
Ștergeți toate înregistrările?
Șterge toate videoclipurile offline
Ștergeți toate videoclipurile offline?
Pe o placă video, atingeți „Descărcați offline” (ține apăsat pentru a alege calitatea). În Shorties: țineți apăsat centrul ecranului › „Descărcați offline”.\n\nVideoclipurile descărcate pot fi redate fără conexiune.
Sistem
Etichete: %@
Bufferul video a fost golit.
Tendințe
Tendințele de astăzi
Testați Calculatorul de momeală
Atinge videoclipul pentru a-i deschide fișierul.
Atingeți pentru a citi offline · glisați spre stânga pentru a șterge · țineți apăsat pentru mai multe opțiuni.
Atingeți pentru a întrerupe
Atingeți pentru a relua
Întotdeauna în modul clar
Întotdeauna în modul întunecat
Toate
Toate descărcările sunt întrerupte în timpul redării și apoi sunt reluate de la sine.
Ștergeți totul
Întrerupeți totul
Luați totul înapoi
Ștergeți tot
Toate
Sortare: %@
filtrează după
Trei
Descărcați restul videoclipului în avans - ideal pentru conexiuni slabe
Descărcarea HLS nu este posibilă pe acest dispozitiv.
Descărcarea a fost anulată
Descărcare deja în curs
Descărcarea întreruptă — atingeți pentru a relua.
Descărcare începută · Cont › Videoclipuri offline
Descărcarea a început · găsiți-o în Cont › Videoclipuri offline
Descărcarea a fost ștearsă
Descărcări în timpul jocului
Descărcați... %@
Descărcați
Descărcați offline
Descărcați offline (%@p)
Descărcat · %@
Adresă URL de autentificare nevalidă.
Adresa URL de conectare nevalidă.
Adresa URL a marcajului este nevalidă.
Adresă URL nevalidă
O
O singură descărcare la un moment dat, cu prioritate scăzută, în timpul redării.
O singură conexiune...
Implicit numai videoclipuri HD
Utilizați adresa de e-mail a contului (nu porecla) pentru a vă conecta.
VPN conectat
VPN conectat ✓
VPN tăiat
VPN deconectat
VPN deconectat · videoclipuri offline disponibile
VPN extern
Este necesară validarea cu doi factori.
Pentru a valida
Validați codul
Blocare cu cod
Blocarea codului este dezactivată.
Blocați acum
Dați playlistului un titlu.
Vă rugăm să introduceți adresa de e-mail asociată contului dvs. (nu porecla).
Vă rugăm să introduceți codul primit.
Vă rugăm să introduceți adresa dvs. de e-mail și parola.
Goliți lista „Salvat”.
Ștergeți memoria cache a imaginilor
Ștergeți memoria tampon video
Video
Videoclip adăugat la lista de redare
Videoclip original
Cameră video mare + miniaturi
Video in-Pull
Video offline
Videoclipul nu este disponibil
Videoclip încărcat
Videoclipuri
Videoclipuri originale
Videoclipuri de profil
Videoclipuri offline
Videoclipurile offline au fost eliminate.
Videoclipuri offline, înregistrări, miniaturi și cache criptate (AES-256) cu o cheie păstrată în brelocul acestui iPhone. Nume de fișiere neutre: nimic nu poate fi citit prin căutarea în fișierele aplicației.
Videoclipurile locale au fost eliminate.
Videoclipuri, vedete, modele, canale...
Violet
Punct zecimal
Viteză
Viteza de citire
Viteză și opțiuni
Vedea
Vezi fisierul
Urmărește videoclipul original
Vezi profilul
Vizualizați videoclipurile originale (%@)
Vizualizați videoclipurile mele offline
Videoclipurile dvs. salvate vor apărea aici.\nConectați-vă pentru a găsi favoritele din cont.
Videoclipurile și parola salvate local vor fi păstrate.
Videoclipurile dvs. salvate local vor fi păstrate.
VPN-ul dvs. extern tocmai s-a deconectat. Conexiunea dvs. nu mai este protejată.
Conexiunea ta trece din nou prin VPN.
Nu ești conectat la Wi-Fi. Descărcați oricum?
Nu sunteți conectat la Wi-Fi. Un videoclip de 720p cântărește adesea între 150 și 300 MB. Descărcați-l oricum?
Ești offline
Ești offline — videoclipurile tale descărcate rămân disponibile.
Vizualizări
Verificare…
Verifica la deschidere
Wi-Fi rapid: descărcare unică cu prioritate scăzută. Conexiune slabă, încărcare celulară sau video: întrerupeți, reluați la sfârșitul redării.
Zero
spate
calculul timpului rămas...
calcul'ette verifică dacă un VPN extern este activ (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN etc.). Verificarea se face in fundal la deschidere, chiar inainte de deblocare; alerta este afișată imediat după deblocare. Niciun mesaj dacă VPN este conectat.
lanţuri
Deja
citind in prezent
rămase %@ min
rest %@ min %@ s
restul de %@ s
rest %@ h %@
stai mai mult de o zi
video
videoclipuri
La fiecare deschidere
Prezentare
Despre
Urmăriți mai târziu
Eșec
Eșuat: %@
Autentificare eșuată.
Verificarea codului a eșuat.
Descărcarea a eșuat
Defectarea fluxului
Eșuat — Încercați din nou
Nu se poate scrie (spațiu de stocare?) — atingeți pentru a relua.
Egal
Smarald
Stat
Stare VPN
Starea contului
▶︎ %@ videoclipuri originale
▶︎ 1 videoclip original
🔒 Camera și microfonul NU pornesc NICIODATĂ de la sine: doar când atingeți 🎥 „Film” (înainte sau în timpul unui videoclip). O insignă roșie REC rămâne vizibilă cât timp sunt active, iar înregistrarea se oprește automat dacă ieși din videoclip, aplicația trece în fundal sau se blochează. Videoclipurile rămân în aplicație, criptate, în afara iCloud, nu sunt trimise niciodată pe internet sau adăugate la Fotografii fără consimțământul dvs.
🔒 Privat: stocat numai în aplicație, criptat de iOS, niciodată trimis prin internet sau adăugat la Fotografii fără consimțământul dvs. și protejat de blocare.
Limbajul interfeței
Limbă
Traduceți titlurile videoclipurilor
Titlurile videoclipurilor sunt traduse prin Internet (Google Translate). Restul interfeței este tradus local, fără conexiune.
Schimbați limba
Aplicați
Limbaj aplicat.
franceză
Sistem (%@)
Interfața este tradusă local (nu este necesară autentificarea). Doar titlurile video pot fi traduse pe Internet dacă opțiunea este activată.
Auto
Normal
Pauză
Lista de redare
Liste de redare
Sugestii
Versiune
Top
Pantaloni scurți
Pantaloni scurți
Stele
Susține proiectul
Susține-mă pe Ko-fi
GitHub-ul meu
Mulțumesc pentru sprijin ❤️
"""#,
        "hu": #"""
\n%@ elérhető az iPhone-on
  Tag  
  🏆 Díjnyertes  
 (nem támogatott)
 (ajánlott)
 Érintse meg a ✓ gombot a megerősítéshez.
 · csökkentett adatok
 · alapértelmezés szerint
%@ KB/s
%@ MB
%@ MB/s
%@ k megtekintés
%@ M megtekintés
%@ MB
%@ MB/s
%@ Menjen
%@ (puffer)
%@ feliratkozó
%@ megjelenítve
%@ blokkolva · Csúsztassa a ↓ gombot az 1×-hez való visszatéréshez
%@ blokkolva · Nyomja meg a + ↓ csúsztatását 1×-hez
%@ béta (%@)
%@ szám
%@ kapcsolat
%@ vár
%@ folyamatban
%@ folyamatban (%@)
%@ szünetel
%@ rekord%@ · %@
A(z) %@ kiadásra kerül.
A(z) %@ kiadásra kerül. Határozott cselekvés.
%@/%@ számjegy megadva
%@ zárolva · érintse meg a törléshez
%@ videó%@
%@ videó%@ a listában · ne érintse meg az offline videókat
%@ videó%@ elérhető%@ kapcsolat nélkül.
%@ videó%@ · %@ felhasználva
%@ videó
%@ videó lejátszása közben, sorrendben. Koppintson egy videóra a fájl megnyitásához.
%@ megtekintés
%@ · %@ — Fiók › Saját felvételek
%@ · túllépte a határidőt
%@ · Csúsztassa a ↓ gombot a zároláshoz
%@ · új próbálkozás %@ másodperc múlva
%@ · érintse meg a szüneteltetéshez
%@ elem%@ · %@ felszabadul.
%@ – érintse meg a folytatáshoz.
%@ – sikertelen volt %@ próbálkozás után, érintse meg a folytatáshoz.
%@p · karbantartás a minőség kiválasztásához
1 (letiltva)
1 GB (max.)
1 kamera
100%-ban natív iOS · 0 WebView
100 MB
1× · normál sebesség
250 MB
2× blokkolva · Nyomja meg a + Csúsztassa a ↓ gombot 1×-hez
2× · csúsztassa a ↓-t a blokkoláshoz
480p (gazdaságos)
500 MB
720p: jó kompromisszum a minőség és a hely között (≈ 150–300 MB 10 percig).
Előfizetések
Feliratkozott a következőre: %@
Előfizető ✓
Előfizetők
Üdvözöljük
Hozzáférés megtagadva
A kamera hozzáférés megtagadva. Engedélyezze a Beállítások › Számológép › Kamera menüpontban.
Kapcsolja be vagy ki a hangot
Hozzáadás
fiók e-mail címe
Előnézet megjelenítése
Jelszó megjelenítése vagy elrejtése
Nem sikerült hozzáadni
A szerver elutasította a kiegészítést.
Hozzáadja az aktuális videókockát a végső felvételhez.
Hozzáadás a kedvencekhez
Hozzáadás lejátszási listához
Hozzáadva a kedvencekhez
Hozzáadva a rögzített videókhoz
Hozzáadva ehhez: „%@”
Hozzáadva a „Megnézendő videókhoz”
Figyelmeztetés a feloldás után, ha a VPN megszakad
Figyelmeztetés, ha a VPN megszakad
Mégse
Letöltés megszakítása
Előnézet: megjelenik
Előnézet: rejtett
Kamera áttekintése. Érintse meg a nagyításhoz, húzza a mozgatáshoz.
Megjelenés
1 perc múlva
5 perc múlva
Megszakítás, hiba vagy az alkalmazás bezárása után a letöltés ott folytatódik, ahol abbahagyta.
Vissza
Állítsa le a felvételt
Állítsa le a kamerafelvételt
Állj meg a videó végén
Nem lehet összeszerelni
Tipp: Tartsa lenyomva a videó bal vagy jobb oldalát a 2x-re váltáshoz, majd csúsztassa lefelé a rögzítéshez.
Legalább %@ számjegy.
Jelenleg nem érhetők el Shorties.
Nincs aktív VPN
Nincs aktív külső VPN (Mullvad, NordVPN, Proton…). A kapcsolat nem védett.
Nem található előfizetés a fiókjában.
Nincs tartalom ebben a szakaszban.
Nincs felvétel
Nincs felvétel.
Nem található adatfolyam
Nem találhatók profilok.
Nincs videó találat. Ellenőrizze a kapcsolatot, vagy módosítsa a kifejezést.
Nem észlelhető VPN-alagút · koppintson a kétszeri ellenőrzéshez
Nincs internet kapcsolat. Tölts le videókat offline megtekintéshez.
Nem érkezett adat
Még nem találhatók javaslatok.
Jelenleg nincsenek elérhető trendek.
Nincs videó
Nincsenek videók ebben a lejátszási listában.
Nincsenek offline videók
Nincsenek offline videók.
Nemrég nem indítottak el videókat.\nA videó csak akkor kerül az előzmények közé, amikor elkezdi játszani.
Nincs értékelt videó
Ehhez a felvételhez nincs besorolva videó
Nem találhatók videók ehhez a profilhoz.
Ebben a videóban is szerepel · %@ fiók%@
Automatikus (720p ajánlott)
Automatikus (kapcsolattól függően)
Face ID/Touch ID engedélyezése
Engedélyezze a fényképek hozzáadását a Beállítások › számológép › Fotók menüpontban.
Menjen előre 1 perccel
Lépjen előre 10 másodpercet
Előtt
„Offline vagy” szalaghirdetés
Piros sávok, „Folytatás” és „Nézés folytatása”
Kék iOS
A profilhoz nem található feliratkozási gomb vagy token.
🎥 gomb a lejátszóban
A képgyorsítótár törölve.
A hátralévő idő kiszámítása…
Kamera
A(z) %@ kamera nem érhető el.
A(z) %@ kamera nem található.
Hátsó kamera
Elülső kamera
Alapértelmezett kamera
Kamera lejátszás közben
Kategória
Kategória: %@
Kategóriák: %@
Ez a tag privát, és nem fogad el feliratkozásokat.
Sejtes
Ez a felvétel azonosított videó nélkül készült.
Ez az iPhone jelenleg nem tud mindkét kamerával fényképezni.
Téma módosítása
Minden MP4 videó párhuzamosan letöltött részekre van felosztva. Ha a szerver megtagadja, az alkalmazás önmagában visszatér a kapcsolathoz, és csökkenti a számot, ha a szerver telítődik. A jövőbeli letöltésekre vonatkozik.
Lejátszási lista betöltése…
Lejátszási listák betöltése…
Javaslatok betöltése…
Trendek betöltése…
Teljes profil betöltése…
Terhelés…
Láncok
%@. szám
Fájl titkosítás
Válasszon egy kódot
Öt
Világos
Aktív kód · %@
Aktuális kód
Hozzáférési kód
Ellenőrző kód
Helytelen kód. Próbáld újra.
Érvénytelen kód.
Mint egy szelfi
fiók
Kapcsolt fiók: %@\nA helyileg mentett videóid megmaradnak.
A fiók leválasztva.
Fiókok
Titoktartás
Erősítse meg a kódot
Erősítse meg jelenlegi kódját a zár kikapcsolásához.
Jelentkezzen be fiókja e-mail címével és jelszavával, hogy megtalálja kedvenceit, lejátszási listáit, előfizetéseit és előzményeit.
A rész eléréséhez jelentkezzen be.
Jelentkezzen be fiókjába a Fiók lapon, hogy előfizethessen a %@ szolgáltatásra.
Jelentkezzen be fiókjába a(z) %@ szolgáltatásra való feliratkozáshoz.
Csatlakozva
Sikeres csatlakozás.
Csatlakozva · %@
Kapcsolat
Csatlakozás folyamatban…
Nem lehet csatlakozni a(z) %@ kamerához.
A kapcsolat nem érhető el.\nEllenőrizze a hálózatot, és próbálja újra.
Lassú kapcsolat, a letöltés folytatódik…
Megszakadt a kapcsolat
Bejelentkezés szükséges
Videó kapcsolatok
Tartsa meg hozzáférési kódját és fiókját
Folytatás
Folytassa a figyelést
Másolat
Link másolása
Kiemelt szín
Alapértelmezés szerint elnémítja a hangot a lejátszó megnyitásakor
Teremtő
Nem lehet létrehozni
Létrehozás (privát)
Létrehozás (nyilvános)
Hozz létre egy privát lejátszási listát, és add hozzá ezt a videót.
Oké, akkor kevesebbet mutatunk.
Ebben a videóban · %@ fiók%@
A végső megjelenítésben: %@
Vissza online
A Wi-Fi-n kívüli letöltés előtt kérjen megerősítést
Két
Offline elérhető
Offline elérhető ✓
Offline elérhető
Offline elérhető · VPN nélkül
Osztani
Adatok %@
Mobil adatok
Időtartam: %@
Minimális időtartam: %@ perc
Minimális időtartam
Kezdet
Kezdés: %@
Videó dekódolás.
Mindkét kamera visszafejtése.
A két kamera dekódolása és összeszerelése.
Dekódolás: %@
Szétkapcsolt
Már elérhető a Fiók › Offline videók menüpontban
Már elérhető offline
480p-ről indul a vágások elkerülése érdekében
Elindítja a videót, amint a lejátszó megnyílik
Leiratkozás a következőről: %@
Letiltva
Letiltva: a „Film” a menüben marad (tartsa középen)
Feloldás Face ID vagy Touch ID segítségével
Oldja fel az alkalmazást
Tiszta olvasási folyamat
Belépés törlése
Az utolsó számjegy törlése
Tükörhatás (elülső kamera)
Várakozás
Várakozás (jelenleg játszik)
Várakozás a hálózatra – automatikus folytatás
Várakozás a hálózatra…
Folyamatban van
sorban
Lejátszás közben szünetel – automatikus folytatás
Szünetben · %@
%@ regisztrációja
Regisztráció folyamatban, %@
A felvétel nincs mentve
Mentett felvétel
Törölt rekordok.
Megtakarítás
Mentés a Fotók közé
Menti a Fotók közé?
Hang rögzítése (mikrofon)
Mentett a Fotók közé
Írja be a(z) %@ címre küldött hatjegyű kódot.
Hiba
HTTP-hiba %@
Hiba az adatfolyam olvasása közben
Hálózati hiba (%@)
Nincs elegendő tárhely a filmezéshez (kevesebb, mint 500 MB szabad).
Nincs elegendő tárhely – szabadítson fel helyet, majd koppintson a folytatáshoz.
Kód kérése
Nem lehet exportálni
Előző kifejezés
Kedvenc
Lehetetlen kedvenc: %@
Kedvenc ✓
Kedvencek
Közeli
Forma
Olvashatatlan titkosított fájl
A fájl nem található – érintse meg az újbóli letöltéshez.
A letöltött fájl nem található
Vezetékes
Film: %@
Ez az iPhone (iPhone XS/XR vagy újabb) nem támogatja a két kamerával egyidejű filmezést.
Filmezés játék közben
Film lejátszás közben – a fényképezőgép csak most kapcsol be
Szűrők
Elhomályosítja a képernyőt, amikor kilép az alkalmazásból
Simábbá teszi a rácsok görgetését
A videofolyam nem érhető el.
Tartsa meg ezt a sebességet minden Shorties számára
Gesztusok (játékos és rövidnadrág): tartsa meg a videó egyik oldalát → 2×. Elengedés nélkül csúsztassa le → 2× blokkolva. Ha egyszer le van tiltva, az ismételt tartás nem változtat semmit; tartsa újra, majd csúsztassa le → vissza 1×-re. Tartsa középen → sebesség menü. Lejátszó: koppintson duplán balra/jobbra → −10 s / +10 s (halmozott), koppintson duplán középen → töltse ki a képernyőt. Shorties: Csúsztasson balra → alkotói profil.
HD: engedélyezve
HD: letiltva
HLS: nincs áramlás
Történelmi
Offline
Offline · nincs szükség kapcsolatra
Offline · a letöltött videóid
Nyolc
Érvénytelen lejátszási listaazonosító.
Érvénytelen hitelesítő adatok.
Kép a képben (PiP)
A(z) %@ kamera nem nyitható meg.
Nem sikerült betölteni ezt a profilt.\nHúzza le az újbóli próbálkozáshoz.
Nem sikerült betölteni a Shorties-t.\nEllenőrizze a kapcsolatot.
Nem lehet lejátszási listát létrehozni.
Nem lehet elérni a kapcsolatkiszolgálót.
Nem sikerült lekérni a videofolyamot. %@
Tartalmazza a megtekintett videót
Tartalmazza a megtekintett videót: %@
Intarzia
Megszakította az iOS
A biztonsági token nem található a bejelentkezési oldalon.
A kamera nem indult el.
A kamera csak az Ön választása után kapcsol be.
A „Regisztrált” lista már üres.
A hitelesítési kérés meghiúsult.
Az éppen lejátszott videó élőben hozzáadódik a felvételéhez (minden az alkalmazásban marad). A következő felvételre vonatkozik.
A videót nem sikerült hozzáadni.
A videót nem sikerült elkészíteni.
A videót az iPhone fotótárába másoljuk: a továbbiakban nem védi a számológép zár.
A videó túl rövid volt, vagy a kamera megszakadt.
Videók lejátszása némítva
A videóhoz tartozó fájl nem található.
A fájl egyidejűleg feltöltött darabokra van felosztva (például Prism/IDM). Gyorsabb, ha a szerver korlátozza az egyes kapcsolatokat.
A fájl nem található.
Az alacsony csatlakozási mód (Beállítások) 480p-t kényszerít ki.
A szerver visszautasította a műveletet.
A pincér visszautasította a kedvencet.
A szerver darabonként visszautasítja a letöltést
Automatikus lejátszás
Offline lejátszás nem lehetséges. %@
Nem tud olvasni
Nem tud olvasni. %@
Videó lejátszás
Az eszközön helyileg elmentett %@ videót%@%@ eltávolítjuk (az online kedvenceket ez nem érinti).
Mindkét
A két kamera
Kettős kamera: ez az iPhone nem támogatott
A két kód nem egyezik. Kezdje újra.
Legjobbra értékelt
A lejátszási és megjelenítési beállítások visszaállnak az alapértelmezett értékekre. Hozzáférési kódja és fiókja érintetlen marad.
Legtöbbször nézett
A letöltések a szokásos módon folytatódnak.
A letöltött videók offline módon lejátszhatók a Fiók › Offline videók menüpontban. Az alkalmazásban maradnak (láthatatlanok a Fotókban), titkosítva (AES-256) semleges néven, és zárral védettek. Intelligens letöltések: A háttérben folytatódnak, szünet után vagy az alkalmazás bezárása után önállóan folytatódnak, és elsőbbséget hagynak a megtekintett videónak (egyszerre csak alacsony prioritású, vagy szünetelnek, ha gyenge a kapcsolat). Több kapcsolat: minden videót egyszerre több darabban tölt le, hogy gyorsabban menjen.
Ingyenes
Ingyenes · %@ számjegy
Ingyenes %@
Felszabadítja a RAM memóriát és a lemez gyorsítótárát
Link másolva
A profilhoz nem érhető el feliratkozási link.
A lejátszási lista linkje nem érhető el.
A link lejárt (HTTP %@)
A link lejárt, új linket kértek
Olvas
Olvassa el az elejétől
Olvasni és filmezni
Offline olvasás
Videó lejátszása
Kód hossza
Szabad hossza: %@–%@ számjegy, majd koppintson a ✓ elemre. Nyitáskor meg kell érintenie a ✓ gombot is.
Még a kódbeviteli képernyőt is elrejti indításkor
Elrejtés iOS multitaskingban
Előnézet elrejtése vagy megjelenítése
Felvételeim
Videóim offline
Szünet
Mikrofon elutasítva: a videó hang nélkül kerül rögzítésre.
Legjobbra értékelt
Ajánlott bélyegképek · végtelen görgetés
Gyenge csatlakozási mód
Jelszó módosítása
Modellek
Az én fiókom
Jelszó
Szorozni
Ne változtass semmit
Kilenc
Lejátszási lista neve
Nem
Nincs csatlakoztatva
Ez az iPhone nem támogatott
Nem, csak fényképezőgép
Jegyzet
Minimális értékelés: %@
Minimális pontszám
Új link
Új link…
Mai hír
Új
Új lejátszási lista
Nyílás…
Nyissa meg a Beállítások lehetőséget
Nyissa meg közvetlenül a Számológépen
Nyissa meg a fájlt
Nyissa meg a videofájlt
Videó megnyitása
Nyissa meg %@ profilját
Nyissa meg az iOS VPN beállításait
Videóoldal: %@.
A videó oldala nem érhető el.
A videóoldal vagy a token nem érhető el.
Alapértelmezés szerint
Beállítások elemre
Részesedés
Részesedés…
Nincs kapcsolat
Nincs internet kapcsolat
Nem érdekel
Automatikus ugrás a következőre
%@ videó alatt
Videó közben (vagy közvetlenül előtte) koppintson a 🎥 gombra, ha az elülső vagy a hátsó kamerával vagy mindkettővel szeretne filmezni. A kamera csak akkor kapcsol be, ha Ön kéri.
Az alkalmazás használata közben
Felolvasás közben
„%@” alatt
Relevancia
Kis mozgatható ablak felvétel közben
Fiók gyors lejátszási listája
Hosszabb
Hosszabb
Többé-kevésbé
Legutóbbi
Legtöbbször nézett
Népszerű
Neked
Százalék
Magán
@%@ profilja
Az olvasás folyamata törölve.
A kapcsolat megszakadása esetén felajánlja letöltött videóit
Csak a kód képernyőjén kínálják
Elsőként az étlapon 🎥. A kamera csak akkor kapcsol be, ha megérinti a „Film” gombot.
Az alkalmazás megnyitásának védelme
Előzetes letöltés
Előletöltés (puffer)
Bélyegképek előtöltése
Beállítások visszaállítása.
Kapcsolatok előkészítése…
Felkészülés a letöltésre…
Készítmény…
A mobiladat-használat megakadályozása
Közzétéve: %@
Minőség: %@p
Minőség: 480p (gyenge kapcsolat)
Minőség: Auto
Felvételi minőség
A Shorties minősége
A letöltések minősége
Letöltési minőség
Előnyben részesített videó minőség
Amikor elindít egy videót, az offline letöltések lejátszási prioritást élveznek, majd maguktól folytatódnak.
Az előre letöltött és az eszközön tárolt videó maximális mennyisége. Minél nagyobb, annál kevesebb csepp van lassú kapcsolaton.
Négy
Munkamenet frissítése
Refresh Shorties
Lassított mozgás lejátszás közben
Lassítani
Rang
16:9 arányú fekete sávok kivágása
Kutatás
Videók, sztárok, csatornák keresése…
Javasolt keresések
Kezdje elölről
A letöltés folytatásához csatlakozzon újra az internethez.
Menjen vissza 10 másodpercet
Töltse ki a képernyőt
Átnevezés
Minden videót az utolsó pozícióban folytat (Indítás újra gomb)
A folytatáshoz
Kezdje elölről
Folytasd ott, ahol abbahagytam
Folytatás itt: %@
Folytatás az alkalmazás bezárása után…
Automatikus folytatás
Folytatás ekkor: %@ · Kezdje újra
Folytatás…
Távolítsa el a fekete sávokat a 4:3 arányú miniatűrökről
Eltávolítás a kedvencek közül
Eltávolítva a kedvencek közül
Eltávolítva a rögzített videók közül
Vissza
Haptikus visszajelzés
Letöltés újra
Ellenőrizze újra
Korall vörös
Reakció
Legutóbbi
Próbáld újra
Beállítások elemre
VPN-beállítások
Reset
Beállítások visszaállítása
Visszaállítja a beállításokat?
Váratlan válasz a kapcsolatszervertől.
Instabil hálózat
Eredmény
Iratkozz fel
Egyetlen kamerára vonatkozik. Mindkét kamerával: maximum 720p.
Kódbevitel
Először adja meg jelenlegi kódját.
Adjon meg egy %@ számjegyből álló kódot. A rendszer automatikusan érvényesíti.
Sztárok, modellek és csatornák felfedezéséhez írjon be egy kifejezést, vagy csúsztassa az ujját a „Fiókok” részhez.
Írja be a kódot az alkalmazás megnyitásához.
Írja be a kódot, majd érintse meg a ✓ gombot.
Adja meg újra a(z) %@ számot.
Írja be újra a kódot, majd érintse meg a ✓ gombot.
Biztonsági mentés…
Jelentkezzen be
Jelentkezzen be egy fiókba
Jelentkezzen ki
Kijelentkezni?
Jelentkezzen ki a fiókból
Leiratkozás
Csatlakozzon újra
Előre letöltött szegmensek (max. %@)
Hét
Szerver: HTTP %@
A szerver foglalt (HTTP %@)
A munkamenet és a cookie-k szinkronizálva.
A munkamenet lejárt – jelentkezzen be újra a Fiók lapon.
Sötét
Hangvágás
Mikrofon hang
Mikrofon hang: be
Mikrofon hang: elnémítva
A videokimenet nem érhető el (kamera: %@).
Kivonás
Sztárok és modellek
Követi a készülék beállítását
TÖRÖL
Törli ezt a felvételt?
Letöltés törlése
Törli a letöltést?
Törli a rögzített videókat?
Törölje az összes rekordot
Törli az összes rekordot?
Az összes offline videó törlése
Törlöd az összes offline videót?
A videokártyán érintse meg a „Letöltés Offline” lehetőséget (lenyomva tartva válassza ki a minőséget). Shortiesben: tartsa lenyomva a képernyő közepét › „Letöltés offline módban”.\n\nA letöltött videók lejátszhatók kapcsolat nélkül.
Rendszer
Címkék: %@
A videó puffer kiürült.
Trendek
A mai trendek
Tesztelje a csalikalkulátort
Érintse meg a videót a fájl megnyitásához.
Érintse meg az offline olvasáshoz · Csúsztassa balra a törléshez · tartsa lenyomva a további lehetőségekért.
Érintse meg a szüneteltetéshez
Érintse meg a folytatáshoz
Mindig tiszta módban
Mindig sötét módban
Minden
Lejátszás közben minden letöltés szünetel, majd magától folytatódik.
Minden törlése
Mindent szüneteltet
Vidd vissza az egészet
Az összes törlése
Minden
Rendezés: %@
rendezés szerint
Három
Töltse le előre a videó többi részét – ideális gyenge kapcsolatok esetén
A HLS letöltés nem lehetséges ezen az eszközön.
Letöltés megszakítva
A letöltés már folyamatban van
A letöltés megszakadt – érintse meg a folytatáshoz.
Letöltés elindult · Fiók › Offline videók
A letöltés megkezdődött · Keresse meg a Fiók › Offline videók menüpontban
Letöltés törölve
Letöltések játék közben
Letöltés… %@
Letöltés
Letöltés offline módban
Letöltés offline (%@p)
Letöltve · %@
Érvénytelen hitelesítési URL.
Érvénytelen bejelentkezési URL.
Érvénytelen könyvjelző URL.
Érvénytelen URL
A
Egyszerre csak egy letöltés, alacsony prioritású, lejátszás közben.
Csak egy kapcsolat…
Alapértelmezés szerint csak HD videók
A bejelentkezéshez használja fiókja e-mail címét (nem becenevét).
Csatlakoztatott VPN
Csatlakoztatott VPN ✓
VPN levágás
A VPN kapcsolat megszakadt
VPN megszakadt · offline videók elérhetők
Külső VPN
Kéttényezős érvényesítés szükséges.
Az érvényesítéshez
Érvényesítse a kódot
Kódzár
Kódzár letiltva.
Zárd le most
Adj címet a lejátszási listának.
Kérjük, adja meg a fiókjához tartozó e-mail címet (ne a becenevet).
Kérjük, írja be a kapott kódot.
Kérjük, adja meg e-mail címét és jelszavát.
Ürítse ki a „Mentett” listát
Kép-gyorsítótár törlése
Videópuffer törlése
Videó
Videó hozzáadva a lejátszási listához
Eredeti videó
Nagy videó + miniatűr kamera
In-Pull Video
Offline videó
A videó nem érhető el
Videó feltöltve
Videók
Eredeti videók
Profil videók
Offline videók
Offline videók eltávolítva.
Offline videók, felvételek, bélyegképek és gyorsítótár titkosítva (AES-256) az iPhone kulcstartójában tárolt kulccsal. Semleges fájlnevek: az alkalmazásfájlokban való kereséssel semmi sem olvasható.
Helyi videók eltávolítva.
Videók, sztárok, modellek, csatornák…
Lila
Tizedespont
Sebesség
Olvasási sebesség
Sebesség és lehetőségek
Lásd
Lásd a fájlt
Nézze meg az eredeti videót
Profil megtekintése
Eredeti videók megtekintése (%@)
Videóim megtekintése offline módban
Mentett videói itt jelennek meg.\nJelentkezzen be, hogy megtalálja fiókja kedvenceit.
A helyben mentett videóid és a jelkódod megmarad.
A helyben mentett videóid megmaradnak.
A külső VPN éppen megszakadt. A kapcsolat már nem védett.
A kapcsolat ismét a VPN-en keresztül megy.
Nem csatlakozik Wi-Fi-hez. Amúgy letölteni?
Nem csatlakozik Wi-Fi-hez. Egy 720p-s videó gyakran 150-300 MB súlyú. Amúgy letölteni?
Ön offline állapotban van
Offline vagy – letöltött videóid továbbra is elérhetők maradnak.
Nézetek
Ellenőrzés…
Felbontáskor ellenőrizze
Gyors Wi-Fi: egyszeri letöltés alacsony prioritással. Gyenge kapcsolat, mobil- vagy videobetöltés: szünet, folytatás a lejátszás végén.
Nulla
vissza
hátralévő idő számítása...
A kalkulátor ellenőrzi, hogy aktív-e egy külső VPN (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN stb.). Az ellenőrzés a háttérben történik nyitáskor, még a feloldás előtt is; a figyelmeztetés közvetlenül a feloldás után jelenik meg. Nincs üzenet, ha VPN csatlakozik.
láncok
Már
jelenleg olvas
hátralévő %@ perc
maradék %@ perc %@ s
maradék %@ mp
maradék %@ h %@
maradjon több mint egy nap
videó
videókat
Minden nyitásnál
Kiemelt
Körülbelül
Nézze meg később
Hiba
Sikertelen: %@
Sikertelen bejelentkezés.
A kód ellenőrzése sikertelen.
Letöltés sikertelen
Áramlási hiba
Sikertelen – Próbálja újra
Nem lehet írni (tárhely?) – érintse meg a folytatáshoz.
Egyenlő
Smaragd
Állami
VPN állapota
Fiók állapota
▶︎ %@ eredeti videó
▶︎ 1 eredeti videó
🔒 A kamera és a mikrofon SOHA nem kapcsol be magától: csak ha megérinti a 🎥 „Film” gombot (videó előtt vagy közben). A piros FELVÉTEL jelvény látható marad, amíg aktívak, és a rögzítés automatikusan leáll, ha kilép a videóból, az alkalmazás háttérbe kerül vagy zárol. A videók az alkalmazásban maradnak titkosítva, az iCloudon kívül, soha nem küldik el az interneten, és nem adják hozzá a Fotókhoz az Ön beleegyezése nélkül.
🔒 Privát: Csak az alkalmazásban tárolva, iOS által titkosítva, soha nem küldik el az interneten, és nem adják hozzá a Fotókhoz az Ön beleegyezése nélkül, és zárral védik.
Interfész nyelve
Nyelv
Fordítsa le a videók címét
A videók címeit az interneten keresztül fordítják le (Google Fordító). A felület többi része helyben, kapcsolat nélkül van lefordítva.
Nyelv módosítása
Alkalmazni
Alkalmazott nyelv.
francia
Rendszer (%@)
A felület helyileg van lefordítva (nem szükséges bejelentkezés). Csak a videocímek fordíthatók le az interneten keresztül, ha az opció engedélyezve van.
Auto
Normál
Szünet
Lejátszási lista elemre
Lejátszási listák
Javaslatok
Változat
Top
Shorties
Shorties
Csillagok
Támogasd a projektet
Támogass a Ko-fin
GitHubom
Köszönöm a támogatásodat ❤️
"""#,
        "el": #"""
\n%@ διαθέσιμο στο iPhone
  Μέλος  
  🏆 Βραβευμένο  
 (δεν υποστηρίζεται)
 (συνιστάται)
 Αγγίξτε ✓ για επιβεβαίωση.
 · μειωμένα δεδομένα
 · από προεπιλογή
%@ KB/s
%@ MB
%@ MB/s
%@ k προβολές
%@ Μ προβολές
%@ MB
%@ MB/s
%@ Πηγαίνετε
%@ (buffer)
%@ συνδρομητές
%@ εμφανίζεται
%@ αποκλεισμένο · σύρετε ↓ για να επιστρέψετε στο 1×
%@ αποκλεισμένο · πατήστε + slide ↓ για 1×
%@ beta (%@)
%@ αριθμοί
%@ συνδέσεις
%@ σε αναμονή
%@ σε εξέλιξη
%@ σε εξέλιξη (%@)
%@ σε παύση
%@ εγγραφή%@ · %@
Το %@ θα κυκλοφορήσει.
Το %@ θα κυκλοφορήσει. Οριστική δράση.
Εισαγάγετε %@ από %@ ψηφία
%@ κλειδωμένο · αγγίξτε για ακύρωση
%@ βίντεο%@
%@ βίντεο%@ στη λίστα · μην αγγίζετε βίντεο εκτός σύνδεσης
%@ βίντεο%@ διαθέσιμο%@ χωρίς σύνδεση.
%@ βίντεο%@ · %@ χρησιμοποιείται
%@ βίντεο
%@ βίντεο παίζονται κατά την εγγραφή, με τη σειρά. Πατήστε ένα βίντεο για να ανοίξετε το αρχείο του.
%@ προβολές
%@ · %@ — Λογαριασμός › Οι εγγραφές μου
%@ · υπέρβαση της προθεσμίας
%@ · σύρετε ↓ για κλείδωμα
%@ · νέα δοκιμή σε %@ δευτ
%@ · πατήστε για παύση
%@ στοιχείο%@ · %@ θα ελευθερωθεί.
%@ — αγγίξτε για συνέχιση.
%@ — απέτυχε μετά από %@ προσπάθειες, αγγίξτε για συνέχιση.
%@p · διατηρήστε για να επιλέξετε την ποιότητα
1 (απενεργοποιημένο)
1 GB (μέγιστο)
1 κάμερα
100% εγγενές iOS · 0 WebView
100 MB
1× · κανονική ταχύτητα
250 MB
2× μπλοκαρισμένο · πατήστε + σύρετε ↓ για 1×
2× · σύρετε ↓ για αποκλεισμό
480p (Economy)
500 MB
720p: καλός συμβιβασμός μεταξύ ποιότητας και χώρου (≈ 150–300 MB για 10 λεπτά).
Συνδρομές
Εγγεγραμμένος στο %@
Συνδρομητής ✓
Συνδρομητές
Καλωσόρισμα
Δεν επιτρέπεται η πρόσβαση
Δεν επιτρέπεται η πρόσβαση στην κάμερα. Εξουσιοδοτήστε το στις Ρυθμίσεις › Αριθμομηχανή › Κάμερα.
Ενεργοποιήστε ή απενεργοποιήστε τον ήχο
Προσθέτω
Διεύθυνση email λογαριασμού
Εμφάνιση προεπισκόπησης
Εμφάνιση ή απόκρυψη κωδικού πρόσβασης
Δεν είναι δυνατή η προσθήκη
Η προσθήκη απορρίφθηκε από τον διακομιστή.
Προσθέτει το τρέχον καρέ βίντεο στην τελική εγγραφή.
Προσθήκη στα αγαπημένα
Προσθήκη σε λίστα αναπαραγωγής
Προστέθηκε στα αγαπημένα
Προστέθηκε σε εγγεγραμμένα βίντεο
Προστέθηκε στο "%@"
Προστέθηκε στο "Παρακολούθηση αργότερα"
Ειδοποίηση μετά το ξεκλείδωμα εάν το VPN είναι αποσυνδεδεμένο
Ειδοποίηση εάν διακοπεί το VPN
Ματαίωση
Ακύρωση λήψης
Προεπισκόπηση: εμφανίζεται
Προεπισκόπηση: κρυφό
Επισκόπηση κάμερας. Αγγίξτε για μεγέθυνση, σύρετε για μετακίνηση.
Εμφάνιση
Μετά από 1 λεπτό
Μετά από 5 λεπτά
Μετά από μια διακοπή, ένα σφάλμα ή το κλείσιμο της εφαρμογής, η λήψη συνεχίζεται από εκεί που σταμάτησε.
Πίσω
Διακοπή εγγραφής
Διακοπή εγγραφής κάμερας
Σταματήστε στο τέλος του βίντεο
Δεν είναι δυνατή η συναρμολόγηση
Συμβουλή: Κρατήστε πατημένο την αριστερή ή τη δεξιά πλευρά του βίντεο για εναλλαγή σε 2x και, στη συνέχεια, σύρετε προς τα κάτω για κλείδωμα.
Τουλάχιστον %@ ψηφία.
Δεν υπάρχουν διαθέσιμα Shorties αυτή τη στιγμή.
Δεν υπάρχει ενεργό VPN
Δεν υπάρχει ενεργό εξωτερικό VPN (Mullvad, NordVPN, Proton…). Η σύνδεσή σας δεν προστατεύεται.
Δεν βρέθηκαν συνδρομές στον λογαριασμό σας.
Δεν υπάρχει περιεχόμενο σε αυτήν την ενότητα.
Καμία εγγραφή
Καμία εγγραφή.
Δεν βρέθηκαν ροές
Δεν βρέθηκαν προφίλ.
Δεν υπάρχουν αποτελέσματα βίντεο. Ελέγξτε τη σύνδεση ή αλλάξτε τον όρο.
Δεν εντοπίστηκε σήραγγα VPN · πατήστε για διπλό έλεγχο
Δεν υπάρχει σύνδεση στο διαδίκτυο. Κατεβάστε βίντεο για παρακολούθηση εκτός σύνδεσης.
Δεν ελήφθησαν δεδομένα
Δεν βρέθηκαν ακόμη προτάσεις.
Δεν υπάρχουν διαθέσιμες τάσεις αυτήν τη στιγμή.
Κανένα βίντεο
Δεν υπάρχουν βίντεο σε αυτό το playlist.
Δεν υπάρχουν βίντεο εκτός σύνδεσης
Δεν υπάρχουν βίντεο εκτός σύνδεσης.
Δεν κυκλοφόρησαν πρόσφατα βίντεο.\nΈνα βίντεο προστίθεται στο ιστορικό μόνο όταν ξεκινήσετε την αναπαραγωγή του.
Δεν αξιολογήθηκαν βίντεο
Δεν αξιολογήθηκαν βίντεο για αυτήν την εγγραφή
Δεν βρέθηκαν βίντεο για αυτό το προφίλ.
Επίσης σε αυτό το βίντεο · %@ λογαριασμός%@
Αυτόματο (συνιστάται 720p)
Αυτόματο (ανάλογα με τη σύνδεση)
Να επιτρέπεται το Face ID/Touch ID
Επιτρέψτε την προσθήκη φωτογραφιών στις Ρυθμίσεις › αριθμομηχανή › Φωτογραφίες.
Προχωρήστε 1 λεπτό
Μετακινηθείτε προς τα εμπρός 10 δευτερόλεπτα
Προτού
Πανό "Είσαι εκτός σύνδεσης".
Κόκκινες γραμμές, "Συνέχιση" και "Συνέχεια παρακολούθησης"
Μπλε iOS
Το κουμπί εγγραφής ή το διακριτικό δεν βρέθηκε για αυτό το προφίλ.
🎥 κουμπί στο πρόγραμμα αναπαραγωγής
Η προσωρινή μνήμη εικόνας διαγράφηκε.
Υπολογισμός του υπολειπόμενου χρόνου…
Κάμερα
Η κάμερα %@ δεν είναι διαθέσιμη.
Η κάμερα %@ δεν βρέθηκε.
Πίσω κάμερα
Μπροστινή κάμερα
Προεπιλεγμένη κάμερα
Κάμερα κατά την αναπαραγωγή
Κατηγορία
Κατηγορία: %@
Κατηγορίες: %@
Αυτό το μέλος είναι ιδιωτικό και δεν δέχεται συνδρομές.
Κυτταρικός
Αυτή η ηχογράφηση έγινε χωρίς αναγνωρισμένο βίντεο.
Αυτό το iPhone δεν μπορεί να τραβήξει και με τις δύο κάμερες αυτήν τη στιγμή.
Αλλαγή θέματος
Κάθε βίντεο MP4 χωρίζεται σε κομμάτια που λαμβάνονται παράλληλα. Εάν ο διακομιστής αρνηθεί, η εφαρμογή επιστρέφει μόνο σε μια σύνδεση και μειώνει τον αριθμό εάν ο διακομιστής κορεστεί. Ισχύει για μελλοντικές λήψεις.
Φόρτωση της λίστας αναπαραγωγής…
Φόρτωση των λιστών αναπαραγωγής σας…
Φόρτωση προτάσεων…
Φόρτωση τάσεων…
Φόρτωση πλήρους προφίλ…
Φόρτωση…
Αλυσίδες
αριθμός %@
Κρυπτογράφηση αρχείων
Επιλέξτε έναν κωδικό
Πέντε
Σαφής
Ενεργός κωδικός · %@
Τρέχων κωδικός
Κωδικός πρόσβασης
Κωδικός επαλήθευσης
Λανθασμένος κωδικός. Προσπαθήστε ξανά.
Μη έγκυρος κωδικός.
Σαν selfie
Λογαριασμός
Συνδεδεμένος λογαριασμός: %@\nΤα τοπικά αποθηκευμένα βίντεό σας θα διατηρηθούν.
Ο λογαριασμός αποσυνδέθηκε.
Λογαριασμοί
Εμπιστευτικότητα
Επιβεβαιώστε τον κωδικό
Επιβεβαιώστε τον τρέχοντα κωδικό σας για να απενεργοποιήσετε το κλείδωμα.
Συνδεθείτε με τη διεύθυνση email του λογαριασμού σας και τον κωδικό πρόσβασης για να βρείτε τα αγαπημένα, τις λίστες αναπαραγωγής, τις συνδρομές και το ιστορικό σας.
Συνδεθείτε για πρόσβαση σε αυτήν την ενότητα.
Συνδεθείτε στον λογαριασμό σας στην καρτέλα Λογαριασμός για να εγγραφείτε στο %@.
Συνδεθείτε στον λογαριασμό σας για να εγγραφείτε στο %@.
Συνδεδεμένος
Συνδέθηκε με επιτυχία.
Συνδεδεμένος · %@
Σύνδεση
Σύνδεση σε εξέλιξη…
Δεν είναι δυνατή η σύνδεση με την κάμερα %@.
Η σύνδεση δεν είναι διαθέσιμη.\nΕλέγξτε το δίκτυό σας και δοκιμάστε ξανά.
Αργή σύνδεση, η λήψη συνεχίζεται…
Η σύνδεση χάθηκε
Απαιτείται σύνδεση
Συνδέσεις βίντεο
Διατηρήστε τον κωδικό πρόσβασης και τον λογαριασμό σας
Συνεχίζω
Συνεχίστε να παρακολουθείτε
Αντίγραφο
Αντιγραφή συνδέσμου
Χρώμα έμφασης
Σίγαση του ήχου από προεπιλογή κατά το άνοιγμα της συσκευής αναπαραγωγής
Δημιουργός
Δεν είναι δυνατή η δημιουργία
Δημιουργία (Ιδιωτικό)
Δημιουργία (Δημόσιο)
Δημιουργήστε ένα ιδιωτικό playlist και προσθέστε αυτό το βίντεο σε αυτό.
Εντάξει, θα σας δείξουμε λιγότερα.
Σε αυτό το βίντεο · %@ λογαριασμός%@
Στην τελική απόδοση: %@
Επιστροφή στο διαδίκτυο
Ζητήστε επιβεβαίωση πριν πραγματοποιήσετε λήψη εκτός Wi-Fi
Δυο
Διαθέσιμο εκτός σύνδεσης
Διαθέσιμο εκτός σύνδεσης ✓
Διαθέσιμο εκτός σύνδεσης
Διαθέσιμο εκτός σύνδεσης · ​​χωρίς VPN
Χώρισμα
Δεδομένα %@
Δεδομένα κινητής τηλεφωνίας
Διάρκεια %@
Ελάχιστη διάρκεια: %@ λεπτά
Ελάχιστη διάρκεια
Αρχή
Ξεκινήστε στις %@
Αποκρυπτογράφηση βίντεο.
Αποκρυπτογράφηση και των δύο καμερών.
Αποκρυπτογράφηση και συναρμολόγηση των δύο καμερών.
Αποκωδικοποίηση: %@
Ασύνδετος
Είναι ήδη διαθέσιμο στο Λογαριασμός › Βίντεο εκτός σύνδεσης
Είναι ήδη διαθέσιμο εκτός σύνδεσης
Ξεκινά από 480p για αποφυγή κοψίματος
Ξεκινά το βίντεο μόλις ανοίξει το πρόγραμμα αναπαραγωγής
Κατάργηση εγγραφής από %@
Ανάπηρος
Απενεργοποιημένο: Το "Film" παραμένει στο μενού (κρατήστε το κέντρο)
Ξεκλείδωμα με Face ID ή Touch ID
Ξεκλειδώστε την εφαρμογή
Σαφής πρόοδος στην ανάγνωση
Καθαρίστε την είσοδο
Διαγραφή τελευταίου ψηφίου
Εφέ καθρέφτη (μπροστινή κάμερα)
Σε αναμονή
Αναμονή (παίζεται αυτήν τη στιγμή)
Αναμονή για δίκτυο — αυτόματη συνέχιση
Αναμονή για το δίκτυο…
Σε εξέλιξη
Στην ουρά
Σε παύση κατά την αναπαραγωγή — αυτόματη συνέχιση
Σε παύση · %@
Εγγραφή του %@
Εγγραφή σε εξέλιξη, %@
Η εγγραφή δεν αποθηκεύτηκε
Αποθηκευμένη ηχογράφηση
Διαγραμμένες εγγραφές.
Εκτός
Αποθήκευση στις Φωτογραφίες
Αποθήκευση στις Φωτογραφίες;
Εγγραφή ήχου (μικρόφωνο)
Αποθηκεύτηκε στις Φωτογραφίες
Εισαγάγετε τον 6ψήφιο κωδικό που στάλθηκε στη διεύθυνση %@.
Σφάλμα
Σφάλμα HTTP %@
Σφάλμα ανάγνωσης ροής
Σφάλμα δικτύου (%@)
Ανεπαρκής αποθηκευτικός χώρος για κινηματογράφηση (λιγότερο από 500 MB δωρεάν).
Ανεπαρκής χώρος αποθήκευσης — ελευθερώστε χώρο και, στη συνέχεια, πατήστε για συνέχιση.
Απαιτείται κωδικός
Δεν είναι δυνατή η εξαγωγή
Προηγούμενη έκφραση
Ευνοούμενος
Αδύνατον αγαπημένο: %@
Αγαπημένο ✓
Αγαπημένα
Κοντά
Μορφή
Μη αναγνώσιμο κρυπτογραφημένο αρχείο
Το αρχείο δεν βρέθηκε — αγγίξτε για επανάληψη λήψης.
Το ληφθέν αρχείο δεν βρέθηκε
Ενσύρματο
Ταινία: %@
Η λήψη και με τις δύο κάμερες ταυτόχρονα δεν υποστηρίζεται σε αυτό το iPhone (iPhone XS/XR ή νεότερο).
Ταινία κατά την αναπαραγωγή
Φιλμ κατά την αναπαραγωγή — η κάμερα ενεργοποιείται μόνο τώρα
Φίλτρα
Θολώνει την οθόνη κατά την έξοδο από την εφαρμογή
Κάνει την κύλιση στα πλέγματα πιο ομαλή
Η ροή βίντεο δεν είναι διαθέσιμη.
Διατηρήστε αυτή την ταχύτητα για όλα τα Shorties
Χειρονομίες (πρόγραμμα αναπαραγωγής και Shorties): κρατήστε πατημένο τη μία πλευρά του βίντεο → 2×. Χωρίς να το αφήσετε, σύρετε προς τα κάτω → 2× μπλοκαρισμένο. Από τη στιγμή που μπλοκαριστεί, κρατώντας ξανά δεν αλλάζει τίποτα. κρατήστε ξανά και μετά σύρετε προς τα κάτω → πίσω στο 1×. Κρατήστε το κέντρο → μενού ταχύτητας. Αναπαραγωγή: διπλό πάτημα αριστερά/δεξιά → −10 s / +10 s (αθροιστικά), διπλό πάτημα στο κέντρο → γεμίστε την οθόνη. Shorties: Σύρετε προς τα αριστερά → προφίλ δημιουργού.
HD: ενεργοποιημένο
HD: απενεργοποιημένο
HLS: χωρίς ροή
Ιστορικός
Εκτός σύνδεσης
Εκτός σύνδεσης · ​​δεν απαιτείται σύνδεση
Εκτός σύνδεσης · ​​τα βίντεό σας που έχετε κατεβάσει
Οκτώ
Μη έγκυρο αναγνωριστικό λίστας αναπαραγωγής.
Μη έγκυρα διαπιστευτήρια.
Εικόνα σε εικόνα (PiP)
Δεν είναι δυνατό το άνοιγμα της κάμερας %@.
Δεν είναι δυνατή η φόρτωση αυτού του προφίλ.\nΤραβήξτε προς τα κάτω για να προσπαθήσετε ξανά.
Δεν είναι δυνατή η φόρτωση των Shorties.\nΕλέγξτε τη σύνδεσή σας.
Δεν είναι δυνατή η δημιουργία λίστας αναπαραγωγής.
Δεν είναι δυνατή η πρόσβαση στον διακομιστή σύνδεσης.
Δεν είναι δυνατή η ανάκτηση της ροής βίντεο. %@
Συμπεριλάβετε το βίντεο που παρακολουθήσατε
Συμπεριλάβετε το βίντεο που παρακολουθήσατε: %@
Ψηφιδωτό
Διακόπηκε από το iOS
Το διακριτικό ασφαλείας δεν βρέθηκε στη σελίδα σύνδεσης.
Η κάμερα απέτυχε να ξεκινήσει.
Η κάμερα ενεργοποιείται μόνο κατόπιν επιλογής σας.
Η λίστα "Εγγεγραμμένο" είναι ήδη κενή.
Το αίτημα ελέγχου ταυτότητας απέτυχε.
Το βίντεο που αναπαράγεται αυτήν τη στιγμή προστίθεται ζωντανά στην εγγραφή σας (όλα παραμένουν στην εφαρμογή). Ισχύει για την επόμενη εγγραφή.
Δεν ήταν δυνατή η προσθήκη του βίντεο.
Δεν ήταν δυνατή η προετοιμασία του βίντεο.
Το βίντεο θα αντιγραφεί στη βιβλιοθήκη φωτογραφιών του iPhone: δεν θα προστατεύεται πλέον από το κλείδωμα της αριθμομηχανής.
Το βίντεο ήταν πολύ σύντομο ή η κάμερα διακόπηκε.
Αναπαραγωγή βίντεο σε σίγαση
Δεν ήταν δυνατή η εύρεση του αρχείου για αυτό το βίντεο.
Το αρχείο χωρίζεται σε κομμάτια που μεταφορτώνονται ταυτόχρονα (όπως Prism/IDM). Ταχύτερη όταν ο διακομιστής περιορίζει κάθε σύνδεση.
Δεν ήταν δυνατή η εύρεση του αρχείου.
Η χαμηλή λειτουργία σύνδεσης (Ρυθμίσεις) επιβάλλει 480p.
Ο διακομιστής αρνήθηκε τη λειτουργία.
Ο σερβιτόρος αρνήθηκε το αγαπημένο.
Ο διακομιστής αρνείται τη λήψη σε κομμάτια
Αυτόματη αναπαραγωγή
Δεν είναι δυνατή η αναπαραγωγή εκτός σύνδεσης. %@
Δεν μπορώ να διαβάσω
Δεν μπορώ να διαβάσω. %@
Αναπαραγωγή βίντεο
%@ βίντεο%@ που είναι αποθηκευμένα%@ τοπικά σε αυτήν τη συσκευή θα καταργηθούν (τα αγαπημένα σας στο διαδίκτυο δεν επηρεάζονται).
Και οι δύο
Οι δύο κάμερες
Διπλές κάμερες: δεν υποστηρίζεται σε αυτό το iPhone
Οι δύο κωδικοί δεν ταιριάζουν. Ξεκινήστε ξανά.
Κορυφαία βαθμολογία
Οι επιλογές αναπαραγωγής και εμφάνισης θα επιστρέψουν στις προεπιλεγμένες τιμές τους. Ο κωδικός πρόσβασής σας και ο λογαριασμός σας θα παραμείνουν άθικτοι.
Οι περισσότερες προβολές
Οι λήψεις συνεχίζονται κανονικά.
Τα ληφθέντα βίντεο μπορούν να αναπαραχθούν εκτός σύνδεσης από τον Λογαριασμό › Βίντεο εκτός σύνδεσης. Παραμένουν στην εφαρμογή (αόρατα στις Φωτογραφίες), κρυπτογραφημένα (AES-256) με ουδέτερα ονόματα και προστατεύονται από την κλειδαριά. Έξυπνες λήψεις: Συνεχίζονται στο παρασκήνιο, συνεχίζονται μόνες τους μετά από ένα διάλειμμα ή εάν η εφαρμογή είναι κλειστή και αφήνουν προτεραιότητα στο βίντεο που παρακολουθείτε (μόνο ένα κάθε φορά σε χαμηλή προτεραιότητα ή διακόπτεται εάν η σύνδεση είναι αδύναμη). Πολλαπλές συνδέσεις: κάθε βίντεο γίνεται λήψη σε πολλά κομμάτια τη φορά για να πηγαίνει πιο γρήγορα.
Δωρεάν
Δωρεάν · %@ ψηφία
Δωρεάν %@
Απελευθερώνει τη μνήμη RAM και την προσωρινή μνήμη του δίσκου
Ο σύνδεσμος αντιγράφηκε
Ο σύνδεσμος εγγραφής δεν είναι διαθέσιμος για αυτό το προφίλ.
Ο σύνδεσμος της λίστας αναπαραγωγής δεν είναι διαθέσιμος.
Ο σύνδεσμος έληξε (HTTP %@)
Ο σύνδεσμος έληξε, ζητήθηκε νέος σύνδεσμος
Ανάγνωση
Διαβάστε από την αρχή
Διαβάστε και κινηματογραφήστε
Διαβάστε εκτός σύνδεσης
Αναπαραγωγή βίντεο
Μήκος κωδικού
Δωρεάν Μήκος: %@ έως %@ ψηφία και, στη συνέχεια, πατήστε ✓. Κατά το άνοιγμα, θα χρειαστεί επίσης να αγγίξετε το ✓.
Αποκρύπτει ακόμη και την οθόνη εισαγωγής κωδικού κατά την εκκίνηση
Απόκρυψη στο iOS multitasking
Απόκρυψη ή εμφάνιση προεπισκόπησης
Οι ηχογραφήσεις μου
Τα βίντεό μου εκτός σύνδεσης
Παύση
Το μικρόφωνο αρνήθηκε: το βίντεο θα εγγραφεί χωρίς ήχο.
Καλύτερη βαθμολογία
Προτεινόμενες μικρογραφίες · άπειρη κύλιση
Αδύναμη λειτουργία σύνδεσης
Αλλαγή κωδικού πρόσβασης
Μοντέλα
Ο λογαριασμός μου
Σύνθημα
Πολλαπλασιάζω
Μην αλλάξεις τίποτα
Εννέα
Όνομα λίστας αναπαραγωγής
Οχι
Δεν είναι συνδεδεμένο
Δεν υποστηρίζεται σε αυτό το iPhone
Όχι, μόνο κάμερα
Σημείωμα
Ελάχιστη βαθμολογία: %@
Ελάχιστη βαθμολογία
Νέος σύνδεσμος
Νέος σύνδεσμος…
Τα σημερινά νέα
Νέος
Νέα λίστα αναπαραγωγής
Ανοιγμα…
Ανοίξτε τις Ρυθμίσεις
Ανοίξτε απευθείας στην Αριθμομηχανή
Ανοίξτε το αρχείο
Ανοίξτε το αρχείο βίντεο
Άνοιγμα βίντεο
Ανοίξτε το προφίλ του %@
Ανοίξτε τις ρυθμίσεις VPN του iOS
Σελίδα βίντεο: %@.
Η σελίδα βίντεο δεν είναι διαθέσιμη.
Η σελίδα βίντεο ή το διακριτικό δεν είναι διαθέσιμη.
Από προεπιλογή
Ρυθμίσεις
Μερίδιο
Μερίδιο…
Καμία σύνδεση
Δεν υπάρχει σύνδεση στο διαδίκτυο
Δεν ενδιαφέρεται
Αυτόματη μετάβαση στο επόμενο
Κατά τη διάρκεια %@ βίντεο
Κατά τη διάρκεια (ή λίγο πριν) ένα βίντεο, πατήστε το κουμπί 🎥 για λήψη με την μπροστινή, την πίσω κάμερα ή και τις δύο. Η κάμερα ενεργοποιείται μόνο όταν της το ζητήσετε.
Κατά τη χρήση της εφαρμογής
Κατά τη διάρκεια μιας ανάγνωσης
κατά τη διάρκεια του "%@"
Συνάφεια
Μικρό κινητό παράθυρο κατά την εγγραφή
Γρήγορη λίστα αναπαραγωγής λογαριασμού
Μακρύτερα
Μακρύτερα
Λίγο πολύ
Το πιο πρόσφατο
Οι περισσότερες προβολές
Δημοφιλής
Για σένα
Ποσοστό
Ιδιωτικός
Προφίλ του @%@
Η πρόοδος ανάγνωσης διαγράφηκε.
Προσφέρει τα βίντεο που έχετε κατεβάσει όταν χαθεί η σύνδεση
Προσφέρεται μόνο στην οθόνη κωδικών
Προσφέρεται πρώτο στο μενού 🎥. Η κάμερα ενεργοποιείται μόνο όταν πατήσετε "Film".
Προστατέψτε το άνοιγμα της εφαρμογής
Προ-λήψη
Προ-λήψη (buffer)
Προφόρτωση μικρογραφιών
Επαναφορά προτιμήσεων.
Προετοιμασία συνδέσεων…
Προετοιμασία λήψης…
Παρασκευή…
Αποτρέψτε τη χρήση δεδομένων κινητής τηλεφωνίας
Δημοσιεύτηκε στις %@
Ποιότητα: %@σελ
Ποιότητα: 480p (αδύναμη σύνδεση)
Ποιότητα: Auto
Ποιότητα εγγραφής
Ποιότητα Σορτς
Ποιότητα λήψεων
Ποιότητα λήψης
Προτιμώμενη ποιότητα βίντεο
Όταν ξεκινάτε ένα βίντεο, οι λήψεις εκτός σύνδεσης αφήνουν την προτεραιότητα αναπαραγωγής και μετά συνεχίζονται μόνες τους.
Μέγιστος αριθμός βίντεο που έχει ληφθεί εκ των προτέρων και διατηρείται στη συσκευή. Όσο μεγαλύτερο είναι, τόσο λιγότερες σταγόνες υπάρχουν σε μια αργή σύνδεση.
Τέσσερα
Ανανέωση συνεδρίας
Refresh Shorties
Αργή κίνηση κατά την αναπαραγωγή
Να επιβραδύνει
Τάξη
Περικοπή 16:9 μαύρων ράβδων
Ερευνα
Αναζήτηση βίντεο, αστεριών, καναλιών…
Προτεινόμενες αναζητήσεις
Ξεκινήστε από την αρχή
Συνδεθείτε ξανά στο διαδίκτυο για να συνεχίσετε αυτήν τη λήψη.
Επιστροφή 10 δευτερόλεπτα
Γεμίστε την οθόνη
Μετονομάζω
Συνεχίζει κάθε βίντεο στην τελευταία θέση (κουμπί "Έναρξη από την αρχή")
Για να συνεχίσετε
Ξεκινήστε από την αρχή
Συνεχίστε από εκεί που σταμάτησα
Συνέχιση στο %@
Συνέχιση μετά το κλείσιμο της εφαρμογής…
Αυτόματη συνέχιση
Συνέχιση στις %@ · Ξεκινήστε ξανά
Επανάληψη…
Αφαιρέστε τις μαύρες γραμμές στις μικρογραφίες 4:3
Αφαίρεση από τα αγαπημένα
Καταργήθηκε από τα αγαπημένα
Καταργήθηκε από τα εγγεγραμμένα βίντεο
Πίσω
Απτική ανατροφοδότηση
Επανάληψη λήψης
Επανέλεγχος
Κοραλί κόκκινο
Αντίδραση
Πρόσφατος
Προσπαθήστε ξανά
Ρυθμίσεις
Ρυθμίσεις VPN
Επαναφορά
Επαναφορά προτιμήσεων
Επαναφορά προτιμήσεων;
Απροσδόκητη απόκριση από τον διακομιστή σύνδεσης.
Ασταθές δίκτυο
Αποτέλεσμα
Συνεισφέρω
Ισχύει για μία μόνο κάμερα. Και με τις δύο κάμερες: 720p μέγιστο.
Καταχώρηση κωδικού
Εισαγάγετε πρώτα τον τρέχοντα κωδικό σας.
Εισαγάγετε έναν κωδικό %@ ψηφίων. Θα επικυρωθεί αυτόματα.
Εισαγάγετε έναν όρο ή σύρετε στο "Λογαριασμοί" για να εξερευνήσετε αστέρια, μοντέλα και κανάλια.
Εισαγάγετε τον κωδικό σας για να ανοίξετε την εφαρμογή.
Εισαγάγετε τον κωδικό σας και, στη συνέχεια, πατήστε ✓.
Εισαγάγετε ξανά τους αριθμούς %@.
Εισαγάγετε ξανά τον κωδικό σας και, στη συνέχεια, πατήστε ✓.
Εφεδρικός…
Συνδεθείτε
Συνδεθείτε σε έναν λογαριασμό
Αποσυνδεθείτε
Αποσύνδεση;
Αποσύνδεση από λογαριασμό
Απεγγραφή
Επανασυνδέστε
Προ-ληφθέντα τμήματα (μέγ. %@)
Επτά
Διακομιστής: HTTP %@
Ο διακομιστής είναι απασχολημένος (HTTP %@)
Η περίοδος λειτουργίας και τα cookie συγχρονίστηκαν.
Η περίοδος λειτουργίας έληξε — συνδεθείτε ξανά στην καρτέλα Λογαριασμός.
Σκοτάδι
Αποκοπή ήχου
Ήχος μικροφώνου
Ήχος μικροφώνου: ενεργοποιημένο
Ήχος μικροφώνου: σίγαση
Η έξοδος βίντεο δεν είναι διαθέσιμη (κάμερα %@).
Αφαιρώ
Αστέρια και μοντέλα
Ακολουθεί τη ρύθμιση της συσκευής
ΔΙΑΓΡΑΦΩ
Διαγραφή αυτής της εγγραφής;
Διαγραφή λήψης
Διαγραφή λήψης;
Διαγραφή εγγεγραμμένων βίντεο;
Διαγραφή όλων των εγγραφών
Διαγραφή όλων των εγγραφών;
Διαγράψτε όλα τα βίντεο εκτός σύνδεσης
Διαγραφή όλων των βίντεο εκτός σύνδεσης;
Σε μια κάρτα βίντεο, πατήστε "Λήψη εκτός σύνδεσης" (κρατήστε πατημένο για να επιλέξετε ποιότητα). Στο Shorties: κρατήστε πατημένο το κέντρο της οθόνης › "Λήψη εκτός σύνδεσης".\n\nΤα ληφθέντα βίντεο μπορούν να αναπαραχθούν χωρίς σύνδεση.
Σύστημα
Ετικέτες: %@
Η προσωρινή μνήμη βίντεο αδειάστηκε.
Τάσεις
Οι τάσεις του σήμερα
Δοκιμάστε τον Υπολογιστή Lure
Αγγίξτε το βίντεο για να ανοίξετε το αρχείο του.
Αγγίξτε για ανάγνωση εκτός σύνδεσης · ​​σύρετε προς τα αριστερά για διαγραφή · κρατήστε πατημένο για περισσότερες επιλογές.
Αγγίξτε για παύση
Αγγίξτε για συνέχιση
Πάντα σε καθαρή λειτουργία
Πάντα σε σκοτεινή λειτουργία
Ολοι
Όλες οι λήψεις διακόπτονται κατά τη διάρκεια της αναπαραγωγής και μετά συνεχίζονται μόνες τους.
Καθαρίστε όλα
Παύση όλων
Πάρτε τα όλα πίσω
Διαγραφή όλων
Ολοι
Ταξινόμηση: %@
ταξινόμηση κατά
Τρία
Κατεβάστε το υπόλοιπο βίντεο εκ των προτέρων — ιδανικό για αδύναμες συνδέσεις
Δεν είναι δυνατή η λήψη HLS σε αυτήν τη συσκευή.
Η λήψη ακυρώθηκε
Η λήψη βρίσκεται ήδη σε εξέλιξη
Η λήψη διακόπηκε — πατήστε για συνέχιση.
Η λήψη ξεκίνησε · Λογαριασμός › Βίντεο εκτός σύνδεσης
Η λήψη ξεκίνησε · βρείτε το στο Λογαριασμός › Βίντεο εκτός σύνδεσης
Η λήψη διαγράφηκε
Λήψεις κατά την αναπαραγωγή
Λήψη… %@
Λήψη
Λήψη εκτός σύνδεσης
Λήψη εκτός σύνδεσης (%@p)
Λήψη · %@
Μη έγκυρη διεύθυνση URL ελέγχου ταυτότητας.
Μη έγκυρη διεύθυνση URL σύνδεσης.
Μη έγκυρη διεύθυνση URL σελιδοδείκτη.
Μη έγκυρη διεύθυνση URL
ΕΝΑ
Μόνο μία λήψη κάθε φορά, χαμηλής προτεραιότητας, κατά την αναπαραγωγή.
Μία μόνο σύνδεση…
Μόνο βίντεο HD από προεπιλογή
Χρησιμοποιήστε τη διεύθυνση email του λογαριασμού σας (όχι το ψευδώνυμο) για να συνδεθείτε.
Συνδεδεμένο VPN
Συνδεδεμένο VPN ✓
Αποκοπή VPN
Το VPN αποσυνδέθηκε
Το VPN αποσυνδέθηκε · διαθέσιμα βίντεο εκτός σύνδεσης
Εξωτερικό VPN
Απαιτείται επικύρωση δύο παραγόντων.
Για επικύρωση
Επικυρώστε τον κωδικό
Κλειδαριά με κωδικό
Το κλείδωμα κωδικού είναι απενεργοποιημένο.
Κλείδωσε τώρα
Δώστε στη λίστα αναπαραγωγής έναν τίτλο.
Εισαγάγετε τη διεύθυνση email που σχετίζεται με τον λογαριασμό σας (όχι το ψευδώνυμο).
Εισαγάγετε τον κωδικό που λάβατε.
Εισαγάγετε τη διεύθυνση email και τον κωδικό πρόσβασής σας.
Αδειάστε τη λίστα "Αποθηκευμένα".
Εκκαθάριση προσωρινής μνήμης εικόνας
Εκκαθάριση προσωρινής μνήμης βίντεο
Βίντεο
Το βίντεο προστέθηκε στη λίστα αναπαραγωγής
Πρωτότυπο βίντεο
Μεγάλη κάμερα βίντεο + μικρογραφιών
Βίντεο In-Pull
Βίντεο εκτός σύνδεσης
Το βίντεο δεν είναι διαθέσιμο
Το βίντεο ανέβηκε
Βίντεο
Πρωτότυπα βίντεο
Βίντεο προφίλ
Βίντεο εκτός σύνδεσης
Τα βίντεο εκτός σύνδεσης καταργήθηκαν.
Βίντεο εκτός σύνδεσης, εγγραφές, μικρογραφίες και κρυπτογραφημένη προσωρινή μνήμη (AES-256) με ένα κλειδί που βρίσκεται στο μπρελόκ αυτού του iPhone. Ουδέτερα ονόματα αρχείων: τίποτα δεν είναι αναγνώσιμο με αναζήτηση στα αρχεία της εφαρμογής.
Τα τοπικά βίντεο καταργήθηκαν.
Βίντεο, αστέρια, μοντέλα, κανάλια…
Μωβ
Δεκαδικό σημείο
Ταχύτητα
Ταχύτητα ανάγνωσης
Ταχύτητα και επιλογές
Βλέπω
Δείτε το αρχείο
Δείτε το αρχικό βίντεο
Προβολή προφίλ
Προβολή πρωτότυπων βίντεο (%@)
Δείτε τα βίντεό μου εκτός σύνδεσης
Τα αποθηκευμένα βίντεό σας θα εμφανιστούν εδώ.\nΣυνδεθείτε για να βρείτε τα αγαπημένα του λογαριασμού σας.
Τα τοπικά αποθηκευμένα βίντεο και ο κωδικός πρόσβασής σας θα διατηρηθούν.
Τα τοπικά αποθηκευμένα βίντεό σας θα διατηρηθούν.
Το εξωτερικό VPN σας μόλις αποσυνδέθηκε. Η σύνδεσή σας δεν προστατεύεται πλέον.
Η σύνδεσή σας περνάει ξανά μέσω του VPN.
Δεν είστε σε Wi-Fi. Λήψη πάντως;
Δεν είστε σε Wi-Fi. Ένα βίντεο 720p ζυγίζει συχνά 150 έως 300 MB. Να το κατεβάσω πάντως;
Είστε εκτός σύνδεσης
Είστε εκτός σύνδεσης — τα βίντεό σας που έχετε κατεβάσει παραμένουν διαθέσιμα.
Απόψεις
Επαλήθευση…
Ελέγξτε κατά το άνοιγμα
Γρήγορο Wi-Fi: απλή λήψη με χαμηλή προτεραιότητα. Αδύναμη σύνδεση, φόρτωση κινητής τηλεφωνίας ή βίντεο: παύση, συνέχιση στο τέλος της αναπαραγωγής.
Μηδέν
πίσω
υπολογισμός υπολειπόμενου χρόνου...
Το calcul'ette ελέγχει ότι ένα εξωτερικό VPN είναι ενεργό (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscrib, WireGuard, OpenVPN, κ.λπ.). Η επαλήθευση γίνεται στο παρασκήνιο κατά το άνοιγμα, ακόμη και πριν το ξεκλείδωμα. η ειδοποίηση εμφανίζεται αμέσως μετά το ξεκλείδωμα. Δεν υπάρχει μήνυμα εάν είναι συνδεδεμένο το VPN.
αλυσίδες
Ήδη
διαβάζει αυτή τη στιγμή
απομένουν %@ λεπτά
υπόλοιπο %@ λεπτά %@ δευτ
υπόλοιπο %@s
υπόλοιπο %@ ω. %@
μείνετε περισσότερο από μια μέρα
βίντεο
βίντεο
Σε κάθε άνοιγμα
Προτεινόμενα
Για
Παρακολουθήστε αργότερα
Αποτυχία
Απέτυχε: %@
Η σύνδεση απέτυχε.
Η επαλήθευση κωδικού απέτυχε.
Η λήψη απέτυχε
Αστοχία ροής
Απέτυχε — Δοκιμάστε ξανά
Δεν είναι δυνατή η εγγραφή (αποθηκευτικός χώρος;) — αγγίξτε για συνέχιση.
Ισος
Σμαράγδι
Κατάσταση
Κατάσταση VPN
Κατάσταση λογαριασμού
▶︎ %@ πρωτότυπα βίντεο
▶︎ 1 πρωτότυπο βίντεο
🔒 Η κάμερα και το μικρόφωνο ΔΕΝ ενεργοποιούνται ΠΟΤΕ από μόνα τους: μόνο όταν αγγίζετε 🎥 "Φιλμ" (πριν ή κατά τη διάρκεια ενός βίντεο). Ένα κόκκινο σήμα REC παραμένει ορατό όσο είναι ενεργά και η εγγραφή διακόπτεται αυτόματα εάν βγείτε από το βίντεο, η εφαρμογή μεταβεί στο παρασκήνιο ή κλειδώσει. Τα βίντεο παραμένουν στην εφαρμογή, κρυπτογραφημένα, εκτός του iCloud, δεν αποστέλλονται ποτέ μέσω Διαδικτύου ή δεν προστίθενται στις Φωτογραφίες χωρίς τη συγκατάθεσή σας.
🔒 Ιδιωτικό: Αποθηκευμένο μόνο στην εφαρμογή, κρυπτογραφημένο από το iOS, δεν αποστέλλεται ποτέ μέσω Διαδικτύου ή δεν προστίθεται στις Φωτογραφίες χωρίς τη συγκατάθεσή σας και προστατεύεται από το κλείδωμα.
Γλώσσα διεπαφής
Γλώσσα
Μετάφραση τίτλων βίντεο
Οι τίτλοι των βίντεο μεταφράζονται μέσω Διαδικτύου (Google Translate). Η υπόλοιπη διεπαφή μεταφράζεται τοπικά, χωρίς σύνδεση.
Άλλαξε γλώσσα
Εφαρμόζω
Εφαρμοσμένη γλώσσα.
Γάλλος
Σύστημα (%@)
Η διεπαφή μεταφράζεται τοπικά (δεν απαιτείται σύνδεση). Μόνο οι τίτλοι βίντεο μπορούν να μεταφραστούν μέσω του Διαδικτύου, εάν η επιλογή είναι ενεργοποιημένη.
Αυτο
Κανονικός
Διακοπή
Λίστα αναπαραγωγής
Λίστες αναπαραγωγής
Προτάσεις
Εκδοχή
Κορυφή
Σορτς
Σορτς
αστέρια
Υποστήριξε το έργο
Στήριξέ με στο Ko-fi
Το GitHub μου
Ευχαριστώ για την υποστήριξή σου ❤️
"""#,
        "he": #"""
\n%@ זמין ב-iPhone
  חָבֵר  
  🏆 עטור פרסים  
 (לא נתמך)
 (מוּמלָץ)
 גע ב✓ כדי לאשר.
 · נתונים מופחתים
 · כברירת מחדל
%@ KB/s
%@ MB
%@ MB/s
%@ אלף צפיות
%@ מיליון צפיות
%@ MB
%@ MB/s
%@ לך
%@ (מאגר)
%@ מנויים
%@ מוצג
%@ חסום · החלק ↓ כדי לחזור ל-1×
%@ חסומים · הקש + החלק ↓ למשך 1×
%@ בטא (%@)
%@ מספרים
%@ חיבורים
%@ ממתין
%@ בתהליך
%@ בתהליך (%@)
%@ בהשהיה
%@ רשומה%@ · %@
%@ ישוחרר.
%@ ישוחרר. פעולה סופית.
הוזנו %@ מתוך %@ ספרות
%@ נעול · גע כדי לבטל
%@ סרטון%@
%@ סרטון%@ ברשימה · אל תיגע בסרטונים לא מקוונים
%@ סרטון%@ זמין%@ ללא חיבור.
%@ סרטון%@ · %@ בשימוש
%@ סרטונים
%@ סרטונים שהופעלו במהלך ההקלטה, לפי הסדר. הקש על סרטון כדי לפתוח את הקובץ שלו.
%@ צפיות
%@ · %@ — חשבון › ההקלטות שלי
%@ · חרג תאריך היעד
%@ · החלק את ↓ כדי לנעול
%@ · ניסיון חדש בעוד %@ שניות
%@ · הקש כדי להשהות
%@ אלמנט%@ · %@ ישוחרר.
%@ — גע כדי להמשיך.
%@ - נכשל לאחר %@ ניסיונות, גע כדי להמשיך.
%@p · לשמור כדי לבחור איכות
1 (מושבת)
1 GB (מקסימום)
מצלמה אחת
100% iOS מקורי · 0 WebView
100 מגה-בייט
1× · מהירות רגילה
250 מגה-בייט
2× חסום · הקש + החלק ↓ למשך 1×
2× · החלק ↓ לחסימה
480p (כלכלה)
500 מגה-בייט
720p: פשרה טובה בין איכות למרחב (≈ 150-300 MB למשך 10 דקות).
מנויים
נרשם ל-%@
מנוי ✓
מנויים
קַבָּלַת פָּנִים
הגִישָׁה נִדחֲתָה
הגישה למצלמה נדחתה. אשר זאת בהגדרות › מחשבון › מצלמה.
הפעל או כבה את הצליל
לְהוֹסִיף
כתובת אימייל של חשבון
הצג תצוגה מקדימה
הצג או הסתר סיסמה
לא ניתן להוסיף
הוספה נדחתה על ידי השרת.
מוסיף את מסגרת הווידאו הנוכחית להקלטה הסופית.
הוסף למועדפים
הוסף לרשימת השמעה
נוסף למועדפים
נוסף לסרטונים מוקלטים
נוסף ל-"%@"
נוסף ל"צפה מאוחר יותר"
התראה לאחר ביטול הנעילה אם ה-VPN מנותק
התראה אם ​​ה-VPN מנותק
לְבַטֵל
בטל הורדה
תצוגה מקדימה: מוצג
תצוגה מקדימה: מוסתר
סקירת מצלמה. גע כדי להגדיל, גרור כדי לזוז.
הוֹפָעָה
לאחר דקה 1
לאחר 5 דקות
לאחר הפרעה, שגיאה או סגירת האפליקציה, ההורדה ממשיכה היכן שהפסיקה.
בְּחֲזָרָה
תפסיק להקליט
הפסק את הקלטת המצלמה
עצור בסוף הסרטון
לא מצליח להרכיב
טיפ: החזק את הצד השמאלי או הימני של הסרטון כדי לעבור לפי 2, ואז החלק מטה כדי לנעול.
לפחות %@ ספרות.
אין שורטים זמינים כרגע.
אין VPN פעיל
אין VPN חיצוני פעיל (Mullvad, NordVPN, Proton...). החיבור שלך לא מוגן.
לא נמצאו מנויים בחשבון שלך.
אין תוכן בקטע הזה.
אין הקלטה
אין הקלטה.
לא נמצאו זרמים
לא נמצאו פרופילים.
אין תוצאות וידאו. בדוק את החיבור או שנה את המונח.
לא זוהתה מנהרת VPN · הקש כדי לבדוק פעמיים
אין חיבור לאינטרנט. הורד סרטונים לצפייה במצב לא מקוון.
לא התקבלו נתונים
עדיין לא נמצאו הצעות.
אין טרנדים זמינים כרגע.
אין סרטון
אין סרטונים בפלייליסט הזה.
אין סרטונים במצב לא מקוון
אין סרטונים במצב לא מקוון.
אין סרטונים שהושקו לאחרונה.\nסרטון נוסף להיסטוריה רק ​​כאשר אתה מתחיל לשחק אותו.
אין סרטונים מדורגים
אין סרטונים שדורגו להקלטה זו
לא נמצאו סרטונים עבור פרופיל זה.
גם בסרטון זה · %@ חשבון%@
אוטומטי (מומלץ 720p)
אוטומטי (תלוי בחיבור)
אפשר Face ID/Touch ID
אפשר הוספת תמונות בהגדרות › מחשבון › תמונות.
קדימה דקה אחת
התקדם 10 שניות
לִפנֵי
באנר "אתה לא מקוון".
פסים אדומים, "קורות חיים" ו"המשך לצפות"
iOS כחול
לחצן מנוי או אסימון לא נמצאו עבור פרופיל זה.
כפתור 🎥 בנגן
מטמון התמונה נוקה.
מחשב את הזמן שנותר...
מַצלֵמָה
המצלמה %@ לא זמינה.
המצלמה %@ לא נמצאה.
מצלמה אחורית
מצלמה קדמית
מצלמה ברירת מחדל
מצלמה במהלך השמעה
קָטֵגוֹרִיָה
קטגוריה: %@
קטגוריות: %@
חבר זה הוא פרטי ואינו מקבל מנויים.
תָאִי
ההקלטה הזו נעשתה ללא סרטון מזוהה.
האייפון הזה לא יכול לצלם עם שתי המצלמות כרגע.
שנה נושא
כל סרטון MP4 מחולק לחלקים שהורדו במקביל. אם השרת מסרב, האפליקציה חוזרת לחיבור לבד ומקטינה את המספר אם השרת רווי. חל על הורדות עתידיות.
טוען את רשימת ההשמעה...
טוען את הפלייליסטים שלך...
טוען הצעות...
טוען מגמות...
טוען את הפרופיל המלא...
טְעִינָה…
שרשראות
מספר %@
הצפנת קבצים
בחר קוד
חָמֵשׁ
בָּרוּר
קוד פעיל · %@
קוד נוכחי
קוד גישה
קוד אימות
קוד שגוי. נסה שוב.
קוד לא חוקי.
כמו סלפי
חֶשְׁבּוֹן
חשבון מחובר: %@\nהסרטונים שנשמרו באופן מקומי יישמרו.
החשבון נותק.
חשבונות
סודיות
אשר את הקוד
אשר את הקוד הנוכחי שלך כדי לבטל את הנעילה.
היכנס עם כתובת הדוא"ל והסיסמה של החשבון שלך כדי למצוא את המועדפים, הפלייליסטים, המינויים וההיסטוריה שלך.
היכנס כדי לגשת לקטע זה.
היכנס לחשבון שלך בכרטיסייה חשבון כדי להירשם ל-%@.
היכנס לחשבון שלך כדי להירשם ל-%@.
מְחוּבָּר
מחובר בהצלחה.
מחובר · %@
קֶשֶׁר
החיבור מתבצע...
לא ניתן להתחבר למצלמה %@.
החיבור אינו זמין.\nבדוק את הרשת ונסה שוב.
חיבור איטי, ההורדה נמשכת...
החיבור אבד
נדרשת התחברות
חיבורי וידאו
שמור את קוד הגישה שלך ואת החשבון שלך
לְהַמשִׁיך
המשך לצפות
לְהַעְתִיק
העתק קישור
צבע מבטא
משתיק את הצליל כברירת מחדל בעת פתיחת הנגן
יוֹצֵר
לא ניתן ליצור
צור (פרטי)
צור (ציבורי)
צור פלייליסט פרטי והוסף לו את הסרטון הזה.
בסדר, נראה לך פחות.
בסרטון זה · %@ חשבון%@
בעיבוד הסופי: %@
חזרה לאינטרנט
בקש אישור לפני הורדה מחוץ ל-Wi-Fi
דוּ
זמין במצב לא מקוון
זמין במצב לא מקוון ✓
זמין במצב לא מקוון
זמין במצב לא מקוון · ללא VPN
לְחַלֵק
נתונים %@
נתונים ניידים
משך %@
משך דקות: %@ דקות
משך מינימום
רֵאשִׁית
התחל ב-%@
פענוח וידאו.
פענוח של שתי המצלמות.
פענוח והרכבה של שתי המצלמות.
פענוח: %@
מְנוּתָק
כבר זמין בחשבון › סרטונים לא מקוונים
כבר זמין במצב לא מקוון
מתחיל ב-480p כדי למנוע חתכים
מתחיל את הסרטון ברגע שהנגן נפתח
בטל את הרישום ל-%@
נָכֶה
מושבת: "סרט" נשאר בתפריט (מרכז החזקה)
בטל את הנעילה באמצעות Face ID או Touch ID
בטל את נעילת האפליקציה
התקדמות קריאה ברורה
כניסה ברורה
נקה את הספרה האחרונה
אפקט מראה (מצלמה קדמית)
בהמתנה
ממתין (משחק כרגע)
ממתין לרשת - חידוש אוטומטי
מחכה לרשת...
בתהליך
בתור
מושהה במהלך השמעה - חידוש אוטומטי
בהשהיה · %@
רישום של %@
ההרשמה מתבצעת, %@
ההקלטה לא נשמרה
הקלטה שמורה
רשומות שנמחקו.
לְהַצִיל
שמור בתמונות
לשמור בתמונות?
הקלטת סאונד (מיקרופון)
נשמר בתמונות
הזן את הקוד בן 6 הספרות שנשלח אל %@.
שְׁגִיאָה
שגיאת HTTP %@
שגיאה בקריאת זרם
שגיאת רשת (%@)
שטח אחסון לא מספיק לצילום (פחות מ-500 מגה פנוי).
אין מספיק מקום אחסון - פנה מקום ולאחר מכן הקש כדי להמשיך.
דורש קוד
לא ניתן לייצא
ביטוי קודם
מוּעֲדָף
מועדף בלתי אפשרי: %@
מועדף ✓
מועדפים
לִסְגוֹר
טוֹפֶס
קובץ מוצפן בלתי קריא
הקובץ לא נמצא - גע כדי להוריד מחדש.
הקובץ שהורד לא נמצא
חוטי
סרט: %@
צילום עם שתי המצלמות בו זמנית אינו נתמך באייפון זה (אייפון XS/XR ומעלה).
סרט תוך כדי משחק
סרט במהלך השמעה - המצלמה נדלקת רק כעת
מסננים
מטשטש את המסך בעת יציאה מהאפליקציה
הופך את הגלילה ברשתות לחלקה יותר
זרם וידאו אינו זמין.
שמור על המהירות הזו לכל השורטים
מחוות (שחקן וסרט קצר): החזק צד אחד של הסרטון ← 2×. מבלי להרפות, החלק מטה ← 2× חסום. ברגע שנחסם, החזקת החזקה שוב אינה משנה דבר; החזק מחדש ואז החלק מטה → חזרה ל-1×. החזק את המרכז → תפריט מהירות. נגן: הקש פעמיים שמאלה/ימינה → −10 שניות / +10 שניות (מצטבר), הקש פעמיים במרכז → מלא את המסך. קצרים: החלק שמאלה ← פרופיל היוצר.
HD: מופעל
HD: מושבת
HLS: אין זרימה
הִיסטוֹרִי
לא מקוון
לא מקוון · אין צורך בחיבור
לא מקוון · הסרטונים שהורדת
שְׁמוֹנֶה
מזהה פלייליסט לא חוקי.
אישורים לא חוקיים.
תמונה בתמונה (PiP)
לא ניתן לפתוח את המצלמה %@.
לא ניתן לטעון את הפרופיל הזה.\nמשוך למטה כדי לנסות שוב.
לא ניתן לטעון Shorties.\nבדוק את החיבור שלך.
לא ניתן ליצור רשימת השמעה.
לא ניתן להגיע לשרת החיבור.
לא ניתן לאחזר זרם וידאו. %@
כלול את הסרטון שנצפה
כלול את הסרטון שנצפה: %@
שִׁבּוּץ
הופסק על ידי iOS
אסימון אבטחה לא נמצא בדף הכניסה.
המצלמה לא הצליחה להפעיל.
המצלמה נדלקת רק לאחר בחירתך.
הרשימה "רשומים" כבר ריקה.
בקשת האימות נכשלה.
הסרטון שמתנגן כעת מתווסף בשידור חי להקלטה שלך (הכל נשאר באפליקציה). חל על ההקלטה הבאה.
לא ניתן היה להוסיף את הסרטון.
לא ניתן היה להכין את הסרטון.
הסרטון יועתק לספריית התמונות של האייפון: הוא לא יהיה מוגן יותר על ידי נעילת המחשבון.
הסרטון היה קצר מדי או שהמצלמה נקטעה.
הפעל סרטונים על השתק
הקובץ של הסרטון הזה לא נמצא.
הקובץ מחולק לנתחים שהועלו בו-זמנית (כמו Prism/IDM). מהיר יותר כאשר השרת מגביל כל חיבור.
הקובץ לא נמצא.
מצב חיבור נמוך (הגדרות) מאלץ 480p.
השרת סירב לפעולה.
המלצר סירב לאהוב.
השרת מסרב להוריד בחתיכות
הפעלה אוטומטית
הפעלה לא מקוונת אינה אפשרית. %@
לא מצליח לקרוא
לא מצליח לקרוא. %@
השמעת וידאו
%@ סרטונים%@ שנשמרו%@ באופן מקומי במכשיר זה יוסרו (המועדפים המקוונים שלך אינם מושפעים).
שְׁנֵיהֶם
שתי המצלמות
מצלמות כפולות: לא נתמך באייפון זה
שני הקודים אינם תואמים. התחל שוב.
בדירוג הגבוה ביותר
אפשרויות ההשמעה והתצוגה יחזרו לערכי ברירת המחדל שלהן. קוד הגישה והחשבון שלך יישארו ללא שינוי.
הנצפים ביותר
ההורדות ממשיכות כרגיל.
ניתן להפעיל סרטונים שהורדת במצב לא מקוון מחשבון › סרטונים לא מקוונים. הם נשארים באפליקציה (בלתי נראים בתמונות), מוצפנים (AES-256) תחת שמות ניטרליים ומוגנים על ידי המנעול. הורדות חכמות: הן ממשיכות ברקע, מתחדשות בעצמן לאחר הפסקה או אם האפליקציה סגורה, ומשאירות עדיפות לסרטון שבו אתה צופה (רק אחד בכל פעם בעדיפות נמוכה, או מושהה אם החיבור חלש). ריבוי חיבורים: הורדה של כל סרטון בכמה חלקים בכל פעם כדי לעבור מהר יותר.
לְשַׁחְרֵר
חינם · %@ ספרות
חינם %@
מפנה זיכרון RAM ומטמון דיסק
הקישור הועתק
קישור הרשמה אינו זמין עבור פרופיל זה.
קישור לפלייליסט אינו זמין.
פג תוקף הקישור (HTTP %@)
פג תוקף הקישור, התבקש קישור חדש
לִקְרוֹא
קרא מההתחלה
לקרוא ולצלם
קרא במצב לא מקוון
הפעל וידאו
אורך הקוד
אורך חופשי: %@ עד %@ ספרות, ולאחר מכן הקש על ✓. בעת הפתיחה, תצטרך גם לגעת ב✓.
אפילו מסתיר את מסך הזנת הקוד בעת ההשקה
התחבא בריבוי משימות של iOS
הסתר או הצג תצוגה מקדימה
ההקלטות שלי
הסרטונים שלי במצב לא מקוון
הַפסָקָה
המיקרופון סירב: הסרטון יוקלט ללא קול.
מדורג הכי טוב
תמונות ממוזערות מומלצות · גלילה אינסופית
מצב חיבור חלש
שנה את קוד הגישה
דגמים
החשבון שלי
סִיסמָה
לְהַכפִּיל
אל תשנה כלום
תֵשַׁע
שם רשימת ההשמעה
לֹא
לא מחובר
לא נתמך באייפון הזה
לא, רק מצלמה
פֶּתֶק
דירוג מינימלי: %@
ציון מינימום
קישור חדש
קישור חדש…
החדשות של היום
חָדָשׁ
רשימת השמעה חדשה
פְּתִיחָה…
פתח את ההגדרות
פתח ישירות במחשבון
פתח את הקובץ
פתח את קובץ הווידאו
פתח את הסרטון
פתח את הפרופיל של %@
פתח את הגדרות ה-VPN של iOS
דף וידאו: %@.
דף הסרטון אינו זמין.
דף הסרטון או האסימון אינם זמינים.
כברירת מחדל
הגדרות
לַחֲלוֹק
לַחֲלוֹק…
אין קשר
אין חיבור לאינטרנט
לא מעוניין
עבור אוטומטית לשלב הבא
במהלך %@ סרטונים
במהלך (או ממש לפני) סרטון, הקש על הלחצן 🎥 כדי לצלם עם המצלמה הקדמית, המצלמה האחורית או שניהם. המצלמה נדלקת רק כשאתה מבקש ממנה.
בזמן השימוש באפליקציה
במהלך קריאה
במהלך "%@"
רלוונטיות
חלון קטן שניתן להזיז במהלך ההקלטה
רשימת השמעה מהירה לחשבון
ארוך יותר
ארוך יותר
פָּחוֹת אוֹ יוֹתֵר
הכי אחרון
הנצפים ביותר
פּוֹפּוּלָרִי
בשבילך
אֲחוּזִים
פְּרָטִי
פרופיל של @%@
התקדמות הקריאה נוקתה.
מציע את הסרטונים שהורדת כאשר החיבור מנותק
מוצע במסך הקוד בלבד
מוצע ראשון בתפריט 🎥. המצלמה נדלקת רק כאשר אתה מקיש על "סרט".
הגן על פתיחת האפליקציה
הורדה מראש
הורדה מראש (מאגר)
טוען מראש תמונות ממוזערות
איפוס ההעדפות.
מכין חיבורים...
מתכונן להורדה...
הֲכָנָה…
מנע שימוש בנתונים ניידים
פורסם ב-%@
איכות: %@עמ'
איכות: 480p (חיבור חלש)
איכות: אוטומטי
איכות הקלטה
איכות של שורטיז
איכות ההורדות
איכות הורדה
איכות וידאו מועדפת
כשאתה מתחיל סרטון, הורדות לא מקוונות משאירות עדיפות להפעלה ואז מתחדשות מעצמן.
כמות הווידאו המקסימלית שהורדה מראש ונשמרה במכשיר. ככל שהוא גדול יותר, כך יש פחות טיפות בחיבור איטי.
ארבע
סשן רענון
רענן את השורטים
הילוך איטי במהלך השמעה
כדי להאט את הקצב
דַרגָה
יבול 16:9 של פסים שחורים
מֶחקָר
חפש סרטונים, כוכבים, ערוצים...
חיפושים מוצעים
תתחיל מההתחלה
התחבר מחדש לאינטרנט כדי לחדש את ההורדה הזו.
חזור 10 שניות אחורה
ממלאים את המסך
שנה שם
ממשיך כל סרטון במיקום האחרון (לחצן התחל מחדש)
כדי לחדש
תתחיל מההתחלה
תמשיך מאיפה שהפסקתי
המשך ב-%@
המשך לאחר סגירת האפליקציה...
חידוש אוטומטי
המשך ב-%@ · התחל שוב
חידוש…
הסר פסים שחורים בתמונות ממוזערות של 4:3
הסר מהמועדפים
הוסר מהמועדפים
הוסר מסרטונים מוקלטים
בְּחֲזָרָה
משוב הפטי
הורד מחדש
בדוק שוב
אדום אלמוגים
תְגוּבָה
לאחרונה
נסה שוב
הגדרות
הגדרות VPN
אִתחוּל
אפס העדפות
לאפס העדפות?
תגובה לא צפויה משרת החיבור.
רשת לא יציבה
תוֹצָאָה
הירשם
חל על מצלמה בודדת. עם שתי המצלמות: מקסימום 720p.
הזנת קוד
תחילה הזן את הקוד הנוכחי שלך.
הזן קוד של %@ ספרות. זה יאושר אוטומטית.
הזן מונח או החלק אל "חשבונות" כדי לחקור כוכבים, דגמים וערוצים.
הזן את הקוד שלך כדי לפתוח את האפליקציה.
הזן את הקוד שלך ואז הקש על ✓.
הזן שוב את מספרי ה-%@ שלך.
הזן שוב את הקוד שלך ואז הקש על ✓.
גיבוי...
התחבר
היכנס לחשבון
התנתק
להתנתק?
התנתק מהחשבון
בטל את המנוי
התחבר מחדש
פלחים שהורדו מראש (מקסימום %@)
שבע
שרת: HTTP %@
שרת תפוס (HTTP %@)
הפעלה וקובצי Cookie מסונכרנים.
פג תוקף ההפעלה - היכנס שוב בכרטיסייה חשבון.
כֵּהֶה
צליל חתוך
צליל מיקרופון
צליל מיקרופון: פועל
צליל מיקרופון: מושתק
פלט וידאו אינו זמין (מצלמה %@).
לְחַסֵר
כוכבים ודוגמניות
עוקב אחר הגדרת המכשיר
לִמְחוֹק
למחוק את ההקלטה הזו?
מחק הורדה
למחוק את ההורדה?
למחוק סרטונים מוקלטים?
מחק את כל הרשומות
למחוק את כל הרשומות?
מחק את כל הסרטונים הלא מקוונים
למחוק את כל הסרטונים במצב לא מקוון?
בכרטיס מסך, הקש על "הורד לא מקוון" (החזק כדי לבחור איכות). ב-Shorties: החזק את מרכז המסך › "הורד במצב לא מקוון".\n\nניתן להפעיל סרטונים שהורדו ללא חיבור.
מַעֲרֶכֶת
תגים: %@
מאגר וידאו התרוקן.
טרנדים
הטרנדים של היום
בדוק את מחשבון הפיתוי
גע בסרטון כדי לפתוח את הקובץ שלו.
גע כדי לקרוא במצב לא מקוון · החלק שמאלה כדי למחוק · החזק לאפשרויות נוספות.
גע כדי להשהות
גע כדי להמשיך
תמיד במצב ברור
תמיד במצב חשוך
כֹּל
כל ההורדות מושהות במהלך ההשמעה ואז מתחדשות מעצמן.
נקה הכל
השהה הכל
קח הכל בחזרה
מחק הכל
כֹּל
מיין: %@
למיין לפי
שְׁלוֹשָׁה
הורד את שאר הסרטון מראש - אידיאלי לחיבורים חלשים
לא ניתן להוריד HLS במכשיר זה.
ההורדה בוטלה
ההורדה כבר מתבצעת
ההורדה נקטעה - הקש כדי להמשיך.
ההורדה התחילה · חשבון › סרטונים לא מקוונים
ההורדה התחילה · מצא אותה בחשבון › סרטונים לא מקוונים
ההורדה נמחקה
הורדות תוך כדי משחק
הורד... %@
הורד
הורד במצב לא מקוון
הורד במצב לא מקוון (%@p)
הורד · %@
כתובת אתר לא חוקית לאימות.
כתובת אתר כניסה לא חוקית.
כתובת אתר לא חוקית של סימניה.
כתובת אתר לא חוקית
א
הורדה אחת בלבד בכל פעם, בעדיפות נמוכה, במהלך השמעה.
רק חיבור אחד…
רק סרטוני HD כברירת מחדל
השתמש בכתובת הדוא"ל של החשבון שלך (לא כינוי) כדי להיכנס.
VPN מחובר
VPN מחובר ✓
חתך VPN
VPN מנותק
VPN מנותק · סרטונים לא מקוונים זמינים
VPN חיצוני
נדרש אימות דו-גורמי.
כדי לאמת
אמת את הקוד
נעילת קוד
נעילת הקוד מושבתת.
נעל עכשיו
אנא תן לפלייליסט כותרת.
אנא הזן את כתובת הדוא"ל המשויכת לחשבון שלך (לא את הכינוי).
נא להזין את הקוד שהתקבל.
אנא הכנס את כתובת הדוא"ל והסיסמה שלך.
רוקן את רשימת "שמור".
נקה את מטמון התמונה
נקה מאגר וידאו
וִידֵאוֹ
סרטון נוסף לפלייליסט
סרטון מקורי
מצלמת וידאו גדולה + תמונות ממוזערות
וידאו ב-Pull
סרטון לא מקוון
הסרטון אינו זמין
הועלה סרטון
סרטונים
סרטונים מקוריים
סרטוני פרופיל
סרטונים במצב לא מקוון
סרטונים לא מקוונים הוסרו.
סרטונים לא מקוונים, הקלטות, תמונות ממוזערות ומטמון מוצפנים (AES-256) עם מפתח שמור במחזיק המפתחות של האייפון הזה. שמות קבצים ניטרליים: שום דבר לא ניתן לקריאה על ידי חיפוש בקבצי האפליקציה.
סרטונים מקומיים הוסרו.
סרטונים, כוכבים, דוגמניות, ערוצים...
סָגוֹל
נקודה עשרונית
מְהִירוּת
מהירות קריאה
מהירות ואפשרויות
לִרְאוֹת
ראה את הקובץ
צפו בסרטון המקורי
צפה בפרופיל
הצג סרטונים מקוריים (%@)
הצג את הסרטונים שלי במצב לא מקוון
הסרטונים השמורים שלך יופיעו כאן.\nהתחבר כדי למצוא את מועדפי החשבון שלך.
הסרטונים והסיסמה שנשמרו מקומית יישמרו.
הסרטונים שנשמרו באופן מקומי יישמרו.
ה-VPN החיצוני שלך התנתק זה עתה. החיבור שלך כבר לא מוגן.
החיבור שלך עובר שוב דרך ה-VPN.
אתה לא ב-Wi-Fi. להוריד בכל זאת?
אתה לא ב-Wi-Fi. סרטון 720p שוקל לרוב בין 150 ל-300 מגה-בייט. להוריד את זה בכל זאת?
אתה במצב לא מקוון
אתה לא מקוון - הסרטונים שהורדת נשארים זמינים.
צפיות
אימות...
בדוק עם הפתיחה
Wi-Fi מהיר: הורדה בודדת בעדיפות נמוכה. חיבור חלש, טעינת סלולר או וידאו: השהה, המשך בסוף ההשמעה.
אֶפֶס
בְּחֲזָרָה
חישוב הזמן שנותר...
calcul'ette בודק ש-VPN חיצוני פעיל (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN וכו'). האימות נעשה ברקע עם הפתיחה, עוד לפני פתיחת הנעילה; ההתראה מוצגת מיד לאחר ביטול הנעילה. אין הודעה אם VPN מחובר.
שרשראות
כְּבָר
קורא כרגע
נותרו %@ דקות
השאר %@ דקות %@ שניות
שאר %@ שניות
השאר %@ שעות %@
להישאר יותר מיום
וִידֵאוֹ
סרטונים
בכל פתיחה
מוּבלָט
אוֹדוֹת
צפו מאוחר יותר
כֶּשֶׁל
נכשל: %@
הכניסה נכשלה.
אימות הקוד נכשל.
ההורדה נכשלה
כשל בזרימה
נכשל - נסה שוב
אין אפשרות לכתוב (שטח אחסון?) - גע כדי להמשיך.
לְהִשְׁתַווֹת
בַּרֶקֶת
מְדִינָה
מצב VPN
מצב חשבון
▶︎ %@ סרטונים מקוריים
▶︎ סרטון מקורי אחד
🔒 המצלמה והמיקרופון לעולם לא נדלקים מעצמם: רק כשאתה נוגע ב-🎥 "סרט" (לפני או במהלך סרטון). תג REC אדום נשאר גלוי בזמן שהם פעילים, וההקלטה נפסקת אוטומטית אם אתה יוצא מהסרטון, האפליקציה נכנסת לרקע או ננעלת. סרטונים נשארים באפליקציה, מוצפנים, מחוץ ל-iCloud, לעולם לא נשלחו דרך האינטרנט או הוסיפו לתמונות ללא הסכמתך.
🔒 פרטי: מאוחסן רק באפליקציה, מוצפן על ידי iOS, מעולם לא נשלח דרך האינטרנט או נוסף לתמונות ללא הסכמתך, ומוגן על ידי המנעול.
שפת ממשק
שָׂפָה
תרגם כותרות וידאו
כותרות וידאו מתורגמות דרך האינטרנט (Google Translate). שאר הממשק מתורגם באופן מקומי, ללא חיבור.
שנה שפה
לִפְנוֹת
שפה יישומית.
צָרְפָתִית
מערכת (%@)
הממשק מתורגם באופן מקומי (אין צורך בכניסה). ניתן לתרגם רק כותרות וידאו דרך האינטרנט אם האפשרות מופעלת.
אוטומטי
נוֹרמָלִי
לִשְׁבּוֹר
רשימת השמעה
רשימות השמעה
הצעות
גִרְסָה
רֹאשׁ
קצרצרים
קצרצרים
כוכבים
תמכו בפרויקט
תמכו בי ב-Ko-fi
ה-GitHub שלי
תודה על התמיכה ❤️
"""#,
        "hi": #"""
\n%@ iPhone पर उपलब्ध है
  सदस्य  
  🏆पुरस्कार विजेता  
 (समर्थित नहीं)
 (अनुशंसित)
 पुष्टि करने के लिए ✓ स्पर्श करें.
 · डेटा कम हो गया
 · डिफ़ॉल्ट रूप से
%@ केबी/एस
%@ एमबी
%@ एमबी/एस
%@ हजार बार देखा गया
%@ एम बार देखा गया
%@ एमबी
%@ एमबी/एस
%@ जाओ
%@ (बफर)
%@ सदस्य
%@ प्रदर्शित किया गया
%@ अवरुद्ध · 1× पर लौटने के लिए स्लाइड ↓
%@ अवरुद्ध · 1× के लिए + स्लाइड ↓ दबाएँ
%@ बीटा (%@)
%@ संख्याएँ
%@ कनेक्शन
%@ प्रतीक्षा कर रहा है
%@ प्रगति पर है
%@ प्रगति पर है (%@)
%@ विराम पर
%@ रिकॉर्ड%@ · %@
%@ जारी किया जाएगा.
%@ जारी किया जाएगा. निश्चित क्रिया.
%@ में से %@ अंक दर्ज किए गए
%@ लॉक किया गया · रद्द करने के लिए स्पर्श करें
%@ वीडियो%@
सूची में %@ वीडियो%@ · ऑफ़लाइन वीडियो को न छुएं
%@वीडियो%@बिना कनेक्शन के%@उपलब्ध है।
%@ वीडियो%@ · %@ का उपयोग किया गया
%@ वीडियो
रिकॉर्डिंग के दौरान क्रम से चलाए गए %@ वीडियो। किसी वीडियो की फ़ाइल खोलने के लिए उस पर टैप करें।
%@ दृश्य
%@ · %@ — खाता › मेरी रिकॉर्डिंग
%@ · समयसीमा पार हो गई
%@ · लॉक करने के लिए ↓ स्लाइड करें
%@ · %@ सेकंड में नया प्रयास
%@ · रोकने के लिए टैप करें
%@ तत्व%@ · %@ मुक्त हो जाएगा।
%@ — फिर से शुरू करने के लिए स्पर्श करें.
%@ — %@ प्रयास के बाद विफल, फिर से शुरू करने के लिए स्पर्श करें।
%@पी · गुणवत्ता चुनने का ध्यान रखें
1 (अक्षम)
1 जीबी (अधिकतम)
1 कैमरा
100% देशी आईओएस · 0 वेबव्यू
100 एमबी
1× · सामान्य गति
250 एमबी
2× अवरुद्ध · 1× के लिए + स्लाइड ↓ दबाएँ
ब्लॉक करने के लिए 2× स्लाइड ↓
480p (अर्थव्यवस्था)
500 एमबी
720पी: गुणवत्ता और स्थान के बीच अच्छा समझौता (10 मिनट के लिए 150-300 एमबी)।
सदस्यता
%@ की सदस्यता ली
सब्सक्राइबर ✓
ग्राहकों
स्वागत
पहुंच अस्वीकृत
कैमरा पहुंच अस्वीकृत. इसे सेटिंग्स › कैलकुलेटर › कैमरा में अधिकृत करें।
ध्वनि चालू या बंद करें
जोड़ना
खाता ईमेल पता
पूर्वावलोकन दिखाएं
पासवर्ड दिखाएँ या छिपाएँ
जोड़ने में असमर्थ
सर्वर द्वारा अतिरिक्त भुगतान अस्वीकृत कर दिया गया।
वर्तमान वीडियो फ़्रेम को अंतिम रिकॉर्डिंग में जोड़ता है।
पसंदीदा में जोड़े
किसी प्लेलिस्ट में जोड़ें
पसंदीदा में जोड़ा गया
रिकॉर्ड किए गए वीडियो में जोड़ा गया
"%@" में जोड़ा गया
"बाद में देखें" में जोड़ा गया
वीपीएन डिस्कनेक्ट होने पर अनलॉक करने के बाद अलर्ट करें
अगर वीपीएन कट जाए तो अलर्ट करें
रद्द करना
डाउनलोड रद्द करें
पूर्वावलोकन: प्रदर्शित
पूर्वावलोकन: छिपा हुआ
कैमरा सिंहावलोकन. बड़ा करने के लिए स्पर्श करें, स्थानांतरित करने के लिए खींचें।
उपस्थिति
1 मिनट बाद
5 मिनिट बाद
किसी रुकावट, त्रुटि या ऐप को बंद करने के बाद, डाउनलोड वहीं जारी रहता है जहां रुका था।
पीछे
रिकॉर्डिंग बंद करें
कैमरा रिकॉर्डिंग बंद करें
वीडियो के अंत में रुकें
इकट्ठा करने में असमर्थ
टिप: 2x पर स्विच करने के लिए वीडियो के बाईं या दाईं ओर दबाए रखें, फिर लॉक करने के लिए नीचे की ओर स्वाइप करें।
कम से कम %@ अंक.
इस समय कोई शॉर्टीज़ उपलब्ध नहीं है।
कोई सक्रिय वीपीएन नहीं
कोई सक्रिय बाहरी वीपीएन नहीं (मुल्वाद, नॉर्डवीपीएन, प्रोटॉन…)। आपका कनेक्शन सुरक्षित नहीं है.
आपके खाते पर कोई सदस्यता नहीं मिली.
इस अनुभाग में कोई सामग्री नहीं है.
कोई रिकॉर्डिंग नहीं
कोई रिकॉर्डिंग नहीं.
कोई स्ट्रीम नहीं मिली
कोई प्रोफ़ाइल नहीं मिली.
कोई वीडियो परिणाम नहीं. कनेक्शन की जाँच करें या अवधि बदलें.
कोई वीपीएन सुरंग नहीं मिली · दोबारा जांच करने के लिए टैप करें
कोई इंटरनेट कनेक्शन नहीं। ऑफ़लाइन देखने के लिए वीडियो डाउनलोड करें.
कोई डेटा प्राप्त नहि हुही
अभी तक कोई सुझाव नहीं मिला.
फिलहाल कोई रुझान उपलब्ध नहीं है.
कोई वीडियो नहीं
इस प्लेलिस्ट में कोई वीडियो नहीं.
कोई ऑफ़लाइन वीडियो नहीं
कोई ऑफ़लाइन वीडियो नहीं.
हाल ही में कोई वीडियो लॉन्च नहीं हुआ है।\nकोई वीडियो इतिहास में तभी जोड़ा जाता है जब आप उसे चलाना शुरू करते हैं।
कोई वीडियो रेट नहीं किया गया
इस रिकॉर्डिंग के लिए कोई वीडियो रेट नहीं किया गया
इस प्रोफ़ाइल के लिए कोई वीडियो नहीं मिला.
इस वीडियो में भी · %@ खाता%@
ऑटो (720p अनुशंसित)
स्वचालित (कनेक्शन के आधार पर)
फेस आईडी/टच आईडी की अनुमति दें
सेटिंग्स › कैलकुलेटर › फ़ोटो में फ़ोटो जोड़ने की अनुमति दें।
1 मिनट आगे बढ़ें
10 सेकंड आगे बढ़ें
पहले
"आप ऑफ़लाइन हैं" बैनर
लाल पट्टियाँ, "फिर से शुरू करें" और "देखना जारी रखें"
नीला आईओएस
इस प्रोफ़ाइल के लिए सदस्यता बटन या टोकन नहीं मिला.
🎥प्लेयर में बटन
छवि कैश साफ़ किया गया.
शेष समय की गणना की जा रही है...
कैमरा
कैमरा %@ अनुपलब्ध.
कैमरा %@ नहीं मिला.
पीछे का कैमरा
फ्रंट कैमरा
डिफ़ॉल्ट कैमरा
प्लेबैक के दौरान कैमरा
वर्ग
श्रेणी: %@
श्रेणियाँ: %@
यह सदस्य निजी है और सदस्यता स्वीकार नहीं करता है.
सेलुलर
यह रिकॉर्डिंग बिना पहचाने गए वीडियो के बनाई गई थी.
यह iPhone अभी दोनों कैमरों से शूट नहीं कर सकता।
विषय को परिवर्तित करें
प्रत्येक MP4 वीडियो को समानांतर में डाउनलोड किए गए टुकड़ों में विभाजित किया गया है। यदि सर्वर मना कर देता है, तो ऐप अकेले कनेक्शन पर वापस चला जाता है और सर्वर संतृप्त होने पर संख्या कम कर देता है। भविष्य के डाउनलोड पर लागू होता है।
प्लेलिस्ट लोड हो रही है...
आपकी प्लेलिस्ट लोड हो रही है...
सुझाव लोड हो रहे हैं...
रुझान लोड हो रहे हैं...
पूरी प्रोफ़ाइल लोड हो रही है...
लोड हो रहा है...
चेन
संख्या %@
फ़ाइल एन्क्रिप्शन
एक कोड चुनें
पाँच
स्पष्ट
सक्रिय कोड · %@
वर्तमान कोड
एक्सेस कोड
सत्यापन कोड
गलत कोड़। पुनः प्रयास करें।
अवैध कोड।
सेल्फी की तरह
खाता
कनेक्टेड खाता: %@\nआपके स्थानीय रूप से सहेजे गए वीडियो बरकरार रखे जाएंगे।
खाता काट दिया गया.
हिसाब किताब
गोपनीयता
कोड की पुष्टि करें
लॉक को निष्क्रिय करने के लिए अपने वर्तमान कोड की पुष्टि करें।
अपने पसंदीदा, प्लेलिस्ट, सदस्यता और इतिहास खोजने के लिए अपने खाते के ईमेल पते और पासवर्ड से लॉग इन करें।
इस अनुभाग तक पहुँचने के लिए लॉग इन करें।
%@ की सदस्यता लेने के लिए खाता टैब में अपने खाते में लॉग इन करें।
%@ की सदस्यता लेने के लिए अपने खाते में लॉग इन करें।
जुड़े हुए
सफलतापूर्वक कनेक्ट हुआ.
कनेक्टेड · %@
संबंध
कनेक्शन प्रगति पर है...
कैमरे से कनेक्ट करने में असमर्थ %@.
कनेक्शन अनुपलब्ध है.\nअपना नेटवर्क जांचें और पुनः प्रयास करें.
धीमा कनेक्शन, डाउनलोड जारी है...
कनेक्शन टूट गया
लॉगिन आवश्यक है
वीडियो कनेक्शन
अपना एक्सेस कोड और अपना खाता रखें
जारी रखना
देखना जारी रखें
प्रतिलिपि
लिंक की प्रतिलिपि करें
उच्चारण रंग
प्लेयर खोलते समय ध्वनि को डिफ़ॉल्ट रूप से म्यूट कर देता है
निर्माता
बनाने में असमर्थ
बनाएं (निजी)
बनाएं (सार्वजनिक)
एक निजी प्लेलिस्ट बनाएं और इस वीडियो को उसमें जोड़ें।
ठीक है, हम आपको कम दिखाएंगे.
इस वीडियो में · %@ खाता%@
अंतिम प्रतिपादन में: %@
वापस ऑनलाइन
बाहरी वाई-फाई डाउनलोड करने से पहले पुष्टि के लिए पूछें
दो
ऑफ़लाइन उपलब्ध है
ऑफ़लाइन उपलब्ध ✓
ऑफ़लाइन उपलब्ध है
ऑफ़लाइन उपलब्ध · वीपीएन के बिना
विभाजित करना
डेटा %@
मोबाइल सामग्री
अवधि %@
न्यूनतम अवधि: %@ मिनट
न्यूनतम अवधि
शुरुआत
%@ से प्रारंभ करें
वीडियो डिक्रिप्शन.
दोनों कैमरों का डिक्रिप्शन।
दो कैमरों का डिक्रिप्शन और संयोजन।
डिकोडिंग: %@
डिस्कनेक्ट किया गया
अकाउंट › ऑफ़लाइन वीडियो में पहले से ही उपलब्ध है
ऑफ़लाइन पहले से ही उपलब्ध है
कटौती से बचने के लिए 480p से शुरू होता है
प्लेयर खुलते ही वीडियो प्रारंभ हो जाता है
%@ से सदस्यता समाप्त करें
अक्षम
अक्षम: "फ़िल्म" मेनू में बनी रहती है (केंद्र में रखें)
फेस आईडी या टच आईडी से अनलॉक करें
ऐप अनलॉक करें
स्पष्ट पढ़ने की प्रगति
साफ़ प्रविष्टि
अंतिम अंक साफ़ करें
दर्पण प्रभाव (सामने का कैमरा)
होल्ड पर
प्रतीक्षा कर रहा है (वर्तमान में खेल रहा है)
नेटवर्क की प्रतीक्षा में - ऑटो बायोडाटा
नेटवर्क का इंतजार है...
प्रगति पर है
क़तार में
प्लेबैक के दौरान रोका गया - स्वतः पुनः आरंभ
विराम पर · %@
%@ का पंजीकरण
पंजीकरण प्रगति पर है, %@
रिकॉर्डिंग सहेजी नहीं गई
रिकॉर्डिंग सहेजी गई
हटाए गए रिकॉर्ड.
बचाना
फ़ोटो में सहेजें
फ़ोटो में सहेजें?
ध्वनि रिकॉर्ड करें (माइक)
फ़ोटो में सहेजा गया
%@ पर भेजा गया 6 अंकों का कोड दर्ज करें।
गलती
HTTP त्रुटि %@
स्ट्रीम पढ़ने में त्रुटि
नेटवर्क त्रुटि (%@)
फिल्मांकन के लिए अपर्याप्त भंडारण स्थान (500 एमबी से कम खाली)।
अपर्याप्त भंडारण स्थान - स्थान खाली करें, फिर फिर से शुरू करने के लिए टैप करें।
कोड की आवश्यकता है
निर्यात करने में असमर्थ
पिछली अभिव्यक्ति
पसंदीदा
असंभव पसंदीदा: %@
पसंदीदा ✓
पसंदीदा
बंद करना
रूप
अपठनीय एन्क्रिप्टेड फ़ाइल
फ़ाइल नहीं मिली - पुनः डाउनलोड करने के लिए स्पर्श करें।
डाउनलोड की गई फ़ाइल नहीं मिली
तारयुक्त
फ़िल्म: %@
इस iPhone (iPhone XS/XR या नए) पर एक ही समय में दोनों कैमरों से फिल्मांकन समर्थित नहीं है।
चलचित्र चल रहा है
प्लेबैक के दौरान फ़िल्म - कैमरा अभी चालू होता है
फिल्टर
जब आप ऐप से बाहर निकलते हैं तो स्क्रीन को धुंधला कर देते हैं
ग्रिड के माध्यम से स्क्रॉल करना आसान बनाता है
वीडियो स्ट्रीम अनुपलब्ध.
सभी शॉर्टीज़ के लिए यह गति बनाए रखें
इशारे (प्लेयर और शॉर्टीज़): वीडियो के एक तरफ पकड़ें → 2×। जाने दिए बिना, नीचे की ओर स्लाइड करें → 2× अवरुद्ध। एक बार ब्लॉक करने के बाद दोबारा होल्ड करने से कुछ नहीं बदलता; फिर से पकड़ें फिर नीचे की ओर स्लाइड करें → वापस 1× पर आएँ। केंद्र → गति मेनू दबाए रखें। प्लेयर: बाएँ/दाएँ डबल-टैप करें → −10 सेकंड / +10 सेकंड (संचयी), केंद्र में डबल-टैप करें → स्क्रीन भरें। शॉर्टीज़: बाएं स्वाइप करें → निर्माता प्रोफ़ाइल।
एचडी: सक्षम
एचडी: अक्षम
एचएलएस: कोई प्रवाह नहीं
ऐतिहासिक
ऑफलाइन
ऑफ़लाइन · किसी कनेक्शन की आवश्यकता नहीं
ऑफ़लाइन · आपके डाउनलोड किए गए वीडियो
आठ
अमान्य प्लेलिस्ट आईडी.
अवैध प्रत्यय पत्र।
पिक्चर इन पिक्चर (पीआईपी)
कैमरा खोलने में असमर्थ %@.
इस प्रोफ़ाइल को लोड करने में असमर्थ.\nपुनः प्रयास करने के लिए नीचे खींचें.
शॉर्टीज़ लोड करने में असमर्थ.\nअपना कनेक्शन जांचें.
प्लेलिस्ट बनाने में असमर्थ.
कनेक्शन सर्वर तक पहुंचने में असमर्थ.
वीडियो स्ट्रीम पुनः प्राप्त करने में असमर्थ. %@
देखे गए वीडियो को शामिल करें
देखा गया वीडियो शामिल करें: %@
जड़ना
आईओएस द्वारा बाधित
लॉगिन पेज पर सुरक्षा टोकन नहीं मिला.
कैमरा प्रारंभ होने में विफल रहा.
आपकी पसंद के बाद ही कैमरा चालू होता है।
"पंजीकृत" सूची पहले से ही खाली है।
प्रमाणीकरण अनुरोध विफल रहा.
वर्तमान में चल रहा वीडियो आपकी रिकॉर्डिंग में लाइव जोड़ा जाता है (सब कुछ ऐप में रहता है)। अगली रिकॉर्डिंग पर लागू होता है.
वीडियो जोड़ा नहीं जा सका.
वीडियो तैयार नहीं हो सका.
वीडियो को iPhone फोटो लाइब्रेरी में कॉपी किया जाएगा: यह अब कैलकुलेटर लॉक द्वारा सुरक्षित नहीं रहेगा।
वीडियो बहुत छोटा था या कैमरा बाधित था.
म्यूट पर वीडियो चलाएं
इस वीडियो की फ़ाइल नहीं मिल सकी.
फ़ाइल एक ही समय में अपलोड किए गए टुकड़ों में विभाजित हो जाती है (जैसे प्रिज्म/आईडीएम)। जब सर्वर प्रत्येक कनेक्शन को सीमित करता है तो तेज़।
फ़ाइल नहीं मिल सकी.
कम कनेक्शन मोड (सेटिंग्स) 480p को बाध्य करता है।
सर्वर ने ऑपरेशन से इनकार कर दिया.
वेटर ने पसंदीदा को मना कर दिया।
सर्वर टुकड़ों में डाउनलोड करने से मना कर देता है
स्वत: प्ले
ऑफ़लाइन प्लेबैक संभव नहीं है. %@
पढ़ने में असमर्थ
पढ़ने में असमर्थ. %@
वीडियो प्लेबैक
इस डिवाइस पर स्थानीय रूप से सहेजे गए %@ वीडियो%@ %@ हटा दिए जाएंगे (आपके ऑनलाइन पसंदीदा प्रभावित नहीं होंगे)।
दोनों
दो कैमरे
दोहरे कैमरे: इस iPhone पर समर्थित नहीं हैं
दोनों कोड मेल नहीं खाते. फिर से शुरू करें।
टॉप रेटेड
प्लेबैक और डिस्प्ले विकल्प अपने डिफ़ॉल्ट मानों पर वापस आ जाएंगे। आपका एक्सेस कोड और आपका खाता बरकरार रहेगा.
सबसे ज्यादा देखा गया
डाउनलोड सामान्य रूप से जारी है.
डाउनलोड किए गए वीडियो को अकाउंट › ऑफ़लाइन वीडियो से ऑफ़लाइन चलाया जा सकता है। वे ऐप में रहते हैं (फ़ोटो में अदृश्य), तटस्थ नामों के तहत एन्क्रिप्टेड (एईएस-256), और लॉक द्वारा संरक्षित। स्मार्ट डाउनलोड: वे पृष्ठभूमि में जारी रहते हैं, ब्रेक के बाद या ऐप बंद होने पर अपने आप फिर से शुरू हो जाते हैं, और जो वीडियो आप देख रहे हैं उसे प्राथमिकता देते हैं (कम प्राथमिकता पर एक समय में केवल एक, या कनेक्शन कमजोर होने पर रोक दिया जाता है)। मल्टी-कनेक्शन: प्रत्येक वीडियो को तेजी से आगे बढ़ाने के लिए एक समय में कई टुकड़ों में डाउनलोड किया जाता है।
मुक्त
मुफ़्त · %@ अंक
मुफ़्त %@
रैम मेमोरी और डिस्क कैश को मुक्त करता है
लिंक कॉपी किया गया
इस प्रोफ़ाइल के लिए सदस्यता लिंक अनुपलब्ध है.
प्लेलिस्ट लिंक अनुपलब्ध है.
लिंक की समय सीमा समाप्त हो गई (HTTP %@)
लिंक की समय सीमा समाप्त हो गई, नए लिंक का अनुरोध किया गया
पढ़ना
शुरू से पढ़ें
पढ़ें और फिल्माएँ
ऑफ़लाइन पढ़ें
वीडियो चलाएं
कोड की लंबाई
निःशुल्क लंबाई: %@ से %@ अंक, फिर ✓ टैप करें। खोलते समय आपको ✓ भी छूना होगा.
यहां तक ​​कि लॉन्च पर कोड प्रविष्टि स्क्रीन भी छुपाता है
आईओएस मल्टीटास्किंग में छुपाएं
पूर्वावलोकन छिपाएँ या दिखाएँ
मेरी रिकॉर्डिंग
मेरे वीडियो ऑफ़लाइन
विराम
माइक्रोफ़ोन अस्वीकृत: वीडियो बिना ध्वनि के रिकॉर्ड किया जाएगा।
सर्वोत्तम मूल्यांकित
अनुशंसित थंबनेल · अनंत स्क्रॉल
कमजोर कनेक्शन मोड
पासकोड बदलें
मॉडल
मेरा खाता
पासवर्ड
गुणा
कुछ भी मत बदलो
नौ
प्लेलिस्ट का नाम
नहीं
जुड़े नहीं हैं
इस iPhone पर समर्थित नहीं है
नहीं, केवल कैमरा
टिप्पणी
न्यूनतम रेटिंग: %@
न्यूनतम अंक
नया लिंक
नया लिंक...
आज की खबर
नया
नई प्लेलिस्ट
खुल रहा है...
खुली सेटिंग
सीधे कैलकुलेटर पर खोलें
फ़ाइल खोलें
वीडियो फ़ाइल खोलें
खुला वीडियो
%@ की प्रोफ़ाइल खोलें
आईओएस वीपीएन सेटिंग्स खोलें
वीडियो पेज: %@.
वीडियो पेज अनुपलब्ध है.
वीडियो पेज या टोकन अनुपलब्ध है.
डिफ़ॉल्ट रूप से
सेटिंग्स
शेयर करना
शेयर करना…
कोई कनेक्शन नहीं
कोई इंटरनेट कनेक्शन नहीं
दिलचस्पी नहीं है
स्वचालित रूप से अगले पर जाएँ
%@ वीडियो के दौरान
वीडियो के दौरान (या उसके ठीक पहले), फ्रंट कैमरे, रियर कैमरे या दोनों से फिल्माने के लिए 🎥 बटन पर टैप करें। कैमरा केवल तभी चालू होता है जब आप उससे कहते हैं।
ऐप का उपयोग करते समय
पढ़ने के दौरान
"%@" के दौरान
प्रासंगिकता
रिकॉर्डिंग के दौरान छोटी चल खिड़की
खाता त्वरित प्लेलिस्ट
लंबे समय तक
लंबे समय तक
करीब करीब
सबसे हाल का
सबसे ज्यादा देखा गया
लोकप्रिय
आपके लिए
को PERCENTAGE
निजी
@%@ की प्रोफ़ाइल
पढ़ने की प्रगति साफ़ हो गई.
कनेक्शन खो जाने पर आपके डाउनलोड किए गए वीडियो ऑफ़र करता है
केवल कोड स्क्रीन पर ऑफ़र किया गया
मेनू में सबसे पहले पेश किया गया 🎥। कैमरा केवल तभी चालू होता है जब आप "फ़िल्म" पर टैप करते हैं।
एप्लिकेशन खोलने को सुरक्षित रखें
पूर्व डाउनलोड
पूर्व-डाउनलोड (बफर)
थंबनेल प्रीलोड हो रहा है
प्राथमिकताएँ रीसेट.
कनेक्शन तैयार किया जा रहा है…
डाउनलोड करने की तैयारी की जा रही है...
तैयारी…
मोबाइल डेटा का उपयोग रोकें
%@ पर प्रकाशित
गुणवत्ता: %@पी
गुणवत्ता: 480p (कमजोर कनेक्शन)
गुणवत्ता: ऑटो
रिकॉर्डिंग गुणवत्ता
शॉर्टीज़ की गुणवत्ता
डाउनलोड की गुणवत्ता
डाउनलोड गुणवत्ता
पसंदीदा वीडियो गुणवत्ता
जब आप कोई वीडियो शुरू करते हैं, तो ऑफ़लाइन डाउनलोड प्लेबैक प्राथमिकता छोड़ देते हैं और फिर अपने आप फिर से शुरू हो जाते हैं।
अधिकतम मात्रा में वीडियो पहले से डाउनलोड किया गया और डिवाइस पर रखा गया। यह जितना बड़ा होगा, धीमे कनेक्शन पर उतनी ही कम बूंदें होंगी।
चार
ताज़ा सत्र
शॉर्टीज़ को ताज़ा करें
प्लेबैक के दौरान धीमी गति
धीरे करने के लिए
पद
16:9 काली पट्टियों की फसल
अनुसंधान
वीडियो, सितारे, चैनल खोजें...
सुझाई गई खोजें
शुरुआत से शुरू करें
इस डाउनलोड को फिर से शुरू करने के लिए इंटरनेट से पुनः कनेक्ट करें।
10 सेकंड पीछे जाएँ
स्क्रीन भरें
नाम बदलें
प्रत्येक वीडियो को अंतिम स्थिति में फिर से शुरू करता है (स्टार्ट ओवर बटन)
फिर से शुरू करने के लिए
शुरुआत से शुरू करें
वहीं से शुरू करें जहां मैंने छोड़ा था
%@ पर फिर से शुरू करें
ऐप बंद करने के बाद फिर से शुरू करें...
ऑटो बायोडाटा
%@ पर फिर से शुरू करें · फिर से शुरू करें
पुनः प्रारंभ...
4:3 थंबनेल पर काली पट्टियाँ हटाएँ
पसंदीदा से हटाएँ
पसंदीदा से हटाया गया
रिकॉर्ड किए गए वीडियो से हटा दिया गया
पीछे
हैप्टिक राय
पुनः डाउनलोड करें
पुनः जांच करें
मूंगा लाल
प्रतिक्रिया
हाल ही का
पुनः प्रयास करें
सेटिंग्स
वीपीएन सेटिंग्स
रीसेट करें
प्राथमिकताएँ रीसेट करें
प्राथमिकताएँ रीसेट करें?
कनेक्शन सर्वर से अप्रत्याशित प्रतिक्रिया.
अस्थिर नेटवर्क
परिणाम
सदस्यता लें
एकल कैमरे पर लागू होता है. दोनों कैमरों के साथ: अधिकतम 720p।
कोड प्रविष्टि
सबसे पहले अपना वर्तमान कोड दर्ज करें.
%@ अंकों का एक कोड दर्ज करें. यह स्वचालित रूप से मान्य हो जाएगा.
सितारों, मॉडलों और चैनलों का पता लगाने के लिए एक शब्द दर्ज करें या "खाते" पर स्वाइप करें।
ऐप खोलने के लिए अपना कोड दर्ज करें।
अपना कोड दर्ज करें फिर ✓ टैप करें।
अपना %@ नंबर दोबारा दर्ज करें।
अपना कोड दोबारा दर्ज करें और फिर ✓ टैप करें।
बैकअप...
लॉग इन करें
किसी खाते में साइन इन करें
लॉग आउट
लॉग आउट?
खाते से लॉग आउट करें
सदस्यता रद्द
रिकनेक्ट
पहले से डाउनलोड किए गए सेगमेंट (अधिकतम %@)
सात
सर्वर: HTTP %@
सर्वर व्यस्त (HTTP %@)
सत्र और कुकीज़ सिंक्रनाइज़.
सत्र समाप्त हो गया - खाता टैब में फिर से लॉग इन करें।
अँधेरा
ध्वनि कट
माइक्रोफ़ोन ध्वनि
माइक्रोफ़ोन ध्वनि: चालू
माइक्रोफ़ोन ध्वनि: मौन
वीडियो आउटपुट अनुपलब्ध (कैमरा %@)।
घटाना
सितारे और मॉडल
डिवाइस सेटिंग का अनुसरण करता है
मिटाना
यह रिकॉर्डिंग हटाएं?
डाउनलोड हटाएँ
डाउनलोड हटाएं?
रिकॉर्ड किए गए वीडियो हटाएं?
सभी रिकॉर्ड हटाएँ
सभी रिकॉर्ड हटाएं?
सभी ऑफ़लाइन वीडियो हटाएँ
सभी वीडियो ऑफ़लाइन हटाएं?
वीडियो कार्ड पर, "ऑफ़लाइन डाउनलोड करें" पर टैप करें (गुणवत्ता चुनने के लिए दबाए रखें)। शॉर्टीज़ में: स्क्रीन के केंद्र को दबाए रखें ›"ऑफ़लाइन डाउनलोड करें"।\n\nडाउनलोड किए गए वीडियो बिना कनेक्शन के चलाए जा सकते हैं।
प्रणाली
टैग: %@
वीडियो बफ़र खाली हो गया.
प्रवृत्तियों
आज का दौर
ल्यूर कैलकुलेटर का परीक्षण करें
वीडियो की फ़ाइल खोलने के लिए उसे स्पर्श करें.
ऑफ़लाइन पढ़ने के लिए स्पर्श करें · हटाने के लिए बाएं स्वाइप करें · अधिक विकल्पों के लिए दबाए रखें।
रोकने के लिए स्पर्श करें
फिर से शुरू करने के लिए स्पर्श करें
हमेशा स्पष्ट मोड में
हमेशा डार्क मोड में
सभी
प्लेबैक के दौरान सभी डाउनलोड रोक दिए जाते हैं और फिर अपने आप फिर से शुरू हो जाते हैं।
सभी साफ करें
सब कुछ रोकें
यह सब वापस ले लो
सभी हटा दो
सभी
क्रमबद्ध करें: %@
इसके अनुसार क्रमबद्ध करें
तीन
बाकी वीडियो पहले से डाउनलोड करें - कमजोर कनेक्शन के लिए आदर्श
इस डिवाइस पर एचएलएस डाउनलोड संभव नहीं है।
डाउनलोड रद्द कर दिया गया
डाउनलोड पहले से ही प्रगति पर है
डाउनलोड बाधित - फिर से शुरू करने के लिए टैप करें।
डाउनलोड प्रारंभ · खाता › ऑफ़लाइन वीडियो
डाउनलोड प्रारंभ हो गया · इसे खाते में ढूंढें › ऑफ़लाइन वीडियो
डाउनलोड हटा दिया गया
खेलते समय डाउनलोड होता है
डाउनलोड करें... %@
डाउनलोड करना
ऑफ़लाइन डाउनलोड करें
ऑफ़लाइन डाउनलोड करें (%@पी)
डाउनलोड किया गया · %@
अमान्य प्रमाणीकरण URL.
अमान्य लॉगिन यूआरएल.
अमान्य बुकमार्क यूआरएल.
असामान्य यूआरएल
ए
प्लेबैक के दौरान एक समय में केवल एक ही डाउनलोड, कम प्राथमिकता।
बस एक कनेक्शन...
डिफ़ॉल्ट रूप से केवल एचडी वीडियो
लॉग इन करने के लिए अपने खाते के ईमेल पते (उपनाम नहीं) का उपयोग करें।
कनेक्टेड वीपीएन
कनेक्टेड वीपीएन ✓
वीपीएन कट गया
वीपीएन डिस्कनेक्ट हो गया
वीपीएन डिस्कनेक्ट हो गया · ऑफ़लाइन वीडियो उपलब्ध हैं
बाहरी वीपीएन
दो-कारक सत्यापन आवश्यक है।
सत्यापित करना
कोड सत्यापित करें
कोड लॉक
कोड लॉक अक्षम किया गया.
अभी लॉक करें
कृपया प्लेलिस्ट को एक शीर्षक दें।
कृपया अपने खाते से संबद्ध ईमेल पता दर्ज करें (उपनाम नहीं)।
कृपया प्राप्त कोड दर्ज करें.
कृपया अपना ईमेल ऐड्रेस और पासवर्ड डालें।
"सहेजी गई" सूची खाली करें
छवि कैश साफ़ करें
वीडियो बफ़र साफ़ करें
वीडियो
वीडियो को प्लेलिस्ट में जोड़ा गया
मूल वीडियो
बड़ा वीडियो + थंबनेल कैमरा
इन-पुल वीडियो
ऑफ़लाइन वीडियो
वीडियो अनुपलब्ध
वीडियो अपलोड किया गया
वीडियो
मूल वीडियो
प्रोफ़ाइल वीडियो
ऑफ़लाइन वीडियो
ऑफ़लाइन वीडियो हटा दिए गए.
ऑफ़लाइन वीडियो, रिकॉर्डिंग, थंबनेल और कैश को इस iPhone के किचेन में रखी एक कुंजी के साथ एन्क्रिप्टेड (AES-256) किया जाता है। तटस्थ फ़ाइल नाम: ऐप फ़ाइलों को खोजने से कुछ भी पढ़ने योग्य नहीं है।
स्थानीय वीडियो हटा दिए गए.
वीडियो, सितारे, मॉडल, चैनल...
बैंगनी
दशमलव बिंदु
रफ़्तार
पढ़ने की गति
गति और विकल्प
देखना
फ़ाइल देखें
मूल वीडियो देखें
प्रोफ़ाइल देखें
मूल वीडियो देखें (%@)
मेरे वीडियो ऑफ़लाइन देखें
आपके सहेजे गए वीडियो यहां दिखाई देंगे।\nअपने पसंदीदा खाते को खोजने के लिए लॉग इन करें।
आपके स्थानीय रूप से सहेजे गए वीडियो और पासकोड बरकरार रखे जाएंगे।
आपके स्थानीय रूप से सहेजे गए वीडियो संरक्षित रहेंगे।
आपका बाहरी वीपीएन अभी-अभी डिस्कनेक्ट हुआ है। आपका कनेक्शन अब सुरक्षित नहीं है.
आपका कनेक्शन फिर से वीपीएन के माध्यम से चला जाता है।
आप वाई-फ़ाई पर नहीं हैं. फिर भी डाउनलोड करें?
आप वाई-फ़ाई पर नहीं हैं. एक 720p वीडियो का वज़न अक्सर 150 से 300 एमबी होता है। फिर भी इसे डाउनलोड करें?
आप संपर्क में नहीं हैं
आप ऑफ़लाइन हैं - आपके डाउनलोड किए गए वीडियो उपलब्ध रहेंगे।
दृश्य
सत्यापन...
खोलने पर जांचें
तेज़ वाई-फाई: कम प्राथमिकता के साथ एकल डाउनलोड। कमजोर कनेक्शन, सेल्युलर या वीडियो लोडिंग: रोकें, प्लेबैक के अंत में फिर से शुरू करें।
शून्य
पीछे
शेष समय की गणना...
कैलकुलेट जाँचता है कि कोई बाहरी वीपीएन सक्रिय है (मुल्वाड, नॉर्डवीपीएन, प्रोटॉन वीपीएन, सुरफशार्क, एक्सप्रेसवीपीएन, साइबरघोस्ट, पीआईए, आईवीपीएन, विंडस्क्राइब, वायरगार्ड, ओपनवीपीएन, आदि)। सत्यापन खोलने पर पृष्ठभूमि में किया जाता है, यहां तक ​​कि अनलॉक करने से पहले भी; अनलॉक करने के तुरंत बाद अलर्ट प्रदर्शित होता है। यदि वीपीएन कनेक्ट है तो कोई संदेश नहीं।
चेन
पहले से
फिलहाल रीडिंग
शेष %@ मिनट
शेषफल %@ मिनट %@ से
शेषफल %@s
शेषफल %@ घंटा %@
एक दिन से अधिक रुकें
वीडियो
वीडियो
प्रत्येक उद्घाटन पर
प्रदर्शित
के बारे में
बाद में देखना
असफलता
विफल: %@
लॉगिन विफल।
कोड सत्यापन विफल रहा.
डाउनलोड विफल रहा
प्रवाह विफलता
असफल - पुनः प्रयास करें
लिखने में असमर्थ (भंडारण स्थान?) - फिर से शुरू करने के लिए स्पर्श करें।
बराबर
पन्ना
राज्य
वीपीएन स्थिति
खाता स्थिति
▶︎ %@ मूल वीडियो
▶︎ 1 मूल वीडियो
🔒 कैमरा और माइक्रोफ़ोन कभी भी अपने आप चालू नहीं होते: केवल तभी चालू होते हैं जब आप 🎥 "फ़िल्म" स्पर्श करते हैं (वीडियो से पहले या उसके दौरान)। जब वे सक्रिय होते हैं तो एक लाल आरईसी बैज दिखाई देता है, और यदि आप वीडियो से बाहर निकलते हैं तो रिकॉर्डिंग स्वचालित रूप से बंद हो जाती है, ऐप पृष्ठभूमि में चला जाता है, या लॉक हो जाता है। वीडियो ऐप में रहते हैं, एन्क्रिप्टेड, iCloud के बाहर, कभी भी इंटरनेट पर नहीं भेजे जाते या आपकी सहमति के बिना फ़ोटो में नहीं जोड़े जाते।
🔒 निजी: केवल ऐप में संग्रहीत, iOS द्वारा एन्क्रिप्टेड, कभी भी इंटरनेट पर नहीं भेजा गया या आपकी सहमति के बिना फ़ोटो में नहीं जोड़ा गया, और लॉक द्वारा संरक्षित।
इंटरफ़ेस भाषा
भाषा
वीडियो शीर्षकों का अनुवाद करें
वीडियो शीर्षकों का अनुवाद इंटरनेट (Google अनुवाद) के माध्यम से किया जाता है। शेष इंटरफ़ेस को बिना कनेक्शन के स्थानीय रूप से अनुवादित किया गया है।
भाषा बदलें
आवेदन करना
अनुप्रयुक्त भाषा.
फ़्रेंच
सिस्टम (%@)
इंटरफ़ेस स्थानीय रूप से अनुवादित है (कोई लॉगिन आवश्यक नहीं)। यदि विकल्प सक्षम है तो केवल वीडियो शीर्षकों का इंटरनेट पर अनुवाद किया जा सकता है।
ऑटो
सामान्य
तोड़ना
प्लेलिस्ट
प्लेलिस्ट
सुझाव
संस्करण
शीर्ष
छोटू
छोटू
सितारे
प्रोजेक्ट का समर्थन करें
Ko-fi पर मेरा समर्थन करें
मेरा GitHub
आपके समर्थन के लिए धन्यवाद ❤️
"""#,
        "th": #"""
\n%@ พร้อมใช้งานบน iPhone
  สมาชิก  
  🏆 ได้รับรางวัล  
 (ไม่รองรับ)
 (ที่แนะนำ)
 แตะ ✓ เพื่อยืนยัน
 · ข้อมูลลดลง
 · โดยค่าเริ่มต้น
%@ กิโลไบต์/วินาที
%@ เมกะไบต์
%@ เมกะไบต์/วินาที
%@ พันครั้งการดู
%@ ล้านวิว
%@ เมกะไบต์
%@ เมกะไบต์/วินาที
%@ ไป
%@ (บัฟเฟอร์)
สมาชิก %@ ราย
%@ ปรากฏขึ้น
%@ ถูกปิดกั้น · เลื่อน ↓ เพื่อกลับไปที่ 1×
%@ ถูกปิดกั้น · กด + เลื่อน ↓ สำหรับ 1×
%@ เบต้า (%@)
%@ หมายเลข
การเชื่อมต่อ %@
%@ กำลังรอ
%@ อยู่ระหว่างดำเนินการ
%@ อยู่ระหว่างดำเนินการ (%@)
%@ เมื่อหยุดชั่วคราว
%@ บันทึก%@ · %@
%@ จะถูกปล่อยออกมา
%@ จะถูกปล่อยออกมา การดำเนินการขั้นสุดท้าย
ป้อนแล้ว %@ จาก %@ หลัก
%@ ล็อค · แตะเพื่อยกเลิก
%@ วิดีโอ%@
%@ วิดีโอ%@ ในรายการ · ห้ามแตะวิดีโอแบบออฟไลน์
%@ วิดีโอ%@ ใช้งานได้%@ โดยไม่ต้องเชื่อมต่อ
%@ วิดีโอ%@ · ใช้ไปแล้ว %@
%@ วิดีโอ
มีการเล่นวิดีโอ %@ รายการระหว่างการบันทึก ตามลำดับ แตะวิดีโอเพื่อเปิดไฟล์
%@ การดู
%@ · %@ — บัญชี › บันทึกของฉัน
%@ · เกินกำหนดเวลาแล้ว
%@ · เลื่อน ↓ เพื่อล็อค
%@ · ลองใหม่ใน %@ วินาที
%@ · แตะเพื่อหยุดชั่วคราว
%@ องค์ประกอบ%@ · %@ จะถูกปลดปล่อย
%@ — แตะเพื่อดำเนินการต่อ
%@ — ล้มเหลวหลังจากพยายาม %@ ครั้ง แตะเพื่อดำเนินการต่อ
%@p · คงไว้เพื่อเลือกคุณภาพ
1 (ปิดการใช้งาน)
1GB (สูงสุด)
กล้อง 1 ตัว
iOS ดั้งเดิม 100% · 0 WebView
100 เมกะไบต์
1 × · ความเร็วปกติ
250 เมกะไบต์
2× ถูกบล็อค · กด + เลื่อน ↓ เป็นเวลา 1×
2× · เลื่อน ↓ เพื่อบล็อก
480p (ประหยัด)
500 เมกะไบต์
720p: การประนีประนอมระหว่างคุณภาพและพื้นที่ (ประมาณ 150–300 MB เป็นเวลา 10 นาที)
การสมัครรับข้อมูล
สมัครรับข้อมูลจาก %@
สมาชิก ✓
สมาชิก
ยินดีต้อนรับ
การเข้าถึงถูกปฏิเสธ
การเข้าถึงกล้องถูกปฏิเสธ ให้สิทธิ์ในการตั้งค่า > เครื่องคิดเลข > กล้อง
เปิดหรือปิดเสียง
เพิ่ม
ที่อยู่อีเมลของบัญชี
แสดงตัวอย่าง
แสดงหรือซ่อนรหัสผ่าน
ไม่สามารถเพิ่มได้
นอกจากนี้เซิร์ฟเวอร์ปฏิเสธ
เพิ่มเฟรมวิดีโอปัจจุบันในการบันทึกขั้นสุดท้าย
เพิ่มในรายการโปรด
เพิ่มลงในเพลย์ลิสต์
เพิ่มในรายการโปรดแล้ว
เพิ่มลงในวิดีโอที่บันทึกไว้
เพิ่มไปที่ “%@”
เพิ่มไปยัง "ดูภายหลัง"
แจ้งเตือนหลังจากปลดล็อคหากตัดการเชื่อมต่อ VPN
แจ้งเตือนหาก VPN ถูกตัดออก
ยกเลิก
ยกเลิกการดาวน์โหลด
ดูตัวอย่าง: แสดง
ดูตัวอย่าง: ซ่อนเร้น
ภาพรวมของกล้อง แตะเพื่อขยาย ลากเพื่อย้าย
รูปร่าง
หลังจากผ่านไป 1 นาที
หลังจากผ่านไป 5 นาที
หลังจากการหยุดชะงัก เกิดข้อผิดพลาด หรือการปิดแอป การดาวน์โหลดจะดำเนินต่อไปจากที่ค้างไว้
กลับ
หยุดการบันทึก
หยุดการบันทึกกล้อง
หยุดที่ท้ายวิดีโอ
ไม่สามารถประกอบได้
เคล็ดลับ: กดด้านซ้ายหรือขวาของวิดีโอเพื่อสลับเป็น 2x จากนั้นปัดลงเพื่อล็อค
อย่างน้อย %@ หลัก
ไม่มี Shorties ในขณะนี้
ไม่มี VPN ที่ใช้งานอยู่
ไม่มี VPN ภายนอกที่ใช้งานอยู่ (Mullvad, NordVPN, Proton…) การเชื่อมต่อของคุณไม่ได้รับการป้องกัน
ไม่พบการสมัครสมาชิกในบัญชีของคุณ
ไม่มีเนื้อหาในส่วนนี้
ไม่มีการบันทึก
ไม่มีการบันทึก
ไม่พบสตรีม
ไม่พบโปรไฟล์
ไม่มีผลลัพธ์วิดีโอ ตรวจสอบการเชื่อมต่อหรือเปลี่ยนเงื่อนไข
ไม่พบอุโมงค์ VPN · แตะเพื่อตรวจสอบอีกครั้ง
ไม่มีการเชื่อมต่ออินเทอร์เน็ต ดาวน์โหลดวิดีโอเพื่อดูแบบออฟไลน์
ไม่ได้รับข้อมูล
ยังไม่พบข้อเสนอแนะ
ไม่มีแนวโน้มในขณะนี้
ไม่มีวิดีโอ
ไม่มีวิดีโอในเพลย์ลิสต์นี้
ไม่มีวิดีโอออฟไลน์
ไม่มีวิดีโอออฟไลน์
ไม่มีวิดีโอเปิดตัวเมื่อเร็วๆ นี้\nวิดีโอจะถูกเพิ่มในประวัติเมื่อคุณเริ่มเล่นเท่านั้น
ไม่มีการจัดอันดับวิดีโอ
ไม่มีวิดีโอที่ได้รับการจัดอันดับสำหรับการบันทึกนี้
ไม่พบวิดีโอสำหรับโปรไฟล์นี้
นอกจากนี้ในวิดีโอนี้ · %@ บัญชี%@
อัตโนมัติ (แนะนำ 720p)
อัตโนมัติ (ขึ้นอยู่กับการเชื่อมต่อ)
อนุญาต Face ID/Touch ID
อนุญาตให้เพิ่มรูปภาพได้ในการตั้งค่า > เครื่องคิดเลข > รูปภาพ
ไปข้างหน้า 1 นาที
ก้าวไปข้างหน้า 10 วินาที
ก่อน
แบนเนอร์ "คุณออฟไลน์อยู่"
แถบสีแดง “ดำเนินการต่อ” และ “ดูต่อ”
ไอโอเอสสีฟ้า
ไม่พบปุ่มสมัครสมาชิกหรือโทเค็นสำหรับโปรไฟล์นี้
📷 ปุ่มในเครื่องเล่น
ล้างแคชรูปภาพแล้ว
กำลังคำนวณเวลาที่เหลือ...
กล้อง
กล้อง %@ ไม่พร้อมใช้งาน
ไม่พบกล้อง %@
กล้องหลัง
กล้องหน้า
กล้องเริ่มต้น
กล้องระหว่างการเล่น
หมวดหมู่
หมวดหมู่: %@
หมวดหมู่: %@
สมาชิกรายนี้เป็นแบบส่วนตัวและไม่ยอมรับการสมัครสมาชิก
เซลล์
การบันทึกนี้จัดทำขึ้นโดยไม่มีการระบุวิดีโอ
iPhone เครื่องนี้ไม่สามารถถ่ายภาพด้วยกล้องทั้งสองตัวได้ในขณะนี้
เปลี่ยนธีม
วิดีโอ MP4 แต่ละรายการจะถูกแบ่งออกเป็นชิ้นๆ โดยดาวน์โหลดแบบขนาน หากเซิร์ฟเวอร์ปฏิเสธ แอปจะกลับไปที่การเชื่อมต่อเพียงอย่างเดียวและลดจำนวนลงหากเซิร์ฟเวอร์อิ่มตัว นำไปใช้กับการดาวน์โหลดในอนาคต
กำลังโหลดเพลย์ลิสต์...
กำลังโหลดเพลย์ลิสต์ของคุณ...
กำลังโหลดคำแนะนำ...
กำลังโหลดแนวโน้ม...
กำลังโหลดโปรไฟล์แบบเต็ม...
กำลังโหลด...
โซ่
หมายเลข %@
การเข้ารหัสไฟล์
เลือกรหัส
ห้า
ชัดเจน
รหัสที่ใช้งานอยู่ · %@
รหัสปัจจุบัน
รหัสการเข้าถึง
รหัสยืนยัน
รหัสไม่ถูกต้อง ลองอีกครั้ง
รหัสไม่ถูกต้อง
เหมือนเซลฟี่เลย
บัญชี
บัญชีที่เชื่อมต่อ: %@\nวิดีโอที่บันทึกไว้ในเครื่องของคุณจะถูกเก็บไว้
บัญชีถูกตัดการเชื่อมต่อ
บัญชี
การรักษาความลับ
ยืนยันรหัส
ยืนยันรหัสปัจจุบันของคุณเพื่อปิดใช้งานการล็อค
เข้าสู่ระบบด้วยที่อยู่อีเมลและรหัสผ่านบัญชีของคุณเพื่อค้นหารายการโปรด เพลย์ลิสต์ การสมัครสมาชิก และประวัติของคุณ
เข้าสู่ระบบเพื่อเข้าถึงส่วนนี้
เข้าสู่บัญชีของคุณในแท็บบัญชีเพื่อสมัครสมาชิก %@
เข้าสู่บัญชีของคุณเพื่อสมัครสมาชิก %@
เชื่อมต่อแล้ว
เชื่อมต่อเรียบร้อยแล้ว
เชื่อมต่อแล้ว · %@
การเชื่อมต่อ
กำลังเชื่อมต่อ...
ไม่สามารถเชื่อมต่อกับกล้องได้ %@
การเชื่อมต่อไม่พร้อมใช้งาน\nตรวจสอบเครือข่ายของคุณแล้วลองอีกครั้ง
การเชื่อมต่อช้า ดาวน์โหลดต่อ...
การเชื่อมต่อขาดหายไป
ต้องเข้าสู่ระบบ
การเชื่อมต่อวิดีโอ
เก็บรหัสการเข้าถึงและบัญชีของคุณไว้
ดำเนินการต่อ
ดูต่อครับ
สำเนา
คัดลอกลิงก์
สีเน้น
ปิดเสียงตามค่าเริ่มต้นเมื่อเปิดเครื่องเล่น
ผู้สร้าง
ไม่สามารถสร้างได้
สร้าง (ส่วนตัว)
สร้าง (สาธารณะ)
สร้างเพลย์ลิสต์ส่วนตัวและเพิ่มวิดีโอนี้ลงไป
โอเค เราจะแสดงให้คุณเห็นน้อยลง
ในวิดีโอนี้ · %@ บัญชี%@
ในการเรนเดอร์ครั้งสุดท้าย: %@
กลับมาออนไลน์อีกครั้ง
ขอคำยืนยันก่อนที่จะดาวน์โหลดนอก Wi-Fi
สอง
มีจำหน่ายแบบออฟไลน์
ใช้ได้ออฟไลน์✓
มีจำหน่ายแบบออฟไลน์
ใช้งานออฟไลน์ได้ · โดยไม่ต้องใช้ VPN
แบ่ง
ข้อมูล %@
ข้อมูลมือถือ
ระยะเวลา %@
ระยะเวลาขั้นต่ำ: %@ นาที
ระยะเวลาขั้นต่ำ
จุดเริ่มต้น
เริ่มต้นที่ %@
การถอดรหัสวิดีโอ
การถอดรหัสของกล้องทั้งสองตัว
การถอดรหัสและการประกอบกล้องทั้งสองตัว
การถอดรหัส: %@
ตัดการเชื่อมต่อแล้ว
มีอยู่แล้วในบัญชี › วิดีโอออฟไลน์
ใช้งานแบบออฟไลน์ได้แล้ว
เริ่มต้นที่ 480p เพื่อหลีกเลี่ยงการตัดต่อ
เริ่มวิดีโอทันทีที่โปรแกรมเล่นเปิดขึ้น
ยกเลิกการสมัครจาก %@
พิการ
ปิดการใช้งาน: “ภาพยนตร์” ยังคงอยู่ในเมนู (กดตรงกลาง)
ปลดล็อคด้วย Face ID หรือ Touch ID
ปลดล็อคแอพ
ความคืบหน้าการอ่านที่ชัดเจน
ล้างรายการ
ล้างเลขตัวสุดท้าย
เอฟเฟกต์กระจก (กล้องหน้า)
พักสายไว้
กำลังรอ (กำลังเล่นอยู่)
กำลังรอเครือข่าย — ดำเนินการต่ออัตโนมัติ
กำลังรอเครือข่าย...
อยู่ระหว่างดำเนินการ
ในคิว
หยุดชั่วคราวระหว่างการเล่น — เล่นต่ออัตโนมัติ
เมื่อหยุดชั่วคราว · %@
การลงทะเบียนของ %@
อยู่ระหว่างการลงทะเบียน %@
ไม่ได้บันทึกการบันทึก
บันทึกที่บันทึกไว้
บันทึกที่ถูกลบ
บันทึก
บันทึกลงในรูปถ่าย
บันทึกลงในรูปภาพใช่ไหม
บันทึกเสียง (ไมค์)
บันทึกไว้ในรูปภาพ
ป้อนรหัส 6 หลักที่ส่งไปที่ %@
ข้อผิดพลาด
ข้อผิดพลาด HTTP %@
เกิดข้อผิดพลาดในการอ่านสตรีม
ข้อผิดพลาดของเครือข่าย (%@)
พื้นที่เก็บข้อมูลไม่เพียงพอสำหรับการถ่ายทำ (พื้นที่ว่างน้อยกว่า 500 MB)
พื้นที่เก็บข้อมูลไม่เพียงพอ - เพิ่มพื้นที่ว่าง จากนั้นแตะเพื่อดำเนินการต่อ
ต้องใช้รหัส
ไม่สามารถส่งออกได้
นิพจน์ก่อนหน้า
ที่ชื่นชอบ
รายการโปรดที่เป็นไปไม่ได้: %@
รายการโปรด ✓
รายการโปรด
ปิด
รูปร่าง
ไฟล์เข้ารหัสที่ไม่สามารถอ่านได้
ไม่พบไฟล์ — แตะเพื่อดาวน์โหลดซ้ำ
ไม่พบไฟล์ที่ดาวน์โหลด
แบบมีสาย
ภาพยนตร์: %@
iPhone นี้ไม่รองรับการถ่ายภาพด้วยกล้องทั้งสองตัวพร้อมกัน (iPhone XS/XR หรือใหม่กว่า)
ถ่ายภาพยนตร์ขณะเล่น
ถ่ายภาพยนตร์ระหว่างการเล่น — ตอนนี้กล้องจะเปิดเท่านั้น
ตัวกรอง
ทำให้หน้าจอเบลอเมื่อคุณออกจากแอป
ทำให้การเลื่อนดูตารางต่างๆ ราบรื่นยิ่งขึ้น
สตรีมวิดีโอไม่พร้อมใช้งาน
รักษาความเร็วนี้ไว้สำหรับ Shorties ทั้งหมด
ท่าทาง (ผู้เล่นและตัวเตี้ย): กดด้านหนึ่งของวิดีโอค้างไว้ → 2× เลื่อนลงโดยไม่ปล่อย → 2× ถูกบล็อก เมื่อถูกบล็อคแล้ว การกดค้างไว้อีกครั้งจะไม่เปลี่ยนแปลงอะไร กดค้างไว้อีกครั้งแล้วเลื่อนลง → กลับไปที่ 1× กดตรงกลาง → เมนูความเร็ว ผู้เล่น: แตะสองครั้งทางซ้าย/ขวา → −10 s / +10 s (สะสม) แตะสองครั้งตรงกลาง → เต็มหน้าจอ Shorties: ปัดไปทางซ้าย → โปรไฟล์ผู้สร้าง
HD: เปิดใช้งานแล้ว
HD: ปิดการใช้งาน
HLS: ไม่มีการไหล
ประวัติศาสตร์
ออฟไลน์
ออฟไลน์ · ไม่ต้องเชื่อมต่อ
ออฟไลน์ · วิดีโอที่คุณดาวน์โหลด
แปด
ID เพลย์ลิสต์ไม่ถูกต้อง
ข้อมูลรับรองไม่ถูกต้อง
รูปภาพข้างในรูปภาพ (PiP)
ไม่สามารถเปิดกล้องได้ %@
ไม่สามารถโหลดโปรไฟล์นี้ได้\nดึงลงเพื่อลองอีกครั้ง
ไม่สามารถโหลด Shorties ได้\nตรวจสอบการเชื่อมต่อของคุณ
ไม่สามารถสร้างเพลย์ลิสต์ได้
ไม่สามารถเข้าถึงเซิร์ฟเวอร์การเชื่อมต่อ
ไม่สามารถดึงสตรีมวิดีโอได้ %@
รวมวิดีโอที่ดู
รวมวิดีโอที่ดู: %@
ฝัง
iOS ถูกขัดจังหวะ
ไม่พบโทเค็นความปลอดภัยในหน้าเข้าสู่ระบบ
กล้องไม่สามารถเริ่มทำงานได้
กล้องจะเปิดหลังจากที่คุณเลือกแล้วเท่านั้น
รายการ "ลงทะเบียน" ว่างเปล่าแล้ว
คำขอการรับรองความถูกต้องล้มเหลว
วิดีโอที่กำลังเล่นอยู่จะถูกเพิ่มลงในการบันทึกของคุณ (ทุกอย่างจะยังคงอยู่ในแอป) นำไปใช้กับการบันทึกถัดไป
ไม่สามารถเพิ่มวิดีโอได้
ไม่สามารถเตรียมวิดีโอได้
วิดีโอจะถูกคัดลอกไปยังคลังรูปภาพของ iPhone ซึ่งจะไม่ได้รับการปกป้องโดยการล็อคเครื่องคิดเลขอีกต่อไป
วิดีโอสั้นเกินไปหรือกล้องถูกขัดจังหวะ
เล่นวิดีโอในโหมดปิดเสียง
ไม่พบไฟล์สำหรับวิดีโอนี้
ไฟล์จะถูกแบ่งออกเป็นส่วนที่อัปโหลดพร้อมกัน (เช่น Prism/IDM) เร็วขึ้นเมื่อเซิร์ฟเวอร์จำกัดการเชื่อมต่อแต่ละครั้ง
ไม่พบไฟล์
โหมดการเชื่อมต่อต่ำ (การตั้งค่า) บังคับ 480p
เซิร์ฟเวอร์ปฏิเสธการดำเนินการ
บริกรปฏิเสธรายการโปรด
เซิร์ฟเวอร์ปฏิเสธการดาวน์โหลดเป็นชิ้น ๆ
เล่นอัตโนมัติ
ไม่สามารถเล่นแบบออฟไลน์ได้ %@
ไม่สามารถอ่านได้
ไม่สามารถอ่านได้ %@
การเล่นวิดีโอ
วิดีโอ %@ รายการ%@ ที่บันทึกไว้%@ ในอุปกรณ์นี้จะถูกลบออก (รายการโปรดออนไลน์ของคุณจะไม่ได้รับผลกระทบ)
ทั้งคู่
กล้องทั้งสองตัว
กล้องคู่: iPhone นี้ไม่รองรับ
รหัสทั้งสองไม่ตรงกัน เริ่มต้นใหม่อีกครั้ง
ได้รับการจัดอันดับสูงสุด
ตัวเลือกการเล่นและการแสดงผลจะกลับสู่ค่าเริ่มต้น รหัสการเข้าถึงของคุณและบัญชีของคุณจะยังคงเหมือนเดิม
มีผู้ชมมากที่สุด
การดาวน์โหลดดำเนินต่อไปตามปกติ
วิดีโอที่ดาวน์โหลดสามารถเล่นแบบออฟไลน์ได้จากบัญชี > วิดีโอออฟไลน์ พวกเขายังคงอยู่ในแอพ (มองไม่เห็นในรูปถ่าย) ได้รับการเข้ารหัส (AES-256) ภายใต้ชื่อที่เป็นกลาง และได้รับการปกป้องด้วยการล็อค การดาวน์โหลดอัจฉริยะ: การดาวน์โหลดจะดำเนินต่อไปในเบื้องหลัง ดำเนินการต่อด้วยตัวเองหลังจากหยุดพักหรือหากแอปปิด และให้ความสำคัญกับวิดีโอที่คุณกำลังรับชมอยู่ (ทีละรายการเท่านั้นที่มีลำดับความสำคัญต่ำ หรือหยุดชั่วคราวหากการเชื่อมต่ออ่อน) การเชื่อมต่อหลายรายการ: วิดีโอแต่ละรายการจะถูกดาวน์โหลดทีละหลายส่วนเพื่อให้ทำงานได้เร็วขึ้น
ฟรี
ฟรี · %@ หลัก
ฟรี %@
เพิ่มหน่วยความจำ RAM และแคชของดิสก์
คัดลอกลิงก์แล้ว
ลิงก์สมัครสมาชิกไม่พร้อมใช้งานสำหรับโปรไฟล์นี้
ลิงก์เพลย์ลิสต์ไม่พร้อมใช้งาน
ลิงก์หมดอายุ (HTTP %@)
ลิงก์หมดอายุ ขอลิงก์ใหม่
อ่าน
อ่านตั้งแต่ต้น.
อ่านและภาพยนตร์
อ่านแบบออฟไลน์
เล่นวิดีโอ
ความยาวรหัส
ความยาวอิสระ: %@ ถึง %@ หลัก จากนั้นแตะ ✓ เมื่อเปิดคุณจะต้องแตะ ✓ ด้วย
แม้กระทั่งซ่อนหน้าจอการป้อนรหัสเมื่อเปิดตัว
ซ่อนในมัลติทาสกิ้งของ iOS
ซ่อนหรือแสดงตัวอย่าง
บันทึกของฉัน
วิดีโอของฉันออฟไลน์
หยุดชั่วคราว
ไมโครโฟนถูกปฏิเสธ: วิดีโอจะถูกบันทึกโดยไม่มีเสียง
ได้รับการจัดอันดับดีที่สุด
ภาพขนาดย่อที่แนะนำ · เลื่อนได้ไม่จำกัด
โหมดการเชื่อมต่อที่อ่อนแอ
เปลี่ยนรหัสผ่าน
โมเดล
บัญชีของฉัน
รหัสผ่าน
คูณ
อย่าเปลี่ยนแปลงอะไร
เก้า
ชื่อเพลย์ลิสต์
เลขที่
ไม่ได้เชื่อมต่อ
ไม่รองรับ iPhone เครื่องนี้
ไม่ครับ กล้องเท่านั้น
บันทึก
คะแนนขั้นต่ำ: %@
คะแนนขั้นต่ำ
ลิงค์ใหม่
ลิงค์ใหม่…
ข่าววันนี้
ใหม่
เพลย์ลิสต์ใหม่
กำลังเปิด...
เปิดการตั้งค่า
เปิดโดยตรงบนเครื่องคิดเลข
เปิดไฟล์
เปิดไฟล์วิดีโอ
เปิดวิดีโอ
เปิดโปรไฟล์ของ %@
เปิดการตั้งค่า iOS VPN
หน้าวิดีโอ: %@
หน้าวิดีโอไม่พร้อมใช้งาน
หน้าวิดีโอหรือโทเค็นไม่พร้อมใช้งาน
ตามค่าเริ่มต้น
การตั้งค่า
แบ่งปัน
แบ่งปัน…
ไม่มีการเชื่อมต่อ
ไม่มีการเชื่อมต่ออินเทอร์เน็ต
ไม่สนใจ
ย้ายไปที่ถัดไปโดยอัตโนมัติ
ระหว่างวิดีโอ %@ รายการ
ระหว่าง (หรือก่อน) ดูวิดีโอ ให้แตะปุ่ม 📷 เพื่อถ่ายด้วยกล้องหน้า กล้องหลัง หรือทั้งสองอย่าง กล้องจะเปิดเมื่อคุณขอให้เปิดเท่านั้น
ในขณะที่ใช้แอพ
ระหว่างอ่านหนังสือ
ระหว่าง “%@”
ความเกี่ยวข้อง
หน้าต่างขนาดเล็กที่สามารถเคลื่อนย้ายได้ระหว่างการบันทึก
เพลย์ลิสต์ด่วนของบัญชี
อีกต่อไป
อีกต่อไป
มากหรือน้อย
ล่าสุด
มีผู้ชมมากที่สุด
เป็นที่นิยม
สำหรับคุณ
เปอร์เซ็นต์
ส่วนตัว
โปรไฟล์ของ @%@
ล้างความคืบหน้าในการอ่านแล้ว
เสนอวิดีโอที่คุณดาวน์โหลดเมื่อการเชื่อมต่อขาดหาย
นำเสนอบนหน้าจอรหัสเท่านั้น
นำเสนอเป็นเมนูแรก �� กล้องจะเปิดเฉพาะเมื่อคุณแตะ "ฟิล์ม"
ป้องกันการเปิดแอปพลิเคชัน
ดาวน์โหลดล่วงหน้า
ดาวน์โหลดล่วงหน้า (บัฟเฟอร์)
กำลังโหลดภาพขนาดย่อล่วงหน้า
รีเซ็ตการตั้งค่าแล้ว
กำลังเตรียมการเชื่อมต่อ...
กำลังเตรียมดาวน์โหลด...
การตระเตรียม…
ป้องกันการใช้ข้อมูลมือถือ
เผยแพร่เมื่อ %@
คุณภาพ: %@น
คุณภาพ: 480p (การเชื่อมต่ออ่อน)
คุณภาพ: อัตโนมัติ
คุณภาพการบันทึก
คุณภาพของชอร์ตี้
คุณภาพของการดาวน์โหลด
คุณภาพการดาวน์โหลด
คุณภาพวิดีโอที่ต้องการ
เมื่อคุณเริ่มวิดีโอ การดาวน์โหลดแบบออฟไลน์จะคงลำดับความสำคัญในการเล่นไว้ จากนั้นจึงเล่นต่อด้วยตนเอง
จำนวนวิดีโอสูงสุดที่ดาวน์โหลดล่วงหน้าและเก็บไว้ในอุปกรณ์ ยิ่งมีขนาดใหญ่เท่าใด การเชื่อมต่อที่ช้าก็จะยิ่งลดลงเท่านั้น
สี่
รีเฟรชเซสชัน
รีเฟรชกางเกงขาสั้น
สโลว์โมชั่นระหว่างการเล่น
เพื่อชะลอความเร็ว
อันดับ
ครอบตัดแถบสีดำ 16:9
วิจัย
ค้นหาวิดีโอ ดาว ช่อง...
การค้นหาที่แนะนำ
เริ่มจากจุดเริ่มต้น
เชื่อมต่ออินเทอร์เน็ตอีกครั้งเพื่อดาวน์โหลดต่อ
ย้อนกลับไป 10 วินาที
เติมหน้าจอ
เปลี่ยนชื่อ
เล่นวิดีโอแต่ละรายการต่อที่ตำแหน่งสุดท้าย (ปุ่มเริ่มใหม่)
เพื่อดำเนินการต่อ
เริ่มจากจุดเริ่มต้น
ดำเนินการต่อจากจุดที่ฉันค้างไว้
ดำเนินการต่อที่ %@
ดำเนินการต่อหลังจากปิดแอป...
ดำเนินการต่ออัตโนมัติ
ดำเนินการต่อที่ %@ · เริ่มต้นใหม่อีกครั้ง
เริ่มต้นใหม่…
ลบแถบสีดำบนภาพขนาดย่อ 4:3
ลบออกจากรายการโปรด
ลบออกจากรายการโปรดแล้ว
ลบออกจากวิดีโอที่บันทึกไว้
กลับ
การตอบสนองแบบสัมผัส
ดาวน์โหลดซ้ำ
ตรวจสอบอีกครั้ง
สีแดงคอรัล
ปฏิกิริยา
ล่าสุด
ลองอีกครั้ง
การตั้งค่า
การตั้งค่า VPN
รีเซ็ต
รีเซ็ตการตั้งค่า
รีเซ็ตการตั้งค่าใช่ไหม
การตอบสนองที่ไม่คาดคิดจากเซิร์ฟเวอร์การเชื่อมต่อ
เครือข่ายไม่เสถียร
ผลลัพธ์
สมัครสมาชิก
ใช้กับกล้องตัวเดียว สำหรับกล้องทั้งสองตัว: สูงสุด 720p
การป้อนรหัส
ขั้นแรกให้ป้อนรหัสปัจจุบันของคุณ
ป้อนรหัส %@ หลัก มันจะได้รับการตรวจสอบโดยอัตโนมัติ
ป้อนคำหรือปัดไปที่ "บัญชี" เพื่อสำรวจดารา นางแบบ และช่องต่างๆ
ป้อนรหัสของคุณเพื่อเปิดแอป
กรอกรหัสของคุณแล้วแตะ ✓
ป้อนหมายเลข %@ ของคุณอีกครั้ง
ป้อนรหัสของคุณอีกครั้ง จากนั้นแตะ ✓
สำรองข้อมูล...
เข้าสู่ระบบ
ลงชื่อเข้าใช้บัญชี
ออกจากระบบ
ออกจากระบบ?
ออกจากระบบบัญชี
ยกเลิกการสมัคร
เชื่อมต่อใหม่
ส่วนที่ดาวน์โหลดล่วงหน้า (สูงสุด %@)
เซเว่น
เซิร์ฟเวอร์: HTTP %@
เซิร์ฟเวอร์ไม่ว่าง (HTTP %@)
เซสชันและคุกกี้ซิงโครไนซ์
เซสชันหมดอายุ — เข้าสู่ระบบอีกครั้งในแท็บบัญชี
มืด
เสียงตัด
เสียงไมโครโฟน
เสียงไมโครโฟน: เปิด
เสียงไมโครโฟน: ปิดเสียง
เอาต์พุตวิดีโอไม่พร้อมใช้งาน (กล้อง %@)
ลบ
ดาราและนางแบบ
เป็นไปตามการตั้งค่าอุปกรณ์
ลบ
ลบการบันทึกนี้ใช่ไหม
ลบการดาวน์โหลด
ลบการดาวน์โหลดใช่ไหม
ลบวิดีโอที่บันทึกไว้ใช่ไหม
ลบบันทึกทั้งหมด
ลบบันทึกทั้งหมดใช่ไหม
ลบวิดีโอออฟไลน์ทั้งหมด
ลบวิดีโอทั้งหมดแบบออฟไลน์ใช่ไหม
บนการ์ดวิดีโอ ให้แตะ "ดาวน์โหลดออฟไลน์" (กดค้างไว้เพื่อเลือกคุณภาพ) ใน Shorties: กดตรงกลางหน้าจอค้างไว้ › “ดาวน์โหลดออฟไลน์”\n\nวิดีโอที่ดาวน์โหลดไว้สามารถเล่นได้โดยไม่ต้องเชื่อมต่อ
ระบบ
แท็ก: %@
บัฟเฟอร์วิดีโอว่างเปล่า
เทรนด์
เทรนด์วันนี้
ทดสอบเครื่องคำนวณ Lure
แตะวิดีโอเพื่อเปิดไฟล์
แตะเพื่ออ่านแบบออฟไลน์ · ปัดไปทางซ้ายเพื่อลบ · กดค้างไว้เพื่อดูตัวเลือกเพิ่มเติม
แตะเพื่อหยุดชั่วคราว
แตะเพื่อดำเนินการต่อ
อยู่ในโหมดชัดเจนเสมอ
อยู่ในโหมดมืดเสมอ
ทั้งหมด
การดาวน์โหลดทั้งหมดจะถูกหยุดชั่วคราวระหว่างการเล่น จากนั้นจึงดาวน์โหลดต่อด้วยตนเอง
เคลียร์ทั้งหมด
หยุดทุกอย่างชั่วคราว
เอามันทั้งหมดกลับมา
ลบทั้งหมด
ทั้งหมด
จัดเรียง: %@
จัดเรียงตาม
สาม
ดาวน์โหลดวิดีโอที่เหลือล่วงหน้า — เหมาะสำหรับการเชื่อมต่อที่อ่อนแอ
ไม่สามารถดาวน์โหลด HLS บนอุปกรณ์นี้
ยกเลิกการดาวน์โหลดแล้ว
อยู่ระหว่างการดาวน์โหลด
การดาวน์โหลดถูกขัดจังหวะ — แตะเพื่อดำเนินการต่อ
เริ่มดาวน์โหลด · บัญชี › วิดีโอออฟไลน์
เริ่มการดาวน์โหลด · ค้นหาได้ในบัญชี › วิดีโอออฟไลน์
ลบการดาวน์โหลดแล้ว
ดาวน์โหลดขณะเล่น
ดาวน์โหลด... %@
ดาวน์โหลด
ดาวน์โหลดออฟไลน์
ดาวน์โหลดแบบออฟไลน์ (%@p)
ดาวน์โหลดแล้ว · %@
URL การตรวจสอบสิทธิ์ไม่ถูกต้อง
URL เข้าสู่ระบบไม่ถูกต้อง
URL บุ๊กมาร์กไม่ถูกต้อง
URL ไม่ถูกต้อง
ก
ดาวน์โหลดครั้งละหนึ่งรายการเท่านั้น มีลำดับความสำคัญต่ำระหว่างการเล่น
เพียงการเชื่อมต่อเดียว…
เฉพาะวิดีโอ HD ตามค่าเริ่มต้น
ใช้ที่อยู่อีเมลบัญชีของคุณ (ไม่ใช่ชื่อเล่น) เพื่อเข้าสู่ระบบ
เชื่อมต่อ VPN
เชื่อมต่อ VPN ✓
ตัด VPN
ยกเลิกการเชื่อมต่อ VPN แล้ว
ยกเลิกการเชื่อมต่อ VPN · มีวิดีโอแบบออฟไลน์อยู่
VPN ภายนอก
จำเป็นต้องมีการตรวจสอบความถูกต้องแบบสองปัจจัย
เพื่อตรวจสอบ
ตรวจสอบรหัส
รหัสล็อค
ปิดการใช้งานรหัสล็อค
ล็อคเลย
โปรดตั้งชื่อเพลย์ลิสต์
โปรดป้อนที่อยู่อีเมลที่เชื่อมโยงกับบัญชีของคุณ (ไม่ใช่ชื่อเล่น)
กรุณากรอกรหัสที่ได้รับ
กรุณากรอกที่อยู่อีเมลและรหัสผ่านของคุณ
ล้างรายการ "ที่บันทึกไว้"
ล้างแคชรูปภาพ
ล้างบัฟเฟอร์วิดีโอ
วีดีโอ
เพิ่มวิดีโอลงในเพลย์ลิสต์แล้ว
วิดีโอต้นฉบับ
กล้องวิดีโอขนาดใหญ่ + ภาพขนาดย่อ
วิดีโอแบบดึงเข้า
วิดีโอออฟไลน์
วิดีโอไม่พร้อมใช้งาน
อัปโหลดวิดีโอแล้ว
วิดีโอ
วิดีโอต้นฉบับ
วิดีโอโปรไฟล์
วิดีโอออฟไลน์
นำวิดีโอออฟไลน์ออกแล้ว
วิดีโอออฟไลน์ การบันทึก ภาพขนาดย่อ และแคชเข้ารหัส (AES-256) โดยมีกุญแจเก็บไว้ในพวงกุญแจของ iPhone เครื่องนี้ ชื่อไฟล์ที่เป็นกลาง: ไม่มีอะไรสามารถอ่านได้โดยการค้นหาไฟล์แอป
วิดีโอท้องถิ่นถูกลบออก
วีดีโอ ดารา นางแบบ ช่อง...
สีม่วง
จุดทศนิยม
ความเร็ว
ความเร็วในการอ่าน
ความเร็วและตัวเลือก
ดู
ดูไฟล์
ชมวิดีโอต้นฉบับ
ดูโปรไฟล์
ดูวิดีโอต้นฉบับ (%@)
ดูวิดีโอของฉันแบบออฟไลน์
วิดีโอที่คุณบันทึกไว้จะปรากฏที่นี่\nเข้าสู่ระบบเพื่อค้นหารายการโปรดของบัญชีของคุณ
วิดีโอและรหัสผ่านที่บันทึกไว้ในเครื่องของคุณจะถูกเก็บไว้
วิดีโอที่บันทึกไว้ในเครื่องของคุณจะถูกเก็บรักษาไว้
VPN ภายนอกของคุณเพิ่งยกเลิกการเชื่อมต่อ การเชื่อมต่อของคุณไม่ได้รับการปกป้องอีกต่อไป
การเชื่อมต่อของคุณต้องผ่าน VPN อีกครั้ง
คุณไม่ได้ใช้ Wi-Fi ดาวน์โหลดต่อไป?
คุณไม่ได้ใช้ Wi-Fi วิดีโอ 720p มักจะมีน้ำหนัก 150 ถึง 300 MB ดาวน์โหลดรึยัง?
คุณออฟไลน์อยู่
คุณออฟไลน์อยู่ — วิดีโอที่ดาวน์โหลดของคุณยังคงใช้งานได้
จำนวนการดู
การยืนยัน...
ตรวจสอบเมื่อเปิด
Wi-Fi ที่รวดเร็ว: ดาวน์โหลดครั้งเดียวโดยมีลำดับความสำคัญต่ำ การเชื่อมต่อที่อ่อนแอ การโหลดมือถือหรือวิดีโอ: หยุดชั่วคราว เล่นต่อเมื่อสิ้นสุดการเล่น
ศูนย์
กลับ
การคำนวณเวลาที่เหลืออยู่...
เครื่องคิดเลขตรวจสอบว่า VPN ภายนอกทำงานอยู่ (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN ฯลฯ ) การตรวจสอบจะดำเนินการในเบื้องหลังเมื่อเปิด แม้กระทั่งก่อนที่จะปลดล็อคก็ตาม การแจ้งเตือนจะปรากฏขึ้นทันทีหลังจากการปลดล็อค ไม่มีข้อความหากเชื่อมต่อ VPN แล้ว
โซ่
เรียบร้อยแล้ว
กำลังอ่านอยู่
เหลืออีก %@ นาที
ส่วนที่เหลือ %@ นาที %@ วินาที
ส่วนที่เหลือ %@
ส่วนที่เหลือ %@ ชม. %@
อยู่มากกว่าหนึ่งวัน
วิดีโอ
วิดีโอ
ในการเปิดแต่ละครั้ง
จุดเด่น
เกี่ยวกับ
ดูภายหลัง
ความล้มเหลว
ล้มเหลว: %@
การเข้าสู่ระบบล้มเหลว
การตรวจสอบรหัสล้มเหลว
การดาวน์โหลดล้มเหลว
การไหลล้มเหลว
ล้มเหลว — ลองอีกครั้ง
ไม่สามารถเขียนได้ (พื้นที่เก็บข้อมูล?) — แตะเพื่อดำเนินการต่อ
เท่ากัน
มรกต
สถานะ
สถานะ VPN
สถานะบัญชี
▶︎ %@ วิดีโอต้นฉบับ
▶︎ 1 วิดีโอต้นฉบับ
🔒 กล้องและไมโครโฟนไม่เคยเปิดขึ้นมาเอง: เฉพาะเมื่อคุณแตะ 📷 “ฟิล์ม” (ก่อนหรือระหว่างวิดีโอ) ป้าย REC สีแดงจะยังคงมองเห็นได้ในขณะที่ใช้งานอยู่ และการบันทึกจะหยุดโดยอัตโนมัติหากคุณออกจากวิดีโอ แอพเข้าสู่พื้นหลัง หรือล็อค วิดีโอจะอยู่ในแอพ มีการเข้ารหัส อยู่นอก iCloud ไม่เคยส่งผ่านอินเทอร์เน็ตหรือเพิ่มไปยังแอพรูปภาพโดยไม่ได้รับความยินยอมจากคุณ
🔒 ส่วนตัว: จัดเก็บในแอปเท่านั้น เข้ารหัสโดย iOS ไม่เคยส่งทางอินเทอร์เน็ตหรือเพิ่มลงในรูปภาพโดยไม่ได้รับความยินยอมจากคุณ และได้รับการปกป้องด้วยการล็อค
ภาษาอินเทอร์เฟซ
ภาษา
แปลชื่อวิดีโอ
ชื่อวิดีโอได้รับการแปลผ่านทางอินเทอร์เน็ต (Google Translate) อินเทอร์เฟซที่เหลือได้รับการแปลในเครื่องโดยไม่มีการเชื่อมต่อ
เปลี่ยนภาษา
นำมาใช้
ภาษาประยุกต์
ภาษาฝรั่งเศส
ระบบ (%@)
อินเทอร์เฟซได้รับการแปลในเครื่อง (ไม่จำเป็นต้องเข้าสู่ระบบ) เฉพาะชื่อวิดีโอเท่านั้นที่สามารถแปลได้ทางอินเทอร์เน็ตหากเปิดใช้งานตัวเลือกนี้
อัตโนมัติ
ปกติ
หยุดพัก
เพลย์ลิสต์
เพลย์ลิสต์
ข้อเสนอแนะ
เวอร์ชัน
สูงสุด
ขาสั้น
ขาสั้น
ดาว
สนับสนุนโปรเจกต์
สนับสนุนฉันบน Ko-fi
GitHub ของฉัน
ขอบคุณสำหรับการสนับสนุน ❤️
"""#,
        "vi": #"""
\n%@ có sẵn trên iPhone
  Thành viên  
  🏆 Đạt giải thưởng  
 (không được hỗ trợ)
 (khuyến khích)
 Chạm vào ✓ để xác nhận.
 · giảm dữ liệu
 · theo mặc định
%@ KB/giây
%@ MB
%@ MB/giây
%@ k lượt xem
%@ triệu lượt xem
%@ MB
%@ MB/giây
%@ Đi
%@ (bộ đệm)
%@ người đăng ký
%@ được hiển thị
%@ bị chặn · trượt ↓ để quay lại 1×
%@ bị chặn · nhấn + trượt ↓ trong 1×
%@ phiên bản thử nghiệm (%@)
%@ số
%@ kết nối
%@ đang chờ
đang tiến hành %@
đang tiến hành %@ (%@)
%@ đang tạm dừng
bản ghi %@%@ · %@
%@ sẽ được phát hành.
%@ sẽ được phát hành. Hành động dứt khoát.
Đã nhập %@ trong số %@ chữ số
%@ đã khóa · chạm để hủy
%@ video%@
%@ video%@ trong danh sách · không chạm vào video ngoại tuyến
%@ video%@ khả dụng%@ mà không cần kết nối.
%@ video%@ · %@ đã được sử dụng
%@ video
%@ video được phát trong khi ghi theo thứ tự. Nhấn vào một video để mở tệp của nó.
%@ lượt xem
%@ · %@ — Tài khoản > Bản ghi của tôi
%@ · đã vượt quá thời hạn
%@ · trượt ↓ để khóa
%@ · lần thử mới sau %@ giây
%@ · nhấn để tạm dừng
%@ phần tử%@ · %@ sẽ được giải phóng.
%@ — chạm để tiếp tục.
%@ — không thành công sau %@ lần thử, chạm để tiếp tục.
%@p · duy trì để chọn chất lượng
1 (bị vô hiệu hóa)
1 GB (tối đa)
1 máy ảnh
iOS gốc 100% · 0 WebView
100MB
1× · tốc độ bình thường
250 MB
2× bị chặn · nhấn + trượt ↓ để có 1×
2× · trượt ↓ để chặn
480p (Kinh tế)
500MB
720p: sự cân bằng tốt giữa chất lượng và dung lượng (≈ 150–300 MB trong 10 phút).
Đăng ký
Đã đăng ký %@
Người đăng ký ✓
Người đăng ký
Chào mừng
Quyền truy cập bị từ chối
Truy cập máy ảnh bị từ chối. Cho phép nó trong Cài đặt > Máy tính > Máy ảnh.
Bật hoặc tắt âm thanh
Thêm vào
Địa chỉ email tài khoản
Hiển thị bản xem trước
Hiển thị hoặc ẩn mật khẩu
Không thể thêm
Việc bổ sung bị máy chủ từ chối.
Thêm khung hình video hiện tại vào bản ghi cuối cùng.
Thêm vào mục yêu thích
Thêm vào danh sách phát
Đã thêm vào mục yêu thích
Đã thêm vào video đã ghi
Đã thêm vào “%@”
Đã thêm vào “Xem sau”
Cảnh báo sau khi mở khóa nếu VPN bị ngắt kết nối
Cảnh báo nếu VPN bị ngắt
Hủy bỏ
Hủy tải xuống
Xem trước: được hiển thị
Xem trước: ẩn
Tổng quan về máy ảnh. Chạm để phóng to, kéo để di chuyển.
Vẻ bề ngoài
Sau 1 phút
Sau 5 phút
Sau khi bị gián đoạn, xảy ra lỗi hoặc đóng ứng dụng, quá trình tải xuống sẽ tiếp tục ở nơi nó dừng lại.
Mặt sau
Dừng ghi
Dừng ghi hình camera
Dừng ở cuối video
Không thể tập hợp
Mẹo: Giữ bên trái hoặc bên phải video để chuyển sang 2x, sau đó vuốt xuống để khóa.
Ít nhất %@ chữ số.
Hiện tại không có Shorties nào.
Không có VPN hoạt động
Không có VPN bên ngoài hoạt động (Mullvad, NordVPN, Proton…). Kết nối của bạn không được bảo vệ.
Không tìm thấy đăng ký trên tài khoản của bạn.
Không có nội dung trong phần này.
Không ghi âm
Không có ghi âm.
Không tìm thấy luồng nào
Không tìm thấy hồ sơ nào.
Không có kết quả video. Kiểm tra kết nối hoặc thay đổi thuật ngữ.
Không phát hiện thấy đường hầm VPN nào · nhấn để kiểm tra kỹ
Không có kết nối internet. Tải video để xem ngoại tuyến.
Không nhận được dữ liệu
Chưa tìm thấy đề xuất nào.
Không có xu hướng có sẵn tại thời điểm này.
Không có video
Không có video nào trong danh sách phát này.
Không có video ngoại tuyến
Không có video ngoại tuyến.
Gần đây không có video nào được phát hành.\nMột video chỉ được thêm vào lịch sử khi bạn bắt đầu phát video đó.
Không có video nào được xếp hạng
Không có video nào được xếp hạng cho bản ghi này
Không tìm thấy video nào cho hồ sơ này.
Cũng trong video này · %@ tài khoản%@
Tự động (khuyên dùng 720p)
Tự động (tùy thuộc vào kết nối)
Cho phép Face ID/Touch ID
Cho phép thêm ảnh vào Cài đặt > máy tính > Ảnh.
Đi tiếp 1 phút
Tiến về phía trước 10 giây
Trước
Biểu ngữ “Bạn đang ngoại tuyến”
Thanh màu đỏ, “Tiếp tục” và “Tiếp tục xem”
iOS màu xanh
Không tìm thấy nút đăng ký hoặc mã thông báo cho hồ sơ này.
nút 🎥 trong trình phát
Đã xóa bộ nhớ đệm hình ảnh.
Đang tính thời gian còn lại…
Máy ảnh
Máy ảnh %@ không khả dụng.
Không tìm thấy máy ảnh %@.
Camera sau
Camera trước
Máy ảnh mặc định
Máy ảnh trong khi phát lại
Loại
Danh mục: %@
Danh mục: %@
Thành viên này là riêng tư và không chấp nhận đăng ký.
Di động
Bản ghi này được thực hiện mà không có video được xác định.
IPhone này hiện không thể chụp bằng cả hai camera.
Thay đổi chủ đề
Mỗi video MP4 được chia thành nhiều phần được tải xuống song song. Nếu máy chủ từ chối, ứng dụng sẽ quay lại kết nối một mình và giảm số lượng nếu máy chủ bão hòa. Áp dụng cho các lượt tải xuống trong tương lai.
Đang tải danh sách phát…
Đang tải danh sách phát của bạn…
Đang tải đề xuất…
Đang tải xu hướng…
Đang tải toàn bộ hồ sơ…
Đang tải…
Dây chuyền
Số %@
Mã hóa tập tin
Chọn một mã
Năm
Thông thoáng
Mã hoạt động · %@
Mã hiện tại
Mã truy cập
Mã xác minh
Mã không chính xác. Hãy thử lại.
Mã không hợp lệ.
Giống như một bức ảnh tự sướng
Tài khoản
Tài khoản đã kết nối: %@\nVideo đã lưu cục bộ của bạn sẽ được giữ lại.
Tài khoản bị ngắt kết nối.
Tài khoản
Bảo mật
Xác nhận mã
Xác nhận mã hiện tại của bạn để tắt khóa.
Đăng nhập bằng địa chỉ email và mật khẩu tài khoản của bạn để tìm các mục yêu thích, danh sách phát, đăng ký và lịch sử của bạn.
Đăng nhập để truy cập phần này.
Đăng nhập vào tài khoản của bạn trong tab Tài khoản để đăng ký %@.
Đăng nhập vào tài khoản của bạn để đăng ký %@.
Đã kết nối
Đã kết nối thành công.
Đã kết nối · %@
Sự liên quan
Đang kết nối…
Không thể kết nối với máy ảnh %@.
Không có kết nối.\nHãy kiểm tra mạng của bạn và thử lại.
Kết nối chậm, quá trình tải xuống vẫn tiếp tục…
Mất kết nối
Yêu cầu đăng nhập
Kết nối video
Giữ mã truy cập và tài khoản của bạn
Tiếp tục
Tiếp tục xem
Sao chép
Sao chép liên kết
Màu nhấn
Tắt âm thanh theo mặc định khi mở trình phát
Người sáng tạo
Không thể tạo
Tạo (Riêng tư)
Tạo (Công khai)
Tạo danh sách phát riêng tư và thêm video này vào đó.
Được rồi, chúng tôi sẽ cho bạn thấy ít hơn.
Trong video này · %@ tài khoản%@
Trong kết xuất cuối cùng: %@
Trở lại trực tuyến
Yêu cầu xác nhận trước khi tải xuống bên ngoài Wi-Fi
Hai
Có sẵn ngoại tuyến
Khả dụng ngoại tuyến ✓
Có sẵn ngoại tuyến
Khả dụng ngoại tuyến · không có VPN
Chia
Dữ liệu %@
Dữ liệu di động
Thời lượng %@
Thời lượng tối thiểu: %@ phút
Thời lượng tối thiểu
Bắt đầu
Bắt đầu lúc %@
Giải mã video.
Giải mã cả hai camera.
Giải mã và lắp ráp hai camera.
Giải mã: %@
Đã ngắt kết nối
Đã có sẵn trong Tài khoản > Video ngoại tuyến
Đã có sẵn ngoại tuyến
Bắt đầu ở 480p để tránh bị cắt
Bắt đầu video ngay khi trình phát mở
Hủy đăng ký khỏi %@
Tàn tật
Đã tắt: “Phim” vẫn còn trong menu (giữ ở giữa)
Mở khóa bằng Face ID hoặc Touch ID
Mở khóa ứng dụng
Xóa tiến trình đọc
Xóa mục nhập
Xóa chữ số cuối cùng
Hiệu ứng gương (máy ảnh trước)
Đang chờ
Đang chờ (đang phát)
Đang chờ mạng - tự động tiếp tục
Đang chờ mạng…
Đang tiến hành
Đang xếp hàng
Tạm dừng trong khi phát lại - tự động tiếp tục
Đang tạm dừng · %@
Đăng ký %@
Đang đăng ký, %@
Bản ghi chưa được lưu
Bản ghi đã lưu
Các bản ghi đã bị xóa.
Cứu
Lưu vào Ảnh
Lưu vào Ảnh?
Ghi lại âm thanh (mic)
Đã lưu trong Ảnh
Nhập mã gồm 6 chữ số được gửi tới %@.
Lỗi
Lỗi HTTP %@
Lỗi đọc luồng
Lỗi mạng (%@)
Không đủ dung lượng lưu trữ để quay phim (dưới 500 MB trống).
Không đủ dung lượng lưu trữ — giải phóng dung lượng, sau đó nhấn để tiếp tục.
Yêu cầu mã
Không thể xuất
biểu thức trước đó
Yêu thích
Yêu thích không thể tin được: %@
Yêu thích ✓
Yêu thích
Đóng
Hình thức
Tệp được mã hóa không thể đọc được
Không tìm thấy tệp - chạm để tải xuống lại.
Không tìm thấy tập tin đã tải xuống
Có dây
Phim: %@
Quay phim bằng cả hai camera cùng lúc không được hỗ trợ trên iPhone này (iPhone XS/XR hoặc mới hơn).
Phim trong khi chơi
Phim trong khi phát lại - máy ảnh hiện chỉ bật
Bộ lọc
Làm mờ màn hình khi thoát ứng dụng
Làm cho việc cuộn qua các lưới mượt mà hơn
Luồng video không có sẵn.
Giữ tốc độ này cho tất cả Shorties
Cử chỉ (người chơi và Shorties): giữ một bên video → 2×. Không buông tay, trượt xuống → bị chặn 2×. Một khi đã bị chặn, giữ lại cũng không thay đổi được gì; giữ lại rồi trượt xuống → quay lại 1×. Giữ trung tâm → menu tốc độ. Trình phát: nhấn đúp vào trái/phải → −10 s / +10 s (tích lũy), nhấn đúp vào giữa → lấp đầy màn hình. Shorties: Vuốt sang trái → hồ sơ người sáng tạo.
HD: đã bật
HD: bị vô hiệu hóa
HLS: không có dòng chảy
lịch sử
Ngoại tuyến
Ngoại tuyến · không cần kết nối
Ngoại tuyến · video đã tải xuống của bạn
Tám
ID danh sách phát không hợp lệ.
Thông tin xác thực không hợp lệ.
Hình trong Hình (PiP)
Không thể mở máy ảnh %@.
Không thể tải hồ sơ này.\nKéo xuống để thử lại.
Không thể tải Shorties.\nHãy kiểm tra kết nối của bạn.
Không thể tạo danh sách phát.
Không thể truy cập máy chủ kết nối.
Không thể truy xuất luồng video. %@
Bao gồm video đã xem
Bao gồm video đã xem: %@
Khảm
Bị gián đoạn bởi iOS
Mã thông báo bảo mật không được tìm thấy trên trang đăng nhập.
Máy ảnh không khởi động được.
Máy ảnh chỉ bật sau khi bạn chọn.
Danh sách “Đã đăng ký” đã trống.
Yêu cầu xác thực không thành công.
Video hiện đang phát sẽ được thêm trực tiếp vào bản ghi của bạn (mọi thứ vẫn ở trong ứng dụng). Áp dụng cho lần ghi tiếp theo.
Không thể thêm video.
Không thể chuẩn bị video.
Video sẽ được sao chép vào thư viện ảnh của iPhone: video sẽ không còn được bảo vệ bằng khóa máy tính nữa.
Video quá ngắn hoặc máy ảnh bị gián đoạn.
Phát video ở chế độ tắt tiếng
Không thể tìm thấy tập tin cho video này.
Tệp được chia thành nhiều phần được tải lên cùng lúc (như Prism/IDM). Nhanh hơn khi máy chủ giới hạn mỗi kết nối.
Không thể tìm thấy tập tin.
Chế độ kết nối thấp (Cài đặt) buộc 480p.
Máy chủ từ chối hoạt động.
Người phục vụ từ chối món yêu thích.
Máy chủ từ chối tải xuống từng phần
Tự động phát
Không thể phát lại ngoại tuyến. %@
Không thể đọc
Không thể đọc được. %@
Phát lại video
%@ video%@ được lưu%@ cục bộ trên thiết bị này sẽ bị xóa (các video yêu thích trực tuyến của bạn không bị ảnh hưởng).
Cả hai
Hai chiếc máy ảnh
Camera kép: không được hỗ trợ trên iPhone này
Hai mã không khớp nhau. Bắt đầu lại.
Được đánh giá cao nhất
Các tùy chọn phát lại và hiển thị sẽ trở về giá trị mặc định. Mã truy cập và tài khoản của bạn sẽ được giữ nguyên.
Xem nhiều nhất
Việc tải xuống vẫn tiếp tục như bình thường.
Video đã tải xuống có thể phát ngoại tuyến từ Tài khoản > Video ngoại tuyến. Chúng vẫn ở trong ứng dụng (ẩn trong Ảnh), được mã hóa (AES-256) dưới tên trung lập và được bảo vệ bằng khóa. Tải xuống thông minh: Chúng tiếp tục ở chế độ nền, tự tiếp tục sau khi nghỉ hoặc nếu ứng dụng bị đóng và ưu tiên cho video bạn đang xem (mỗi lần chỉ một video ở mức ưu tiên thấp hoặc bị tạm dừng nếu kết nối yếu). Đa kết nối: mỗi video được tải xuống thành nhiều phần cùng lúc để chạy nhanh hơn.
Miễn phí
Miễn phí · %@ chữ số
%@ miễn phí
Giải phóng bộ nhớ RAM và bộ đệm đĩa
Đã sao chép liên kết
Liên kết đăng ký không có sẵn cho hồ sơ này.
Liên kết danh sách phát không có sẵn.
Liên kết đã hết hạn (HTTP %@)
Liên kết đã hết hạn, yêu cầu liên kết mới
Đọc
Đọc từ đầu
Đọc và quay phim
Đọc ngoại tuyến
Phát video
Độ dài mã
Độ dài miễn phí: %@ đến %@ chữ số, sau đó nhấn ✓. Khi mở, bạn cũng cần chạm vào ✓.
Thậm chí ẩn màn hình nhập mã khi khởi chạy
Ẩn đa nhiệm trong iOS
Ẩn hoặc hiển thị bản xem trước
Bản ghi âm của tôi
Video của tôi ngoại tuyến
Tạm dừng
Micrô từ chối: video sẽ được ghi mà không có âm thanh.
Đánh giá tốt nhất
Hình thu nhỏ được đề xuất · cuộn vô hạn
Chế độ kết nối yếu
Thay đổi mật mã
Người mẫu
Tài khoản của tôi
Mật khẩu
nhân
Đừng thay đổi bất cứ điều gì
Chín
Tên danh sách phát
KHÔNG
Không được kết nối
Không được hỗ trợ trên iPhone này
Không, chỉ có máy ảnh
Ghi chú
Xếp hạng tối thiểu: %@
Điểm tối thiểu
Liên kết mới
Liên kết mới…
Tin tức hôm nay
Mới
Danh sách phát mới
Khai mạc…
Mở Cài đặt
Mở trực tiếp trên Máy tính
Mở tập tin
Mở tập tin video
Mở video
Mở hồ sơ của %@
Mở cài đặt VPN iOS
Trang video: %@.
Trang video không có sẵn.
Trang video hoặc mã thông báo không có sẵn.
Theo mặc định
Cài đặt
Chia sẻ
Chia sẻ…
Không có kết nối
Không có kết nối internet
không quan tâm
Tự động chuyển sang phần tiếp theo
Trong %@ video
Trong (hoặc ngay trước) video, hãy nhấn vào nút 🎥 để quay phim bằng camera trước, camera sau hoặc cả hai. Máy ảnh chỉ bật khi bạn yêu cầu.
Trong khi sử dụng ứng dụng
Trong một lần đọc
Trong “%@”
Mức độ liên quan
Cửa sổ di chuyển nhỏ trong khi ghi
Danh sách phát nhanh tài khoản
dài hơn
dài hơn
Nhiều hay ít
Gần đây nhất
Xem nhiều nhất
Phổ biến
Dành cho bạn
Tỷ lệ phần trăm
Riêng tư
Hồ sơ của @%@
Đã xóa tiến trình đọc.
Cung cấp các video đã tải xuống của bạn khi mất kết nối
Chỉ được cung cấp trên màn hình mã
Được cung cấp đầu tiên trong menu 🎥. Máy ảnh chỉ bật khi bạn chạm vào “Phim”.
Bảo vệ việc mở ứng dụng
Tải xuống trước
Tải xuống trước (bộ đệm)
Đang tải trước hình thu nhỏ
Đặt lại tùy chọn.
Đang chuẩn bị kết nối…
Đang chuẩn bị tải xuống…
Sự chuẩn bị…
Ngăn chặn việc sử dụng dữ liệu di động
Được xuất bản vào %@
Chất lượng: %@p
Chất lượng: 480p (kết nối yếu)
Chất lượng: Tự động
Chất lượng ghi âm
Chất lượng của Shorties
Chất lượng tải xuống
Chất lượng tải xuống
Chất lượng video ưa thích
Khi bạn bắt đầu phát video, các bản tải xuống ngoại tuyến sẽ được ưu tiên phát lại rồi tự tiếp tục.
Số lượng video tối đa được tải xuống trước và lưu giữ trên thiết bị. Nó càng lớn thì càng có ít giọt trên kết nối chậm.
bốn
Làm mới phiên
Làm mới video ngắn
Chuyển động chậm trong khi phát lại
Để chậm lại
Thứ hạng
Các thanh màu đen tỷ lệ 16:9
Nghiên cứu
Tìm kiếm video, ngôi sao, kênh…
Tìm kiếm được đề xuất
Bắt đầu lại từ đầu
Hãy kết nối lại với Internet để tiếp tục quá trình tải xuống này.
Quay lại 10 giây
Lấp đầy màn hình
Đổi tên
Tiếp tục từng video ở vị trí cuối cùng (Nút Bắt đầu lại)
Để tiếp tục
Bắt đầu lại từ đầu
Tiếp tục nơi tôi đã dừng lại
Tiếp tục lúc %@
Tiếp tục sau khi đóng ứng dụng…
Tự động tiếp tục
Tiếp tục lúc %@ · Bắt đầu lại
Tiếp tục…
Xóa các thanh màu đen trên hình thu nhỏ 4:3
Xóa khỏi mục yêu thích
Đã xóa khỏi mục yêu thích
Đã xóa khỏi video đã ghi
Mặt sau
Phản hồi xúc giác
Tải xuống lại
Kiểm tra lại
Màu đỏ san hô
Sự phản ứng lại
Gần đây
Thử lại
Cài đặt
Cài đặt VPN
Cài lại
Đặt lại tùy chọn
Đặt lại tùy chọn?
Phản hồi không mong đợi từ máy chủ kết nối.
Mạng không ổn định
Kết quả
Đặt mua
Áp dụng cho một camera duy nhất. Với cả hai camera: tối đa 720p.
Nhập mã
Đầu tiên hãy nhập mã hiện tại của bạn.
Nhập mã gồm %@ chữ số. Nó sẽ được xác nhận tự động.
Nhập một thuật ngữ hoặc vuốt tới “Tài khoản” để khám phá các ngôi sao, mô hình và kênh.
Nhập mã của bạn để mở ứng dụng.
Nhập mã của bạn rồi nhấn ✓.
Nhập lại số %@ của bạn.
Nhập lại mã của bạn rồi nhấn ✓.
Hỗ trợ…
Đăng nhập
Đăng nhập vào tài khoản
Đăng xuất
Đăng xuất?
Đăng xuất khỏi tài khoản
Hủy đăng ký
Kết nối lại
Các phân đoạn được tải xuống trước (tối đa %@)
bảy
Máy chủ: HTTP %@
Máy chủ bận (HTTP %@)
Phiên và cookie được đồng bộ hóa.
Phiên đã hết hạn — đăng nhập lại vào tab Tài khoản.
Tối tăm
Cắt âm thanh
Âm thanh micro
Âm thanh micrô: bật
Âm thanh micro: tắt tiếng
Đầu ra video không có sẵn (máy ảnh %@).
Trừ
Ngôi sao và người mẫu
Làm theo cài đặt thiết bị
XÓA BỎ
Xóa bản ghi này?
Xóa tải xuống
Xóa tải xuống?
Xóa video đã ghi?
Xóa tất cả hồ sơ
Xóa tất cả hồ sơ?
Xóa tất cả video ngoại tuyến
Xóa tất cả video ngoại tuyến?
Trên thẻ video, nhấn “Tải xuống ngoại tuyến” (giữ để chọn chất lượng). Trong Shorties: giữ giữa màn hình > “Tải xuống ngoại tuyến”.\n\nCó thể phát video đã tải xuống mà không cần kết nối.
Hệ thống
Thẻ: %@
Bộ đệm video đã trống.
Xu hướng
Xu hướng ngày nay
Kiểm tra máy tính thu hút
Chạm vào video để mở tập tin của nó.
Chạm để đọc ngoại tuyến · vuốt sang trái để xóa · giữ để có thêm tùy chọn.
Chạm để tạm dừng
Chạm để tiếp tục
Luôn ở chế độ rõ ràng
Luôn ở chế độ tối
Tất cả
Tất cả các bản tải xuống đều bị tạm dừng trong khi phát lại và sau đó tự tiếp tục.
Xóa tất cả
Tạm dừng mọi thứ
Lấy lại tất cả
Xóa tất cả
Tất cả
Sắp xếp: %@
sắp xếp theo
Ba
Tải xuống trước phần còn lại của video — lý tưởng cho các kết nối yếu
Không thể tải xuống HLS trên thiết bị này.
Đã hủy tải xuống
Đang tải xuống
Tải xuống bị gián đoạn - nhấn để tiếp tục.
Đã bắt đầu tải xuống · Tài khoản > Video ngoại tuyến
Đã bắt đầu tải xuống · tìm thấy nó trong Tài khoản > Video ngoại tuyến
Đã xóa tải xuống
Tải xuống trong khi chơi
Tải xuống… %@
Tải xuống
Tải xuống ngoại tuyến
Tải xuống ngoại tuyến (%@p)
Đã tải xuống · %@
URL xác thực không hợp lệ.
URL đăng nhập không hợp lệ.
URL dấu trang không hợp lệ.
URL không hợp lệ
MỘT
Mỗi lần chỉ tải xuống một lần, mức độ ưu tiên thấp, trong khi phát lại.
Chỉ cần một kết nối…
Chỉ có video HD theo mặc định
Sử dụng địa chỉ email tài khoản của bạn (không phải biệt danh) để đăng nhập.
VPN được kết nối
VPN được kết nối ✓
cắt VPN
VPN bị ngắt kết nối
Đã ngắt kết nối VPN · có sẵn video ngoại tuyến
VPN bên ngoài
Yêu cầu xác thực hai yếu tố.
Để xác thực
Xác thực mã
Khóa mã
Khóa mã bị vô hiệu hóa.
Khóa ngay
Vui lòng đặt tiêu đề cho danh sách phát.
Vui lòng nhập địa chỉ email được liên kết với tài khoản của bạn (không phải biệt danh).
Vui lòng nhập mã nhận được.
Vui lòng nhập địa chỉ email và mật khẩu của bạn.
Làm trống danh sách “Đã lưu”
Xóa bộ nhớ đệm hình ảnh
Xóa bộ đệm video
Băng hình
Đã thêm video vào danh sách phát
Video gốc
Máy ảnh thu nhỏ + video lớn
Video kéo
Video ngoại tuyến
Video không có sẵn
Video đã tải lên
Video
Video gốc
Video hồ sơ
Video ngoại tuyến
Đã xóa video ngoại tuyến.
Video, bản ghi, hình thu nhỏ và bộ nhớ đệm được mã hóa ngoại tuyến (AES-256) bằng chìa khóa được lưu trong móc khóa của iPhone này. Tên tệp trung tính: không thể đọc được gì bằng cách tìm kiếm tệp ứng dụng.
Đã xóa video địa phương.
Video, ngôi sao, người mẫu, kênh…
Màu tím
dấu thập phân
Tốc độ
Tốc độ đọc
Tốc độ và tùy chọn
Nhìn thấy
Xem tập tin
Xem video gốc
Xem hồ sơ
Xem video gốc (%@)
Xem video của tôi ngoại tuyến
Các video đã lưu của bạn sẽ xuất hiện ở đây.\nĐăng nhập để tìm các video yêu thích trong tài khoản của bạn.
Video và mật mã đã lưu cục bộ của bạn sẽ được giữ lại.
Các video đã lưu cục bộ của bạn sẽ được giữ nguyên.
VPN bên ngoài của bạn vừa bị ngắt kết nối. Kết nối của bạn không còn được bảo vệ.
Kết nối của bạn lại đi qua VPN.
Bạn hiện không sử dụng Wi-Fi. Vẫn tải xuống?
Bạn không sử dụng Wi-Fi. Một video 720p thường nặng từ 150 đến 300 MB. Vẫn tải xuống?
Bạn đang ngoại tuyến
Bạn đang ngoại tuyến — các video đã tải xuống của bạn vẫn khả dụng.
Lượt xem
Xác minh…
Kiểm tra khi mở
Wi-Fi nhanh: tải xuống một lần với mức độ ưu tiên thấp. Kết nối yếu, tải di động hoặc video: tạm dừng, tiếp tục khi kết thúc phát lại.
số không
mặt sau
tính toán thời gian còn lại...
máy tính sẽ kiểm tra xem VPN bên ngoài có đang hoạt động hay không (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN, v.v.). Việc xác minh được thực hiện ở chế độ nền khi mở, thậm chí trước khi mở khóa; cảnh báo được hiển thị ngay sau khi mở khóa. Không có tin nhắn nếu VPN được kết nối.
dây chuyền
Đã
hiện đang đọc
còn lại %@ phút
còn lại %@ phút %@ giây
%@ giây còn lại
phần còn lại %@ h %@
ở lại hơn một ngày
băng hình
video
Vào mỗi lần khai mạc
Nổi bật
Về
Xem sau
Sự thất bại
Không thành công: %@
Đăng nhập không thành công.
Xác minh mã không thành công.
Tải xuống không thành công
Lỗi dòng chảy
Không thành công - Hãy thử lại
Không thể viết (dung lượng lưu trữ?) - chạm để tiếp tục.
Bình đẳng
ngọc lục bảo
Tình trạng
Trạng thái VPN
Trạng thái tài khoản
►︎ %@ video gốc
►︎ 1 video gốc
🔒 Máy ảnh và micrô KHÔNG BAO GIỜ tự bật: chỉ khi bạn chạm vào 🎥 “Phim” (trước hoặc trong khi quay video). Huy hiệu REC màu đỏ vẫn hiển thị khi chúng đang hoạt động và quá trình ghi sẽ tự động dừng nếu bạn thoát video, ứng dụng chuyển sang chế độ nền hoặc khóa. Video vẫn ở trong ứng dụng, được mã hóa, bên ngoài iCloud, không bao giờ được gửi qua internet hoặc được thêm vào Ảnh mà không có sự đồng ý của bạn.
🔒 Riêng tư: Chỉ được lưu trữ trong ứng dụng, được mã hóa bởi iOS, không bao giờ gửi qua internet hoặc thêm vào Ảnh mà không có sự đồng ý của bạn và được bảo vệ bằng khóa.
Ngôn ngữ giao diện
Ngôn ngữ
Dịch tiêu đề video
Tiêu đề video được dịch qua Internet (Google Translate). Phần còn lại của giao diện được dịch cục bộ, không có kết nối.
Thay đổi ngôn ngữ
Áp dụng
Ngôn ngữ ứng dụng
người Pháp
Hệ thống (%@)
Giao diện được dịch cục bộ (không cần đăng nhập). Chỉ có thể dịch tiêu đề video qua Internet nếu tùy chọn này được bật.
Tự động
Bình thường
Phá vỡ
Danh sách phát
Danh sách phát
Đề xuất
Phiên bản
Đứng đầu
Người lùn
Người lùn
Ngôi sao
Ủng hộ dự án
Ủng hộ tôi trên Ko-fi
GitHub của tôi
Cảm ơn bạn đã ủng hộ ❤️
"""#,
        "id": #"""
\n%@ tersedia di iPhone
  Anggota  
  🏆 Pemenang penghargaan  
 (tidak didukung)
 (direkomendasikan)
 Sentuh ✓ untuk mengonfirmasi.
 · data berkurang
 · secara default
%@ KB/dtk
%@ MB
%@ MB/dtk
%@ ribu penayangan
%@ juta penayangan
%@ MB
%@ MB/dtk
%@ Pergi
%@ (penyangga)
%@ pelanggan
%@ ditampilkan
%@ diblokir · geser ↓ untuk kembali ke 1×
%@ diblokir · tekan + geser ↓ sebanyak 1×
%@ beta (%@)
%@ angka
%@ koneksi
%@ menunggu
%@ sedang berlangsung
%@ sedang berlangsung (%@)
%@ saat jeda
%@ catatan%@ · %@
%@ akan dirilis.
%@ akan dirilis. Tindakan pasti.
%@ dari %@ digit dimasukkan
%@ terkunci · sentuh untuk membatalkan
%@ video%@
%@ video%@ dalam daftar · jangan sentuh video offline
%@ video%@ tersedia%@ tanpa koneksi internet.
%@ video%@ · %@ digunakan
%@ video
%@ video diputar selama perekaman, secara berurutan. Ketuk video untuk membuka filenya.
%@ penayangan
%@ · %@ — Akun › Rekaman saya
%@ · batas waktu terlampaui
%@ · geser ↓ untuk mengunci
%@ · percobaan baru dalam waktu %@ detik
%@ · ketuk untuk menjeda
%@ elemen%@ · %@ akan dibebaskan.
%@ — sentuh untuk melanjutkan.
%@ — gagal setelah %@ mencoba, sentuh untuk melanjutkan.
%@p · terus memilih kualitas
1 (dinonaktifkan)
1 GB (maks)
1 kamera
100% iOS asli · 0 Tampilan Web
100 MB
1× · kecepatan normal
250 MB
2× diblokir · tekan + geser ↓ untuk 1×
2× · geser ↓ untuk memblokir
480p (Ekonomi)
500 MB
720p: kompromi yang baik antara kualitas dan ruang (≈ 150–300 MB selama 10 menit).
Langganan
Berlangganan ke %@
Pelanggan ✓
Pelanggan
Selamat datang
Akses ditolak
Akses kamera ditolak. Otorisasikan di Pengaturan › Kalkulator › Kamera.
Mengaktifkan atau menonaktifkan suara
Menambahkan
Alamat email akun
Tampilkan pratinjau
Tampilkan atau sembunyikan kata sandi
Tidak dapat menambahkan
Penambahan ditolak oleh server.
Menambahkan bingkai video saat ini ke rekaman akhir.
Tambahkan ke favorit
Tambahkan ke daftar putar
Ditambahkan ke favorit
Ditambahkan ke video yang direkam
Ditambahkan ke “%@”
Ditambahkan ke “Tonton Nanti”
Peringatan setelah membuka kunci jika VPN terputus
Peringatan jika VPN terputus
Membatalkan
Batalkan unduhan
Pratinjau: ditampilkan
Pratinjau: tersembunyi
Ikhtisar kamera. Sentuh untuk memperbesar, seret untuk memindahkan.
Penampilan
Setelah 1 menit
Setelah 5 menit
Setelah terjadi gangguan, kesalahan, atau penutupan aplikasi, pengunduhan dilanjutkan dari bagian terakhirnya.
Kembali
Berhenti merekam
Hentikan perekaman kamera
Berhenti di akhir video
Tidak dapat berkumpul
Tip: Tahan sisi kiri atau kanan video untuk beralih ke 2x, lalu geser ke bawah untuk mengunci.
Setidaknya %@ digit.
Tidak ada Celana Pendek yang tersedia saat ini.
Tidak ada VPN aktif
Tidak ada VPN eksternal yang aktif (Mullvad, NordVPN, Proton…). Koneksi Anda tidak terlindungi.
Tidak ada langganan yang ditemukan di akun Anda.
Tidak ada konten di bagian ini.
Tidak ada rekaman
Tidak ada rekaman.
Tidak ada aliran yang ditemukan
Tidak ada profil yang ditemukan.
Tidak ada hasil video. Periksa koneksi atau ubah istilahnya.
Tidak ada terowongan VPN yang terdeteksi · ketuk untuk memeriksa ulang
Tidak ada koneksi internet. Unduh video untuk ditonton secara offline.
Tidak ada data yang diterima
Belum ada saran yang ditemukan.
Tidak ada tren yang tersedia saat ini.
Tidak ada video
Tidak ada video dalam daftar putar ini.
Tidak ada video offline
Tidak ada video offline.
Tidak ada video yang diluncurkan baru-baru ini.\nVideo hanya ditambahkan ke riwayat saat Anda mulai memutarnya.
Tidak ada video yang diberi peringkat
Tidak ada video yang diberi rating untuk rekaman ini
Tidak ada video yang ditemukan untuk profil ini.
Juga di video ini · %@ akun%@
Otomatis (direkomendasikan 720p)
Otomatis (tergantung koneksi)
Izinkan ID Wajah/ID Sentuh
Izinkan penambahan foto di Pengaturan › kalkulator › Foto.
Maju 1 menit
Maju 10 detik
Sebelum
Spanduk “Anda sedang offline”.
Bilah merah, “Lanjutkan” dan “Lanjutkan menonton”
iOS biru
Tombol atau token berlangganan tidak ditemukan untuk profil ini.
🎥 tombol di pemutar
Cache gambar dibersihkan.
Menghitung sisa waktu…
Kamera
Kamera %@ tidak tersedia.
Kamera %@ tidak ditemukan.
Kamera belakang
Kamera depan
Kamera bawaan
Kamera selama pemutaran
Kategori
Kategori: %@
Kategori: %@
Anggota ini bersifat pribadi dan tidak menerima langganan.
Seluler
Rekaman ini dibuat tanpa video yang teridentifikasi.
IPhone ini tidak dapat memotret dengan kedua kamera saat ini.
Ubah tema
Setiap video MP4 dipecah menjadi beberapa bagian yang diunduh secara paralel. Jika server menolak, aplikasi akan kembali ke koneksi saja dan mengurangi jumlahnya jika server jenuh. Berlaku untuk unduhan di masa mendatang.
Memuat daftar putar…
Memuat daftar putar Anda…
Memuat saran…
Memuat tren…
Memuat profil lengkap…
Memuat…
Rantai
Nomor %@
Enkripsi berkas
Pilih kode
Lima
Jernih
Kode aktif · %@
Kode saat ini
Kode akses
Kode verifikasi
Kode salah. Coba lagi.
Kode tidak valid.
Seperti selfie
Akun
Akun terhubung: %@\nVideo Anda yang disimpan secara lokal akan dipertahankan.
Akun terputus.
Akun
Kerahasiaan
Konfirmasikan kode
Konfirmasikan kode Anda saat ini untuk menonaktifkan kunci.
Masuk dengan alamat email dan kata sandi akun Anda untuk menemukan favorit, daftar putar, langganan, dan riwayat Anda.
Masuk untuk mengakses bagian ini.
Masuk ke akun Anda di tab Akun untuk berlangganan %@.
Masuk ke akun Anda untuk berlangganan %@.
Terhubung
Berhasil terhubung.
Terhubung · %@
Koneksi
Koneksi sedang berlangsung…
Tidak dapat menyambung ke kamera %@.
Sambungan tidak tersedia.\nPeriksa jaringan Anda dan coba lagi.
Koneksi lambat, pengunduhan berlanjut…
Koneksi terputus
Diperlukan login
Koneksi Video
Simpan kode akses dan akun Anda
Melanjutkan
Lanjutkan menonton
Menyalin
Salin tautan
Warna aksen
Mematikan suara secara default saat membuka pemutar
Pencipta
Tidak dapat membuat
Buat (Pribadi)
Buat (Publik)
Buat daftar putar pribadi dan tambahkan video ini ke dalamnya.
Oke, kami akan tunjukkan lebih sedikit.
Dalam video ini · %@ akun%@
Pada rendering terakhir: %@
Kembali daring
Minta konfirmasi sebelum mengunduh di luar Wi-Fi
Dua
Tersedia offline
Tersedia offline ✓
Tersedia offline
Tersedia offline · tanpa VPN
Membagi
Data %@
Data seluler
Durasi %@
Durasi minimum: %@ mnt
Durasi minimal
Awal
Mulai pukul %@
Dekripsi video.
Dekripsi kedua kamera.
Dekripsi dan perakitan kedua kamera.
Penguraian kode: %@
Terputus
Sudah tersedia di Akun › Video Offline
Sudah tersedia secara offline
Mulai pada 480p untuk menghindari pemotongan
Memulai video segera setelah pemutar dibuka
Berhenti berlangganan dari %@
Dengan disabilitas
Disabled: “Film” tetap ada di menu (tahan di tengah)
Buka kunci dengan Face ID atau Touch ID
Buka kunci aplikasi
Kemajuan membaca yang jelas
Hapus entri
Hapus digit terakhir
Efek cermin (kamera depan)
Ditahan
Menunggu (sedang diputar)
Menunggu jaringan — melanjutkan otomatis
Menunggu jaringan…
Sedang berlangsung
Dalam antrian
Dijeda selama pemutaran — dilanjutkan secara otomatis
Sedang dijeda · %@
Pendaftaran %@
Pendaftaran sedang berlangsung, %@
Rekaman tidak disimpan
Rekaman yang disimpan
Catatan yang dihapus.
Menyimpan
Simpan ke Foto
Simpan ke Foto?
Rekam suara (mikrofon)
Disimpan di Foto
Masukkan kode 6 digit yang dikirimkan ke %@.
Kesalahan
Kesalahan HTTP %@
Terjadi kesalahan saat membaca aliran
Kesalahan jaringan (%@)
Ruang penyimpanan tidak mencukupi untuk pembuatan film (gratis kurang dari 500 MB).
Ruang penyimpanan tidak mencukupi — kosongkan ruang, lalu ketuk untuk melanjutkan.
Memerlukan kode
Tidak dapat mengekspor
Ekspresi sebelumnya
Favorit
Favorit yang mustahil: %@
Favorit ✓
Favorit
Menutup
Membentuk
File terenkripsi tidak dapat dibaca
File tidak ditemukan — sentuh untuk mengunduh ulang.
File yang diunduh tidak ditemukan
Kabel
Film: %@
Memotret dengan kedua kamera secara bersamaan tidak didukung di iPhone ini (iPhone XS/XR atau lebih baru).
Rekam sambil diputar
Film selama pemutaran — kamera hanya menyala sekarang
Filter
Mengaburkan layar saat Anda keluar dari aplikasi
Membuat pengguliran melalui kisi menjadi lebih lancar
Streaming video tidak tersedia.
Pertahankan kecepatan ini untuk semua Shorties
Gestur (pemutar dan Shorties): tahan satu sisi video → 2×. Tanpa melepaskannya, geser ke bawah → 2× diblokir. Setelah diblokir, menahannya lagi tidak mengubah apa pun; tahan kembali lalu geser ke bawah → kembali ke 1×. Tahan tengah → menu kecepatan. Pemain: ketuk dua kali ke kiri/kanan → −10 dtk / +10 dtk (kumulatif), ketuk dua kali di tengah → isi layar. Shorties: Geser ke kiri → profil pembuat.
HD: diaktifkan
HD: dinonaktifkan
HLS: tidak ada aliran
Historis
Luring
Offline · tidak diperlukan koneksi
Offline · video yang Anda unduh
Delapan
ID daftar putar tidak valid.
Kredensial tidak valid.
Gambar dalam Gambar (PiP)
Tidak dapat membuka kamera %@.
Tidak dapat memuat profil ini.\nTarik ke bawah untuk mencoba lagi.
Tidak dapat memuat Shorties.\nPeriksa koneksi Anda.
Tidak dapat membuat daftar putar.
Tidak dapat menjangkau server koneksi.
Tidak dapat mengambil aliran video. %@
Sertakan video yang ditonton
Sertakan video yang ditonton: %@
Tatahan
Terganggu oleh iOS
Token keamanan tidak ditemukan di halaman login.
Kamera gagal memulai.
Kamera menyala hanya setelah Anda memilih.
Daftar “Terdaftar” sudah kosong.
Permintaan otentikasi gagal.
Video yang sedang diputar ditambahkan langsung ke rekaman Anda (semuanya tetap ada di aplikasi). Berlaku untuk rekaman berikutnya.
Video tidak dapat ditambahkan.
Video tidak dapat disiapkan.
Video akan disalin ke perpustakaan foto iPhone: video tidak lagi dilindungi oleh kunci kalkulator.
Video terlalu pendek atau kamera terganggu.
Putar video tanpa suara
File untuk video ini tidak dapat ditemukan.
File dibagi menjadi beberapa bagian yang diunggah secara bersamaan (seperti Prism/IDM). Lebih cepat ketika server membatasi setiap koneksi.
Berkas tidak dapat ditemukan.
Mode koneksi rendah (Pengaturan) memaksa 480p.
Server menolak operasi tersebut.
Pelayan menolak favoritnya.
Server menolak pengunduhan sedikit demi sedikit
Putar otomatis
Pemutaran offline tidak dimungkinkan. %@
Tidak dapat membaca
Tidak dapat membaca. %@
Pemutaran video
%@ video%@ yang disimpan%@ secara lokal di perangkat ini akan dihapus (favorit daring Anda tidak terpengaruh).
Keduanya
Kedua kamera
Kamera ganda: tidak didukung di iPhone ini
Kedua kode tersebut tidak cocok. Mulai lagi.
Nilai tertinggi
Opsi pemutaran dan tampilan akan kembali ke nilai defaultnya. Kode akses dan akun Anda akan tetap utuh.
Paling banyak dilihat
Pengunduhan berlanjut seperti biasa.
Video yang diunduh dapat diputar secara offline dari Akun › Video Offline. Mereka tetap berada di aplikasi (tidak terlihat di Foto), dienkripsi (AES-256) dengan nama netral, dan dilindungi oleh kunci. Unduhan cerdas: Lanjutkan di latar belakang, lanjutkan sendiri setelah jeda atau jika aplikasi ditutup, dan berikan prioritas pada video yang Anda tonton (hanya satu per satu dengan prioritas rendah, atau dijeda jika koneksi lemah). Multi-koneksi: setiap video diunduh dalam beberapa bagian sekaligus agar lebih cepat.
Bebas
Gratis · %@ digit
Gratis %@
Membebaskan memori RAM dan cache disk
Tautan disalin
Tautan langganan tidak tersedia untuk profil ini.
Tautan daftar putar tidak tersedia.
Tautan kedaluwarsa (HTTP %@)
Tautan kedaluwarsa, tautan baru diminta
Membaca
Baca dari awal
Baca dan filmkan
Baca offline
Putar video
Panjang kode
Panjang Bebas: %@ hingga %@ digit, lalu ketuk ✓. Saat membuka, Anda juga perlu menyentuh ✓.
Bahkan menyembunyikan layar entri kode saat peluncuran
Sembunyikan di multitasking iOS
Sembunyikan atau tampilkan pratinjau
Rekaman saya
Video saya offline
Berhenti sebentar
Mikrofon ditolak: video akan direkam tanpa suara.
Peringkat terbaik
Thumbnail yang direkomendasikan · gulir tanpa batas
Mode koneksi lemah
Ubah kode sandi
Model
akun saya
Kata sandi
Berkembang biak
Jangan mengubah apa pun
Sembilan
Nama daftar putar
TIDAK
Tidak terhubung
Tidak didukung di iPhone ini
Tidak, hanya kamera
Catatan
Nilai minimum: %@
Skor minimal
Tautan baru
Tautan baru…
Berita hari ini
Baru
Daftar putar baru
Pembukaan…
Buka Pengaturan
Buka langsung di Kalkulator
Buka berkasnya
Buka file videonya
Buka video
Buka profil %@
Buka pengaturan VPN iOS
Halaman video: %@.
Halaman video tidak tersedia.
Halaman video atau token tidak tersedia.
Secara default
Pengaturan
Membagikan
Membagikan…
Tidak ada koneksi
Tidak ada koneksi internet
Tidak tertarik
Secara otomatis berpindah ke yang berikutnya
Selama %@ video
Selama (atau sebelum) video, ketuk tombol 🎥 untuk merekam dengan kamera depan, kamera belakang, atau keduanya. Kamera hanya menyala saat Anda memintanya.
Saat menggunakan aplikasi
Saat membaca
Selama “%@”
Relevansi
Jendela kecil yang dapat dipindahkan selama perekaman
Daftar Putar Cepat Akun
Lebih lama
Lebih lama
Lebih kurang
Terbaru
Paling banyak dilihat
Populer
Untukmu
Persentase
Pribadi
Profil @%@
Kemajuan membaca selesai.
Menawarkan video yang Anda unduh saat koneksi terputus
Ditawarkan di layar kode saja
Ditawarkan pertama kali di menu 🎥. Kamera hanya menyala ketika Anda mengetuk “Film”.
Lindungi pembukaan aplikasi
Pra-unduh
Pra-unduh (buffer)
Pramuat thumbnail
Preferensi disetel ulang.
Mempersiapkan koneksi…
Bersiap untuk mengunduh…
Persiapan…
Cegah penggunaan data seluler
Diterbitkan pada %@
Kualitas: %@hal
Kualitas: 480p (koneksi lemah)
Kualitas: Otomatis
Kualitas rekaman
Kualitas Celana Pendek
Kualitas unduhan
Kualitas unduhan
Kualitas video pilihan
Saat Anda memulai video, unduhan offline meninggalkan prioritas pemutaran dan kemudian melanjutkannya sendiri.
Jumlah maksimum video yang diunduh sebelumnya dan disimpan di perangkat. Semakin besar, semakin sedikit penurunan yang terjadi pada koneksi yang lambat.
Empat
Segarkan sesi
Segarkan Celana Pendek
Gerakan lambat selama pemutaran
Untuk memperlambat
Pangkat
Pangkas batangan hitam 16:9
Riset
Cari video, bintang, saluran…
Pencarian yang Disarankan
Mulailah dari awal
Sambungkan kembali ke internet untuk melanjutkan pengunduhan ini.
Kembali 10 detik
Isi layar
Ganti nama
Melanjutkan setiap video di posisi terakhir (tombol Mulai dari awal)
Untuk melanjutkan
Mulailah dari awal
Lanjutkan dari bagian terakhir yang saya tinggalkan
Lanjutkan pada %@
Lanjutkan setelah menutup aplikasi…
Lanjutkan Otomatis
Lanjutkan pada %@ · Mulai lagi
Dimulainya kembali…
Hapus bilah hitam pada thumbnail 4:3
Hapus dari favorit
Dihapus dari favorit
Dihapus dari rekaman video
Kembali
Umpan balik haptik
Unduh ulang
Periksa kembali
Merah karang
Reaksi
Terkini
Coba lagi
Pengaturan
Pengaturan VPN
Mengatur ulang
Setel ulang preferensi
Setel ulang preferensi?
Respons tak terduga dari server koneksi.
Jaringan tidak stabil
Hasil
Berlangganan
Berlaku untuk satu kamera. Dengan kedua kamera: maksimum 720p.
Entri kode
Pertama masukkan kode Anda saat ini.
Masukkan kode sebanyak %@ digit. Ini akan divalidasi secara otomatis.
Masukkan istilah atau geser ke “Akun” untuk menjelajahi bintang, model, dan saluran.
Masukkan kode Anda untuk membuka aplikasi.
Masukkan kode Anda lalu ketuk ✓.
Masukkan nomor %@ Anda lagi.
Masukkan kode Anda lagi lalu ketuk ✓.
Cadangan…
Masuk
Masuk ke akun
Keluar
Keluar?
Keluar dari akun
Berhenti berlangganan
Hubungkan kembali
Segmen yang telah diunduh sebelumnya (maks %@)
Tujuh
Server: HTTP %@
Server sibuk (HTTP %@)
Sesi dan cookie disinkronkan.
Sesi berakhir — masuk lagi di tab Akun.
Gelap
Potongan suara
Suara mikrofon
Suara mikrofon: aktif
Suara mikrofon: tidak bersuara
Output video tidak tersedia (kamera %@).
Mengurangi
Bintang dan model
Mengikuti pengaturan perangkat
MENGHAPUS
Hapus rekaman ini?
Hapus unduhan
Hapus unduhan?
Hapus rekaman video?
Hapus semua catatan
Hapus semua catatan?
Hapus semua video offline
Hapus semua video offline?
Pada kartu video, ketuk “Unduh Offline” (tahan untuk memilih kualitas). Di Shorties: tahan bagian tengah layar › “Unduh offline”.\n\nVideo yang diunduh dapat diputar tanpa koneksi internet.
Sistem
Tag: %@
Buffer video dikosongkan.
Tren
Tren saat ini
Uji Kalkulator Umpan
Sentuh video untuk membuka filenya.
Sentuh untuk membaca offline · geser ke kiri untuk menghapus · tahan untuk opsi lainnya.
Sentuh untuk menjeda
Sentuh untuk melanjutkan
Selalu dalam mode jernih
Selalu dalam mode gelap
Semua
Semua unduhan dijeda selama pemutaran dan kemudian dilanjutkan sendiri.
Hapus semuanya
Jeda semuanya
Ambil semuanya kembali
Hapus semua
Semua
Urutkan: %@
urutkan berdasarkan
Tiga
Unduh sisa videonya terlebih dahulu — ideal untuk koneksi yang lemah
Pengunduhan HLS tidak dapat dilakukan pada perangkat ini.
Pengunduhan dibatalkan
Pengunduhan sedang berlangsung
Pengunduhan terhenti — ketuk untuk melanjutkan.
Pengunduhan dimulai · Akun › Video offline
Pengunduhan dimulai · temukan di Akun › Video offline
Unduhan dihapus
Unduh sambil bermain
Unduh… %@
Unduh
Unduh offline
Unduh offline (%@p)
Diunduh · %@
URL autentikasi tidak valid.
URL masuk tidak valid.
URL penanda tidak valid.
URL tidak valid
A
Hanya satu unduhan dalam satu waktu, prioritas rendah, selama pemutaran.
Hanya satu koneksi…
Hanya video HD secara default
Gunakan alamat email akun Anda (bukan nama panggilan) untuk login.
VPN yang terhubung
VPN yang terhubung ✓
pemotongan VPN
VPN terputus
VPN terputus · video offline tersedia
VPN Eksternal
Diperlukan validasi dua faktor.
Untuk memvalidasi
Validasi kodenya
Kunci kode
Kunci kode dinonaktifkan.
Kunci sekarang
Tolong beri judul playlistnya.
Silakan masukkan alamat email yang terkait dengan akun Anda (bukan nama panggilan).
Silakan masukkan kode yang diterima.
Silakan masukkan alamat email dan kata sandi Anda.
Kosongkan daftar "Tersimpan".
Hapus cache gambar
Hapus penyangga video
Video
Video ditambahkan ke daftar putar
Video asli
Video besar + kamera thumbnail
Video Tarik
Video luar talian
Video tidak tersedia
Video diunggah
Video
Video asli
Video profil
Video luring
Video offline dihapus.
Video offline, rekaman, thumbnail, dan cache terenkripsi (AES-256) dengan kunci yang disimpan di gantungan kunci iPhone ini. Nama file netral: tidak ada yang dapat dibaca dengan mencari file aplikasi.
Video lokal dihapus.
Video, bintang, model, saluran…
Ungu
Titik desimal
Kecepatan
Kecepatan membaca
Kecepatan dan pilihan
Melihat
Lihat filenya
Tonton video aslinya
Lihat profil
Lihat video asli (%@)
Lihat video saya secara offline
Video simpanan Anda akan muncul di sini.\nMasuk untuk menemukan favorit akun Anda.
Video dan kode sandi Anda yang disimpan secara lokal akan dipertahankan.
Video Anda yang disimpan secara lokal akan dipertahankan.
VPN eksternal Anda baru saja terputus. Koneksi Anda tidak lagi terlindungi.
Koneksi Anda melewati VPN lagi.
Anda tidak menggunakan Wi-Fi. Tetap unduh?
Anda tidak menggunakan Wi-Fi. Video 720p sering kali berbobot 150 hingga 300 MB. Tetap unduh?
Anda sedang luring
Anda sedang offline — video yang Anda unduh tetap tersedia.
Tampilan
Verifikasi…
Periksa saat dibuka
Wi-Fi cepat: unduhan tunggal dengan prioritas rendah. Koneksi lemah, pemuatan seluler atau video: jeda, lanjutkan di akhir pemutaran.
Nol
kembali
perhitungan sisa waktu...
calcul'ette memeriksa apakah VPN eksternal aktif (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN, dll.). Verifikasi dilakukan di latar belakang saat pembukaan, bahkan sebelum pembukaan kunci; peringatan ditampilkan segera setelah membuka kunci. Tidak ada pesan jika VPN terhubung.
rantai
Sudah
sedang membaca
tersisa %@ mnt
sisa %@ mnt %@ dtk
sisa %@dtk
sisa %@ jam %@
tinggal lebih dari sehari
video
video
Di setiap pembukaan
Unggulan
Tentang
Tonton nanti
Kegagalan
Gagal: %@
Gagal masuk.
Verifikasi kode gagal.
Pengunduhan gagal
Kegagalan aliran
Gagal — Coba Lagi
Tidak dapat menulis (ruang penyimpanan?) — sentuh untuk melanjutkan.
Setara
Zamrud
Negara
Status VPN
Status Akun
▶︎ %@ video asli
▶︎ 1 video asli
🔒 Kamera dan mikrofon TIDAK PERNAH menyala sendiri: hanya saat Anda menyentuh 🎥 “Film” (sebelum atau selama video). Lencana REC merah tetap terlihat saat aktif, dan perekaman otomatis berhenti jika Anda keluar dari video, aplikasi masuk ke latar belakang, atau terkunci. Video tetap berada di aplikasi, terenkripsi, di luar iCloud, tidak pernah dikirim melalui internet atau ditambahkan ke Foto tanpa persetujuan Anda.
🔒 Pribadi: Hanya disimpan di aplikasi, dienkripsi oleh iOS, tidak pernah dikirim melalui internet atau ditambahkan ke Foto tanpa persetujuan Anda, dan dilindungi oleh kunci.
Bahasa antarmuka
Bahasa
Terjemahkan judul video
Judul video diterjemahkan melalui Internet (Google Translate). Antarmuka lainnya diterjemahkan secara lokal, tanpa koneksi.
Ubah bahasa
Menerapkan
Bahasa terapan.
Perancis
Sistem (%@)
Antarmuka diterjemahkan secara lokal (tidak perlu login). Hanya judul video yang dapat diterjemahkan melalui Internet jika opsi ini diaktifkan.
Mobil
Normal
Merusak
Daftar putar
Daftar Putar
Saran
Versi
Atas
celana pendek
celana pendek
Bintang
Dukung proyek ini
Dukung saya di Ko-fi
GitHub saya
Terima kasih atas dukungan Anda ❤️
"""#,
        "ms": #"""
\n%@ tersedia pada iPhone
  Ahli  
  🏆 Pemenang anugerah  
 (tidak disokong)
 (disyorkan)
 Sentuh ✓ untuk mengesahkan.
 · data berkurangan
 · secara lalai
%@ KB/s
%@ MB
%@ MB/s
%@ k paparan
%@ M paparan
%@ MB
%@ MB/s
%@ Pergi
%@ (penampan)
%@ pelanggan
%@ dipaparkan
%@ disekat · slaid ↓ untuk kembali ke 1×
%@ disekat · tekan + slaid ↓ untuk 1×
%@ beta (%@)
%@ nombor
%@ sambungan
%@ menunggu
%@ sedang berjalan
%@ sedang berjalan (%@)
%@ pada jeda
%@ rekod%@ · %@
%@ akan dikeluarkan.
%@ akan dikeluarkan. Tindakan muktamad.
%@ daripada %@ digit dimasukkan
%@ dikunci · sentuh untuk membatalkan
%@ video%@
%@ video%@ dalam senarai · jangan sentuh video luar talian
%@ video%@ tersedia%@ tanpa sambungan.
%@ video%@ · %@ digunakan
%@ video
%@ video dimainkan semasa rakaman, mengikut urutan. Ketik video untuk membuka failnya.
%@ paparan
%@ · %@ — Akaun › Rakaman saya
%@ · tarikh akhir melebihi
%@ · slaid ↓ untuk mengunci
%@ · percubaan baharu dalam %@ saat
%@ · ketik untuk menjeda
%@ elemen%@ · %@ akan dibebaskan.
%@ — sentuh untuk menyambung semula.
%@ — gagal selepas %@ mencuba, sentuh untuk menyambung semula.
%@p · mengekalkan untuk memilih kualiti
1 (kurang upaya)
1 GB (maks)
1 kamera
100% iOS asli · 0 WebView
100 MB
1× · kelajuan biasa
250 MB
2× disekat · tekan + slaid ↓ untuk 1×
2× · slaid ↓ untuk menyekat
480p (Ekonomi)
500 MB
720p: kompromi yang baik antara kualiti dan ruang (≈ 150–300 MB selama 10 min).
Langganan
Melanggan %@
Pelanggan ✓
Pelanggan
Selamat datang
Akses ditolak
Akses kamera ditolak. Benarkan dalam Tetapan › Kalkulator › Kamera.
Hidupkan atau matikan bunyi
Tambah
Alamat e-mel akaun
Tunjukkan pratonton
Tunjukkan atau sembunyikan kata laluan
Tidak dapat menambah
Penambahan ditolak oleh pelayan.
Menambah bingkai video semasa pada rakaman akhir.
Tambahkan pada kegemaran
Tambahkan pada senarai main
Ditambah pada kegemaran
Ditambah pada video yang dirakam
Ditambah pada “%@”
Ditambah pada "Tonton Kemudian"
Makluman selepas membuka kunci jika VPN diputuskan sambungan
Makluman jika VPN terputus
Batal
Batalkan muat turun
Pratonton: dipaparkan
Pratonton: tersembunyi
Gambaran keseluruhan kamera. Sentuh untuk membesarkan, seret untuk bergerak.
Penampilan
Selepas 1 minit
Selepas 5 minit
Selepas gangguan, ralat atau menutup apl, muat turun diteruskan ke tempat ia berhenti.
belakang
Hentikan rakaman
Hentikan rakaman kamera
Berhenti di penghujung video
Tidak dapat berhimpun
Petua: Pegang sebelah kiri atau kanan video untuk bertukar kepada 2x, kemudian leret ke bawah untuk mengunci.
Sekurang-kurangnya %@ digit.
Tiada Shorties tersedia pada masa ini.
Tiada VPN aktif
Tiada VPN luaran yang aktif (Mullvad, NordVPN, Proton…). Sambungan anda tidak dilindungi.
Tiada langganan ditemui pada akaun anda.
Tiada kandungan dalam bahagian ini.
Tiada rakaman
Tiada rakaman.
Tiada aliran ditemui
Tiada profil ditemui.
Tiada hasil video. Semak sambungan atau tukar istilah.
Tiada terowong VPN dikesan · ketik untuk menyemak semula
Tiada sambungan internet. Muat turun video untuk ditonton di luar talian.
Tiada data diterima
Tiada cadangan ditemui lagi.
Tiada trend tersedia pada masa ini.
Tiada video
Tiada video dalam senarai main ini.
Tiada video luar talian
Tiada video luar talian.
Tiada video dilancarkan baru-baru ini.\nVideo hanya ditambahkan pada sejarah apabila anda mula memainkannya.
Tiada video dinilai
Tiada video dinilai untuk rakaman ini
Tiada video ditemui untuk profil ini.
Juga dalam video ini · %@ akaun%@
Auto (720p disyorkan)
Automatik (bergantung pada sambungan)
Benarkan Face ID/Touch ID
Benarkan penambahan foto dalam Tetapan › kalkulator › Foto.
Maju 1 min
Bergerak ke hadapan 10 saat
Sebelum ini
Sepanduk "Anda berada di luar talian".
Bar merah, "Sambung semula" dan "Teruskan menonton"
iOS biru
Butang atau token langganan tidak ditemui untuk profil ini.
🎥 butang dalam pemain
Cache imej dikosongkan.
Mengira masa yang tinggal…
Kamera
Kamera %@ tidak tersedia.
Kamera %@ tidak ditemui.
Kamera belakang
Kamera hadapan
Kamera lalai
Kamera semasa main balik
kategori
Kategori: %@
Kategori: %@
Ahli ini adalah peribadi dan tidak menerima langganan.
Selular
Rakaman ini dibuat tanpa video yang dikenal pasti.
iPhone ini tidak boleh merakam dengan kedua-dua kamera sekarang.
Tukar tema
Setiap video MP4 dibahagikan kepada kepingan yang dimuat turun secara selari. Jika pelayan enggan, apl kembali kepada sambungan sahaja dan mengurangkan bilangan jika pelayan tepu. Digunakan untuk muat turun masa hadapan.
Memuatkan senarai main…
Memuatkan senarai main anda…
Memuatkan cadangan…
Memuatkan arah aliran…
Memuatkan profil penuh…
Memuatkan…
rantai
Nombor %@
Penyulitan fail
Pilih kod
lima
Jelas
Kod aktif · %@
Kod semasa
Kod akses
Kod pengesahan
Kod salah. Cuba lagi.
Kod tidak sah.
Macam selfie
Akaun
Akaun yang disambungkan: %@\nVideo anda yang disimpan secara tempatan akan dikekalkan.
Akaun terputus sambungan.
Akaun
Kerahsiaan
Sahkan kod
Sahkan kod semasa anda untuk menyahaktifkan kunci.
Log masuk dengan alamat e-mel dan kata laluan akaun anda untuk mencari kegemaran, senarai main, langganan dan sejarah anda.
Log masuk untuk mengakses bahagian ini.
Log masuk ke akaun anda dalam tab Akaun untuk melanggan %@.
Log masuk ke akaun anda untuk melanggan %@.
Bersambung
Berjaya disambungkan.
Bersambung · %@
Sambungan
Sambungan sedang berjalan…
Tidak dapat menyambung ke kamera %@.
Sambungan tidak tersedia.\nSemak rangkaian anda dan cuba lagi.
Sambungan perlahan, muat turun diteruskan…
Sambungan terputus
Log masuk diperlukan
Sambungan Video
Simpan kod akses anda dan akaun anda
teruskan
Teruskan menonton
salin
Salin pautan
Warna aksen
Membisukan bunyi secara lalai apabila membuka pemain
Pencipta
Tidak dapat mencipta
Buat (Persendirian)
Buat (Awam)
Buat senarai main peribadi dan tambahkan video ini padanya.
Okey, kami akan tunjukkan kurang.
Dalam video ini · %@ akaun%@
Dalam pemaparan akhir: %@
Kembali dalam talian
Minta pengesahan sebelum memuat turun di luar Wi-Fi
dua
Tersedia di luar talian
Tersedia di luar talian ✓
Tersedia di luar talian
Tersedia di luar talian · tanpa VPN
Bahagikan
Data %@
Data mudah alih
Tempoh %@
Tempoh min: %@ min
Tempoh minimum
Permulaan
Mulakan pada %@
Penyahsulitan video.
Penyahsulitan kedua-dua kamera.
Penyahsulitan dan pemasangan kedua-dua kamera.
Penyahkodan: %@
Terputus sambungan
Sudah tersedia dalam Akaun › Video Luar Talian
Sudah tersedia di luar talian
Bermula pada 480p untuk mengelakkan pemotongan
Memulakan video sebaik sahaja pemain dibuka
Nyahlanggan daripada %@
Dilumpuhkan
Dilumpuhkan: "Filem" kekal dalam menu (tahan di tengah)
Buka kunci dengan Face ID atau Touch ID
Buka kunci apl
Kemajuan bacaan yang jelas
Kosongkan entri
Kosongkan digit terakhir
Kesan cermin (kamera hadapan)
Di tahan
Menunggu (sedang bermain)
Menunggu rangkaian — sambung semula automatik
Menunggu rangkaian…
Sedang berlangsung
Dalam barisan
Dijeda semasa main balik — sambung semula automatik
Dijeda · %@
Pendaftaran %@
Pendaftaran sedang berjalan, %@
Rakaman tidak disimpan
Rakaman disimpan
Rekod yang dipadamkan.
Jimat
Simpan ke Foto
Simpan ke Foto?
Rakam bunyi (mik)
Disimpan dalam Foto
Masukkan kod 6 digit yang dihantar kepada %@.
ralat
Ralat HTTP %@
Ralat membaca strim
Ralat rangkaian (%@)
Ruang storan tidak mencukupi untuk penggambaran (kurang daripada 500 MB percuma).
Ruang storan tidak mencukupi — kosongkan ruang, kemudian ketik untuk menyambung semula.
Memerlukan kod
Tidak dapat mengeksport
Ungkapan sebelumnya
Kegemaran
Kegemaran yang mustahil: %@
Kegemaran ✓
Kegemaran
tutup
Borang
Fail yang disulitkan tidak boleh dibaca
Fail tidak ditemui — sentuh untuk memuat turun semula.
Fail yang dimuat turun tidak ditemui
berwayar
Filem: %@
Penggambaran dengan kedua-dua kamera pada masa yang sama tidak disokong pada iPhone ini (iPhone XS/XR atau lebih baharu).
Filem semasa bermain
Filem semasa main balik — kamera hanya dihidupkan sekarang
Penapis
Mengaburkan skrin apabila anda keluar dari apl
Menjadikan penatalan melalui grid lebih lancar
Strim video tidak tersedia.
Kekalkan kelajuan ini untuk semua Shorties
Gerak isyarat (pemain dan Shorties): pegang satu sisi video → 2×. Tanpa melepaskan, gelongsor ke bawah → 2× disekat. Setelah disekat, memegang semula tidak mengubah apa-apa; tahan semula kemudian gelongsor ke bawah → kembali ke 1×. Pegang tengah → menu kelajuan. Pemain: ketik dua kali ke kiri/kanan → −10 s / +10 s (kumulatif), ketik dua kali di tengah → isi skrin. Pendek: Leret ke kiri → profil pencipta.
HD: didayakan
HD: dilumpuhkan
HLS: tiada aliran
Bersejarah
Luar talian
Luar talian · tiada sambungan diperlukan
Luar talian · video anda yang dimuat turun
Lapan
ID senarai main tidak sah.
Bukti kelayakan tidak sah.
Gambar dalam Gambar (PiP)
Tidak dapat membuka kamera %@.
Tidak dapat memuatkan profil ini.\nTarik ke bawah untuk mencuba lagi.
Tidak dapat memuatkan Shorties.\nSemak sambungan anda.
Tidak dapat membuat senarai main.
Tidak dapat mencapai pelayan sambungan.
Tidak dapat mendapatkan strim video. %@
Sertakan video yang ditonton
Sertakan video yang ditonton: %@
tatahan
Diganggu oleh iOS
Token keselamatan tidak ditemui pada halaman log masuk.
Kamera gagal dimulakan.
Kamera dihidupkan hanya selepas pilihan anda.
Senarai "Berdaftar" sudah kosong.
Permintaan pengesahan gagal.
Video yang sedang dimainkan ditambah secara langsung pada rakaman anda (semuanya kekal dalam apl). Berlaku untuk rakaman seterusnya.
Video tidak dapat ditambahkan.
Video tidak dapat disediakan.
Video akan disalin ke pustaka foto iPhone: ia tidak lagi dilindungi oleh kunci kalkulator.
Video itu terlalu pendek atau kamera terganggu.
Mainkan video secara bisu
Fail untuk video ini tidak ditemui.
Fail dibahagikan kepada ketulan yang dimuat naik pada masa yang sama (seperti Prism/IDM). Lebih pantas apabila pelayan mengehadkan setiap sambungan.
Fail tidak dapat ditemui.
Mod sambungan rendah (Tetapan) memaksa 480p.
Pelayan menolak operasi.
Pelayan itu menolak kegemaran itu.
Pelayan menolak muat turun secara berkeping-keping
Automain
Main balik luar talian tidak boleh dilakukan. %@
Tidak boleh membaca
Tidak boleh membaca. %@
Main balik video
%@ video%@ yang disimpan%@ secara setempat pada peranti ini akan dialih keluar (kegemaran dalam talian anda tidak terjejas).
Kedua-duanya
Kedua-dua kamera
Dwi kamera: tidak disokong pada iPhone ini
Kedua-dua kod tidak sepadan. Mula semula.
Kedudukan tertinggi
Pilihan main balik dan paparan akan kembali kepada nilai lalainya. Kod akses anda dan akaun anda akan kekal utuh.
Paling banyak dilihat
Muat turun diteruskan seperti biasa.
Video yang dimuat turun boleh dimainkan di luar talian daripada Akaun › Video Luar Talian. Mereka kekal dalam apl (tidak kelihatan dalam Foto), disulitkan (AES-256) di bawah nama neutral dan dilindungi oleh kunci. Muat turun pintar: Ia diteruskan di latar belakang, disambung semula sendiri selepas rehat atau jika apl ditutup dan memberikan keutamaan kepada video yang anda tonton (hanya satu demi satu pada keutamaan rendah atau dijeda jika sambungan lemah). Berbilang sambungan: setiap video dimuat turun dalam beberapa keping pada satu masa untuk berjalan dengan lebih pantas.
Percuma
Percuma · %@ digit
Percuma %@
Membebaskan memori RAM dan cache cakera
Pautan disalin
Pautan langganan tidak tersedia untuk profil ini.
Pautan senarai main tidak tersedia.
Pautan tamat tempoh (HTTP %@)
Pautan tamat tempoh, pautan baharu diminta
Baca
Baca dari awal
Baca dan filem
Baca di luar talian
Mainkan video
Panjang kod
Panjang Percuma: %@ hingga %@ digit, kemudian ketik ✓. Apabila membuka, anda juga perlu menyentuh ✓.
Malah menyembunyikan skrin kemasukan kod semasa pelancaran
Sembunyikan dalam iOS berbilang tugas
Sembunyikan atau tunjukkan pratonton
Rakaman saya
Video saya di luar talian
jeda
Mikrofon ditolak: video akan dirakam tanpa bunyi.
Penilaian terbaik
Lakaran kecil yang disyorkan · tatal tidak terhingga
Mod sambungan lemah
Tukar kod laluan
model
akaun saya
Kata laluan
gandakan
Jangan ubah apa-apa
Sembilan
Nama senarai main
Tidak
Tidak bersambung
Tidak disokong pada iPhone ini
Tidak, kamera sahaja
Nota
Penilaian min: %@
Skor minimum
Pautan baharu
Pautan baharu…
Berita hari ini
baru
Senarai main baharu
Membuka…
Buka Tetapan
Buka terus pada Kalkulator
Buka fail
Buka fail video
Buka video
Buka profil %@
Buka tetapan VPN iOS
Halaman video: %@.
Halaman video tidak tersedia.
Halaman video atau token tidak tersedia.
Secara lalai
tetapan
Kongsi
Kongsi…
Tiada sambungan
Tiada sambungan internet
Tidak berminat
Bergerak ke seterusnya secara automatik
Semasa %@ video
Semasa (atau sebelum) video, ketik butang 🎥 untuk merakam dengan kamera hadapan, kamera belakang atau kedua-duanya. Kamera hanya dihidupkan apabila anda memintanya.
Semasa menggunakan aplikasi
Semasa membaca
Semasa “%@”
Perkaitan
Tingkap boleh alih kecil semasa rakaman
Senarai Main Pantas Akaun
Lebih lama
Lebih lama
Lebih kurang
Terkini
Paling banyak dilihat
Popular
untuk awak
Peratusan
Persendirian
Profil @%@
Kemajuan bacaan dibersihkan.
Menawarkan video anda yang dimuat turun apabila sambungan terputus
Ditawarkan pada skrin kod sahaja
Ditawarkan dahulu dalam menu 🎥. Kamera hanya dihidupkan apabila anda mengetik "Filem".
Lindungi pembukaan aplikasi
Pra-muat turun
Pramuat turun (penampan)
Pramuat lakaran kecil
Tetapan semula keutamaan.
Menyediakan sambungan…
Bersedia untuk memuat turun…
Persediaan…
Elakkan menggunakan data mudah alih
Diterbitkan pada %@
Kualiti: %@hlm
Kualiti: 480p (sambungan lemah)
Kualiti: Auto
Kualiti rakaman
Kualiti Shorties
Kualiti muat turun
Kualiti muat turun
Kualiti video pilihan
Apabila anda memulakan video, muat turun luar talian meninggalkan keutamaan main balik dan kemudian menyambung semula dengan sendirinya.
Jumlah maksimum video yang dimuat turun terlebih dahulu dan disimpan pada peranti. Semakin besar, semakin sedikit titisan yang terdapat pada sambungan yang perlahan.
Empat
Sesi segar semula
Muat semula Shorties
Pergerakan perlahan semasa main semula
Untuk memperlahankan
pangkat
16:9 tanaman palang hitam
Penyelidikan
Cari video, bintang, saluran…
Cadangan Carian
Mulakan dari awal
Sambung semula ke Internet untuk menyambung semula muat turun ini.
Balik 10 saat
Isi skrin
Namakan semula
Menyambung semula setiap video pada kedudukan terakhir (butang Mula semula)
Untuk menyambung semula
Mulakan dari awal
Sambung di tempat saya berhenti
Sambung semula di %@
Sambung semula selepas menutup apl…
Auto Resume
Sambung semula di %@ · Mulakan semula
Penyambungan semula…
Alih keluar bar hitam pada lakaran kecil 4:3
Alih keluar daripada kegemaran
Dialih keluar daripada kegemaran
Dialih keluar daripada video yang dirakam
belakang
Maklum balas haptik
Muat turun semula
Semak semula
merah karang
Reaksi
Baru-baru ini
Cuba lagi
tetapan
Tetapan VPN
Tetapkan semula
Tetapkan semula pilihan
Tetapkan semula pilihan?
Sambutan yang tidak dijangka daripada pelayan sambungan.
Rangkaian tidak stabil
Hasilnya
Langgan
Terpakai pada satu kamera. Dengan kedua-dua kamera: maksimum 720p.
Kemasukan kod
Mula-mula masukkan kod semasa anda.
Masukkan kod %@ digit. Ia akan disahkan secara automatik.
Masukkan istilah atau leret ke "Akaun" untuk meneroka bintang, model dan saluran.
Masukkan kod anda untuk membuka apl.
Masukkan kod anda kemudian ketik ✓.
Masukkan nombor %@ anda sekali lagi.
Masukkan kod anda sekali lagi kemudian ketik ✓.
Sandaran…
Log masuk
Log masuk ke akaun
Log keluar
Log keluar?
Log keluar dari akaun
Nyahlanggan
Sambung semula
Segmen pramuat turun (maks %@)
Tujuh
Pelayan: HTTP %@
Pelayan sibuk (HTTP %@)
Sesi dan kuki disegerakkan.
Sesi tamat tempoh — log masuk semula dalam tab Akaun.
Gelap
Potongan bunyi
Bunyi mikrofon
Bunyi mikrofon: hidup
Bunyi mikrofon: diredamkan
Output video tidak tersedia (kamera %@).
Tolak
Bintang dan model
Ikut tetapan peranti
PADAM
Padamkan rakaman ini?
Padam muat turun
Padamkan muat turun?
Padamkan video yang dirakam?
Padam semua rekod
Padamkan semua rekod?
Padamkan semua video luar talian
Padamkan semua video di luar talian?
Pada kad video, ketik "Muat Turun Luar Talian" (tahan untuk memilih kualiti). Dalam Shorties: tahan bahagian tengah skrin › “Muat turun luar talian”.\n\nVideo yang dimuat turun boleh dimainkan tanpa sambungan.
Sistem
Teg: %@
Penimbal video dikosongkan.
Trend
Trend hari ini
Uji Kalkulator Gewang
Sentuh video untuk membuka failnya.
Sentuh untuk membaca di luar talian · leret ke kiri untuk memadam · tahan untuk mendapatkan lebih banyak pilihan.
Sentuh untuk menjeda
Sentuh untuk menyambung semula
Sentiasa dalam mod jelas
Sentiasa dalam mod gelap
Semua
Semua muat turun dijeda semasa main balik dan kemudian disambung semula sendiri.
Kosongkan semua
Jeda segalanya
Bawa balik semua
Padam semua
Semua
Isih: %@
susun mengikut
Tiga
Muat turun selebihnya video terlebih dahulu — sesuai untuk sambungan yang lemah
Muat turun HLS tidak boleh dilakukan pada peranti ini.
Muat turun dibatalkan
Muat turun sedang dijalankan
Muat turun terganggu — ketik untuk menyambung semula.
Muat turun bermula · Akaun › Video luar talian
Muat turun bermula · cari dalam Akaun › Video luar talian
Muat turun dipadamkan
Muat turun semasa bermain
Muat turun… %@
Muat turun
Muat turun luar talian
Muat turun luar talian (%@p)
Dimuat turun · %@
URL pengesahan tidak sah.
URL log masuk tidak sah.
URL penanda halaman tidak sah.
URL tidak sah
A
Hanya satu muat turun pada satu masa, keutamaan rendah, semasa main balik.
Hanya satu sambungan…
Hanya video HD secara lalai
Gunakan alamat e-mel akaun anda (bukan nama panggilan) untuk log masuk.
VPN yang disambungkan
VPN Bersambung ✓
Pemotongan VPN
VPN terputus sambungan
VPN terputus sambungan · video luar talian tersedia
VPN luaran
Pengesahan dua faktor diperlukan.
Untuk mengesahkan
Sahkan kod
Kunci kod
Kunci kod dilumpuhkan.
Kunci sekarang
Sila beri tajuk senarai main.
Sila masukkan alamat e-mel yang dikaitkan dengan akaun anda (bukan nama panggilan).
Sila masukkan kod yang diterima.
Sila masukkan alamat e-mel dan kata laluan anda.
Kosongkan senarai "Disimpan".
Kosongkan cache imej
Kosongkan penimbal video
Video
Video ditambahkan pada senarai main
Video asal
Video besar + kamera lakaran kenit
Video Tarik Dalam
Video luar talian
Video tidak tersedia
Video dimuat naik
Video
Video asal
Video profil
Video luar talian
Video luar talian dialih keluar.
Video luar talian, rakaman, lakaran kecil dan cache disulitkan (AES-256) dengan kunci disimpan dalam rantai kunci iPhone ini. Nama fail neutral: tiada apa yang boleh dibaca dengan mencari fail aplikasi.
Video tempatan dialih keluar.
Video, bintang, model, saluran…
Ungu
Titik perpuluhan
Kelajuan
Kelajuan membaca
Kelajuan dan pilihan
Lihat
Lihat fail
Tonton video asal
Lihat profil
Lihat video asal (%@)
Lihat video saya di luar talian
Video anda yang disimpan akan dipaparkan di sini.\nLog masuk untuk mencari kegemaran akaun anda.
Video dan kod laluan anda yang disimpan secara tempatan akan dikekalkan.
Video anda yang disimpan secara tempatan akan disimpan.
VPN luaran anda baru sahaja terputus sambungan. Sambungan anda tidak lagi dilindungi.
Sambungan anda melalui VPN sekali lagi.
Anda tidak menggunakan Wi-Fi. Muat turun juga?
Anda tidak menggunakan Wi-Fi. Video 720p selalunya mempunyai berat 150 hingga 300 MB. Muat turunnya juga?
Anda berada di luar talian
Anda di luar talian — video anda yang dimuat turun kekal tersedia.
Pandangan
Pengesahan…
Semak semasa dibuka
Wi-Fi pantas: muat turun tunggal dengan keutamaan rendah. Sambungan lemah, pemuatan selular atau video: jeda, sambung semula pada akhir main balik.
Sifar
belakang
pengiraan masa yang tinggal...
calcul'ette menyemak bahawa VPN luaran aktif (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN, dll.). Pengesahan dilakukan di latar belakang apabila dibuka, walaupun sebelum membuka kunci; amaran dipaparkan sejurus selepas membuka kunci. Tiada mesej jika VPN disambungkan.
rantai
Sudah
sedang membaca
baki %@ min
baki %@ min %@ s
baki %@s
baki %@ j %@
tinggal lebih dari sehari
video
video
Pada setiap pembukaan
Ditampilkan
Tentang
Tengok nanti
Kegagalan
Gagal: %@
Log masuk gagal.
Pengesahan kod gagal.
Muat turun gagal
Kegagalan aliran
Gagal — Cuba Lagi
Tidak dapat menulis (ruang simpanan?) — sentuh untuk menyambung semula.
sama
Zamrud
negeri
Status VPN
Status Akaun
▶︎ %@ video asal
▶︎ 1 video asal
🔒 Kamera dan mikrofon TIDAK PERNAH dihidupkan dengan sendirinya: hanya apabila anda menyentuh 🎥 “Filem” (sebelum atau semasa video). Lencana RKM merah kekal kelihatan semasa ia aktif dan rakaman terhenti secara automatik jika anda keluar dari video, apl masuk ke latar belakang atau terkunci. Video kekal dalam apl, disulitkan, di luar iCloud, tidak pernah dihantar melalui internet atau ditambahkan pada Foto tanpa kebenaran anda.
🔒 Peribadi: Hanya disimpan dalam apl, disulitkan oleh iOS, tidak pernah dihantar melalui internet atau ditambahkan pada Foto tanpa kebenaran anda dan dilindungi oleh kunci.
Bahasa antara muka
Bahasa
Terjemah tajuk video
Tajuk video diterjemahkan melalui Internet (Terjemahan Google). Selebihnya antara muka diterjemahkan secara tempatan, tanpa sambungan.
Tukar bahasa
Mohon
Bahasa yang diterapkan.
Perancis
Sistem (%@)
Antara muka diterjemahkan secara tempatan (tiada log masuk diperlukan). Hanya tajuk video boleh diterjemahkan melalui Internet jika pilihan didayakan.
Auto
Biasalah
Rehat
Senarai main
Senarai main
Cadangan
Versi
Atas
Celana pendek
Celana pendek
Bintang
Sokong projek ini
Sokong saya di Ko-fi
GitHub saya
Terima kasih atas sokongan anda ❤️
"""#
    ]
}
