import AppKit
import CoreAudio
import EventKit
import QuartzCore

// What the person most likely wants right now: up to three pills under the empty command field, and now and then an offer
// that the pet makes by itself. Everything is decided on this Mac from what Claude9 holds already: no Claude, no network.
// What was seen stays in memory for as long as it is in front. Only counters are kept: how often a kind of idea was
// shown, used and passed over.

struct Idea: Equatable { let kind: String; let title: String; let symbol: String; let command: String }

struct IdeaCount: Equatable {
    var shown = 0, used = 0, ignored = 0
    /// One for something new, up to 1.8 for what is always taken, down to 0.6 for what never is.
    var weight: Double { 0.55 + 1.35 * Double(used + 1) / Double(used + ignored + 3) }
}

/// What kind of thing is in front.
enum IdeaPlace: String { case none, page, video, search, mail, chat, sheet, doc, note, slides, pdf, picture, code, shell, finder, calendar, claude, music, meeting, other }
enum IdeaTrouble: String { case none, shell, dialog, save }
enum IdeaCopy: String { case words, link, picture, files }

// MARK: - what the choice is made from

/// Plain values, so that it can be tested. No text from the screen is in it but the window's title and the app's name.
struct IdeaScene {
    var bundle = "", app = "", window = ""
    var place = IdeaPlace.none
    /// A sign-in, a payment, a bank, a private window: nothing is offered there.
    var closed = false
    var site = "", path = ""
    var prose = 0                       // letters of running text in view
    var tongue: String?                 // the language of that text, when it is not one of the person's
    var links = 0, stories = 0          // stories: links as long as a headline
    var rows = 0, cells = 0
    var blanks = 0                      // fields to fill in that are still blank
    var composing = false, draft = 0    // a mail or message is being written, and how many words it has
    var formula = false, range = false  // of a sheet
    var inShop = false                  // a page with something to put into a basket
    var trouble = IdeaTrouble.none
    var asks = false                    // a dialog wants an answer
    var working = false                 // the Claude app is still answering
    // Selected text: only what is known about it.
    var selected = 0, selectedForeign = false, selectedEditable = false
    var files = 0                       // selected in the Finder
    var copied: IdeaCopy?, copiedAgo = 1e9
    var hour = 12, weekend = false
    /// nil: not asked yet. false: the person said no.
    var calendar: Bool?
    var asked: [(text: String, times: Int)] = []        // what the person asked for in this app before, newest first
    var counts: [String: IdeaCount] = [:]
    var mine = ["en"]                   // the person's languages
    var key = 0                         // stands for the window, for "never twice for the same one"

    // MARK: reading the list of controls

    private static let browsers: Set<String> = chromiumBundles.union(["com.apple.Safari", "com.apple.SafariTechnologyPreview", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
                                                                      "org.mozilla.nightly", "com.kagi.kagimacOS", "app.zen-browser.zen", "com.openai.atlas"])
    private static let places: [String: IdeaPlace] = {
        var d: [String: IdeaPlace] = [:]
        func put(_ p: IdeaPlace, _ l: String) { for b in l.split(separator: " ") { d[String(b)] = p } }
        put(.mail, "com.apple.mail com.microsoft.Outlook com.readdle.smartemail-Mac com.readdle.SparkDesktop com.mimestream.Mimestream")
        put(.chat, "com.apple.MobileSMS com.tinyspeck.slackmacgap com.hnc.Discord net.whatsapp.WhatsApp ru.keepcoder.Telegram org.telegram.desktop com.microsoft.teams2 com.microsoft.teams "
            + "com.facebook.archon org.whispersystems.signal-desktop com.tencent.xinWeChat jp.naver.line.mac com.viber.osx im.riot.app Mattermost.Desktop com.automattic.beeper.desktop com.kakao.KakaoTalkMac")
        put(.sheet, "com.microsoft.Excel com.apple.iWork.Numbers com.apple.Numbers org.libreoffice.calc")
        put(.doc, "com.microsoft.Word com.apple.iWork.Pages com.apple.Pages com.apple.TextEdit pro.writer.mac net.ia.iaWriter com.ulyssesapp.mac")
        put(.note, "com.apple.Notes net.shinyfrog.bear md.obsidian")
        put(.slides, "com.microsoft.Powerpoint com.apple.iWork.Keynote com.apple.Keynote")
        put(.pdf, "com.adobe.Reader com.adobe.Acrobat.Pro net.sourceforge.skim-app.skim com.readdle.PDFExpert-Mac")
        put(.shell, "com.apple.Terminal com.googlecode.iterm2 dev.warp.Warp-Stable net.kovidgoyal.kitty org.alacritty io.alacritty com.mitchellh.ghostty com.github.wez.wezterm co.zeit.hyper org.tabby")
        put(.code, "com.apple.dt.Xcode com.microsoft.VSCode com.microsoft.VSCodeInsiders com.todesktop.230313mzl4w4u92 dev.zed.Zed com.exafunction.windsurf com.vscodium com.google.android.studio com.panic.Nova com.sublimetext.4")
        put(.finder, "com.apple.finder")
        put(.calendar, "com.apple.iCal com.flexibits.fantastical2.mac com.cron.electron com.busymac.busycal3")
        put(.claude, "com.anthropic.claudefordesktop")
        put(.music, "com.apple.Music com.spotify.client")
        put(.meeting, "us.zoom.xos com.apple.FaceTime com.webex.meetingmanager Cisco-Systems.Spark")
        return d
    }()

    /// Is one of these in it? Byte by byte: this runs over every field of the window in front, every two seconds, and `contains` of two strings takes fifty times as long.
    private static func any(_ s: String, _ l: [String]) -> Bool {
        var s = s.utf8.allSatisfy { $0 < 0x80 } ? s : s.precomposedStringWithCanonicalMapping
        return s.withUTF8 { h in
            l.contains { w in
                var w = w
                return w.withUTF8 { n in n.isEmpty || n.count <= h.count && memmem(h.baseAddress!, h.count, n.baseAddress!, n.count) != nil }
            }
        }
    }

    private static let incognito = ["incognito", "inprivate", "private browsing", "privates surfen", "inkognito", "navigation privée", "navegación privada", "navegação privada", "navegação anônima",
                                    "navigazione privata", "navigazione in incognito", "incógnito", "privénavigatie", "プライベートブラウズ", "シークレット", "无痕", "無痕", "隐私浏览", "инкогнито"]
    private static let paying: Set<Substring> = ["billing", "cart", "basket", "warenkorb", "kasse", "pay"]
    private static let banks = ["bank", "paypal.", "revolut.", "sparkasse", "wellsfargo", "klarna.", "coinbase.", "binance.", "1password.", "bitwarden.",
                                "lastpass.", "dashlane.", "accounts.google.", "login.", "signin.", "appleid.apple.", "account.apple."]
    private static let bankSites = ["wise.com", "chase.com", "stripe.com", "kraken.com"]       // short names that stand in others too ("likewise.com")
    private static let doors = ["sign in", "sign on", "log in", "login", "signin", "anmelden", "anmeldung", "einloggen", "se connecter", "connexion", "iniciar sesión", "entrar", "accedi", "inloggen"]
    private static let tills = ["checkout", "kasse", "paiement", "your cart", "shopping cart", "your basket"]

    /// Signing in, paying, a bank. By whole words and whole parts of the address: "Design inspiration" holds "sign in",
    /// and "git-checkout" is a page to read.
    private func secluded(_ title: String) -> Bool {
        if IdeaScene.any(site, IdeaScene.banks) || IdeaScene.bankSites.contains(where: { site == $0 || site.hasSuffix("." + $0) }) { return true }
        let hub = github("")
        if path.prefix(while: { $0 != "?" }).split(whereSeparator: { "/#".contains($0) }).contains(where: { IdeaScene.paying.contains($0) || $0.hasPrefix("payment") || $0.hasPrefix("checkout") && !hub }) { return true }
        var t = title.replacingOccurrences(of: "sign-in", with: "sign in").replacingOccurrences(of: "log-in", with: "log in")
        for c in [" - ", " – ", " — ", " | ", " · ", " • ", ": ", " / "] { t = t.replacingOccurrences(of: c, with: "\n") }
        return t.split(separator: "\n").contains { p in
            IdeaScene.doors.contains { p == $0 || p.hasPrefix($0 + " ") || p.hasSuffix(" " + $0) } || IdeaScene.tills.contains { p == $0 || p.hasPrefix($0 + " ") || $0.contains(" ") && p.hasSuffix(" " + $0) }
        }
    }
    private static let cards = ["card number", "cvv", "cvc", "security code", "kartennummer", "prüfnummer", "numéro de carte", "número de tarjeta", "número do cartão", "numero di carta", "iban", "カード番号", "卡号", "номер карты",
                                "social security", "passport n", "steuer-id"]
    private static let basket = ["add to cart", "add to basket", "add to bag", "in den warenkorb", "in den einkaufswagen", "ajouter au panier", "añadir al carrito", "añadir a la cesta", "agregar al carrito", "adicionar ao carrinho",
                                 "aggiungi al carrello", "in winkelwagen", "カートに入れる", "加入购物车", "加入購物車", "장바구니", "в корзину"]
    private static let notForms = ["search", "address", "url", "find", "filter", "message", "comment", "reply", "suche", "recherche", "buscar", "cerca", "zoek", "検索", "搜索", "поиск", "adresse und such", "chat"]
    private static let heads = ["to:", "to", "cc:", "cc", "subject", "subject:", "an:", "an", "betreff", "betreff:", "à :", "à", "objet", "objet :", "objet:", "para:", "para", "asunto", "asunto:", "assunto", "assunto:",
                                "a:", "oggetto", "oggetto:", "aan", "aan:", "onderwerp", "onderwerp:", "宛先:", "件名:", "收件人:", "主题:", "кому:", "тема:", "to recipients", "add a subject"]

    // Dialogs. `ends`: buttons that close one, in many languages.
    private static let ends: Set<String> = ["ok", "cancel", "close", "got it", "dismiss", "try again", "retry", "no", "yes", "don’t save", "don't save", "ignore", "abbrechen", "schließen", "nein", "ja", "annuler", "fermer", "non", "oui",
                                            "cancelar", "cerrar", "aceptar", "sí", "fechar", "não", "sim", "annulla", "chiudi", "annuleer", "annuleren", "sluit", "avbryt", "annuller", "anuluj", "отмена", "отменить", "закрыть", "да", "нет",
                                            "キャンセル", "閉じる", "いいえ", "はい", "取消", "关闭", "關閉", "好", "确定", "確定", "취소", "확인", "닫기", "iptal", "tamam"]
    private static let wrong = ["error", "couldn’t", "couldn't", "could not", "unable to", "failed", "failure", "not responding", "quit unexpectedly", "went wrong", "fehler", "konnte nicht", "konnten nicht", "fehlgeschlagen",
                                "erreur", "n’a pas pu", "n'a pas pu", "échec", "no se pudo", "no se ha podido", "não foi possível", "erro", "errore", "non è stato possibile", "kon niet", "mislukt", "fout", "det gick inte", "kunne ikke",
                                "nie udało", "ошибка", "не удалось", "できませんでした", "エラー", "失敗", "错误", "錯誤", "失败", "오류", "yapılamadı"]
    /// These stand in questions too ("Delete it? You can't undo this."), and then nothing has gone wrong yet.
    private static let perhaps = ["can’t", "can't", "cannot", "damaged", "problem", "not enough", "kann nicht", "nicht möglich", "impossible", "ne peut pas", "no se puede", "não é possível", "impossibile", "non può", "kan niet",
                                  "nie można", "невозможно", "できません", "无法", "無法", "할 수 없"]
    private static let saving = ["save", "saving", "sichern", "gesichert", "speicher", "enregistr", "sauvegard", "guardar", "guardad", "salvar", "salvat", "salvo", "opslaan", "bewaar", "opgeslagen", "spara", "gemme", "gemt", "zapis", "сохран", "保存", "儲存", "저장", "kaydet"]
    private static let bad = ["error:", "error[", "npm error ", "command not found", "traceback (most", "fatal:", "npm err!", "exception:", "exception in ", "no such file or directory", "permission denied", "segmentation fault", "panic:",
                              "build failed", "undefined reference", "undefined:", "cannot find ", "failed:", "failed with", "failed to ", "failed at ", "not recognized", "unresolved identifier", "abort trap"]

