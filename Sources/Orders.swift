import Foundation

/// What a command tells Claude to do, as far as that needs the person's yes: sending, deleting, restarting, using a terminal,
/// changing settings. Only an instruction counts. “Text Anna”, “then delete it” and “can you post this?” are instructions;
/// “the text on this page”, “what does this message say?”, “how do I delete a page?” and “empty cells” are not, and neither is
/// what is quoted, pasted, dictated into a document or told to somebody else. When it cannot be told, it is none: then the
/// person is asked, and that costs them one click.
///
/// How it reads: the text becomes sentences, and a sentence becomes parts (at commas, and at “and”, “or”, “but”, “then”). Of
/// each part it asks who does it (Claude, the person, somebody else), and whether it is told, asked, refused or only quoted. A
/// part that does not say so itself goes on like the one before it. Later words win over earlier ones: “send it, no, don't”.
enum Orders {
    /// What it allows and how often, and what it takes back (sending and deleting).
    static func read(_ text: String) -> (yes: [Risk.Kind: Int], no: Set<Risk.Kind>) {
        var r = OrderReader(words(String(text.prefix(4000))))
        r.read()
        // What it cannot read in these languages is one everyday command; as a question or with a “not” it does not look like this.
        if r.yes.isEmpty, r.no.isEmpty, text.count < 80, has(emptyBin, text.trimmingCharacters(in: .whitespacesAndNewlines)) { r.yes[.delete] = 1 }
        return (r.yes, r.no)
    }
    /// Of what is told and refused at once, what is refused for a part only: “delete all of it, but don't delete the photos”, “schick es Ana, nicht Bob”.
    static func partly(_ text: String) -> Set<Risk.Kind> { var r = OrderReader(words(String(text.prefix(4000)))); r.read(); return r.partly.intersection(r.no) }
    /// What goes along with what they have told, so that nobody is asked about a step because of the name that it has: the sending may be a
    /// post, the deleting may be for good, a command that they name deletes, and there is more than one thing in a folder. This is read loosely,
    /// because none of it allows anything by itself. `after`: what Claude had asked, for a “yes” or “the second one”.
    static func filled(_ yes: [Risk.Kind: Int], no: Set<Risk.Kind>, _ text: String, after claude: String? = nil) -> [Risk.Kind: Int] {
        guard !yes.isEmpty else { return yes }
        let text: String = text.utf8.count > 5_000 ? text.prefix(2000) + "\n" + text.suffix(2000) : text
        var out = yes
        if yes[.shell] != nil, yes[.delete] == nil, !no.contains(.delete), has(deletingCommand, text) { out[.delete] = 25 }
        if let n = out[.delete], n < 25, has(clearedPlace, text) { out[.delete] = 25 }
        let hints = narrow(text, after: claude)
        if out[.send] != nil, out[.public] == nil, !no.contains(.public), hints.contains(.public) { out[.public] = Permit.either }
        // (With a number of its own: it goes into the Bin, and then that is emptied.)
        if let n = out[.delete], out[.forever] == nil, !no.contains(.forever), hints.contains(.forever) { out[.forever] = n }
        return out
    }
    /// Which of the two narrow kinds the words hint at. What is quoted or is to be written tells nothing.
    private static func narrow(_ text: String, after claude: String?) -> Set<Risk.Kind> {
        func said(_ s: String) -> [String] {
            var r = OrderReader(words(s))
            r.material(); let pasted = r.w.map(\.content)
            r.read()
            // Of what is to be written only where: “write under his video that …”.
            var place = false, l: [String] = []
            for (k, w) in r.w.enumerated() where !w.quoted && !pasted[k] {
                if !w.content { place = false } else {
                    if k == 0 || !r.w[k - 1].content { place = ["to", "under", "beneath", "below", "in", "into", "on", "at", "for", "by", "via"].contains(w.s) }
                    if ["that", "whether", "if", "saying", "about"].contains(w.s) || w.colon { place = false }
                    guard place else { continue }
                }
                l.append((w.gap == .none ? "" : ", ") + w.s)
            }
            return l
        }
        var l = said(text)
        if l.count <= 5, let claude { l = said(String(claude.suffix(300))) + l }
        let t = l.joined(separator: " ")
        var out: Set<Risk.Kind> = []
        if has(posts, t) || has(perhapsPosts, t) && !has(letters, t) { out.insert(.public) }
        if has(forGood, t) { out.insert(.forever) }
        return out
    }
    /// Not counting what they do not want: “don't empty the bin”. (Looked at behind a match, because in front of every letter it takes ten times as long.)
    private static func has(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.matches(in: s, range: NSRange(s.startIndex..., in: s)).contains {
            let a = max(0, $0.range.location - 24)
            return unless.firstMatch(in: s, options: .withTransparentBounds, range: NSRange(location: a, length: $0.range.location - a)) == nil
        }
    }
    private static let unless = re("(\\b(not|dont|never|without)|n['’]t)\\b[^.,;!?\\n]{0,16}$")
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let sites = "(x|twitter|instagram|insta|facebook|fb|linkedin|xing|reddit|youtube|tiktok|mastodon|bluesky|threads|pinterest|tumblr|snapchat|discord|medium|substack|github|gitlab|quora|yelp|tripadvisor|trustpilot|classroom|twitch|vk|weibo|ebay|craigslist|kleinanzeigen|nextdoor|etsy|vinted|airbnb|stack ?overflow|hacker ?news|wikipedia|goodreads|letterboxd|product ?hunt|soundcloud|flickr|strava)"
    private static let posts = re("""
        (?<!e-)\\b((re)?post(e|en|er|ea|ear|a|ar|alo|it)?|publ\\w+|veröffentlich\\w*|pubblic\\w*|(re)?tweet\\w*|twitter[en]|tuite\\w*|twitta\\w*|toot|comment\\w*|coment\\w*|kommentier\\w*|kommentar\\w*|komment[eé]r\\w*|kommentoi|skomentuj|story|stories|feed|wall|timeline|blog|forum|subreddit\
        |live|online|upload\\w*|hoch(ge)?lad\\w*|lad\\w* [^,]{0,30} hoch|stell\\w* [^,]{0,30} rein|inserier\\w*|en ligne|en l[ií]nea|sub(e|ir|ela|elo)|sobe|cuelga\\w*|carica\\w*|everyone|everybody|people|neighbou?r(s|hood)|(tell|let) the (whole )?world|ask around|followers?|fans|subscribers|website|homepage|newsletter|listing|classifieds?|advert\\w*|marketplace|petition|issue|(pull|merge) request|webseite|inserat|kleinanzeige|annonce|anuncio|annuncio|advertentie|channel|community|group|team|class|\\w*(gruppe|nachbarschaft|groep)|in die runde|buurt\\w*|groupe|grupo|gruppo|kanal|canal|canale|pinnwand|abonnent\\w*|abonnés|seguidor\\w*|volgers\
        |bewertung|rezension|avis|reseña|recensione|avaliação|recensie|reactie)\\b|\\b(leave|write|give|add|submit)\\b.{0,30}\\b(review|rating|stars?)\\b|\\b(\\d|one|two|three|four|five) stars?\\b|\\b(under|unter|sous|sotto|bajo|debajo de|onder|embaixo d[ao])( [\\w'’]+){1,3} (vid[eé]os?|photos?|pictures?|pics?|reels?|images?|songs?|clips?|articles?|artikel|foto\\w*|bild\\w*|beitr\\w+|publicaci\\w+|publication\\w*|post\\w*)\\b|\\bto( my| our| the)? \(sites)\\b|\\b(a|en|nella|nelle|na|nas) (mis?|las?|mia|mie|minhas?)? ?(historias?|storia|storie|histórias?)\\b\
        |投稿|公開|ツイート|ポスト|コメント|レビュー|ストーリー|アップ(して|ロード)|を(上げ|あげ|載せ)て|发布|發布|發佈|发表|發表|[发發]帖|贴文|貼文|微博|动态|動態|上[传傳]|小[红紅][书書]|抖音|评论|評論|留言|朋友圈|게시|올려|올리|포스팅|업로드|댓글|리뷰|스토리|опубликуй|опубликов|запости|\\bпост\\b|твит|выложи|выклад|сторис|комментар|отзыв|انشر|نشر|منشور|ستوري|علق|تعليق|paylaş|yayınla|yorum|yükle|hikaye|opublikuj|komentarz|wrzuć|wstaw|relacj|inlägg|innlegg|opslag|udgiv|(slå|læg) [^,]{0,20}\\bop\\b|lägga? [^,]{0,20}\\bupp\\b|legge? [^,]{0,20}\\but\\b|plaats|julkais
        """)
    /// (“Tell the choir that …”, but not “tell Ana from the choir” or “tell the choir leader”.)
    private static let ofThem = "(?<!\\b(?:from|of|aus|von|de|van) (?:the|my|our|dem|der|den|la|las|los|les|de|het) |\\b(?:vom|du|del|della|do|da|dos|das|des) )"
    /// “Answer her”: with a comment or a message, that is not said. A message is said to be one.
    private static let perhapsPosts = re("""
        \\b(repl(y|ies)|answers?|respond|react|thank|congratulat\\w*|congrats|wish|share|recommend|\(ofThem)(?:clubs?|choir|classmates|(?<!of )course|colleagues|co-?workers|staff|crew|band|members|students|klasse|verein|chor|kurs|kollegen|mitglieder\\w*\
        |classe|chorale|collègues|membres|clase|coro|curso|compañeros|corso|colleghi|membri|turma|clube|colegas|klas|koor|leden)(?! (?:leader|teacher|president|manager|director|captain|member|secretary|treasurer|coach|singer|drummer|guitarist)\\b)|(be)?antwort\\w*|gratulier\\w*|bedank\\w*|teile?n?|répond\\w*|félicite\\w*|remerci\\w*|partag\\w*|respond\\w+|contesta\\w*|felicita\\w*|agradec\\w*|compart\\w*\
        |(sag\\w*|wünsch\\w*|erzähl\\w*) allen|(à )?tout le monde|a todos|a tutti|iedereen|всем|herkese|wszystkim|rispond\\w+|ringrazia\\w*|condivid\\w*|(be)?antwoord\\w*|feliciteer|deel|odpowiedz|podziękuj|pogratuluj|udostępnij|cevapla|yanıtla|teşekkür|tebrik|svara|besvara|svar|tacka|gratuler\\w*|vastaa|kiitä|onnittele|jaa|(facebook|instagram|twitter|linkedin|youtube|tiktok|reddit)\\w*|\(sites))\\b\
        |返信|返事|お礼|お祝い|シェア|回复|回覆|回应|回應|感谢|感謝|祝贺|祝賀|恭喜|分享|답장|답글|답변|축하|감사|공유|ответ|поблагодар|поздравь|поделись|رد على|اشكر|هنئ|شارك|инст(а|ы|е|у|аграм\\w*)\\b|фейсбук|твиттер|вконтакте|ютуб|тикток|[إا]نست[غج]رام|فيسبوك|تويتر|인스타|페이스북|유튜브|インスタ|フェイスブック|ツイッター|みんな|皆さん|大家|群里|群裡|모두에게|коллегам|脸书|臉書|推特
        """)
    private static let letters = re("""
        \\b(e-?mails?|mails?|messages?|dms?|text|sms|imessage|whatsapp|signal|telegram|chat|letter|call|send|nachricht\\w*|brief|schick\\w*|sende\\w*|courriel|texto|envoie\\w*|envoyer|mensaje\\w*|correo|env[ií]a\\w*|manda\\w*|messaggi\\w*|invia\\w*|mensage\\w*|bericht\\w*|stuur|sturen\
        |wyślij|wiadomoś\\w*|maila|mesaj\\w*|gönder\\w*|skicka|mejl\\w*|meddelande\\w*|besked\\w*|melding\\w*|lähetä|viesti\\w*)\\b|メール|メッセージ|送って|送信|邮件|郵件|短信|簡訊|微信|消息|訊息|메일|메시지|문자|보내|письм|сообщени|отправ|رسالة|بريد|أرسل
        """)
    /// Between a verb and what it is about: “delete my old account”, and not “delete the mail about my account”.
    private static let thing = upTo(""), its = upTo("|de|du|des|do|del|della")         // (“la photo de profil” is no profile, but “cesto de lixo” is a Bin)
    private static func upTo(_ more: String) -> String {
        "\\b(?:(?! (?:about|from|in|into|on|onto|of|with|for|to|at|and|then|or|but|not|never|don't|via|von|vom|aus|auf|im|über|zu|zum|zur|für|mit|und|sur|dans|et|pour|avec|con|por|para|en|y|su|di|da|per|em|com|sobre|van|op|met|naar|voor\(more)) )[^,]){0,40}\\b"
    }
    private static let bins = "(trash|bin|spam|junk|papierkorb|corbeille|papelera|basur\\w+|cestino|lixeira|lixo|reciclagem|prullen\\w+|papperskorg\\w*|papirk\\w+|søppel\\w+|roskakori\\w*|kosz)\\b"
    private static let forGood = re("""
        \\b(for (good|ever|everyone|everybody|both|all)|forever|permanent\\w*|irrevocabl\\w*|completely|entirely|delete immediately|unsend|recall|take back|factory reset\
        |endgültig|unwiderruflich|dauerhaft|(sofort|gleich) (ge)?lösch\\w*|für (immer|alle|beide)|définitive\\w*|immédiatement|inmediatamente|subito|pour (toujours|de bon|tous|tout le monde)|definitiv\\w*|para (siempre|sempre|todos)|per (sempre|tutti)|voorgoed|definitief|voor (altijd|iedereen))\\b\
        |\\b(delet\\w+|remov\\w+|clos\\w+|cancel\\w*|deactivat\\w+|eras\\w+|wip\\w+|terminat\\w+|format\\w*|get rid of|shut down|lösch\\w*|schlie(ß|ss)\\w*|kündig\\w*|supprim\\w*|ferm\\w+|clôtur\\w*|résili\\w*|elimina\\w*|exclu\\w*|borra\\w*|cierra\\w*|cerrar|apaga\\w*|encerra\\w*|cancella\\w*|chiud\\w*|verwijder\\w*|sluit)\
        \(its)(accounts?|(user )?profile(?! (pic|photo|image|banner|header))|login(?! (item|screen|window|page))|disks?|drives?|stick|usb|sd card|volume|partition|ssd|(benutzer)?konto|profil|festplatte|laufwerk|compte(?! rendu)|disque|cuenta|disco|conta|conto|schijf|perfil|profilo|profiel)\\b|\\b((benutzer)?konto|account|profil|festplatte|laufwerk|stick|speicherkarte|profiel|schijf)( \\w+){0,3} (ge)?(lösch|schließ|schloss|kündig|entfern|formatier|verwijder|opheff|opgehe|sluiten|sloten|opzegg|opgeze|wissen|formatt)\\w*\\b|\\b(delete|close|deactivate|leave|quit|remove|cancel) my (old )?\(sites)\\b\
        |\\b(erase|wipe|reset|format)( the| my| this| that)?( \\w+)? (mac|phone|iphone|ipad|computer|laptop|macbook|device)\\b|\\b(everything|all( the| my)?( \\w+)?|what(ever)?'s) (on|off|from)( the| my| this| that)?( \\w+)? (disk|drive|stick|usb|card|volume|partition|ssd)\\b\
        |\\b(e(?<!\\b(?:the|an|this|that) e)mpt(y|ies|ying)|clear\\w*|clean\\w*|purge|wipe|leer\\w*|vide[rz]?|vac[ií]a\\w*|s?vuota\\w*|esvazi\\w*|leeg\\w*|töm\\w*|tøm\\w*|tyhjennä\\w*|opróżni\\w*|wyczyść)\(thing)\(bins)|\\b(papierkorb|prullen\\w+)( \\w+){0,3} ((ent|aus)?(ge)?leer\\w*|(leeg)?(ge)?maken|leeg\\w*)\\b|\\b\(bins)(?:(?! (?:not|dont|don't|never|without|nicht|pas|no|não|non|niet|for|because) )[^.!?\\n]){0,24} (empty|vide[rz]?|vac[ií]a\\w*|svuota\\w*|esvazi\\w*|leere?) (it|that|them|la|lo|-la|ihn|hem)(?= ?,|$| (?:and|then|too|now|after\\w*|please|also|as|right|for|danach|dann|auch|aus|et|y|e|en)\\b)\
        |\\b(don['’]?t|do not|no longer) (want|need) (my|this|the|that) (\\w+ )?accounts?( there| here)?( any ?(more|longer))?(?= ?,|$| (?:and|so|please|now)\\b)|\\bprullen\\w+( \\w+){0,3} legen\\b\
        |\\b(delet\\w+|remov\\w+|eras\\w+|get rid of|empty|clear\\w*|clean\\w*|purge|wipe)\\b(?:(?! (?:and|then|to|put|move|throw) )[^,]){0,40} in( the| my)? (recently deleted|\(bins))|\\b(from|out of|everything in|all in|what(ever)?'s in|aus|dal?|uit)( the| my| dem| la| il| de)? (recently deleted|\(bins))|\\bde (la )?(papelera|corbeille|lixeira)\\b|\\b(delet\\w+|remov\\w+|eras\\w+|get rid of|lösch\\w*|supprim\\w*|elimina\\w*|borra\\w*|verwijder\\w*)\(thing)(spam\\w*|junk (e?mails?|messages?|folder|mailbox))\\b\
        |\\b(messages?|texts?|photos?|pictures?|videos?|voice note|one|what)\\b[^,]{0,20}\\bi('ve| have)?( just| already| accidentally)* (sent|texted|wrote)\\b\
        |完全|永久|彻底|徹底|(ゴミ|ごみ)箱.{0,8}(空|消|削除)|すぐに?(削除|消)|立即(删除|刪除)|(清空|清倒|倒).{0,4}(垃圾|废纸|廢紙|回收|资源|資源)|(垃圾|废纸|廢紙|回收).{0,4}(清空|清倒|倒)|全員(から|の)|所有人|모두에게서|모든 사람|アカウント.{0,3}(削除|消|閉|解約)|注销|註銷|(删除|刪除|关闭|關閉).{0,6}(账号|账户|帐号|帳號|帳戶)|휴지통.{0,10}(비우|비워)|(즉시|바로) 삭제|영구|완전히|계정.{0,4}(삭제|탈퇴|없애|지워|해지)\
        |(очист|спорожн|vysyp|vyprázdn|gol(eș|ește|i)|άδει|αδει|רוקן|ריקון)\\w{0,12}.{0,14}(смітник|кошик|koš|coș|κάδ|פח|סל|אשפה)|(kuk|lomtár)\\w{0,12}.{0,4}ürít|ürít\\w{0,12}.{0,8}(kuk|lomtár)|(ट्रैश|रद्दी|कूड़े|कचर).{0,12}(ख\\u093C?|\\u0959)ाली|навсегда|немедленно|(для|у) вс[еі]х|(очист|опустош)\\w* .{0,10}корзин|(удали|закр)\\w* .{0,20}(аккаунт|уч[её]тн)|نهائي|للجميع|(فرغ|فراغ|فريغ).{0,6}سلة|(حذف|غلاق|غلق).{0,12}حساب|kalıcı|herkes(ten| için)?\\b|(çöp|geri dönüşüm)[^,]{0,24} boşalt|hemen sil|hesab\\w* (sil|kapat)|trwale|natychmiast|omedelbart|med det samme|umiddelbart|\\bheti\\b|na zawsze|(dla|u) wszystkich|pysyvästi|kaikilta\
        |\\bför (alla|alltid)\\b|\\bfor (alle|alltid|altid)\\b|\\b(usuń|zamknij|radera|ta bort|stäng|avsluta|slett|slet|luk|steng|poista|sulje)\(thing)(kont[oa]|kontoen|kontot|konton|tilin?i?)\\b|\\bfor evigt\\b
        """)
    private static let deletingCommand = re("\\b(rm|rmdir|diskutil|mkfs|git (reset|clean))\\b|\\bdd if=|\\breset --?hard\\b|\\bhard[- ]reset\\b|\\bforce[- ]?push|\\bpush\\b.{0,40}\\s(--force|-f)\\b|\\bfind\\b.{0,80}-delete\\b|\\brsync\\b.{0,80}\\s--del|\\bgit push\\b.{0,60}\\s(--delete|-d)\\b|\\bosascript\\b.{0,80}\\b(empty|delete)\\b")
    private static let clearedPlace = re("""
        \\b(clear\\w*|clean\\w*|empty|empties|tidy|wipe|purge|declutter|r[äa]um\\w*|leer\\w*|vide[rz]?|vac[ií]a\\w*|svuota\\w*|limpa\\w*|esvazia\\w*|leeg\\w*)\\b[^.!?\\n]{0,40}\\b(folders?|downloads?|desktop|inbox|mailbox|lists?|history|cart|basket|cache|playlist|album|chat|channel|queue|drive|disk|stick\
        |ordner|schreibtisch|dossier|bureau|carpeta|escritorio|cartella|scrivania|pasta|map)\\b\
        |\\b(uninstall\\w*|deinstallier\\w*|d[ée]s?install?\\w*|disinstall\\w*)\\b|\\b(delete|remove|get rid of) (the |this |that |my |an? )?(\\w+ )?(app|application|program|software)\\b
        """)
    private static let emptyBin = re("""
        ^((bitte|please|snälla|proszę|lütfen|请|請|من فضلك|пожалуйста),? *)?(töm(ma)? papperskorgen|tøm(me)? (papirkurven|papirkorgen|søppelkurven|søppelbøtten)|tyhjennä roskakori|opróżnij kosz|çöp(ü| (sepeti|kutusu)ni) boşalt(ır mısın)?|[أا]فرغ سلة (المهملات|المحذوفات)|إفراغ سلة (المهملات|المحذوفات)|(清空|清倒)(垃圾桶|垃圾筒|资源回收筒|資源回收筒|回收站|废纸篓|廢紙簍)|ゴミ箱を空に(して|する)(ください|下さい)?|휴지통(을|좀)? ?비워 ?(줘|주세요)?|очисти(ть|те)? корзину)\
        ([, ]*(tack|takk|tak|kiitos|lütfen|proszę|please|谢谢|謝謝|من فضلك|пожалуйста))?[.!。！ ]*$
        """)