    /// A line in a terminal that says something went wrong, among the last ones. "Fix error handling" in a list of changes
    /// says nothing of the kind.
    private static func ailing(_ text: String) -> Bool {
        let lines = text.suffix(1600).split(whereSeparator: \.isNewline).filter { $0.contains { !$0.isWhitespace } }.suffix(12)
        return lines.contains { l in
            let s = l.prefix(300).lowercased()
            let hit = any(s, bad) || (s.contains("error ") && s.range(of: "(^|[\\s*:])error (ts)?\\d", options: .regularExpression) != nil) || s.hasPrefix("error ")
            if hit { return !any(s, ["no error", "errors: 0"]) && s.range(of: "(^|\\D)0 (error|failed)", options: .regularExpression) == nil }
            return s.contains(" failed") && s.range(of: "(^|\\D)[1-9]\\d* (tests? )?failed", options: .regularExpression) != nil
        }
    }
    /// "2 errors", "Errors: 1": what an editor says about the code. Not "0 errors".
    private static func countsErrors(_ s: String) -> Bool {
        if s == "build failed" { return true }
        guard s.count < 60, s.contains("error") else { return false }
        let w = s.split { !($0.isLetter || $0.isNumber) }
        for i in w.indices where w[i] == "error" || w[i] == "errors" {
            if i > 0, let n = Int(w[i - 1]) { if n > 0 { return true }; return false }
            if i + 1 < w.count, let n = Int(w[i + 1]) { return n > 0 }
        }
        return s.hasPrefix("error:")
    }

    /// "B12": where a cell is, not what is in it.
    private static func isPlace(_ s: String) -> Bool {
        let u = s.utf8, l = u.prefix { $0 >= 0x41 && $0 <= 0x5A }
        return u.count <= 10 && (1...3).contains(l.count) && l.count < u.count && u.dropFirst(l.count).allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// How many words, up to about a thousand: more makes no difference here. Chinese and Japanese put no spaces between
    /// theirs, so two signs count as one.
    static func words(_ s: String) -> Int {
        var n = 0, signs = 0, inside = false
        for b in s.utf8.prefix(8000) {
            let gap = b == 0x20 || b >= 9 && b <= 13
            if !gap, !inside { n += 1 }
            if b >= 0xE3, b <= 0xE9 { signs += 1 }
            inside = !gap
        }
        return n + signs / 2
    }

    /// The address in the field at the top of a browser: Safari shows only the site, the others all of it.
    private static func address(_ v: String) -> (host: String, path: String)? {
        guard v.utf8.count >= 4, v.utf8.count < 6000, v.utf8.contains(0x2E), !v.utf8.contains(0x20) else { return nil }
        var s = Substring(v)
        if let r = s.range(of: "://") { s = s[r.upperBound...] }
        let cut = s.firstIndex { "/?#".contains($0) } ?? s.endIndex, host = s[..<cut].lowercased().split(separator: ":").first.map(String.init) ?? ""
        guard let dot = host.lastIndex(of: "."), host.distance(from: dot, to: host.endIndex) > 2, host[host.index(after: dot)...].allSatisfy(\.isLetter) else { return nil }
        return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, String(s[cut...].prefix(400)).lowercased())
    }

    /// One pass over the list of a window. Reads nothing from any app.
    static func read(bundle: String, app: String, window: String, nodes: [Node], mine: [String] = ["en"]) -> IdeaScene {
        var s = IdeaScene()
        s.bundle = bundle; s.app = app; s.window = window; s.mine = mine
        let title = window.lowercased(), web = browsers.contains(bundle)
        s.place = places[bundle] ?? (bundle.isEmpty ? .none : bundle.hasPrefix("com.jetbrains.") ? .code : .other)

        var sample = "", buttons: [Int] = [], statics: [Int] = [], fields: [Int] = [], top = CGFloat.greatestFiniteMagnitude, secret = false, inCart = false, longest = 0, hasWeb = false, errors = false
        for (i, n) in nodes.enumerated() {
            switch n.role {
            case "AXStaticText", "AXHeading":
                statics.append(i)
                let c = n.fullLabel.utf8.count
                if c >= 40 { s.prose += c; if sample.utf8.count < 1500 { sample += n.fullLabel.prefix(500) + " " } }
                if s.place == .code, c < 60, !errors { errors = countsErrors(n.label.lowercased()) }
            case "AXSecureTextField": secret = true
            case "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField":
                fields.append(i)
                if web, n.frame.minY < top, let a = address(n.fullValue) { top = n.frame.minY; s.site = a.host; s.path = a.path }
            case "AXButton", "AXMenuButton", "AXPopUpButton":
                buttons.append(i)
                if web, !inCart, n.label.utf8.count < 60 { inCart = any(n.label.lowercased(), basket) }
                if s.place == .code, !errors, n.label.utf8.count < 60 { errors = countsErrors(n.label.lowercased()) }
            case "AXLink": s.links += 1
                let c = n.fullLabel.utf8.count
                if c >= 60 { s.prose += c / 2 }
                if web, c >= 25, n.fullLabel.utf8.prefix(300).reduce(0, { $1 == 0x20 ? $0 + 1 : $0 }) >= 3 || c >= 36 && n.fullLabel.utf8.first! >= 0xE0 { s.stories += 1 }
            case "AXCell": if !n.value.isEmpty || !n.label.isEmpty && !isPlace(n.label) { s.cells += 1 }
            case "AXRow": s.rows += 1
            case "AXWebArea": hasWeb = true
            default: break
            }
        }

        if web { s.web(title); s.inShop = inCart && s.place == .page }
        if secret || web && (any(title, incognito) || s.secluded(title)) { s.closed = true; return s }

        // Fields: what is still blank, what is being written, and what stands in the bars of a sheet.
        for i in fields {
            let n = nodes[i], l = n.label.lowercased()
            if any(l, cards) { s.closed = true; return s }
            if heads.contains(l), s.place == .mail { s.composing = true }
            let v = n.fullValue
            if s.place == .sheet {
                if v.utf8.first == 0x3D, v.utf8.count > 2 { s.formula = true }         // "="
                else if v.utf8.count < 24, v.contains(":"), v.range(of: "^\\$?[A-Z]{1,3}\\$?\\d+:\\$?[A-Z]{1,3}\\$?\\d+$", options: .regularExpression) != nil { s.range = true }
            }
            if s.place == .shell, !errors { errors = ailing(v.isEmpty ? n.fullLabel : v) }
            if n.role == "AXTextArea" || s.place == .chat, v != n.fullLabel, !v.isEmpty {
                let w = words(v)
                if w > longest { longest = w }
                if sample.utf8.count < 1500 { sample += v.prefix(500) + " " }
            }
            if v.utf8.count < 20, v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, n.enabled, !any(l, notForms), !(n.role == "AXSearchField") { s.blanks += 1 }
        }
        s.draft = longest
        if s.place == .sheet, !s.range {
            // The bar at the bottom adds up what is selected, once there is more than one cell.
            s.range = statics.contains { i in
                let l = nodes[i].label.lowercased()
                return l.utf8.count < 60 && l.contains(where: \.isNumber) && any(l, ["sum:", "summe:", "somme", "suma:", "soma:", "somma:", "average:", "mittelwert", "moyenne", "合計", "求和"])
            }
        }
        if s.place == .claude { s.working = buttons.contains { let l = nodes[$0].label.lowercased(); return nodes[$0].enabled && (l == "stop" || l == "stop response" || l == "stop generating") } }
        if errors { s.trouble = .shell }
        // Pages and chats talk about errors and have buttons called Retry. There only a small window of its own is a dialog.
        let talk = web || [.claude, .chat, .code, .other].contains(s.place) && hasWeb || [.claude, .chat, .code].contains(s.place) && nodes.count > 60
        if !(web && hasWeb), !(talk && nodes.count > 40), s.place != .shell { s.dialog(nodes, buttons, statics, fields) }

        if s.prose + sample.utf8.count > 200, let t = IdeaTongue.of(sample), IdeaTongue.foreign(t, mine) { s.tongue = t }
        if bundle == "com.apple.Preview" { s.place = title.contains(".pdf") ? .pdf : any(title, [".png", ".jpg", ".jpeg", ".heic", ".tif", ".gif", ".webp"]) ? .picture : .other }
        return s
    }

    /// What kind of page it is, by its address, else by its title.
    private mutating func web(_ title: String) {
        func at(_ l: String...) -> Bool { l.contains { site == $0 || site.hasSuffix("." + $0) } }
        place = .page
        if at("youtube.com") ? path.hasPrefix("/watch") || path.hasPrefix("/live/") || path.isEmpty && title.contains(" - youtube") : site.isEmpty && title.contains(" - youtube") { place = .video }
        else if at("youtube.com") { place = .other }
        else if at("vimeo.com"), path.dropFirst().first?.isNumber == true { place = .video }
        else if at("ted.com"), path.hasPrefix("/talks/") { place = .video }
        else if at("loom.com"), path.hasPrefix("/share/") { place = .video }
        else if at("mail.google.com", "outlook.office.com", "outlook.live.com", "outlook.cloud.microsoft", "mail.proton.me", "mail.yahoo.com", "fastmail.com") { place = path.hasPrefix("/calendar") ? .calendar : .mail }
        else if at("web.whatsapp.com", "app.slack.com", "teams.microsoft.com", "teams.cloud.microsoft", "messenger.com", "web.telegram.org", "discord.com", "chat.google.com", "messages.google.com") { place = .chat }
        else if at("calendar.google.com", "calendar.notion.so") { place = .calendar }
        else if at("docs.google.com") {
            place = path.hasPrefix("/spreadsheets") || title.contains("google sheets") || title.contains("google tabellen") ? .sheet
                : path.hasPrefix("/presentation") || title.contains("google slides") ? .slides : path.hasPrefix("/forms") ? .page : .doc
        }
        else if at("claude.ai") { place = .claude }
        else if at("meet.google.com", "zoom.us", "whereby.com") { place = .meeting }
        else if at("facebook.com", "instagram.com", "tinder.com", "netflix.com", "open.spotify.com", "maps.google.com", "chatgpt.com", "gemini.google.com") || path.hasPrefix("/maps") { place = .other }
        else if path.hasPrefix("/search") && (site.hasPrefix("google.") || at("bing.com", "kagi.com", "ecosia.org", "search.brave.com")) || at("duckduckgo.com") && path.contains("q=") { place = .search }
        else if path.hasSuffix(".pdf") || title.hasSuffix(".pdf") || title.contains(".pdf - ") || path.contains(".pdf?") || path.contains(".pdf#") { place = .pdf }
    }

    /// A question or a warning on top of the window: a button that closes it, others beside it, a few words above.
    private mutating func dialog(_ nodes: [Node], _ buttons: [Int], _ statics: [Int], _ fields: [Int]) {
        // (A window with dozens of buttons called Close is a list, not a question.)
        let closers = buttons.filter { nodes[$0].enabled && nodes[$0].label.utf8.count < 24 && IdeaScene.ends.contains(nodes[$0].label.lowercased()) }
        guard closers.count <= 24 else { return }
        for b in closers {
            let f = nodes[b].frame
            let near = CGRect(x: f.minX - 380, y: f.minY - 260, width: f.width + 760, height: 260 + f.height + 40)
            let beside = buttons.filter { $0 != b && !nodes[$0].label.isEmpty && (abs(nodes[$0].frame.midY - f.midY) < 16 && abs(nodes[$0].frame.midX - f.midX) < 420 || abs(nodes[$0].frame.midX - f.midX) < 6 && abs(nodes[$0].frame.midY - f.midY) < 44) }
            guard beside.count <= 4, !beside.isEmpty || ["ok", "close", "tamam", "확인", "好", "确定", "確定", "schließen", "fermer", "aceptar"].contains(nodes[b].label.lowercased()) else { continue }
            if fields.contains(where: { near.intersects(nodes[$0].frame) }) { continue }                                 // a panel to save or to search
            let said = statics.filter { near.contains(CGPoint(x: nodes[$0].frame.midX, y: nodes[$0].frame.midY)) && nodes[$0].frame.minY < f.maxY }
            guard !said.isEmpty, said.count <= 8 else { continue }
            let t = said.map { nodes[$0].fullLabel.prefix(400).lowercased() }.joined(separator: " ")
            guard t.count >= 6 else { continue }
            let question = t.contains("?") || t.contains("？")
            if IdeaScene.any(t, IdeaScene.wrong) || !question && IdeaScene.any(t, IdeaScene.perhaps) { trouble = IdeaScene.any(t, IdeaScene.saving) ? .save : .dialog; return }
            // "Do you want to keep the changes?" needs no explaining.
            if question, !IdeaScene.any(t, IdeaScene.saving) { asks = true; return }
        }
    }
}