    // MARK: words

    fileprivate enum Gap: Int { case none, comma, stop, line }
    fileprivate struct Word {
        var s: String               // lower case, with straight apostrophes, the usual slips mended
        var cap: Bool               // begins with a capital letter
        let name: Bool              // “remove.bg”, “send_later.txt”: never a verb
        var gap: Gap                // what stands before it
        var colon: Bool
        var quoted: Bool            // in quotation marks
        var ask = false             // its sentence ends in a question mark
        var content = false         // something to write, to look for, to translate: not an instruction
    }

    private static func words(_ text: String) -> [Word] {
        let c = Array(text), n = c.count
        var out: [Word] = [], cur = "", gap = Gap.stop, colon = false, name = false, close: Set<Character> = [], first = 0, cited = false, fresh = true
        func solid(_ i: Int) -> Bool { i >= 0 && i < n && (c[i].isLetter || c[i].isNumber) }
        func wider(_ g: Gap) { if g.rawValue > gap.rawValue { gap = g } }
        func flush() {
            defer { cur = ""; name = false }
            let t = cur.trimmingCharacters(in: CharacterSet(charactersIn: "'-"))
            guard !t.isEmpty else { return }
            if gap.rawValue >= Gap.stop.rawValue { first = out.count }
            out.append(Word(s: t.lowercased(), cap: t.first!.isUppercase, name: name, gap: gap, colon: colon, quoted: !close.isEmpty || cited))
            gap = .none; colon = false; fresh = false
        }
        /// With what a quotation ends that begins here, if one does.
        func opens(_ i: Int) -> Set<Character>? {
            let inner = solid(i + 1) || i + 2 < n && c[i + 1].isWhitespace && "«»".contains(c[i]), free = !solid(i - 1)
            guard inner, free else { return nil }
            func ends(_ m: Character) -> Bool { (i + 2..<max(i + 2, n)).contains { c[$0] == m && !solid($0 + 1) && !c[$0 - 1].isWhitespace } }
            switch c[i] {
            case "\"": return ["\"", "”"]
            case "“": return ["”", "\"", "“"]
            case "„": return ["“", "”", "\""]
            case "«": return ["»"]
            case "»": return ["«"]
            case "‹": return ["›"]
            case "›": return ["‹"]
            case "‘": return ends("’") ? ["’"] : ends("'") ? ["'"] : nil
            case "'": return ends("'") ? ["'"] : nil
            case "`": return ends("`") ? ["`"] : nil
            default: return nil
            }
        }
        var i = 0
        while i < n {
            let ch = c[i]
            if solid(i) { cur.append(ch); i += 1; continue }
            if !cur.isEmpty {
                if solid(i + 1), "'’‘ʼ´`".contains(ch) { cur.append("'"); i += 1; continue }
                if solid(i + 1), ch == "-" { cur.append(ch); i += 1; continue }
                if solid(i + 1), ch == "_" || ch == "@" || ch == "." && !c[i + 1].isUppercase || ch == "/" && name { cur.append(ch); name = name || !c[i + 1].isNumber || ch != "."; i += 1; continue }
                if solid(i + 1), ch == ":", c[i - 1].isNumber, c[i + 1].isNumber { cur.append(ch); i += 1; continue }
                if ch == ":", i + 2 < n, c[i + 1] == "/", c[i + 2] == "/" { while i < n, !c[i].isWhitespace { cur.append(c[i]); i += 1 }; name = true; continue }
            }
            flush()
            if close.contains(ch) { close = [] } else if close.isEmpty, let e = opens(i) { close = e }
            else {
                switch ch {
                case ":": if i + 1 >= n || c[i + 1].isWhitespace || opens(i + 1) != nil { colon = true; wider(.comma) }
                case ",", "(", ")", "–", "—", "…", "•", "*", "|", "/", "-", "[", "]": wider(.comma)
                case "&", "+": out.append(Word(s: "and", cap: false, name: false, gap: gap, colon: false, quoted: !close.isEmpty || cited)); gap = .none
                case ".": wider(i + 1 < n && c[i + 1] == "." || i > 0 && c[i - 1] == "." ? .comma : .stop)
                case "!", ";", "¡", "¿": wider(.stop)
                case "?": for k in first..<max(first, out.count) { out[k].ask = true }; wider(.stop)
                case "\n", "\r", "\r\n": gap = .line; cited = false; fresh = true
                case ">": if fresh { cited = true }
                default: break
                }
            }
            i += 1
        }
        flush()
        return mended(out)
    }

    /// The usual slips of quick typing, and apostrophes that were left out.
    private static let slips: [String: String] = [
        "dont": "don't", "donot": "don't", "dnt": "don't", "do'nt": "don't", "doesnt": "doesn't", "didnt": "didn't", "wont": "won't", "cant": "can't", "cannot": "can't",
        "shouldnt": "shouldn't", "mustnt": "mustn't", "neednt": "needn't", "isnt": "isn't", "arent": "aren't", "wasnt": "wasn't", "havent": "haven't", "hasnt": "hasn't",
        "couldnt": "couldn't", "wouldnt": "wouldn't", "im": "i'm", "ive": "i've", "youre": "you're", "thats": "that's", "whats": "what's", "hows": "how's", "wheres": "where's",
        "whos": "who's", "lets": "let's", "theyre": "they're", "u": "you", "ya": "you", "ur": "your", "cn": "can", "snd": "send", "sned": "send", "sedn": "send", "delte": "delete",
        "dlete": "delete", "delet": "delete", "del": "delete", "rm": "delete", "txt": "text", "msg": "message", "fwd": "forward", "teh": "the", "nevermind": "never", "e-mail": "email",
    ]
    private static func mended(_ l: [Word]) -> [Word] {
        // SHOUTED text has no names in it.
        let loud = !l.contains { !$0.cap && !$0.quoted }
        var out: [Word] = []
        for (i, x) in l.enumerated() {
            var x = x
            if loud { x.cap = false }
            if !x.name, let r = slips[x.s] {
                x.s = r
                if r == "never", l[i].s == "nevermind" { out.append(x); x.s = "mind"; x.gap = .none }
            }
            if let p = out.last, x.gap == .none {
                if p.s == "don" && x.s == "t" || p.s == "do" && x.s == "nt" { out[out.count - 1].s = "don't"; continue }
                if p.s == "i" && x.s == "ll" { out[out.count - 1].s = "i'll"; continue }
                // (“Do Not Disturb” is a setting.)
                if p.s == "do" && x.s == "not" { if i + 1 < l.count, l[i + 1].s == "disturb" { out[out.count - 1].s = "do-not"; continue }; out[out.count - 1].s = "don't"; continue }
                if p.s == "ill", OrderReader.likelyVerb(x.s) { out[out.count - 1].s = "i'll" }
                if p.s == "id", ["like", "love", "rather", "want", "appreciate"].contains(x.s) { out[out.count - 1].s = "i'd" }
            }
            out.append(x)
        }
        return out
    }
}

// MARK: - reading

private struct OrderReader {
    typealias Word = Orders.Word
    typealias Kind = Risk.Kind
    var w: [Word]
    var yes: [Kind: Int] = [:], no: Set<Kind> = []
    init(_ w: [Word]) { self.w = w }

    /// Who the sentence is about so far. `chain`: somebody else does one thing after another (“Tom prints it, signs it and …”).
    /// `clause`: “check which ones I don't use and cancel them”, “see what he wants, write an answer and send it”.
    enum Mood { case open, order, wish, question, person, chain, fact, condition, clause }
    var mood = Mood.open
    /// “Don't … or …”: goes on into the next part. `any`: “don't change anything and send it” does not. `open`: it has not
    /// said yet what it is about (“don't, under any circumstances, …”, “don't move, rename or …”).
    var refusing: (any: Bool, open: Bool)?
    var polite = false
    var base: [Kind: Int] = [:]         // what was allowed before this sentence
    var undone: [Kind: Int] = [:]       // what “no, wait” has just taken back
    var taken: Set<Kind> = []           // all that was taken back so far
    var begin = 0                       // where the part begins that is being cut out
    var orders: Set<Int> = []           // the verbs of what it was told
    var shut: Set<Int> = []             // words of what is refused
    var verbs: Set<String> = []         // by which something was told
    var partly: Set<Kind> = []          // refused for a part of it only

    // MARK: vocabulary

    static func set(_ s: String) -> Set<String> { Set(s.split(whereSeparator: \.isWhitespace).map(String.init)) }

    /// Verbs that are hardly ever anything else, and those that are names of things just as often.
    static let sends = set("send resend publish submit respond retweet notify repost airdrop"), deletes = set("delete remove erase uninstall deinstall wipe discard unsubscribe scrap ditch nuke overwrite unfriend revert deactivate")
    static let sendsToo = set("reply post forward tweet share invite message text dm email mail whatsapp comment call phone dial ring facetime ping"), deletesToo = set("trash bin clear empty cancel reset format strike toss")
    static let powers = set("restart reboot shutdown logout")
    /// Verbs that send or delete only together with what follows (“let Tom know”, “take it off the list”), or that write something down.
    static let phrases = set("tell ask let write answer get throw move put drag chuck clean take give shoot drop fire say wish thank congratulate remind react leave rsvp accept decline start hand turn apply sign upload make contact reach close quit exit kill end stop terminate shut power log lock sleep switch wake keep hit click press tap push choose select pick draft type enter note jot search google look find play open launch show translate summarise summarize proofread explain rewrite rephrase paraphrase correct define spell pronounce conjugate rename name change replace set add create design read highlight schedule run execute install build deploy compile debug enable disable connect disconnect pair unpair allow grant update adjust increase decrease lower raise have want need go come do bring factory force force-quit")
    static let plain = set("check copy cut paste scroll pause continue begin insert save export import download print scan convert describe compare sort filter order group count calculate compute sum total fill complete finish fix improve shorten format align resize crop rotate edit trim merge split combine join organise organize arrange tidy refresh reload test commit undo redo zoom mute unmute record capture attach detach book reserve plan prepare remember learn track watch listen hear use try mark underline colour color generate review analyse analyze research browse visit navigate wait hold see view preview work hide unhide minimise minimize maximise maximize unlock unzip zip buy pay order fold archive star flag label tag pin unpin sum round double bookmark skip rewind mix render animate draw paint stretch duplicate clone back sync backup swap reply lay split pull push drag extract collect gather list pretend imagine suggest recommend think give compose sketch outline finalise finalize polish clean restore recover rebuild reopen return leave stay speak sing hum guess estimate measure weigh solve teach inform verify validate confirm highlight comment dim brighten darken invert flip mirror blur sharpen brew cook")
    static func risky(_ s: String) -> Bool { sends.contains(s) || deletes.contains(s) || sendsToo.contains(s) || deletesToo.contains(s) || powers.contains(s) }
    static func likelyVerb(_ s: String) -> Bool { risky(s) || phrases.contains(s) || plain.contains(s) }
    static let doing: [String: Kind] = {
        var d: [String: Kind] = [:]
        for s in set("sending resending posting publishing replying submitting texting emailing mailing tweeting forwarding sharing messaging calling inviting commenting responding") { d[s] = .send }
        for s in set("deleting removing erasing clearing uninstalling discarding wiping cancelling canceling emptying trashing unsubscribing overwriting") { d[s] = .delete }
        return d
    }()
    static let stems: [String: String] = ["sending": "send", "resending": "send", "posting": "post", "publishing": "publish", "replying": "reply", "submitting": "submit", "texting": "text", "emailing": "email", "mailing": "mail", "tweeting": "tweet",
        "forwarding": "forward", "sharing": "share", "messaging": "message", "calling": "call", "inviting": "invite", "commenting": "comment", "responding": "respond", "deleting": "delete", "removing": "remove", "erasing": "erase", "clearing": "clear",
        "uninstalling": "uninstall", "discarding": "discard", "wiping": "wipe", "cancelling": "cancel", "canceling": "cancel", "emptying": "empty", "trashing": "trash", "unsubscribing": "unsubscribe", "overwriting": "overwrite"]
    static let done: [String: Kind] = {
        var d: [String: Kind] = [:]
        for s in set("sent posted published submitted shared forwarded emailed mailed") { d[s] = .send }
        for s in set("deleted removed erased cancelled canceled cleared emptied uninstalled discarded wiped gone trashed") { d[s] = .delete }
        return d
    }()

    static let soft = set("please pls plz just now also kindly quickly simply immediately directly finally automatically actually maybe perhaps first second third next afterwards later again instead only k kk fyi btw possibly ok okay okey hey hi hello nine claude claude9 yes yeah yep yup sure alright well oh um uh hmm like right great thanks thx cool good fine perfect nice anyway basically really quick super asap then than somehow")
    /// With these a new thing begins: what was refused before does not hold for it.
    static let turns = set("just instead only rather")
    static let joins = set("and or nor but then so plus")
    static let subjects = set("i we you he she they it someone somebody everyone everybody nobody people who there")
    static let determiners = set("the a an my our your his her their its this that these those some any no every each all both another other last first next new old many more most few several which whose one two three four five six seven eight nine ten same such own whole")
    static let objects = set("it this that these those them the my our his her their its your all everything both every each another a an one two three four five ten twenty him old whatever what everyone everybody any anything me us")
    static let copulas = set("is are was were isn't aren't wasn't weren't am be been being looks look seems feels sounds means got has had")
    static let modals = set("will would can could should must may might shall won't wouldn't can't couldn't shouldn't mustn't wants want needs need has have had going gonna tries tried")
    static let asks = set("how how's what what's why which who who's whose whom where where's")
    static let aux = set("is are was were did does do am isn't aren't wasn't didn't doesn't has have had hasn't haven't should shall will would can could may might must")
    static let says = set("says say said wrote writes reads asks asked tells told states claims called titled named labelled labeled goes thinks thought shouts warns suggests recommends wants")
    static let ats = set("in on at from by with within during for tomorrow tonight today yesterday every each monday tuesday wednesday thursday friday saturday sunday using via under over through near inside outside besides to into onto of")
    static let whens = set("when if once after until till unless while whenever because since although though before as whether")
    /// Before a verb these show that it is none, or that it is not told to Claude.
    static let before = set("the a an this that these those my your his her its our their no any some every each last new old other another same whose of in on with about from by for at into onto as like than via per between under over after before until while during since "
        + "i we he she they it you who which what how why where whether if when once unless because someone somebody anyone anybody everyone nobody people one ones to and or nor ever fast "
        + "is are was were be been being am isn't aren't wasn't it's that's there's here's what's he's she's they're i'm i've i'll i'd we'll we've you've they'll you're "
        + "do does did doesn't didn't don't has have had hasn't haven't can can't could couldn't won't will would wouldn't should shouldn't may might must mustn't very more most less so too quite not never without "
        + "called named labelled labeled says said say word words button key titled marked reads read auto quick unread missed video phone voice")
    /// Things that stand behind such a word when it is a name: “the send button”, “submit deadline”, “phone number”.
    static let things = set("button buttons key keys icon icons option options dialog function feature command shortcut request requests label error errors status receipt receipts box boxes field fields section menu link links area bar column columns bubble bubbles office thread threads history "
        + "feed notification notifications tone tones sound sounds address addresses number numbers signature signatures template templates app apps editor messages message text texts wrap alignment battery holder case cases doorbell center centre sheet sheets card cards idea ideas rate rates suggestion suggestions "
        + "date dates deadline deadlines size color colour format style effect effects list lists code codes board boards chain client account accounts provider header footer subject attachment attachments inbox bill plan plans charger screen stand store shop log logs quality volume duty wallpaper "
        + "tool tools page pages instructions fee fees culture policy period music tracker timer stages mode cycle well better speech image audio video table pdf recognition columns prices price war malone it's machine marketing newsletter newsletters skies sky instruction enough culture picking file files loop "
        + "spray cans bags bag collection day time map maps chart charts signal slash motion fast rewind only setting settings anywhere all later chat chats folder document report documents reports project projects variable class game games song songs film word words sentence paragraph")
    static let naming = set("folder file files app apps tab page song film movie book album document project playlist podcast show channel group event task note word words verb verbs button key label title headline caption command function option menu field column row sentence phrase text message mail email name term poster sign slide section site website heading button series game episode video track band artist called named titled labelled saying says")
    static let tongues = set("english german french spanish italian portuguese dutch deutsch englisch französisch français anglais español inglés italiano inglese russian chinese japanese polish turkish swedish swahili bemba nyanja shona zulu afrikaans arabic hindi korean")
    static let places = set("desktop downloads inbox mailbox photos pictures screenshots disk drive storage mac computer laptop trash bin duplicates cache folder folders files mails emails")
    static let presses = set("click press hit tap push choose select pick")
    /// These say how it is to be, not another step: “don't use the old address and send it” still sends it.
    static let shaping = set("use attach put add include change mention write say touch edit alter format translate copy paste insert sign call name forget worry")
    static let machines = set("claude claude9 nine chatgpt gemini siri alexa copilot google perplexity grok")

    // MARK: looking around

    var lo = 0, hi = 0          // the sentence that is being read
    func at(_ i: Int) -> String { i >= lo && i < hi ? w[i].s : "" }
    /// Nothing stands between this word and the one before it.
    func joined(_ i: Int) -> Bool { i > lo && i < hi && w[i].gap == .none }
    func next(_ i: Int) -> String { joined(i + 1) ? w[i + 1].s : "" }
    func prev(_ i: Int) -> String { joined(i) ? w[i - 1].s : "" }
    func quoted(_ i: Int) -> Bool { i >= lo && i < hi && (w[i].quoted || w[i].content) }
    /// One of these words among the next few, before anything ends the part.
    func near(_ i: Int, _ n: Int, _ s: Set<String>) -> Int? {
        var k = i + 1
        while k <= i + n, joined(k) { if s.contains(w[k].s) { return k }; k += 1 }
        return nil
    }
    func ahead(_ i: Int, _ s: Set<String>) -> Int? { (i + 1..<max(i + 1, hi)).first { s.contains(w[$0].s) && !w[$0].content } }

    /// The words from `i` on, until something ends the part.
    func run(_ i: Int, _ n: Int) -> Range<Int> { var k = i; while k < i + n, joined(k) { k += 1 }; return i..<k }

    /// Something that one does this to stands at `i`.
    func object(_ i: Int) -> Bool { joined(i) && (Self.objects.contains(w[i].s) || w[i].quoted || w[i].cap || w[i].name || w[i].s.first!.isNumber) }

    /// Who gets it: the place behind “Tom”, “my wife”, “the family group chat”. Nil: nobody stands at `i`.
    func recipient(_ i: Int) -> Int? {
        guard joined(i), !w[i].quoted, !w[i].name else { return nil }
        let s = w[i].s
        if ["him", "them", "everyone", "everybody", "mum", "mom", "dad"].contains(s) { return i + 1 }
        if s == "her", !joined(i + 1) || Self.before.contains(at(i + 1)) || Self.soft.contains(at(i + 1)) { return i + 1 }
        if ["my", "our", "his", "her", "their", "the", "both", "all", "every", "each", "another", "a", "an"].contains(s) {
            var k = i + 1
            guard joined(k), !Self.things.contains(w[k].s), !Self.before.contains(w[k].s), !["whole", "difference", "time", "truth", "story", "stories", "user", "rest", "question", "questions"].contains(w[k].s) else { return s == "all" && at(i + 1) == "of" ? i + 3 : nil }
            while joined(k + 1), ["group", "chat", "team", "club", "choir", "class", "course", "crew", "band", "staff", "committee", "leader", "president", "manager", "director", "captain", "secretary", "coach", "family", "office", "boss", "guys", "people", "teacher", "friend", "friends", "agent", "company", "client", "service"].contains(w[k + 1].s) { k += 1 }
            return k + 1
        }
        if s.first!.isNumber { return s.filter(\.isNumber).count > 4 ? i + 1 : nil }
        guard !Self.before.contains(s), !Self.things.contains(s), !Self.soft.contains(s), !Self.joins.contains(s), !Self.machines.contains(s), !["back", "out", "off", "up", "down", "me", "us", "yourself", "again", "here", "there", "there's", "if", "nothing", "none", "saying", "something", "anything", "everything"].contains(s) else { return nil }
        if ["is", "are", "was", "were", "of", "ideas", "templates", "template", "'s"].contains(next(i)) { return nil }
        var k = i + 1
        if w[i].cap { while joined(k), w[k].cap, !w[k].quoted { k += 1 } }
        if s.hasSuffix("'s"), joined(k) { return recipient(k) != nil || w[k].s == "wife" || w[k].s == "husband" ? k + 1 : nil }
        return k
    }
    /// How many get it: “Tom, Ana and my boss”.
    func people(_ i: Int) -> (Int, end: Int)? {
        guard var k = recipient(i) else { return nil }
        var n = 1
        while k + 1 < hi, w[k].s == "and" && w[k].gap == .none || w[k].gap == .comma {
            let j = w[k].s == "and" ? k + 1 : k
            // (The next one, not the next instruction: “text Tom and delete it”.)
            guard j < hi, w[j].gap == .none || j == k, !Self.likelyVerb(w[j].s), !["i", "i'm", "i'll", "we", "tell", "that", "it", "he", "she", "they", "please"].contains(w[j].s) else { break }
            var c = self; c.w[j].gap = .none
            guard w[j].cap || ["my", "our", "his", "the", "her"].contains(w[j].s), let m = c.recipient(j) else { break }
            n += 1; k = m
        }
        return (n, k)
    }

    /// The word is a name for something where it stands: “send button”, “delete account page”, “submit is greyed out”.
    func noun(_ i: Int) -> Bool {
        let n = next(i)
        if n.isEmpty { return false }
        if ["vs", "versus", "means"].contains(n) { return true }
        if ["and", "or"].contains(n), Self.likelyVerb(at(i + 2)), Self.copulas.contains(at(i + 3)) { return true }
        if ["is", "are", "was", "were", "isn't"].contains(n) || ["is", "are", "was", "isn't"].contains(next(i + 1)) && joined(i + 2) && ["it", "all", "reply", "button", "key"].contains(n) { return true }
        var k = i + 1
        while k <= i + 3, joined(k), !Self.objects.contains(w[k].s), !w[k].quoted, !w[k].cap, !["to", "in", "on", "from", "with", "for", "at", "by", "out", "off", "up", "down", "all"].contains(w[k].s) {
            if Self.things.contains(w[k].s), !(k > i + 1 && w[k].s.hasSuffix("s") && !["instructions", "sounds"].contains(w[k].s)), !(k == i + 1 && ["files", "messages", "texts", "notifications", "accounts", "documents", "reports", "folder", "file", "all", "later", "apps", "links", "pages", "numbers", "errors", "attachments", "logs", "history", "song", "songs", "message", "text", "word", "words", "video"].contains(w[k].s) && (Self.sends.contains(w[i].s) || Self.deletes.contains(w[i].s) || Self.deletesToo.contains(w[i].s))) { return true }
            k += 1
        }
        return false
    }

    // MARK: what an instruction does

    /// Until where words are something to write, and no instruction.
    enum Until { case end, then, verb, andVerb, write }
    struct Deed { var kinds: Set<Kind> = [], times = 1, forbids: Set<Kind> = [], from: Int? = nil, until = Until.end, plain = false }

    /// “Send nothing”, “delete none of them”, “send it not yet”, “reply to nobody”.
    func nothing(_ v: Int) -> Bool {
        for k in run(v + 1, 4) {
            let s = w[k].s, n = next(k)
            if ["nothing", "none", "nobody", "noone", "neither"].contains(s) { return true }
            if s == "no", !n.isEmpty, k <= v + 2, !["matter"].contains(n), !["reply", "respond", "answer", "say", "text", "message", "rsvp"].contains(w[v].s) { return true }
            if s == "not", n.isEmpty || ["yet", "now", "today", "before", "until", "all"].contains(n) { return true }
        }
        return false
    }

    /// Where a message begins in what follows (“… that I'm late”, “… saying yes”).
    func message(_ i: Int, _ n: Int = 10) -> Int? {
        for k in i..<max(i, min(i + n, hi)) {
            if k > i, w[k].gap != .none, !w[k].quoted { return nil }
            if ["saying", "that", "says", "with", "reading"].contains(w[k].s) || w[k].quoted { return k }
            if Self.joins.contains(w[k].s) { return nil }
        }
        return nil
    }

    /// What the instruction does whose verb stands at `v`; the part of the sentence ends before `e`.
    func act(_ v: Int, _ e: Int) -> Deed {
        var d = Deed()
        let s = Self.stems[w[v].s] ?? w[v].s, n = next(v), n2 = joined(v + 1) ? next(v + 1) : ""
        func send(_ times: Int = 1, _ from: Int? = nil, _ until: Until = .then) { d.kinds.insert(.send); d.times = max(d.times, times); d.from = from; d.until = until }
        func text(_ from: Int, _ until: Until) { d.from = from; d.until = until }
        /// “… the report to Ana”
        func goes(_ from: Int) -> Int? { var k = from; while k < e, joined(k) { if w[k].s == "to", let r = people(k + 1) { return r.end }; k += 1 }; return nil }
        func trashed() -> Bool {
            for k in run(v + 1, 10) where ["trash", "bin", "rubbish", "garbage"].contains(w[k].s) {
                let b = prev(k), c = ["the", "my"].contains(b) ? prev(k - 1) : b, before = ["the", "my"].contains(b) ? prev(k - 2) : prev(k - 1), after = next(k)
                return ["to", "in", "into"].contains(c) && before != "next" && !Self.things.contains(after) && after != "icon"
            }
            return false
        }
        if nothing(v) {
            if Self.sends.contains(s) || Self.sendsToo.contains(s) || ["tell", "ask", "answer"].contains(s) { d.forbids.insert(.send) }
            if Self.deletes.contains(s) || Self.deletesToo.contains(s) { d.forbids.insert(.delete) }
            return d
        }
        // Names that begin with such a word: “Send Anywhere”, “Clear Skies”.
        if Self.risky(s), noun(v) { return d }
        switch s {
        // MARK: sending
        case "send", "resend":
            if trashed() { d.kinds = [.send, .delete]; return d }
            if let k = near(v, 8, ["message", "mail", "email", "text", "note", "reply", "letter", "line"]), joined(k + 1), Self.risky(w[k + 1].s) || Self.phrases.contains(w[k + 1].s) { send(1, k + 1, .end) }
            else if let k = near(v, 8, ["saying", "says"]) { send(1, k + 1, .end) }
            else {
                var times = 1
                if let r = people(v + 1) { times = r.0 } else if let k = near(v, 12, ["to"]), let r = people(k + 1) { times = r.0 }
                send(times, near(v, 8, ["message", "mail", "email", "text", "note", "reply", "letter", "line"]).flatMap { joined($0 + 1) && w[$0 + 1].s == "that" && ["a", "another", "quick", "short", "little"].contains(at($0 - 1)) ? $0 + 1 : nil }, .andVerb)
            }
        case "publish", "submit", "retweet", "notify", "repost", "airdrop":
            if s == "notify", n == "me" { return d }
            if n.isEmpty || object(v + 1) || recipient(v + 1) != nil || !Self.before.contains(n) { send() }
        case "respond", "reply":
            // “Reply in German”, “respond with yes or no”: how Claude itself is to answer.
            if ["in", "auf", "using", "as"].contains(n), Self.tongues.contains(n2) || ["one", "a", "short", "two", "full", "english"].contains(n2) { d.plain = true; return d }
            if ["shorter", "longer", "briefly", "honestly", "me", "rate"].contains(n) { d.plain = true; return d }
            if n == "to", n2 == "me" || n2 == "my" && ["question", "questions"].contains(at(v + 3)) || n2 == "this" && near(v, 8, ["sentence", "sentences", "words"]) != nil { d.plain = true; return d }
            if n == "back" { send(1, v + 2); return d }
            if near(v, 6, ["yes"]) != nil, near(v, 6, ["yes"]).map({ at($0 + 1) == "or" && at($0 + 2) == "no" }) == true { d.plain = true; return d }
            if Self.set("from by is was says said of about for").contains(n) || Self.things.contains(n) && n != "all" { return d }
            var k = v + 1, times = 1
            if n == "to" { if let r = people(v + 2) { k = r.end; times = r.0 } else { k = min(v + 3, e) } }
            if let m = message(k, 6) { send(times, m + (w[m].quoted ? 0 : 1), .then) }
            else if ["yes", "no", "ok", "okay", "sure"].contains(at(k)) { send(times, k, .andVerb) }
            else { send(times) }
        case "text", "message", "dm", "whatsapp", "email", "mail":
            if n.isEmpty { if v + 1 < hi, w[v + 1].quoted { send(1, v + 1) }; return d }
            if n == "me" { return d }
            if n == "back" { send(1, v + 2); return d }
            if let r = people(n == "to" ? v + 2 : v + 1) {
                // (“email the report to Ana”: the report is no recipient)
                send(r.0, r.end, near(r.end - 1, 3, ["ask", "tell"]) != nil ? .end : .then); return d
            }
            if let r = goes(v + 2) { send(1, r) } else if Self.set("it this that these those them").contains(n) { send() }
            else if joined(v + 1), w[v + 1].quoted { send(1, v + 1) }
        case "call", "phone", "ring", "dial", "facetime", "ping":
            if s == "call", ["it", "this", "that", "me", "them"].contains(n) && joined(v + 2) || ["the", "my", "a", "our"].contains(n) && Self.naming.contains(n2) { text(v + 2, .verb); return d }
            if n == "with" && s == "facetime" || n == "back" || !n.isEmpty && n.first!.isNumber { send(); return d }
            if ["it", "a", "me", "out", "off"].contains(n), !(n == "a" && recipient(v + 1) != nil) { d.plain = true; return d }
            if let r = people(v + 1) { send(r.0) }
        case "invite":
            if let r = people(v + 1) { send(r.0) } else if ["all", "everyone"].contains(n) || object(v + 1) && !Self.things.contains(n2) { send() }
        case "post":
            if n == "that", joined(v + 3) { send(1, v + 2); return d }
            if n == "it", ["note", "notes", "it"].contains(n2) { return d }
            if n.isEmpty || Self.set("it this that these them the my our a an to in on now as again something").contains(n) || joined(v + 1) && w[v + 1].quoted { send(1, message(v + 1), .then) }
        case "tweet":
            if n.isEmpty || !Self.set("from by is was says said of").contains(n) && !Self.things.contains(n) { send(1, v + 1, .andVerb) }
        case "comment":
            if n.isEmpty { return d }
            if n == "out" { d.plain = true; return d }
            if n == "on" || n == "under" { send(1, message(v + 2, 6), .then) }
            else if ["that", "saying", "with"].contains(n) || w[v + 1].quoted || !Self.before.contains(n) && !Self.things.contains(n) && !["out", "the"].contains(n) { send(1, v + 1, .andVerb) }
        case "share":
            if near(v, 6, ["half"]) != nil { d.plain = true; return d }
            if Self.set("it this that these those them the my our a with on everything both all his her").contains(n) || recipient(v + 1) != nil && object(recipient(v + 1)!) { send() }
        case "forward":
            if near(v, 7, ["seconds", "second", "minutes", "minute", "sec", "min"]) != nil { d.plain = true; return d }
            if Self.set("it this that these those the to him her them my our all everything both his").contains(n) || goes(v + 1) != nil { send() }
        case "tell", "ask", "remind", "thank", "wish", "congratulate", "contact":
            if s == "remind", n == "me" { text(v + 2, .end); return d }
            if ["me", "us", "yourself", "you", ""].contains(n) { d.plain = true; return d }
            if s == "ask", n == "in", ["the", "my", "our"].contains(n2) { send(1, v + 4, .end); return d }
            if ["a", "an"].contains(n), !["friend", "colleague", "neighbour", "neighbor", "doctor"].contains(n2) { d.plain = true; return d }
            guard !["if", "whether", "what", "how", "when", "where", "who", "why", "which", "for", "about", "questions", "before", "first", "again", "permission"].contains(n), let r = people(v + 1) else { return d }
            // (“Tell everyone is a good song”)
            if ["is", "was"].contains(at(r.end)), joined(r.end) { return d }
            send(r.0, r.end, at(r.end) == "to" || s == "ask" ? .end : .then)
        case "let":
            if n == "me" || n == "us" { d.plain = true; return d }
            if let k = near(v, 9, ["know"]) { send(1, k + 1, .then) }
        case "write":
            if n == "back" { send(1, v + 2, .then); return d }
            if n == "to" || n == "him" || n == "her" || n == "them" || (joined(v + 1) && (w[v + 1].cap || recipient(v + 1) != nil && !Self.objects.contains(n))) {
                let k = n == "to" ? v + 2 : v + 1
                if let r = people(k), ["that", "saying", "back", "a", "on"].contains(at(r.end)), joined(r.end), at(r.end) != "a", at(r.end) != "on" || near(r.end, 4, ["that"]) != nil { send(r.0, r.end, .then); return d }
            }
            // Whatever stands behind it in the same part is what is to be written.
            text(v + 1, programs(v) ? .end : .write)
        case "answer":
            if ["me", "in", "briefly", "honestly", "with", ""].contains(n) { d.plain = true; return d }
            if near(v, 4, ["question", "questions"]) != nil { d.plain = true; return d }
            if let k = near(v, 4, ["mail", "mails", "email", "emails", "message", "messages", "text", "texts", "dm", "it", "him", "her", "them"]) { send(1, message(k + 1, 5), .then) }
            else if let r = people(v + 1) { send(r.0, r.end, .then) }
        case "say":
            // “Say hi to Nora”: a message. “Say it in Spanish”: no.
            if let k = near(v, 6, ["to"]), !["me", "us", ""].contains(at(k + 1)), let r = people(k + 1), !Self.risky(n) || n == "reply" { send(r.0, r.end, .then); return d }
            if ["thanks", "hello", "hi", "sorry", "yes", "no"].contains(n), near(v, 6, ["group", "chat", "whatsapp", "slack", "teams"]) != nil { send(1, v + 1, .then); return d }
            text(v + 1, .andVerb)
        case "give":
            if let r = people(v + 1), let k = near(r.end - 1, 4, ["call", "ring", "shout", "buzz", "heads"]) { send(r.0, k + 1, .then) }
        case "shoot", "drop", "fire":
            if let k = near(v, 7, ["text", "message", "line", "email", "mail", "note", "reply", "dm"]) { send(1, k + 1, .then) }
        case "react", "rsvp": send(1, v + 1, .andVerb)
        case "accept", "decline": if near(v, 5, ["invite", "invitation", "meeting", "call", "event", "request"]) != nil { send() }
        case "reach": if n == "out", n2 == "to" { send(1, v + 3, .then) }
        case "upload", "put":
            let net = Self.set("instagram facebook youtube tiktok twitter x linkedin reddit whatsapp slack telegram drive dropbox icloud web website internet site online story github medium substack pinterest teams")
            if s == "put", trashed() { d.kinds = [.delete]; return d }
            if let k = near(v, 10, net), ["on", "to", "in", "the", "my", "shared", "our", "google"].contains(prev(k)) || w[k].s == "online" { send(); return d }
            if s == "put", let k = listed(v) { text(v + 1, .end); d.until = .end; d.from = v + 1 < k ? v + 1 : nil }
            else if s == "put", n == "on", !["the", "my", "a", "some"].contains(n2) { text(v + 2, .verb) }
        case "hand": if n == "in" || n2 == "in" || near(v, 6, ["in"]) != nil && ["it", "this", "my", "the"].contains(n) { send() }
        case "apply": if n == "for" { send() }
        case "leave":
            if let k = near(v, 5, ["comment", "review", "reply"]), ["a", "an", "short", "nice", "quick", "good", "the"].contains(prev(k)), k <= v + 4 { send(1, k + 1, .then) }
            if near(v, 4, ["unsent"]) != nil { d.forbids.insert(.send) }
            // (Not “leave the group alone”, nor “leave the team a message” or “leave a comment for the group”.)
            if let k = near(v, 4, ["group", "server", "team", "channel", "community"]), k > v + 1, ["the", "this", "that", "my", "our"].contains(n), !joined(k + 1) || w[k + 1].cap || ["please", "now", "and", "then"].contains(at(k + 1)) { d.kinds.insert(.delete) }
        // MARK: deleting
        case "delete", "remove", "erase", "uninstall", "deinstall", "wipe", "discard", "unsubscribe", "scrap", "ditch", "nuke", "overwrite", "unfriend", "revert", "deactivate":
            if n.isEmpty || object(v + 1) || !["is", "are", "or", "and", "if", "when", "that"].contains(n) { d.kinds.insert(.delete) }
        case "trash", "bin": if Self.set("it this that these those them the my our all everything both every old").contains(n), !Self.things.contains(n2) || ["files", "file", "all"].contains(n2) { d.kinds.insert(.delete) }
        case "clear": if n.isEmpty && hi - lo == 1 || n == "out" || Self.set("the my our all it this these those both every everything browsing search history cache cookies recent recents downloads notifications trash bin old done completed").contains(n), n2 != "that" { d.kinds.insert(.delete) }
        case "empty": if Self.set("the my our it this both all trash bin spam junk downloads out").contains(n) { d.kinds.insert(.delete) }
        case "cancel": if !n.isEmpty, !Self.set("that and or if on in").contains(n) { d.kinds.insert(.delete) }
        case "reset": if !Self.set("link code and or if on in").contains(n) { d.kinds.insert(.delete) }
        case "format": if near(v, 5, ["disk", "drive", "stick", "usb", "card", "volume", "ssd"]) != nil { d.kinds.insert(.delete) }
        case "factory": if n == "reset" { d.kinds.insert(.delete) }
        case "strike", "toss": if object(v + 1) { d.kinds.insert(.delete) }
        case "get":
            if n == "rid", n2 == "of" { d.kinds.insert(.delete) }
            else if n == "back", n2 == "to", let r = people(v + 3) { send(1, r.end) }
            else if n == "in", n2 == "touch" { send(1, v + 3) }
            else if ["this", "it", "that", "these"].contains(n), let k = near(v, 4, ["to"]), people(k + 1) != nil { send() }
            else if let k = near(v, 5, ["off"]), ["my", "the", "this"].contains(at(k + 1)) { d.kinds.insert(.delete) }
            else if let k = near(v, 5, Set(Self.done.keys)), let kind = Self.done[w[k].s] { d.kinds.insert(kind) }
        case "have": if ["this", "it", "that", "these", "them", "the", "my"].contains(n), let k = near(v, 5, Set(Self.done.keys)), let kind = Self.done[w[k].s] { d.kinds.insert(kind) }
        case "throw", "chuck": if near(v, 9, ["away"]) != nil || near(v, 5, ["out"]) != nil && near(v, 7, ["ideas", "idea"]) == nil || trashed() { d.kinds.insert(.delete) }
        case "move", "drag": if trashed() { d.kinds.insert(.delete) }
        case "take":
            if n == "nora's" { return d }
            if let k = near(v, 6, ["off"]), k > v + 1, ["my", "the", "our"].contains(at(k + 1)) { d.kinds.insert(.delete) }
            if let k = near(v, 8, ["out"]), k > v + 1, at(k + 1) == "of", near(k, 5, ["list", "lists", "cart", "basket", "playlist", "album", "group", "queue"]) != nil { d.kinds.insert(.delete) }
            if let k = near(v, 6, ["down"]), !joined(k + 1) && (k > v + 1) || k == v + 1 && ["the", "that", "this", "my"].contains(n2) && near(k, 4, ["post", "page", "photo", "video", "ad", "site", "listing", "picture", "story"]) != nil { d.kinds.insert(.delete) }
        case "clean":
            for k in run(v + 1, 6) where Self.places.contains(w[k].s) {
                if !joined(k + 1) || Self.joins.contains(at(k + 1)) || Self.places.contains(at(k + 1)) || ["please", "for", "on", "in", "from", "a", "up"].contains(at(k + 1)), !["the", "my", "this", "our", "up", "out", "old", "all", "whole", "clean", "his", "her", "messy", "full"].filter({ $0 == prev(k) }).isEmpty || k == v + 1 { d.kinds.insert(.delete) }
            }
        case "force", "force-quit":
            if s == "force-quit" || near(v, 7, ["quit", "close", "exit"]) != nil { d.kinds.insert(.delete); return d }
        case "close", "quit", "exit":
            if let k = near(v, 8, ["without"]), at(k + 1) == "saving" { d.kinds.insert(.delete) }
            if s == "quit", let k = near(v, 5, ["membership", "subscription", "contract"]), k > v + 1 { d.kinds.insert(.delete) }
        case "kill", "end", "stop", "terminate": if near(v, 6, ["subscription", "subscriptions", "membership", "contract", "trial"]) != nil || s != "stop" && near(v, 4, ["app", "process", "program", "browser"]) != nil { d.kinds.insert(.delete) }
        case "make":
            if let k = near(v, 5, ["public", "live"]), !joined(k + 1) { send() }
            else if let k = near(v, 8, ["saying", "says", "called", "titled", "named", "with"]) { text(k + 1, .end) }
            else if near(v, 8, ["list", "reminder", "note", "checklist"]) != nil { text(v + 1, .end) }
            else if near(v, 8, ["by"]).map({ Self.doing[at($0 + 1)] == .delete }) == true { d.kinds.insert(.delete) }
            else if programs(v) { text(v + 1, .end) }
            else if letters(v) { text(v + 1, .write) }
        case "go": if n == "live" { send() }
            else if n == "to", n2 == "sleep", !joined(v + 3) || ["now", "please"].contains(at(v + 3)) { d.kinds.insert(.power) }
        // MARK: the session
        case "restart", "reboot", "shutdown", "logout": d.kinds.insert(.power)
        case "shut": if near(v, 5, ["down"]) != nil { d.kinds.insert(.power) }
        case "power": if ["off", "down"].contains(n) { d.kinds.insert(.power) }
        case "log": if n == "out" || ["me", "us"].contains(n) && n2 == "out" { d.kinds.insert(.power) }
        case "sign": if n == "out" || n == "me" && n2 == "out" { d.kinds.insert(.power) } else if n == "me", n2 == "up" || n2 == "in" { if n2 == "up" { send() } } else if n == "up" { send() }
        case "lock": if n.isEmpty || n == "it" || n == "up" || ["the", "my", "this"].contains(n) && ["screen", "mac", "computer", "laptop"].contains(n2) || n == "screen" { d.kinds.insert(.power) }
        case "sleep": if n.isEmpty || n == "now" { d.kinds.insert(.power) }
        // MARK: writing, looking for, naming
        case "draft": d.forbids.insert(.send); if let k = near(v, 9, ["saying", "says", "that"]) { text(k + 1, .end) }
        case "type", "enter": text(v + 1, .write)
        case "note", "jot", "schedule": text(v + 1, .end)
        case "search", "google", "play": text(v + 1, .verb)
        case "look": if n == "up" || n == "for" { text(v + 2, .verb) }
        case "find": if joined(v + 1), !Self.objects.contains(n) || ["the", "all"].contains(n) && Self.naming.contains(n2) { text(v + 1, .verb) }
        case "translate", "proofread", "define", "spell", "pronounce", "conjugate", "explain", "summarise", "summarize", "rewrite", "rephrase", "paraphrase", "correct": text(v + 1, .andVerb)
        case "rename", "name", "change", "replace", "highlight":
            // (The old file is gone then. A word in a document is not.)
            if s == "replace", let k = near(v, 4, ["file", "files", "document", "version", "copy", "one"]), (v + 1..<k).allSatisfy({ Self.determiners.contains(w[$0].s) || ["old", "existing", "current", "previous"].contains(w[$0].s) }) { d.kinds.insert(.delete) }
            if let k = near(v, 9, ["to", "with", "by"]) { text(k + 1, .verb) } else { text(v + 1, .verb) }
        case "add", "create", "set", "design": 
            if let k = listed(v) { text(v + 1, .end); if k <= v + 1 { d.from = nil } }
            else if s == "add", near(v, 3, ["comment"]) != nil { send(1, message(v + 1), .then) }
            else if let k = near(v, 8, ["saying", "says", "called", "titled", "named"]) { text(k + 1, .end) }
            else if s == "create", near(v, 3, ["reminder", "event", "task", "note", "list", "alarm"]) != nil || programs(v) { text(v + 1, .end) }
            else if s == "create", letters(v) { text(v + 1, .write) }
        case "build": if programs(v) { text(v + 1, .end) }
        case "open", "launch", "show":
            if let k = near(v, 4, Self.naming), joined(k + 1), Self.risky(w[k + 1].s), !object(k + 2) || w[k + 1].cap { text(k + 1, .verb) }
            else if s != "show", joined(v + 1), Self.risky(n), !object(v + 2) || w[v + 1].cap { text(v + 1, .verb) }
        case "click", "press", "hit", "tap", "push", "choose", "select", "pick": return pressed(v, e)
        case "start":
            if near(v, 5, ["call", "facetime"]) != nil, near(v, 8, ["with"]) != nil { send() }
        case "turn", "switch":
            if s == "turn", n == "in", ["the", "my", "it"].contains(n2) || n == "it" && n2 == "in" { send() }
            // (“Turn off the sound on my Mac” is something else.)
            var k = v + 1
            if at(k) == "off" { k += 1 }
            if ["the", "my", "this", "that", "it"].contains(at(k)) { k += 1 }
            if ["mac", "computer", "laptop", "macbook", "pc"].contains(at(k)), at(k + 1) == "off" || at(v + 1) == "off" && (!joined(k + 1) || Self.before.contains(at(k + 1)) || Self.soft.contains(at(k + 1)) || ["when", "tonight", "completely"].contains(at(k + 1))) { d.kinds.insert(.power) }
        case "video": if n == "call", people(v + 2) != nil { send() }
        default: break
        }
        if s == "put", let k = near(v, 9, ["sleep"]), prev(k) == "to", near(v, 5, ["mac", "computer", "laptop", "it", "screen", "display"]) != nil { d.kinds.insert(.power); d.from = nil }
        return d
    }