/// Which language a text is in: by its letters, else by its small words. Takes microseconds and gives the same answer
/// every time. nil when it cannot tell.
enum IdeaTongue {
    private static let small: [(String, Set<String>)] = [
        ("en", ["the", "and", "of", "to", "is", "in", "that", "for", "with", "was", "are", "this", "you", "it", "on", "have", "not", "be"]),
        ("de", ["der", "die", "das", "und", "ist", "nicht", "mit", "ein", "eine", "den", "von", "zu", "auf", "für", "sich", "wir", "sie", "dem", "auch", "im"]),
        ("fr", ["le", "la", "les", "des", "et", "est", "dans", "une", "un", "pour", "que", "qui", "sur", "pas", "vous", "nous", "du", "au", "ce", "avec"]),
        ("es", ["el", "la", "los", "las", "y", "que", "en", "un", "una", "por", "con", "para", "del", "se", "es", "no", "su", "al", "más", "como"]),
        ("it", ["il", "di", "che", "la", "per", "un", "una", "non", "sono", "con", "del", "della", "è", "gli", "si", "nel", "alla", "anche", "le", "da"]),
        ("pt", ["o", "a", "os", "que", "de", "não", "uma", "um", "para", "com", "do", "da", "em", "no", "na", "mais", "por", "você", "são", "ao"]),
        ("nl", ["de", "het", "een", "en", "van", "niet", "is", "dat", "op", "te", "met", "voor", "zijn", "aan", "ook", "maar", "wij", "je", "naar", "bij"]),
        ("sv", ["och", "att", "det", "som", "är", "en", "på", "för", "med", "inte", "av", "den", "ett", "till", "jag", "vi", "har", "om"]),
        ("da", ["og", "at", "det", "er", "en", "på", "for", "med", "ikke", "af", "den", "et", "til", "jeg", "vi", "har", "som", "blev"]),
        ("pl", ["i", "w", "nie", "na", "się", "z", "do", "to", "że", "jest", "o", "jak", "ale", "po", "co", "tak", "dla", "przez"]),
        ("tr", ["ve", "bir", "bu", "için", "ile", "da", "de", "çok", "ne", "olarak", "daha", "var", "gibi", "olan", "ama", "değil"]),
    ]
    static func of(_ text: String) -> String? {
        var n = 0, other: [String: Int] = [:]
        for u in text.unicodeScalars.prefix(1500) where u.properties.isAlphabetic {
            n += 1
            let c: String?
            switch u.value {
            case 0x370...0x3FF: c = "el"
            case 0x400...0x4FF: c = "ru"
            case 0x590...0x5FF: c = "he"
            case 0x600...0x6FF: c = "ar"
            case 0x900...0x97F: c = "hi"
            case 0xE00...0xE7F: c = "th"
            case 0x3040...0x30FF: c = "ja"
            case 0xAC00...0xD7AF: c = "ko"
            case 0x4E00...0x9FFF: c = "zh"
            default: c = nil
            }
            if let c { other[c, default: 0] += 1 }
        }
        guard n >= 4 else { return nil }
        if other.values.reduce(0, +) * 2 > n {
            if other["ja", default: 0] * 8 > n { return "ja" }                  // Japanese is written with Chinese signs too
            return other.max { $0.value < $1.value }?.key
        }
        let w = text.prefix(1500).lowercased().split { !$0.isLetter }
        guard w.count >= 4 else { return nil }
        let l = small.map { t in (t.0, w.reduce(0) { $0 + (t.1.contains(String($1)) ? 1 : 0) }) }.sorted { $0.1 > $1.1 }
        // Names and code hold hardly any small words. Two languages close to each other: no guess.
        guard l[0].1 >= 2, l[0].1 * 8 >= w.count, l[0].1 * 4 > l[1].1 * 5 else { return nil }
        return l[0].0
    }
    /// These cannot be told apart by what is counted here, or whoever reads one reads the other.
    private static let near: [String: Set<String>] = ["ru": ["uk", "be", "bg", "sr", "mk", "kk", "ky", "mn", "tg"], "ar": ["fa", "ur", "ps", "ug", "ckb"], "hi": ["mr", "ne", "sa"], "he": ["yi"], "da": ["nb", "nn", "no"], "sv": ["nb", "nn", "no"], "es": ["ca", "gl"], "pt": ["gl"], "nl": ["af"]]
    static func foreign(_ code: String, _ mine: [String]) -> Bool { !mine.contains(code) && near[code, default: []].isDisjoint(with: mine) }
    /// For a sentence about the text; empty when it could as well be another language with the same letters.
    static func remark(_ code: String) -> String { ["ru", "ar", "hi", "da"].contains(code) ? "" : " It is written in \(name(code))." }
    static func name(_ code: String) -> String { Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English" }
}

// MARK: - the choice

enum Ideas {
    private static let least = 40.0