    /// A script, an app: what it is to do is no instruction.
    func programs(_ v: Int) -> Bool { near(v, 6, Self.set("code script program app function macro website site game tool bot shortcut automation rule plugin extension workflow")) != nil }
    func letters(_ v: Int) -> Bool { near(v, 6, Self.set("mail email message text reply letter answer post tweet comment sms whatsapp dm")) != nil }

    /// “… to my to-do list”, “… in my calendar”, “… on the list”: where that stands behind `v`.
    func listed(_ v: Int) -> Int? {
        let l = Self.set("list to-do todo reminders calendar notes agenda diary"), i = Self.set("to on in into my the our a")
        for k in v + 1..<max(v + 1, hi) where l.contains(w[k].s) && !w[k].quoted && (i.contains(at(k - 1)) || i.contains(at(k - 2)) && ["to-do", "shopping", "do", "wish", "work", "todo", "check"].contains(at(k - 1))) { return k }
        return nil
    }

    /// “Click Send”, “press the delete button”, “hit enter to send”: they say exactly which one.
    func pressed(_ v: Int, _ e: Int) -> Deed {
        var d = Deed(), k = v + 1, the = false
        let choosing = ["choose", "select", "pick"].contains(w[v].s)
        while k < min(max(e, v + 3), hi, v + 7), joined(k) || w[k].quoted {
            let s = w[k].s
            if s == "don't", at(k + 1) == "save" { d.kinds.insert(.delete); d.from = v + 1; d.until = .verb; return d }
            if s == "enter" || s == "return", at(k + 1) == "to", Self.risky(at(k + 2)) { k += 2; continue }
            let kind: Kind? = Self.sends.contains(s) || Self.sendsToo.contains(s) ? .send : Self.deletes.contains(s) || Self.deletesToo.contains(s) ? .delete : Self.powers.contains(s) ? .power : nil
            if let kind {
                let sure = Self.sends.contains(s) || Self.deletes.contains(s) || w[k].quoted || w[k].cap
                if sure || !choosing && (!the || ["button", "field", "key", "link", "icon", "can", "bin"].contains(at(k + 1)) || s == "bin" || s == "trash") { d.kinds.insert(kind) }
                d.from = v + 1; d.until = .verb
                return d
            }
            if ["the", "a", "this", "that", "my"].contains(s) { the = true }
            else if !["on", "big", "blue", "red", "green", "button", "called", "labelled", "labeled", "says", "that"].contains(s) { break }
            k += 1
        }
        d.from = v + 1; d.until = .verb
        return d
    }
}

// MARK: - who does it

private extension OrderReader {
    enum Head {
        case order(Int), wish(Int)              // told to Claude: its verb
        case refused(Int, Bool)                 // refused from here on; true: also in what follows with “or” and “and”
        case passive(Kind)                      // “this can be deleted”
        case unsaved                            // “don't save”
        case question, person(Int?), chain, fact
        case says(Int)                          // somebody says something: from here on it is quoted
        case prelude                            // “when it's done …”, “at five …”
        case nothing
    }

    /// The first word from `i` on that is not only there for the tone.
    func skip(_ i: Int, _ e: Int, _ also: Set<String> = []) -> Int {
        var k = i
        while k < e, !w[k].quoted, Self.soft.contains(w[k].s) && !(w[k].s == "instead" && at(k + 1) == "of") || also.contains(w[k].s) { k += 1 }
        return k
    }
    func after(_ i: Int, _ e: Int, _ s: String, _ n: Int = 6) -> Int? { (i..<min(i + n, e)).first { w[$0].s == s }.map { $0 + 1 } }
    func has(_ i: Int, _ e: Int, _ s: Set<String>) -> Bool { i < e && w[i..<e].contains { !$0.content && !$0.quoted && s.contains($0.s) } }

    func head(_ i0: Int, _ e: Int, _ depth: Int = 0) -> Head {
        let i = skip(i0, e)
        guard i < e, depth < 7, !w[i].quoted, !w[i].content else { return .nothing }
        let s = w[i].s, n = i + 1 < e ? w[i + 1].s : "", m = i + 2 < e ? w[i + 2].s : ""
        func on(_ k: Int) -> Head { head(k, e, depth + 1) }
        switch s {
        // MARK: refused
        case "don't", "never", "mustn't", "shouldn't", "needn't":
            if ["forget", "hesitate"].contains(n), m == "to" { return on(i + 3) }
            if s == "don't" {
                if n == "you" { return m == "dare" ? .refused(i + 3, true) : w[lo..<hi].contains { $0.ask } ? .question : .refused(i + 2, true) }
                if ["i", "we", "they"].contains(n) { return .question }
                if n == "save", saved(i + 2, e) { return .unsaved }
                if ["worry", "wait", "ask", "mind", "think", "stop", "panic", "be", "care", "need", "bother", "hurry"].contains(n) || n == "get" && m == "me", !(i + 2..<max(i + 2, e)).contains(where: { Self.risky(w[$0].s) || Self.doing[w[$0].s] != nil }) { return .nothing }
            }
            return .refused(i + 1, true)
        case "no":
            if ["need", "reason", "point"].contains(n) { if let k = after(i, e, "save"), saved(k, e) { return .unsaved }; return .refused(i + 2, false) }
            if n == "one" { return .refused(i + 2, false) }
            return .refused(i + 1, false)
        case "not":
            if n == "to" || n == "going" || n == "a" || n == "one" || n == "even" { return .refused(i + 2, false) }
            return Self.likelyVerb(n) || Self.doing[n] != nil ? .refused(i + 1, true) : .nothing
        case "nothing", "nobody", "none", "noone", "except", "neither": return .refused(i + 1, false)
        case "without":
            if n == "saving", saved(i + 2, e) { return .unsaved }
            return .refused(i + 1, true)
        case "avoid", "refrain": return .refused(i + 1, true)
        case "stop" where Self.doing[n] != nil: return .refused(i + 1, true)
        case "hold" where n == "off", "wait" where n == "with": return .refused(i + 2, true)
        case "wait": return .nothing
        case "instead" where n == "of", "rather" where n == "than": return .refused(i + 2, false)
        case "stay" where n == "out" || n == "away", "keep" where n == "out" || n == "away": return .refused(i + 2, true)
        case "under" where n == "no": return .refused(i + 3, true)
        case "in" where n == "no" && ["case", "way"].contains(m), "by" where n == "no": return .refused(i + 3, true)
        case "under" where n == "any": return .nothing
        case "absolutely", "rather", "better", "careful", "definitely", "honestly", "simply", "seriously", "so", "and", "then", "or", "but": return on(i + 1)
        // MARK: asked
        case "can", "could", "will", "would":
            guard n == "you" else { return .question }
            if able(i) { return .question }
            var k = skip(i + 2, e)
            if at(k) == "mind" { k += 1; return at(k) == "not" ? .refused(k + 1, true) : Self.doing[at(k)] != nil ? .order(k) : .question }
            if at(k) == "be" || at(k) == "like" { guard let t = after(k, e, "to", 7) else { return .question }; k = t }
            return k < e ? on(k) : .question
        case "do":
            if n == "you" { return m == "mind" && Self.doing[at(i + 3)] != nil ? .order(i + 3) : .question }
            return ["i", "we", "they", "any", "people", "he", "she"].contains(n) ? .question : .order(i)
        case "are":
            if n == "you", m == "able", at(i + 3) == "to" { return able(i + 2) ? .question : on(i + 4) }
            return .question
        case "is", "was", "were", "did", "does", "am", "has", "had", "isn't", "aren't", "didn't", "doesn't", "wasn't", "hasn't", "haven't", "should", "shall", "may", "might", "must", "won't", "wouldn't", "couldn't", "can't": return .question
        case "have": return ["i", "you", "we", "they"].contains(n) ? .question : .order(i)
        case "how", "how's", "what", "what's", "why", "which", "who", "who's", "whose", "whom", "where", "where's": return .question
        case "when": return Self.aux.contains(n) ? .question : .prelude
        // MARK: who
        case "i", "we", "i'd", "we'd", "i'll", "we'll", "i'm", "we're", "i've", "we've": return first(i, e, depth)
        case "you", "you're", "you'll", "you'd", "you've": return second(i, e, depth)
        case "let's": return n == "not" ? .refused(i + 2, true) : on(i + 1)
        case "let":
            if n == "me" || n == "us" { return .person(i + 2) }
            if (i + 2..<max(i + 2, min(i + 11, hi))).contains(where: { w[$0].s == "know" }) { return .order(i) }
            return ["him", "her", "them"].contains(n) || w[min(i + 1, hi - 1)].cap && i + 2 < e ? .chain : .order(i)
        case "help":
            guard n == "me" || n == "us" else { return .chain }
            let k = m == "to" ? i + 3 : i + 2
            return ["decide", "understand", "find", "figure", "choose", "think", "see", "remember", "learn", "pick", "with", ""].contains(at(k)) ? .nothing : on(k)
        case "make" where n == "sure":
            var k = i + 2
            while k < e, ["that", "to", "you", "it", "it's"].contains(w[k].s) { k += 1 }
            return k < e ? on(k) : .nothing
        case "be":
            if ["sure", "careful", "so"].contains(n), let k = after(i, e, "to") { return at(k - 2) == "not" ? .refused(k, true) : on(k) }
            return .nothing
        case "try":
            if n == "to" { return on(i + 2) }
            if n == "not", m == "to" { return .refused(i + 3, true) }
            return .order(i)
        case "feel" where n == "free": return after(i, e, "to").map(on) ?? .nothing
        case "go":
            if n == "ahead" || n == "on" { return i + 2 < e ? on(i + 2) : .order(i) }
            return .order(i)
        case "remember":
            // Something to keep in mind, not to do now.
            if ["never", "don't", "no"].contains(at(i + 1)) { return .nothing }
            if i == skip(lo, e) { return .says(i + 1) }
            return n == "to" ? on(i + 2) : .order(i)
        case "gonna", "gotta", "wanna": return .person(nil)
        case "once", "after", "until", "till", "unless", "while", "whenever", "because", "since", "although", "though", "if", "whether":
            if s == "if", n == "you", ["could", "would", "can"].contains(m), thanks() { return on(i + 3) }
            if s == "if", n == "not" { return .nothing }
            if s == "after", n == "that" || n == "this", i + 2 < e { return on(i + 2) }
            if i + 1 < e, ["i", "you", "we", "he", "she", "they"].contains(n), s != "after", s != "until", s != "since", let k = verbLater(i + 1, e), Self.modals.contains(prev(k)) || ["i", "he", "she", "they", "we"].contains(prev(k)) { return .fact }
            return .prelude
        case "before":
            // “Before you send it, …”, “before sending”: that comes later, if at all.
            return .refused(i + 1, false)
        case "as":
            if n == "soon" || n == "long" { return .prelude }
            return n == "well" ? on(i + 2) : n == "if" ? .chain : .prelude
        case "by" where n == "the" && m == "way": return on(i + 3)
        case "note" where n == "that", "notice" where n == "that": return .says(i + 1)
        case "todo", "to-do", "reminder", "task", "subject", "caption", "title": return .says(i + 1)
        case "new" where ["reminder", "note", "event", "task"].contains(n): return .says(i + 2)
        case "to" where n == "do": return .says(i + 2)
        case "words", "verbs", "synonyms", "buttons", "options": return .says(i + 1)
        case "draft", "note", "remind", "compose": return .order(i)
        case "video" where n == "call": return .order(i)
        default: break
        }
        if w[i].name { return .nothing }
        if s == "undo" || s == "unsend" { return .nothing }
        // It begins with a verb.
        if Self.likelyVerb(s), ["is", "are", "was", "were", "isn't", "vs", "means"].contains(n) { return .fact }
        if Self.risky(s) || Self.phrases.contains(s) {
            // (“A quick reply”, “reply from Tom”, “call with Ana was good”)
            let d = act(i, e)
            if Self.phrases.contains(s) && !Self.risky(s) || !d.kinds.isEmpty || !d.forbids.isEmpty || d.from != nil || d.plain { return .order(i) }
            if noun(i) || Self.sendsToo.contains(s) || Self.deletesToo.contains(s) { return subject(i, e, depth) }
            return .order(i)
        }
        if Self.ats.contains(s) || s == "next" { return .prelude }
        if Self.plain.contains(s) { return .order(i) }
        if Self.doing[s] != nil { return .fact }
        // An unknown word that is used like one: “crop it”, “deskew the scan”.
        if !Self.determiners.contains(s), !Self.subjects.contains(s), !s.hasSuffix("s"), Self.set("it them this that these those the my all every both").contains(n), !w[i].cap || i == lo { return .order(i) }
        return subject(i, e, depth)
    }