    /// Best first. Pure: the same scene gives the same ideas.
    static func list(_ s: IdeaScene, most: Int = 3) -> [Idea] {
        guard !s.closed, most > 0 else { return [] }
        var l: [(score: Double, idea: Idea)] = []
        func add(_ score: Double, _ kind: String, _ title: String, _ symbol: String, _ command: String) {
            l.append((score * (s.counts[kind] ?? IdeaCount()).weight, Idea(kind: kind, title: title, symbol: symbol, command: command)))
        }
        let own = IdeaTongue.name(s.mine.first ?? "en"), web = !s.site.isEmpty, noun = web ? " that is open in the browser" : " that is open"

        // A dialog stands in the way of everything else, so nothing else is offered.
        if s.trouble == .save || s.trouble == .dialog || s.asks {
            if s.trouble == .save { add(92, "dialog.save", "Find a way to save it", "externaldrive.badge.checkmark", saveIt) }
            if s.asks { add(80, "dialog.ask", "Explain what this asks", "questionmark.bubble", "Explain in two short, plain sentences what the dialog on the screen wants to know, and what each of its buttons would do. Do not press any of them.") }
            else { add(84, "dialog.explain", "Explain this error", "exclamationmark.bubble", "Explain in two short, plain sentences what the dialog on the screen says went wrong and what I can do about it. Do not press anything.") }
            if s.trouble == .dialog { add(78, "dialog.fix", "Fix this for me", "wrench.and.screwdriver", fixIt) }
            return best(l, most)
        }

        // Selected text comes before the window it stands in.
        // (In a sheet the cells count, and a cell's text is not something to polish.)
        if s.selected > 0, s.place != .sheet || s.selectedForeign {
            if s.selectedForeign { add(96, "sel.translate", "Translate the selection", "character.bubble", translate(own)) }
            else if s.selected >= 3, s.place != .code, s.place != .shell { add(48, "sel.translate", "Translate the selection", "character.bubble", "Translate what I have selected into the language I use most besides \(own), and show it as a card.") }
            if s.place == .sheet {
            } else if s.place == .code || s.place == .shell {
                add(s.trouble == .shell ? 86 : 92, "sel.code", "Explain the selection", "text.magnifyingglass", "Explain in a few short, plain sentences what the lines I have selected do, and say so if something is wrong with them. Show it as a card.")
            } else if s.selectedEditable {
                if s.selected >= 25 { add(90, "sel.shorter", "Make it shorter", "arrow.down.right.and.arrow.up.left", "Shorten what I have selected to about half. Keep the meaning and the way I write, and put the new version in its place.") }
                if s.selected >= 3 { add(88, "sel.fix", "Fix the spelling", "textformat.abc.dottedunderline", "Correct the spelling and the grammar of what I have selected. Keep my words and my tone, and put the corrected version in its place.") }
                if s.selected >= 6 { add(60, "sel.polish", "Make it sound better", "wand.and.stars", "Rewrite what I have selected so that it reads smoothly and friendly, in my own voice and about as long as now, and put it in place of the old version.") }
            } else {
                if s.place == .mail || s.place == .chat, s.selected >= 3 { add(94, "sel.reply", "Reply to this", "arrowshape.turn.up.left", "Draft an answer to what I have selected, short and in my own tone, and put it into the field for the answer. Do not send it.") }
                if s.selected >= 60 { add(90, "sel.sum", "Sum up the selection", "text.append", "Sum up what I have selected in three short points and show them as a card.") }
                if s.selected == 1 { add(90, "sel.word", "Explain this word", "character.book.closed", "Explain the word I have selected in one plain sentence, the way it is meant here, and show it as a card.") }
                else if s.selected < 200 { add(88, "sel.explain", "Explain the selection", "text.magnifyingglass", "Explain what I have selected in two or three short, plain sentences and show them as a card.") }
            }
        }

        switch s.place {
        case .page:
            if s.blanks >= 3 { add(88, "form.fill", "Fill this in for me", "square.and.pencil", fill) }
            if s.inShop { add(80, "shop.compare", "Find it for less", "tag", "Look for the product on the page that is open in the browser at other shops, and show me the three best prices as a card, with shipping and links. Do not order anything.") }
            if s.github("/pull/") || s.github("/merge_requests/") { add(88, "page.change", "Explain this change", "arrow.triangle.branch", "Explain in five short points what the pull request that is open in the browser does and what to look at closely, and show them as a card.") }
            if s.prose >= 500, s.blanks < 3 {
                if let t = s.tongue { add(92, "page.translate", "Translate this page", "character.bubble", "Tell me in \(own) what the page that is open in the browser says.\(IdeaTongue.remark(t)) Keep to its order and show it as a card.") }
                let front = s.path.count <= 1 && s.links >= 30 && !s.bundle.hasPrefix("com.apple.Safari")       // (Safari does not show the rest of the address)
                if front, web, s.stories >= 10 { add(82, "page.news", "Show the top stories", "newspaper", "Pick the five most important stories on the page that is open in the browser and show them as a card, one short line each.") }
                else if !s.inShop { add(86, "page.sum", "Sum up this page", "text.append", "Sum up the page that is open in the browser in five short points, then show them as a card.") }
                if s.prose >= 1500, !front, !s.inShop { add(56, "page.read", "Read it to me", "speaker.wave.2", "Read the article that is open in the browser aloud to me: its title and then the main points, in about one minute.") }
            }
        case .search:
            if s.prose >= 200 || s.links >= 5 { add(82, "search.sum", "Sum up these results", "text.append", "Read the best results of the search that is open in the browser and answer what I was looking for in a few short points, with the sources. Show it as a card.") }
        case .video:
            add(90, "video.sum", "Sum up this video", "play.rectangle", "Sum up the video that is open in the browser: what it says in five short points, with the times. Take the transcript or the description of the page, and show it as a card.")
            add(58, "video.steps", "List the key moments", "list.number", "List the key moments of the video that is open in the browser with their times, as a card, taken from its chapters or its transcript.")
        case .mail:
            if s.composing {
                if s.draft >= 5 || s.prose >= 120 { add(86, "write.fix", "Fix the spelling", "textformat.abc.dottedunderline", "Correct the spelling and the grammar of the mail I am writing. Keep my words and my tone. Do not send it.") }
                if s.draft >= 12 || s.prose >= 300 { add(74, "write.polish", "Make it sound better", "wand.and.stars", "Rewrite the mail I am writing so that it reads smoothly and friendly, in my own voice and not longer than now. Do not send it.") }
            } else if s.reading {
                if s.selected < 3 || s.selectedEditable { add(90, "mail.reply", "Draft a reply", "arrowshape.turn.up.left", "Draft a reply to the mail that is open, short and in my own tone. Open the reply window and write it there. Do not send it.") }
                add(s.prose >= 1200 ? 82 : 66, "mail.sum", "Sum up this mail", "text.append", "Sum up the mail that is open, with everything it quotes, in three short points, and say what is expected of me. Show it as a card.")
                if s.tongue != nil { add(92, "mail.translate", "Translate this mail", "character.bubble", "Tell me in \(own) what the mail that is open says, and show it as a card.") }
            } else if s.rows >= 5 || web { add(72, "mail.triage", "Show what needs a reply", "tray.full", "Look through the mails that are listed in the window in front and show me as a card which ones wait for an answer from me, the most urgent first, one short line each. Leave them as they are.") }
        case .chat:
            if s.draft >= 4 { add(84, "write.fix", "Fix the spelling", "textformat.abc.dottedunderline", "Correct the spelling and the grammar of what I have written in the field at the bottom. Keep my words and my tone. Do not send it.") }
            if s.prose >= 80 || s.rows >= 4 {
                if s.draft < 4, s.selected < 3 || s.selectedEditable { add(88, "chat.reply", "Draft a reply", "arrowshape.turn.up.left", "Draft a reply to the last thing that was said in the chat that is open, short and in my own tone, and write it into the field at the bottom. Do not send it.") }
                add(s.prose >= 600 ? 76 : 58, "chat.sum", "Sum up this chat", "text.append", "Sum up the chat that is open in three short points: what was decided, what is still open, and what is expected of me. Show it as a card.")
            }
        case .sheet:
            let known = s.cells > 0 || s.formula || s.range
            if known || !s.blankTitle {
                if s.formula { add(90, "sheet.formula", "Explain this formula", "function", "Explain in two or three short, plain sentences what the formula in the selected cell works out and which cells it uses. Say so if something is wrong with it. Show it as a card.") }
                if s.range { add(86, "sheet.chart", "Chart the selection", "chart.bar", "Draw a chart of the cells I have selected\(web ? "" : " in " + named(s.app, else: "the window in front")): the kind that shows these numbers best, with a short title, named axes and calm colours, placed beside the table so that it covers nothing. Look at it once at the end and correct what is off.") }
                add(88, "sheet.format", "Make this look good", "paintbrush", format(web ? "in the browser" : "in " + named(s.app, else: "front")))
                add(62, "sheet.check", "Look for mistakes", "checkmark.shield", "Check the sheet\(noun) for mistakes: formulas that break the pattern of their row or column, sums that leave cells out, numbers stored as words, doubles and odd values. Show what you find as a card with the cells. Leave the sheet as it is.")
            }
        case .doc:
            if s.draft >= 60 || web { add(80, "doc.sum", "Sum up this document", "text.append", "Sum up the document\(noun) in five short points and show them as a card.") }
            if s.draft >= 8 || web { add(82, "doc.fix", "Proofread it", "textformat.abc.dottedunderline", "Proofread the document\(noun): correct the spelling, the grammar and the commas, and keep my words and my tone. Then tell me in one sentence what you corrected.") }
            if s.draft >= 60, !web, s.bundle != "com.apple.TextEdit" { add(68, "doc.format", "Make this look good", "paintbrush", "Give the document that is open in \(named(s.app, else: "front")) a calm, professional look: real heading styles, one font, even spacing, aligned lists and tables, page numbers. Leave the words as they are. Look at it once at the end and correct what is off.") }
        case .note:
            if s.draft >= 60 { add(78, "doc.sum", "Sum up this note", "text.append", "Sum up the note that is open in three short points and show them as a card.") }
            if s.draft >= 8 {
                add(72, "note.todo", "Turn it into a to-do list", "checklist", "Take the things to do out of the note that is open and show them as a card I can tick off, the most urgent first. Leave the note as it is.")
                add(60, "doc.fix", "Fix the spelling", "textformat.abc.dottedunderline", "Correct the spelling and the grammar in the note that is open. Keep my words.")
            }
        case .slides:
            if web || !s.blankTitle {
                add(84, "slides.format", "Make this slide look good", "paintbrush", "Give the slide in front a calm, professional look: one main point, few words, aligned parts, enough space, colours that fit the rest. Leave what it says as it is. Look at it once at the end and correct what is off.")
                add(60, "slides.notes", "Write speaker notes", "note.text", "Write short speaker notes for the slide in front, the way I would say it, and put them into its notes.")
            }
        case .pdf:
            if s.blanks >= 3 { add(84, "form.fill", "Fill this in for me", "square.and.pencil", fill) }
            add(88, "pdf.sum", "Sum up this PDF", "doc.text.magnifyingglass", "Sum up the PDF\(noun), all of it and not only the page in view, in five short points, then show them as a card.")
            add(s.tongue != nil ? 92 : 50, s.tongue != nil ? "pdf.translate" : "pdf.dates", s.tongue != nil ? "Translate this PDF" : "List dates and amounts", s.tongue != nil ? "character.bubble" : "calendar.badge.clock",
                s.tongue != nil ? "Tell me in \(own) what the PDF\(noun) says, in its order, and show it as a card." : "List the dates, deadlines and amounts in the PDF\(noun) as a card, each with a few words on what it is about.")
        case .picture:
            add(66, "picture.words", "Copy the words in it", "text.viewfinder", "Read the words in the picture that is open and put them on the clipboard. Tell me in one sentence what it says.")
        case .code, .shell:
            if s.trouble == .shell {
                add(90, "error.explain", "Explain this error", "exclamationmark.bubble", "Explain in two or three short, plain sentences what the last error on the screen means and what causes it, and show it as a card.")
                add(84, "error.fix", "Fix this for me", "wrench.and.screwdriver", "Find out what causes the last error on the screen and correct it. Tell me in one sentence what it was.")
            }
        case .finder:
            if s.files >= 2 {
                add(88, "files.rename", "Rename them neatly", "character.cursor.ibeam", "Rename the files that are selected in the Finder so that their names follow one tidy pattern: short, with the date in front where there is one, and the endings as they are. Then show the old and the new names as a card.")
                add(84, "files.zip", "Zip them", "doc.zipper", "Zip the files that are selected in the Finder into one archive beside them, and show it in the Finder.")
            } else if s.files == 1 { add(52, "files.zip", "Zip it", "doc.zipper", "Zip what is selected in the Finder into an archive beside it, and show it in the Finder.") }
            else if s.untidy, s.rows == 0 || s.rows >= 8 { add(64, "files.sort", "Tidy up this folder", "folder.badge.gearshape", "Sort the files in the folder that is open in the Finder into folders by kind and month. Only move them, never delete one. Then tell me in one sentence where things are now.") }
        case .calendar:
            if s.calendar != false || web {
                add(90, "day.next", "What is next?", "calendar.badge.clock", s.calendar == false ? "Tell me what comes next in the calendar that is open in the browser." : "Show my next event")
                add(70, "day.free", "Find me a free hour", "clock.badge.checkmark", "Find the next free hours in my calendar this week, between nine and six, and show the best three as a card.")
            }
        case .claude:
            if s.working { add(92, "claude.wait", "Tell me when it is done", "bell", "Watch the Claude window in front, and as soon as its answer is finished tell me in one or two sentences what came out.") }
            else if s.prose >= 120 {
                add(86, "claude.read", "Read me the last answer", "speaker.wave.2", "Read the last answer in the Claude window in front aloud to me. When it is long, say the main points in about half a minute.")
                add(68, "claude.sum", "Sum up the last answer", "text.append", "Sum up the last answer in the Claude window in front in three short points and show them as a card.")
            }
        case .music: add(50, "music.now", "Show what is playing", "music.note", "Show what is playing")
        case .none, .other, .meeting: break
        }

        // Something just copied, when nothing is selected any more.
        if s.selected == 0, s.copiedAgo < 45, s.place != .meeting, let c = s.copied {
            switch c {
            case .words: add(47, "copied.words", "Explain what I copied", "doc.on.clipboard", "Look at what I have just copied and explain it in two or three short, plain sentences, as a card.")
            case .link: add(63, "copied.link", "Sum up the copied link", "link", "Open the link I have just copied and sum up what is there in five short points, as a card.")
            case .picture: add(61, "copied.picture", "Read the copied picture", "text.viewfinder", "Read the words in the picture I have just copied and put them on the clipboard in its place. Tell me in one sentence what it says.")
            case .files: if s.place != .finder || s.files == 0 { add(46, "copied.files", "Zip what I copied", "doc.zipper", "Zip the files I have just copied into one archive beside them, and show it in the Finder.") }
            }
        }

        // What they asked for here before, in their own words, when there is nothing private in them.
        for (i, a) in s.asked.prefix(12).enumerated() where a.times > 0 && !a.text.isEmpty {
            guard let t = IdeaWords.title(a.text), !l.contains(where: { $0.idea.title.lowercased() == t.lowercased() }) else { continue }
            add((a.times >= 2 ? 87 : 56) - Double(i), "again", t, "clock.arrow.circlepath", a.text)
            if l.filter({ $0.idea.kind == "again" }).count == 2 { break }
        }

        // The time of day.
        if s.calendar != false, s.place != .meeting {
            if (5..<11).contains(s.hour) { add(s.weekend || ![.none, .finder, .calendar, .other].contains(s.place) ? 50 : 65, "day.today", "What is on today?", "calendar", "Show my agenda") }
            else if (17..<23).contains(s.hour), s.place == .none || s.place == .finder || s.place == .calendar { add(46, "day.tomorrow", "What is on tomorrow?", "calendar", "What is on my calendar tomorrow") }
        }
        if (5..<9).contains(s.hour), s.place == .none || s.place == .finder { add(47, "day.weather", "Show the weather", "cloud.sun", "Show the weather") }
        return best(l, most)
    }

    private static func best(_ l: [(score: Double, idea: Idea)], _ most: Int) -> [Idea] {
        var out: [Idea] = []
        // (In the order they were added when two are as good.)
        for (_, e) in l.enumerated().sorted(by: { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }) where e.score >= least {
            if out.contains(where: { $0.title == e.idea.title || $0.command == e.idea.command }) { continue }
            out.append(e.idea)
            if out.count == most { break }
        }
        return out
    }

    // The longer commands. None of them holds a word that would allow Claude to send, delete or pay (see Permit).
    static let saveIt = "The file on the screen could not be saved. Read what the dialog says, find out why, and save it another way: under a new name or in another folder. Do not write over anything, and do not close the file. Then tell me in one sentence where it is."
    static let fixIt = "Something went wrong: read the dialog on the screen, find out what is behind it, and put it right if you can. Then tell me in one or two sentences what it was."
    private static let fill = "Fill in the form that is open with what you know about me. Leave a field as it is when you do not know the answer, and leave passwords, card numbers and ID numbers to me. Do not submit it. Then tell me in one sentence which fields are left."
    private static func translate(_ to: String) -> String { "Translate what I have selected into \(to) and show the translation as a card." }
    private static func format(_ where_: String) -> String {
        "Give the sheet that is open \(where_) a professional look, as a careful analyst would. The top row bold, on a quiet fill, and frozen. One font. Numbers aligned right with the same number of decimals and separators for thousands, currencies and percentages shown as such, one format for dates. Words aligned left. Columns as wide as what is in them. Thin lines instead of a full grid, and a line above totals, which are bold. Calm colours, no more than two. Leave all values and formulas as they are. At the end look at it once, correct what is off, and tell me in one sentence what is different."
    }

    /// An app's name inside a command. The words of a command decide what Claude may do without asking, and "Terminal",
    /// "Xcode" or "Send Anywhere" would allow a good deal: such a name is left out.
    static func named(_ app: String, else other: String) -> String {
        let n = clean(app, 40)
        return n.isEmpty || !Permit.kinds(in: n).yes.isEmpty ? other : n
    }

    // MARK: what it remembers

    private static let lock = NSLock()
    private static func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private static let store = "ideaCounts", off = "ideaNudgesOff"
    private static var _counts: [String: IdeaCount]?
    private static var passedAt: [String: Double] = [:]
    private static var asked: [String: [(text: String, times: Int)]] = [:]
    /// Seconds. Tests move it by hand.
    static var clock: () -> Double = { Double(nowNs()) / 1e9 }