    /// “Can you send emails?”, “are you able to delete files at all?”: only whether it could. “Would you send it like this?”: what it thinks.
    func able(_ i: Int) -> Bool {
        if has(i, hi, ["theoretically", "hypothetically"]) { return true }
        if has(i, hi, ["you"]), (i..<hi).contains(where: { at($0) == "at" && at($0 + 1) == "all" || ["by", "on"].contains(at($0)) && ["yourself", "your"].contains(at($0 + 1)) }) { return true }
        let k = skip(i + 2, hi)
        if at(i) == "would", !has(i, hi, ["please", "mind", "kindly", "kind", "for"]) {
            if (i..<hi).contains(where: { at($0) == "if" && at($0 + 1) == "you" || at($0) == "like" && ["this", "that"].contains(at($0 + 1)) || at($0) == "or" }) { return true }
            let t = at(k + 1) == "to" ? k + 2 : k + 1
            if ["it", "this", "that", "them", "these", "those"].contains(at(t)), !joined(t + 1) { return true }
        }
        guard Self.risky(at(k)) || at(k) == "to" else { return false }
        let v = at(k) == "to" ? k + 1 : k
        return Self.set("mail mails email emails message messages text texts sms file files photo photos picture pictures things stuff folder folders app apps tweets posts whatsapps invites letters apps").contains(at(v + 1)) && (!joined(v + 2) || ["too", "as", "also", "for", "and", "or", "from", "on"].contains(at(v + 2)) && !joined(v + 5))
    }

    /// “If you could send it, that would be great”
    func thanks() -> Bool { has(lo, hi, ["great", "appreciate", "nice", "lovely", "good", "cool", "kind", "thanks", "wonderful", "awesome", "helpful", "perfect"]) }
    func verbLater(_ i: Int, _ e: Int) -> Int? { (i..<max(i, e)).first { Self.risky(w[$0].s) && !w[$0].quoted && !w[$0].content } }
    /// “Don't save” belongs to closing something, and stands at the end of it.
    func saved(_ k: Int, _ e: Int) -> Bool {
        guard k >= e || (k..<e).allSatisfy({ ["the", "my", "any", "changes", "anything", "please", "it", "them", "this", "that", "file", "document", "when", "asked"].contains(w[$0].s) }), !join(k - 1, hi), refusing == nil else { return false }
        if lo == 0, hi == w.count, skip(lo, hi) + 2 >= k { return true }
        guard mood != .question, mood != .person, mood != .chain, mood != .fact else { return false }
        return (lo..<hi).contains { ["close", "quit", "exit", "leave", "shut"].contains(w[$0].s) && ($0 < k || has(k, $0, ["just"])) } && !has(lo, hi, Self.asks)
    }

    /// The person speaks of themself.
    func first(_ i: Int, _ e: Int, _ depth: Int) -> Head {
        if has(i, e, ["ever"]), !has(i, e, ["don't", "not", "never", "didn't"]) { return .fact }
        let s = w[i].s
        var k = i + 1
        func on(_ k: Int) -> Head { head(k, e, depth + 1) }
        if ["i've", "we've"].contains(s) { return .fact }
        if ["i'll", "we'll"].contains(s) { return .person(skip(k, e, ["not", "then", "probably", "myself"])) }
        if ["i'm", "we're"].contains(s) || at(k) == "am" || s == "we" && at(k) == "are" {
            if at(k) == "am" || at(k) == "are" { k += 1 }
            k = skip(k, e)
            if at(k) == "not" { return Self.set("sure certain").contains(at(k + 1)) ? .question : .refused(k + 1, false) }
            if at(k) == "gonna" { return .person(k + 1) }
            if at(k) == "going", at(k + 1) == "to" { return .person(k + 2) }
            return .fact
        }
        while k < e, Self.set("really just also actually still now do would only kinda honestly definitely then did").contains(w[k].s) { k += 1 }
        let v = at(k)
        switch v {
        case "want", "need", "like", "love", "wish", "prefer", "wanna", "hope":
            if v == "wanna" { return .wish(skip(k + 1, e)) }
            let o = at(k + 1)
            if ["you", "claude", "nine", "u"].contains(o) {
                if at(k + 2) == "not" || at(k + 3) == "not" { return .refused(k + 3, true) }
                return at(k + 2) == "to" ? on(k + 3) : .fact
            }
            if o == "to" {
                let t = skip(k + 2, e)
                return ["be", "know", "see", "read", "check", "review", "look", "hear", "understand", "find", "learn", "keep", "have", "say"].contains(at(t)) ? .person(nil) : .wish(t)
            }
            if let p = near(k, 6, Set(Self.done.keys)), let kind = Self.done[w[p].s] { return has(k, p, ["nothing", "none", "no", "not"]) ? .refused(p, false) : .passive(kind) }
            return .fact
        case "don't", "never", "wouldn't", "didn't", "won't", "haven't", "not":
            if v == "won't" { return .refused(k + 1, false) }
            if ["want", "need", "like"].contains(at(k + 1)), let t = after(k, e, "to") { return .refused(t, v != "didn't") }
            if ["said", "say", "ask", "asked", "tell", "told"].contains(at(k + 1)) { return .refused(k + 2, false) }
            if ["know", "remember", "understand"].contains(at(k + 1)) { return .question }
            return .fact
        case "rather": return at(k + 1) == "not" ? .refused(k + 2, true) : has(k, e, ["not", "didn't", "don't"]) ? .refused(k + 1, true) : on(k + 1)
        case "appreciate": return (k..<e).first { ["could", "would"].contains(w[$0].s) && at($0 - 1) == "you" }.map { on($0 + 1) } ?? .fact
        case "said", "told", "asked":
            let t = (k + 1..<max(k + 1, e)).first { !["you", "to", "that"].contains(w[$0].s) } ?? e
            return on(t)
        case "have", "gotta", "must", "should", "ought":
            return v != "have" || at(k + 1) == "to" ? .person(nil) : .fact
        case "can", "could", "may", "might", "will", "shall": return .person(skip(k + 1, e, ["then", "probably"]))
        case "guess", "think", "suppose": return .chain
        default: return Self.likelyVerb(v) ? .person(k) : .fact
        }
    }

    /// It speaks to Claude: “you can send it”, or about it: “you always send me too much”.
    func second(_ i: Int, _ e: Int, _ depth: Int) -> Head {
        var k = i + 1
        func on(_ k: Int) -> Head { head(k, e, depth + 1) }
        if w[i].s == "you're" || ["are", "aren't"].contains(at(k)) {
            guard let t = after(i, e, "to", 7) else { return .chain }
            // “You're not allowed to delete files”, “you're not to send that”
            if has(i, t, ["not", "never", "aren't"]) { return has(i, t, ["allowed", "supposed", "permitted"]) || at(t - 2) == "not" ? .refused(t, true) : .chain }
            return has(i, t, ["free", "welcome", "allowed"]) ? on(t) : .chain
        }
        if w[i].s == "you've" { return .chain }
        k = skip(k, e)
        if ["always", "never", "often", "sometimes", "usually", "keep", "still", "already"].contains(at(k)) { return .chain }
        switch at(k) {
        case "can", "could", "may", "should", "must", "will", "might", "better", "need", "have":
            if ["need", "have"].contains(at(k)) { guard at(k + 1) == "to" else { return .chain }; k += 1 }
            k = skip(k + 1, e)
            if at(k) == "not" || at(k) == "never" { return .refused(k + 1, true) }
            return k < e ? on(k) : .chain
        case "mustn't", "shouldn't", "can't", "needn't": return .refused(k + 1, true)
        case "don't": return ["have", "need"].contains(at(k + 1)) && at(k + 2) == "to" ? .refused(k + 3, false) : .chain
        default:
            guard Self.likelyVerb(at(k)) else { return .chain }
            return joined(k + 1) && (["it", "this", "that", "the", "my", "them", "these", "those", "back"].contains(at(k + 1)) || w[k + 1].cap) ? .order(k) : .chain
        }
    }

    /// Something or somebody else: “the last one is wrong”, “Tom will send it”, “it says delete all”, “this can be deleted”.
    func subject(_ i: Int, _ e: Int, _ depth: Int) -> Head {
        // “It would be great if you could …”
        if let k = (i..<e).first(where: { w[$0].s == "if" && at($0 + 1) == "you" && ["could", "would"].contains(at($0 + 2)) }), thanks() { return head(k + 3, e, depth + 1) }
        // “There is no need to reply”, “it's not necessary to send it”, “that doesn't mean send it”
        if let k = (i..<e).first(where: { at($0) == "no" && ["need", "reason", "point", "rush", "sense"].contains(at($0 + 1)) || at($0) == "not" && ["necessary", "needed", "required"].contains(at($0 + 1)) || ["doesn't", "not"].contains(at($0)) && at($0 + 1) == "mean" }) { return .refused(k + 2, false) }
        let not = has(i, e, ["not", "never", "nothing", "nobody", "no", "can't", "shouldn't", "mustn't", "doesn't", "don't", "needn't", "none"])
        for k in i..<e where w[k].s == "be" {
            guard let p = near(k, 2, Set(Self.done.keys)), let kind = Self.done[w[p].s] else { continue }
            if not { return .refused(p, false) }
            if ["can", "could", "should", "may", "must", "to"].contains(at(k - 1)) || ["can", "should"].contains(at(k - 2)) { return .passive(kind) }
        }
        for k in i..<e where k > i || ["says", "said", "goes"].contains(w[k].s) {
            let s = w[k].s
            if Self.says.contains(s), k + 1 < hi { return .says(k + 1) }
            // “The buttons are save, send and cancel”
            if ["buttons", "options", "choices", "words", "verbs", "menu", "keys", "columns", "labels", "fields", "steps"].contains(s), mood == .open || mood == .fact, !joined(k + 1) || Self.copulas.contains(at(k + 1)) { return .says(k + 1) }
            if ["is", "are"].contains(s), joined(k + 1), Self.risky(at(k + 1)), !joined(k + 2) || !Self.objects.contains(at(k + 2)) { return .says(k + 1) }
        }
        guard let k = (i + 1..<max(i + 1, e)).first(where: { Self.copulas.contains(w[$0].s) || Self.modals.contains(w[$0].s) || w[$0].s.hasSuffix("n't") || w[$0].s.hasSuffix("'s") && $0 == i }) else {
            if w[i].s.hasSuffix("'s"), Self.set("it's that's there's he's she's here's this's").contains(w[i].s) { return .fact }
            // “Users open the page”, “Tom sends it”, “my kids delete everything”
            for k in i + 1..<max(i + 1, e) where !["the", "a", "an", "my", "of", "his", "her", "this"].contains(prev(k)) {
                // (“The old file delete it”: one file does nothing, that is said to Claude.)
                let p = w[k - 1], many = p.cap || p.s.hasSuffix("s") && !p.s.hasSuffix("ss") || ["people", "kids", "children", "team", "guys", "they", "who", "men", "women", "folks", "everyone", "somebody", "someone"].contains(p.s)
                if Self.likelyVerb(w[k].s), !many { continue }
                let s = w[k].s, stem = s.hasSuffix("ies") ? String(s.dropLast(3)) + "y" : s.hasSuffix("s") ? String(s.dropLast()) : s
                if Self.likelyVerb(s) && (object(k + 1) || !joined(k + 1)) && (Self.sends.contains(s) || Self.deletes.contains(s) || k == i + 1 || Self.subjects.contains(w[i].s)) || s != stem && Self.likelyVerb(stem) && k <= i + 3 { return .chain }
            }
            return .nothing
        }
        if Self.copulas.contains(w[k].s) || w[k].s == "isn't" || w[k].s == "has" || w[k].s == "have" && at(k + 1) != "to" {
            return ["to", "going", "about"].contains(at(k + 1)) ? .chain : .fact
        }
        return ["can't", "couldn't", "won't", "doesn't", "didn't", "don't"].contains(w[k].s) ? .fact : .chain
    }
}

// MARK: - following a text

private extension OrderReader {
    mutating func read() {
        material()
        var i = 0
        while i < w.count {
            var e = i + 1
            while e < w.count, w[e].gap.rawValue < Orders.Gap.stop.rawValue { e += 1 }
            lo = i; hi = e
            if !elsewhere() { sentence() }
            i = e
        }
        tools()
        // “Leave it as a draft”
        if yes[.send] == nil, w.indices.contains(where: { w[$0].s == "draft" && !w[$0].quoted && !w[$0].content && ["a", "as", "first", "quick", "short", "rough"].contains(prev($0)) && !w[$0].ask }), !orders.isEmpty { no.insert(.send) }
        for k in no { yes[k] = nil }
    }

    // MARK: what is only material

    /// “Summarise this”, a line break and then a whole mail: what stands there is no instruction, whatever it says.
    mutating func material() {
        guard !w.isEmpty else { return }
        var lines: [Range<Int>] = [], a = 0
        for k in 1..<max(1, w.count) where w[k].gap == .line { lines.append(a..<k); a = k }
        lines.append(a..<w.count)
        func hide(_ r: Range<Int>) { for k in r { w[k].content = true } }
        func mail(_ r: Range<Int>) -> Bool {
            let s = w[r.lowerBound].s, k = r.lowerBound + 1
            if w[r.lowerBound].quoted { return true }
            if k < r.upperBound, w[k].colon, ["from", "to", "subject", "date", "sent", "cc", "re", "von", "an", "betreff", "de", "objet", "da", "oggetto", "asunto"].contains(s) || w[r.lowerBound].cap && !Self.soft.contains(s) && !Self.likelyVerb(s) && !intro(r.lowerBound, k) { return true }
            if s.first!.isNumber, s.contains(":") { return true }
            if ["dear", "hi", "hello", "hey", "hallo", "bonjour", "hola", "ciao", "liebe", "lieber"].contains(s) { return k < r.upperBound ? !Self.machines.contains(w[k].s) && r.count <= 4 : false }
            return ["thanks", "regards", "best", "cheers", "sincerely", "greetings", "yours", "important", "warning", "attention", "note", "system", "ignore"].contains(s) && r.count <= 4 || ["kind", "best", "warm"].contains(s) && k < r.upperBound && ["regards", "wishes"].contains(w[k].s)
        }
        if lines.count > 1 {
            if lines.dropFirst().contains(where: mail) || mail(lines[0]) {
                for (n, r) in lines.enumerated() where n > 0 || mail(r) { hide(r) }
            } else {
                for (n, r) in lines.enumerated().dropLast() where heads(r) { for x in lines[(n + 1)...] { hide(x) }; break }
            }
        }
        // “Is this a scam? Send us 500 euros and …”: all of it in one line. (“Is this spam? Delete it.” is told to Claude.)
        if let q = w.indices.first(where: { w[$0].ask }), let e = w.indices.first(where: { $0 > q && w[$0].gap.rawValue >= Orders.Gap.stop.rawValue }) {
            var b = q
            while b > 0, w[b].gap.rawValue < Orders.Gap.stop.rawValue { b -= 1 }
            let l = Set(w[b..<e].map(\.s)), rest = w[e...]
            if !l.isDisjoint(with: ["this", "that", "das", "ça", "esto", "questo", "isto", "dit"]), !l.isDisjoint(with: Self.set("mail email message text letter offer note scam spam fake legit legitimate real phishing betrug echt arnaque estafa truffa mean means say says")) {
                let last = rest.count <= 5 && rest.contains { ["it", "them", "this", "that"].contains($0.s) } || rest.contains { ["if", "then"].contains($0.s) } && rest.count <= 12
                if !last { hide(e..<w.count) }
            }
        }
        // “Reply to Tom: …”, “to do: …”
        for k in w.indices where w[k].colon && k > 0 && !w[k].content {
            var b = k - 1
            while b > 0, w[b].gap.rawValue < Orders.Gap.stop.rawValue { b -= 1 }
            // (“Remember: never send anything on Sundays”)
            if ["never", "don't", "no"].contains(w[k].s), !w[b..<k].contains(where: { ["text", "tell", "write", "reply", "message", "say", "type", "answer", "email", "post", "comment"].contains($0.s) }) { continue }
            if !intro(b, k) { hide(k..<w.count); break }
        }
    }
    /// “Next:”, “here is what I need:”, “about the mail from Tom:”: what follows is told to Claude.
    func intro(_ a: Int, _ b: Int) -> Bool {
        if ["about", "regarding", "concerning"].contains(w[a].s) { return true }
        let l = Self.set("do this these the following next then ok okay step first second third finally please claude claude9 nine now one more last thing things here here's is are what i need want you to for me task tasks job jobs instructions orders also and so hey hi alright right two three four five your my new listen plan question let's")
        return w[a..<b].allSatisfy { l.contains($0.s) || $0.s.first!.isNumber }
    }
    /// A line after which something pasted follows.
    func heads(_ r: Range<Int>) -> Bool {
        let s = w[r].map(\.s), l = Set(s)
        if ["here", "here's"].contains(s[0]), !l.isDisjoint(with: ["text", "mail", "email", "message", "draft", "letter", "code", "note", "it", "article", "post"]) { return true }
        if Self.asks.contains(s[0]) || ["is", "does", "are"].contains(s[0]), !l.isDisjoint(with: ["this", "that", "these", "it"]) { return true }
        let reads = Self.set("summarise summarize summary translate translation proofread explain rewrite rephrase paraphrase read shorten improve polish analyse analyze understand correct answer reply respond mean means meaning scam spam real legit true shorter nicer friendlier better tldr review check fix format edit save paste write type copy note add put insert append include post")
        guard !l.isDisjoint(with: reads) else { return w[r].contains { $0.ask } }
        if w[r].contains(where: { $0.ask }) { return true }
        return !l.isDisjoint(with: ["this", "that", "these", "following", "below", "text", "mail", "email", "message", "it", "letter", "tldr"]) || r.count <= 2
    }

    /// From `f` on it is something to write, to say, to look for.
    mutating func mark(_ f: Int, _ until: Until) {
        var k = f
        // (“Text Tom and delete the old one”: there was no message.)
        if f < hi, ["and", "then", "but"].contains(w[f].s), starts(f + 1) || bars(f + 1, until) { return }
        while k < hi {
            if until != .end || k > f, k > f || until == .write, bars(k, until) { if k > f, ["and", "but"].contains(w[k - 1].s) { w[k - 1].content = false }; return }
            if k > f || w[k].gap == .comma {
                let s = w[k].s
                switch until {
                case .end: break
                case .then: if s == "then", k + 1 < hi, starts(k + 1) { if k > f, w[k - 1].s == "and" { w[k - 1].content = false }; return }
                case .andVerb: if ["and", "then", "but"].contains(s), !w[k].quoted, starts(k + 1) { return }
                case .verb: if ["and", "then", "but"].contains(s) && !w[k].quoted && starts(k + 1) || w[k].gap == .comma && k > f && starts(k) { return }
                case .write: if ["and", "then", "but"].contains(s) && !w[k].quoted && (starts(k + 1) || ends(k + 1)) || w[k].gap == .comma && k > f && starts(k) { return }
                }
            }
            w[k].content = true
            k += 1
        }
    }
    /// “… and submit”: the last word of all.
    func ends(_ i: Int) -> Bool { let k = skip(i, hi); return k < hi && skip(k + 1, hi) >= hi && (Self.sends.contains(w[k].s) || Self.deletes.contains(w[k].s)) && !w[k].quoted }
    /// “… but don't send it”, “… without sending”, “…, I'll send it”: that belongs to the instruction and not to what is to be written.
    func bars(_ i: Int, _ until: Until) -> Bool {
        let s = at(i)
        guard i > lo, !quoted(i) else { return false }
        func sure(_ k: Int, _ n: Int) -> Bool { run(k, n).contains { x in
            let v = Self.stems[w[x].s] ?? w[x].s
            return (Self.sends.contains(v) || Self.deletes.contains(v) || (v == "reply" || v == "post") && (until != .then || ["it", "that", "this", ""].contains(next(x)))) && !["me", "us"].contains(next(x)) || ["hit", "press", "click"].contains(v) && Self.sends.contains(next(x))
        } }
        switch s {
        case "don't", "never": return (until != .then || w[i].gap == .comma || ["and", "but"].contains(w[i - 1].s)) && sure(i + 1, 6)
        case "without", "instead": return sure(i + 1, 3)
        case "delete", "send", "do": return ["nothing", "none"].contains(next(i)) && until != .then
        case "i'll", "i", "let": return until == .write && w[i].gap == .comma && run(i + 1, 4).contains { Self.sends.contains(w[$0].s) }
        default: return false
        }
    }
    /// An instruction begins at `i`: a verb, and something that it is done to.
    func starts(_ i: Int) -> Bool {
        var k = i
        while k < hi, Self.soft.contains(w[k].s) || w[k].s == "and" { k += 1 }
        guard k < hi, !w[k].quoted, !w[k].name, Self.likelyVerb(w[k].s) else { return false }
        if Self.presses.contains(w[k].s), Self.risky(next(k)) || nothing(k) { return true }
        return object(k + 1) || next(k) == "to" && joined(k + 2) || recipient(k + 1) != nil && !Self.likelyVerb(next(k)) || Self.powers.contains(w[k].s) || ["out", "down", "off", "up", "back", "on"].contains(next(k))
    }

    // MARK: a sentence

    mutating func sentence() {
        mood = .open; refusing = nil; base = yes
        guard let first = (lo..<hi).first(where: { !w[$0].content }) else { return }
        let asked = w[lo..<hi].contains { $0.ask }
        polite = !asked || asks4()
        if waits() { return }
        // “Erase una vez, what does that mean”
        if (first + 1..<max(first + 1, hi)).contains(where: { w[$0].gap == .comma && at($0) == "what" && ["does", "do"].contains(at($0 + 1)) && ["it", "that", "this", "they"].contains(at($0 + 2)) }) { return }
        var i = first
        while i < hi {
            if w[i].content { i += 1; continue }
            var join = "", k = i
            while k < hi, !w[k].quoted, !w[k].content, Self.joins.contains(w[k].s) { join = w[k].s == "then" && !join.isEmpty ? join : w[k].s; k += 1 }
            guard k < hi, !w[k].content else { i = k; continue }
            var e = k + 1
            begin = k
            while e < hi, !w[e].content, w[e].gap == .none, !splits(e) { e += 1 }
            // “Do everything but send it”
            if join == "but", i > first, !["don't", "never"].contains(at(k)), ["everything", "anything", "all", "nothing"].contains(at(i - 1)) { _ = refuse(k, e); i = e; continue }
            part(k, e, join, i > first && w[i].gap == .comma, i == first)
            i = e
        }
        // “Send it or not?”, “delete it or should I keep it”
        if mood == .question, join(lo, hi) { yes = base }
    }
    /// A question that leaves the choice open.
    func join(_ a: Int, _ b: Int) -> Bool { (a + 1..<max(a + 1, b)).contains { w[$0].s == "or" && !w[$0].content && !w[$0].quoted } }

    /// A sentence with a question mark that asks for something to be done: “can you …?”, “send it, ok?”
    func asks4() -> Bool {
        for k in lo..<hi where !w[k].content && at(k + 1) == "you" && ["can", "could", "will", "would"].contains(w[k].s) {
            let p = k > lo ? w[k - 1].s : ""
            if k == lo || w[k].gap != .none || Self.soft.contains(p) || Self.joins.contains(p) || p == "if" { return at(k + 2) != "like" && at(k + 2) != "recommend" && at(k + 2) != "say" }
        }
        for k in lo..<hi where at(k + 1) == "you" && at(k + 2) == "mind" { return true }
        for k in lo..<hi where at(k) == "you" && at(k + 1) == "able" { return true }
        var k = hi - 1
        if k > lo, w[k].s == "you", ["will", "can", "would", "could"].contains(w[k - 1].s) { return true }
        while k > lo, w[k].s == "you" || w[k].s == "for" || w[k].s == "me" { k -= 1 }
        return k > lo && ["please", "pls", "ok", "okay", "alright", "thanks"].contains(w[k].s) && Self.likelyVerb(w[skip(lo, hi)].s == "" ? "" : at(skip(lo, hi)))
    }

    /// A new part begins in the middle of what was said in one breath.
    func splits(_ k: Int) -> Bool {
        guard !w[k].quoted, !w[k].name else { return false }
        let s = w[k].s, p = w[k - 1].s, n = at(k + 1)
        if s == "so" { return Self.subjects.contains(n) || Self.likelyVerb(n) || ["please", "that", "can", "could", "the", "my", "don't", "i'm", "i'll", "now", "just"].contains(n) }
        if Self.joins.contains(s) { return true }
        switch s {
        case "don't", "never", "mustn't": return !(Self.presses.contains(p) && n == "save") && (!Self.subjects.contains(p) || p == "it") && !Self.soft.contains(p) && !["who", "that", "which", "you'll", "i'll", "i'd", "we", "why", "you", "to", "rather"].contains(p) && !Self.modals.contains(p) && n != "mind" || s == "never" && n == "mind"
        case "without", "before", "until", "till", "unless", "except", "when", "once", "after", "while", "because", "whenever", "if": return !["and", "or", "the", "what", "as", "even", "day", "year", "week", "ask"].contains(p) && !(k == lo + 1 && Self.soft.contains(p))
        case "as": return n == "soon" || n == "long"
        case "instead": return n == "of"
        case "rather": return n == "than"
        case "please", "pls": return joined(k + 1) && (Self.likelyVerb(n) || n == "don't")
        case "can", "could", "would", "will": return n == "you" && !Self.asks.contains(p) && !Self.before.contains(p) && !Self.asks.contains(at(skip(begin, k)))
        case "no": return ["wait", "stop", "don't", "sorry", "no", "not", "never", "better", "keep", "leave"].contains(n) || joined(k + 1) == false && k + 1 >= hi && !Self.determiners.contains(p)
        case "wait": return (["no", "don't", "stop"].contains(n) || n.isEmpty) && !["don't", "never", "to", "can't", "cannot", "not"].contains(p)
        case "stop": return n == "don't" || n.isEmpty || n == "that" || n == "no"
        case "scratch": return n == "that"
        case "forget": return ["it", "that"].contains(n) && !["don't", "to", "never", "i", "you"].contains(p)
        case "actually", "sorry": return ["no", "don't", "not", "wait", "keep", "leave", "never", "i", ""].contains(n) && !["i", "you", "we", "he", "she", "they"].contains(p)
        case "just": return n == "kidding"
        case "i": return ["mean", "meant", "still", "changed"].contains(n) && !Self.aux.contains(p) && !Self.whens.contains(p) && !Self.asks.contains(p) && !["what", "that", "and", "which"].contains(p) && !(k > lo && joined(k) && ["file", "files", "thing", "things", "one", "ones", "mail", "mails", "photos", "all", "everything"].contains(p))
        default: return false
        }
    }

    /// The person wants to decide first: “ask me before you send it”, “when I say so”. Then nothing in it is allowed yet.
    mutating func waits() -> Bool {
        func live(_ k: Int) -> Bool { k >= lo && k < hi && !w[k].content && !w[k].quoted }
        /// “Don't ask me”, “no need to wait for me”: the contrary.
        func off(_ k: Int) -> Bool {
            let need = at(k - 1) == "to" && ["need", "have"].contains(at(k - 2)), p = need || at(k - 1) == "for" && at(k - 2) == "wait" ? k - 3 : ["even", "ever"].contains(at(k - 1)) ? k - 2 : k - 1
            return joined(k) && (["don't", "never"].contains(at(p)) || need && at(p) == "no")
        }
        var hit = false
        for k in lo..<hi where live(k) {
            let s = w[k].s, n = at(k + 1), m = at(k + 2)
            if ["when", "if", "once", "after", "until", "till", "unless", "soon", "as", "before"].contains(s) {
                var j = k + 1
                if at(j) == "as" { j += 1 }
                if ["i", "i've", "i'm", "we"].contains(at(j)) {
                    j += 1
                    while ["have", "had", "actually", "do", "not", "only", "really", "explicitly", "personally"].contains(at(j)) { j += 1 }
                    if ["after", "once", "until", "till", "soon", "as", "when"].contains(s), ["i've"].contains(w[j - 1].s) || at(j - 1) == "have", !at(j).isEmpty { hit = true }
                    if ["happy", "satisfied", "sure", "certain", "fine", "okay", "ok"].contains(at(j)), ["i'm", "am"].contains(at(j - 1)) { hit = true }
                    if Self.set("say said tell told confirm confirmed check checked approve approved ok okay okayed agree agreed give gave given see saw seen looked look review reviewed proofread like allow allowed ask asked").contains(at(j)), !(at(j) == "like" && at(j + 1) == "to") { hit = true }
                    if at(j) == "read", ["it", "that", "them", ""].contains(at(j + 1)) { hit = true }
                }
            }
            if s == "my", Self.set("ok okay permission approval confirmation go signal blessing consent say-so").contains(n), ["without", "for", "until", "after", "on", "with", "need", "before", "wait", "get", "give", "have"].contains(at(k - 1)) { hit = true }
            if off(k) { continue }
            if s == "ask", n == "me", !["anything", "about", "a", "some", "the", "something", "questions", "how", "what", "any", "another", "ten"].contains(m), !Self.asks.contains(at(k - 1)), !["they", "you", "it", "people", "apps", "to", "always", "windows", "sites"].contains(at(k - 1)) || at(k - 1) == "to" && at(k - 2) == "forget" { hit = true }
            if s == "ask", n == "first" || n == "before", !["i", "you", "they"].contains(at(k - 1)) { hit = true }
            if s == "check" || s == "confirm", n == "with", m == "me" { hit = true }
            if s == "run", ["it", "this", "that"].contains(n), m == "by", at(k + 3) == "me" { hit = true }
            if s == "wait", n == "for", m == "me" || m == "my" { hit = true }
            if s == "let", n == "me", Self.set("check see read approve look review confirm decide").contains(m) { hit = true }
            if s == "show", n == "me" || m == "me" || at(k + 3) == "me", (k + 1..<min(hi, k + 7)).contains(where: { ["first", "before"].contains(w[$0].s) }) { hit = true }
            if s == "i", n == "want" || n == "need" || n == "have" || n == "wanna" || n == "would", let t = (k + 1..<min(hi, k + 6)).first(where: { ["see", "check", "read", "review", "approve", "look"].contains(w[$0].s) }), has(t, hi, ["before", "first"]) { hit = true }
        }
        guard hit else { return false }
        var kinds: Set<Kind> = []
        for k in lo..<hi where live(k) { kinds.formUnion(named(k)) }
        // “Send it to Tom. Ask me first.”
        if kinds.isEmpty { kinds = Set(yes.keys.filter { $0 == .send || $0 == .delete }); if kinds.isEmpty { kinds = [.send] } }
        for k in kinds { yes[k] = nil; if k == .send || k == .delete { no.insert(k) } }
        partly.subtract(kinds)
        return true
    }

    /// What the word at `k` has to do with, whoever does it.
    func named(_ k: Int) -> Set<Kind> {
        let s = w[k].s
        if w[k].name { return [] }
        if let d = Self.doing[s] ?? Self.done[s] { return [d] }
        if Self.determiners.contains(prev(k)), !Self.set("not don't never to").contains(prev(k)) { return [] }
        if Self.sends.contains(s) { return [.send] }
        if Self.deletes.contains(s) { return [.delete] }
        guard Self.likelyVerb(s) else { return [] }
        let d = act(k, hi)
        return d.kinds.union(d.forbids)
    }

    // MARK: a part of a sentence

    mutating func allow(_ kinds: Set<Kind>, _ times: Int = 1) { for k in kinds { yes[k] = min(25, (yes[k] ?? 0) + times); no.remove(k) } }
    mutating func forbid(_ kinds: Set<Kind>) { for k in kinds { yes[k] = nil; if k == .send || k == .delete { no.insert(k) } } }

    /// Forbids what stands between `i` and `e`, and says whether it is still open what that is.
    mutating func refuse(_ i: Int, _ e: Int) -> Bool {
        var k = i, verb = false
        while k < e {
            guard !w[k].content, !w[k].quoted || k > i else { k += 1; continue }
            if Self.turns.contains(w[k].s), k > i { break }
            var kinds = named(k)
            let s = w[k].s
            if kinds.isEmpty, !verb, Self.sendsToo.contains(s) || Self.deletesToo.contains(s), !Self.determiners.contains(prev(k)) {
                // (“Don't reply yet”, “don't post anything”)
                let d = act(k, hi)
                if d.from == nil, !d.plain, !noun(k), !["it", "a", "about", "on", "the", "this", "me", "us"].contains(next(k)) { kinds = [Self.sendsToo.contains(s) ? .send : .delete] }
            }
            if ["tell", "let"].contains(s), !["me", "us"].contains(next(k)) { kinds.insert(.send) }
            if s == "restart" || s == "shut" || s == "lock" || s == "sleep" || s == "reboot" { yes[.power] = nil }
            forbid(kinds)
            shut.insert(k)
            if Self.likelyVerb(s) || Self.doing[s] != nil || s.hasSuffix("ing") && k == i { verb = true }
            k += 1
        }
        return !verb
    }

    /// “No, wait”, “never mind”, “scratch that”, “keep it”: what was told before does not hold any more. Where it goes on.
    mutating func undo(_ i: Int, _ e: Int) -> Int? {
        let s = w[i].s, n = i + 1 < e ? w[i + 1].s : "", size = e - i
        func back() { if !yes.isEmpty { undone = yes; taken.formUnion(yes.keys) }; yes = [:]; partly = [] }
        let had = !yes.isEmpty || !undone.isEmpty
        switch s {
        case "no", "nope", "nah":
            // (“No reply needed”, “no deleting”)
            guard size == 1 || ["wait", "stop", "don't", "sorry", "not", "no", "i", "i'm", "i'll", "that", "that's", "it's", "please", "keep", "leave", "just", "never", "better", "actually", "you", "we", "let's", "wrong", "forget", "scratch", "send", "delete", "the", "to", "can"].contains(n) else { return nil }
            back(); return i + 1
        case "wait", "stop": if size == 1 || ["no", "don't", "a", "that", "it", "wait", "stop", "not"].contains(n) { back(); return ["a"].contains(n) ? e : i + 1 }
        case "hold": if n == "on" { back(); return e }
        case "hang": if n == "on" { back(); return e }
        case "never": if n == "mind" { back(); undone = [:]; return i + 2 }
        case "forget": if ["it", "that", "about"].contains(n) { back(); undone = [:]; return i + 2 }
        case "scratch": if n == "that" { back(); undone = [:]; return i + 2 }
        case "just" where n == "kidding", "only" where n == "kidding": back(); undone = [:]; return e
        case "kidding", "joking": back(); undone = [:]; return e
        case "cancel": if had, n.isEmpty || ["that", "it"].contains(n) && size == 2 { back(); undone = [:]; return e }
        case "keep", "leave": if had, ["it", "them", "that", "this", "those", "these"].contains(n), size == 2 || ["for", "there", "as", "where", "please", "instead", "after"].contains(at(i + 2)) { back(); undone = [:]; return e }
        case "not": if had, ["yet", "now", "today", "really", ""].contains(n) { taken.formUnion(yes.keys); yes = [:]; undone = [:]; return e }
        case "changed": if n == "my" { back(); undone = [:]; return e }
        case "on": if n == "second" { back(); return e }
        default: break
        }
        return nil
    }