    private static func countsLocked() -> [String: IdeaCount] {
        if let c = _counts { return c }
        var c: [String: IdeaCount] = [:]
        if !testMode, let d = UserDefaults.standard.dictionary(forKey: store) as? [String: [Int]] {
            for (k, v) in d where v.count == 3 && k.utf8.count < 40 { c[k] = IdeaCount(shown: max(0, v[0]), used: max(0, v[1]), ignored: max(0, v[2])) }
        }
        _counts = c
        return c
    }
    static var counts: [String: IdeaCount] { locked { countsLocked() } }
    static func count(_ kind: String, _ f: (inout IdeaCount) -> Void) {
        locked {
            var all = countsLocked(), c = all[kind] ?? IdeaCount()
            f(&c)
            // What was long ago counts less and less, so that nothing is gone for good.
            if c.used + c.ignored > 40 { c.used /= 2; c.ignored /= 2; c.shown /= 2 }
            all[kind] = c; _counts = all
        }
        // One after the other and always the newest, so that two threads do not undo each other.
        if !testMode { saver.async { UserDefaults.standard.set(counts.mapValues { [$0.shown, $0.used, $0.ignored] }, forKey: store) } }
    }
    private static let saver = DispatchQueue(label: "claude9.ideas.save", qos: .utility)
    /// Tests: as on the first day.
    static func forget() { locked { _counts = [:]; passedAt = [:]; asked = [:] } }
    /// What was typed while this app was in front.
    static func forget(app: String) { locked { asked[app] = nil } }

    /// One of the pills was pressed.
    static func used(_ i: Idea) { count(i.kind) { $0.shown += 1; $0.used += 1 } }

    /// The field was opened with these and something else was typed, or it was closed. Opening it several times in a row
    /// counts once.
    static func passed(_ l: [Idea]) {
        let now = clock()
        for i in l where locked({ () -> Bool in
            if let t = passedAt[i.kind], now - t < 600 { return false }
            passedAt[i.kind] = now
            return true
        }) { count(i.kind) { $0.shown += 1; $0.ignored += 1 } }
    }

    /// Every command the person types, just before it is sent. Kept in memory only, per app, until Claude9 quits.
    static func asked(_ text: String, in bundle: String? = nil) {
        guard !Safety.shared.stopped else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines), b = bundle ?? Ideas.front()
        guard !b.isEmpty, IdeaWords.title(t) != nil else { return }
        locked {
            var l = asked[b] ?? []
            let n = l.first { $0.text.lowercased() == t.lowercased() }?.times ?? 0
            l.removeAll { $0.text.lowercased() == t.lowercased() }
            l.insert((t, n + 1), at: 0)
            asked[b] = Array(l.prefix(12))
            if asked.count > 60, let k = asked.keys.first(where: { $0 != b }) { asked[k] = nil }
        }
    }
    private static func front() -> String {
        let pid = Engine.shared.frontPid
        guard pid != 0 else { return "" }
        if case .blocked = cachedPolicy(pid) { return "" }
        return bundleId(pid)
    }

    // MARK: the present state

    private static var last: (snapshot: Snapshot, scene: IdeaScene)?
    private static let language: [String] = {
        let l = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        return l.isEmpty ? ["en"] : l
    }()
    /// Main thread: what is selected was read only after `scene()` had to answer. Ask it again; only pills that differ change.
    static var onLate: (() -> Void)?

    /// What is in front, from the list Claude9 holds. Any thread. Waits at most 6 ms for the app to say what is selected.
    /// nil: stopped, locked, or an app that is not looked at.
    static func scene() -> IdeaScene? { scene(waiting: 6) }

    static func scene(waiting ms: Double) -> IdeaScene? {
        if Safety.shared.stopped || ScreenLock.blocked { drop(); return nil }
        let pid = Engine.shared.frontPid
        var s = IdeaScene()
        if pid != 0 {
            switch cachedPolicy(pid) { case .blocked, .readOnly: return shut(); default: break }
            let watching = Engine.shared.alwaysWatch || Engine.shared.inUse
            if let snap = Engine.shared.latest(pid), watching || Double(nowNs() - snap.builtAt) < 5e9 {
                if snap.withheld { return shut() }                           // a part of the window belongs to an app with passwords
                s = scene(of: snap, bundle: bundleId(pid))
            } else { s = IdeaScene.read(bundle: bundleId(pid), app: appName(pid), window: "", nodes: [], mine: language) }
            if s.closed { return shut() }
            if ms > 0, watching, let f = IdeaPeek.shared.look(pid, finder: s.place == .finder, waiting: ms) {
                if f.secret { return shut() }
                s.selected = f.words; s.selectedForeign = f.foreign; s.selectedEditable = f.editable; s.files = f.files
            }
        }
        dress(&s)
        return s
    }
    /// Something private is in front.
    private static func shut() -> IdeaScene? { drop(); if !testMode { IdeaClips.shared.hush() }; return nil }
    static func drop() { locked { last = nil } }

    /// The part that comes from the list of controls. The same list is gone through only once.
    static func scene(of snap: Snapshot, bundle: String) -> IdeaScene {
        if let l = locked({ last }), l.snapshot === snap, l.scene.bundle == bundle { return l.scene }
        var s = IdeaScene.read(bundle: bundle, app: snap.app, window: snap.window, nodes: snap.nodes, mine: language)
        var h = Hasher()
        h.combine(snap.pid)
        if let w = snap.windowElement { h.combine(CFHash(w)) } else { h.combine(snap.window) }
        s.key = h.finalize()
        locked { last = (snap, s) }
        return s
    }
    /// What does not come from the window: the time, the clipboard, what was asked before.
    private static func dress(_ s: inout IdeaScene) {
        let c = Calendar.current, now = Date()
        s.hour = c.component(.hour, from: now); s.weekend = c.isDateInWeekend(now)
        s.calendar = IdeaCalls.may
        (s.copied, s.copiedAgo) = IdeaClips.shared.now()
        locked { s.counts = countsLocked(); s.asked = asked[s.bundle] ?? [] }
    }

    /// "no suggestions", typed or said: what it comes to, for Local. nil when the words mean something else.
    static func order(_ text: String) -> (on: Bool, title: String)? {
        let t = text.lowercased().replacingOccurrences(of: "’", with: "'").split { !($0.isLetter || $0 == "'") }.filter { !["please", "pls", "the", "your", "any", "more", "me", "making", "giving", "give", "with", "nine", "claude", "hey"].contains($0) }.joined(separator: " ")
        // (These answer a question of Claude, or ask him for some.)
        if ["no ideas", "without ideas", "show ideas", "show suggestions"].contains(t) { return nil }
        let names = ["suggestions", "suggestion", "ideas", "nudges", "sugestions", "suggestons", "suggesting", "suggest", "suggesting things", "suggest things"]
        for n in names {
            if ["no ", "stop ", "turn off ", "switch off ", "disable ", "mute ", "don't ", "dont ", "without ", "hide "].contains(where: { t == $0 + n }) || t == n + " off" { return (false, "No more suggestions") }
            if ["turn on ", "switch on ", "enable ", "start ", "show ", "allow "].contains(where: { t == $0 + n }) || t == n + " on" { return (true, "Suggestions are on") }
        }
        return nil
    }

    // MARK: nudges

    private static var watch: IdeaWatch?
    private static var _nudgesOn: Bool?

    static var nudgesOn: Bool {
        get { locked { if let v = _nudgesOn { return v }; let v = testMode || !UserDefaults.standard.bool(forKey: off); _nudgesOn = v; return v } }
        set {
            locked { _nudgesOn = newValue }
            if !testMode { UserDefaults.standard.set(!newValue, forKey: off) }
            let w = locked { watch }
            newValue ? w?.start() : w?.rest()
            if !newValue { Offers.drop { $0.id.hasPrefix("idea") } }
        }
    }
    /// Main thread, once. `offer` comes on the main thread, rarely.
    static func startNudges(_ offer: @escaping (_ title: String, _ detail: String, _ idea: Idea) -> Void) {
        let w = IdeaWatch(offer), old = locked { () -> IdeaWatch? in let o = watch; watch = w; return o }
        old?.rest()
        if nudgesOn { w.start() }
    }
    /// Not after `stop()`, and not for one that was replaced.
    static func isWatching(_ w: IdeaWatch) -> Bool { locked { watch === w } }
    /// Taken, or sent away. One that nobody answers counts as passed over by itself.
    static func nudgeAnswered(_ i: Idea, taken: Bool) { locked { watch }?.answered(i, taken) }
    /// Ends the watching and drops what was seen.
    static func stop() { let w = locked { () -> IdeaWatch? in let w = watch; watch = nil; last = nil; return w }; w?.rest(); saver.sync {} }
}

extension IdeaScene {
    /// A mail is open, not only the list.
    var reading: Bool {
        if site.hasSuffix("mail.google.com"), let h = path.firstIndex(of: "#") {
            // "#inbox/FMfcgz…" is a mail, "#label/work" and "#search/bridge" are lists. Gmail's names for mails have no vowels, the old ones are numbers.
            guard let id = path[h...].split(separator: "/").dropFirst().last, id.count >= 6, prose >= 60 else { return false }
            return !id.contains { "aeiouy0123456789+%-_.".contains($0) } || id.count >= 16 && id.allSatisfy(\.isHexDigit)
        }
        return prose >= 150
    }
    func github(_ part: String) -> Bool { (site == "github.com" || site.hasPrefix("gitlab.")) && path.contains(part) }
    /// A new file nobody has given a name yet, or no file at all.
    var blankTitle: Bool {
        let t = window.lowercased().trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t == app.lowercased() || t == "open" || t == "new" { return true }
        return t.range(of: "^(book|workbook|untitled|mappe|classeur|libro|cartel|map|pasta|presentation|präsentation|présentation|presentación|document|dokument|unbenannt|sans titre|sin título|ブック|工作簿|книга)[ _-]?\\d*(\\.\\w+)?( [-–—] .*)?$", options: .regularExpression) != nil
    }
    /// A folder where things pile up.
    var untidy: Bool {
        ["downloads", "desktop", "schreibtisch", "téléchargements", "bureau", "descargas", "escritorio", "transferências", "scaricati", "scrivania", "bureaublad", "ダウンロード", "デスクトップ", "下载", "桌面", "загрузки"].contains(window.lowercased())
    }
}