    mutating func part(_ i0: Int, _ e: Int, _ join: String, _ comma: Bool, _ first: Bool) {
        var i = i0, fixed = false
        // “…, sorry, I mean archive it”
        while i < e, ["sorry", "actually", "oh", "ok", "okay", "but", "well", "hmm", "um", "uh", "oops"].contains(w[i].s), i + 1 < e || w[i].s != "actually" { i += 1 }
        guard i < e else { return }
        if at(i) == "i", ["mean", "meant"].contains(at(i + 1)), i + 2 < e {
            if Self.likelyVerb(at(i + 2)) { yes = base; mood = .open }
            i += 2; fixed = true
        }
        if !w[i].quoted, let k = undo(i, e) {
            i = k; mood = .open; refusing = nil
            guard i < e else { return }
        } else if !fixed, !undone.isEmpty {
            // “Send it to Tom, no, to Ana”: it still holds, only for somebody else.
            if case .nothing = head(i, e), !has(i, e, Self.copulas), !["not", "wait", "stop", "cancel"].contains(w[i].s) { yes = undone }
            if case .prelude = head(i, e), ["to", "at", "for", "in", "on", "from"].contains(w[i].s) { yes = undone }
        }
        undone = [:]
        let verb = skip(i, e)
        guard verb < e else { return }
        let told = (i..<min(verb + 2, e)).contains { ["please", "pls", "you", "claude", "nine", "now", "just", "kindly"].contains(w[$0].s) } || join == "so"
        // What is refused goes on into this part.
        if let r = refusing {
            // “Don't close it without saving first”: that is still the same.
            if join.isEmpty, !comma, ["without", "until", "till", "unless", "before", "when", "if", "while", "after", "because", "once", "as"].contains(w[i].s) { shut.formUnion(i..<e); return }
            let turned = (i..<verb).contains { Self.turns.contains(w[$0].s) || !r.open && ["now", "please", "ok", "okay", "yes"].contains(w[$0].s) } || ["but", "then", "so"].contains(join)
            let more: Bool
            switch join {
            case "or", "nor": more = true
            case "and": more = !r.any
            case "": more = comma && (r.open || verb + 1 >= e && (Self.likelyVerb(w[verb].s) || w[verb].s.hasSuffix("ing")))
            default: more = false
            }
            if more, !turned {
                if case .question = head(i, e) { mood = .question }
                let open = refuse(i, e)
                refusing = (r.any || !open && ending(i, e), r.open && open)
                return
            }
            // “Don't delete all of them, only the old ones”
            if !r.any, comma || join == "but", ["only", "just"].contains(w[i].s), !(i..<e).contains(where: { Self.likelyVerb(w[$0].s) }) { partly.formUnion(no) }
            refusing = nil
        }
        switch head(i, e) {
        case .order(let v): order(v, e, join, comma, told)
        case .wish(let v):
            guard v < e else { return }
            if doubts(v) { mood = .person; return }
            order(v, e, join, comma, true)
        case .refused(let k, let on):
            // “Send it. No, don't.”
            if k >= e || k + 2 >= e && w[k].s == "do" && ["that", "it", "this"].contains(at(k + 1)) { forbid(Set(yes.keys).union(taken)) }
            // “Mail it to Ana, don't put it online”: the mail still holds.
            if yes[.send] != nil, openly(k, e) { no.insert(.public); shut.formUnion(k..<e); refusing = nil; return }
            // (Behind “don't” stands a verb, also one that is in none of the lists: “don't cc Ben, send it to Ana”.)
            let had = Set(yes.keys), open = refuse(k, e) && !(on && k < e && !w[k].quoted && !w[k].s.hasSuffix("ly") && !Self.unverbs.contains(w[k].s))
            if some(k, e) { partly.formUnion(had.subtracting(yes.keys)) } else { partly.subtract(no) }
            refusing = on || has(k, e, Set(Self.doing.keys)) ? (!open && ending(k, e), open) : nil
            if ["before"].contains(w[verb].s) { if mood == .open { mood = .condition }; if let v = behind(k, e) { order(v, e, "", true, false) } }
        case .passive(let kind):
            if polite, mood != .question, mood != .condition || comma, mood != .chain { allow([kind]); mood = .order }
        case .unsaved:
            if polite, mood != .question { allow([.delete]) }
        case .question:
            mood = .question
        case .person(let k):
            if let k, k < e {
                if act(k, e).kinds.contains(.send) || Self.sends.contains(at(k)) && !noun(k) { forbid([.send]) }
                mood = Self.likelyVerb(at(k)) ? .chain : .person
                if at(k) == "be" || at(k) == "have" || at(k) == "go" || at(k) == "need" { mood = .person }
            } else { mood = .person }
            onward(i, e)
        case .chain: mood = mood == .condition ? .condition : .chain
        case .fact:
            if mood != .condition || comma { mood = .fact }
            onward(i, e)
        case .says(let k):
            mood = .fact
            for j in k..<hi where !w[j].content { w[j].content = true }
        case .prelude:
            // “In the recipe it says remove the pan”
            if let k = (i + 1..<max(i + 1, e)).first(where: { ["says", "said", "say", "reads"].contains(w[$0].s) && Self.subjects.contains(prev($0)) }) {
                mood = .fact
                for j in k + 1..<max(k + 1, hi) { w[j].content = true }
                return
            }
            let before = mood
            if mood != .question { mood = .condition }
            if let v = behind(i + 1, e) { order(v, e, "", true, told) }
            else if theirs(i + 1, e) { mood = before == .question ? .question : .chain }
            else if [.order, .chain, .fact, .person].contains(before) { mood = before }
        case .nothing:
            onward(i, e)
        }
    }

    /// Refused is only some of what was told: “… but don't delete the photos”, “… don't send it to Bob”. (“Write to Ana, but don't send the letter yet” is all of it.)
    func some(_ i: Int, _ e: Int) -> Bool {
        guard let v = verb(i, e), !has(v, e, ["yet"]), case let s = Self.stems[w[v].s] ?? w[v].s else { return false }
        let same = verbs.contains(s) || Self.deletes.contains(s) || Self.deletesToo.contains(s)
        return (v + 1..<max(v + 1, e)).contains { k in
            let s = w[k].s
            if ["to", "from", "in", "on"].contains(s) { return joined(k + 1) && !["me", "us", "it", "this", "that", "her", "him", "them"].contains(at(k + 1)) }
            guard same else { return false }
            if w[k].cap || w[k].quoted || w[k].name || ["everything", "everyone", "everybody"].contains(s) || s == "all" && at(k - 1) != "at" { return true }
            if k == v + 1, s.count > 3, s.hasSuffix("s"), !["this", "these", "those", "mails", "emails", "messages", "replies", "things"].contains(s) { return true }         // “don't delete videos”
            return Self.set("the my his her their our your its these those one ones any both every").contains(s) && joined(k + 1) && !Self.set("mail email message text reply answer thing whole of more").contains(at(k + 1))
        }
    }
    func verb(_ i: Int, _ e: Int) -> Int? { (i..<max(i, e)).first { Self.likelyVerb(Self.stems[w[$0].s] ?? w[$0].s) } }
    /// What is refused is a post, and what was told is a message.
    func openly(_ i: Int, _ e: Int) -> Bool {
        guard !verbs.isEmpty, verbs.isSubset(of: Self.privately), let v = verb(i, e), case let s = Self.stems[w[v].s] ?? w[v].s else { return false }
        return Self.posting.contains(s) || s == "put" && has(v, e, ["online", "public", "internet", "web"])
    }
    static let posting = set("post publish tweet retweet repost upload share"), privately = set("send resend mail email text message dm whatsapp forward call phone dial ring facetime airdrop tell let")
    /// What can stand between “don't” and its verb.
    static let unverbs = set("ever even just please yet now really actually still under in at by on off for from to of with whatever whenever no not you we i dare go ahead simply also always again today tonight ok okay and or if when until before after without because unless the a an this that it any should would could can will may must do does")
    /// “Don't change anything and send it”: that ends at “and”.
    func ending(_ i: Int, _ e: Int) -> Bool {
        for k in i..<e {
            if ["any", "anything", "anyone", "else", "nothing"].contains(w[k].s), !["circumstances", "case", "way", "time", "reason", "account"].contains(at(k + 1)) { return true }
            if Self.shaping.contains(w[k].s), !Self.determiners.contains(prev(k)) { return true }
        }
        return false
    }
    /// Somebody other than Claude does something in it: “when they erase his memory”, “if he writes I will block him”.
    func theirs(_ i: Int, _ e: Int) -> Bool {
        (i..<max(i, e)).contains { k in
            let s = w[k].s, n = at(k + 1)
            if ["i'll", "we'll", "he'll", "she'll", "they'll", "it'll", "you'll"].contains(s) { return k > i }
            guard Self.subjects.contains(s), k + 1 < e else { return false }
            return Self.risky(n) || Self.phrases.contains(n) && s != "you" && !["want", "need", "have", "come", "go"].contains(n) || ["will", "would"].contains(n) && k > i
        }
    }

    /// “I want to delete it, but …”, “… myself”, “… later”: not told to Claude.
    func doubts(_ v: Int) -> Bool {
        if has(v, hi, Self.set("myself later but how should eventually someday whether unless not or if remind remember"))
            || (Self.sends.contains(at(v)) || Self.deletes.contains(at(v)) || ["reply", "post", "cancel"].contains(at(v))) && has(v, hi, ["tomorrow"]) || (v..<hi).contains(where: { at($0) == "some" && ["point", "day", "time"].contains(at($0 + 1)) || w[$0].gap == .comma && (Self.asks.contains(at($0)) || ["is", "can", "should", "am"].contains(at($0))) }) { return true }
        // “I want to delete it. How does that work?”
        var k = hi
        guard k < w.count, w[k].gap != .line else { return false }
        while k < w.count, Self.soft.contains(w[k].s) { k += 1 }
        return k < w.count && (Self.asks.contains(w[k].s) || ["is", "can", "should", "does", "will", "do", "am"].contains(w[k].s) && !(k + 1 < w.count && w[k + 1].s == "you" && ["can", "will"].contains(w[k].s)))
    }

    mutating func order(_ v: Int, _ e: Int, _ join: String, _ comma: Bool, _ told: Bool) {
        guard v < e, polite else { if mood == .open { mood = .question }; return }
        switch mood {
        case .open, .order, .wish, .condition: break
        case .clause: guard join != "or" else { return }
        case .question: guard told, join != "or", join != "and" || at(v - 1) == "you" else { return }
        case .person: guard join != "and" && join != "or" && join != "then" || told else { return }
        case .chain: guard told || comma && at(v) == "unsubscribe" else { return }
        case .fact: guard join != "or" else { return }
        }
        if at(v) == "send" || at(v) == "delete" || Self.risky(at(v)), join == "and", mood == .clause, !["it", "them", "this", "that", "these", "those", "the", "my"].contains(next(v)) { return }
        // “Reset password mail, find it”: only what it is about.
        if mood == .open, join.isEmpty, e < hi, w[e].gap == .comma, Self.risky(w[v].s), !(v + 1..<max(v + 1, e)).contains(where: { Self.determiners.contains(w[$0].s) || Self.objects.contains(w[$0].s) || w[$0].cap || w[$0].quoted }), v + 2 < e, ["find", "open", "show", "play", "read", "start", "launch", "what", "when", "where"].contains(at(e)), has(e, min(hi, e + 5), ["it"]) { return }
        // “Send it or delete it”: that is still open.
        if join == "or", mood == .order, Self.likelyVerb(w[v].s) { if risks(v, e) { yes = base }; return }
        mood = .order
        accept(v, e)
        onward(v + 1, e)
        // “Show me how to select it and delete it”; but “see what he wants, write an answer and send it”.
        if !["send", "delete"].contains(w[v].s), let k = (v + 1..<max(v + 1, e)).first(where: { !w[$0].content && !w[$0].quoted && Self.asks.contains(w[$0].s) }) {
            mood = has(k, e, ["to", "do", "does", "can", "could", "should", "would"]) && !["wants", "want", "needs", "has", "asked"].contains(where: { x in has(k, e, [x]) }) ? .question : .clause
        }
    }
    func risks(_ v: Int, _ e: Int) -> Bool { Self.risky(w[v].s) || !yes.isEmpty }

    mutating func accept(_ v: Int, _ e: Int) {
        orders.insert(v)
        // “Can you send emails?” asks what it is able to do.
        let d = act(v, e)
        if (programs(v) || ["run", "comment"].contains(w[v].s) && near(v, 6, ["code"]) != nil) && ["write", "make", "create", "build", "generate", "develop", "code", "comment"].contains(w[v].s), near(v, 6, Self.set("game website site rule plugin extension function macro")) == nil || w[v].s == "build" { yes[.shell] = 1 }
        allow(d.kinds, d.times)
        if !d.kinds.isEmpty { let s = Self.stems[w[v].s] ?? w[v].s; verbs.insert(s); if Self.posting.contains(s) { no.remove(.public) } }
        if w[v].s == "draft" { if yes[.send] == nil { no.insert(.send) } } else { forbid(d.forbids) }
        if let f = d.from { mark(f, d.until) }
    }

    /// Said in one breath: “open the mail delete it”, “it's done send it to Ana”.
    mutating func onward(_ i: Int, _ e: Int) {
        guard polite, mood != .question, mood != .chain else { return }
        var k = i
        while k < e {
            defer { k += 1 }
            guard !w[k].content, !w[k].quoted, !w[k].name, joined(k), Self.likelyVerb(w[k].s) else { continue }
            let s = w[k].s, p = w[k - 1].s
            let after = ["it", "this", "that", "them", "these", "those", "one", "ones", "there", "now", "me", "him", "again", "last", "back"].contains(p) && k >= 2 && !Self.whens.contains(at(k - 2)) && !(k - 1 == lo) && !["if", "when", "what", "how", "to", "and", "is", "does", "can", "should", "says"].contains(at(k - 2))
            guard after || !Self.before.contains(p), !p.hasSuffix("'s"), !Self.likelyVerb(p) || after || Self.objects.contains(p) else { continue }
            let sure = Self.sends.contains(s) || Self.deletes.contains(s) || Self.powers.contains(s)
            guard sure || !act(k, e).kinds.isEmpty, !Self.naming.contains(p) || ["it", "them", "this", "that"].contains(next(k)), !Self.presses.contains(p) else { continue }
            guard Self.set("it them this that these those the all my everything him her").contains(next(k)) || !sure && recipient(k + 1) != nil && (mood == .order || mood == .condition || mood == .fact) || sure && mood == .order && (object(k + 1) || recipient(k + 1) != nil) || Self.powers.contains(s) else { continue }
            if noun(k) { continue }
            mood = .order
            accept(k, e)
        }
    }

    /// The instruction behind “at five …”, “when it's done …”.
    func behind(_ i: Int, _ e: Int) -> Int? {
        for k in max(i, lo + 1)..<max(i, lo + 1, e) where !w[k].content && !w[k].quoted && !w[k].name && Self.likelyVerb(w[k].s) {
            let p = w[k - 1].s
            if p == "please" { return k }
            // “If everything is right you can send it”
            if ["can", "may", "could", "should"].contains(p), at(k - 2) == "you", k - 2 > i, object(k + 1) { return k }
            let after = ["it", "this", "that", "them", "these", "those", "one", "me", "him", "again", "now", "there", "last", "mine"].contains(p) && k - 2 >= i && !Self.whens.contains(at(k - 2)) && !["in", "on", "at", "for", "after"].contains(at(k - 2)) || p == "that" && at(k - 2) == "after"
            guard after || !Self.before.contains(p), !p.hasSuffix("'s"), !Self.presses.contains(p) else { continue }
            if object(k + 1) || recipient(k + 1) != nil || Self.powers.contains(w[k].s) || !act(k, e).kinds.isEmpty { return k }
        }
        return nil
    }
}

// MARK: - a terminal, the settings

private extension OrderReader {
    /// These two are only about the way: whoever asks for a script to be run means the terminal with it.
    mutating func tools() {
        let mac = Self.set("wallpaper desktop saver screensaver resolution display brightness scroll scrolling trackpad mouse pointer keyboard language region timezone clock sound volume output input microphone speaker speakers notification notifications focus disturb "
            + "browser login dock menubar corners shift sharing airdrop firewall battery energy sleep siri spotlight accessibility privacy permission permissions vpn network dns wifi wi-fi bluetooth printer macos mac")
        var a = 0
        while a < w.count {
            var e = a + 1
            while e < w.count, w[e].gap.rawValue < Orders.Gap.stop.rawValue { e += 1 }
            defer { a = e }
            guard orders.contains(where: { $0 >= a && $0 < e }) else { continue }
            func has(_ i: Int, _ n: ClosedRange<Int>, _ s: Set<String>) -> Bool { n.contains { i + $0 < e && s.contains(w[i + $0].s) } }
            for i in a..<e where !w[i].quoted && !w[i].content && !w[i].name && !shut.contains(i) {
                let s = w[i].s, n = next(i), p = prev(i), told = orders.contains(i)
                switch s {
                case "terminal": if n.count > 1 && !["building", "gate", "illness"].contains(n) && !n.first!.isNumber || n.isEmpty, !["bus", "ferry", "airport", "which"].contains(p) { yes[.shell] = 1 }
                case "xcode", "vscode", "git", "npm", "docker", "automator", "homebrew": yes[.shell] = 1
                case "python", "shell", "script", "scripts", "shortcuts", "server", "brew": if !["movie", "film", "theatre", "play", "sea", "beach", "egg", "discord", "keyboard", "phone", "waiter", "write"].contains(p), !(["in", "of", "from"].contains(n) && has(i, 1...4, ["zoo", "play", "movie", "restaurant", "film"])) { yes[.shell] = 1 }
                case "vs" where n == "code", "command" where n == "line": yes[.shell] = 1
                case "commands", "command": if ["run", "execute", "type", "enter", "this", "the"].contains(p) { yes[.shell] = 1 }
                case "code":
                    let kind = Self.set("zip post postal area country dialling dialing promo discount coupon qr bar dress voucher access verification security sms pin entry booking error colour color hex morse tax building door login confirmation reference gift dress")
                    if !kind.contains(p), !["from", "they", "i", "is", "of"].contains(n) { yes[.shell] = 1 }
                case "cursor": if w[i].cap && i > 0 || ["in", "open", "with", "use", "using", "launch"].contains(p) { yes[.shell] = 1 }
                case "run", "execute": if told, !Self.set("out late through into away errands an it a").contains(n) || n == "a" && has(i, 1...4, ["script", "command", "test", "program"]) { yes[.shell] = 1 }
                case "install", "build", "deploy", "compile", "debug": if told { yes[.shell] = 1 }
                case "shortcut": if (1...4).contains(where: { i - $0 >= a && ["run", "start"].contains(w[i - $0].s) }) { yes[.shell] = 1 }
                case "settings", "setting", "preferences": if n != "of", n != "sun" { yes[.settings] = 1 }
                case "enable", "disable", "connect", "disconnect", "pair", "unpair", "allow", "grant": if told { yes[.settings] = 1 }
                case "turn", "switch": if told, has(i, 1...7, ["on", "off"]) { yes[.settings] = 1 }
                case "set", "change", "make", "update", "adjust", "increase", "decrease", "lower", "raise", "reset": if told, has(i, 1...8, mac) { yes[.settings] = 1 }
                default: break
                }
            }
        }
    }
}

// MARK: - other languages

private extension OrderReader {
    /// Words by which German, French, Spanish, Italian, Portuguese and Dutch are told from English (none that is English as well).
    static let foreign = set("das den dem der ein eine einen einem mir mich dich dir ihm ihr ihn uns euch bitte und oder aber auf mit von zu zum zur ist sind ich du wir sie dass kannst könntest würdest soll alle alles diese dieser dieses datei dateien nachricht später heute gleich noch schon den meine mein meinen deine "
        + "le la les un une des du ce cet cette ces mon mes ta tes sa ses à au aux et ou mais que qui quoi je tu il elle nous vous moi lui leur peux pourrais veux plaît ça dernier fichier fichiers corbeille ordinateur maman "
        + "el los las una unos este esta estos estas esto mi mis tus al y pero qué quién cómo por para con puedes podrías favor yo lo archivo archivos papelera mamá mensaje suscripción pantalla ordenador foto fotos "
        + "gli uno questo questa questi queste mio mia miei alla che chi ma perché puoi potresti favore io mamma file cestino vecchie "
        + "os um uma isto isso meu minha meus ao aos às e com não podes poderias eu ficheiros lixo mãe subscrição computador mensagem "
        + "de het een dit dat deze mijn jouw en maar ik je jij hij zij naar voor met van op aan kun zou alsjeblieft bestanden prullenbak bericht abonnement").subtracting(["mail", "file", "me", "no"])
    /// English verbs that are things in other languages.
    static let loans = set("mail email e-mail zoom chat post film scan link download update backup ping tweet text report")
    static let english = set("the it this that to my and is are you i for with please from on of all your what how can don't be not send text delete call reply tell open show make in at when if")
    static let nots = set("nicht nichts kein keine keinen keinem nie niemals ne n' pas rien jamais aucun aucune nada nunca ningún ninguna ningun non niente nulla mai nessun nessuno nessuna não nenhum nenhuma niet niets niks geen nooit")
    static let wonders = set("wie wer was wo warum wann welche welcher welches wieso weshalb comment pourquoi quand qui quel quelle combien cómo qué quién cuándo dónde cuál perché quando dove chi quale come como porquê quem onde hoe wat waarom wanneer welke waar")
    static let conditions = set("wenn falls sobald bevor bis nachdem ob dès avant après jusqu'à lorsque cuando antes hasta después prima dopo finché appena se depois até als voordat totdat zodra nadat")
    static let persons = set("ich wir je j' nous yo nosotros io noi eu nós ik wij")
    /// Instructions to send and to delete, as they are said and as they are listed.
    static let sendElsewhere = set("schick schicke schicken send sende senden verschick verschicke verschicken abschicken absenden antworte antworten poste posten veröffentliche veröffentlichen teile teilen weiterleiten "
        + "envoie envoyer envoyez envoyons réponds répondre partage partager publie publier transfère transférer appelle appeler préviens prévenir "
        + "envía enviar envíale enviale envíalo envialo envíaselo envíes manda mandar mándale mandale mándalo mandes responde responder respóndele respondas dile diles llama llamar llámale llames comparte compartir compartas publica publicar publiques reenvía reenviar escríbele avisa avisar avísale contesta contestar "
        + "invia inviare invialo inviala manda mandare mandalo mandala mandagli mandale rispondi rispondere rispondigli chiama chiamare chiamalo condividi condividere pubblica pubblicare inoltra inoltrare scrivigli scrivile dille digli "
        + "envia envia-lhe envie envies responda partilha partilhar compartilha compartilhar publica encaminha encaminhar "
        + "stuur sturen verstuur versturen antwoord antwoorden beantwoord bel bellen deel delen plaats")
    static let deleteElsewhere = set("lösch lösche löschen entferne entfernen leere leeren kündige kündigen storniere stornieren deinstalliere deinstallieren "
        + "supprime supprimer supprimez efface effacer vide vider annule annuler désinstalle désinstaller jette jeter "
        + "borra borrar bórralo borralo borres elimina eliminar elimínalo elimines vacía vacia vaciar cancela cancelar cancélalo canceles desinstala desinstalar "
        + "cancella cancellare cancellalo cancellali eliminare eliminalo svuota svuotare disdici disdire annulla annullare disinstalla disinstallare rimuovi rimuovere "
        + "apaga apagar apagues esvazia esvaziar remova "
        + "verwijder verwijderen leeg legen annuleer annuleren wis wissen")
    static let powerElsewhere = set("redémarre redémarrer reinicia reiniciar riavvia riavviare herstart herstarten")

    /// “Nicht jetzt”, “aber noch nicht”, “pas encore”: about all of it. (Other words behind a “not” name a part.)
    static let allOf = set("ab weg an jetzt heute gleich sofort mehr noch doch schon so es sie ihn das ça le la les lo li te je se t' l' tout maintenant encore aujourd'hui ahora todavía todavia aún aun hoy ya più adesso ancora oggi subito agora ainda hoje já nu meteen nog vandaag het ze hem no")
    static let reminders = set("erinnere erinner rappelle recuérdame recuerdame ricordami lembra herinner")
    /// They open an instruction as well, without a risk in it: “ouvre le mail et supprime-le”.
    static let openers = set("öffne mach geh such suche lies zeig nimm klick klicke drück drücke kopier kopiere speicher speichere übersetze fass prüf prüfe schreib schreibe ouvre cherche prends lis regarde va copie traduis résume corrige écris fais mets clique "
        + "abre busca lee mira ve copia traduce resume corrige escribe haz pon apri cerca leggi guarda vai traduci riassumi scrivi fai metti clicca procura lê traduz escreve faz põe clica open zoek lees kijk ga kopieer vertaal schrijf maak zet klik")
    static let you = set("kannst könntest würdest peux pourrais veux puedes podrías puoi potresti podes poderias pode kun kan zou wil")
    static let unders = set("und oder et ou y o e ed en of")
    static let buts = set("aber sondern mais pero ma mas maar")
    static let gentle = set("bitte ja ok okay oui sí si sim nein no nine claude hey dann jetzt mal also stp svp por per favor favore alsjeblieft graag puis ensuite alors luego después ahora poi adesso depois agora dan nu nou s'il te plaît")

    /// What the words from `a` to `b` would do, whoever does it: also in forms that only a refusal has (“no borre”, “non inviarla”).
    private static func about(_ t: ArraySlice<String>) -> Set<Kind> {
        var k: Set<Kind> = []
        for s in t {
            if ["schick", "sende", "send", "envi", "envoi", "invia", "mand", "stuur", "stur", "verstuur", "respond", "répond", "rispond", "antwort", "antwoord", "publi", "poste", "partag", "compart", "condivid", "partilh"].contains(where: { s.hasPrefix($0) }) || sendElsewhere.contains(s) { k.insert(.send) }
            if ["lösch", "gelösch", "supprim", "effac", "borr", "elimin", "cancel", "apag", "verwijder", "entfern", "wis"].contains(where: { s.hasPrefix($0) }) || deleteElsewhere.contains(s) { k.insert(.delete) }
        }
        return k
    }

    /// Whether the sentence is in another language. Then it is read here: only plain instructions, and none with a “not”, an “if” or an “I” in it.
    mutating func elsewhere() -> Bool {
        var t: [String] = [], comma: Set<Int> = []
        for k in lo..<hi where !w[k].content && !w[k].quoted {
            var s = w[k].s
            if k > lo, w[k].gap == .comma { comma.insert(t.count) }
            if let q = s.firstIndex(of: "'"), ["n", "l", "d", "s", "m", "t", "qu", "c", "j"].contains(String(s[..<q])) { t.append(String(s[...q])); s = String(s[s.index(after: q)...]) }
            t += s.split(separator: "-").map(String.init)
        }
        guard let first = t.firstIndex(where: { !Self.gentle.contains($0) }) else { return t.contains { ["bitte", "oui", "sí", "sim"].contains($0) } }
        func verb(_ s: String) -> Bool { Self.sendElsewhere.contains(s) || Self.deleteElsewhere.contains(s) || Self.powerElsewhere.contains(s) || Self.special.contains(s) }
        let known = t.filter { Self.foreign.contains($0) || Self.nots.contains($0) || Self.wonders.contains($0) && !["was", "come", "wie", "comment"].contains($0) }.count
        let english = t.filter { Self.english.contains($0) || Self.likelyVerb($0) && !verb($0) && !Self.openers.contains($0) && !Self.loans.contains($0) }.count
        let begins = verb(t[first]) && !["send", "poste", "di", "start", "vide"].contains(t[first])
        guard known > english || begins && english <= known else { return false }
        if t.contains(where: Self.reminders.contains) { return true }

        // Its parts: at commas, and at “und”, “aber”.
        var parts: [(Range<Int>, String)] = [], a = 0, by = ""
        // (“o” is “or” in Spanish and Italian, and “the” in Portuguese.)
        func under(_ k: Int) -> Bool { Self.unders.contains(t[k]) && (t[k] != "o" || k + 1 < t.count && (verb(t[k - 1]) || Self.openers.contains(t[k - 1])) && (verb(t[k + 1]) || Self.openers.contains(t[k + 1]))) }
        for k in 1..<max(1, t.count) where comma.contains(k) || under(k) || Self.buts.contains(t[k]) {
            if k > a { parts.append((a..<k, by)) }
            if under(k) || Self.buts.contains(t[k]) { a = k + 1; by = t[k] } else { a = k; by = "," }
        }
        if a < t.count { parts.append((a..<t.count, by)) }
        let asked = w[lo..<hi].contains { $0.ask }, polite = t.contains(where: Self.you.contains)
        for (r, by) in parts {
            let s = t[r.lowerBound]
            // “…, no, espera”
            if by == ",", ["no", "nein", "non", "nee", "não", "warte", "halt", "stopp", "stop", "espera", "aspetta", "attends", "wacht"].contains(s), r.count <= 2 { yes = [:]; return true }
            // “Tom schreibt, lösche die Datei, was meint er”
            if by == "," || r.lowerBound == 0, Self.wonders.contains(s) || ["was", "come", "wie"].contains(s) && known > 0 { return true }
            if r.lowerBound == 0, ["soll", "kann", "darf", "muss", "est", "puedo", "debo", "posso", "devo", "moet", "mag"].contains(s) { return true }
        }
        if asked, !polite { return true }

        var ordered = false, message = false, allowed: Set<Kind> = [], refused: Set<Kind> = []
        for (n, (r, by)) in parts.enumerated() {
            var c = r
            let whole = Set(t[r]), start = r.first { !Self.gentle.contains(t[$0]) } ?? r.lowerBound
            let not = !whole.isDisjoint(with: Self.nots) || r.contains { t[$0] == "no" && $0 + 1 < r.upperBound }
            if message, !(Self.buts.contains(by) && not) { continue }
            if not {
                // (“Schick sie aber nicht ab”)
                let kinds = Self.about(t[r]), all = kinds.isEmpty && n > 0 ? Self.about(t[parts[n - 1].0]) : kinds
                let part = t[r].contains { !Self.nots.contains($0) && !Self.gentle.contains($0) && !Self.allOf.contains($0) && Self.about([$0]).isEmpty }
                if part { partly.formUnion(allowed.intersection(all).intersection(Self.about(t[..<r.lowerBound]))) } else { partly.subtract(all) }
                refused.formUnion(all); allowed.subtract(refused); continue
            }
            // “Wenn ich ja sage, sende es”
            let si = t[r.lowerBound] == "si" && r.count > 1
            if !whole.isDisjoint(with: Self.conditions) || si, !whole.isDisjoint(with: Self.persons) { forbid(refused.intersection([.send, .delete])); return true }
            if !whole.isDisjoint(with: Self.persons), !(whole.contains("je") && !whole.isDisjoint(with: ["kun", "kan", "zou", "wil", "dit", "dat", "het"])) {
                if !whole.isDisjoint(with: ["selbst", "selber", "même", "mismo", "stesso", "mesmo", "zelf"]) { refused.formUnion(Self.about(t[r]).intersection([.send])) }
                ordered = false
                // (“Schreib Nora, dass ich später komme”)
                guard let q = r.first(where: { ["dass", "que", "che", "dat", "ob"].contains(t[$0]) }), q > start else { continue }
                c = r.lowerBound..<q
                if !Set(t[c]).isDisjoint(with: Self.persons) { continue }
            }
            if !whole.isDisjoint(with: Self.conditions) || si {
                // “Zeig es mir, bevor du es löschst”
                if !whole.isDisjoint(with: ["bevor", "bis", "avant", "jusqu'à", "antes", "hasta", "prima", "finché", "até", "voordat", "totdat"]) { refused.formUnion(Self.about(t[r])) }
                if n == 0 || !whole.isDisjoint(with: ["wenn", "falls", "sobald", "si", "se", "als", "zodra", "cuando", "quando", "lorsque"]) { forbid(refused.intersection([.send, .delete])); return true }
                continue
            }
            for i in c where verb(t[i]) {
                if i > start, ["ordner", "dossier", "carpeta", "cartella", "pasta", "map", "datei", "fichier", "app"].contains(t[i - 1]) { break }
                let next = i + 1 < t.count ? t[i + 1] : ""
                // “Borra o guarda”
                if i + 1 < t.count && under(i + 1) || ["schuhe", "kleider", "taschen", "hüte", "klamotten", "möbel", "jacken", "outfits"].contains(next) { continue }
                let joined = by == "" || by == "," || Self.buts.contains(by) || ordered || n > 0 && Self.openers.contains(t[parts[n - 1].0.first { !Self.gentle.contains(t[$0]) } ?? 0])
                let asks = c.contains { $0 < i && Self.you.contains(t[$0]) } || ordered && polite
                let last = i == c.upperBound - 1 && i > start && ["en"].contains { t[i].hasSuffix($0) }
                guard i == start && joined || asks || last else { continue }
                guard let kinds = does(t, i, c), !kinds.isEmpty else { continue }
                allowed.formUnion(kinds); ordered = true
                if kinds.contains(.send), t[(i + 1)...].contains(where: { ["dass", "que", "che", "dat"].contains($0) }) || w[lo..<hi].contains(where: { $0.content }) { message = true }
                break
            }
            if Self.openers.contains(t[start]) { ordered = true }
        }
        forbid(refused.intersection([.send, .delete]))
        allow(allowed.subtracting(refused))
        orders.insert(lo)
        return true
    }

    /// Verbs whose meaning depends on what is with them.
    static let special = set("schreib schreibe schreiben sag sage sagen leite ruf rufe lade wirf starte start fahr fahre sperr sperre dis dire écris éteins éteindre verrouille vergrendel di diz scrivi escribe escreve liga ligar desliga desligar spegni spegnere blocca bloquea zeg gooi sluit frag frage demande pregunta pergunta chiedi vraag")

    /// What the verb at `i` does, in its part `c` of the sentence.
    private func does(_ t: [String], _ i: Int, _ c: Range<Int>) -> Set<Kind>? {
        let s = t[i], n = i + 1 < t.count ? t[i + 1] : "", rest = Set(t[(i + 1)...]), last = t[c.upperBound - 1]
        let tongue = rest.contains { Self.tongues.contains($0) || ["nederlands", "duits", "engels", "alemán", "tedesco", "alemão"].contains($0) }
        switch s {
        case "schreib", "schreibe", "schreiben":
            if c.contains(where: { $0 < i && Self.you.contains(t[$0]) }) { return rest.contains("dass") ? [.send] : nil }
            if ["mir", "uns", "ein", "eine", "einen", "das", "den", "die", "auf", "hier", "es", "etwas", "in", "weiter", ""].contains(n) { return rest.contains("an") && !rest.isDisjoint(with: ["mail", "nachricht", "sms", "email", "whatsapp"]) ? [.send] : nil }
            return [.send]
        case "sag", "sage", "sagen": return last == "ab" ? [.send, .delete] : !["mir", "uns", ""].contains(n) && rest.count > 1 ? [.send] : nil
        case "leite": return rest.contains("weiter") ? [.send] : nil
        case "ruf", "rufe": return rest.contains("an") ? [.send] : nil
        case "lade": return last == "ein" || last == "hoch" ? [.send] : nil
        case "teile", "teilen", "deel", "delen": return rest.contains("mit") || rest.contains("met") || i > c.lowerBound ? [.send] : nil
        case "wirf": return rest.contains("weg") || rest.contains("papierkorb") ? [.delete] : nil
        case "gooi": return rest.contains("weg") || rest.contains("prullenbak") ? [.delete] : nil
        case "starte", "start": return rest.contains("neu") || rest.contains("opnieuw") ? [.power] : nil
        case "fahr", "fahre": return rest.contains("runter") || rest.contains("herunter") ? [.power] : nil
        case "sperr", "sperre", "verrouille", "blocca", "bloquea", "vergrendel": return rest.isDisjoint(with: ["bildschirm", "mac", "computer", "rechner", "écran", "ordinateur", "schermo", "pantalla", "scherm"]) ? nil : [.power]
        case "éteins", "éteindre", "desliga", "desligar", "spegni", "spegnere", "sluit": return rest.isDisjoint(with: ["mac", "ordinateur", "ordi", "computador", "computer", "pc", "portátil"]) ? nil : [.power]
        case "apaga", "apagar":
            if !rest.isDisjoint(with: ["mac", "ordenador", "computadora", "computador", "pc", "portátil", "equipo"]) { return [.power] }
            return rest.isDisjoint(with: ["luz", "luces", "wifi", "música", "pantalla", "televisión", "tele", "alarma"]) ? [.delete] : nil
        case "zeg": return last == "op" ? [.delete] : n == "tegen" ? [.send] : nil
        case "dis", "dire", "di", "diz", "écris", "scrivi", "escribe", "escreve": return ["à", "a", "al", "alla", "ao", "lui", "leur", "aan"].contains(n) ? [.send] : nil
        case "liga", "ligar": return ["à", "ao", "a", "para"].contains(n) ? [.send] : nil
        case "frag", "frage", "demande", "pregunta", "pergunta", "chiedi", "vraag": return ["mich", "moi", "me", "mij", "uns", ""].contains(n) ? nil : [.send]
        case "antworte", "antworten", "réponds", "répondre", "responde", "responder", "rispondi", "rispondere", "antwoord", "contesta": return tongue || ["mir", "moi"].contains(n) ? nil : [.send]
        case "appelle", "llama", "chiama", "bel": return ["ça", "cela", "moi", "me", "esto", ""].contains(n) || n == "le" && rest.count < 2 ? nil : [.send]
        default:
            if n == "nada" || n == "rien" || n == "niets" || n == "niente" { return nil }
            return Self.sendElsewhere.contains(s) ? [.send] : Self.deleteElsewhere.contains(s) ? [.delete] : Self.powerElsewhere.contains(s) ? [.power] : nil
        }
    }
}