/// Whether a command can stand on a pill: only everyday words. A name, a number or a word it does not know: no.
enum IdeaWords {
    private static let known: Set<String> = Set("""
    a about again agenda all aloud alphabetical an and answer answers app apps as back bars battery best better big bigger bold borders bottom brighter bullet bullets by calendar card cell cells center chart chat clean
    close colours colors column columns compare copy correct dark day days desktop do document documents down draft each english error errors explain fast file files fill find fix fixed folder folders font for form format
    formated formating formatting formula formulas formulars free french from full german get give go good graph header headers headings hide highlight how in into is it its key kind larger last latest left light line lines list
    long longer look louder lower mail make map me meeting meetings middle mistakes minutes music my name names neat neatly new news next nice nicer note notes number numbers of off on one open out over page paragraph pause pdf
    picture play please pls points post pretty print professional proofread put quieter quick quickly read rename reorganise reorganize reply resize results right row rows rules save screen screenshot search
    selection sentence sentences sheet short shorten shorter show side simple size slide slides small smaller sort sound spanish spelling split start stop sum summarise summarize summary tab table tables tabs text that
    the them these thing things this those tidy time timer title titles to today todo tomorrow top total totals translate up video volume watch weather week what where which wide wider window windows with word words work write zip
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// How a word stands on the pill. What is sent is what was typed.
    private static let neat = ["formated": "formatted", "formating": "formatting", "formulars": "formulas", "pdf": "PDF", "english": "English", "french": "French", "german": "German", "spanish": "Spanish", "pls": "", "please": ""]
    /// Without one of the others these mean nothing any more once the moment is over.
    private static let empty: Set<String> = ["a", "again", "all", "and", "another", "be", "do", "for", "get", "give", "go", "good", "into", "is", "it", "its", "look", "make", "me", "my", "next", "of", "on", "one", "please", "pls", "put", "show", "that", "the", "them", "these", "thing",
                                             "things", "this", "those", "to", "what", "where", "which", "with", "how", "in", "from", "out", "up", "down", "off", "you", "your", "each", "like"]

    static func title(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?"))).split(separator: " ").compactMap { p -> String? in let n = neat[p.lowercased()] ?? String(p); return n.isEmpty ? nil : n }.joined(separator: " ")
        guard t.utf8.count >= 5, t.count <= 26, t.allSatisfy({ $0.isLetter || $0 == " " || $0 == "-" || $0 == "'" }) else { return nil }
        let w = t.lowercased().split { !$0.isLetter }.map(String.init)
        guard w.count >= 2, w.allSatisfy({ known.contains($0) || neat.values.contains($0) }), !w.allSatisfy(empty.contains) else { return nil }
        let k = Permit.kinds(in: t).yes
        guard k[.send] == nil, k[.delete] == nil, k[.pay] == nil, k[.power] == nil, k[.shell] == nil else { return nil }
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

// MARK: - what is selected, and what was copied

/// Asks the app in front what is selected, on a thread of its own: an app that does not answer holds up nobody. Nothing
/// of the text is kept, only how long it is and whether it is in another language.
final class IdeaPeek {
    static let shared = IdeaPeek()
    struct Found: Equatable { var secret = false, words = 0, foreign = false, editable = false, files = 0 }

    private let cond = NSCondition(), queue = DispatchQueue(label: "claude9.ideas.peek", qos: .userInitiated)
    private var busy: pid_t = 0, round = 0, done: (pid: pid_t, round: Int, found: Found)?, waiters = 0, lateAt: UInt64 = 0

    /// How an app is asked. Tests put an invented one here.
    var ask: (pid_t, Bool) -> Found? = { IdeaPeek.read($0, finder: $1) }

    /// nil: it has not answered in time. `Ideas.onLate` is called once it has.
    func look(_ pid: pid_t, finder: Bool, waiting ms: Double) -> Found? {
        cond.lock(); defer { cond.unlock() }
        // It came too late for the last time it was asked: now it is there.
        if lateAt != 0, busy == 0, let d = done, d.pid == pid, msSince(lateAt) < 1000 { lateAt = 0; return d.found }
        lateAt = 0
        if busy == 0 {
            busy = pid; round += 1
            let mine = round
            queue.async {
                let f = self.ask(pid, finder)
                self.cond.lock()
                self.busy = 0; self.done = f.map { (pid, mine, $0) }
                let late = self.waiters == 0 && f != nil && f != Found()
                self.lateAt = late ? nowNs() : 0
                self.cond.broadcast(); self.cond.unlock()
                if late { DispatchQueue.main.async { Ideas.onLate?() } }
            }
        } else if busy != pid { return nil }
        let mine = round, until = Date().addingTimeInterval(ms / 1000)
        waiters += 1; defer { waiters -= 1 }
        while busy != 0, round == mine { if !cond.wait(until: until) { return nil } }
        guard let d = done, d.pid == pid else { return nil }
        return d.found
    }

    private static func read(_ pid: pid_t, finder: Bool) -> Found? {
        if Safety.shared.stopped || ScreenLock.blocked || !axTrusted() { return nil }
        let app = appElement(pid)
        guard case .element(let e) = axLookup(app, "AXFocusedUIElement") else { return Found() }
        AXUIElementSetMessagingTimeout(e, 0.4)
        if case .blocked = cachedPolicy(axPid(e)) { return Found(secret: true) }
        let i = elInfo(e)
        guard i.ok else { return nil }
        if i.secure { return Found(secret: true) }
        var f = Found()
        if finder {
            for a in ["AXSelectedRows", "AXSelectedChildren"] where f.files == 0 {
                var n: CFIndex = 0
                if AXUIElementGetAttributeValueCount(e, a as CFString, &n) == .success { f.files = n }
            }
            return f
        }
        // How long first: a whole book can be selected.
        if let v = axAttr(e, "AXSelectedTextRange"), CFGetTypeID(v) == AXValueGetTypeID() {
            var r = CFRange()
            if AXValueGetValue(v as! AXValue, .cfRange, &r) { if r.length == 0 { return f }; if r.length > 20_000 { f.words = r.length / 6; f.editable = axSettable(e, "AXSelectedText"); return f } }
        }
        guard let t = axString(e, "AXSelectedText") else { return f }
        return about(t, editable: textRoles.contains(i.role) && axSettable(e, "AXSelectedText"))
    }
    /// What is worth knowing about a selected text.
    static func about(_ t: String, editable: Bool, mine: [String]? = nil) -> Found {
        var f = Found()
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return f }
        f.words = IdeaScene.words(s); f.editable = editable
        let tongue = IdeaTongue.of(s)
        // Chinese, Japanese and Thai put no spaces between words.
        if let c = tongue, ["zh", "ja", "th"].contains(c) { f.words = max(f.words, s.count / 2) }
        let own = mine ?? Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        f.foreign = tongue.map { IdeaTongue.foreign($0, own) } ?? false
        return f
    }
}

/// When something was copied, and of what kind. Only the number of the clipboard and its types are looked at, never what is
/// on it: newer versions of macOS ask the person about that.
final class IdeaClips {
    static let shared = IdeaClips()
    private let lock = NSLock(), read: () -> (Int, () -> [NSPasteboard.PasteboardType])
    private var number = -1, at = -1e9, looked = -1e9, kind: IdeaCopy?, silent = false

    /// Tests hand in an invented clipboard.
    init(_ read: @escaping () -> (Int, () -> [NSPasteboard.PasteboardType]) = { let p = NSPasteboard.general; return (p.changeCount, { p.types ?? [] }) }) { self.read = read }

    func now() -> (IdeaCopy?, Double) {
        if testMode, self === IdeaClips.shared { return (nil, 1e9) }
        look()
        lock.lock(); defer { lock.unlock() }
        return (kind, Ideas.clock() - at)
    }
    /// The number it has now. Called every two seconds while nudges are on. `own`: Claude is at work, so the person has not
    /// copied it.
    @discardableResult func look(own: Bool = false) -> Int {
        let (n, types) = read(), now = Ideas.clock()
        lock.lock(); defer { lock.unlock() }
        // Not looked at for a while (nudges are off): it may have been copied at any time since then.
        let since = now - looked < 10 ? now : looked, first = number == -1 || own || silent
        looked = now; silent = false
        if n == number { if own { kind = nil; at = -1e9 }; return n }
        number = n
        // What was there before Claude9 looked for the first time is not "just copied".
        kind = first ? nil : IdeaClips.kind(types()); at = first ? -1e9 : since
        return n
    }
    /// An app or a page is in front that Claude9 says nothing about. What is copied there is not spoken of later either.
    func hush() { look(own: true); lock.lock(); silent = true; lock.unlock() }

    static func kind(_ t: [NSPasteboard.PasteboardType]) -> IdeaCopy? {
        // Password managers mark what they put there.
        if t.contains(where: { $0.rawValue.hasPrefix("org.nspasteboard.Concealed") || $0.rawValue.hasPrefix("org.nspasteboard.Transient") || $0.rawValue.contains("agilebits") }) { return nil }
        if t.contains(.fileURL) { return .files }
        if t.contains(.URL) { return .link }
        if t.contains(.string) { return .words }
        return t.contains(.png) || t.contains(.tiff) ? .picture : nil
    }
}

// MARK: - when the pet speaks up

struct IdeaNudge: Equatable {
    let title, detail: String; let idea: Idea; let window: Int
    /// On the button in the notch, where there is room for 16 characters. And for how many seconds the thing is worth a word.
    static func button(_ i: Idea) -> (says: String, holds: Double) {
        switch i.kind {
        case "nudge.call": return (i.title, 60)             // “… begins in 2 minutes”
        case "nudge.save": return (i.title, 180)
        case "nudge.error": return ("Fix it for me", 180)
        case "nudge.shell": return ("Explain it", 300)
        case "nudge.hung": return (i.title, 90)
        case "nudge.battery": return ("Make it last", 300)
        case "nudge.repeat": return ("Do the rest", 240)
        default: return (i.title, 180)
        }
    }
    /// Is it still so? Its button would dim the screen for nothing.
    static func still(_ i: Idea, _ b: MacPower.Battery?) -> Bool { i.kind != "nudge.battery" || b?.plugged != true }
}

/// The rules for nudges. No clock and no system in it: whoever asks says what time it is and how things are.
struct IdeaRules {
    struct Moment {
        var now = 0.0                       // seconds
        var closed = false                  // stopped, locked, or a private app in front
        var keyAge = 1e9, held = false      // seconds since the last key; a mouse button is down
        var busy = false                    // Claude works, or the command field is open
        var presenting = false              // full screen, a call, a projector
        var trouble = IdeaTrouble.none, window = 0
        var hung: (app: String, pid: Int)?
        var battery: (percent: Int, plugged: Bool, minutes: Int?)?
        var call: (starts: Double, service: String, id: Int)?       // seconds from now
        var trips: (from: String, to: String, count: Int)?
    }
    static let gap = 300.0, hour = 3600.0, mostInAnHour = 4, mostInADay = 12

    private(set) var times: [Double] = []                       // of the last ten hours
    private var until: [String: Double] = [:]                   // a kind that rests
    private var row = 0                                         // how many in a row nobody wanted
    private var windows: Set<Int> = [], calls: Set<Int> = [], low = 100
    private var seen: [Int: (trouble: IdeaTrouble, since: Double)] = [:]
    private var ignored: [String: Int]

    /// `ignored`: how often each kind was passed over before.
    init(ignored: [String: Int] = [:], now: Double = 0) {
        self.ignored = ignored
        for (k, n) in ignored where n > 0 { until[k] = now + IdeaRules.hour }
    }

    /// What is worth saying now, if it may be said. It counts as said only after `said`.
    mutating func look(_ m: Moment) -> IdeaNudge? {
        if m.closed { return nil }
        follow(m)
        if m.busy || m.presenting || m.held || m.keyAge < 4 { return nil }
        times.removeAll { m.now - $0 >= 10 * IdeaRules.hour }
        // The more often it was not wanted, the longer it is quiet.
        let rest = min(IdeaRules.gap * pow(2, Double(max(0, row - 1))), 4 * IdeaRules.hour)
        if let t = lastAt, m.now - t < rest { return nil }
        if times.filter({ m.now - $0 < IdeaRules.hour }).count >= IdeaRules.mostInAnHour { return nil }
        let full = times.count >= IdeaRules.mostInADay                  // only a call that is about to begin still counts then
        func ok(_ kind: String) -> Bool { m.now >= until[kind] ?? -1e9 }

        if let c = m.call, (60...330).contains(c.starts), !calls.contains(c.id), ok("nudge.call") {
            let n = max(1, Int((c.starts / 60).rounded()))
            return IdeaNudge(title: "Your \(c.service) call begins in \(n) minute\(n == 1 ? "" : "s")", detail: "I can put the link in front of you.",
                             idea: Idea(kind: "nudge.call", title: "Show the link", symbol: "video", command: "Show my next event"), window: c.id)
        }
        // Whatever is said now would keep the call from being said in time.
        if let c = m.call, (330..<640).contains(c.starts), !calls.contains(c.id), m.now + c.starts - 60 >= until["nudge.call"] ?? -1e9 { return nil }
        if full { return nil }
        if m.trouble != .none, !windows.contains(m.window), let s = seen[m.window], s.trouble == m.trouble, (m.trouble == .shell ? 8 : 4)...90 ~= m.now - s.since {
            switch m.trouble {
            case .save where ok("nudge.save"):
                return IdeaNudge(title: "That could not be saved", detail: "I can find out why and save it.", idea: Idea(kind: "nudge.save", title: "Save it for me", symbol: "externaldrive.badge.checkmark", command: Ideas.saveIt), window: m.window)
            case .dialog where ok("nudge.error"):
                return IdeaNudge(title: "Something went wrong there", detail: "I can look into it.", idea: Idea(kind: "nudge.error", title: "Fix this for me", symbol: "wrench.and.screwdriver", command: Ideas.fixIt), window: m.window)
            case .shell where ok("nudge.shell"):
                return IdeaNudge(title: "An error came up", detail: "I can tell you what it means.", idea: Idea(kind: "nudge.shell", title: "Explain this error", symbol: "exclamationmark.bubble",
                    command: "Explain in two or three short, plain sentences what the last error on the screen means and what would solve it, and show it as a card."), window: m.window)
            default: break
            }
        }
        if let h = m.hung, !windows.contains(h.pid), ok("nudge.hung") {
            return IdeaNudge(title: "\(clean(h.app, 24)) has stopped answering", detail: "I can look what is going on.", idea: Idea(kind: "nudge.hung", title: "Look into it", symbol: "hourglass",
                command: "\(Ideas.named(h.app, else: "The app in front")) has stopped answering. Look how busy it and the Mac are and give it half a minute. If it still does not answer, tell me so in one sentence and ask whether to end it, because what is not saved yet would be lost."), window: h.pid)
        }
        if let b = m.battery, !b.plugged, b.percent <= 12, low > 12 || b.percent <= 5 && low > 5, ok("nudge.battery") {
            return IdeaNudge(title: "\(b.percent)% battery left", detail: b.minutes.map { "About \($0) minutes. I can stretch it." } ?? "I can stretch it a little.", idea: Idea(kind: "nudge.battery", title: "Stretch the battery", symbol: "battery.25percent",
                command: "The battery is nearly used up and there is no charger. Dim the screen to 40 percent, look which apps use the most power, and tell me in one or two short sentences what I could close."), window: 0)
        }
        if let t = m.trips, t.count >= 5, ok("nudge.repeat") {
            let same = t.from == t.to, a = Ideas.named(t.from, else: ""), b = Ideas.named(t.to, else: "")
            return IdeaNudge(title: "Shall I copy the rest for you?", detail: same ? "You have copied between two windows \(t.count) times." : "You have copied from \(clean(t.from, 20)) to \(clean(t.to, 20)) \(t.count) times.",
                             idea: Idea(kind: "nudge.repeat", title: "Do the rest for me", symbol: "arrow.triangle.2.circlepath",
                                        command: "I have been copying things one by one from \(same ? "one window\(a.isEmpty ? "" : " of " + a) into another" : "\(a.isEmpty ? "one app" : a) into \(b.isEmpty ? "another" : b)"). Look at both windows, work out the pattern from what is there already, and do the rest in the same way. Do not send anything. Tell me in one sentence when it is done."), window: 0)
        }
        return nil
    }

    /// What has to be noticed even while nothing may be said.
    private mutating func follow(_ m: Moment) {
        if m.window != 0 {
            if let s = seen[m.window] {
                if s.trouble != m.trouble { seen[m.window] = (m.trouble, m.now) }
            } else {
                // An error that stood in a terminal before it was looked at for the first time has not just happened.
                seen[m.window] = (m.trouble, m.trouble == .shell ? -1e9 : m.now)
                if seen.count > 300 { let old = seen.sorted { $0.value.since < $1.value.since }.prefix(100).map(\.key); for k in old { seen[k] = nil } }
            }
        }
        if let b = m.battery { if b.plugged || b.percent > low + 5 { low = 100 } }
    }

    private var lastAt: Double?

    /// It is on the screen now. Until someone answers it counts as not wanted.
    mutating func said(_ n: IdeaNudge, _ m: Moment) {
        times.append(m.now); lastAt = m.now
        switch n.idea.kind {
        case "nudge.call": calls.insert(n.window)
        case "nudge.battery": low = m.battery?.percent ?? 0
        default: if n.window != 0 { windows.insert(n.window) }
        }
        ignored[n.idea.kind, default: 0] += 1; row += 1
        pause(n.idea.kind, m.now)
    }
    private mutating func pause(_ kind: String, _ now: Double) { until[kind] = now + IdeaRules.hour * pow(2, Double(min(max(ignored[kind, default: 1], 1), 7) - 1)) }

    mutating func answered(_ kind: String, taken: Bool, now: Double) {
        guard taken else { return }                                     // that is what it counts as already
        ignored[kind] = max(0, ignored[kind, default: 1] - 1) / 2
        row = 0
        until[kind] = now + IdeaRules.gap
    }
}

/// Notices that things are carried over one by one: copied here, then over there, and back again for the next one.
struct IdeaTrips {
    private var place = 0, name = "", arrived = 0.0, number = -1
    private var copied: (place: Int, name: String)?             // copied there, and not yet carried anywhere
    private var pair: (from: Int, to: Int)?, names = ("", ""), count = 0, last = 0.0

    /// Told whenever the window in front or the number of the clipboard may have changed.
    mutating func step(place p: Int, name n: String, number c: Int, now: Double) {
        if number == -1 { number = c; place = p; name = n; arrived = now; return }
        // The clipboard is looked at when a window is left, so what was copied belongs to the one before.
        if c != number { number = c; copied = (place, name) }
        guard p != place else { return }
        // Back from where it was carried to, after long enough to put it there.
        if let k = copied, k.place != place, now - arrived >= 0.7 {
            if let was = pair, was.from == k.place, was.to == place, now - last < 120 { count += 1 } else { pair = (k.place, place); names = (k.name, name); count = 1 }
            last = now; copied = nil
        }
        place = p; name = n; arrived = now
    }
    mutating func reset() { self = IdeaTrips() }
    func value(_ now: Double) -> (from: String, to: String, count: Int)? { count > 0 && now - last < 40 ? (names.0, names.1, count) : nil }
}

/// The next event with a link to a call. Only once the person has let Claude9 see the calendar; never asks.
enum IdeaCalls {
    private static let lock = NSLock()
    private static var asked: (at: Double, may: Bool?)?, store: EKEventStore?

    /// nil: macOS has not asked the person yet. Looked up once a minute.
    static var may: Bool? {
        if KeptOut.has("com.apple.iCal") { return false }
        if testMode { return nil }
        lock.lock(); defer { lock.unlock() }
        let now = Double(nowNs()) / 1e9
        if let a = asked, now - a.at < 60 { return a.may }
        let v: Bool?
        switch EKEventStore.authorizationStatus(for: .event) { case .fullAccess: v = true; case .notDetermined: v = nil; default: v = false }
        asked = (now, v)
        return v
    }
    private static let services: [(String, String)] = [("zoom.us/j/", "Zoom"), ("zoom.us/my/", "Zoom"), ("zoom.us/w/", "Zoom"), ("meet.google.com/", "Google Meet"), ("teams.microsoft.com/l/meetup-join", "Teams"), ("teams.microsoft.com/meet/", "Teams"),
                                                       ("teams.live.com/meet/", "Teams"), ("webex.com/", "Webex"), ("facetime.apple.com/join", "FaceTime"), ("whereby.com/", "Whereby"), ("meet.jit.si/", "Jitsi"), ("meet.goto.com/", "GoTo")]
    static func service(_ texts: [String?]) -> String? {
        for t in texts { if let t = t?.prefix(20_000).lowercased(), let s = services.first(where: { t.contains($0.0) }) { return s.1 } }
        return nil
    }
    /// Background thread.
    static func next() -> (at: Date, service: String, id: Int)? {
        guard may == true, !Safety.shared.stopped, !ScreenLock.blocked else { return nil }
        lock.lock(); defer { lock.unlock() }
        let s = store ?? EKEventStore(); store = s
        let now = Date()
        for e in s.events(matching: s.predicateForEvents(withStart: now, end: now.addingTimeInterval(900), calendars: nil)).sorted(by: { $0.startDate < $1.startDate }) {
            guard !e.isAllDay, e.startDate > now, e.status != .canceled, !(e.attendees ?? []).contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) else { continue }
            if let n = service([e.url?.absoluteString, e.location, e.notes]) {
                var h = Hasher(); h.combine(e.eventIdentifier); h.combine(e.startDate)
                return (e.startDate, n, h.finalize())
            }
        }
        return nil
    }
}

/// Looks every two seconds, for a moment, while someone is at the Mac.
final class IdeaWatch {
    private let offer: (String, String, Idea) -> Void
    private let queue = DispatchQueue(label: "claude9.ideas", qos: .utility)
    // All of these are used on `queue` only.
    private var timer: DispatchSourceTimer?, token: NSObjectProtocol?
    private var rules: IdeaRules, trips = IdeaTrips(), asking = false
    private var call: (at: Date, service: String, id: Int)?, callsRead = -1e9
    private var silent: (pid: pid_t, times: Int, at: Double)?
    private var power: (at: Double, battery: (percent: Int, plugged: Bool, minutes: Int?)?)?

    init(_ offer: @escaping (String, String, Idea) -> Void) {
        self.offer = offer
        rules = IdeaRules(ignored: Ideas.counts.filter { $0.key.hasPrefix("nudge.") }.mapValues(\.ignored), now: Ideas.clock())
    }

    func start() { queue.async { if self.timer == nil { self.follow() } } }
    private func follow() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 3, repeating: 2, leeway: .milliseconds(500))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume(); timer = t
        // The clipboard is compared at the moment another app comes to the front.
        token = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.asyncAfter(deadline: .now() + 0.05) { self?.trip() }
        }
    }
    func rest() {
        queue.async {
            self.timer?.cancel(); self.timer = nil
            if let t = self.token { NSWorkspace.shared.notificationCenter.removeObserver(t); self.token = nil }
            self.trips.reset(); self.silent = nil; self.call = nil
        }
    }
    func answered(_ i: Idea, _ taken: Bool) {
        queue.async { self.rules.answered(i.kind, taken: taken, now: Ideas.clock()) }
        // It was counted as passed over when it was shown.
        if taken { Ideas.count(i.kind) { $0.used += 1; $0.ignored = max(0, $0.ignored - 1) / 2 } }
    }

    private var quiet: Bool { Safety.shared.stopped || ScreenLock.blocked || timer == nil }

    private func trip() {
        guard !quiet, Engine.shared.alwaysWatch else { trips.reset(); return }
        let pid = Engine.shared.frontPid
        if pid == 0 { return }
        // Claude's own copying does not count, and nothing is noted about an app with passwords.
        if AgentHub.shared.running { trips.reset(); IdeaClips.shared.hush(); return }
        switch cachedPolicy(pid) { case .blocked, .readOnly: trips.reset(); IdeaClips.shared.hush(); return; default: break }
        var h = Hasher(); h.combine(pid); h.combine(Engine.shared.peek(pid)?.title ?? "")
        trips.step(place: h.finalize(), name: appName(pid), number: IdeaClips.shared.look(), now: Ideas.clock())
    }

    private func tick() {
        guard !quiet, Engine.shared.alwaysWatch else { Ideas.drop(); return }
        let age = Activity.anyAge
        if age > 120 { return }                                         // nobody is there to read it
        let now = Ideas.clock(), pid = Engine.shared.frontPid
        trip()
        var m = IdeaRules.Moment()
        m.now = now
        if pid != 0 {
            switch cachedPolicy(pid) { case .blocked, .readOnly: m.closed = true; default: break }
            if !m.closed, let snap = Engine.shared.latest(pid) {
                if snap.withheld { m.closed = true } else {
                    let s = Ideas.scene(of: snap, bundle: bundleId(pid))
                    if s.closed { m.closed = true }
                    m.trouble = s.place == .code ? .none : s.trouble          // an editor complains with every half-typed line
                    m.window = s.key
                    m.presenting = s.place == .meeting || covers(snap.windowFrame)
                }
            }
        }
        if m.closed { trips.reset(); IdeaClips.shared.hush(); return }
        m.keyAge = Activity.keyAge; m.held = Activity.buttonHeld
        m.busy = AgentHub.shared.running || Island.takesKeys
        m.hung = hung(pid, now)
        if power == nil || now - power!.at > 30 { power = (now, MacPower.battery().map { ($0.percent, $0.plugged, $0.minutesLeft) }) }
        m.battery = power?.battery
        if now - callsRead > 60 { callsRead = now; call = IdeaCalls.next() }
        if IdeaCalls.may == false { call = nil }                        // kept out of the calendar since
        m.call = call.map { ($0.at.timeIntervalSinceNow, $0.service, $0.id) }
        m.trips = trips.value(now)
        guard !asking, let n = rules.look(m) else { return }
        if IdeaWatch.inCall || CGDisplayIsInMirrorSet(CGMainDisplayID()) != 0 { return }
        asking = true
        DispatchQueue.main.async {
            // Full screen is known only here.
            let o = NSApplication.shared.currentSystemPresentationOptions
            let free = !o.contains(.fullScreen) && !o.contains(.hideMenuBar) && !Island.shared.fieldOpen && !Safety.shared.stopped && Ideas.nudgesOn && (!Parts.own || Auto.shared.level != .off)
            self.queue.async {
                self.asking = false
                guard free, !self.quiet, Engine.shared.frontPid == pid, Activity.keyAge >= 4 else { return }
                self.rules.said(n, m)
                if n.idea.kind == "nudge.repeat" { self.trips.reset() }
                Ideas.count(n.idea.kind) { $0.shown += 1; $0.ignored += 1 }
                DispatchQueue.main.async { if Ideas.nudgesOn, Ideas.isWatching(self), !Safety.shared.stopped, !ScreenLock.blocked { self.offer(n.title, n.detail, n.idea) } }
            }
        }
    }

    /// A window over the whole screen: a film, a game, a slide show.
    private func covers(_ f: CGRect?) -> Bool {
        guard let f else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), n: UInt32 = 0
        guard CGGetActiveDisplayList(8, &ids, &n) == .success else { return false }
        return ids.prefix(Int(n)).contains { let d = CGDisplayBounds($0); return f.minX <= d.minX + 1 && f.minY <= d.minY + 1 && f.maxX >= d.maxX - 1 && f.maxY >= d.maxY - 1 }
    }

    /// The list of its window has not been renewed for a while although it should have been. Then it is asked itself, here and
    /// with a short limit; only an app that stays silent three times in a row counts.
    private func hung(_ pid: pid_t, _ now: Double) -> (app: String, pid: Int)? {
        guard pid != 0, let p = Engine.shared.peek(pid), !p.current || p.age > 20, p.age > 12 else { silent = nil; return nil }
        if silent?.pid != pid { silent = (pid, 0, -1e9) }
        if now - silent!.at >= 4 {
            silent!.at = now
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 1)
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &v) == .cannotComplete, kill(pid, 0) == 0 { silent!.times += 1 } else { silent!.times = 0 }
        }
        return silent!.times >= 3 ? (appName(pid), Int(pid)) : nil
    }

    /// Something is listening through the microphone: the person is in a call, or dictates. Needs no permission.
    static var inCall: Bool {
        var dev = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr, dev != 0 else { return false }
        var on: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        a.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &on) == noErr && on != 0
    }
}

// MARK: - the pills

/// Up to three ideas in one row. Main thread.
final class IdeaRow: NSView {
    static let height: CGFloat = 28
    private static let space: CGFloat = 7

    var press: (Idea) -> Void = { _ in }
    private(set) var ideas: [Idea] = []
    private var pills: [IdeaPill] = []
    /// While ⌥ is held: 1, 2 and 3 stand where the symbols are.
    var numbers = false { didSet { if numbers != oldValue { for (i, p) in pills.enumerated() { p.number = numbers ? i + 1 : nil } } } }

    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.masksToBounds = false }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    private var wished: [Idea] = []

    /// Shows these. Pills that stay the same stay, and glide when their place is another.
    func show(_ list: [Idea], animated: Bool = true) { wished = list.reduce(into: []) { if !$0.contains($1), $0.count < 3 { $0.append($1) } }; arrange(animated && !PetLayer.still) }

    /// How many of them fit with whole titles, and whether they have to stand closer together. A title is cut only when
    /// there is no room for a single one.
    static func fitting(_ l: [Idea], _ room: CGFloat) -> (count: Int, tight: Bool) {
        if room <= 0 { return (l.count, false) }
        for n in stride(from: l.count, to: 0, by: -1) {
            for tight in [false, true] where l.prefix(n).enumerated().reduce(-space, { $0 + space + IdeaPill.width($1.element, first: $1.offset == 0, tight: tight) }) <= room { return (n, tight) }
        }
        return (min(1, l.count), true)
    }
    private func arrange(_ moves: Bool) {
        let (n, tight) = IdeaRow.fitting(wished, bounds.width), l = Array(wished.prefix(n)), fresh = pills.isEmpty, was = pills
        ideas = l
        pills = l.map { i in was.first { $0.idea == i } ?? { let p = IdeaPill(i); p.press = { [weak self] in self?.press($0) }; return p }() }
        for p in was where !pills.contains(where: { $0 === p }) { leave(p, moves) }
        for (i, p) in pills.enumerated() { p.first = i == 0; p.tight = tight; p.number = numbers ? i + 1 : nil }
        let new = pills.filter { p in !was.contains { $0 === p } }
        new.forEach(addSubview)
        place(moves, new)
        guard moves else { return }
        for (i, p) in new.enumerated() { p.come(after: fresh ? Double(i) * 0.04 : 0, spring: fresh) }
    }
    func pill(_ n: Int) -> NSView? { pills.indices.contains(n) ? pills[n] : nil }
    /// The one for Tab (0) or ⌥1 to ⌥3 (0 to 2).
    func idea(_ n: Int) -> Idea? { ideas.indices.contains(n) ? ideas[n] : nil }
    /// The one that ⌥1, ⌥2 or ⌥3 stands for. By the place of the key, because ⌥1 writes "¡" or something else.
    func idea(for e: NSEvent) -> Idea? {
        guard e.type == .keyDown, e.modifierFlags.intersection([.command, .control, .option, .shift]) == .option else { return nil }
        return [18: 0, 19: 1, 20: 2][Int(e.keyCode)].flatMap(idea)
    }
    /// The pill nods when it is chosen with a key.
    func nod(_ i: Idea) { pills.first { $0.idea == i }?.nod() }

    private func leave(_ p: IdeaPill, _ moves: Bool) {
        p.gone = true
        guard moves else { p.removeFromSuperview(); return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.14; p.animator().alphaValue = 0 }, completionHandler: { p.removeFromSuperview() })
    }

    private func place(_ moves: Bool, _ new: [IdeaPill]) {
        var x: CGFloat = 0
        for p in pills {
            let r = NSRect(x: x, y: 0, width: bounds.width > 0 ? min(p.width, max(bounds.width - x, 40)) : p.width, height: IdeaRow.height)
            x += r.width + IdeaRow.space
            if p.goal == r { continue }
            let glide = moves && p.goal.width > 0 && !new.contains { $0 === p }
            p.goal = r
            guard glide else { p.frame = r; continue }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.26; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                p.animator().frame = r
            }
        }
    }
    override func setFrameSize(_ n: NSSize) { let was = bounds.width; super.setFrameSize(n); if n.width != was { arrange(false) } }
}

final class IdeaPill: NSView {
    let idea: Idea
    var press: (Idea) -> Void = { _ in }
    var first = false { didSet { if first != oldValue { needsDisplay = true } } }
    var tight = false { didSet { if tight != oldValue { needsDisplay = true } } }
    var number: Int? { didSet { if number != oldValue { fade(); needsDisplay = true } } }
    fileprivate var goal = NSRect.zero, gone = false
    private var hot = false, down = false, downAt: UInt64 = 0
    private static let fonts = (islandFont(12, .medium), islandFont(11.5, .medium))
    private var font: NSFont { tight ? IdeaPill.fonts.1 : IdeaPill.fonts.0 }
    private func white(_ a: CGFloat) -> NSColor { NSColor.white.withAlphaComponent(a) }

    init(_ i: Idea) {
        idea = i
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { gone ? nil : super.hitTest(p) }

    // From the left: the symbol in a box, the title, and on the first one the key.
    private static func parts(_ tight: Bool) -> (mid: CGFloat, lead: CGFloat, key: CGFloat, tail: CGFloat) { tight ? (16, 27, 16, 9) : (18.5, 32, 19, 12) }
    static func width(_ i: Idea, first: Bool, tight: Bool) -> CGFloat {
        let p = parts(tight)
        return p.lead + ceil((i.title as NSString).size(withAttributes: [.font: tight ? fonts.1 : fonts.0]).width) + 1 + (first ? p.key : 0) + p.tail
    }
    var width: CGFloat { IdeaPill.width(idea, first: first, tight: tight) }

    /// It grows a little out of the row.
    fileprivate func come(after secs: Double, spring: Bool) {
        guard let layer else { return }
        let t = CACurrentMediaTime() + secs
        let light = CABasicAnimation(keyPath: "opacity"); light.fromValue = 0; light.toValue = 1; light.duration = 0.2; light.beginTime = t; light.fillMode = .backwards
        light.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(light, forKey: "light")
        guard spring else { return }
        // (AppKit anchors a view's layer at its corner, so it is moved until it grows out of its middle.)
        let a = layer.anchorPoint
        func from(_ k: CGFloat, _ dy: CGFloat) -> CATransform3D { CATransform3DScale(CATransform3DMakeTranslation(goal.width * (1 - k) * (0.5 - a.x), goal.height * (1 - k) * (0.5 - a.y) + dy, 0), k, k, 1) }
        let s = CASpringAnimation(perceptualDuration: 0.38, bounce: 0.28)
        s.keyPath = "transform"; s.fromValue = from(0.9, -7); s.toValue = CATransform3DIdentity
        s.duration = s.settlingDuration; s.beginTime = t; s.fillMode = .backwards
        s.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        layer.add(s, forKey: "come")
    }
    fileprivate func nod() {
        down = true; fade(); needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.down = false; self.fade(); self.needsDisplay = true }
    }
    private func fade() {
        guard !PetLayer.still, window != nil else { return }
        let t = CATransition(); t.type = .fade; t.duration = 0.12
        layer?.add(t, forKey: "look")
    }
    private func look(hot h: Bool? = nil, down d: Bool? = nil) {
        let a = h ?? hot, b = d ?? down
        guard a != hot || b != down else { return }
        hot = a; down = b; fade(); needsDisplay = true
    }
    /// For pictures.
    func pretend(hot h: Bool = false, down d: Bool = false) { hot = h; down = d; needsDisplay = true }

    override func mouseEntered(with e: NSEvent) { look(hot: true) }
    override func mouseExited(with e: NSEvent) { look(hot: false) }
    override func viewDidHide() { hot = false; down = false; needsDisplay = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { hot = false; down = false } }
    /// Claude9's own pointer steps never press it, and a click that began before it was there is not meant for it.
    private func counts(_ e: NSEvent) -> Bool { programBehind(e) != "Claude9" }
    override func mouseDown(with e: NSEvent) { downAt = nowNs(); look(down: downAt >= IslandButton.armedAt && counts(e)) }
    override func mouseDragged(with e: NSEvent) { if downAt != 0 { look(down: bounds.contains(convert(e.locationInWindow, from: nil))) } }
    override func mouseUp(with e: NSEvent) {
        let go = down && downAt >= IslandButton.armedAt && counts(e) && bounds.contains(convert(e.locationInWindow, from: nil))
        downAt = 0; look(down: false)
        if go, !gone { press(idea) }
    }

    override func isAccessibilityElement() -> Bool { !gone }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { idea.title }
    override func accessibilityHelp() -> String? { "A suggestion for Claude" }
    override func accessibilityPerformPress() -> Bool {
        guard !gone, nowNs() >= IslandButton.armedAt, !isHiddenOrHasHiddenAncestor else { return false }
        press(idea); return true
    }

    private func image(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight, _ ink: NSColor) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [ink])))
    }
    private func put(_ i: NSImage, mid: CGPoint) {
        i.draw(in: NSRect(x: mid.x - i.size.width / 2, y: mid.y - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    override func draw(_ dirty: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5), c = r.height / 2, shape = NSBezierPath(roundedRect: r, xRadius: c, yRadius: c)
        // Only words with a small symbol. The one under the pointer shows that it can be pressed.
        if hot || down { white(down ? 0.22 : 0.14).setFill(); shape.fill() }

        let p = IdeaPill.parts(tight), mid = CGPoint(x: p.mid, y: r.midY)
        if let n = number {
            let t = "\(n)" as NSString, a: [NSAttributedString.Key: Any] = [.font: islandFont(12, .bold), .foregroundColor: petAccent], z = t.size(withAttributes: a)
            t.draw(at: NSPoint(x: mid.x - z.width / 2, y: mid.y - z.height / 2), withAttributes: a)
        } else if var i = image(idea.symbol, 11, .semibold, hot || down ? petAccent : white(0.5)) {
            if i.size.width > 17 { i = image(idea.symbol, 11 * 17 / i.size.width, .semibold, hot || down ? petAccent : white(0.72)) ?? i }      // wide ones stay in their box
            put(i, mid: mid)
        }
        let end = r.maxX - p.tail + 0.5 - (first ? p.key : 0), style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: white(hot || down ? 1 : 0.68), .paragraphStyle: style], h = ceil((idea.title as NSString).size(withAttributes: a).height)
        (idea.title as NSString).draw(with: NSRect(x: p.lead, y: (bounds.height - h) / 2, width: end - p.lead + 1, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: a)
        if first, let k = image("arrow.right.to.line", 9, .semibold, white(hot || down ? 0.75 : 0.34)) { put(k, mid: CGPoint(x: r.maxX - p.tail - 5, y: r.midY)) }
    }
}
