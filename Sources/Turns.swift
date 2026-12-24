import Foundation
import NaturalLanguage

/// What the words alone tell. Who speaks, what is on the screen and what Claude9 is doing are weighed elsewhere.
/// Rules for what can be known (endings, steering words, the name), a small weighed word list for whom it is meant for.
/// Everything here is a pure function of its arguments; nothing is kept, so any thread may call it.
enum Turns {
    enum End: Equatable { case finished, unsure, open }
    enum Cue: Equatable { case none, stop, wait, goOn, correction(String), scrap }
    struct Named: Equatable { var rest: String; var sure: Bool }

    // MARK: Words

    /// A word as it was heard, in small letters, and where it stands in the text.
    struct Word { let s: String; let at: Range<String.Index> }

    /// Splits at everything but letters, digits, and an apostrophe or hyphen inside a word.
    static func words(_ text: String) -> [Word] {
        var out: [Word] = [], from: String.Index? = nil, i = text.startIndex
        func close(_ to: String.Index) {
            guard let f = from else { return }
            from = nil
            var s = text[f..<to].lowercased()
            if s.contains("\u{2019}") { s = s.replacingOccurrences(of: "\u{2019}", with: "'") }
            out.append(Word(s: same[s] ?? s, at: f..<to))
        }
        while i < text.endIndex {
            let c = text[i], next = text.index(after: i)
            if c.isLetter || c.isNumber { if from == nil { from = i } }
            else if from != nil, c == "'" || c == "\u{2019}" || c == "-", next < text.endIndex, text[next].isLetter || text[next].isNumber {}
            else { close(i) }
            i = next
        }
        close(text.endIndex)
        return out
    }
    /// Only the two ends of a very long text matter here.
    private static func short(_ t: String) -> String {
        t.utf8.count <= 3000 ? t : String(t.prefix(1200)) + " " + String(t.suffix(1200))
    }
    private static let same = ["ok": "okay", "alright": "okay", "ment": "meant", "gimme": "give", "cos": "because", "cuz": "because", "yep": "yes",
                               "yeah": "yes", "yup": "yes", "ja": "yes", "nah": "no", "nope": "no", "uhm": "um", "erm": "um", "umm": "um", "hm": "hmm", "ummm": "um",
                               "nevermind": "never-mind", "dont": "don't", "whats": "what's", "thats": "that's", "mum": "mom", "mommy": "mom", "mummy": "mom"]
    private static func set(_ s: String) -> Set<String> { Set(s.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)) }
    private static func phrases(_ s: String) -> Set<String> { Set(s.split(separator: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }) }
    private static func tail(_ text: String, _ w: [Word], _ i: Int) -> String {
        i < w.count ? String(text[w[i].at.lowerBound...]).trimmingCharacters(in: loose) : ""
    }
    private static let loose = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;:!?\u{2026}-\u{2013}\u{2014}"))

    // Kinds of words. They carry what was learned over to words that were not in the examples.
    static let filler = set("um uh er ah hmm eh oh mm mhm uhh huh")
    static let det = set("the a an my your our their his her its this that these those every some any")
    static let subject = set("i you he she it we they there")
    static let object = set("me you him her it us them this that these those")
    static let wh = set("what who which where when how why whose whom what's who's where's how's when's why's what're")
    static let be = set("is are was were am isn't aren't wasn't weren't")
    static let aux = set("is are was were am do does did can could will would shall should may might must have has had")
    static let neg = set("don't doesn't didn't can't cannot couldn't won't wouldn't shouldn't isn't aren't wasn't weren't haven't hasn't hadn't mustn't ain't")
    static let conj = set("and or but if when while because until till unless that whether since although so then as than before after once where what who which how why")
    static let prep = set("to for from with at in on by about of into onto under over near behind between above below during without against through across around inside outside")
    static let number = set("zero oh one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million half quarter double")
    static let day = set("monday tuesday wednesday thursday friday saturday sunday january february march april may june july august september october november december today tomorrow yesterday tonight noon midnight morning afternoon evening weekend")
    static let ordinal = set("first second third fourth fifth sixth seventh eighth ninth tenth last next previous other")
    static let app = set("safari chrome firefox spotify excel word powerpoint pages numbers keynote mail gmail outlook calendar finder youtube whatsapp slack zoom teams photoshop notes photos maps terminal preview facebook instagram twitter tiktok netflix google bluetooth wifi vpn pdf usb mac macbook macos icloud dropbox drive notion figma xcode github telegram signal facetime siri discord linkedin reddit wikipedia amazon photobooth imovie garageband itunes airdrop acrobat canva trello skype vscode python html csv png jpeg jpg mp3 mp4 url")
    /// Said to a computer and hardly ever to a person.
    static let cVerb = set("""
        open click scroll type download upload install uninstall delete copy paste rename save print minimise minimize maximise maximize zoom screenshot bookmark refresh reload
        quit launch unsubscribe subscribe archive summarise summarize translate format highlight email reply forward mute unmute undo redo attach export import convert compress crop
        rotate resize sort filter select deselect drag deploy commit merge push pull run compile debug google browse log login logout sign eject sync reboot restart update schedule
        draft compose proofread shorten rewrite reword rephrase paraphrase insert replace align centre center bold underline italicise encrypt unzip zip duplicate navigate enable
        disable connect disconnect submit autofill press tap hover toggle switch search type retype transcribe dictate capitalise capitalize hide unhide display generate calculate
        analyse analyze extract append prepend rearrange deduplicate clear reset activate deactivate dim shrink enlarge widen narrow indent retry skip rewind shuffle record tweet post
        compare list find play set create edit enter swipe close look add remove move make write read show
        annotate truncate revert refactor reinstall redact double-click right-click spellcheck alphabetise alphabetize
        """)
    static let hVerb = set("""
        turn put start stop pause resume get give tell ask call send order book buy bring take go leave change fix help remind note cancel mark count explain check use try keep
        pick choose lower raise increase decrease lock unlock finish continue repeat spell correct describe pay track fill cut join answer hang plug unplug bin tidy clean clean organise
        organize plan arrange work watch text phone ring dial message invite share swap split combine wait let see redo review schedule sum round tick untick check uncheck throw drop
        break end wake empty erase trash lookup pop prepare build test
        """)
    /// Said to people, children and animals.
    static let pVerb = set("""
        eat drink sit stand come wash brush hold pass hug kiss sleep hurry shut hand pour taste cook chop drive park walk dress wear feed behave lie stay carry catch chew fetch
        listen swallow blow tie shake relax calm breathe sweep mop iron peel boil fry bake smile dance sing jump climb crawl swim fight cry hush apologise apologize greet visit
        knock flush shower bath bathe rinse wipe cuddle tickle marry stir grab lift lean duck kneel eat sniff bite bark lick push scratch
        rub giggle gurgle gnaw slap whisper shout scream sneeze yawn burp limp undress
        """)
    static let cNoun = set("""
        file folder document desktop download window tab browser page website site link button icon menu screen screenshot cursor mouse keyboard email inbox attachment message chat
        spreadsheet cell column row table chart graph formula sheet slide presentation font heading title paragraph sentence text word line bullet margin header footer spelling
        grammar typo caption password login username account settings preference wallpaper dock trash bin notification app application program software update version backup printer
        volume brightness sound microphone mic speaker headphone camera video clip photo picture image album playlist song music track podcast episode subtitle calendar event
        reminder alarm timer appointment meeting invite contact note list code script function bug branch repo server database query terminal test build pull request error
        cookie cache tabs history bookmark popup pop-up dialog box field form checkbox dropdown toolbar sidebar column pixel resolution network internet wi-fi connection laptop
        computer disk storage space memory battery cable drive clipboard selection cut copy draft signature template invoice receipt report letter essay article summary translation
        recipe flight hotel ticket booking subscription newsletter spam unread map directions weather forecast exchange currency search result address code zip archive recording
        voicemail transcript folder label layout border background logo colour color bold italic size tile widget portal comma emoji symbol capital
        shortcut keystroke directory mail homepage interface slideshow touchscreen outbox hyperlink ampersand router hardware trackball trackpad screenshots malware webmail superscript
        subscript notebook animation parser typeface misspelling soundtrack touchpad punctuation hyphen content excerpt emulator emoticon dashboard illustration documentary backend
        frontend documentation apostrophe overlay worksheet abbreviation workspace webinar ringtone workflow domain mode comment spacing cv resume budget contract agreement poster flyer
        brochure timesheet certificate package api endpoint variable class method thread log deadline-list synonym hashtag gif jpeg zip-file citation bibliography footnote appendix
        abstract thumbnail screensaver taskbar homescreen statement quote quotation inventory rows columns cells duplicates decimal percentage total average subtotal kilobyte megabyte
        gigabyte megabytes gigabytes firewall antivirus proxy plugin add-on url subfolder lyrics subtitles agenda timeline itinerary
        """)
    static let hNoun = set("""
        door kettle stove oven fridge plate cup glass spoon fork knife bowl pot pan dish dishes towel blanket pillow bed couch sofa chair bath shower toilet sink tap laundry washing
        clothes shirt trousers pants jersey jacket coat dress shoe shoes sock socks hat bag keys car bike bus taxi garage gate garden grass dog cat puppy kitten baby food dinner lunch supper
        breakfast pudding dessert snack bread milk cheese egg eggs meat chicken fish rice pasta soup salad sugar salt tea coffee beer wine water juice fruit apple banana sweets chocolate
        cake biscuit onion onions potato potatoes tomato school homework teacher class church hospital doctor nurse clinic pill pills medicine tablets shop market kitchen bathroom bedroom lounge garden street
        road house home toy toys ball remote wall floor ceiling cupboard drawer couch chair fence boot ladder curtain curtains lamp box shelf shed mat counter wine key glasses scissors pen paper bin queue seat teeth hair hands face nose mouth foot feet hand head finger tummy bum nappy pyjamas lego candle umbrella petrol traffic braai pizza curry
        desk bookcase tray closet jean flannel sweatshirt chin refrigerator doorway rug armchair porch cushion bottle suitcase pancake pancakes balcony dresser dishwasher dryer crib tablecloth
        sweater basement skirt sausage muffin mattress oatmeal custard samosa samosas overcoat cardigan bagel soda tub zipper vegetable vegetables scarf backpack gravy lace sandwich
        sandwiches fabric doughnut cabinet cabbage steak stew garlic noodle noodles diaper avocado scooter loaf plum burner roof tent sneaker sneakers sheets cereal pepper lemon strawberry
        pear pears peach grapes mango cucumber carrot carrots lettuce beans peas corn mealie pap porridge toast jam honey-jar butter margarine cream mince bacon ham lamb goat cow pig sheep
        horse bird birds driveway pavement staircase stairs apartment flat furniture blender microwave toaster heater iron plug-socket hose lawn weeds flowers bucket broom mop sponge soap
        shampoo toothbrush toothpaste comb perfume lipstick makeup necklace earrings ring handbag purse wallet bandage plaster ointment syrup cough fever knee elbow ankle leg legs arm arms
        shoulder shoulders belly stomach ear ears eye eyes tooth lips skin wheelchair crutches pram stroller swing slide-park playground pool beach picnic mosque funeral birthday-party
        waiter till cashier trolley petrol-station tyre tyres engine brakes seatbelt helmet luggage passport-control uniform blazer tie belt cap boots sandals slippers pyjama nightie apron
        """)
    static let kin = set("""
        mom dad daddy mother father mama papa granny grandma grandpa gran gogo nana uncle aunt auntie aunty cousin brother sister son daughter wife husband boyfriend girlfriend
        parents kid kids children child baby boys girls grandmother grandfather nephew niece twins neighbour neighbor neighbours neighbors family friend friends boss colleague
        stepmother stepfather stepson stepdaughter grandchild grandchildren grandson granddaughter granddad babysitter grandparents classmate teacher landlord fiance fiancee godmother
        nanny
        """)
    /// What people call each other.
    static let pet = set("""
        honey babe baby love darling sweetheart sweetie dear hun hon dude bro mate buddy pal guys folks everybody everyone boy boys girl girls kids lady ladies gentlemen madam ma'am sir
        oga bru boet sis daddy dad mom granny grandpa grandma gogo kiddo angel princess naughty silly auntie uncle doctor pastor officer driver waiter nurse yaar kitty love lovey bra my-dear
        """)
    static let feel = set("""
        tired hungry thirsty sick ill angry sad happy scared bored sleepy cold hot late drunk pregnant married divorced beautiful handsome gorgeous cute lovely proud sorry jealous lonely
        exhausted starving hurt hurts sore pain busy excited worried upset annoyed crazy lazy rude funny shy
        glad anxious impatient cranky numb dizzy moody grumpy nauseous
        """)
    static let curse = set("damn shit crap bloody hell fuck fucking stupid useless bastard rubbish junk voetsek ugh argh idiot idiotic freaking frigging flipping god's jesus goddamn dammit bugger hopeless piece hate")
    static let past = set("""
        went came said told was were had got took gave made saw did thought knew left met bought brought drove ate drank slept woke fell felt found kept lost paid ran sat spoke stood
        taught wore wrote won broke forgot spent sent called asked looked walked worked used wanted started stopped waited moved died married laughed cried dropped told became began hit heard
        """)
    private static let adj = set("""
        blue red green yellow black white grey gray orange pink purple brown big small large little long short new old good bad nice great best better next last right left wrong
        main whole entire valid certain specific particular various several single quick simple happy different own only upcoming bigger smaller longer shorter fancy proper
        """)

    /// The bare form of a word that may stand in the lists above only once: files -> file, turned -> turn.
    private static func stems(_ s: String) -> [String] {
        var o = [s]
        if s.hasSuffix("'s") { o.append(String(s.dropLast(2))) }
        if s.count > 3, s.hasSuffix("s") { o.append(String(s.dropLast())) }
        if s.count > 4, s.hasSuffix("es") || s.hasSuffix("ed") { o.append(String(s.dropLast(2))) }
        if s.count > 5, s.hasSuffix("ing") { let b = String(s.dropLast(3)); o.append(b); o.append(b + "e") }
        return o
    }
    private static func has(_ l: Set<String>, _ s: String) -> Bool { stems(s).contains { l.contains($0) } }
    /// Something Claude9 can be told to do.
    static func orders(_ s: String) -> Bool { cVerb.contains(s) || hVerb.contains(s) }
    /// Orders that are also things: "no sound", "stop words", "cloud storage".
    private static let thing = set("search print play call change match show access update reply answer list test build record post copy cut edit filter format google zoom help work watch start stop end break order book note text phone message mark check use try look move set run sign log switch lock drop round share split")
    /// An order at i, not a thing that is called the same.
    private static func order<C: RandomAccessCollection>(_ w: C, _ i: Int) -> Bool where C.Element == String, C.Index == Int {
        guard i < w.count else { return false }
        if w[i] == "do" { return i + 1 < w.count && ["it", "that", "this", "the", "them", "all"].contains(w[i + 1]) }
        guard orders(w[i]) else { return false }
        if !thing.contains(w[i]) { return true }
        guard i + 1 < w.count else { return false }
        let n = w[i + 1]
        return det.contains(n) || object.contains(n) || prep.contains(n) || ["up", "down", "off", "out", "back", "again"].contains(n) || cap(n)
    }
    private static func cap(_ s: String) -> Bool { app.contains(s) || day.contains(s) }
    private static func num(_ s: String) -> Bool { number.contains(s) || s.first?.isNumber == true }

    // MARK: Which language

    private static let foreign = set("""
        der das ist und nicht ich du wir ihr sie ein eine einen mit auf für von zu den dem mein dein kannst bitte mach öffne schließe wie warum wo heute morgen gut danke ja nein doch auch noch wetter
        le la les est et un une des du je tu il elle nous vous mon ma mes ton ta que qui quoi où pas pour avec dans sur ouvre ouvrir ferme merci bonjour s'il c'est qu'est j'ai demain aujourd'hui ça ce cette
        el los las es y una por para con mi tú su qué quién cómo dónde cuándo abre abrir cierra gracias hola mañana hoy está están muy pero más también favor puedes quiero necesito
        il lo gli di che è sono un'altra apri chiudi grazie ciao domani oggi per con non questo questa puoi voglio
        o os uma de do da em não você abra feche obrigado obrigada amanhã hoje isso muito
        het een ik jij je wij zijn niet maar ook van voor met naar deze dit kan wil graag dank alsjeblieft oop maak die nie ek jy hy sy ons hulle asseblief dankie môre vandag dit wat waar hoe
        ngiyabonga sawubona yebo cha vula vala manje namhlanje kusasa mina wena unjani ndiyabulela ewe hayi molo
        aap kya hai hain nahi mera meri tum karo kholo kaise kal aaj ke ki ko mein bahut jambo asante habari leo kesho fungua tafadhali ni ya wa na kwa
        och är det jag inte på till med som att för den ett tack hej öppna imorgon jeg ikke og er på til af hvad
        """)
    private static let english = set("""
        said get got would could should like know think time people year good some see other look only over also back after use work first well way even new want any these give day most us great little
        every single much many very really too never always still maybe because before between under around through while during without within own same few lot thing things something nothing anything everything
        someone nobody everybody left right long small big old young high next last early late still sure right wrong true part place case week month home house world life hand room water money name word story
        i'm i'll i've i'd you're you'll you've you'd he's she's it's we're we've we'll they're they've that's there's what's let's don't doesn't didn't can't won't isn't aren't wasn't weren't couldn't wouldn't shouldn't haven't hasn't
        been being had has have did does done went going gone came come take took make made put keep let tell told ask asked say says find found leave feel seem need try call goodnight hello morning night please sorry
        do die was me no to on so is am an a as he in at i it the of and my you your we be or but not don't with for this that what where how who when open please can go all more
        kind hat will war most fast hier not son sin come more one two all are by if up out off down again now then just about them they she him her his our some here there yes okay thanks thank
        """)
    /// Words of another language, or another script: nothing can be told from them here.
    private static func strange(_ w: [String]) -> Bool {
        var f = 0, e = 0, script = 0
        for s in w {
            if let c = s.unicodeScalars.first, c.value > 0x24F { script += 1; continue }
            let k = english.contains(s) || known(s)
            if k { e += 1 } else if foreign.contains(s) || s.unicodeScalars.contains(where: { $0.value > 0xBF && $0.value < 0x250 }) { f += 1 }
        }
        if script * 2 > w.count || (f > 0 && f >= e) || (f >= 3 && f * 2 > e) { return true }
        return e == 0 && w.count > 3 && NLLanguageRecognizer.dominantLanguage(for: w.joined(separator: " ")) != .english
    }
    private static func known(_ s: String) -> Bool {
        orders(s) || adj.contains(s) || feel.contains(s) || wh.contains(s) || aux.contains(s) || neg.contains(s) || conj.contains(s) || prep.contains(s) || number.contains(s) || day.contains(s) || has(cNoun, s) || has(hNoun, s)
            || kin.contains(s) || pet.contains(s) || pVerb.contains(s) || past.contains(s) || weights["w:" + s] != nil
    }

    // MARK: The name

    private static let sureName = set("claude claud")
    private static let soundName = set("clawed cloud clod clyde klaus clot klaud clawd cloude clode clore claus klaude clouds")
    private static let nineName = set("nine nein 9")
    private static func isName(_ s: String) -> Bool { sureName.contains(s) || soundName.contains(s) || nineName.contains(s) }
    /// Said before the name and dropped with it.
    private static let hello = phrases("hey|hi|hello|okay|so|um|uh|er|right|yo|good morning|good afternoon|good evening|morning|listen|eh|oh|ah|please|well|excuse me|hey there|hi there|hello there|oi|dear|all right|hmm|look|hallo|say|psst|okay so|um okay")
    /// Said before the name and kept.
    private static let kept = phrases("yes|no|no no|thanks|thank you|thank you so much|thanks a lot|good night|goodnight|bye|goodbye|bye bye|and|but|now|also|then|and then|actually|sorry|stop|wait|wait wait|hold on|hang on|one second|one moment|one minute|just a second|just a moment|go on|go ahead|never mind|never-mind|carry on|continue|yes please|no thanks|no wait|cancel|okay thanks|okay thank you|not you|okay now|so now|come on|great|perfect|nice|cool|okay stop|no stop|well done|not now")
    private static let their = set("""
        said says told tells is was has had will would might may must should does did went came goes comes gets got gave gives made makes wants wanted needs needed thinks thought knows knew likes loves
        uses used works helps looks seems isn't wasn't doesn't didn't won't hasn't wouldn't can't cannot couldn't who's never always usually often deleted sent wrote ran broke forgot left lives lived took
        keeps kept found finds asks calls called says writes and or from of himself herself itself also bought sold met saw told
        still already actually really just probably even apparently can could
        """)
    /// "Claude said ...", "Claude and Marie ...", "Claude is coming": he is spoken about. `w` begins after the name.
    private static func about(_ w: ArraySlice<String>) -> Bool {
        guard let a = w.first else { return false }
        let r = Array(w), b = r.count > 1 ? r[1] : "", c = r.count > 2 ? r[2] : ""
        switch a {
        case "is", "was", "are", "were", "isn't", "wasn't", "has", "hasn't":
            if (a == "are" || a == "were") && ["you", "we", "they", "these", "those", "the"].contains(b) { return false }
            if b == "my" || b == "your", r.count == 3, has(kin, c) { return true }
            if ["it", "there", "this", "that", "my", "your", "anyone", "anybody", "everything", "someone", "any", "today", "tomorrow"].contains(b) { return false }
            return !(b == "the" && r.count > 3 && !["best", "worst", "one", "only", "guy", "man", "name", "reason", "boss", "kind", "new", "most", "first", "last"].contains(c))
        case "did", "does", "do", "will", "would", "can", "could", "should", "may", "might", "must", "have", "had", "didn't", "doesn't", "won't", "can't", "couldn't", "wouldn't":
            if a == "have" && ["a", "another"].contains(b) { return false }
            if ["you", "i", "we", "it", "they", "he", "she", "my", "anyone", "anybody", "someone", "this", "these", "please"].contains(b) || b.isEmpty { return false }
            if b == "the" || b == "that" { return !["finish", "work", "open", "close", "load", "arrive", "go", "come", "save", "print", "send", "stop", "start", "look", "mean", "say", "fit", "help", "again"].contains(r.last!) }
            return !(["can", "could", "will", "would"].contains(a) && b == "you")
        case "and", "or": return !["now", "then", "also", "please", "can", "could", "open", "close"].contains(b)
        case "just", "actually", "also", "still", "really", "already", "even", "never", "probably":
            if a == "never", b == "mind" { return false }
            if a == "actually" || a == "just" || a == "also" { return about(r[1...]) }
            return true
        case "which":           // "Claude which tab was it in" asks, "Claude which is quite good at that" tells
            return b.isEmpty || (finite.contains(b) || aux.contains(b)) && !["the", "better", "best", "bigger", "cheaper", "newer", "right", "closer", "shorter", "faster", "newest", "biggest", "cheapest", "latest"].contains(c)
        case "like", "love", "need", "embed", "speed", "feed", "red": return false
        default: return their.contains(a) || (a.count > 4 && a.hasSuffix("ed") && !["need", "speed", "indeed", "embed", "proceed", "hundred"].contains(a))
        }
    }
    private static let intro = set("a an the my your his her our their this that saint st mister mr mrs miss ms doctor uncle auntie cousin brother jean jean-claude monsieur old little poor big google blood dark white black grey rain storm private public adobe creative icloud soundcloud every no any each called named to with about for from by of at than and or like as called is was it's that's i'm who's he's via use using uses used trust ask asked asking tell told telling call calling know knew meet met see saw text email phone love loves hate hates have has had got need want try tried trying say said get find open install search draw add type write make thank jean between then point mushroom storm twenty thirty forty fifty sixty seventy eighty ninety")
    private static let counted = set("page number chapter grade row line version room seat terminal gate channel step item size volume level bed question part episode season slide table figure column tab windows photo hundred thousand point past until till before after around about option exactly nearly almost season lane platform flight formula route apartment flat unit house zero one two three four five six seven eight nine ten")

    static func named(_ text: String) -> Named? {
        // Only the ends are looked at; the rest is given back as it came.
        let long = text.utf8.count > 3000
        let head = long ? String(text.prefix(400)) : text
        let w = words(head), s = w.map(\.s), n = s.count
        guard n > 0 else { return nil }
        for i in 0..<min(4, n) where isName(s[i]) {
            let lead = once(Array(s[0..<i])).joined(separator: " ")
            let drop = lead.isEmpty || hello.contains(lead), keep = kept.contains(lead)
            guard drop || keep else { break }
            var j = i + 1
            while j < n, sureName.contains(s[j]) || (nineName.contains(s[j]) && sureName.contains(s[i])) { j += 1 }   // "Claude Claude", "Claude nine"
            if s[i] == s[j - 1], j < n, ["my"].contains(s[j]), j + 1 < n, ["friend", "dear", "man", "boy", "buddy"].contains(s[j + 1]) { j += 2 }
            let after = s[j...], sure = sureName.contains(s[i])
            if sure ? about(after) : !callsOn(s, i, j, lead) { break }
            var rest = after.isEmpty ? "" : String(text[text.index(text.startIndex, offsetBy: head.distance(from: head.startIndex, to: w[j].at.lowerBound))...])
            if keep { rest = head[w[0].at.lowerBound..<w[i - 1].at.upperBound] + (rest.isEmpty ? "" : " " + rest) }
            return Named(rest: tidy(rest), sure: sure)
        }
        // At the end: "open Safari Claude", "translate it Claude please".
        let foot = long ? String(text.suffix(400)) : text
        let e = long ? words(foot) : w, t = long ? e.map(\.s) : s
        guard var k = t.lastIndex(where: { !["please", "thanks", "now", "okay"].contains($0) }), k > 0 else { return nil }
        if k > 2, t[k] == "you", ["will", "would", "thank"].contains(t[k - 1]), isName(t[k - 2]) { k -= 2 }
        guard isName(t[k]) else { return nil }
        if k > 1, nineName.contains(t[k]), sureName.contains(t[k - 1]) { k -= 1 }
        let sure = sureName.contains(t[k])
        if k == 2, be.contains(t[0]) { return nil }                       // "is that Claude"
        let after = k + 1
        while k > 1, ["hey", "okay", "hello"].contains(t[k - 1]) { k -= 1 }
        let before = Array(t[..<k]), p = t[k - 1]
        if intro.contains(p) {
            // "what does it say Claude", "open that Claude", "send the email Claude" call; "I asked Claude", "the baby Claude" do not
            let said = ["say", "need", "want", "mean"].contains(p) && before.contains { ["does", "do", "did"].contains($0) } && !(k > 1 && ["you", "they", "we", "people"].contains(t[k - 2]))
            let noun = k > 1 && has(cNoun, p) && (det.contains(t[k - 2]) || prep.contains(t[k - 2]) || det.contains(k > 2 ? t[k - 3] : ""))
            let that = (p == "that" || p == "this") && (sure || k > 1 && (orders(t[k - 2]) || prep.contains(t[k - 2]))) || (p == "was" || p == "is") && before.contains { wh.contains($0) } && k > 2 && sure && ["it", "that", "this", "he", "she"].contains(t[k - 2])
            guard said || noun || that || p == "point" && sure else { return nil }
        }
        if p == "in" || p == "on" {
            guard k > 1, before.contains(where: { ["log", "sign", "zoom", "turn", "switch", "go", "carry", "hold", "hang", "come", "type", "fill", "plug", "move", "leave", "keep"].contains($0) }) else { return nil }
        }
        if !sure {
            let first = before.first { !filler.contains($0) && !["okay", "so", "now", "and", "please", "no", "yes"].contains($0) } ?? ""
            let core = before.joined(separator: " ")
            let asks = order(before, before.firstIndex(of: first) ?? 0) || orders(first) || wh.contains(first) || ["can", "could", "would", "will"].contains(first)
            guard asks || stops.contains(core) || waits.contains(core) || goes.contains(core) || scraps.contains(core) else { return nil }
            if nineName.contains(t[k]) {
                if num(p) || counted.contains(p) || counted.contains(p + "s") || prep.contains(p) || be.contains(p) { return nil }
                if ["make", "set", "type", "write", "enter", "press", "dial", "change", "add", "put", "say", "count", "pick", "choose"].contains(first) { return nil }
                // "play song nine": a thing with nothing before it is being counted
                if !stops.contains(core), !["please", "it", "that", "this", "them", "again", "up", "down", "off", "out", "back", "me", "there"].contains(p),
                   !before.dropLast().suffix(4).contains(where: { det.contains($0) || prep.contains($0) }) { return nil }
            }
        }
        var rest = String(foot[..<e[k].at.lowerBound])
        if long { rest = String(text.dropLast(foot.distance(from: e[k].at.lowerBound, to: foot.endIndex))) }
        if after < e.count, !(nineName.contains(t[after]) && after + 1 == e.count) { rest = tidy(rest) + " " + foot[e[after].at.lowerBound...] }
        return Named(rest: tidy(rest), sure: sure)
    }
    private static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while let c = t.first, ",.;:-\u{2013}\u{2014}".contains(c) { t.removeFirst(); t = t.trimmingCharacters(in: .whitespaces) }
        while let c = t.last, ",;:-\u{2013}\u{2014}".contains(c) { t.removeLast(); t = t.trimmingCharacters(in: .whitespaces) }
        return t
    }
    /// A word that only sounds like the name counts when what follows is said to somebody: "cloud open the settings", not "cloud storage is full".
    private static func callsOn(_ s: [String], _ i: Int, _ j: Int, _ lead: String) -> Bool {
        let nine = nineName.contains(s[i]), greeted = ["hey", "hi", "hello", "yo", "hey there", "thank you", "thanks", "good morning", "good night", "listen"].contains(lead)
        guard j < s.count else { return greeted || (lead.isEmpty ? !nine : lead != "one" && !nine && lead != "and" && lead != "but") || (nine && lead == "okay") }
        let a = s[j], b = j + 1 < s.count ? s[j + 1] : ""
        if about(s[j...]) || be.contains(b) || ["will", "has", "had"].contains(b) { return false }
        if order(s, j) || (orders(a) && !nine && !["storage", "drive"].contains(b) && s.count > j + 1) { return true }
        let r = s[j...].joined(separator: " ")
        if stops.contains(r) || waits.contains(r) || goes.contains(r) || scraps.contains(r) || r.hasPrefix("never mind") { return true }
        if ["can", "could", "would", "will", "do", "did", "are"].contains(a) { return ["you", "i", "we"].contains(b) }
        if wh.contains(a) { return true }
        // "cloud in the spreadsheet there is a", not "cloud in the sky"
        if !nine, ["in", "on", "at", "under"].contains(a), det.contains(b), j + 2 < s.count, has(cNoun, s[j + 2]) || ["top", "bottom", "left", "right", "first", "second", "last", "next"].contains(s[j + 2]) { return true }
        if greeted { return !(nine && (has(cNoun, a) || num(a) || ["people", "of", "out", "o'clock", "times", "months", "years", "days", "hours", "minutes"].contains(a))) && !["storage", "drive", "computing"].contains(a) }
        if nine { return false }
        return ["i", "i'm", "i'd", "i've", "please", "no", "yes", "not", "is", "it's", "there's", "that's", "now", "the", "this", "um", "actually", "let's", "kindly", "just"].contains(a) && !(a == "the" && s.count > j + 6)
    }

    // MARK: Thinking out loud

    private static let mull = phrases("""
        let me see|let me think|let me just think|let's see|now let me see|let me have a think|so|okay so|right so|well|well so|so well|so anyway|anyway|like|you know|i mean|the thing is|so basically|basically
        |where was i|what was it|what was it again|what was it called|what was the name of that|what's the word|what's it called|how do i say this|how do i put this|how shall i put this|how should i say this|how do i put it|how can i say this
        |now then|now|and|but|then|and then|so then|and so|okay now|right now then|so yes|okay well|well okay|let me think about it|let me think about this|how do you say|how do you say it|what do you call it|what do you call that
        |i'm thinking|just thinking|thinking|give me a second to think|what else|what now|so the thing is|so what was it|what am i looking for|what was i saying|what was i doing|hang on what was it|so let me see|so let me think|okay let me see|okay let me think|well let me see|and also|also|or|because
        """)
    static func thinking(_ text: String) -> Bool {
        if text.utf8.count > 200 { return false }
        let s = words(text).map(\.s).filter { !filler.contains($0) }
        return s.isEmpty ? !text.contains(where: { $0.isLetter == false && !$0.isWhitespace && !$0.isPunctuation }) : mull.contains(once(s).joined(separator: " "))
    }
    /// "stop stop stop" -> "stop", "hold on hold on" -> "hold on"
    private static func once(_ s: [String]) -> [String] {
        guard s.count > 1 else { return s }
        for k in 1...max(1, s.count / 2) where s.count % k == 0 && s.indices.allSatisfy({ s[$0] == s[$0 % k] }) { return Array(s[..<k]) }
        return s
    }

    // MARK: Steering words

    private static let stops = phrases("""
        stop|stop it|stop that|stop this|stop there|stop right there|stop immediately|stop at once|stop what you're doing|stop what you are doing|stop doing that|stop doing this|stop doing it|just stop it|just stop
        |stop talking|stop typing|stop clicking|stop reading|stop writing|stop scrolling|stop working|stop searching|stop moving|stop speaking|stop listening|stop everything|stop all of it|stop all of that|stop the whole thing|stop all that
        |cancel|cancel that|cancel it|cancel this|cancel everything|cancel all of that|cancel the whole thing|cancel what you're doing|abort|abort that|abort it|abort this|halt|quit it|quit that|cut it out|cut that out|knock it off
        |enough|that's enough|that is enough|that's quite enough|that'll do|that will do|that's enough for now|that's enough for today|it's enough|enough of that|don't|don't do that|don't do it|don't do this|do not do that|please don't
        |end it|end it there|end that|leave it|leave that|leave it now|drop it|shut up|be quiet|quiet|silence|shush|hush|whoa|whoa stop|i said stop|i said stop it|i said enough|i told you to stop|i want you to stop|i need you to stop|you have to stop|you must stop|you need to stop
        |you can stop|you can stop there|you can stop that|you should stop|can you stop|can you stop it|can you stop that|can you stop there|could you stop|could you stop that|will you stop|will you stop it|would you stop|would you stop that|can we stop|let's stop|let's stop there|let's stop here
        |stop stop it|stop don't|don't stop it|time to stop|no more|stop the task|stop the job|stop what you do|stop you|stop your work|hands off|stand down|stop doing what you're doing|don't touch anything|don't touch it stop|kill it|make it stop
        """).subtracting(["no more", "kill it", "don't stop it"])
    private static let waits = phrases("""
        wait|wait up|wait there|wait first|wait small|hold on|hold up|hang on|hang fire|hang on there|hold it|hold it there|hold it right there|hold that thought|hold your horses|just hold on|just hang on|just wait|please hold|please hold on
        |bear with me|not yet wait|not so fast|let me finish|please let me finish|i'm not finished|i'm not done|i'm still talking|i am still talking|i'm still thinking|i wasn't finished|i wasn't done|let me finish talking|let me finish first
        |pause|pause that|pause it|pause this|pause there|pause everything|slow down|not so quick|easy|easy now|stay there|hold on let me think|hold on let me see|give me time|can you wait|could you wait|you have to wait|can you hold on|could you hold on|can you pause|could you pause
        """).subtracting(["easy"])
    private static let goes = phrases("""
        go|go on|go on now|go ahead|continue|carry on|keep going|keep at it|keep it up|resume|proceed|go for it|do go on|as you were|back to work|back to what you were doing|go back to what you were doing|pick up where you left off|pick it up where you left off
        |continue where you left off|carry on where you left off|carry on where you were|continue where you were|carry on with what you were doing|continue with what you were doing|continue what you were doing|resume what you were doing|carry on as you were|carry on with that|continue with that|carry on with it|continue with it
        |continue from there|carry on from there|go on from there|keep working|keep doing that|keep doing what you're doing|don't stop keep going|don't stop go on|don't stop carry on|don't stop continue|please do go on|get on with it|get back to it|go right ahead|please go right ahead
        |you can go|you can proceed|let's go on|let's continue|let's carry on|let's keep going|go on with it|go on with that|go on with what you were doing|start again where you left off|unpause
        """).subtracting(["you can go"])
    private static let scraps = phrases("""
        scratch that|scratch it|scratch all that|scrap that|scrap it|scrap all that|scrap all of that|scrap the whole thing|strike that|never mind|never-mind|never mind that|never-mind that|never mind then|never mind about that|never mind about it|never mind it's okay|never mind it's fine
        |forget it|forget that|forget this|forget about it|forget about that|just forget it|just forget about it|forget i said anything|forget i said that|forget i asked|forget what i said|forget what i just said|forget the last thing i said|forget all that|forget all of that|forget everything i said|forget the whole thing
        |ignore that|ignore it|ignore this|ignore what i said|ignore what i just said|ignore me|just ignore me|just ignore that|ignore the last thing i said|ignore the last thing|ignore the last one|ignore that last bit|ignore that last part|ignore the last bit|ignore the last part|ignore the last sentence|forget the last part|forget the last bit|forget that last bit|it's no longer needed|that's no longer needed|ignore all that|disregard that|disregard|disregard it|disregard what i said|disregard that last one|disregard the last thing i said|don't mind me
        |don't worry about it|don't worry about that|don't bother|don't bother with it|don't bother with that|doesn't matter|it doesn't matter|that doesn't matter|it doesn't matter anymore|it doesn't matter any more|doesn't matter anymore|it does not matter|no longer needed|not needed anymore|it's not needed anymore
        |leave it never mind|leave it it's fine|leave it it's okay|leave it it doesn't matter|drop that idea|drop that|drop the idea|skip it|skip that|let's not bother|let's not|let's forget it|let's forget that|let's leave it|i changed my mind|i've changed my mind|changed my mind|let it go
        |i wasn't talking to you|wasn't talking to you|i'm not talking to you|not talking to you|i was not talking to you|that wasn't for you|that was not for you|that's not for you|this isn't for you|it wasn't for you|wasn't for you|not you|not for you|that wasn't meant for you|i didn't mean you|i don't mean you|i was talking to someone else|i was talking to somebody else|i'm talking to someone else|i don't need it anymore|i don't need that anymore|i don't need it any more
        |take that back|i take that back|i take it back
        """).subtracting(["i changed my mind", "skip it"]).union(["i changed my mind", "skip it"])
    /// Small words around a steering word that change nothing.
    private static let soft = set("um uh er ah hmm eh oh okay hey oi right so yes no sorry please well now whoa man look listen yo nine sure fine great perfect nice good cool")
    private static let softEnd = set("please thanks now okay already then man oh hey bro dude immediately yes right eh hmm um uh thank-you sir abeg")
    private static let units = set("second seconds sec secs minute minutes min moment moments bit tick while mo jiffy little")

    /// "a second", "for one minute please", "a moment to think"
    private static func while_(_ s: ArraySlice<String>) -> Bool {
        var r = s
        if r.first == "for" { r = r.dropFirst() }
        if r.first == "just" { r = r.dropFirst() }
        if r.first == "half" || r.first == "another" { r = r.dropFirst() }
        guard let a = r.first else { return false }
        if ["a", "one", "two", "few", "couple"].contains(a) { r = r.dropFirst() } else if s.first == a { return false }
        while let x = r.first, ["quick", "little", "few", "couple", "of", "small"].contains(x), r.count > 1 { r = r.dropFirst() }
        guard let u = r.first, units.contains(u) else { return false }
        r = r.dropFirst()
        if r.isEmpty { return true }
        let t = r.joined(separator: " ")
        return ["to think", "to finish", "longer", "more", "there", "first", "i'm thinking", "let me think", "i need to think", "let me see", "let me check", "while i think", "okay"].contains(t) || t.hasPrefix("let me ") || (t.hasPrefix("i'm ") && r.count < 6) || t.hasPrefix("i need to ") || t.hasPrefix("i have to ")
    }

    static func cue(_ text: String) -> Cue { steering(named(text)?.rest ?? text).cue }

    /// The cue in a text without the name, and whether it is nothing but that: "wait" is, "wait the page is still loading" says more.
    private static func steering(_ base: String) -> (cue: Cue, bare: Bool) {
        guard base.utf8.count < 400 else { return (.none, true) }
        let w = words(base)
        let s = w.map(\.s)
        guard !s.isEmpty, s.count <= 45 else { return (.none, true) }
        // The bare core, without the small words around it.
        var a = 0, b = s.count
        if b > 2, s[0] == "all", s[1] == "right" { a = 2 }
        while a < b - 1, soft.contains(s[a]) { a += 1 }
        while b > a + 1 {
            if b > a + 2, s[b - 1] == "you", s[b - 2] == "thank" { b -= 2 }
            else if b > a + 2, ["now", "today"].contains(s[b - 1]), s[b - 2] == "for" { b -= 2 }
            else if softEnd.contains(s[b - 1]) { b -= 1 } else { break }
        }
        // "stop it you two", "wait boys": several are spoken to, and there is only one Claude9
        if b - a > 1, crowd.contains(s[s.count - 1]) && (s.count - a < 4 || s[s.count - 2] == "you") || s.count - a > 2 && s[s.count - 2] == "you" && ["two", "three", "four", "lot", "all"].contains(s[s.count - 1]) { return (.none, false) }
        if let c = exact(once(Array(s[a..<s.count]))) ?? exact(s) { return (c, true) }
        var core = once(Array(s[a..<b]).filter { $0 != "please" })
        if core.first == "just", core.count > 1 { core.removeFirst() }
        if let c = exact(core) { return (c, true) }
        if core.count > 2, core[0] == "you", core[1] == "know", core[2] == "what", let c = exact(Array(core.dropFirst(3))) { return (c, true) }
        if core.first == "actually" || core.first == "sorry", let c = exact(Array(core.dropFirst())), c == .scrap || c == .stop { return (c, true) }
        // "no no no stop": the last of several counts
        if core.count > 1, core.count < 5, let c = exact(once(core.filter { !soft.contains($0) })) { return (c, true) }
        if keepOff(core) { return (.stop, true) }
        if scraps(core) { return (.scrap, false) }
        if let i = corrected(s, base, w) { return (.correction(tail(base, w, i)), false) }
        return (tailed(core), false)
    }
    private static let crowd = set("boys girls kids children guys everybody everyone folks ladies gentlemen")
    /// "don't click that", "don't send it yet": what it is just about to do. With a thing named ("don't delete the photos") it is a wish like any other.
    private static func keepOff(_ c: [String]) -> Bool {
        var r = c[...]
        if r.first == "don't" { r = r.dropFirst() } else if r.count > 2, r.starts(with: ["do", "not"]) { r = r.dropFirst(2) } else { return false }
        guard let v = r.first, doing.contains(v), v != "read", v != "write" else { return false }
        r = r.dropFirst()
        if r.first == "on" { r = r.dropFirst() }
        guard let o = r.first, ["it", "that", "this", "them", "those", "there", "anything"].contains(o) else { return false }
        r = r.dropFirst()
        if r.first == "one" || (r.first == "button" && v != "open") { r = r.dropFirst() }
        return r.isEmpty || ["yet", "again", "now", "just yet"].contains(r.joined(separator: " "))
    }
    /// What Claude9 may be in the middle of when it is told to stop, wait or leave it.
    private static let doing = set("click type scroll read write search open close delete copy paste move download upload print select drag change edit rename save send press submit post remove replace overwrite install run tap start highlight reply book order format translate play")
    /// "forget the email", "never mind the spreadsheet for now", "scratch that idea": a job is dropped. Not "never mind the rain", "forget the milk".
    private static func scraps(_ c: [String]) -> Bool {
        var r = c[...]
        guard c.count > 2, c.count < 16 else { return false }
        let only = r.first == "scratch"
        if r.first == "scratch" || r.first == "scrap" || r.first == "forget" || r.first == "never-mind" { r = r.dropFirst() }
        else if r.starts(with: ["never", "mind"]) { r = r.dropFirst(2) } else { return false }
        if r.first == "about" { r = r.dropFirst() }
        guard let d = r.first, d == "that" || d == "this" || !only && ["the", "my", "those", "these"].contains(d) else { return false }
        r = r.dropFirst()
        var part = false
        if !only, r.count > 1, ["last", "whole", "other"].contains(r.first!) { r = r.dropFirst(); part = ["bit", "part", "thing", "one", "sentence", "idea"].contains(r.first!) }
        var thing = false
        for _ in 0..<2 where r.first.map({ (has(cNoun, $0) || ["idea", "plan", "search", "job", "task", "question", "translation", "booking"].contains($0) || part) && !["network", "internet", "connection", "wi-fi", "password", "password", "weather", "forecast", "trash", "bin", "bus", "message"].contains($0) }) == true { thing = true; part = false; r = r.dropFirst() }
        guard thing else { return false }
        let j = r.joined(separator: " ")
        return r.isEmpty || ["for now", "for today", "then", "now", "instead", "completely", "altogether"].contains(j) || clause(r) && !["i want", "i need", "i'd like", "i meant", "you"].contains { (j + " ").hasPrefix($0 + " ") }
    }
    /// Words that begin a sentence of their own: "I'm on the phone", "the page isn't loaded", "there's somebody at the door".
    private static func clause(_ r: ArraySlice<String>) -> Bool {
        guard let a = r.first, r.count > 1 else { return false }
        if a.contains("'"), begins.contains(a) { return true }
        if ["i", "you", "he", "she", "it", "we", "they", "there"].contains(a) { return true }
        if ["this", "that", "these", "those"].contains(a), let b = r.dropFirst().first, finite.contains(b) || neg.contains(b) { return true }
        guard det.contains(a) || ["somebody", "someone", "something", "nothing", "nobody"].contains(a) else { return false }
        for w in r.dropFirst(a.hasPrefix("some") || a.hasPrefix("no") ? 1 : 2).prefix(4) {
            if conj.contains(w) || begins.contains(w) { return false }
            if finite.contains(w) || neg.contains(w) || past.contains(w) { return true }
        }
        return false
    }
    private static let begins = set("i'm i've i'll i'd you're you've you'll it's it'll that's that'll there's he's she's we're we've we'll they're they've they'll here's somebody's someone's what's")

    private static func exact(_ c: [String]) -> Cue? {
        guard !c.isEmpty, c.count < 14 else { return nil }
        if let x = one(c) { return x }
        let two = c.count > 2 ? c[0] + " " + c[1] : ""
        // "can you wait a second", "go ahead and continue"
        if ["can you", "could you", "would you", "will you", "i said", "you can", "you should", "go ahead", "i need", "i want"].contains(two) {
            var r = Array(c[2...])
            if two == "go ahead" || two.hasPrefix("i ") { guard r.count > (two == "go ahead" ? 1 : 2), r[0] == (two == "go ahead" ? "and" : "you") || two == "i said" else { return nil }; if two != "i said" { r.removeFirst(two == "go ahead" ? 1 : 2) } }
            if let x = one(r), x != .scrap || two == "can you", x != .stop || ["stop", "cancel", "be", "abort", "halt", "shut"].contains(r[0]) { return x }
        }
        // two of them: "it doesn't matter forget it", "wait stop"
        for k in 1..<max(1, c.count) where c[k - 1] != "don't" && c[k - 1] != "not" {
            if let y = one(once(Array(c[k...]))), let x = one(once(Array(c[..<k]))) { return x == .stop && y != .goOn ? .stop : y }
        }
        return nil
    }
    private static func one(_ c: [String]) -> Cue? {
        guard !c.isEmpty, c.count < 10 else { return nil }
        let j = c.joined(separator: " ")
        if stops.contains(j) { return .stop }
        if waits.contains(j) { return .wait }
        if goes.contains(j) { return .goOn }
        if scraps.contains(j) { return .scrap }
        if ["wait", "pause", "stay"].contains(c[0]), while_(c[1...]) || (c[0] == "stay" && c.count > 2 && while_(c[2...])) { return .wait }
        if c.count > 2, ["hold on", "hang on", "hold up", "slow down", "stay there"].contains(c[0] + " " + c[1]), while_(c[2...]) { return .wait }
        if c.count > 3, c[0] == "bear", c[1] == "with", while_(c[3...]) { return .wait }
        if c.count > 2, c[0] == "give", while_(c[(c[1] == "me" ? 2 : 1)...]) { return .wait }
        if c.count > 2, ["pause that", "pause it", "pause this"].contains(c[0] + " " + c[1]), while_(c[2...]) || c[2...].joined(separator: " ") == "for now" { return .wait }
        if while_(c[...]), !c.contains("bit"), !c.contains("little") { return .wait }
        return nil
    }
    /// A steering word with a reason after it: "wait let me check something", "never mind I found it", "I'm back carry on".
    private static func tailed(_ c: [String]) -> Cue {
        guard c.count > 1, c.count < 16 else { return .none }
        let j = c.joined(separator: " ") + " "
        func after(_ l: [String]) -> String? { for h in l where j.hasPrefix(h + " ") { return String(j.dropFirst(h.count + 1)) }; return nil }
        func starts(_ r: String, _ l: [String]) -> Bool { l.contains { r.hasPrefix($0 + " ") } }
        if let r = after(["never mind", "never-mind", "forget it", "scratch that", "forget that", "ignore that"]) {
            let kind = j.hasPrefix("never") || j.hasPrefix("scratch") || j.hasPrefix("ignore")
            if starts(r, ["i'll", "i found", "i got", "i did", "i've", "i can", "i see", "i figured", "i have it", "i will", "it's okay", "it's fine", "it's done", "it's not important", "it works", "it worked", "found it", "got it", "about", "all of that", "all that", "that was"]), kind || c.count < 7 { return .scrap }
            if clause(c.dropFirst(j.hasPrefix("never-mind") ? 1 : 2)), !starts(r, ["i want", "i need", "i'd like", "i meant", "i said", "you", "he", "he's", "she", "she's", "they", "they're"]) { return .scrap }
            if starts(r, ["i was talking to", "i wasn't talking", "that wasn't for you", "not you", "it was nothing", "doesn't matter", "it doesn't matter", "forget it", "never mind"]) { return .scrap }
        }
        if starts(j, ["i was talking to my", "i was just talking to my", "i was talking to someone"]), c.count < 9, last(c) == nil { return .scrap }
        if starts(j, [ "that wasn't for you", "i wasn't talking to you", "i'm not talking to you", "not you i", "not you i'm"]), c.count < 11 { return .scrap }
        if c.count > 3, starts(j, ["it doesn't matter", "doesn't matter", "don't worry about it", "don't bother"]), starts(String(j.dropFirst(j.hasPrefix("it") ? 18 : j.hasPrefix("doesn") ? 15 : j.hasPrefix("don't w") ? 21 : 13)), ["i'll", "i found", "i've", "never mind", "leave", "it's", "i got"]) { return .scrap }
        let on = ["go on", "continue", "carry on", "go ahead", "keep going", "resume", "proceed"]
        // "you can continue now", "I'm back carry on"
        for h in on where j.hasSuffix(" " + h + " ") {
            let l = String(j.dropLast(h.count + 2))
            if ["you can", "you may", "you could", "you should", "you must", "you're free to", "can you", "could you", "would you", "i want you to", "just", "you can just", "you may now", "you can now",
                "i'm done", "i'm back", "i'm ready", "i'm finished", "i'm done now", "i'm back now", "i'm ready now", "i'm here", "i'm here now", "it's fine", "that's fine", "it's okay", "that's okay", "all good", "it's all good", "that's good", "that's right", "looks good", "sounds good", "good", "great", "perfect", "nice", "fine", "never mind", "that was nothing", "it was nothing", "no problem", "don't stop", "ignore me", "ignore that", "sorry about that", "i didn't mean to stop you", "don't mind me", "i'm listening",
                "okay i'm done", "that's it", "do", "then", "it's nothing"].contains(l) { return .goOn }
        }
        if let r = after(on + ["you can " + on[0], "you can continue", "you can carry on", "you can go ahead", "you may continue", "you can keep going"]) {
            if starts(r, ["i'm listening", "i'm here", "i'm with you", "you're doing", "that's good", "that's fine", "that's right", "that's great", "it's fine", "it's good", "it looks good", "looking good", "looks good", "i'm back", "i'm done", "don't mind me", "with what you", "where you", "from where you", "as you were", "i like it", "it's okay", "don't stop", "never mind", "ignore me", "with the task", "with your work", "with your task", "like that", "just like that", "doing what", "the way you were"]),
               !r.hasPrefix("like that") || c.count < 5 { return .goOn }
            // "carry on with the spreadsheet", "go ahead and send the mail": few words more, and nothing of the house in them
            let l = r.split(separator: " ").map(String.init), home = l.contains { hNoun.contains($0) || kin.contains($0) || pet.contains($0) || pVerb.contains($0) }
            if l.count > 1, l.count < 6, !home, l[0] == "with" && (det.contains(l[1]) || has(cNoun, l[1])) && !l.contains("and") || l[0] == "and" && doing.contains(l[1]) && l.count > 2 && l[1] != "start" && l[1] != "play" { return .goOn }
        }
        // "stop I'll do it myself", "stop scrolling I found it"; not "stop it you're tickling me", "stop pulling the cat's tail"
        if var k = ["stop", "whoa", "halt"].contains(c[0]) ? 1 : j.hasPrefix("cancel that ") ? 2 : nil {
            while k < c.count, c[k] == "stop" || c[k] == "whoa" { k += 1 }
            var r = c[k...], act = false
            if c[0] == "stop", let v = r.first, v.hasSuffix("ing"), stems(v).contains(where: { doing.contains($0) }) || ["clicking", "scrolling", "typing", "dragging", "looking", "working", "talking"].contains(v), v != "playing" {
                r = r.dropFirst(); act = true
                while let x = r.first, x == "out" || x == "all" { r = r.dropFirst() }
                if let x = r.first, ["it", "that", "this", "them", "there", "here", "everything", "so"].contains(x), !(r.count > 1 && has(cNoun, r[r.startIndex + 1])) { r = r.dropFirst() }
                else if let x = r.first, det.contains(x), r.count > 1, has(cNoun, r[r.startIndex + 1]) || r[r.startIndex + 1] == "mouse" { r = r.dropFirst(2) }
                while let x = r.first, ["out", "now", "aloud", "loud", "fast", "again", "for"].contains(x) { r = r.dropFirst() }
                if r.isEmpty { return .stop }
            } else if c[0] == "stop", k == 1, let x = r.first, x == "it", r.count > 1, !finite.contains(r[r.startIndex + 1]) { r = r.dropFirst() }
            else if c[0] == "stop", k == 1, let x = r.first, x == "that" || x == "this" { act = true; if !clause(r) || r.count > 1 && !finite.contains(r[r.startIndex + 1]) && !neg.contains(r[r.startIndex + 1]) { r = r.dropFirst() } }
            // "stop the search I already know"
            else if c[0] == "stop", r.count > 3, r.first == "the", has(cNoun, r[r.startIndex + 1]) || r[r.startIndex + 1] == "search", clause(r.dropFirst(2)), !finite.contains(r[r.startIndex + 2]) { r = r.dropFirst(2); act = true }
            let body = c.contains { ["hurting", "tickling", "scaring", "embarrassing", "annoying", "pushing", "squashing", "pulling", "hitting", "fighting", "crying"].contains($0) || kin.contains($0) || pet.contains($0) || hNoun.contains($0) && !["key", "keys", "box", "head", "bus", "bin", "paper", "hand", "hands"].contains($0) }
            if !body, clause(r) || ["wrong", "don't", "no", "not", "everything", "right"].contains(r.first ?? "") || r.starts(with: ["what", "are", "you", "doing"]) || (r.first == "what" && r.dropFirst().first == "you're") { return .stop }
            if act, !body, r.isEmpty { return .stop }
        }
        if starts(j, ["stop everything", "stop what you're doing", "stop what you are doing", "you can stop", "that's enough", "that'll do", "i said stop", "enough"]), c.count < 9,
           starts(j, ["stop everything", "stop what you", "i said stop i", "i said stop that", "i said stop right", "you can stop now", "you can stop there", "you can stop the task", "you can stop working", "you can stop typing", "you can stop reading", "that's enough i'll", "that's enough you can stop", "that's enough stop", "enough stop"]) { return .stop }
        if let r = after(["wait wait wait", "wait wait", "wait", "hold on", "hang on", "hold up", "one second", "one moment", "one sec", "one minute", "just a second", "just a minute", "just a moment", "wait a second", "wait a minute", "wait a moment", "hold on a second", "hang on a second", "hold on a minute", "hang on a minute"]),
           starts(r, ["i'm", "i am", "let me", "i wasn't", "i haven't", "i need to", "i need a", "i have to", "i want to think", "i want to check", "i want to see", "i want to look", "i must", "i'll be", "i'll just", "i didn't finish", "i forgot", "i didn't mean", "don't", "do not", "hey", "wait", "what are you doing", "what was", "hold", "hang", "not yet", "that's not", "that's wrong", "someone's", "somebody's", "there's someone", "my phone", "the phone", "the door", "please", "just", "stop", "before you", "sorry", "okay", "i'm"]) {
            return starts(r, ["don't forget", "don't tell me", "please your"]) ? .none : .wait
        }
        // "hold on there's somebody at the door", "wait the page isn't loaded"; not "wait your turn", "hold on to the railing"
        let held = [["wait", "wait"], ["hold", "on"], ["hang", "on"], ["hold", "up"]].contains(Array(c.prefix(2))) ? 2 : c[0] == "wait" ? 1 : 0
        if held > 0 {
            var r = c.dropFirst(held)
            if r.count > 2, ["a", "one"].contains(r.first!), units.contains(r[r.startIndex + 1]) { r = r.dropFirst(2) }
            if clause(r) { return .wait }
        }
        if starts(j, ["not yet i'm still", "not yet i'm not", "not yet let me", "i'm still thinking", "i'm still talking", "i'm not finished", "i'm not done", "let me finish my", "let me finish what", "i haven't finished"]), c.count < 9 { return .wait }
        return .none
    }

    private static let finite = set("is are was were isn't wasn't has had have said says went came will would can could should did does do it's he's she's that's there's they're we're you're i'm goes got don't doesn't didn't can't won't never told came means looks wants needs thinks")
    private static let steer = set("left right up down higher lower bigger smaller faster slower louder quieter darker brighter lighter back further closer longer shorter wider thinner next previous first last both all")

    /// The place where the new wish begins, when something said before is taken back: "no I meant | the blue one".
    private static func corrected(_ s: [String], _ text: String, _ w: [Word]) -> Int? {
        let n = s.count
        guard n > 1 else { return nil }
        var i = 0, no = false, wait = false, sorry = false, act = false, scrap = false, strong = false, wrong = false, notThat = false, rather = false
        func at(_ p: String, _ k: Int? = nil) -> Bool {
            let l = p.split(separator: " "); let k = k ?? i
            return k + l.count <= n && l.indices.allSatisfy { s[k + $0] == l[$0] }
        }
        func skip(_ p: String) -> Bool { if at(p) { i += p.split(separator: " ").count; return true }; return false }
        lead: while i < n {
            if s[i] == "no" { no = true; i += 1 }
            else if s[i] == "know", at("know i meant") || at("know i mean") { no = true; i += 1 }
            else if s[i] == "sorry" { sorry = true; i += 1 }
            else if skip("wait") || skip("hang on") || skip("hold on") || skip("hold up") || skip("stop") { wait = true; if at("a second") || at("a minute") || at("a moment") { i += 2 } }
            else if s[i] == "actually" || s[i] == "actualy" { act = true; i += 1 }
            else if skip("or rather") || (s[i] == "rather" && i + 1 < n) && { i += 1; return true }() { rather = true }
            else if skip("scratch that") || skip("scrap that") || skip("strike that") || skip("forget that") || skip("forget it") || skip("never mind that") || skip("never mind") || skip("never-mind") || skip("cancel that") || skip("ignore that") || skip("disregard that") { scrap = true }
            else if skip("on second thought") || skip("on second thoughts") || skip("instead of that") || skip("my mistake") || skip("my bad") || skip("correction") { strong = true }
            else if skip("change of plan") || skip("change of plans") || skip("i changed my mind") || skip("i've changed my mind") || skip("changed my mind") { scrap = true }
            else if s[i] == "instead", i + 1 < n, orders(s[i + 1]) { strong = true; i += 1 }
            else if skip("that's not what i meant") || skip("that's not what i said") || skip("that's not what i asked for") || skip("that's not what i wanted") || skip("that's not what i want") { notThat = true }
            else if skip("that's wrong") || skip("that's the wrong one") || skip("that's not it") || skip("not like that") || skip("that's not right") { wrong = true }
            else if s[i] == "wrong", i + 1 < n, s[i + 1] == "one" || has(cNoun, s[i + 1]) { wrong = true; i += 2 }
            else if filler.contains(s[i]) || ["oops", "whoops", "okay", "hey", "well", "ag", "listen"].contains(s[i]) { i += 1 }
            else if i > 0, s[i] == "please" { i += 1 }
            else if no || sorry, i > 0, ["man", "silly", "babe", "honey", "dude", "bro", "love", "sweetie", "sir", "darling", "you"].contains(s[i]), i + 1 < n, s[i] != "you" || s[i + 1] == "silly" { i += 1 }
            else { break lead }
        }
        guard i < n else { return nil }
        let flagged = no || wait || sorry || act || scrap || strong || wrong || notThat || rather
        let left = n - i, a = s[i], b = i + 1 < n ? s[i + 1] : "", last = s[n - 1]
        func plain(_ k: Int) -> Bool { !s[k...].contains { finite.contains($0) } }                       // no sentence of its own
        func one(_ k: Int) -> Bool { s[k...].contains { ["one", "ones", "other", "others"].contains($0) } }

        // I meant, I mean, I said
        if at("i didn't mean"), let k = (i + 3..<n).first(where: { at("i meant", $0) }), k + 2 < n { return k + 2 }
        var k = -1, meant = false
        if at("i meant to say") || at("i mean to say") { k = i + 4; meant = true } else if at("i meant") { k = i + 2; meant = true } else if at("i am meaning") || at("i was meaning") { k = i + 3; meant = true }
        else if at("i'm meaning") { k = i + 2; meant = true } else if at("i mean") { k = i + 2 }
        if k >= 0 {
            guard k < n else { return meant && flagged ? n : nil }
            let x = s[k]
            if x == "it" && k == n - 1 || x == "to" && !(k + 1 < n && det.contains(s[k + 1])) || ["what", "everything", "every", "well", "no", "yes", "if", "it"].contains(x) || (x == "that" && k + 1 < n && s[k + 1] != "one") { return nil }
            if meant { return flagged || n - k <= 9 || n - k <= 15 && (det.contains(x) || num(x) || cap(x)) && s[k...].contains("not") ? k : nil }
            if subject.contains(x) || finite.contains(x) || wh.contains(x) || ["seriously", "really", "come", "look", "honestly", "like", "just", "not", "maybe", "who"].contains(x) { return nil }
            return plain(k) && n - k <= 9 || (flagged && n - k <= 9 && order(s, k)) ? k : nil
        }
        if at("i said"), i + 2 < n {
            let x = s[i + 2]
            if ["no", "yes", "to", "that", "hello", "it", "i", "we", "he", "she", "you", "what", "so", "if", "goodbye", "sorry", "nothing", "something", "stop", "wait", "thank", "how", "they", "it's", "i'm", "enough", "hi", "maybe", "okay", "please", "leave"].contains(x) { return nil }
            if no || sorry || wait { return n - i <= 12 ? i + 2 : nil }
            return n - i <= 9 && plain(i + 2) && (det.contains(x) || num(x) || cap(x) || steer.contains(x) || x == "not" || s.contains("not")) ? i + 2 : nil
        }
        if wrong || notThat || no, at("i want") || at("i wanted") || at("i need") || at("i asked for") {
            let k = i + (at("i asked for") ? 3 : 2)
            if k < n, s[k] != "to", !(notThat) { return wrong || (left <= 8 && ["the", "this"].contains(s[k]) && plain(k)) ? k : nil }
            return notThat ? i : nil
        }
        if at("make that") || at("change that to"), i + 2 < n, left <= 9 {
            let x = s[i + (a == "make" ? 2 : 3 < n - i ? 3 : 2)]
            if flagged || num(x) || cap(x) || (a == "change" && (left <= 6)) { return i }
        }
        if a == "not", let k = notThis(s, i, no || wait || sorry || act || strong) { return k }
        guard flagged else { return nil }
        if strong { return ["to", "of", "on", "fluid", "tape", "is", "was"].contains(a) ? nil : i }

        let also = s.contains("also") || (last == "too" && left < 8) || (last == "well" && s.contains("as")) || s.contains("another")
        let request = (["can", "could", "would"].contains(a) && b == "you" && left > 2)
        // "no don't delete it move it to the archive"
        if a == "don't" || a == "do" && b == "not" {
            let v = i + (a == "do" ? 2 : 1)
            guard no || wait, v < n, orders(s[v]) || s[v] == "touch" else { return nil }
            if let k = (v + 2..<max(v + 2, n)).first(where: { order(s, $0) && !(["that", "this", "the"].contains(s[$0 - 1]) && has(cNoun, s[$0])) && (object.contains(s[$0 - 1]) || has(cNoun, s[$0 - 1]) || s[$0 - 1] == "just") }) { return k }
            return no && left <= 7 && n > v + 1 && !["forget", "worry", "tell", "look", "ask"].contains(s[v]) ? i : nil
        }
        if scrap || wrong || notThat {
            if order(s, i) || request || (a == "just" && order(s, i + 1)) || (a == "let's" && scrap && left > 1) || last == "instead" { return i }
            if ["the", "it's", "this"].contains(a), left <= 9, !s[..<i].contains("mind") || one(i), wrong || one(i) || plain(i) { return a == "it's" && !wrong ? nil : i }
            return nil
        }
        if rather {
            if orders(a), left > 1 { return i }
            return left <= 6 && plain(i) && (a == "the" || num(a) || cap(a)) ? i : nil
        }
        if act, !no {
            if order(s, i) || (orders(a) && det.contains(b)) { return also || a == "help" ? nil : i }
            if a == "the" || a == "this", one(i), left <= 9 { return i }
            if a == "let's", left > 2, !also { return i }
            if request, last == "instead" { return i }
            if left <= 4, num(a) || cap(a), plain(i) { return i }
            return nil
        }
        if no {
            if order(s, i) || (orders(a) && object.contains(b)) { return i }
            if request, left <= 14 { return i }
            if a == "just", order(s, i + 1) { return i }
            if a == "let's", left > 2 { return i }
            if a == "the" || ["this", "that", "these", "those"].contains(a) && one(i), left <= 11, plain(i) { return i }
            if (num(a) && a != "one" && a != "half") || cap(a) && !["signal", "word", "pages", "numbers", "notes", "photos", "mail", "teams", "drive", "maps", "preview", "terminal", "calendar", "zoom", "internet", "wifi"].contains(a), left <= 6, plain(i), !["people", "ways", "way"].contains(b) { return i }
            if a == "a", ["bit", "little"].contains(b), left <= 6, plain(i) { return i }
            if steer.contains(a), left <= 6, plain(i), a != "longer" || left == 1 { return i }
            if a == "it's", left > 1, left <= 8, num(b) || cap(b) || ["on", "in", "at", "the", "called", "spelled", "spelt", "under", "with", "from"].contains(b) || w[i + 1].at.lowerBound < text.endIndex && text[w[i + 1].at.lowerBound].isUppercase { return i }
            if ["on", "in", "at", "to", "from", "under", "with", "for"].contains(a), left <= 7, left > 1, plain(i) { return i }
            if ["my", "your"].contains(a), left <= 6, plain(i), s[i...].contains(where: { ["other", "one", "old", "new", "work", "personal"].contains($0) }) { return i }
            if wait, left <= 8, !s[..<i].contains("stop"), !["i", "i'm", "i've", "that's", "it's", "you", "you're", "it", "more", "problem", "idea", "thanks", "way", "need", "one"].contains(a), !wh.contains(a), !aux.contains(a) { return i }
            return nil
        }
        if wait {
            if a == "the" || ["this", "that"].contains(a), one(i), left <= 9, plain(i) { return i }
            if order(s, i), !["wait", "stop", "let", "see", "watch", "help", "go"].contains(a) || (a == "go" && ["back", "to"].contains(b)), left > 1 { return i }
            return nil
        }
        if sorry, a == "the" || a == "that", one(i), left <= 7, plain(i) { return i }
        return nil
    }
    /// "not that one | the other one", "not March | May". i: where "not" stands.
    private static func notThis(_ s: [String], _ i: Int, _ flagged: Bool) -> Int? {
        let n = s.count
        guard i + 1 < n else { return nil }
        let a = s[i + 1]
        // "not column E column F", "not in Chrome in Safari": the same word again, and then the other thing
        if i + 3 < n, a != "a", a != "the", a != "to", let k = (i + 3..<min(n, i + 7)).first(where: { s[$0] == a }), k + 1 < n, has(cNoun, a) || flagged || s[k + 1] != s[i + 2] && (cap(s[k + 1]) || num(s[k + 1]) || cap(s[i + 2]) || s[k + 1] == "the"),
           !s[i...].contains(where: { finite.contains($0) }) { return k }
        if ["a", "an", "enough", "yet", "bad", "so", "really", "sure", "again", "now", "too", "even", "all", "only", "as", "much", "many", "very", "quite", "necessarily", "exactly", "anymore", "me", "you", "i", "if", "to", "just", "like", "because", "everyone", "every", "for", "at", "in"].contains(a) { return nil }
        func kind(_ x: String) -> Int { day.contains(x) ? 1 : app.contains(x) ? 5 : num(x) ? 2 : steer.contains(x) ? 3 : ["here", "there"].contains(x) ? 4 : 0 }
        if i + 2 < n {
            for k in i + 2..<min(n, i + 6) {
                let x = s[k]
                if ["the", "this", "these"].contains(x), s[k - 1] != "in", !prep.contains(s[k - 1]), !(x == "the" && s[k...].contains(where: { ["is", "was", "are"].contains($0) })) { return k }
                if order(s, k), s[k - 1] != "to", a != "the" || k > i + 2 { return k }
                if x == "over", kind(a) == 4, k + 1 < n, kind(s[k + 1]) == 4 { return k }
                if kind(x) != 0, kind(x) == kind(a), k < i + 4 { return k }
            }
        }
        return flagged && n - i <= 6 && ["that", "this", "the", "those", "these", "him", "her", "them", "there"].contains(a) && !s[i...].contains(where: { finite.contains($0) }) ? i : nil
    }

    // MARK: Finished or not

    static func end(_ text: String) -> End {
        let t = short(text)
        let base = named(t)?.rest ?? t
        let w = words(base), s = w.map(\.s)
        let mark = t.last { !$0.isWhitespace && !"\"')\u{201D}\u{2019}".contains($0) }
        if s.isEmpty { return words(t).isEmpty ? (mark == nil ? .open : .unsure) : ["hello", "hi", "good"].contains(words(t)[0].s) ? .finished : .unsure }           // the name alone: something may follow
        if thinking(base) { return .open }
        if strange(s) { return mark.map { ".!?\u{3002}\u{FF1F}\u{FF01}\u{0964}\u{061F}".contains($0) } == true ? .finished : .unsure }
        if mark.map({ ",-:\u{2026}\u{2013}\u{2014}".contains($0) }) == true || t.trimmingCharacters(in: .whitespaces).hasSuffix("..") { return .open }
        switch cue(base) {
        case .stop, .wait, .goOn, .scrap:                   // "wait before you send it I just want to"
            return s.count > 4 && last(s) == .open && last(Array(s.suffix(3))) != nil ? .open : .finished
        case .correction(let rest):
            let r = words(rest).map(\.s)
            let l = last(r)
            return r.isEmpty || l == .open || cut(r) == .open || shape(r) == .open ? .open : l == .unsure && r.dropLast().last == "the" ? .unsure : .finished
        case .none: break
        }
        if s.count > 3, s[s.count - 2] == "that", s.prefix(4).contains(where: { telling.contains($0) }),
           ["there", "that", "this", "these", "those", "it", "it's", "there's", "if", "when", "as", "since", "because", "in", "on", "at", "he", "she", "all", "both", "every", "now", "today", "tomorrow"].contains(s[s.count - 1]) { return .open }
        let c = cut(s), e = half(s) ?? (c == .open ? c : nil) ?? last(s) ?? c ?? shape(s)
        if thinksAgain(s) != nil { return .open }
        let whole = e == .open && stranded(s)
        if e == .unsure || whole, mark == "?" || mark == "!" || mark == "." { return .finished }
        return whole ? .unsure : e
    }
    /// “Delete the second page, no, wait”: in the same breath they think better of it. What they say next decides. True: they
    /// also mean what is going on (“wait”), and not only what they have just said (“scratch that”).
    static func thinksAgain(_ text: String) -> Bool? { thinksAgain(words(text).map(\.s)) }
    private static let again: [([String], Bool)] = [(["no", "no", "wait"], true), (["no", "wait"], true), (["wait", "no"], true), (["oh", "wait"], true), (["actually", "wait"], true), (["no", "stop"], true), (["hold", "on"], true), (["hang", "on"], true),
        (["no", "never", "mind"], false), (["never", "mind"], false), (["scratch", "that"], false), (["actually", "no"], false), (["no", "forget", "it"], false), (["forget", "it"], false), (["no", "no"], false), (["no", "don't"], false), (["wait"], true), (["stop"], true)]
    private static func thinksAgain(_ s: [String]) -> Bool? {
        guard s.count > 2, let (c, all) = again.first(where: { s.count > $0.0.count + 1 && s.suffix($0.0.count).elementsEqual($0.0) }) else { return nil }
        let before = Array(s.dropLast(c.count)), l = before.last ?? ""
        // (“Ask her to hold on”, “make the music stop”, “how long do I have to wait”)
        if ["to", "and", "or", "the", "a", "an", "please", "can", "can't", "cannot", "should", "must", "will", "won't", "would", "could", "i", "you", "we", "they", "he", "she", "it", "him", "her", "them", "me", "us", "say", "says", "said", "saying",
            "called", "write", "type", "text", "answer", "reply", "that", "with", "just", "next", "last", "bus", "full", "not", "don't", "didn't", "says:"].contains(l) { return nil }
        if c.count == 1, before.contains(where: { ["make", "makes", "let", "lets", "have", "help", "see", "watch", "hear", "when", "where", "how", "why", "what", "who", "which", "does", "do", "did", "is", "are", "until", "if", "whether", "write", "type"].contains($0) }) { return nil }
        return end(before.joined(separator: " ")) == .finished ? all : nil
    }
    /// It ends in a small word that belongs to one further up: “tell me what this email is about”, “find out who it is from”,
    /// “make sure the wifi is on”. Nothing more has to come.
    private static func stranded(_ all: [String]) -> Bool {
        let s = all.last == "please" ? all.dropLast() : all[...]
        guard s.count > 3, let l = s.last, let p = s.dropLast().last else { return false }
        let before = s.dropLast(2), be = ["is", "are", "was", "were", "be", "being"].contains(p) || p.hasSuffix("'s") || p.hasSuffix("'re")
        if ["about", "on", "from", "for", "at", "in", "to", "with", "of", "like", "into", "after"].contains(l), before.contains(where: { ["what", "who", "whom", "which", "where", "what's", "who's"].contains($0) }),
           be || p.hasSuffix("ing") || ["come", "comes", "came", "belong", "belongs", "belonged", "goes", "went", "refer", "refers", "stand", "stands", "look", "looks", "looked", "work", "works", "worked"].contains(p) { return true }
        return be && ["on", "off", "in", "out", "up", "down"].contains(l) && before.contains { ["if", "whether", "sure", "that", "the"].contains($0) }
    }

    private static let never = set("the a an my our their your and or because if than whose every i'm i'll i'd i've we're we'll we'd we've you're you'll you'd you've he's he'd he'll she's she'll she'd they're they'll they'd they've it's it'll that's let's there's here's what's who's where's how's when's that'll into onto between among during unless whether although towards upon via per until till while as without against except including which mister mr mrs missus ms gonna wanna gotta being plus minus equals versus also even titled labelled labeled saying near dear lets whoever whichever")
    private static let going = set("come came coming go going gone talking talk speaking speak looking look listening working waiting thinking paying used made logged signed connected saved stored sent written addressed belong belongs referring playing happening it this that these those them him her me us he she they you i we one it's that's he's she's they're")

    private static let leans = set("worry look work talk ask think care start deal sleep write live play listen search wait pay know rely focus cook sit agree")

    /// Only the first half of a sentence: "when the page has loaded", "if you see my keys anywhere". nil: there is a second half, or it is no such sentence.
    private static func half(_ all: [String]) -> End? {
        var s = all[...]
        while s.count > 1, let f = s.first, filler.contains(f) || ["so", "okay", "well", "and", "right", "now", "hey", "but", "then", "yes", "no", "oh", "please"].contains(f), !(f == "now" && s.dropFirst().first == "that" && s.count > 4) { s = s.dropFirst() }
        s = Array(s)[...]
        if s.last == "please" { s = s.dropLast() }
        let n = s.count
        guard n > 2, let a = s.first else { return nil }
        var i = 1
        switch a {
        case "if", "when", "whenever", "while", "unless", "until", "till", "although", "because", "since", "once", "after", "before": break
        case "as": guard ["soon", "long"].contains(s[1]), n > 4, s[2] == "as" else { return nil }; i = 3
        case "the": guard ["moment", "minute", "second"].contains(s[1]), n > 4, subject.contains(s[2]) || det.contains(s[2]) else { return nil }; i = 2
        case "now": guard n > 4, s[1] == "that", subject.contains(s[2]) || det.contains(s[2]) else { return nil }; i = 2
        case "every": guard n > 3, s[1] == "time", subject.contains(s[2]) || det.contains(s[2]) else { return nil }; i = 2
        default: return nil
        }
        if a == "when" || a == "since", aux.contains(s[i]) || s[i] == "when" { return nil }
        if n == 3, a == "after", s[1] == "that", reaches.contains(s[2]) { return .open }
        if ["because", "since", "after", "before", "once", "until", "till"].contains(a), ["that", "then", "a", "more", "again", "upon", "this", "you", "me"].contains(s[i]) && n < 4 { return nil }
        if a == "once", !subject.contains(s[i]), !det.contains(s[i]), !begins.contains(s[i]) { return nil }          // "once more", "once a week"
        if a == "once", s[i] == "a" { return nil }
        // The first half has a subject and something it does. Then the second one may begin.
        func does(_ k: Int) -> Bool { finite.contains(s[k]) || aux.contains(s[k]) || neg.contains(s[k]) || past.contains(s[k]) || begins.contains(s[k]) || k > i && (acts(s[k]) || (orders(s[k]) || pVerb.contains(s[k])) && !det.contains(s[k - 1]) && (s[k - 1].hasSuffix("s") && (has(cNoun, s[k - 1]) || has(hNoun, s[k - 1]) || has(kin, s[k - 1])) || ["children", "people", "men", "women"].contains(s[k - 1]))) }
        var k = i, own = false                              // own: a subject of its own
        if begins.contains(s[k]) { own = true; k += 1 } else if subject.contains(s[k]) { own = true; k += 2 }
        else {
            while k < n, !does(k), k < i + 6 { k += 1 }
            own = k < n && does(k)
            if !own { k = i + 1 } else { k += 1 }           // "after supper you and I", "because of the rain"
        }
        while k < n {
            let w = s[k], p = s[k - 1], q = k + 1 < n ? s[k + 1] : ""
            let said = p == "that" && (k == i + 1 || prep.contains(s[k - 2]) || orders(s[k - 2])) ? false : ["that", "to", "and", "or", "than", "think", "say", "said", "know", "hope", "thinks", "says", "told", "sure", "if", "whether", "as", "like", "wish", "believe"].contains(p) || wh.contains(p) || det.contains(p) && !object.contains(p)
            if !said {
                if ["then", "please", "let's", "don't", "just", "kindly", "always", "never"].contains(w), !(aux.contains(p) || subject.contains(p) || begins.contains(p)), !q.isEmpty { return nil }
                if q.isEmpty, reaches.contains(w), !det.contains(p) || p == "that", !subject.contains(p), !aux.contains(p), !neg.contains(p), !prep.contains(p) { return .open }        // "after that open"
                if order(s, k) || ["say", "go", "just"].contains(w) && !q.isEmpty, !aux.contains(p), !neg.contains(p), !subject.contains(p), !prep.contains(p), !adj.contains(p) || k > 2 && (be.contains(s[k - 2]) || ["too", "very", "so"].contains(s[k - 2]) || s[k - 2].hasSuffix("'s")), !["not", "never", "always", "just", "still", "please", "all", "more"].contains(p), !begins.contains(p), !(has(cNoun, w) && has(cNoun, p) && !(det.contains(q) || object.contains(q))) { return nil }
                if pVerb.contains(w), !aux.contains(p), !neg.contains(p), !subject.contains(p), !prep.contains(p), !has(hNoun, w), !begins.contains(p), !["not", "never", "always"].contains(p), k > i + 1 || p == "that", !kin.contains(p) { return nil }
                if begins.contains(w), !(has(cNoun, p) || has(hNoun, p) || kin.contains(p)) || w.hasSuffix("'ll") || w.hasSuffix("'s") || k + 2 < n { return nil }
                if ["i", "you", "we", "he", "she", "they", "it", "there", "nobody", "everybody", "everyone"].contains(w), !q.isEmpty, own, !(p == "than") {
                    let noun = has(cNoun, p) || has(hNoun, p) || kin.contains(p) || ["one", "ones", "thing", "things", "everything", "anything", "man", "woman", "guy", "people", "place", "way", "time"].contains(p)
                    if w == "it" || w == "you", !does(k + 1), !orders(q) && !pVerb.contains(q) && !["want", "need", "look", "get", "always", "just", "find", "know"].contains(q) {}         // "if somebody sees you there"
                    else if !noun || w == "it" && (acts(q) || finite.contains(q)) || ["can", "could", "will", "would", "should", "must", "want", "need", "always", "never", "might", "was", "were", "is", "are"].contains(q) || k + 4 < n { return nil }
                }
                if ["nothing", "something", "everything"].contains(w), own, acts(q) || finite.contains(q) && !orders(p), !prep.contains(p) { return nil }
                if !own, subject.contains(w), !q.isEmpty, does(k + 1) || orders(q) || pVerb.contains(q) || q == "always" { return nil }
                if wh.contains(w), k + 1 < n, k > i + 1, aux.contains(q) || w.contains("'") || w == "how" || w == "what", !["know", "see", "tell", "show", "ask", "remember", "me", "find", "out", "exactly"].contains(p) { return nil }
                if aux.contains(w), !q.isEmpty, subject.contains(q) || det.contains(q), k > i + 1 { return nil }
                if det.contains(w), own, k + 2 < n, !orders(p), !prep.contains(p), !pVerb.contains(p), !["is", "are", "was", "were", "has", "have", "had", "be"].contains(p),
                   object.contains(p) || has(cNoun, p) || has(hNoun, p) || kin.contains(p) || day.contains(p) || adj.contains(p) || p.hasSuffix("ed") || p.hasSuffix("ing") || ["home", "here", "there", "done", "ready", "finished", "over", "back", "up", "off", "out", "down", "school", "church", "go", "again"].contains(p),
                   (k + 2..<min(n, k + 6)).contains(where: { does($0) || (s[$0].count > 3 && s[$0].hasSuffix("s") && !has(cNoun, s[$0]) && !has(hNoun, s[$0]) && !kin.contains(s[$0])) || pVerb.contains(s[$0]) }) { return nil }
                if !own, det.contains(w), k + 2 < n, (k + 1..<n).contains(where: does) { return nil }
            }
            k += 1
        }
        // "because he never told me", "after lunch", "if you want": can be the whole answer to something
        if a == "because", n > 6 { return nil }
        let work = a == "once" || s.contains { has(cNoun, $0) || toMac.contains($0) || ["done", "finished", "send"].contains($0) }
        if a == "because" || a == "unless" || a == "as" && s[1] == "long" || !own || n < 5 && !work { return last(Array(s)) == .open ? .open : .unsure }
        return .open
    }

    /// "loads", "comes", "hears": something he, she or it does, as far as the ending tells.
    private static func acts(_ w: String) -> Bool {
        w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") && !w.contains("'") && !has(cNoun, w) && !has(hNoun, w) && !has(kin, w) && !has(pet, w) && !day.contains(w) && !["this", "always", "plus", "across", "yours", "hers", "ours", "theirs", "others", "ones", "thanks", "minutes", "hours", "days", "weeks", "months", "years", "times", "things", "perhaps", "sometimes", "neighbours"].contains(w)
    }
    /// Broken off in ways the last word alone does not show.
    private static func cut(_ all: [String]) -> End? {
        let s = all.last == "please" ? Array(all.dropLast()) : all, n = s.count
        guard n > 1 else { return nil }
        let l = s[n - 1], p = s[n - 2], q = n > 2 ? s[n - 3] : "", asked = s.contains { wh.contains($0) && $0 != "when" }
        func quiet(_ r: ArraySlice<String>) -> Bool { !r.dropFirst().contains(where: acts) && !r.contains { finite.contains($0) || aux.contains($0) || neg.contains($0) || past.contains($0) || begins.contains($0) || $0 == "not" || ["one", "ones", "same"].contains($0) } }
        // "... but then my car", "tell her that the doctor", "wait until your father", "never mind what the neighbours"
        if let k = s.indices.reversed().prefix(5).first(where: { ["but", "because", "so", "that", "what", "where", "when", "how", "why", "whether", "if", "until", "unless", "while", "although", "since"].contains(s[$0]) }), k > 0, k < n - 2 {
            var d = k + 1
            while d < n - 1, ["then", "now", "maybe", "sometimes", "all"].contains(s[d]) { d += 1 }
            let c = s[k], b = s[k - 1]
            if ["the", "my", "your", "his", "her", "our", "their"].contains(s[d]) || ["this", "that", "these", "those"].contains(s[d]) && d < n - 1 && (has(cNoun, l) || has(hNoun, l) || kin.contains(l)), d < n - 1, quiet(s[(d + 1)...]), !s[(d + 1)...].contains(where: { prep.contains($0) || day.contains($0) || ["way", "hell", "end", "last"].contains($0) }), l != "please",
               !(c == "that" && (orders(b) || prep.contains(b) || be.contains(b) || det.contains(b) && b != "her")), !(c == "but" && ["everything", "all", "nothing", "everyone", "anything", "not"].contains(b)), !(c == "what" && ["about", "for"].contains(b)),
               !(["what", "where", "how", "why", "when"].contains(c) && s[k...].contains(where: { be.contains($0) })), !(c == "so" && (["do", "or", "and"].contains(b) || orders(b))), !((c == "until" || c == "since" || c == "while") && !kin.contains(l) && !pet.contains(l)) {
                return .open
            }
        }
        // Somebody, and nothing yet of what he does: "I never", "have you ever", "he's always"
        let someone = subject.contains(p) || ["everyone", "everybody", "nobody"].contains(p)
        if ["never", "always", "usually", "just", "also", "ever", "really", "even", "actually", "quickly", "maybe", "often", "sometimes"].contains(l), someone && !(p == "it" && l == "quickly") && !(asked && n > 4) || begins.contains(p) || p == "please" { return .open }
        // "it seems", "everyone thinks", "I thought we were", "do you think"
        if ["seems", "sounds", "looks", "keeps", "feels", "wants", "needs", "thinks", "wonder", "thought"].contains(l), someone || n > 2 && (has(kin, p) || det.contains(q)), !asked, !s.contains(where: { ["way", "all", "everything", "if", "as", "whatever", "than", "thing", "anything", "whenever"].contains($0) }), !(l == "thought" && n > 4) { return .open }
        if n == 3, aux.contains(q), p == "you", l == "think" { return .open }
        if ["thought", "think", "hope", "guess", "said", "knew", "says", "feel", "sure"].contains(q), subject.contains(p), be.contains(l) || ["can", "will", "would", "should", "could", "might"].contains(l), !asked { return .open }
        if l == "let" || p == "let" && q == "don't" || p == "let" && q == "not" { return .open }
        if l == "following", p == "the" { return .open }
        if l == "you", ["sure", "thought", "knew", "more", "less"].contains(p) { return .open }
        if l == "of" {
            if ["one", "some", "most", "each", "any", "none", "half", "part", "instead", "because"].contains(p) || p == "kind" && (["what", "which", "some", "any", "this", "that"].contains(q) || be.contains(q) || begins.contains(q)) { return .open }
        }
        // "put the picture": where?
        if let k = s.lastIndex(of: "put"), k < n - 2, k == 0 || ["and", "then", "please", "you", "just", "now", "can", "to"].contains(s[k - 1]), det.contains(s[k + 1]) || num(s[k + 1]), n - k < 7,
           !s[(k + 1)...].contains(where: { prep.contains($0) || ["back", "down", "up", "off", "out", "away", "here", "there", "together", "first", "last", "next", "everywhere", "that", "it", "aside", "right", "left", "home", "before", "after"].contains($0) }) { return .open }
        if n > 2, l == "need" || l == "want", p == "not", !subject.contains(q) { return .open }
        if l == "all", object.contains(p), n > 2, q == "make" { return .open }
        if n == 3, l == "going", be.contains(q), subject.contains(p) { return .unsure }
        if s.contains("how"), ["i", "we", "you"].contains(p), ["do", "can", "did", "could", "should", "would"].contains(q), ["turn", "pick", "set", "get", "make", "put", "find", "change", "add", "open", "use", "delete", "remove", "move", "switch", "send", "print", "save", "close"].contains(l) { return .open }
        if ["want", "need", "wanted", "needed"].contains(l), ["just", "only", "also", "really", "still"].contains(p), subject.contains(q), !asked { return .open }
        if p.hasSuffix("'ll"), n < 5, ["take", "get", "have", "put", "give", "make", "send", "bring", "find", "need", "use", "show", "tell"].contains(l) { return .open }
        if l == "way", p == "any" || p == "a", ["is", "there's", "isn't"].contains(s[0]) || n < 5 && q == "there" { return .open }
        if l == "it", asked, p == "does" || p == "did" || p == "do" || p == "can" || p == "will", !["or", "and"].contains(q) { return .open }
        if l == "there" || l == "this" || l == "that", p == "is" || p == "are", n > 2, !asked, n < 6, !subject.contains(q), !["that", "this", "here"].contains(q), !has(cNoun, q), !has(hNoun, q) { return .open }          // "excuse me is there"
        if n > 3, p == "many" || p == "much", q == "how", s.prefix(n - 3).contains(where: { ["find", "know", "see", "tell", "check", "count", "show"].contains($0) }) { return .open }        // "find out how many people"
        if l == "first", n <= 3, p == "so" || p == "okay" { return .open }
        if p == "for", ["cheap", "expensive", "good", "nice", "new", "old", "different", "similar", "beautiful", "interesting", "small", "big"].contains(l) { return .open }
        if l == "day", p == "other", q == "the", n < 5 { return .open }
        if l == "under", ["put", "save", "file", "move", "draw", "write", "add", "search"].contains(s[0]) { return .open }
        // "the reason I called", "the last time I saw him": and what about it?
        if n > 2, n < 9, let h = Optional(["and", "so", "but", "okay", "well"].contains(s[0]) ? 1 : 0), s[h] == "the", let k = (h + 1..<min(n, h + 4)).first(where: { ["reason", "time", "thing", "day", "problem", "moment"].contains(s[$0]) }), k < n - 1, ["i", "you", "we", "he", "she", "they"].contains(s[k + 1]),
           !s[(k + 2)...].contains(where: { be.contains($0) || begins.contains($0) }) { return .open }
        if p == "the", ["first", "second", "third", "last", "next"].contains(l), orders(q), !["click", "open", "select", "play", "choose", "pick", "take", "show", "try", "use", "tap", "press"].contains(q) { return .open }
        // Can be all, or not
        if ["know", "remember", "wonder", "guess", "understand"].contains(p), ["what", "when", "that"].contains(l) || ["how", "why", "where", "who"].contains(l) && !s.contains(where: { neg.contains($0) }), n < 6 { return l == "when" ? .open : .unsure }
        if ["heard", "believe"].contains(p), l == "that", n < 6 { return .unsure }
        if l == "another" && ["add", "have", "need", "want", "get", "open", "make"].contains(p) || l == "more" && ["need", "want"].contains(p) { return .unsure }
        if l == "going", begins.contains(p) || p == "not", n < 5, !asked { return .unsure }
        if l == "remember", n == 3, q == "do" { return .unsure }
        if p == "don't", l == "we" || l == "you" || l == "they", q == "why" { return .open }
        if l == "should've" || l == "could've" || l == "would've" { return .open }
        if l == "got", n < 4, begins.contains(p) { return .unsure }
        if l == "possible", p == "it", n < 5 { return .unsure }
        if p == "to", ["call", "phone", "ask", "tell", "pay", "visit"].contains(l), s.contains("remind") { return .unsure }
        if p == "you", l == "read", n < 5, aux.contains(q) { return .unsure }
        // A question that has its subject, and not yet what it does: "what does this error", "did the kids", "are the lights"
        guard n > 2 else { return nil }
        let ask = s.firstIndex { !filler.contains($0) && !["so", "okay", "and", "but", "now", "hey", "well"].contains($0) } ?? 0
        if let k = s.lastIndex(where: { ["do", "does", "did"].contains($0) }), k < n - 1, s[k] != "do" && k == ask || k > 0 && wh.contains(s[k - 1]) && s[k - 1] != "who" || k > 1 && ["how", "what", "which", "whose"].contains(s[k - 2]) && !aux.contains(s[k - 1]) || k > 2 && s[k - 3] == "how" && ["much", "many"].contains(s[k - 2]) {
            let r = s[(k + 1)...]
            if r.count == 1 ? s[k] == "does" && det.contains(l) : r.count < 5 && det.contains(r.first!) && (has(cNoun, l) || has(hNoun, l) || kin.contains(l) || app.contains(l)) && !pVerb.contains(l)
                && r.dropFirst().dropLast().allSatisfy({ adj.contains($0) || ordinal.contains($0) || cNoun.contains($0) || num($0) }) { return .open }
        }
        if n - ask == 3, be.contains(s[ask]) || ["has", "have"].contains(s[ask]), ["the", "my", "your", "our", "his", "their"].contains(p), has(cNoun, l) || has(hNoun, l) || kin.contains(l) || app.contains(l) { return .open }
        if l == "do" || l == "does" || l == "did", asked, !s.dropLast().contains(where: { aux.contains($0) || begins.contains($0) }), !subject.contains(p), !["to", "please", "who"].contains(p), l == "do", s.contains(where: { ["much", "many", "time"].contains($0) }) { return .open }       // "how much time do"
        if l == "we" || l == "i" || l == "they", be.contains(p), let k = s.lastIndex(where: { wh.contains($0) }), ["what", "which", "whose"].contains(s[k]), k < n - 3 { return .open }          // "what page are we"
        // Verbs that want something after them: "have you met", "I need you", "can you give me"
        if subject.contains(p), aux.contains(q) || neg.contains(q), !asked {
            if ["feed", "meet", "met", "bring", "give", "grab", "pass", "put", "get", "got", "make", "made", "take", "taken", "forward", "hand", "name", "want", "need", "feel", "pick", "turn", "set", "switch", "fill", "plug", "add", "change", "remove", "move"].contains(l) { return .open }
            if ["called", "call", "send", "sent", "buy", "bought", "find", "found", "use"].contains(l) { return .unsure }
        }
        if ["has", "have", "had", "he's", "she's", "i've"].contains(p), ["bought", "taken", "made", "put", "found", "given", "brought", "got", "become"].contains(l), !asked { return .open }
        if l == "you", p == "want" || p == "need", q == "i" || q == "we", !s.dropLast(3).contains(where: { ["all", "one", "that's", "if", "what", "why", "who", "because"].contains($0) }) { return .open }
        if l == "me" || l == "you" || l == "him" || l == "her" || l == "them" {
            if ["give", "send", "sent", "show", "bring", "buy", "forward", "gave", "driving", "giving", "making", "showing", "find", "get"].contains(p), n > 3 || q == "who", l == "me" || p != "get" && p != "find" && p != "show" && p != "buy", !(asked && q != "who"), !s.contains("don't"), !(l != "me" && p.hasPrefix("s")) { return .open }
            if p == "tell" || p == "told", n < 7, !asked { return .unsure }
        }
        if l == "it", p == "look" { return .open }
        if l == "feel" || l == "feels", !asked, n < 6 { return .open }
        if l == "see" || l == "have" || l == "get", p == "to", ["like", "love", "want", "need"].contains(q), n < 7 { return .open }
        if l == "times", num(p) || p == "pi", be.contains(q) || q.hasSuffix("'s") { return .open }                          // "what's nine times"
        if ["month's", "year's", "week's", "today's", "yesterday's", "tomorrow's"].contains(l) { return .open }
        if p == "the", l.hasSuffix("est"), l.count > 5, ["is", "are"].contains(q) || q.hasSuffix("'s"), asked, !s.contains("which") { return .open }        // "what's the fastest"
        // "after supper you and I"
        if l == "i", p == "and" { return .open }
        // "it's probably", "she is still"
        if ["probably", "only", "almost", "nearly", "slightly", "extremely", "basically", "completely", "definitely", "pretty", "supposed"].contains(l), be.contains(p) || begins.contains(p) && p.hasSuffix("'s") || p == "be" || p.hasSuffix("'re") || p == "i'm" { return .open }
        if l == "still", subject.contains(p), aux.contains(q) { return .open }
        // "find an email where somebody"
        if ["somebody", "someone", "nobody", "everybody", "everyone", "people"].contains(l), ["where", "that", "when", "because", "if", "but", "so"].contains(p) { return .open }
        // "if she could" after a question: "she asked me if I could", "see if you can"; not "call me if you can"
        if ["can", "could", "should", "would", "will", "might", "must"].contains(l), subject.contains(p), ["if", "whether"].contains(q), n > 3 {
            let b = s[n - 4]
            if ["see", "check", "ask", "asked", "wonder", "wondering", "know", "find", "out", "sure"].contains(b) || n > 4 && ["me", "him", "her", "them", "us"].contains(b) && ["ask", "asked", "tell", "told", "asking"].contains(s[n - 5]) { return .open }
        }
        if l == "you" || l == "she" || l == "he" || l == "they", ["hope", "think", "guess", "suppose", "bet", "believe", "wish"].contains(p) { return .open }
        if l == "when", p == "me" && ["tell", "show"].contains(q) || p == "know" && ["me", "you", "us", "i"].contains(q) { return .open }
        if l == "which", ["me", "know", "of"].contains(p) { return .open }
        // "scroll down until you see"
        if ["see", "find", "reach", "hear", "get", "have", "notice"].contains(l), subject.contains(p), ["until", "till", "if", "when", "unless", "before", "after"].contains(q) { return .open }
        if p == "be", ["more", "less"].contains(l) { return .unsure }
        // "and then fill"
        if ["fill", "put", "find", "get", "give", "set", "make", "bring", "take", "add", "tell", "ask", "change", "replace", "insert", "attach"].contains(l), p == "then" || p == "and" && n > 3 { return .open }
        // "click on the little", "in the top"
        if p == "the" || p == "a", ["small", "little", "big", "large", "long", "short", "new", "old", "good", "nice", "main", "blank", "different", "entire"].contains(l), !(p == "a" && l == "little"), !s.contains("or"), !s.contains("not") { return .open }
        if p.hasSuffix("'s") && !begins.contains(p) && !wh.contains(p) || adj.contains(p) && ["a", "an"].contains(q), adj.contains(l), !["best", "left", "right", "own"].contains(l) { return .open }     // "Claude's new", "a cool dry"
        if neg.contains(p), ["use", "buy", "take", "give", "put", "make", "find", "get", "bring", "send"].contains(l), !asked { return .open }
        if p == "the", l.hasSuffix("est"), l.count > 5, !asked { return .unsure }
        if p == "the", ["top", "bottom"].contains(l), q == "in" { return .unsure }
        if p == "the", ["first", "second", "third", "last", "next"].contains(l), q == "from" { return .open }
        return nil
    }
    /// A question whose small word stands at its end: "which account is this email from", "who did I send it to". Not "what's the phone number for".
    private static func dangles(_ s: [String]) -> Bool {
        let n = s.count
        guard n > 3, let i = s.prefix(n - 2).lastIndex(where: { ["what", "which", "who", "whose", "whom", "what's", "who's", "where", "where's"].contains($0) }) else { return false }
        let w = s[i], a = s[i + 1], p = s[n - 2], l = s[n - 1]
        if w.hasPrefix("where") { return l == "from" && !["go", "get"].contains(p) }
        if ["time", "day", "kind", "sort", "else", "if"].contains(a) { return false }
        if ["to", "need", "have", "want", "going", "best", "worst"].contains(p) { return false }
        // "which tab was the timetable in"
        if ["which", "what", "whose"].contains(w), !aux.contains(a), !subject.contains(a), let v = (i + 2..<max(i + 2, n - 1)).first(where: { aux.contains(s[$0]) }), v < i + 5, v < n - 2 { return l != "of" || !s[(v + 1)...].contains("the") }
        let r = s[(i + (w.contains("'") ? 1 : 2))...].dropLast()
        guard let x = r.first else { return false }
        if w.contains("'") || be.contains(a) {
            // "what is this button for", "what was the site I logged in to"
            if ["this", "that", "it", "he", "she", "these", "those", "they", "you", "we", "i", "everyone", "everybody"].contains(x) { return !(["is", "be", "like"].contains(p)) && !(l == "of" && r.count < 2) }
            if l == "about", ["the", "my", "your", "all", "his", "her"].contains(x) { return true }
            if let k = r.dropFirst().firstIndex(where: { ["i", "you", "we", "he", "she", "they"].contains($0) }), k < n - 2 { return true }
            return false
        }
        if aux.contains(a), subject.contains(x) || det.contains(x) {
            return r.count > 1 && !["do", "say", "buy", "eat", "mean", "make", "see", "hear", "cook", "wear", "order", "cost", "find", "write", "read", "tell", "ask", "did", "done", "said", "bought", "happen"].contains(p)
        }
        return false
    }

    /// What the last words say: "the" cannot be the end, "turn it on" can. nil: nothing against it.
    private static func last(_ s: [String]) -> End? {
        let n = s.count
        guard let l = s.last else { return .open }
        if n > 1, filler.contains(l), l != "oh" { return .open }
        if n > 1, ["please", "kindly", "abeg"].contains(l) { return last(Array(s.dropLast())) ?? nil }
        let p = n > 1 ? s[n - 2] : "", q = n > 2 ? s[n - 3] : "", first = s.first { !filler.contains($0) && !["so", "okay", "and", "now", "then", "please", "well", "but"].contains($0) } ?? l
        let asked = s.prefix(min(8, n - 1)).contains { wh.contains($0) }
        // "what is it for", "the one I was working on": the small word belongs to something said before
        var hung = false
        if n > 2, going.contains(p) || leans.contains(p) || (p.hasSuffix("ing") && !["building", "ceiling", "king", "ring", "spring", "string", "wedding", "painting", "clothing", "parking", "booking", "setting", "heading", "washing", "something", "anything", "nothing", "everything", "thing", "morning", "evening"].contains(p) && !cNoun.contains(p)) || p.hasSuffix("ed") && p != "need" {
            hung = asked && !(first == "when" || first == "if") && !(q == "how" || p == "how")
            if !hung, !subject.contains(p) || p == "it", let k = s.indices.dropFirst(2).first(where: { ["i", "you", "we", "he", "she", "they", "i'm", "you're", "we're", "he's", "she's", "i've", "you've"].contains(s[$0]) }), k < n - 1 {
                hung = !conj.contains(s[k - 1]) && !aux.contains(s[k - 1]) && !prep.contains(s[k - 1]) && !object.contains(s[k - 1]) && !["need", "want", "like", "told", "asked", "said", "say", "think", "hope", "wish", "maybe", "okay", "well", "yes", "no"].contains(s[k - 1])
            }
        }
        if ["from", "for", "with", "at", "about", "of", "in", "on", "by", "to", "into"].contains(l), dangles(s) { return nil }
        let near = s.suffix(8).dropLast().contains { wh.contains($0) }
        func any(_ l: String...) -> Bool { s.contains { l.contains($0) } }
        /// a verb before it with a thing between them: "turn the light on", "plug it in"
        func split(_ v: String) -> Bool {
            let l = v.split(separator: " ").map(String.init)
            guard n > 2, let k = s.lastIndex(where: { l.contains($0) }), k < n - 2 else { return false }
            return !s[(k + 1)..<(n - 1)].contains { prep.contains($0) || conj.contains($0) && $0 != "that" }
        }
        if never.contains(l) {
            if l == "and" || l == "or" { return n <= 3 && ["yes", "no", "not", "well"].contains(s[0]) ? .unsure : .open }
            if l == "even" || l == "also" { return n == 1 ? .unsure : .open }
            if l == "near" || l == "without" { return hung ? nil : .open }
            if l == "dear" { return ["write", "type"].contains(p) ? .open : nil }
            return .open
        }
        if n > 3, n < 8, let i = s.firstIndex(of: "in"), i > 0, i < 3, ["type", "write", "put", "enter"].contains(s[i - 1]), i + 2 < n, det.contains(s[i + 1]), cNoun.contains(l) || ["bar", "box", "field", "line", "subject"].contains(l), !s[(i + 2)...].contains(where: { prep.contains($0) }) { return .open }      // "type in the subject line"
        if n > 3, asked, be.contains(q), p == "the", ordinal.contains(l) { return .open }                                            // "when is the next"
        switch l {
        case "but": return n <= 3 ? .unsure : .open
        case "to":
            if p == "up", asked { return nil }
            if hung, !["i", "you", "we", "they", "he", "she", "going", "used"].contains(p) { return nil }
            if p == "have" || p == "need", n < 6, aux.contains(first), ["i", "we"].contains(q) { return nil }
            if n <= 6, s.contains(where: { neg.contains($0) || $0 == "not" }), ["want", "have", "need", "supposed", "allowed", "able", "going"].contains(p) { return nil }
            if ["if you want to", "if you have to", "if i have to", "if you need to"].contains(s.suffix(4).joined(separator: " ")), n > 4 { return nil }
            return s.joined(separator: " ") == "if you want to" ? .unsure : .open
        case "from", "for", "with", "at", "about", "of", "by":
            if n == 2, l == "for", p == "what" || p == "who" { return nil }
            if hung { return nil }
            if l == "for", first == "what" || first == "what's", n > 2, n < 10, !det.contains(p) || p == "that" || p == "this", !aux.contains(p) { return nil }
            if l == "by", ["stand", "drop", "come", "stop", "pass", "go"].contains(p) { return nil }
            if l == "of", ["kind", "sort", "course"].contains(p) { return n < 4 ? nil : .unsure }
            if l == "from", be.contains(first), orders(p) { return nil }
            if l == "about", ["what's", "what"].contains(first), n < 8, p != "what" { return nil }
            if l == "with", s.contains("try"), n < 7 { return .unsure }
            if asked, ["look", "wait", "pay", "ask", "search", "start", "work", "go", "think", "know", "talk", "dream", "end", "begin", "agree"].contains(p), aux.contains(s.first(where: { aux.contains($0) }) ?? "") { return s[0] == "how" || first == "how" ? .open : nil }
            return .open
        case "in":
            if ["everything", "anything", "something", "up", "all"].contains(p), !asked { return p == "up" && n < 5 ? nil : .open }
            if hung || ["i'm", "he's", "she's", "they're", "we're", "anyone", "anybody", "someone", "everyone", "nobody", "zoom", "come", "tune", "chip", "go", "move", "check", "checking", "logging", "signing", "moving", "clock", "sleep", "dive", "barge", "join"].contains(p) { return nil }
            if p == "log" || p == "sign" || p == "fill" || p == "plug" || p == "hand" { return n <= 2 ? .unsure : p == "log" || p == "sign" ? nil : .unsure }
            if split("drop add log sign zoom plug fill type paste let bring check key hand key invite count lock tuck squeeze") { return nil }
            if split("put pop move") { return .unsure }
            return .open
        case "on":
            if hung || ["go", "hold", "carry", "hang", "come", "move", "log", "read", "later", "early", "now", "so", "going", "what's", "add", "keep", "sign", "drag", "live"].contains(p) { return nil }
            if p == "click" || p == "tap" || p == "press" || p == "double-click" { return n <= 2 ? .unsure : .open }
            if split("turn switch leave keep get sneak") || (["is", "are", "was", "isn't"].contains(first) && n < 8) { return nil }
            if split("put pull get"), hNoun.contains(p) { return nil }
            if split("have put try") { return n == 3 && object.contains(p) ? .unsure : n < 5 ? nil : .unsure }
            return .open
        case "up", "down", "out", "off", "through", "over", "away", "back":
            if subject.contains(q) { return nil }                                                                          // "and then you take over"
            if ["turn", "look", "pick", "write", "take", "pull", "put", "switch", "bring", "find", "figure", "point", "fill", "print", "go", "give"].contains(p), l != "away", l != "back", !(p == "go" && l != "through"), !asked, first != "i" { return .unsure }
            return nil
        case "along" where p == "all" || p == "come": return nil
        case "under", "above", "below", "behind", "beside", "inside", "across", "along":
            return l == "inside" || hung || object.contains(p) || ["go", "come", "one", "stay"].contains(p) ? nil : p == "the" ? .open : .unsure
        case "around": return ["put", "draw", "add", "place"].contains(first) && !object.contains(p) ? .open : p == "at" || p == "for" || p == "costs" ? .open : nil
        case "before", "after":
            if object.contains(p), any("put", "insert", "place") { return .open }
            if any("like", "never", "ever", "seen", "as", "been") || ["day", "night", "week", "year", "month", "one", "page", "shortly", "right", "minute"].contains(p) { return n < 4 && p == "day" ? .unsure : nil }
            if be.contains(p) || object.contains(p) && n > 3 { return nil }
            return n == 1 ? .unsure : .open
        case "since": return p == "ever" || p == "long" ? nil : .open
        case "though": return p == "even" ? .open : nil
        case "that":
            if n == 1 { return .unsure }
            if p == "and" { return q == "this" ? nil : n > 3 ? .open : .unsure }
            if n > 4, q == "you", ["believe", "imagine", "remember", "see", "hear", "do"].contains(p), aux.contains(s[n - 4]) || neg.contains(s[n - 4]) { return nil }       // "... can you believe that"
            if be.contains(p) { return asked || be.contains(first) || n < 4 && q != "thing" ? nil : .open }
            if ["think", "so", "sure", "because", "now", "glad", "happy", "afraid", "saying", "thinks", "believes", "means", "shows", "explains", "says", "proves", "except", "given", "seeing", "noticed", "decided", "find"].contains(p) { return p == "now" || p == "find" ? nil : .open }
            if s.contains("way") { return nil }
            if det.contains(q) || n > 3 && det.contains(s[n - 4]) && !prep.contains(q) && !aux.contains(q), has(cNoun, p) || has(hNoun, p), !["tell", "told", "show", "give"].contains(first), n < 7 || !asked { return .open }       // "play the voice note that"
            if ["say", "said", "know", "knew", "think", "thought", "hear", "heard", "believe", "remember", "mean", "hope", "see", "told", "agree", "forget", "check", "confirm", "promise", "swear"].contains(p) {
                return asked && first != "if" || (n < 5 && !(p == "said" && s[0] == "she" || s[0] == "he")) || ["did", "do", "can", "don't", "please"].contains(s[0]) && n < 6 ? nil : .open
            }
            if n > 3 || !pVerb.contains(p) && !["back", "again"].contains(p) && ["write", "text", "message", "email", "mail"].contains(first), ["write", "text", "message", "email", "mail", "reply", "answer", "note", "add"].contains(first), !det.contains(p), !prep.contains(p), !object.contains(p) { return .open }
            if object.contains(p) || p == "team" || !orders(p) && !prep.contains(p) && any("tell", "told", "remind", "inform", "warn") {
                return any("tell", "told", "telling", "remind", "inform", "warn", "promise", "promised", "assure") && !(["did", "who", "why"].contains(s[0]) && object.contains(p)) ? .open : nil
            }
            if ["one", "ones", "thing", "things", "something", "anything", "everything", "someone", "people", "those", "nothing"].contains(p) { return .open }
            if orders(p) || prep.contains(p) || pVerb.contains(p) || aux.contains(p) || neg.contains(p) || ["just", "only", "exactly", "all", "not", "again", "like", "than", "want", "need", "love", "hate"].contains(p) { return nil }
            return det.contains(q) || (n > 3 && det.contains(s[n - 4])) || q == "of" ? .open : nil
        case "what", "who", "where", "when", "how", "why":
            if n == 1 { return l == "how" || l == "when" ? .unsure : nil }
            if l == "why" || l == "what" || l == "how", ["that's", "is", "guess"].contains(p), n > 3 || l == "why" { return nil }
            if ["know", "guess", "explain", "say", "or", "so", "matter", "since", "for", "by", "me", "remember", "understand", "wonder", "of", "but"].contains(p) { return n < 6 && !any("let") ? nil : .unsure }
            return .open
        case "is", "are", "was", "were", "am", "be", "been", "has", "had", "have", "do", "does", "did", "will", "would", "could", "should", "can", "may", "might", "must", "shall":
            if l == "may", ["in", "of", "until", "by", "next", "last", "this", "since", "before", "after", "for", "not", "first", "to"].contains(p) || num(p) { return nil }
            if n == 1 { return l == "may" ? nil : .open }
            if l == "am" && num(p) || p == "as" && l == "is" { return nil }
            if ["i", "you", "he", "she", "it", "we", "they", "that", "this", "there"].contains(p) {
                if n > 4, q == "and" || q == "but", ["did", "does", "do", "didn't"].contains(l) { return nil }                         // "I asked for it and he did"
                if s[..<(n - 2)].contains(where: { wh.contains($0) }), first != "when", first != "if" || n < 6 { return nil }      // "tell me what it is"
                if n == 2 { return .unsure }
                if ["think", "maybe", "then", "sure"].contains(q) { return .open }
                if q == "mean" { return .unsure }
                if ["yes", "no"].contains(q) { return nil }
                if n <= 4, !["that", "and", "because"].contains(q), !conj.contains(s[0]) { return nil }
                if any("as", "than", "way", "all", "everything", "anything", "sure", "think", "wherever", "whatever", "whenever", "thing", "same", "ones", "stuff") || (s.contains("if") && l == "can") { return nil }
                return .open
            }
            if near, any("tell", "show", "know", "check", "see", "find", "remember", "explain", "understand"), !wh.contains(p), !["when", "if"].contains(s[0]) { return nil }     // "... and tell me what the price was"
            if asked, first != "when", first != "if", any("tell", "show", "know", "check", "see", "find", "remember", "wonder", "explain", "understand", "idea", "ask") || l == "do" || l == "have" || l == "be" { return ["is", "are"].contains(l) && wh.contains(p) ? .open : nil }
            if l == "do", ["to", "can", "nothing", "please"].contains(p) { return p == "to" && q != "nothing" && q != "something" && q != "lot" ? .unsure : nil }
            if l == "can", ["trash", "soon"].contains(p) { return nil }
            return .open
        case "don't", "doesn't", "didn't", "can't", "couldn't", "won't", "wouldn't", "isn't", "aren't", "wasn't", "weren't", "haven't", "hasn't", "shouldn't", "cannot":
            if n > 2, q == "sure" { return .open }
            if n <= 4, subject.contains(p) || p == "please" { return n == 2 ? .unsure : nil }
            return subject.contains(p) ? (any("but", "or", "said") ? nil : .open) : .open
        case "i", "he", "she", "we", "they":
            if n == 1 { return .open }
            if be.contains(p) || neg.contains(p) { return n == 2 ? .open : nil }                                      // "who is she", "isn't he"
            if aux.contains(p), n > 3, !asked, !["can", "could"].contains(p), !aux.contains(first), !conj.contains(first), !conj.contains(q) { return nil }         // "that looks nice shall we"
            if n <= 5, p == "and" { return .unsure }
            return .open
        case "you":
            if n == 1 { return .unsure }
            if p == "are" || p == "were" || p == "about" { return asked && q != "what" && q != "when" && q != "if" || p == "about" || n > 5 && !conj.contains(q) ? nil : .open }
            if aux.contains(p) || neg.contains(p) {
                if ["will", "would", "can", "could", "won't", "did", "do", "don't", "didn't"].contains(p), n > 3, !asked, orders(first) || pVerb.contains(first) || subject.contains(first), !conj.contains(q) { return nil }
                return .open
            }
            if p == "and" { return n < 4 ? .unsure : .open }
            return conj.contains(p) && !["than", "after", "before", "or"].contains(p) && !(p == "as" && any("same")) ? .open : nil
        case "me", "him", "them", "us":
            if p == "let" { return s.contains(where: { neg.contains($0) }) ? nil : .open }
            if n <= 3, p == "tell" || p == "ask" || p == "give" || p == "remind" || p == "bring" || (p == "get" && l == "me") { return l == "me" && p == "tell" || p == "ask" ? .unsure : .open }
            if conj.contains(p), p != "than", p != "and", p != "as", p != "or", p != "after", p != "before" { return l == "them" ? nil : .open }
            return nil
        case "her" where conj.contains(p) && !["and", "than", "or", "before", "after"].contains(p): return .open
        case "her" where n <= 3 && p == "ask": return .unsure
        case "her": return n <= 3 && ["tell", "give"].contains(p) ? .open : ["is", "in", "on", "where"].contains(p) ? .unsure : nil
        case "his" where p.hasSuffix("'s"): return nil
        case "his": return ["is", "it's", "that's", "of", "was", "not"].contains(p) ? nil : .open
        case "its": return .open
        case "it":
            if n == 1 { return .unsure }
            if p == "make" || p == "let" { return first == "to" ? nil : .open }
            if ["put", "turn", "set", "change", "call", "name", "move"].contains(p) { return n < 5 && !(p == "move" || p == "change" || p == "call") ? .unsure : nil }
            if ["be", "is", "was", "are"].contains(p) { return n == 2 ? .open : nil }
            return conj.contains(p) && !["than", "after", "before", "as"].contains(p) ? .open : nil
        case "so": return ["think", "hope", "guess", "say", "said", "believe", "or", "even", "not", "told", "do", "if", "suppose", "it"].contains(p) ? nil : .open
        case "then": return ["and", "but", "so", "now", "because"].contains(p) || conj.contains(first) && ["if", "when", "while"].contains(first) || (s.contains("if") && n > 5) ? .open : nil
        case "not":
            if ["or", "why", "course", "hope", "guess", "maybe", "probably", "think", "did", "do", "is", "can", "certainly", "definitely", "absolutely", "suppose", "am", "are", "was", "will"].contains(p), n > 2 || p != "or" { return nil }
            return p == "but" ? .open : .unsure
        case "just": return n == 1 ? .unsure : .open
        case "maybe": return n <= 2 || conj.contains(p) || last(Array(s.dropLast())) == .open ? .open : nil
        case "very", "quite", "too":
            if l == "too" { return ["not", "it's", "is", "was", "be", "far", "way", "bit"].contains(p) ? .open : nil }
            return .open
        case "some": return .unsure
        case "any": return s.contains { neg.contains($0) } ? nil : n <= 4 && aux.contains(first) && p != "you" ? .open : .unsure
        case "all", "both": return p == "of" && n > 4 && any("list", "copy", "make") || ["when", "if", "because", "and"].contains(p) ? .open : l == "all" && n > 2 && has(cVerb.union(hVerb), p) ? .unsure : nil
        case "whole", "entire", "main", "own", "certain", "valid", "specific", "particular", "various", "several", "single", "upcoming":
            return det.contains(p) || p == "a" ? (l == "own" ? nil : .open) : nil
        case "called", "named": return asked || kin.contains(p) || ["she", "he", "they", "i", "nobody", "has", "anyone", "anybody", "somebody", "someone", "you"].contains(p) ? nil : .open
        case "says", "say", "explains", "shows", "contains", "includes", "requires", "reads", "asks":
            if n > 4, kin.contains(p), l == "says" { return nil }                       // "it's going to rain my uncle says"
            if n > 3, q == "where" { return .open }
            if any("everything", "whatever", "anything", "all"), n > 3, !prep.contains(p) { return nil }                // "write down everything the doctor says"
            if s[..<max(0, n - 2)].contains(where: { wh.contains($0) && $0 != "who" }) || p == "she" || p == "he" { return nil }
            return .open
        case "said": return n > 3 && ["she", "he", "they", "i"].contains(p) && conj.contains(q) && !wh.contains(q) ? .open : nil
        case "want", "need", "wanted", "keep", "prefer":
            if p == "i" || p == "we" || p == "it" && l == "keep" {
                if l != "keep", s[..<(n - 2)].contains(where: { wh.contains($0) || ["all", "that's", "everything", "if", "one", "as", "thing", "ones", "stuff", "things", "that"].contains($0) }) { return nil }
                return .open
            }
            return orders(l) && n > 2 && !["you", "to", "they", "she", "he"].contains(p) ? .unsure : nil
        case "like":
            if n == 1 { return .open }
            if asked || ["you", "they", "look", "looks"].contains(p) && !(p == "looks") && !(p == "you" && q == "would") { return nil }
            if n < 5, p == "i" || p == "don't" { return .unsure }
            return n <= 2 && p != "would" ? .unsure : .open
        case "there": return (p == "is" || p == "are") && n <= 3 && !asked ? .open : nil
        case "bit": return p == "a" && (any("make", "it's") && !any("up", "down", "back", "in", "out")) ? .open : nil
        case "last" where ["from", "of", "since"].contains(p): return .open
        case "few", "lot", "couple": return l == "lot" ? nil : .unsure
        case "past": return ["quarter", "five", "ten", "twenty"].contains(p) ? .open : p == "half" ? (n > 2 ? nil : .unsure) : nil
        case "always", "never", "usually", "still": return n < 3 || l == "still" || (l == "always" && ["as", "for", "like"].contains(p)) ? nil : .open
        case "ever": return n > 3 && !asked && p != "best" && !p.hasSuffix("st") ? .unsure : nil
        case "many", "much": return p == "how" ? .open : ["so", "too", "very", "that"].contains(p) || l == "much" ? nil : .unsure
        case "more": return p == "bit" && first == "make" ? .open : num(p) && n > 3 ? .unsure : nil
        case "look": return first == "make" && object.contains(p) ? .open : nil
        case "number" where p == "is": return .open
        case _ where ["word", "words", "phrase", "term"].contains(l) && ["the", "a"].contains(p) && ["type", "write", "look", "search", "google", "find", "enter", "insert", "add", "spell", "replace", "delete", "translate"].contains(first): return .open
        case _ where ["name", "title", "sentence", "text", "message"].contains(l) && p == "the" && ["type", "write", "enter", "insert", "add"].contains(first): return .unsure
        case "page", "number", "slide", "chapter", "line": return ["to", "go", "print", "delete", "on", "in", "from"].contains(p) ? .unsure : nil
        case "write", "type", "put", "enter", "dictate": return n > 3 && !["to", "you", "i", "what", "they", "we", "he", "she", "it", "who", "could", "can", "that", "not", "don't", "cannot", "can't", "blood", "the", "this", "a"].contains(p) ? .open : nil
        case "really", "actually", "possibly": return n > 1 && aux.contains(p) ? .open : n > 1 && last(Array(s.dropLast())) == .open ? .open : l == "actually" && n == 1 ? .unsure : nil
        default: break
        }
        // numbers are read out in groups, and a timer needs to know ten of what
        if num(l), n > 3, any("number", "code", "pin", "phone", "digits", "account", "reference", "password", "id") || p == "for" && any("timer", "countdown") { return .unsure }
        // "the number is oh eight": more digits will come
        if num(l), let k = s.lastIndex(where: { !num($0) && $0 != "and" }), n - k < 6 {
            let d = Array(s[(k + 1)...])
            if ["is", "it's", "dial", "call"].contains(s[k]), any("number", "phone", "id", "account", "code", "address", "reference"), d.first == "oh" || d.first == "zero" || d.count > 1 && d.count < 4 { return .open }
            if any("address"), d.count == 1, s[k] == "it's" || s[k] == "is" { return .open }
            if n == 1, ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"].contains(l) { return .unsure }
            if n > 3, k == n - 2, s[k] == "your" || s[k] == "my" { return .open }
        }
        // "can you open", "I need you to find"
        if n > 1, reaches.contains(l), ["you", "to", "please", "just", "and", "then", "all", "me"].contains(p), !asked || first == "how" && p == "you", !(p == "you" && n > 3 && first != "how"), !(p == "to" && s.contains { neg.contains($0) || ["nothing", "something", "ready", "want"].contains($0) } && l != "find") {
            return n < 4 || first == "how" || p == "to" || p == "me" || p == "all" ? .open : .unsure
        }
        // "is it true that your cousin"
        if n > 4, det.contains(p), q == "that", ["true", "sure", "know", "think", "say", "said", "heard", "hear", "hope", "believe"].contains(s[n - 4]) { return .open }
        if n > 1, adj.contains(l), ["the", "a", "an", "my", "your", "our", "his", "her"].contains(p), l != "best", l != "little", l != "left", l != "right" {
            return p == "a" || p == "an" || (p == "my" || p == "your") && l == "good" ? .open : .unsure
        }
        if n > 1, l == "first" || l == "second" || l == "third" || l == "other" || l == "next" || l == "previous" || l == "fourth", p == "the" { return n > 3 && ["of", "in", "at", "to", "on"].contains(q) ? .open : .unsure }
        return nil
    }

    private static let reaches = set("buy order open find add make set put rename change create delete write type click press select remove replace insert turn get give bring take spell show use move upload attach convert compare download send tell")
    private static let bare = set("type send play search scroll download click press write find show open move copy delete rename put set add make turn change create book order call email translate select drag remind tell ask read print insert replace check attach upload install get give bring take look use try start twenty go share")
    private static let whole = set("one ones left right top bottom beginning start side way middle front back corner end time please again")

    /// A piece without a sentence around it: "on the desktop", "my mum and dad", "when we got there". More may well come.
    private static func shape(_ all: [String]) -> End {
        var s = all
        while s.count > 1, let f = s.first, filler.contains(f) || ["so", "okay", "well", "and", "right", "now", "hey"].contains(f) { s.removeFirst() }
        if s.count > 1, s.last == "please" { s.removeLast() }
        let n = s.count, a = s[0], b = n > 1 ? s[1] : "", l = s[n - 1], j = n < 8 ? s.joined(separator: " ") : ""
        if all.last == "please", n > 2 { return .finished }
        if n == 1 { return bare.contains(a) && all.count < 3 || all.count == 2 && all[0] == "so" ? .unsure : .finished }
        if n <= 4, a == "i", ["think", "thought", "guess", "mean", "wondering", "thinking"].contains(l) { return .unsure }
        if n <= 4, ["she's like", "he's like", "log in", "sign in", "new email", "new message", "new note", "you know the one", "no the other", "if possible"].contains(j) || (a == "zoom" && l == "out" && n > 2) { return .unsure }
        // only a "when" or an "if", without what is to happen then
        if ["if", "when", "because", "while", "since", "once", "after", "before", "although", "whenever", "until", "unless", "as"].contains(a), n <= (a == "because" || a == "since" ? 6 : 7),
           !(a == "when" && (aux.contains(b) || b == "is")), !(n > 4 && a != "because" && s.indices.contains(where: { $0 > 1 && (orders(s[$0]) || s[$0] == "shut") && !det.contains(s[$0 - 1]) })), !(a == "as" && s.contains("possible")), !(a == "because" && l == "so"), n < 3 || a == "as" {
            // "if I ..., we ..." has a second one who does something
            let who = s.dropFirst().dropLast().filter { ["i", "you", "he", "she", "it", "we", "they", "i'll", "it's", "i'm", "you're", "we'll", "he's", "she's", "you'll", "it'll"].contains($0) }.count
            if who < 2 { return .unsure }
        }
        if n <= 4, a == "make", ["the", "my", "this"].contains(b), n == 3, !["bed", "call", "list"].contains(l) { return .open }
        if n < 7, a == "make", ["the", "my", "this", "all", "every"].contains(b), n > 3, has(cNoun, l), !["bold", "italic", "capital", "list", "call", "copy", "payment", "booking", "table", "folder", "video", "recording", "backup", "appointment", "invitation", "note", "invoice", "letter"].contains(l),
           s[2..<(n - 1)].allSatisfy({ adj.contains($0) || ordinal.contains($0) || cNoun.contains($0) || ["the", "my"].contains($0) }) { return .open }      // "make the first line"
        if n == 3, a == "turn", ["the", "my"].contains(b), !["page", "corner"].contains(l) { return .open }
        if n <= 3, a == "tell" || a == "ask", n == 2 || det.contains(b) { return kin.contains(l) ? .unsure : .open }
        if n == 2, a == "make" || a == "let", b == "it" || b == "them" { return .open }
        if n == 2, ["my", "your", "his", "her", "our", "their"].contains(a) || all[0] == "and" && a == "the" { return .unsure }
        if n <= 4, all[0] == "but" { return .unsure }
        if n == 2, a == "at", num(b) { return .finished }
        if whole.contains(l) || a == "from" && b == "the" { return .finished }
        // a place, a time or a thing alone
        if n <= 6, ["on", "in", "at", "for", "from", "with", "under", "to", "during", "by"].contains(a), b != "a" || a == "in", !s.contains(where: { finite.contains($0) }), a == "in" ? n > 2 : true, !s.contains("one"),
           !s.dropFirst(2).contains(where: { orders($0) && !has(cNoun, $0) }) { return .unsure }
        if n <= 5, n > 2, a == "all" || a == "both", det.contains(b), !s.contains(where: { finite.contains($0) || prep.contains($0) }) { return .unsure }
        if n <= 6, n > 2, ["the", "my", "your", "a", "that", "nobody", "somebody", "someone", "everybody", "everyone", "him", "her", "his", "our", "their"].contains(a), !s.contains(where: { finite.contains($0) || aux.contains($0) || neg.contains($0) || ["one", "ones", "same", "please", "other", "both", "too", "as", "again", "instead", "only", "not"].contains($0) }),
           n > 3 || s.contains("and"), !verbal(s) { return .unsure }
        return .finished
    }
    /// Whether anything in it is a verb; asked only for the few short pieces where the lists cannot tell.
    private static func verbal(_ s: [String]) -> Bool {
        let t = s.joined(separator: " "), g = NLTagger(tagSchemes: [.lexicalClass])
        g.string = t
        g.setLanguage(.english, range: t.startIndex..<t.endIndex)
        var v = false
        g.enumerateTags(in: t.startIndex..<t.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, _ in v = tag == .verb; return !v }
        return v
    }

    // MARK: For whom

    /// What the weights look at. Words, pairs of words, and pairs of kinds of words.
    static func features(_ s: [String]) -> [String] {
        var f: Set<String> = ["bias"]
        let n = s.count
        var k: [String] = []; k.reserveCapacity(n)
        for w in s {
            let c = kind(w)
            k.append(c ?? w)
            f.insert("w:" + w)
            if let c { f.insert("k:" + c) }
            if has(feel, w) { f.insert("k:feel") }
            if curse.contains(w) { f.insert("k:curse") }
            if past.contains(w) { f.insert("k:past") }
        }
        for i in 0..<max(0, n - 1) {
            f.insert("b:" + s[i] + "_" + s[i + 1])
            f.insert("p:" + k[i] + "_" + k[i + 1])
            if i + 2 < n { f.insert("t:" + k[i] + "_" + k[i + 1] + "_" + k[i + 2]) }
        }
        guard let a = s.first, let l = s.last else { return Array(f) }
        f.insert("f:" + a); f.insert("F:" + k[0]); f.insert("l:" + l); f.insert("L:" + k[n - 1])
        if n > 1 { f.insert("f2:" + a + "_" + s[1]); f.insert("F2:" + k[0] + "_" + k[1]) }
        f.insert("n:" + (n <= 2 ? "\(n)" : n <= 4 ? "4" : n <= 7 ? "7" : n <= 12 ? "12" : n <= 20 ? "20" : "99"))
        let c = s.contains { has(cNoun, $0) || app.contains($0) }, h = s.contains { has(hNoun, $0) || kin.contains($0) }
        f.insert("m:" + (c ? h ? "both" : "screen" : h ? "home" : "neither") + (cVerb.contains(a) ? "_c" : hVerb.contains(a) ? "_h" : ""))
        // called by a pet name: "come here love", not "send it to my love"
        if pet.contains(l), n > 1, !det.contains(s[n - 2]), !prep.contains(s[n - 2]) { f.insert("x:pet") }
        if pet.contains(a), n > 1, !aux.contains(s[1]) { f.insert("x:pet") }
        for i in 0..<n {
            if ["he", "she", "he's", "she's", "they", "they're", "we", "we're", "us", "him"].contains(s[i]) { f.insert("x:others") }
            if ["i", "we", "he", "she", "they"].contains(s[i]), i + 1 < n, past.contains(s[i + 1]) || (s[i + 1].count > 4 && s[i + 1].hasSuffix("ed")) { f.insert(i < 2 ? "x:story1" : "x:story") }
            if ["your", "you're", "you've"].contains(s[i]) { f.insert("x:yours") }
            if i > 0, s[i - 1] == "your", has(hNoun, s[i]) || kin.contains(s[i]) || has(pVerb, s[i]) { f.insert("x:yourhome") }
            if i > 0, i < n, cVerb.contains(s[i]), ["and", "you", "please", "then", "to", "me"].contains(s[i - 1]) { f.insert("x:does") }
        }
        // "you clicked the wrong one", "you missed a row": what the computer did; "you left the tap on": what a person did
        for i in 0..<n - 1 where s[i] == "you" && (did.contains(s[i + 1]) || s[i + 1].hasSuffix("ed") && has(cVerb, s[i + 1])) { f.insert(h ? "x:youdid_home" : c ? "x:youdid_screen" : "x:youdid") }
        // Something is wrong with a thing on the screen, or in the house
        if s.contains(where: { fault.contains($0) }) { f.insert("x:fault_" + (c ? h ? "both" : "screen" : h ? "home" : "")) }
        if s.contains("us") || s.contains("our"), h == false { f.insert("x:our_" + (c ? "screen" : "")) }
        if sells(s) { f.insert("x:sells") }
        if let i = (0..<n - 1).first(where: { ["can", "could", "would", "will"].contains(s[$0]) && s[$0 + 1] == "you" }), i < 4 {
            let v = i + 2 < n ? (["please", "just", "maybe", "also", "quickly"].contains(s[i + 2]) && i + 3 < n ? s[i + 3] : s[i + 2]) : ""
            f.insert("x:canyou_" + (cVerb.contains(v) ? "c" : hVerb.contains(v) ? "h" : pVerb.contains(v) ? "p" : "?"))
        }
        return Array(f)
    }
    private static let did = set("clicked typed missed skipped deleted opened closed put pasted copied moved sorted spelled misspelled forgot left saved made removed changed added sent wrote did went selected scrolled")
    private static let fault = set("wrong blank empty missing blurry frozen froze stuck crooked upside typo typos mistake mistakes error errors twice loading narrow wide cut gone disappeared broken locked white grey slow damaged corrupted")
    private static let selling = set("our us now today free percent tuned subscribe description conditions call stocks break messages win brought ninety swipe tonight evening share viewers limited")
    /// The voice of a television, a video or a telephone line: "download our app today", "call now", "stay tuned".
    private static func sells(_ s: [String]) -> Bool {
        guard s.contains(where: selling.contains) else { return false }
        let j = " " + s.joined(separator: " ") + " "
        return [" our app ", " our website ", " our store", " our page ", " our channel ", " call now ", " call us ", " order now ", " shop now ", " join us ", " visit us ", " visit our ", " follow us ", " sign up today ", " absolutely free ", " for free ", " percent off ", " stay tuned ", " to subscribe", " and subscribe", " subscribe to ", " in the description ", " terms and conditions apply ", " your call ", " limited time ", " while stocks last", " after the break", " after these messages", " win a ", " and win ", " to win ", " brought to you by ", " only ninety nine ", " swipe up ", " tonight on ", " this evening on ", " like and share ", " viewers "].contains { j.contains($0) }
    }
    private static func kind(_ w: String) -> String? {
        if number.contains(w) || w.first?.isNumber == true { return "NUM" }
        if app.contains(w) { return "APP" }
        if day.contains(w) { return "DAY" }
        if ordinal.contains(w) { return "ORD" }
        if cVerb.contains(w) { return "CV" }
        if hVerb.contains(w) { return "HV" }
        if has(kin, w) { return "KIN" }
        if has(cNoun, w) { return "CN" }
        if has(hNoun, w) { return "HN" }
        if pVerb.contains(w) { return "PV" }
        if has(cVerb, w) { return "CVX" }
        if has(pVerb, w) { return "PVX" }
        return nil
    }

    static func towards(_ text: String, labels: [String]) -> Double {
        let t = short(text)
        let base = named(t)?.rest ?? t
        if thinking(base) { return 0 }
        var s = words(base).map(\.s)
        while s.count > 1, filler.contains(s[0]) { s.removeFirst() }
        if s.isEmpty || strange(s) { return 0 }
        let c = steering(base)
        if c.bare, c.cue != .none { return 0 }              // "stop" can be for anybody; Talk weighs whether something is running
        // "hold on the kettle is boiling": a steering word was understood, so the words after it may not turn it away as if it were clearly for somebody else.
        // "four", "on Sunday", "the third": a bare answer says nothing about who it is for.
        let answer = s.count < 5 && s.contains { num($0) || day.contains($0) || ordinal.contains($0) } && s.allSatisfy { num($0) || day.contains($0) || ordinal.contains($0) || ["the", "on", "at", "in", "for", "and", "of", "or"].contains($0) }
        let floor = answer ? 0.0 : c.cue == .none ? -1.0 : -0.25
        if s.count > 2, ["tell", "ask", "get", "told", "asked"].contains(s[0]), s[1] == "it", ["to", "if", "what", "where", "when", "who", "how", "whether", "for", "that", "about"].contains(s[2]) { return -0.4 }
        let (low, high) = bounds(s)
        var x = judge(s)
        if s.count < 5, let w = s.last(where: { !["please", "now", "again", "still"].contains($0) }), ["louder", "quieter", "softer", "faster", "slower", "bigger", "smaller", "larger", "higher", "lower", "brighter", "darker", "wider", "narrower", "shorter", "longer", "simpler"].contains(w),
           s.dropLast(s.last == w ? 1 : 2).allSatisfy({ ["a", "bit", "little", "much", "even", "some", "more", "make", "it", "and", "way", "lot"].contains($0) }) { x = max(x, 0.45) }
        // A long story with the wish at its end: "so there's this email from ... and I need you to find it". The wish tells more than the story.
        if s.count > 13, let k = wish(s) {
            let r = Array(s[k...]), y = max(bounds(r).0, min(bounds(r).1, judge(r)))
            x = 0.3 * x + 0.7 * y
            return min(1, max(floor, x + named(s, labels)))
        }
        return min(1, max(floor, max(low, min(high, x + named(s, labels)))))
    }
    /// Where the wish begins in a long text that begins with something else.
    private static func wish(_ s: [String]) -> Int? {
        let n = s.count
        func starts(_ k: Int) -> Int? {
            if k + 3 < n, ["can", "could", "would"].contains(s[k]), s[k + 1] == "you" { return k }
            if k + 4 < n, s[k] == "i", ["need", "want"].contains(s[k + 1]), s[k + 2] == "you", s[k + 3] == "to" { return k + 4 }
            if ["so", "please", "just", "then", "and"].contains(s[k]), k + 2 < n {
                var j = k + 1
                while j < n - 2, ["please", "just", "then", "go", "now"].contains(s[j]), j < k + 4 { j += 1 }
                if order(s, j), cVerb.contains(s[j]) || s[k] != "and" && s[k] != "then" { return j }
            }
            return nil
        }
        if let f = s.first, order(s, 0) || ["can", "could", "please"].contains(f) { return nil }       // the wish came first: all of it counts
        return (4..<max(5, n - 2)).first { starts($0) != nil }.flatMap(starts)
    }
    private static let toMac = set("type click scroll download upload install uninstall rename screenshot tweet minimise minimize maximise maximize google refresh bookmark summarise summarize translate reply email zoom undo redo unsubscribe draft compose paste format highlight dictate double-click retype proofread archive quit launch log")
    /// What the weights may not overrule: "type I love you mom" is dictated, "he said ..." is told to somebody.
    static func bounds(_ s: [String]) -> (Double, Double) {
        var i = 0
        while i < s.count - 1, i < 4, ["please", "now", "and", "then", "also", "kindly", "just", "okay", "so", "yes", "no", "can", "could", "would", "you", "actually"].contains(s[i]) { i += 1 }
        let a = s[i], b = i + 1 < s.count ? s[i + 1] : "", n = s.count
        let l = s[n - 1]
        let calls = n > 2 && s[n - 2] == "my" && ["darling", "love", "dear", "angel", "girl", "boy", "friend"].contains(l) && !prep.contains(s[n - 3]) && !orders(s[n - 3]) && s[n - 3] != "and" || n > 1 && (pet.contains(l) && !det.contains(s[n - 2]) && !prep.contains(s[n - 2]) && !["and", "love", "or", "dear"].contains(s[n - 2]) || pet.contains(s[0]) && !aux.contains(s[1]) && s[0] != "love")
        let yours = s.contains("your")
        let does = toMac.contains(a) || a == "write" && !["your", "it", "that", "me", "down", "everything", ""].contains(b) || a == "search" && ["for", "my", "the"].contains(b) || a == "double" && b == "click" || a == "take" && s.contains("screenshot")
            || (a == "send" || a == "write") && s.prefix(i + 4).contains { ["message", "email", "text", "note", "letter"].contains($0) } || a == "note" && b == "to" || a == "remind" && b == "me" || a == "add" && s.contains("calendar")
            || ["put", "add", "save"].contains(a) && s.indices.contains { $0 > i + 1 && ["diary", "journal", "calendar", "notes"].contains(s[$0]) && s[$0 - 1] == "my" }
        // "type I love you mom" is dictated; "paste it over there darling", "type faster babe" are said to somebody
        let spells = ["type", "write", "dictate", "reply", "tweet"].contains(a) && n - i > 3 && !["it", "that", "this", "faster", "slower", "your", "down", "to", "in", "on", "me", "the", "a", "my"].contains(b)
        if does, n > i + 1, spells || !(calls && (n < 8 || l != "everyone" && l != "everybody" && l != "dad" && l != "mom" && !["message", "email", "text", "note", "letter", "saying", "says"].contains(where: s.contains))), !yours || spells || s.contains("message"), spells || !sells(s) { return (a == "note" || a == "write" && n - i < 4 ? -0.3 : 0.45, 1) }
        if calls { return (-1, 0) }
        if a == "play", s[(i + 1)...].dropFirst().contains("by"), !yours { return (0.1, 1) }                                             // "play ... by ..."
        // "no sweetie not now open the next picture": some of it is for somebody else
        if s.indices.contains(where: { $0 < n - 1 && ["babe", "honey", "darling", "sweetie", "sweetheart", "love", "daddy", "mommy", "mom", "dad", "baby", "hun", "bro", "granny", "guys", "kids"].contains(s[$0]) && $0 > 0 && ["no", "yes", "okay", "wait", "on", "minute", "you", "hey", "now", "oh", "please", "my", "coming", "sorry"].contains(s[$0 - 1]) && !(s[$0 - 1] == "you" && s[$0] == "love") && !(s[$0 - 1] == "my" && (s[$0] != "love" && s[$0] != "darling" || $0 > 1 && ["to", "from", "for", "with", "of"].contains(s[$0 - 2]))) && !(s[$0 - 1] == "on" && $0 > 1 && s[$0 - 2] != "hang" && s[$0 - 2] != "hold") }) { return (-1, 0.33) }
        // "text my brother I'm outside", "print the boarding passes"
        if !yours, n - i > 2, (a == "text" || a == "message") && n - i > 4 && !["me", "us", "when"].contains(b) || a == "print" && det.contains(b) { return (-0.1, 1) }
        if sells(s) { return (-1, 0.3) }
        // Asked for something somewhere in it, or a question about what is on the Mac: the weights decide.
        let request = s.indices.contains { order(s, $0) && ($0 == i || $0 > 2 && !["i", "we", "they", "to", "he", "she", "the", "a", "my", "your", "you"].contains(s[$0 - 1])) || ($0 + 1 < n && ["can", "could", "would"].contains(s[$0]) && s[$0 + 1] == "you") } || s[0] == "let's"
        if pVerb.contains(a), !["hold", "press", "listen"].contains(a), !request { return (-1, 0.1) }
        if ["he", "she", "they", "he's", "she's", "they're", "we", "we're", "we've"].contains(a) { return (-1, request ? 0.34 : 0.1) }
        if ["did", "are", "have", "do", "were"].contains(a), ["you", "we", "they", "the"].contains(b) || a == "have", !s.contains(where: { app.contains($0) }) { return (-1, 0.3) }
        // Things in a room are moved by people: "put the picture above the couch"
        if ["put", "hang", "move", "bring", "give", "get", "open", "close", "turn", "cut", "find", "check", "leave", "take"].contains(a), s.contains(where: { hNoun.contains($0) || pet.contains($0) }) || (b == "a" && l == "window"), !s.contains(where: { app.contains($0) || ["folder", "file", "email", "emails", "picture", "pictures", "app", "tab", "page", "list", "website", "calendar", "text", "document", "notes", "photo", "photos", "screen", "recipe", "cheapest", "price", "prices", "online", "internet", "cheap"].contains($0) || has(cNoun, $0) && !roomy.contains($0) }) || s.contains("wall") || s.contains("couch") || s.indices.contains(where: { $0 > 2 && places.contains(s[$0]) && det.contains(s[$0 - 1]) && prep.contains(s[$0 - 2]) }) { return (-1, 0.3) }
        if curse.contains(a) { return (-1, 0.1) }
        if !request, !wh.contains(a), !aux.contains(a), yours || s.contains(where: { past.contains($0) || ["we", "us", "he", "she", "they"].contains($0) }) { return (-1, 0.3) }
        if yours || s.contains("we"), n < 12, !request { return (-1, 0.34) }
        return (-1, 1)
    }
    private static let places = set("wall couch desk fridge drawer shelf counter floor cupboard bed oven kitchen garage car sink basket bag pocket door gate garden")
    /// On a screen and in a room alike.
    private static let roomy = set("window windows box boxes table tables bin trash key keys paper light line lines bar tile tiles space button buttons drive menu ticket tickets map maps size tab tabs book cover record note cable letter letters camera speaker clock alarm copy cut chat space space version program package class pen mat border heading picture battery statement login")
    private static func judge(_ s: [String]) -> Double {
        var c = 0.0, o = 0.0
        for f in features(s) { if let w = weights[f] { c += w.0; o += w.1 } }
        // How likely it is for a computer, for another person, or for either; the rest of 1 says nothing.
        let m = max(c, o, 0), a = exp(c - m), b = exp(o - m), e = exp(-m)
        return (a - b) / (a + b + e)
    }
    /// A name from the screen in the words speaks for the computer, more so after "click" or "open".
    private static func named(_ s: [String], _ labels: [String]) -> Double {
        var best = 0.0
        let line = " " + s.joined(separator: " ") + " ", said = Set(s)
        for l in labels.prefix(400) where l.utf8.count > 1 && l.utf8.count < 80 {
            // Most labels are not in it: their first word tells.
            guard let h = l.split(maxSplits: 1, whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "\u{2019}" && $0 != "-" }).first, h.contains("\u{2019}") || said.contains(h.lowercased()) else { continue }
            let x = words(l).map(\.s)
            guard !x.isEmpty, x.count <= s.count, line.contains(" " + x.joined(separator: " ") + " "), let i = s.indices.first(where: { $0 + x.count <= s.count && s[$0] == x[0] && Array(s[$0..<$0 + x.count]) == x }) else { continue }
            if x.count == s.count { return 0.5 }
            let told = s[..<i].contains { ["click", "press", "open", "select", "choose", "tap", "close", "tick", "find", "go", "scroll", "switch", "show"].contains($0) } && i < 6
            best = max(best, told ? 0.4 : x.count > 1 ? 0.25 : l.count > 4 && !hNoun.contains(x[0]) && !kin.contains(x[0]) ? 0.12 : 0.03)
        }
        return best
    }
    // MARK: Going on after a pause

    /// How many words are said twice around the pause: "open the" + "the calendar" -> 1, "can you open" + "can you open the" -> 3
    private static func overlap(_ d: [String], _ t: [String]) -> Int {
        var k = min(d.count, t.count, 12)
        while k > 0 { if Array(d.suffix(k)) == Array(t.prefix(k)) { return k }; k -= 1 }
        return 0
    }
    static func goesOn(_ text: String, after draft: String) -> Bool {
        let d = words(short(draft)).map(\.s)
        var t = words(short(text)).map(\.s)
        guard !d.isEmpty, !t.isEmpty else { return false }
        if thinking(text) { return true }                       // still at it
        if cue(text) != .none { return false }                  // steers, or takes the draft back
        while t.count > 1, filler.contains(t[0]) { t.removeFirst() }
        if named(text) != nil { return false }                  // called anew
        if ["the", "a", "an", "my", "your", "our", "their", "every"].contains(d.last!), subject.contains(t[0]) || aux.contains(t[0]) || neg.contains(t[0]) || wh.contains(t[0]) || ["yes", "no", "okay", "sure", "thanks", "hello", "hi", "hey", "i'm", "i'll", "i've", "i'd", "you're", "we're", "it's", "that's", "let's", "and", "but", "or", "because", "so"].contains(t[0]) { return false }
        let e = end(draft)
        var trimmed = d
        while trimmed.count > 1, filler.contains(trimmed.last!) { trimmed.removeLast() }
        let l = trimmed.last!, a = t[0], b = t.count > 1 ? t[1] : ""
        if e != .finished, overlap(trimmed, t) > 0 { return true }
        let linking = ["and", "or", "but", "then", "because", "with", "to", "from", "for", "into", "onto", "about", "which", "that", "called", "saying", "until", "except", "instead", "of", "by", "at", "on", "in", "under", "between", "than", "so", "also", "as", "if", "when", "where", "who", "plus", "before", "after", "without", "using", "named", "too"].contains(a)
        // a whole new wish or question
        let turned = t.indices.prefix(5).dropFirst().contains { $0 + 1 < t.count && aux.contains(t[$0]) && (subject.contains(t[$0 + 1]) || det.contains(t[$0 + 1])) }      // "what time is it"
        let asks = (wh.contains(a) && (aux.contains(b) || turned || b == "about" || a.hasSuffix("'s"))) || (aux.contains(a) && subject.contains(b)) || ["hey", "hello", "hi", "okay", "thanks"].contains(a)
        let wish = order(t, 0) && t.count > 1 && (det.contains(b) || object.contains(b) || app.contains(b) || ["up", "down", "off", "out", "back", "on"].contains(b))
        if thinking(draft) { return true }
        if e == .open, half(d) == .open { return true }         // "when the download is done" + "open it"
        switch e {
        case .finished: return linking && !asks && !(a == "that" || a == "so" || a == "also" || a == "after" && t.count > 6)
        case .unsure:
            if linking && !asks { return true }
            // "in the document from yesterday" + "open the last page"; "log in" + "open Safari"
            return !asks && (!wish || !orders(trimmed[0])) && end(text) != .open || (wish && !orders(trimmed[0]))
        case .open:
            if asks { return ["and", "but", "or", "because", "if", "know", "know if", "me", "then", "so", "um", "that"].contains(l) || conj.contains(l) || (wh.contains(a) && ["to", "of", "about", "check", "find", "out", "for", "on", "into"].contains(l)) || ["when", "where", "who", "how"].contains(a) && !b.hasSuffix("s") }
            // "can you" + "open the door" goes on; "open the" + "close the window" does not
            if wish { return subject.contains(l) || conj.contains(l) || aux.contains(l) || ["to", "please", "just", "that", "says", "say", "write", "type", "called", "me", "let's", "don't", "saying", "maybe", "kindly", "also", "i'll", "we'll", "you'll"].contains(l) || neg.contains(l) }
            return true
        }
    }

    static func join(_ draft: String, _ text: String) -> String {
        let dw = words(draft), tw = words(text)
        guard let t0 = tw.first else { return draft.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !dw.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        // "open the um" + "calendar": the small sound goes, and the mark a pause can leave behind
        var n = dw.count
        while n > 1, filler.contains(dw[n - 1].s) { n -= 1 }
        var from = 0
        while from < tw.count - 1, filler.contains(tw[from].s) { from += 1 }
        let k = overlap(dw[..<n].map(\.s), tw[from...].map(\.s))
        var head = String(draft[..<dw[n - 1].at.upperBound])
        if let c = draft[dw[n - 1].at.upperBound...].first, "\"')%\u{201D}".contains(c) { head.append(c) }
        guard k < tw.count - from else { return head }
        let first = tw[from + k], raw = String(text[first.at])
        // Marks right before the first word belong to it: a quote, a currency sign.
        var start = first.at.lowerBound
        if start > text.startIndex, from + k == 0 || text[text.index(before: start)] != " " {
            let p = text.index(before: start)
            if "\"'($\u{201C}\u{20AC}\u{00A3}#@/".contains(text[p]) { start = p }
        }
        var rest = text[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        if first.at == t0.at || k > 0 || from > 0, raw.first?.isUppercase == true, small(raw, first.s, text), let r = rest.range(of: raw) {
            rest.replaceSubrange(r, with: raw.prefix(1).lowercased() + raw.dropFirst())
        }
        return head + " " + rest
    }
    /// Whether a capital is there only because the recogniser began anew: "Search field" -> "search field", but "Safari", "Thabo", "I", "PDF".
    private static func small(_ raw: String, _ s: String, _ text: String) -> Bool {
        if s == "i" || s.hasPrefix("i'") || day.contains(s) && !["today", "tomorrow", "yesterday", "tonight", "noon", "midnight", "morning", "afternoon", "evening", "weekend"].contains(s) && s != "may" && s != "march" { return false }
        if raw.count > 1, raw.dropFirst().contains(where: \.isUppercase) { return false }
        if sureName.contains(s) { return false }
        if app.contains(s) { return ["calendar", "notes", "photos", "maps", "pages", "numbers", "drive", "preview", "terminal", "word", "mail", "teams", "signal"].contains(s) }
        // Only words that are surely ordinary ones: a capital too many does no harm, a name in small letters does.
        guard known(s) || english.contains(s) || det.contains(s) || object.contains(s) || ordinal.contains(s) else { return false }
        guard ["mark", "will", "rose", "bill", "grace", "hope", "joy", "may", "art", "frank", "jack", "pat", "sue", "drew", "faith", "dean", "miles", "chase", "grant", "peter", "guy", "ray", "penny", "daisy", "ruby", "lily", "iris", "ivy", "april", "june", "august", "summer", "autumn", "dawn", "eve", "robin", "bob", "rob", "gene", "dale", "glen", "cliff", "clay", "mercy", "patience", "precious", "gift", "blessing", "trust", "innocent", "wade", "skip", "chuck", "drew"].contains(s) else { return true }
        // "Mark" can be a person or a wish: what comes next tells.
        let g = NLTagger(tagSchemes: [.nameType]), full = "ask " + text
        g.string = full
        g.setLanguage(.english, range: full.startIndex..<full.endIndex)
        guard let r = full.range(of: raw) else { return false }
        if let t = g.tag(at: r.lowerBound, unit: .word, scheme: .nameType).0, [.personalName, .placeName, .organizationName].contains(t) { return false }
        return !["will", "peter", "bob", "frank", "jack", "pat", "sue"].contains(s)
    }

    // MARK: Answers

    private static let yesNo = phrases("""
        yes|no|yes please|no thanks|no thank you|sure|sure thing|okay|okay yes|yes okay|of course|definitely|absolutely|certainly|please do|go ahead|yes go ahead|do it|yes do it|please|not now|not yet|not really|maybe|maybe later|later|don't|no don't|please don't
        |correct|that's right|right|exactly|that's correct|that's it|sounds good|that's fine|fine|perfect|great|go for it|yes i do|no i don't|i do|i don't|yes that's right|no that's wrong|i think so|i don't think so|yes that's fine|not this time|never|leave it|yes the same|it is|it isn't|it's not|yes it is|no it isn't|no it's not|no leave it|no need|skip it|better not|rather not|i'd rather not|why not|no not yet|yes i am|no i'm not|yes all of them|no just this one|no just one|no just that|cancel|send it|yes send it|no keep it|keep it|delete it|yes delete it|save it|yes save it|don't save it
        """)
    /// A tale: somebody who did something.
    private static func tale(_ t: [String]) -> Bool { t.contains { ["he", "she", "they", "we", "you", "your", "are"].contains($0) } }
    private static let any = phrases("""
        i don't know|i don't mind|you choose|you decide|you pick|whatever|whichever|either|either one|any|any of them|any one|anything|both|both of them|all|all of them|none|none of them|neither|it doesn't matter|doesn't matter|i'm not sure|not sure|no idea|surprise me|whatever you like|whatever you think|whichever you like|up to you|it's up to you|nothing|nobody|everything|everyone|the same|same as before|same as last time|the usual|as usual|the default|i don't care
        """)
    static func answers(_ text: String, to question: String) -> Double {
        let base = named(short(text))?.rest ?? short(text)
        var t = words(base).map(\.s)
        let q = words(short(question)).map(\.s)
        guard !q.isEmpty, !t.isEmpty else { return 0 }
        while t.count > 1, filler.contains(t[0]) || ["well", "oh"].contains(t[0]) || (t[0] == "okay" && t.count > 2) { t.removeFirst() }
        while t.count > 1, ["please", "thanks"].contains(t.last!) { t.removeLast() }
        if thinking(base) && t.joined(separator: " ") != "or" { return 0.1 }
        let j = t.joined(separator: " "), n = t.count, a = t[0], b = n > 1 ? t[1] : ""
        let ql = q.joined(separator: " ")
        // The question is the last thing that was said before it stands: "I found two. Which one?"
        let asked = q.suffix(14)
        let ask = asked.first { wh.contains($0) } ?? (ql.contains("which") ? "which" : "")
        let either = asked.contains("or")
        let closed = ask.isEmpty && !either || ql.contains("should i") && ask.isEmpty || ql.contains("shall i") && ask.isEmpty || ql.contains("want me to") && ask.isEmpty
        if yesNo.contains(j) { return closed ? 1 : either ? 0.6 : ["later", "not now", "cancel", "never", "skip it", "leave it"].contains(j) ? 0.7 : 0.4 }
        if any.contains(j) { return closed ? 0.6 : 0.95 }
        switch cue(base) {
        case .stop, .wait, .goOn, .scrap: return closed ? 0.6 : 0.3
        case .correction: return 0.7
        case .none: break
        }
        // Another question, or a tale, is no answer.
        let question = (wh.contains(a) && !["when", "where", "whatever"].contains(a)) || (aux.contains(a) && subject.contains(b)) || (["when", "where"].contains(a) && aux.contains(b))
        if question { return a == "can" || a == "could" ? 0.2 : 0.1 }
        // Words of the question in it, apart from the small ones: "the invoice or the receipt?" / "the receipt"
        let empty = det.union(prep).union(aux).union(subject).union(object).union(wh).union(conj).union(["please", "one", "want", "like", "not", "no", "yes"])
        let common = Set(t).subtracting(empty).intersection(Set(q).subtracting(empty)).count
        var x = 0.0
        if ["yes", "no", "sure"].contains(a) { x = closed ? 0.85 : 0.5 }
        let time = t.contains { day.contains($0) || num($0) || ["now", "later", "soon", "next", "week", "month", "o'clock", "half", "after", "before", "asap", "hour", "minutes"].contains($0) }
        let count = t.contains { num($0) || ["few", "many", "all", "none", "couple", "dozen", "most"].contains($0) }
        let choice = t.contains { ["one", "ones", "first", "second", "third", "last", "other", "latest", "newest", "oldest", "top", "bottom", "left", "right", "bigger", "smaller", "middle", "cheaper", "cheapest"].contains($0) || adj.contains($0) }
        let place = ["in", "on", "at", "to", "under", "from", "into", "next", "here", "there", "inside", "over"].contains(a)
        let thing = ["the", "a", "an", "my", "this", "that", "these", "those", "his", "her", "our", "just", "only", "it's", "maybe", "i"].contains(a) || n <= 3
        switch ask {
        case "which", "whose": x = max(x, choice ? 0.95 : thing || num(a) ? 0.75 : 0.3)
        case "when", "when's": x = max(x, time ? 0.95 : 0.25)
        case "where", "where's": x = max(x, place ? 0.9 : n <= 5 && thing ? 0.7 : 0.3)
        case "who", "whom", "who's": x = max(x, kin.contains(t.last!) || a == "to" || n <= 3 && !time ? 0.85 : 0.35)
        case "how": x = max(x, ql.contains("how many") || ql.contains("how much") || ql.contains("how long") || ql.contains("how often") || ql.contains("how big") || ql.contains("how old") ? (count || time ? 0.95 : 0.25) : n <= 8 ? 0.6 : 0.35)
        case "what", "what's":
            if ql.contains("what time") || ql.contains("what day") || ql.contains("what date") { x = max(x, time ? 0.95 : 0.25) }
            else if ql.contains("what number") || ql.contains("what size") { x = max(x, count || choice ? 0.95 : 0.35) }
            else { x = max(x, n <= 4 ? 0.8 : n <= 9 ? 0.7 : 0.55) }                       // "What should it say?" can be anything
        default: x = max(x, either ? (common > 0 ? 0.9 : choice ? 0.75 : 0.3) : closed ? 0.2 : 0.4)
        }
        if common > 0 { x = min(1, max(x, 0.6) + 0.1 * Double(common)) }
        // Plainly for another person, however well it would fit
        let to = strange(t) ? 0 : judge(t)
        if to < -0.35 { x *= x > 0.85 && n < 7 && !tale(t) ? 0.85 : n <= 3 ? 0.8 : max(0.15, 1 + to) }
        else if n > 3, order(t, 0), common == 0, !ql.contains("what should") && !ql.contains("what would") && !ql.contains("what do") { x *= 0.5 }   // a new wish
        return x
    }

    // MARK: What was learned

    /// Made by train.py from sentences.json. Each entry: what is looked at, then two letters: how much it speaks for a computer and for another person.
    private static let weights: [String: (Double, Double)] = {
        var o: [String: (Double, Double)] = [:]
        for e in learned.utf8.split(separator: 32) where e.count > 2 {
            let v = e.suffix(2).map { Double(Int($0) - 80) / 10 }       // "P" is 0, one letter further 0.1
            o[String(decoding: e.dropLast(2), as: UTF8.self)] = (v[0], v[1])
        }
        return o
    }()
    //<weights
    private static let learned = """
        F2:CV_APPXP F2:CV_CNPQ F2:CV_HNPS F2:CV_HV[G F2:CV_NUMTP F2:CV_aPO F2:CV_allUP F2:CV_anYK F2:CV_dearWK F2:CV_downNV F2:CV_everythingSQ F2:CV_forRK F2:CV_inUP F2:CV_itGP F2:CV_meRN F2:CV_myUN F2:CV_onTP F2:CV_someJM \
        F2:CV_somethingQJ F2:CV_surePN F2:CV_thatHO F2:CV_theseUO F2:CV_this[L F2:CV_toQP F2:CV_upWO F2:CV_weYG F2:CV_yesTO F2:CV_yourLT F2:HV_CVX[P F2:HV_HNLQ F2:HV_HVNO F2:HV_KINLP F2:HV_PVXOX F2:HV_aPL F2:HV_againLK F2:HV_aheadPN \
        F2:HV_andPR F2:HV_backTL F2:HV_everythingUL F2:HV_forPN F2:HV_herJN F2:HV_himHH F2:HV_iNI F2:HV_inZK F2:HV_itGM F2:HV_mePO F2:HV_mySJ F2:HV_outPO F2:HV_ridRL F2:HV_someOQ F2:HV_thatPJ F2:HV_themFD F2:HV_theseRR F2:HV_thisTP \
        F2:HV_toQR F2:HV_upTP F2:HV_youOR F2:HV_yourPV F2:NUM_CNPT F2:NUM_ORDTM F2:NUM_momentNL F2:NUM_moreQQ F2:ORD_CNZN F2:PV_itLM F2:PV_meNL F2:PV_myPR F2:PV_onOP F2:PV_thatMH F2:PV_theQP F2:PV_thisLU F2:PV_upOO F2:PV_yourPJ F2:a_bitPG \
        F2:a_littleUI F2:actually_HVVP F2:and_CVXP F2:and_HVWL F2:and_thenNQ F2:and_whatSQ F2:are_thereWL F2:are_youPQ F2:before_youUN F2:can_youOP F2:could_youPM F2:did_theTP F2:did_youNQ F2:do_iVM F2:do_itNK F2:do_youJP F2:does_thisUL \
        F2:don't_HVMJ F2:don't_PVPX F2:excuse_meNQ F2:forget_thePO F2:good_DAYKP F2:has_theQQ F2:he_CVXPQ F2:how_doSN F2:how_farRP F2:how_longOL F2:how_manyPN F2:how_muchNP F2:how_oldRK F2:how_wasLR F2:i'd_likeRQ F2:i'll_CVPQ F2:i'll_HVMW \
        F2:i'm_CVXRO F2:i'm_goingPS F2:i've_beenPR F2:i've_gotPR F2:i_CVXPR F2:i_HVKU F2:i_don'tPL F2:i_gotPR F2:i_likeQL F2:i_lostOK F2:i_lovePT F2:i_meanPM F2:i_meantNM F2:i_needQP F2:i_saidIM F2:i_sentPR F2:i_thinkOP F2:i_toldPN \
        F2:i_wantTK F2:i_wasNO F2:if_youLR F2:in_theNM F2:instead_ofPS F2:is_itNJ F2:is_thatLP F2:is_thePT F2:is_thereQM F2:is_thisLK F2:it's_inQP F2:it's_notMO F2:it's_thePM F2:it's_tooJJ F2:it_saysSP F2:it_shouldUN F2:it_wasMV \
        F2:just_aLL F2:just_theTM F2:kindly_CVPK F2:let's_CVPT F2:let's_HVNQ F2:my_CNPS F2:my_KINPT F2:never_mindJP F2:new_CNTO F2:no_CNVM F2:no_HVPI F2:no_iOP F2:no_it'sLO F2:no_noMM F2:no_notOM F2:no_theNL F2:not_soQI F2:not_thatPN \
        F2:now_CVUO F2:now_HVPR F2:okay_HVHL F2:okay_nowVP F2:okay_soPO F2:on_theRJ F2:only_theVO F2:please_CVST F2:please_HVPN F2:please_PVNN F2:she_CVXPR F2:so_iPQ F2:sorry_iPO F2:sorry_notOI F2:thank_youKN F2:that's_enoughKM \
        F2:that's_notPO F2:that's_tooMK F2:that_CNPT F2:that_wasLL F2:the_APPPT F2:the_CNPR F2:the_CVQP F2:the_HNPX F2:the_KINPQ F2:the_NUMTM F2:the_ORDPK F2:the_thingMN F2:there's_aQP F2:there_wasQP F2:this_CNSP F2:this_HNPS F2:we_CVXPS \
        F2:we_haveML F2:we_needMO F2:we_shouldPU F2:what's_NUMRK F2:what's_inRP F2:what's_onVN F2:what's_thatII F2:what's_theRO F2:what_CNPT F2:what_aboutGK F2:what_areRO F2:what_didPL F2:what_doMP F2:what_doesQM F2:what_iWN F2:what_isSG \
        F2:when_doesNL F2:when_isOM F2:where_areMN F2:where_doOO F2:where_isQP F2:which_CNVN F2:which_NUMNI F2:who_isPG F2:who_leftNT F2:who_sentRP F2:who_wonVL F2:why_arePR F2:why_didSP F2:why_doesVO F2:why_isPO F2:will_youPS \
        F2:would_youSO F2:yes_HVML F2:you_CVXVM F2:you_HVMR F2:you_canMK F2:you_didn'tQS F2:you_forgotRR F2:you_knowNO F2:you_leftRP F2:you_missedQQ F2:you_mustPR F2:your_HVPR F:APPPS F:CNOW F:DAYIR F:HNOV F:KINPU F:ORDPS F:aQP F:abegVN \
        F:actuallyPM F:afterTR F:allIO F:alsoWN F:andUP F:arePR F:asNQ F:atMN F:beMP F:becauseLS F:beforeVN F:butJS F:canNP F:claudeNU F:doPN F:doesPT F:don'tIP F:enoughOQ F:everyPU F:excuseNQ F:foldPM F:forPS F:forgetOO F:goodJR \
        F:greatNS F:hasPU F:havePQ F:heNX F:he'sOT F:helloKV F:hereMT F:heyPJ F:hiLT F:howPK F:how'sMQ F:i'dQR F:i'llOY F:i'mNU F:i'vePV F:ignoreKI F:inPK F:insteadPQ F:isPN F:itSN F:it'sOM F:justNO F:kindlyQJ F:lessUL F:let'sOP F:myNY \
        F:neverPL F:newWO F:niceMS F:noLO F:nowUP F:onMF F:onceUP F:onlyVQ F:orLJ F:pleasePO F:ratherSK F:sameSR F:sayNP F:scrapLL F:sheMY F:she'sPX F:sorryLO F:thankKN F:thanksJM F:thatNP F:that'sLK F:thePW F:thenTP F:thereSP F:there'sQP \
        F:theyPV F:thisPU F:weLT F:we'rePV F:wellLQ F:whatPL F:what'sQK F:whenTJ F:wherePM F:where'sMM F:whichTK F:whoPR F:who'sKT F:whosePW F:whySP F:willPI F:withRI F:wouldSO F:wrongMR F:yesPR F:youPT F:you'reKP F:you'veNU F:yourPV \
        L:CNUP L:CVVP L:CVX]H L:HVPO L:NUMLJ L:ORDNL L:PVP] L:PVXRS L:aXP L:aboutTP L:afterWL L:againLP L:aheadLL L:allPM L:aloneNS L:alreadyKP L:anythingNH L:areMP L:aroundPQ L:asSK L:asleepPT L:atTP L:awayPJ L:backOM L:bankPN L:barTO \
        L:beUM L:beforeNG L:beginningPI L:betterGN L:bigUL L:biggerZK L:billOO L:bitQO L:blueUM L:boardNU L:bottomTP L:brightSO L:butLR L:bySP L:byeMS L:calledPL L:cardPV L:coldMU L:cornerUP L:darkQQ L:dateRG L:dayQS L:daysLV L:doUH \
        L:doingIL L:doneLP L:englishRM L:enoughJM L:everyonePR L:everythingRO L:everywhereQS L:examMU L:filmJP L:fineNM L:finishedJI L:forOQ L:freeOU L:fromXN L:fullMM L:funnyNM L:goingKM L:goneSJ L:goodJS L:happenedMT L:haveLO L:herNS \
        L:hereJR L:himPT L:holidayOU L:hotPT L:hourNM L:hurtPV L:iPH L:ifPK L:inTS L:insteadRP L:isRP L:itPK L:jobST L:justSK L:laterIQ L:leftPO L:lightPK L:likeLQ L:longWL L:loudLN L:lovePY L:madamLU L:maybeRL L:meLP L:meanPL L:messPS \
        L:mindNF L:minuteOL L:minutesNQ L:momentMK L:moneyNT L:monthVP L:moreFO L:muchPN L:myTR L:namePL L:niceKI L:nightOQ L:noiseMN L:notMO L:nowPN L:numberIQ L:ofWP L:offLI L:officeOL L:okayKQ L:oldJX L:onLG L:othersOQ L:outSP \
        L:outsideKV L:overRT L:partyOU L:placePR L:pleaseOR L:priceUM L:profileVO L:randRQ L:readyPK L:restPM L:rightPJ L:saidGI L:savedTP L:sayNN L:saysOP L:secLJ L:shorterTM L:sidePL L:sirMT L:slowlyOP L:smallOM L:smallerVM L:soIG \
        L:somethingOL L:sorryMU L:stationPS L:stepPU L:storyPR L:teamRP L:thanksJO L:thatLJ L:thePL L:themPL L:thenRJ L:thereJJ L:theseQP L:thingMS L:thinkIM L:thisKM L:timeOO L:tiredOV L:toPK L:togetherLT L:tooJS L:topSG L:umLM L:usQP \
        L:wantNM L:weOO L:wellQT L:wereML L:workingOL L:worksNP L:wrongRH L:yearRP L:yearsPS L:yesJM L:yetQP L:youNQ L:yourPS L:yoursMT L:yourselfNV b:a_birthdaySO b:a_cardQR b:a_cheaperTP b:a_dayLX b:a_letterSO b:a_lineKS b:a_littleSO \
        b:a_meetingPQ b:a_messageNR b:a_minuteMN b:a_momentKM b:a_newQP b:a_notePJ b:a_pdfQP b:a_pictureOO b:a_reminderSP b:a_screenshotRP b:a_seatNU b:a_secondPN b:a_smallPS b:a_taxiOJ b:about_itLN b:account_pageQP b:actually_makeOP \
        b:add_aUP b:add_thePR b:after_thatRM b:after_theNS b:ahead_andQP b:alarm_forOK b:all_ofSN b:all_theTP b:an_hourPN b:and_aRP b:and_addRP b:and_alsoWP b:and_askTM b:and_closeQP b:and_getNU b:and_goPQ b:and_hePT b:and_lookPS \
        b:and_makeSN b:and_nowNQ b:and_putPQ b:and_sendSO b:and_takeTN b:and_waitOV b:and_whatSP b:are_inSP b:are_theRP b:are_therePL b:are_weJP b:are_youPQ b:are_yourPQ b:as_aSP b:as_thePK b:as_wellPJ b:ask_herPS b:at_eightPT b:at_itRL \
        b:at_mePU b:at_thatLR b:at_thePS b:at_thisNJ b:at_twoPR b:at_workOV b:back_inPS b:be_carefulOQ b:be_inTO b:be_thereSP b:because_ofOV b:because_thePN b:before_theQP b:before_youPS b:between_thePQ b:big_oneNK b:bit_moreTO \
        b:blue_oneNM b:book_aPK b:boss_isPR b:bring_itPO b:bring_meMP b:bring_theKV b:but_itPQ b:but_notPJ b:by_accidentWK b:by_theOT b:call_meLU b:call_myKL b:call_youOU b:came_toOS b:can't_seePL b:can_havePW b:can_weKP b:cancel_myMP \
        b:cancel_theRJ b:carry_onMH b:change_itWO b:change_myRO b:change_thePO b:changed_thePU b:cheaper_oneUP b:check_ifWM b:check_whetherVO b:check_yourPT b:claude_isPU b:click_onZO b:close_allRP b:close_itPL b:close_thatSJ \
        b:come_herePR b:come_onPU b:contact_pageRO b:continue_theUO b:copy_thePR b:cut_itJL b:cut_thePU b:delete_theWM b:did_heMR b:did_itMG b:did_myVL b:did_thatQJ b:did_theRP b:did_youPQ b:difference_betweenPR b:do_iQP b:do_itJH \
        b:do_thatKL b:do_theTP b:do_thisPT b:do_weMK b:do_youOP b:does_thatLL b:does_thePK b:does_thisQN b:don't_doNK b:don't_knowOQ b:don't_youPV b:down_aPL b:down_theVJ b:empty_theSP b:end_theVN b:excuse_meOQ b:far_isSL b:file_fromSO \
        b:file_isTN b:file_toPR b:fill_inPQ b:find_itJK b:find_myNL b:find_outTP b:find_theVG b:first_oneME b:first_pageQP b:first_twoRP b:five_minutesMP b:fix_itRL b:fix_theTO b:folder_calledRO b:folder_withRP b:for_itKN b:for_lunchPK \
        b:for_sixJP b:for_supperPR b:for_thatPT b:for_tomorrowQL b:for_twoPS b:for_youNP b:forget_itKK b:found_itLN b:from_myTN b:from_thisUP b:from_yourPR b:front_ofPR b:get_inSP b:get_itQP b:get_mePM b:get_offNV b:get_ridRN b:get_thatMI \
        b:get_thePN b:get_toPL b:give_itMR b:give_mePO b:go_aheadPM b:go_andPU b:go_backVP b:go_forOP b:go_onJP b:good_morningSM b:got_aPT b:got_thePO b:half_pastLL b:hang_onOP b:happy_birthdayRN b:has_theTP b:have_aPQ b:have_anySP \
        b:have_thePR b:have_youPQ b:he_saidPS b:he_wasVL b:hear_mePO b:hear_thatQU b:help_mePL b:her_nameNN b:here_pleaseMU b:him_theKS b:hold_itNP b:hold_onPN b:hold_theSP b:hold_thisMQ b:how_areNP b:how_didLR b:how_doRP b:how_farQP \
        b:how_longPM b:how_manySO b:how_oldQL b:how_toQM b:hundred_andPR b:i'd_likeQP b:i'll_bePT b:i'll_doON b:i'll_sendOT b:i'm_backPJ b:i'm_callingPT b:i'm_goingPR b:i'm_soPR b:i've_gotPR b:i_canPT b:i_closedUO b:i_couldn'tPS \
        b:i_didn'tOR b:i_forgotPO b:i_foundLM b:i_getTO b:i_hadPS b:i_hateOU b:i_justPQ b:i_likeQL b:i_lostPL b:i_lovePR b:i_meantPO b:i_putPN b:i_saidPK b:i_savedQP b:i_sayML b:i_seePI b:i_sentOT b:i_takeMT b:i_wantedQL b:if_iOP \
        b:if_it'sPK b:if_thePK b:if_there'sUL b:in_aPQ b:in_anPM b:in_englishPN b:in_frontLP b:in_herePT b:in_tenRP b:in_thatSO b:in_therePS b:in_yourNU b:instead_ofQP b:is_aPO b:is_comingQP b:is_gettingTM b:is_goneRP b:is_heMP b:is_itKO \
        b:is_myRP b:is_notPR b:is_sheNQ b:is_sickVJ b:is_soMT b:is_stillOS b:is_thatOP b:is_theQP b:is_therePO b:is_thisPO b:is_tooTP b:is_wrongVN b:it's_askingTP b:it's_finePI b:it's_inPL b:it's_notMP b:it's_theLP b:it's_tooKK b:it_aQT \
        b:it_againPH b:it_andNT b:it_asTP b:it_backSN b:it_byPS b:it_doesn'tPJ b:it_downPO b:it_forLP b:it_inTP b:it_isPQ b:it_likeQQ b:it_nowKP b:it_offRP b:it_onMP b:it_sayOM b:it_saysPS b:it_shorterSO b:it_shouldVO b:it_soPN \
        b:it_thereON b:it_toPN b:it_upPO b:it_withQK b:just_theSO b:keep_goingPG b:keep_itPQ b:keep_theQQ b:know_thePK b:know_whatPM b:last_emailSP b:last_nightPS b:last_weekQP b:last_yearPQ b:leave_itLM b:leave_theRP b:left_andRP \
        b:left_thePR b:let's_goPQ b:let_meIN b:letter_toUM b:light_onPR b:like_itQP b:like_thatPQ b:like_thisLP b:like_toPQ b:like_youRP b:lock_thePJ b:log_inRP b:look_forPL b:look_inKV b:look_itOT b:look_upYJ b:looking_forPQ b:love_youRP \
        b:make_aPO b:make_itOL b:make_theWP b:make_thisRP b:me_aboutKP b:me_howPN b:me_inPU b:me_onOY b:me_seeOJ b:me_thatOP b:me_upMQ b:me_whatRP b:me_whenMR b:me_withNL b:me_yourPU b:mean_theON b:meant_thePN b:meant_toRP b:meet_youPQ \
        b:message_toWM b:mind_theOW b:move_itKH b:move_theQQ b:much_isSM b:must_bePQ b:my_bossPQ b:my_calendarQP b:my_daughterMS b:my_downloadsQP b:my_glassesPR b:my_husbandPS b:my_loveRP b:my_momRO b:my_motherPK b:my_mother'sSO \
        b:my_otherPT b:my_passwordPR b:my_phoneOQ b:my_screenQP b:my_sisterPN b:my_wifeTN b:name_isQM b:name_ofNP b:need_aQR b:need_anRO b:need_itON b:need_theQP b:never_mindPO b:new_lineQP b:next_doorPR b:next_oneNG b:next_pageVO \
        b:next_weekNQ b:no_it'sMO b:no_manPU b:no_morePM b:no_noNN b:no_notPO b:no_theON b:no_youPU b:not_inPQ b:not_soPJ b:note_thatSP b:note_toPU b:now_doWP b:now_sendUP b:now_theUP b:number_isNP b:of_aQP b:of_meNT b:of_myPU b:of_thatNM \
        b:of_themPJ b:of_theseWN b:of_thisPO b:off_yourPT b:okay_nowSP b:old_oneOO b:on_fridayTP b:on_inPU b:on_itTP b:on_pleaseLG b:on_saturdaySN b:on_sundayNU b:on_thatPQ b:on_thisRP b:on_thursdayPN b:on_whatsappRP b:on_withRM \
        b:on_yourPS b:one_andPM b:one_firstHJ b:one_fromUP b:one_inTJ b:one_momentOM b:one_morePR b:one_onOM b:one_secondQL b:one_theMM b:one_withPO b:only_theRQ b:open_aQP b:open_itUO b:open_myWN b:open_safariRP b:open_thatQP \
        b:open_yourPS b:other_oneNP b:other_sideML b:out_forPR b:out_ofPR b:out_theQL b:over_thePS b:over_thereMO b:page_isVM b:page_toRP b:paste_itVP b:pause_theUP b:phone_numberWL b:pick_upLP b:picture_isRP b:picture_ofOO b:piece_ofPS \
        b:play_somethingQK b:play_theSP b:please_goPO b:please_putUO b:press_thePT b:print_itQR b:put_aRL b:put_itOO b:put_thatPQ b:put_themPM b:put_thisPM b:read_itPN b:read_meSP b:read_theNP b:read_thisKK b:recipe_forTN b:red_oneOM \
        b:remind_meQH b:reply_toVK b:rid_ofRN b:run_toPR b:running_latePK b:same_againSJ b:save_itYN b:save_thisWN b:saved_itVM b:say_thankQQ b:say_thatMP b:scratch_thatNH b:scroll_downUP b:search_forWP b:second_oneUL b:second_paragraphSO \
        b:see_itPG b:see_myPQ b:see_thatNP b:see_thePQ b:see_youPQ b:send_itUM b:send_meOV b:send_myUL b:send_thePR b:send_thisXM b:sent_itTN b:sent_meVN b:set_aQP b:shop_websiteUN b:shopping_listRP b:should_beTP b:should_iUN \
        b:shouldn't_beTO b:show_mePO b:show_theQP b:small_oneOM b:so_muchSP b:so_slowPL b:something_byUP b:sorry_forUO b:sorry_notPJ b:speak_toOW b:start_theVP b:stop_itOR b:stop_nowJM b:stop_thatJM b:stop_theRN b:switch_toQP \
        b:table_forMR b:table_ofQP b:take_outSP b:take_thatKP b:take_thePV b:take_thisKW b:talk_toOS b:talking_toNM b:tell_herPN b:tell_himPR b:tell_mePM b:tell_thePU b:thanks_forPT b:that's_enoughLJ b:that's_notPR b:that's_tooNL \
        b:that_againNK b:that_downJN b:that_fileUP b:that_iVP b:that_onePL b:that_pleasePI b:that_saysTN b:that_toPR b:that_wasLN b:that_windowTN b:that_youPR b:the_accountQP b:the_addressPH b:the_airportTP b:the_attachmentSO b:the_babyPS \
        b:the_backLV b:the_backgroundTN b:the_bankSN b:the_bathPU b:the_batteryTP b:the_bedPS b:the_beginningPO b:the_bestRP b:the_bigNM b:the_billOQ b:the_bluePO b:the_boardMW b:the_bottomTP b:the_boxKV b:the_budgetPR b:the_buttonQP \
        b:the_calendarSP b:the_callXP b:the_carPQ b:the_catRP b:the_cellarPQ b:the_changesVN b:the_chartTP b:the_cheapestTN b:the_clientMV b:the_computerPQ b:the_contactRO b:the_contactsQP b:the_cornerRP b:the_couchPQ b:the_curtainsMI \
        b:the_dentistPQ b:the_desktopUP b:the_differenceVO b:the_dishesPQ b:the_doctorPN b:the_dogPS b:the_doorMI b:the_downloadVO b:the_draftsRP b:the_drawerNV b:the_emailRP b:the_endRP b:the_fileRP b:the_firstPN b:the_forecastRP \
        b:the_fridgePT b:the_garageQP b:the_gardenSP b:the_headerVN b:the_headingTN b:the_historyTP b:the_housePQ b:the_internetMT b:the_invoiceRP b:the_keyMX b:the_keyboardPR b:the_ladyPV b:the_laptopNT b:the_leftPK b:the_letterKW \
        b:the_liftNU b:the_lightNP b:the_lightsOP b:the_lineRP b:the_linkPR b:the_logoTP b:the_mapQP b:the_matchOU b:the_meetingRP b:the_menuLU b:the_messageQP b:the_milkPT b:the_minutesPU b:the_morningKP b:the_namePO b:the_newPQ \
        b:the_newsRP b:the_numberPM b:the_numbersPT b:the_officeNP b:the_oldPM b:the_onePJ b:the_onesUN b:the_otherOK b:the_othersPQ b:the_ovenKP b:the_pagesPR b:the_partyPS b:the_passwordOR b:the_phonePV b:the_photoTO b:the_pictureRP \
        b:the_presidentPN b:the_pricePS b:the_printerPS b:the_profileUP b:the_queuePS b:the_rainPU b:the_redPO b:the_remindersQP b:the_reportTM b:the_resultsPR b:the_rightRP b:the_riverPT b:the_samePO b:the_schoolPM b:the_searchQP \
        b:the_secondUP b:the_serverUP b:the_smallQK b:the_songQP b:the_soundNO b:the_spaceQP b:the_spellingSN b:the_stationOT b:the_tableHR b:the_tapNT b:the_teacherPU b:the_teamLV b:the_textXM b:the_thingPO b:the_thirdPQ b:the_ticketsJW \
        b:the_timeRM b:the_timerUP b:the_topSP b:the_totalVM b:the_trashSP b:the_videoUP b:the_volumeVO b:the_wallPR b:the_washingPT b:the_wayVO b:the_websiteQP b:the_weddingPU b:the_wholeQP b:the_wifiTP b:the_windowJR b:the_wordPO \
        b:the_workOT b:the_wrongQP b:them_allUP b:then_theMM b:there's_anPR b:there_aTL b:there_anyPL b:there_wasPU b:these_photosNS b:these_twoTP b:thing_iQL b:think_itRO b:this_articleRP b:this_documentWM b:this_emailSP b:this_fileTP \
        b:this_folderRP b:this_forRP b:this_formLU b:this_inVP b:this_linkSO b:this_messagePQ b:this_oneOO b:this_pageRP b:this_photoNS b:this_pictureLU b:this_toVP b:this_windowTO b:this_wordRP b:time_isQK b:to_buyOO b:to_callRR \
        b:to_comePR b:to_leaveNS b:to_mePR b:to_myQK b:to_readXL b:to_sayRR b:to_seeRP b:to_sendVK b:to_sleepQP b:to_stopIK b:to_thatSP b:to_youNM b:to_yourPQ b:told_himPQ b:told_mePT b:told_youNQ b:too_bigPO b:too_longVO b:too_muchRP \
        b:too_smallPM b:try_againPG b:turn_itPE b:turn_leftOV b:turn_offRM b:turn_onUJ b:turn_thatLP b:turn_theOP b:turn_thisSP b:turn_toOR b:two_hundredRP b:two_nightsQP b:type_inRP b:type_myQP b:undo_thatZP b:until_youSP b:up_aQL \
        b:up_inPQ b:up_yourPS b:upside_downOL b:use_aUM b:use_theTN b:used_toPR b:wait_aLK b:wait_iPM b:wait_untilPR b:want_thePO b:want_toPQ b:wants_toNV b:was_aQP b:was_iNR b:was_itNP b:was_onPS b:was_soPU b:was_thatJN b:was_theQP \
        b:was_yourTM b:way_toSP b:we_canNM b:we_couldPU b:we_hadQP b:we_haveLO b:we_shouldPO b:we_usedSN b:weather_appQP b:went_toPQ b:what's_forMP b:what's_hisPL b:what's_inQP b:what's_onPS b:what's_thatKK b:what's_theRP b:what_aboutPI \
        b:what_areQP b:what_didPO b:what_doesPN b:what_happenedMR b:what_shePQ b:what_thisWL b:what_youLP b:when_doesOM b:when_iPS b:when_isON b:when_it'sQK b:when_thePO b:when_wePW b:when_youNU b:when_you'rePO b:where's_myPM \
        b:where's_theNN b:where_areOO b:where_doOO b:where_iVP b:where_theSP b:which_oneOJ b:while_iPS b:who_elsePM b:who_isPH b:who_leftPR b:who_sentQP b:who_wonUN b:whole_thingPL b:why_arePQ b:why_didRP b:why_doesUP b:will_youPU \
        b:with_meLI b:with_myRP b:with_thatTP b:with_thisPJ b:with_yourQP b:without_theVM b:won_theUN b:working_onWK b:would_youOT b:write_aWN b:write_itPQ b:write_thatMN b:write_toOP b:write_yourLO b:wrong_oneNL b:wrong_withRP b:yes_goNJ \
        b:you're_donePM b:you_aPR b:you_backPQ b:you_beenPV b:you_believePS b:you_canOP b:you_checkVL b:you_closePQ b:you_comingRO b:you_couldMP b:you_didJT b:you_didn'tPR b:you_doMN b:you_doneWK b:you_findPN b:you_finishedTJ \
        b:you_forgotQR b:you_givePL b:you_goQT b:you_gotNN b:you_havePV b:you_helpKJ b:you_holdPO b:you_justWP b:you_knowMP b:you_leftPM b:you_likeLP b:you_lookMP b:you_makeQO b:you_moveKP b:you_onNV b:you_pleaseWI b:you_readNN \
        b:you_savePO b:you_sayOP b:you_seenPR b:you_sendPR b:you_soPS b:you_stillRQ b:you_stopRJ b:you_sureNI b:you_takeKT b:you_tellQR b:you_thePQ b:you_thereOK b:you_toPN b:you_twoPY b:you_wantNQ b:you_wereNL b:your_birthdayPU \
        b:your_lunchPR b:your_nameOP b:your_phonePR b:your_screenOS b:your_sisterPS b:your_turnPR b:zoom_inWL f2:a_bitPI f2:a_littleTK f2:actually_makeOP f2:add_aSP f2:and_whatRQ f2:are_thereVN f2:before_youUP f2:book_aOL f2:bring_itQG \
        f2:bring_meMP f2:bring_theIX f2:call_theJP f2:cancel_theRJ f2:carry_onPO f2:change_thePN f2:check_theLM f2:check_yourPT f2:click_onVP f2:close_theKR f2:come_onPV f2:continue_theUO f2:could_youPO f2:cut_thePU f2:delete_theSP \
        f2:did_theRP f2:do_iUN f2:do_itPL f2:does_thisUM f2:don't_stopOO f2:end_theVN f2:excuse_meOQ f2:fill_inUP f2:find_aNQ f2:find_meXK f2:find_myNH f2:find_outQP f2:find_thePL f2:get_mePM f2:get_offNV f2:get_ridRN f2:get_thePM \
        f2:give_itMR f2:go_andPQ f2:go_backRO f2:go_onPT f2:go_toSP f2:hang_onOP f2:help_meQO f2:hold_onOP f2:hold_theRP f2:how_doQP f2:how_farQP f2:how_longPM f2:how_muchOP f2:how_oldQL f2:how_wasNR f2:i'd_likeQP f2:i'll_sendOT \
        f2:i'm_goingPQ f2:i've_beenPQ f2:i've_gotPR f2:i_don'tPM f2:i_gotPQ f2:i_likePM f2:i_lostPL f2:i_lovePR f2:i_meanPN f2:i_meantPN f2:i_saidKM f2:i_sentPQ f2:i_toldPO f2:i_wantQN f2:if_youNQ f2:in_thePN f2:instead_ofPR f2:is_itPK \
        f2:is_thatNP f2:is_thePS f2:is_therePN f2:is_thisML f2:it's_notNO f2:it's_thePN f2:it's_tooLK f2:it_saysRP f2:it_shouldUP f2:it_wasOU f2:just_aNM f2:just_theSN f2:keep_thePT f2:leave_itLP f2:leave_theQP f2:let_meLP f2:lock_thePI \
        f2:look_forPM f2:look_upXL f2:make_aPO f2:make_itKJ f2:make_theVP f2:move_itJI f2:move_theQQ f2:my_motherPQ f2:never_mindOP f2:no_it'sMO f2:no_noNN f2:no_notPO f2:no_theON f2:not_soPJ f2:not_thatPO f2:okay_nowSP f2:on_theQJ \
        f2:one_momentOM f2:one_moreQR f2:one_secondSN f2:only_theVP f2:open_aQP f2:open_myTP f2:open_safariRP f2:open_yourPS f2:pause_theUP f2:play_somethingQK f2:play_theTP f2:please_goPO f2:press_thePT f2:print_itJW f2:put_aRL \
        f2:put_itLH f2:put_thePS f2:put_thisTP f2:read_meTP f2:read_theMQ f2:remind_mePH f2:run_toPR f2:save_itPR f2:scratch_thatPM f2:scroll_downQP f2:search_forUP f2:send_itPK f2:send_thePT f2:set_aRP f2:show_meOP f2:show_theQP \
        f2:sorry_notPJ f2:start_theVP f2:stop_itPU f2:stop_thatNO f2:stop_theRN f2:switch_toQP f2:take_meRP f2:take_thePS f2:tell_herPH f2:tell_himPL f2:tell_meNF f2:thank_youMO f2:that's_enoughMN f2:that's_tooNL f2:that_wasMM \
        f2:the_filePR f2:the_firstMM f2:the_neighboursPQ f2:the_nextNN f2:the_oneUH f2:the_otherQP f2:the_secondRO f2:the_thingON f2:there_wasQP f2:turn_itPK f2:turn_offQK f2:turn_onQJ f2:turn_theOP f2:type_myQP f2:use_thePO f2:wait_aLK \
        f2:wait_iPM f2:we_haveOM f2:we_needOP f2:we_shouldPS f2:what's_inQP f2:what's_onUO f2:what's_thatKK f2:what's_theQP f2:what_aboutHL f2:what_areQP f2:what_didPN f2:what_doOP f2:what_doesPO f2:what_iVO f2:what_isRH f2:when_doesOM \
        f2:when_isON f2:where_areOO f2:where_doOO f2:which_oneOJ f2:who_isPH f2:who_leftPR f2:who_sentQP f2:who_wonUN f2:why_arePQ f2:why_didRP f2:why_doesUP f2:will_youPR f2:would_youRP f2:write_aTP f2:write_itNR f2:write_toMP \
        f2:write_yourOM f2:you_canPL f2:you_didn'tPR f2:you_forgotQR f2:you_leftQP f:abegUP f:actuallyPO f:addTP f:afterSR f:allJP f:alsoVP f:andRP f:arePQ f:asOP f:askPJ f:atOO f:beNP f:becauseNR f:beforeUP f:bookPL f:butLS f:callMK \
        f:cancelPI f:changeSI f:checkPM f:claudePT f:clickPV f:comePS f:compareVN f:continueVO f:copyNQ f:countLM f:cutHP f:deletePS f:doesPR f:dragPR f:dropLW f:emailNO f:endSP f:enterPS f:everyPT f:excuseOQ f:explainXL f:fillUP f:findPM \
        f:foldPN f:forPR f:getPW f:givePQ f:goodNQ f:greatOS f:halfQL f:hangNQ f:hasPT f:hePT f:he'sPS f:helloLU f:hereOT f:heyPK f:hiNS f:hideOL f:holdPN f:howPN f:how'sOQ f:i'dPQ f:i'llPT f:i'mPS f:i'vePT f:ignoreLJ f:inPM f:itQP \
        f:it'sPO f:kindlyPK f:leaveOP f:lessUM f:letKQ f:lockPI f:logWM f:makePK f:markIW f:moveNQ f:muteTP f:myPV f:neverPN f:newVP f:nextNS f:niceOS f:nineKS f:notePU f:nowTP f:onNH f:onceTP f:onlyUQ f:orMK f:orderQJ f:pasteSP f:pausePL \
        f:phoneKF f:pickIP f:pressTT f:printQP f:pullQP f:quitPV f:ratherSL f:readLQ f:recordQP f:remindPH f:renameVP f:replyZJ f:runRP f:sameSQ f:savePU f:scrapMN f:scratchPN f:scrollXP f:searchUP f:setPL f:shePS f:she'sPV f:showOP \
        f:signQQ f:sitPV f:sorryOP f:sortTO f:switchPN f:tellPE f:textOO f:thankMO f:thanksMN f:that'sOM f:thenQP f:thereQP f:theyPQ f:thisPS f:translateRL f:tryPR f:twoSP f:type[K f:undoXN f:usePO f:waitPO f:we'rePU f:wellMQ f:what'sPN \
        f:whenSL f:wherePO f:where'sNM f:whichRN f:who'sOS f:whosePW f:willPJ f:withQI f:wouldRP f:writeRM f:wrongNR f:yesPQ f:you'reNP f:you'vePS f:yourPQ k:APPUP k:CNVP k:CVUP k:CVXUP k:HNPV k:KINPT k:PVPV k:PVXP[ k:curseKf k:feelPV \
        k:pastPT l:aVP l:aboutSP l:addressPM l:afterWM l:afternoonRP l:aheadMM l:allPN l:aloneOR l:alreadyNP l:anythingOI l:appVP l:areNP l:aroundPQ l:asRL l:asleepPS l:atTP l:attachmentSO l:awayPL l:bagPT l:bankPO l:barRP l:beTO l:bedPU \
        l:beforeNG l:beginningPI l:betterHO l:bigTM l:biggerYM l:billPO l:blueTN l:boardOT l:boldVP l:bottomSP l:boxRP l:breadPM l:brightSP l:butNQ l:buttonSO l:byRP l:byeNS l:cakePR l:calendarUP l:callWP l:calledPN l:cardPU l:catPV \
        l:chairPS l:chartTP l:chatRP l:childrenPQ l:churchPR l:classKV l:closeOI l:coffeeRP l:coldNU l:columnTP l:comePO l:computerNT l:contactsTP l:continueOG l:cornerTP l:couchPR l:cryingPT l:dadPS l:darkQQ l:dateRI l:dayPR l:daysMV \
        l:desktopSP l:doTI l:documentVP l:dogQQ l:doingJM l:doneNP l:doorLJ l:downloadsUP l:draftsQP l:drivePQ l:eatingPQ l:eightPO l:emailWP l:emptyQM l:englishQO l:enoughLN l:eveningNL l:everyonePQ l:everythingRP l:everywherePR l:examNT \
        l:facePS l:fileWP l:filmKP l:fineON l:finishedKJ l:fiveQP l:flightNL l:folderUP l:fontRP l:foodQM l:forecastRP l:fourPS l:freePT l:fridayPN l:fridgePT l:fromVP l:fullNN l:funnyON l:glassesPR l:goPR l:goingLN l:goneSJ l:goodLS \
        l:halfKO l:handPM l:happenedOS l:haveMO l:helpIP l:herPS l:hereMP l:himPR l:historySP l:holidayPU l:homePU l:homeworkPR l:hotPR l:hourON l:hundredPT l:hurtPV l:iPI l:ifPL l:inRQ l:insteadQP l:jobRS l:julyPM l:justRK l:keysLP \
        l:kidsOU l:kitchenMO l:laptopPS l:laterKQ l:leaveNT l:lightPL l:likeOP l:lineSP l:linkVO l:listPM l:longVM l:lookNN l:loudMO l:lovePW l:macQP l:madamMT l:marchUO l:maybeRM l:meanPO l:meetingOU l:messPR l:messageOO l:mindOG \
        l:minutePM l:modeTP l:momLI l:momentOL l:moneyOS l:monthUP l:moreIP l:motherIL l:muchPO l:myRQ l:namePM l:nextPO l:niceLJ l:nineKN l:noiseOO l:notOP l:numberJQ l:ofVP l:offNK l:officePL l:okayMP l:oldKX l:onPJ l:oneKH l:openTM \
        l:orderTP l:otherOP l:othersPQ l:outQP l:outsideMU l:overQS l:pagesTO l:partyPT l:pdfUN l:phoneJV l:photoMT l:pictureOT l:placePQ l:playVP l:priceTN l:printerOR l:profileUP l:putXL l:randQQ l:readingUP l:readyPM l:remindersQP \
        l:restPN l:resultsWL l:rightPL l:rowPQ l:safariWO l:saidIJ l:savedSP l:sayOO l:seatOU l:secMK l:secondJJ l:seeJO l:sevenPJ l:shirtSP l:shoesPQ l:shopQP l:shorterSO l:sidePN l:sirNS l:siteRP l:sixOP l:sizeOS l:slidePR l:smallPN \
        l:smallerUP l:soKH l:somethingPL l:songUP l:sorryOT l:spacePO l:spellingUN l:spotifyUM l:spreadsheetUO l:startKN l:stationPS l:stepPU l:stopPF l:storyPR l:sundayPU l:tabUP l:tablePM l:teaPQ l:teamRP l:tenPL l:textTP l:thanksMO \
        l:thatPN l:themPO l:thenQK l:thereML l:thingNS l:thinkKM l:thisMO l:threeTM l:thursdayNR l:timeOP l:tiredPU l:toPM l:togetherNS l:tomorrowPN l:tonightQR l:tooLR l:topRI l:trashSO l:tuesdayPN l:turnKZ l:twelveQP l:twoRP l:umMN \
        l:usQP l:versionQP l:waitGE l:wallPQ l:wantON l:websiteSP l:weekendWM l:wellPS l:wereNM l:windowKP l:wordFU l:wordsPS l:workOP l:workingPM l:worksOP l:wrongQJ l:yearQP l:yearsPS l:yesLN l:yesterdaySP l:yourPR l:yoursNT \
        l:yourselfOU m:bothPS m:both_cTP m:both_hTP m:homeP_ m:home_hKV m:neitherMP m:neither_hHL m:screenUP m:screen_cYP m:screen_hXN n:1:9 n:12P[ n:2;> n:20SP n:4HP n:7PZ n:99TP p:APP_CNOS p:APP_andSP p:APP_forTP p:APP_fromUO p:APP_inQQ \
        p:APP_itLW p:APP_onPQ p:APP_toZH p:CN_CNTP p:CN_CVRP p:CN_DAYOT p:CN_HVUP p:CN_NUMSQ p:CN_ORDOR p:CN_aboutYJ p:CN_aboveOS p:CN_againJR p:CN_arePU p:CN_asYJ p:CN_atRP p:CN_barTO p:CN_beforeVP p:CN_betweenVO p:CN_butUM p:CN_calledTN \
        p:CN_canNT p:CN_doSP p:CN_downRM p:CN_fromSP p:CN_hasSO p:CN_iTP p:CN_intoSO p:CN_isRP p:CN_it'sPQ p:CN_justUM p:CN_likePS p:CN_meSO p:CN_ofRO p:CN_onUP p:CN_outRP p:CN_overQP p:CN_pleasePT p:CN_shouldTN p:CN_smallerQP p:CN_soQP \
        p:CN_thatTP p:CN_theQQ p:CN_therePK p:CN_toPQ p:CN_underPR p:CN_upVM p:CN_whenQP p:CN_whereTO p:CN_withSP p:CVX_forPR p:CVX_inUM p:CVX_itPR p:CVX_onTM p:CVX_thePV p:CV_APPZP p:CV_CVSQ p:CV_DAYRS p:CV_HNPR p:CV_HV]F p:CV_NUMRQ \
        p:CV_ORDSP p:CV_aRM p:CV_allWP p:CV_anQP p:CV_andPR p:CV_atPQ p:CV_bothMQ p:CV_dearWK p:CV_downPU p:CV_everythingSQ p:CV_forTP p:CV_fromPS p:CV_himLP p:CV_iPS p:CV_inPQ p:CV_isQP p:CV_itQG p:CV_myTP p:CV_nowSR p:CV_onQP p:CV_outQP \
        p:CV_someJN p:CV_somethingRM p:CV_surePO p:CV_thatPM p:CV_theTP p:CV_themSM p:CV_theseUP p:CV_thisYN p:CV_toTP p:CV_upTP p:CV_weYG p:CV_withLX p:CV_yesTO p:CV_youMU p:CV_yourJV p:DAY_DAYTK p:DAY_HVSH p:DAY_andPT p:DAY_atVM \
        p:DAY_inXL p:DAY_toPM p:HN_CNRK p:HN_CVNM p:HN_CVXSN p:HN_DAYPN p:HN_HN[L p:HN_HVRP p:HN_ORDPR p:HN_areNV p:HN_atPR p:HN_backOV p:HN_byPT p:HN_forPQ p:HN_iOS p:HN_inVP p:HN_isPU p:HN_nowPR p:HN_ofPT p:HN_offPT p:HN_onPT p:HN_outRR \
        p:HN_pleaseN] p:HN_readyOV p:HN_thePT p:HN_toPQ p:HN_willNT p:HN_withPS p:HN_youPS p:HV_CNWM p:HV_CVMW p:HV_CVX[P p:HV_DAYLV p:HV_HNMP p:HV_HVQL p:HV_KINLP p:HV_ORDRQ p:HV_PVRP p:HV_PVXPU p:HV_againQF p:HV_aheadOK p:HV_anSP \
        p:HV_andPQ p:HV_anythingPN p:HV_backSP p:HV_downNY p:HV_everythingUL p:HV_fromQO p:HV_goingPF p:HV_herKQ p:HV_hereQK p:HV_himHN p:HV_iOK p:HV_ifZI p:HV_inSR p:HV_isPU p:HV_itPK p:HV_leftMS p:HV_nowFK p:HV_numberXK p:HV_ofNQ \
        p:HV_onPK p:HV_pleaseIP p:HV_ridRL p:HV_someOQ p:HV_thatOJ p:HV_themHJ p:HV_thereLL p:HV_theseRR p:HV_thisTP p:HV_untilQS p:HV_upUR p:HV_whatOM p:HV_whetherWN p:HV_withPN p:HV_youPY p:HV_yourPV p:KIN_HNQP p:KIN_aTN p:KIN_arePS \
        p:KIN_forPR p:KIN_inVL p:KIN_onQP p:KIN_thatVP p:KIN_theNS p:NUM_CNXP p:NUM_CVTP p:NUM_HNPU p:NUM_HVUP p:NUM_NUMPT p:NUM_ORDPD p:NUM_andUO p:NUM_copiesWN p:NUM_daysPT p:NUM_fromTP p:NUM_hoursQP p:NUM_isPQ p:NUM_minutesPQ \
        p:NUM_momentNL p:NUM_morePQ p:NUM_nightsRP p:NUM_o'clockQM p:NUM_onQI p:NUM_pastLK p:NUM_peoplePS p:NUM_percentTP p:NUM_pleaseHP p:NUM_secondsZJ p:NUM_thatTM p:NUM_theJT p:NUM_timesPQ p:NUM_toPM p:NUM_withPN p:NUM_yearsPR \
        p:ORD_CNYO p:ORD_CVVO p:ORD_HNKT p:ORD_HVTP p:ORD_NUMPK p:ORD_monthNU p:ORD_nightPT p:ORD_ofVO p:ORD_sideLK p:ORD_thingQO p:ORD_timeMP p:ORD_yearQP p:PVX_DAYRQ p:PVX_atMV p:PVX_inPQ p:PVX_onPQ p:PVX_toSO p:PV_PVPU p:PV_aQR \
        p:PV_downUM p:PV_forNU p:PV_herePU p:PV_inLX p:PV_itLO p:PV_meMQ p:PV_myPU p:PV_onOL p:PV_thatJI p:PV_theRP p:PV_thisJY p:PV_toPS p:PV_upOO p:PV_withWK p:PV_yourPL p:a_APPUN p:a_CNQP p:a_CVVH p:a_HNUP p:a_HVQN p:a_KINPR p:a_NUMPS \
        p:a_ORDPK p:a_PVPZ p:a_birthdayUM p:a_bitOM p:a_cardQS p:a_cheaperUO p:a_dayKY p:a_littleTN p:a_minuteJM p:a_momentIL p:a_newTP p:a_smallPU p:about_itKM p:about_theQN p:actually_HVVP p:after_NUMUO p:after_thatSL p:after_theMT \
        p:ahead_andRP p:all_ofTL p:all_theVP p:also_HVUO p:an_HNWJ p:an_hourPM p:and_CVVP p:and_HNWJ p:and_HVSP p:and_PVMW p:and_aSO p:and_alsoXN p:and_heNU p:and_iPQ p:and_nowNQ p:and_thenQR p:and_whatTP p:another_NUMJK p:are_inTO \
        p:are_theSQ p:are_thereOJ p:are_weHO p:are_youPS p:are_yourPR p:as_aUO p:as_thePJ p:as_wellQI p:at_HVMW p:at_itSK p:at_meNV p:at_thatJS p:at_thePV p:at_thisMI p:back_inPT p:be_carefulNR p:be_inUN p:be_thereTP p:because_ofMW \
        p:because_thePM p:before_theRP p:before_youRT p:between_thePR p:big_NUMOI p:bigger_CNOT p:bit_moreUN p:blue_NUMMK p:but_itPR p:but_notPI p:by_NUMRR p:by_accidentWJ p:by_theMV p:came_toNT p:can't_CVRL p:can't_HVOQ p:can't_PVVL \
        p:can_HVKJ p:can_PVPR p:can_havePW p:can_iOP p:can_weJP p:can_youPO p:changed_thePV p:cheaper_NUMVO p:claude_isNV p:closed_theRP p:did_heKS p:did_iQP p:did_itMF p:did_myVK p:did_thatRI p:did_theTQ p:did_youNT p:didn't_HVTN \
        p:difference_betweenPS p:do_iSO p:do_itFG p:do_thatIK p:do_theVP p:do_thisPU p:do_weKK p:do_youKP p:does_itOO p:does_thatKJ p:does_thePJ p:does_thisRL p:don't_CVNT p:don't_HVPM p:don't_PVPW p:don't_doLJ p:don't_knowNQ \
        p:don't_wantOQ p:don't_youOV p:down_aPJ p:down_theWJ p:enough_CNPK p:every_CNSP p:excuse_meNQ p:far_isSK p:for_DAYUO p:for_NUMPQ p:for_ORDTN p:for_aTQ p:for_itJM p:for_meMP p:for_myRP p:for_thatPT p:for_thePS p:for_thisQQ \
        p:for_youLQ p:forget_aboutNQ p:forget_itIJ p:forget_thePO p:found_itKN p:from_CNPT p:from_DAYSJ p:from_NUMPQ p:from_myUM p:from_theQP p:from_thisVO p:from_yourNS p:front_ofOR p:going_toPR p:got_aOV p:got_theOO p:happy_birthdayRN \
        p:has_theVP p:have_HNPT p:have_aPS p:have_anyTP p:have_thePS p:have_toMQ p:have_youPS p:he_CVXPR p:he_saidPU p:he_wasWK p:hear_mePO p:hear_thatRV p:her_nameMN p:here_pleaseLV p:him_theIS p:his_HNQP p:his_KINOV p:how_areLP \
        p:how_didKS p:how_doSN p:how_farRP p:how_longOL p:how_manyTM p:how_muchPO p:how_oldRK p:how_toRL p:i'd_likeRQ p:i'll_CVPQ p:i'll_HVOT p:i'll_bePU p:i'll_doMM p:i'm_CVXRO p:i'm_PVXPV p:i'm_backPI p:i'm_callingOU p:i'm_goingPT \
        p:i'm_onPQ p:i'm_soQS p:i've_beenRP p:i've_gotPS p:i_CVOS p:i_CVXOT p:i_HVQP p:i_PVPR p:i_PVXVK p:i_canPU p:i_closedVN p:i_couldn'tOT p:i_didn'tOR p:i_don'tNR p:i_forgotNN p:i_foundKL p:i_hadOT p:i_hateNV p:i_haveQQ p:i_justPQ \
        p:i_likeQJ p:i_lostOK p:i_lovePS p:i_meantPM p:i_needRP p:i_saidNI p:i_savedRP p:i_sayLK p:i_sentNU p:i_thinkNQ p:i_toldNP p:i_wantSP p:i_wantedRK p:i_wasNQ p:if_iNP p:if_it'sPJ p:if_thePJ p:if_there'sVK p:if_youPQ p:in_APPVL \
        p:in_CNXP p:in_DAYPV p:in_HVLL p:in_NUMPS p:in_aPS p:in_anPL p:in_englishQM p:in_frontKP p:in_hereOU p:in_mySP p:in_thatTN p:in_theQP p:in_thereQS p:in_thisPQ p:in_yourKW p:instead_ofRQ p:is_CVXNS p:is_HNMW p:is_HVRR p:is_NUMTO \
        p:is_aPN p:is_brokenQP p:is_gettingTL p:is_goneSP p:is_heLP p:is_itHM p:is_mySP p:is_notPS p:is_onPQ p:is_sheLQ p:is_sickWJ p:is_soLU p:is_stillNS p:is_thatLP p:is_theSQ p:is_therePM p:is_thisPM p:is_tooWO p:is_wrongWM p:is_yourPR \
        p:it's_aPQ p:it's_askingTP p:it's_fineNH p:it's_inPK p:it's_notLP p:it's_theKP p:it's_tooIJ p:it_CVPI p:it_HVPK p:it_NUMIK p:it_aQT p:it_againNF p:it_andMT p:it_asUP p:it_backTL p:it_byPT p:it_doesn'tOI p:it_downPN p:it_forKP \
        p:it_inVM p:it_isQQ p:it_likeRQ p:it_nowIP p:it_offRO p:it_onJP p:it_sayOL p:it_saysPT p:it_shorterSM p:it_shouldWN p:it_soPM p:it_thereMM p:it_toQK p:it_upPN p:it_wasPS p:it_withRK p:just_CVWM p:just_HVPI p:just_theTM \
        p:kindly_CVPK p:know_theNK p:know_whatPL p:left_andSP p:left_theNT p:let's_CVPT p:let's_HVLU p:light_onPT p:like_aPQ p:like_itQP p:like_thatPR p:like_theQN p:like_thisKP p:like_toQR p:like_youSO p:love_youSQ p:me_CVPS p:me_DAYPS \
        p:me_HVON p:me_NUMPN p:me_PVMX p:me_aOP p:me_aboutJQ p:me_atOP p:me_howPM p:me_inPU p:me_onNZ p:me_thatNP p:me_thePN p:me_toRO p:me_upLQ p:me_whatSP p:me_whenKS p:me_withMK p:me_yourOW p:mean_theNM p:meant_DAYIH p:meant_theMJ \
        p:meant_toSP p:meet_youPS p:mind_theNX p:more_CNVM p:more_HNPU p:much_CNVM p:much_isTK p:must_HVPR p:must_bePS p:my_APPYN p:my_CVPT p:my_HNPS p:my_HVOT p:my_ORDPS p:my_loveSQ p:my_wayPO p:name_isRL p:name_ofMO p:need_aSS \
        p:need_anTN p:need_itON p:need_theSP p:need_toOP p:need_youQP p:never_mindMM p:new_CNVP p:new_KINPR p:no_CNZH p:no_CVTJ p:no_HNQP p:no_HVNP p:no_iNP p:no_it'sLO p:no_manPV p:no_moreOL p:no_noMM p:no_notOM p:no_theMK p:no_youPV \
        p:not_DAYJJ p:not_inQR p:not_soQI p:not_thatOP p:not_thePO p:now_CVYP p:now_doXO p:now_theVQ p:number_isLP p:of_CNSP p:of_DAYSP p:of_HNQP p:of_NUMUP p:of_aRP p:of_meNU p:of_myPV p:of_thatML p:of_themPH p:of_theseXL p:of_thisPL \
        p:off_yourNU p:okay_HVHL p:okay_nowVP p:okay_soPO p:old_CNSO p:old_NUMON p:on_APPSP p:on_CNPT p:on_CVPV p:on_DAYWP p:on_NUMQP p:on_PVNL p:on_aNP p:on_inPV p:on_itUP p:on_myRP p:on_pleaseKG p:on_thatPS p:on_thePR p:on_thisTO \
        p:on_withSM p:on_yourMV p:only_theSR p:our_CNMT p:out_forPS p:out_ofPU p:out_theRK p:over_thePT p:over_thereLO p:piece_ofPT p:please_CVTS p:please_PVOO p:red_NUMNK p:rid_ofRL p:right_CNUM p:running_latePK p:said_thatNP p:same_CNUN \
        p:same_againTI p:saved_itWL p:say_thankRR p:say_thatKQ p:sent_itUM p:sent_meWL p:she_CVXOV p:shopping_CVSN p:should_HVPS p:should_beVM p:should_iVM p:shouldn't_beUN p:since_DAYPR p:small_NUMNL p:so_CVTO p:so_HVWI p:so_iPQ \
        p:so_muchTP p:so_slowPL p:some_HNNP p:something_byVN p:sorry_forUO p:sorry_iQO p:sorry_notOI p:speak_toNX p:talk_toNS p:talking_toLL p:thank_youRP p:thanks_forPT p:that's_enoughJI p:that's_notPS p:that's_tooMK p:that_APPOO \
        p:that_CNTP p:that_CVTP p:that_CVXPQ p:that_HNPZ p:that_HVPL p:that_NUMPG p:that_againMK p:that_downIN p:that_forNO p:that_iWO p:that_onOP p:that_pleasePH p:that_saysVL p:that_toOS p:that_wasKM p:that_youQR p:the_APPSP p:the_CNQP \
        p:the_CVTP p:the_CVXTO p:the_DAYQM p:the_HNPS p:the_HVVS p:the_KINPY p:the_NUMPO p:the_PVOW p:the_airportUO p:the_backJW p:the_bankTL p:the_beginningON p:the_bestSP p:the_bigML p:the_billMR p:the_blueOM p:the_boardLW \
        p:the_bottomVO p:the_cellarOR p:the_changesWL p:the_cheapestUM p:the_clientMW p:the_cornerSP p:the_datePO p:the_dentistOR p:the_differenceWM p:the_ladyNW p:the_leftPH p:the_lightLP p:the_lightsMP p:the_mainQP p:the_matchNU \
        p:the_minutesPU p:the_nameQN p:the_newPR p:the_newsSP p:the_numberOL p:the_officeMO p:the_oldPK p:the_onesVL p:the_othersOQ p:the_partyPS p:the_plumberQP p:the_presidentPN p:the_pricePT p:the_profileVO p:the_rainPV p:the_redOM \
        p:the_rightSN p:the_riverNU p:the_sameRM p:the_smallRI p:the_stationNU p:the_teamLV p:the_thingNN p:the_timeRL p:the_topUP p:the_wayWN p:the_weddingOV p:the_wholeSP p:the_wrongTO p:them_allVN p:them_inPO p:then_CVVN p:then_HVUP \
        p:then_theLL p:there's_aSP p:there's_anPR p:there_aUJ p:there_anyPK p:there_wasNW p:these_APPOS p:these_CNWN p:these_NUMYL p:thing_iRK p:think_itSN p:this_APPVP p:this_CNTP p:this_CVUP p:this_HNQR p:this_HVRP p:this_NUMMN \
        p:this_forSQ p:this_inWP p:this_toWP p:time_isRJ p:to_APPRQ p:to_CNPS p:to_CVQP p:to_HVPQ p:to_KINPN p:to_NUMMM p:to_PVRR p:to_bePN p:to_himPQ p:to_knowQP p:to_mePT p:to_myTI p:to_saySS p:to_thatSP p:to_youLL p:to_yourPU \
        p:told_himPR p:told_mePV p:told_youLQ p:too_bigPN p:too_longWM p:too_muchSP p:too_smallPL p:until_youUO p:up_aQL p:up_inPR p:up_theTP p:up_yourOT p:upside_downOK p:used_toPT p:want_aQP p:want_thePL p:want_toPS p:wants_toLV \
        p:was_CVXOS p:was_aRP p:was_iNR p:was_inPQ p:was_itMP p:was_onPT p:was_soPV p:was_thatHM p:was_theRP p:was_yourUM p:way_toUP p:we're_PVXPM p:we're_goingPR p:we_CVXPS p:we_HVJP p:we_canLM p:we_couldNV p:we_hadRP p:we_haveIN \
        p:we_needPO p:we_shouldOO p:we_usedTN p:went_toPR p:what's_NUMRK p:what's_forLO p:what's_hisPL p:what's_inRP p:what's_onPS p:what's_thatII p:what's_theTN p:what_CNPT p:what_aboutPG p:what_areRO p:what_didPN p:what_doesRL \
        p:what_happenedKR p:what_iRP p:what_isQP p:what_shePR p:what_thisWK p:what_timePO p:what_wasQQ p:what_youKP p:when_doesNL p:when_iPT p:when_isOM p:when_it'sRJ p:when_theQM p:when_weOW p:when_youLV p:when_you'rePN p:where's_myOM \
        p:where's_theMM p:where_areMN p:where_doOO p:where_iWP p:where_isQP p:where_theTP p:which_CNVN p:which_NUMNI p:while_iPT p:who_elseQK p:who_isPG p:who_leftNT p:who_sentRP p:who_wonVL p:whole_CNSP p:whole_thingQL p:why_arePR \
        p:why_didSP p:why_doesVO p:why_isPO p:will_youPW p:with_HNPM p:with_aPQ p:with_meKI p:with_myTP p:with_thatUQ p:with_thePR p:with_thisPI p:with_yourSP p:without_theWK p:won't_HVPQ p:won_theVL p:working_onXJ p:would_youNU \
        p:wrong_CNSP p:wrong_HNSN p:wrong_NUMML p:wrong_withSO p:yes_HVKK p:you're_doneQM p:you_APPTP p:you_CVXVM p:you_DAYOQ p:you_NUMO] p:you_PVPR p:you_PVXQQ p:you_aPT p:you_backOR p:you_beenNW p:you_believePT p:you_canKP p:you_can'tPR \
        p:you_couldLP p:you_didHU p:you_didn'tQS p:you_doKM p:you_doneWJ p:you_finishedUI p:you_forQQ p:you_forgotRR p:you_gotMN p:you_haveOX p:you_hearPO p:you_justXO p:you_knowHQ p:you_leftPL p:you_likeKP p:you_missedQQ p:you_mustPR \
        p:you_onLW p:you_pleaseWH p:you_sayNP p:you_seenPS p:you_soPS p:you_stillRR p:you_sureNH p:you_thePS p:you_thereNJ p:you_toRL p:you_wantKR p:you_wereKL p:your_CNIZ p:your_HVNY p:your_KINPV p:your_ORDNV p:your_birthdayPV \
        p:your_nameMP t:APP_and_HVQP t:APP_from_DAYQP t:APP_in_theKW t:APP_on_theNU t:CN_CV_itTN t:CN_HV_itRP t:CN_and_HVPR t:CN_at_theQP t:CN_for_NUMOP t:CN_for_aQP t:CN_for_myPQ t:CN_for_theQP t:CN_for_thisUL t:CN_from_myTM \
        t:CN_in_thePQ t:CN_in_thisUL t:CN_is_CVXNS t:CN_is_inQP t:CN_is_thisSP t:CN_is_tooXJ t:CN_of_CNRP t:CN_of_theRP t:CN_on_theQP t:CN_should_beSO t:CN_so_iOR t:CN_to_HVRO t:CN_to_theSP t:CN_with_theSP t:CVX_the_CNOS t:CVX_the_wrongQQ \
        t:CV_a_CNWP t:CV_a_CVUN t:CV_a_HVOP t:CV_a_newTP t:CV_all_theQP t:CV_an_CNPQ t:CV_and_CVSP t:CV_at_thatJR t:CV_at_theQP t:CV_at_thisMI t:CV_for_aUM t:CV_for_theRP t:CV_from_theSP t:CV_in_theSP t:CV_it_CVXP t:CV_it_NUMIN \
        t:CV_it_aOI t:CV_it_againQK t:CV_it_asUP t:CV_it_downNM t:CV_it_inTP t:CV_it_onLR t:CV_it_toTG t:CV_me_aNV t:CV_me_theQL t:CV_my_APPQP t:CV_my_CNUO t:CV_my_CVQP t:CV_on_thePQ t:CV_that_NUMQK t:CV_the_APPYM t:CV_the_CVTO \
        t:CV_the_HNDP t:CV_the_HVPS t:CV_the_NUMWO t:CV_the_ORDRL t:CV_the_changesVL t:CV_them_allUO t:CV_these_APPTO t:CV_this_toUO t:CV_to_myVM t:CV_to_theQP t:CV_up_theSN t:CV_your_nameNL t:DAY_at_NUMVM t:HN_and_HVPT t:HN_for_NUMQO \
        t:HN_of_HNPS t:HN_on_DAYRO t:HN_on_theOV t:HN_will_youPQ t:HV_a_CNLN t:HV_a_CVTP t:HV_a_HNVJ t:HV_a_HVQQ t:HV_ahead_andRP t:HV_and_HVPR t:HV_at_theRR t:HV_back_toTP t:HV_for_aNR t:HV_for_meSN t:HV_for_thePQ t:HV_i_meantJO \
        t:HV_in_myVK t:HV_in_theSO t:HV_in_thisNT t:HV_it_againLK t:HV_it_backQN t:HV_it_downRP t:HV_it_onNI t:HV_it_thereNP t:HV_it_toOP t:HV_it_upQN t:HV_me_CVRR t:HV_me_HVON t:HV_me_NUMVH t:HV_me_aNO t:HV_me_thePN t:HV_me_toSI \
        t:HV_me_whenNP t:HV_me_withMK t:HV_me_yourPS t:HV_my_APPSP t:HV_my_CNNT t:HV_my_HNOT t:HV_my_KINPK t:HV_of_theSP t:HV_off_yourPS t:HV_on_aMH t:HV_on_theTG t:HV_out_ofSO t:HV_out_thePM t:HV_rid_ofRL t:HV_some_HNLO t:HV_that_HNPV \
        t:HV_the_APPQN t:HV_the_CVQR t:HV_the_HNLQ t:HV_the_HVVS t:HV_the_KINPT t:HV_the_dateRK t:HV_the_restPM t:HV_the_samePJ t:HV_this_CNRP t:HV_this_inTP t:HV_this_toRS t:HV_to_CNQP t:HV_to_PVNU t:HV_to_theSP t:HV_to_yourPR \
        t:HV_up_theUP t:HV_with_theRP t:HV_you_DAYPT t:HV_you_backOR t:HV_you_thePS t:HV_your_CNPR t:NUM_NUM_NUMMY t:NUM_and_NUMPM t:NUM_from_DAYUP t:NUM_from_theTP t:NUM_in_theVP t:NUM_to_NUMLM t:NUM_with_theRO t:ORD_CN_andRP \
        t:ORD_HN_isPR t:ORD_of_DAYPS t:PV_my_HNPS t:PV_on_withSM t:PV_the_CNSN t:PV_the_KINOS t:PV_your_HNPL t:a_CN_HVVL t:a_CN_aboutTM t:a_CN_forSP t:a_CN_ofNP t:a_CN_thatQP t:a_CN_toUM t:a_CV_ofSP t:a_HN_ofPS t:a_HV_toSP t:a_bit_moreUN \
        t:about_the_CNVM t:about_the_HNVL t:actually_CV_itMP t:all_the_CNTP t:also_HV_theUO t:an_CN_forQP t:an_CV_toUN t:and_CV_itWO t:and_CV_meQP t:and_CV_theSP t:and_HV_forNW t:and_HV_itPS t:and_HV_outSO t:and_HV_theUP t:and_HV_yourPQ \
        t:and_i_don'tRO t:and_then_CVRP t:are_in_theTO t:are_the_KINPT t:are_there_anyUN t:are_you_PVXRQ t:are_you_stillRP t:are_you_sureNH t:as_a_APPRP t:at_the_CNTO t:at_the_HNPQ t:at_the_HVUN t:at_the_ORDRO t:at_the_bottomSP \
        t:before_you_HVSR t:can't_CV_itPN t:can_i_haveNP t:can_you_HVPK t:can_you_PVPO t:can_you_doPO t:can_you_hearPN t:could_you_CVNJ t:could_you_HVQS t:did_i_CVWL t:did_i_HVTP t:did_it_HVPK t:did_the_CNTM t:did_the_KINNT t:did_you_CVOP \
        t:did_you_HVPX t:did_you_PVPT t:do_i_CVIU t:do_i_HVYM t:do_i_haveWM t:do_the_HNRP t:do_we_haveLI t:do_you_haveNW t:do_you_knowKN t:do_you_wantKP t:does_it_HVPH t:does_this_CNSP t:don't_HV_itRL t:don't_HV_theSP t:don't_want_toLV \
        t:down_a_bitQK t:for_NUM_hoursPQ t:for_NUM_minutesOU t:for_NUM_nightsRP t:for_a_CNRP t:for_a_ORDPR t:for_my_HNOS t:for_my_KINTO t:for_the_CNSP t:for_the_HNXI t:for_the_ORDPS t:for_this_CNTM t:from_the_bankTO t:from_the_beginningPI \
        t:from_this_CNQP t:front_of_theOR t:going_to_thePU t:has_the_CNVK t:have_a_goodPU t:have_you_beenNW t:have_you_gotMN t:have_you_seenPS t:how_do_youVL t:how_far_isSK t:how_many_peoplePO t:how_much_CNVM t:how_much_isTK \
        t:how_was_theLY t:i'd_like_toQR t:i'll_HV_youPQ t:i'm_going_toPT t:i_HV_aQP t:i_HV_theSP t:i_HV_youPT t:i_can't_CVPM t:i_can't_HVNP t:i_don't_knowNQ t:i_don't_wantOQ t:i_found_itNH t:i_have_theMP t:i_mean_theNM t:i_meant_DAYIH \
        t:i_meant_theMJ t:i_need_aSR t:i_need_theRQ t:i_need_toPQ t:i_need_youQP t:i_think_itSN t:i_told_himPQ t:i_told_youMO t:i_want_theMN t:in_NUM_NUMPT t:in_NUM_minutesPR t:in_a_CNNS t:in_front_ofOR t:in_my_APPQP t:in_the_APPVK \
        t:in_the_CNWN t:in_the_CVTO t:in_the_DAYKP t:in_the_HNLR t:in_the_HVUN t:in_the_ORDPR t:in_the_wrongUM t:in_this_CNNT t:is_the_CNXO t:is_the_KINLV t:is_there_aXM t:is_this_CNUP t:it's_in_theSP t:it_a_bitOI t:it_back_toPS \
        t:it_in_theRP t:it_like_thatSP t:it_on_theKQ t:it_to_meNO t:it_to_thePO t:let's_HV_theMW t:let's_HV_toPS t:light_on_inPR t:me_HV_youPX t:me_a_CNWN t:me_a_HNMP t:me_the_CNTP t:me_the_HNPW t:me_the_ORDNJ t:me_to_HVQK t:me_to_theRP \
        t:me_when_youOX t:my_APP_forTN t:my_CN_inVK t:my_CN_isUM t:my_CN_toQP t:my_KIN_onTN t:my_name_isMP t:need_a_CNWJ t:need_to_HVQP t:need_you_toRP t:no_i_saidTG t:no_no_thePO t:no_not_thatQP t:no_the_ORDNL t:not_that_CNWP \
        t:not_that_NUMHO t:now_CV_itWO t:now_HV_itXM t:now_HV_toRP t:now_do_theXO t:of_NUM_NUMYL t:of_the_HNRP t:of_the_KINPQ t:of_these_CNQP t:of_this_CNVL t:off_the_CNOW t:off_the_HNPV t:okay_now_HVRP t:on_CN_NUMQP t:on_in_thePR \
        t:on_my_CNRO t:on_that_CNSO t:on_the_APPRQ t:on_the_HNKP t:on_the_ORDPO t:on_the_leftOJ t:on_the_rightUP t:on_this_CNUL t:on_your_HNPR t:out_of_theTP t:out_the_ORDPM t:please_HV_itTP t:please_HV_toVN t:say_thank_youRR \
        t:say_that_againMJ t:so_i_canPQ t:sorry_i_meantQG t:thank_you_forPS t:that's_the_NUMNJ t:that_CN_theVP t:that_NUM_theLL t:the_APP_CNMT t:the_APP_andQO t:the_APP_fromTO t:the_APP_onOS t:the_CN_CNQP t:the_CN_HVTN t:the_CN_andPQ \
        t:the_CN_atMU t:the_CN_barTO t:the_CN_calledTM t:the_CN_downNO t:the_CN_forNP t:the_CN_fromWN t:the_CN_iUN t:the_CN_inPS t:the_CN_isQP t:the_CN_ofXN t:the_CN_onTP t:the_CN_overRP t:the_CN_pleaseOU t:the_CN_shouldSO \
        t:the_CN_smallerQP t:the_CN_thatTM t:the_CN_toQP t:the_CN_whereSP t:the_CV_CNSP t:the_CV_andSN t:the_CV_fromRP t:the_CV_isQQ t:the_HN_CNQH t:the_HN_HNPT t:the_HN_HVPR t:the_HN_andPS t:the_HN_backOV t:the_HN_inRP t:the_HN_isPS \
        t:the_HN_onPQ t:the_HN_outRR t:the_HN_pleasePY t:the_HN_toPS t:the_HN_willNT t:the_HV_CNRP t:the_HV_HVUM t:the_HV_ofSP t:the_KIN_arePS t:the_NUM_ORDPM t:the_NUM_fromPQ t:the_NUM_withSP t:the_ORD_CNUP t:the_ORD_CVVN t:the_ORD_HNLP \
        t:the_ORD_HVUP t:the_ORD_NUMPL t:the_ORD_ofPS t:the_ORD_sideLK t:the_ORD_thingQO t:the_big_NUMNJ t:the_blue_NUMMK t:the_difference_betweenWM t:the_left_andSP t:the_light_onPR t:the_name_ofMO t:the_old_NUMOI t:the_red_NUMNK \
        t:the_right_CNUM t:the_same_CNTO t:the_small_NUMNL t:the_whole_CNTP t:the_whole_thingQL t:the_wrong_CNQP t:the_wrong_NUMPM t:then_CV_itUO t:there_was_aPR t:these_NUM_CNQP t:think_it_wasSN t:this_CN_andNS t:this_CN_isQP \
        t:this_CN_withTN t:this_HN_isPS t:this_to_thePS t:time_is_itRJ t:to_CV_thePJ t:to_CV_thisPQ t:to_HV_HNKP t:to_HV_aTN t:to_HV_mySO t:to_HV_theVP t:to_HV_thisNT t:to_HV_toRR t:to_my_KINPJ t:to_the_CVOT t:to_the_HVSO t:to_the_leftOM \
        t:to_the_newsQQ t:to_the_profileVO t:to_the_rightOK t:to_the_stationNT t:to_your_KINPS t:up_the_CNRP t:want_the_CNUO t:want_to_CVRR t:want_to_HVQQ t:want_to_PVPQ t:we_have_toLO t:we_need_toLN t:we_should_HVOV t:went_to_thePR \
        t:what's_for_HNLO t:what's_the_CNQP t:what_did_heKQ t:what_did_thePU t:what_did_youQL t:what_do_youMP t:what_does_thatPM t:what_does_thisOP t:what_i_wantWK t:what_is_theWP t:what_time_isRJ t:what_was_theQL t:when_you're_doneQM \
        t:when_you_HVMQ t:where_did_iTP t:where_did_youKT t:where_is_theJS t:which_CN_isTP t:which_of_theseTO t:who_left_theNR t:who_won_theVL t:why_are_youPR t:why_did_youQP t:why_is_itIP t:why_is_theSP t:with_the_CNYK t:with_the_HNQP \
        t:with_the_ORDRR t:with_your_KINPS t:you_CV_itKG t:you_CV_meGV t:you_CV_thatOE t:you_CV_theRN t:you_CV_themTM t:you_HV_itIM t:you_HV_meMR t:you_HV_myPS t:you_HV_thatCJ t:you_HV_thePR t:you_HV_toPK t:you_HV_yourPQ t:you_PV_thePT \
        t:you_PV_thisPV t:you_can't_HVPS t:you_can_HVJJ t:you_do_thatNG t:you_have_aPS t:you_hear_mePI t:you_hear_thatOW t:you_know_theNK t:you_to_HVNH t:you_want_toPW t:your_KIN_thatPQ w:abegUP w:abovePU w:accidentSQ w:addQP w:addressOP \
        w:afterQQ w:afternoonQQ w:agreeQP w:aheadPM w:airportTP w:alarmPK w:almostNN w:alonePR w:alongNV w:also[O w:alwaysP[ w:amPN w:anSP w:angryPU w:anotherPS w:answerVI w:anyPQ w:anyonePW w:anythingQG w:appSP w:appointmentJR w:arePR \
        w:aroundPR w:articleRP w:asTP w:askingRP w:asleepPS w:atPR w:attachWL w:attachmentSP w:awayLP w:babePS w:babyPQ w:backgroundTN w:badOR w:bagPT w:ballPT w:batteryTP w:bePU w:beautifulPS w:becausePR w:bedPU w:beenPU w:beginningPO \
        w:behindPR w:believeNU w:bestQO w:betweenUP w:biggerVP w:billOQ w:birthdayPR w:bitOM w:blankUM w:bloodKT w:blueRN w:boardMW w:bodyPV w:boldVP w:bookLT w:bothMP w:bottomTP w:boughtNU w:boxOV w:boyP] w:braaiPT w:breakTQ w:brightSP \
        w:brokeJ[ w:browserRP w:buildOS w:busyPM w:buttonUP w:buyPQ w:byUP w:byeNS w:cakePR w:calendarTP w:calledTM w:callingPS w:camePS w:cameraSP w:can'tPT w:cancelOM w:carPQ w:cardPS w:carefulOQ w:carryLO w:catPQ w:cellRP w:cellarPQ \
        w:chairPS w:changeYP w:changedPQ w:changesVN w:chapterLZ w:chargerST w:chartTP w:chatTN w:cheaperUP w:cheapestTO w:checkQM w:chickenXK w:christmasSP w:churchPR w:classJW w:claudeP] w:clearNP w:clickVP w:clientNV w:closedQP \
        w:clotLN w:cloudOU w:coatPS w:codeWK w:coffeeTP w:colourKP w:columnXP w:comePS w:comesMN w:comingPR w:commaWK w:commentUN w:companyPR w:compareWM w:computerNV w:connectXM w:contactRO w:contactsQP w:continuePE w:convertTN \
        w:copiedSP w:copiesXM w:cornerPS w:correctPT w:costPN w:couchPQ w:couldn'tPS w:countMP w:coverQS w:crashedOW w:cryingQP w:cursorSP w:curtainsMI w:cutHQ w:dadPQ w:daddyRP w:darkSP w:daughterMS w:dayPU w:daysPR w:deleteSP \
        w:deletedPR w:dentistPQ w:desktopSP w:didn'tSR w:differencePR w:dishesPQ w:documentRP w:doesPN w:doesn'tPO w:dogTP w:dogsNT w:doingPJ w:don'tPQ w:doneSM w:doorPO w:downloadXO w:downloadsSP w:draftVL w:draftsQP w:dragQQ w:drawNT \
        w:drawerNV w:drivePU w:drivingMU w:dropNV w:droppedOT w:dryNV w:earlyPS w:eatPU w:eatingPU w:eggUM w:eggsTN w:eightyPR w:elseOJ w:emailsPQ w:emptySM w:endUP w:englishRN w:enoughON w:enterVP w:errorRP w:essayUN w:evenJT w:eveningMO \
        w:everyQP w:everybodyPX w:everyonePW w:everythingRP w:everywherePR w:examSO w:excelRP w:excuseOQ w:explainSK w:facePS w:facebookSO w:familySO w:farQQ w:fastQI w:fasterPS w:fellPQ w:fetchPT w:fileSP w:filesSP w:fillPR w:filmPN \
        w:finalTQ w:findPK w:finishRN w:finishedSJ w:fixSM w:flatOS w:flightNP w:floorMT w:flourKX w:folderVP w:fontYK w:foodPN w:footPR w:forecastRP w:forgetOP w:formPR w:formulaQP w:fortyPR w:forwardTP w:foundPO w:fourPU w:freeQR \
        w:fridgePS w:frontNP w:frozenTP w:fullQQ w:furtherVO w:gardenSP w:gaveMU w:getPU w:girlPY w:givePQ w:glassesPR w:goesPU w:goneRN w:grannyNX w:greatPS w:greenUK w:guyK[ w:hadPT w:hairOT w:halfPK w:hangNQ w:happenedMS w:happyRP \
        w:hardPS w:hateOU w:havePU w:haven'tPU w:hePT w:he'sPV w:headerVN w:headingWM w:hearPT w:helloPR w:helpPN w:herMR w:herePX w:heyOQ w:hidePN w:himPR w:hisOX w:historyTP w:holidaySR w:homePU w:hotPU w:hotelUN w:hoursSP w:housePR \
        w:howPN w:how'sKU w:hundredPQ w:hurryNF w:hurtPW w:husbandPS w:i'llPU w:i'mPS w:i'vePU w:iceMZ w:ideaPO w:ignoreLJ w:inQP w:insideJX w:installQP w:internetNT w:intoTP w:inviteVN w:invoiceRP w:isn'tQP w:jobPS w:julyPM w:keyYL \
        w:keyboardPR w:keysKS w:kilometresYJ w:kindXI w:kitchenPM w:klausLY w:kneeVK w:knownPU w:ladyPW w:lagosVO w:landlordQP w:laptopPR w:latePQ w:laterIP w:leakingRO w:lessQL w:letOP w:let'sPR w:lettersMT w:liftOU w:lightPO w:lightsKS \
        w:linesVL w:linkRP w:listeningUL w:livePN w:livedKY w:loadVL w:lockPM w:logWO w:logoUP w:looksPQ w:loudPO w:louderPG w:lovePW w:lovelyOR w:lunchPN w:macVL w:madamPT w:madePS w:mailOP w:mainSO w:makingNT w:manPS w:managerUO \
        w:manySO w:mapRP w:marchQP w:markLU w:marriedPR w:matchPS w:matterFH w:mayKS w:maybePH w:meetPW w:menuOS w:mergeRP w:messPT w:messageRP w:metPT w:milkSO w:minuteNL w:minutesPR w:missUM w:missedPS w:missingPR w:misterRP w:modeTP \
        w:momPM w:momentOK w:moneyNW w:monthSS w:mostVO w:mother'sRP w:moveJR w:movedRP w:muchQN w:musicPM w:mustOY w:muteQU w:myPQ w:namesUP w:nearVN w:needsPU w:newsRP w:nextPQ w:niceNP w:nightPR w:nightsQP w:nineOP w:nobodyMU w:noiseOO \
        w:nosePQ w:notesPR w:nothingQP w:o'clockQM w:ohNM w:onceRP w:onesUN w:onlinePU w:onlyPS w:orPR w:orderUK w:othersPQ w:ourPU w:outsideMU w:ovenLP w:overPX w:ownPR w:pageQP w:pagesTP w:paidMW w:paperQP w:paragraphTP w:parcelPS \
        w:parkingMW w:partsOU w:partyPQ w:passPX w:passportSO w:passwordOT w:pastLP w:pasteUP w:pausePK w:pdfUP w:peoplePR w:percentTP w:perfectRJ w:personLW w:petrolSM w:photoPR w:pickJR w:piecePT w:pizzaPI w:planVO w:platesOW w:playPS \
        w:plumberPN w:pointsVN w:policeKZ w:popWP w:postPQ w:presentationVN w:presidentSM w:pressRV w:previousTP w:pricePR w:pricesPQ w:printTR w:printedPQ w:printerPU w:problemPS w:profileUP w:pullPQ w:pushSU w:quarterJT w:queuePS \
        w:quickPF w:quicklyPM w:quietOP w:quitPV w:rainingNW w:randSP w:ratherPM w:reachMW w:readingSP w:reallyKU w:recipePQ w:recordQP w:recordingQP w:redTI w:remindQH w:reminderTP w:remindersQP w:renameXP w:reply^F w:reportMU \
        w:resultsNU w:ridRN w:riverPS w:roomPW w:roundQP w:rowRP w:rowsWN w:runQT w:runningTL w:safariWO w:safePW w:salesNW w:saltPS w:sameRP w:saturdayQP w:saveSP w:savedYM w:sawPT w:saysPR w:scanSK w:scrapPL w:scratchNP w:screenRP \
        w:screenshotRP w:scroll]O w:scrollingUP w:searchWP w:seatPX w:secMK w:secondsUQ w:seenPQ w:sendUP w:sentenceTO w:serverVP w:settingsUM w:shallOP w:sharePT w:she'sPW w:shiftWK w:shoesPT w:shorterSO w:shouldRP w:shouldn'tPT w:showMP \
        w:sickTP w:sideNT w:signNY w:silencePQ w:sinceOX w:sitPZ w:sittingPV w:sixMP w:sizePS w:skipPO w:sleepPY w:slowNP w:slowerVG w:smallerWN w:someMQ w:somebodyOU w:somethingPN w:songPK w:soonUN w:sorryPO w:sortTP w:soundPL w:soundsPK \
        w:spaceQN w:speakOW w:spellTM w:spelledXM w:spellingSP w:spotifyUM w:spreadsheetUO w:standMU w:standingPQ w:stationPT w:stepMV w:stillSS w:stopPL w:storyQR w:stupidPU w:sugarPU w:sundayPY w:supperPS w:sureOK w:switchPN w:tabXP \
        w:tableNQ w:tabsRP w:takePQ w:takenQR w:takingQP w:talkNV w:talkingLI w:tallTO w:tapPS w:tastePX w:taxiPK w:teamPT w:textUM w:thanYP w:thanksOP w:themPN w:there'sPS w:theseSP w:theyPT w:thinkOO w:thirdPQ w:thirtyPQ w:thoseNP \
        w:thoughtKQ w:threeTP w:throughPX w:throwTO w:thursdayOP w:ticketMV w:ticketsJW w:timePQ w:timerPL w:timesPS w:tiredPV w:togetherPR w:toldPT w:tomorrowSL w:tonightPS w:tookPU w:totalUN w:touchNS w:towelPT w:townPS w:trainVP \
        w:translateVI w:trashSP w:trueMP w:tryPO w:tuesdayQP w:tvJQ w:twelveSP w:twentyQP w:twiceWO w:twoPQ w:typeXO w:typedSP w:umMN w:understandRF w:undo]K w:untilWP w:updateOU w:uploadSP w:upsideOL w:usPQ w:useTP w:usedQP w:usingUN \
        w:versionVP w:veryPI w:videoUP w:voiceQP w:volumeVO w:waitedPQ w:wakeJP w:wallPR w:wantedQL w:wantsPW w:wasPQ w:washPU w:washingPQ w:wasn'tLK w:watchPW w:watchingRU w:waterPQ w:we'llNZ w:we'veMU w:wearingPQ w:weatherPT w:websiteSP \
        w:weddingQP w:weekendWN w:welcomePR w:wellPW w:wentQP w:wereNP w:wetPQ w:whatsappPQ w:where'sOO w:whetherVP w:whileWP w:whitePN w:whoPQ w:who'sOT w:whosePW w:whyQP w:wideOV w:wifiPS w:willMP w:winMW w:windowsTO w:winePT \
        w:withoutPV w:womanNW w:wonUN w:won'tTP w:wordsPR w:workingPO w:worksPQ w:worldRP w:worryPL w:writeTJ w:writtenRP w:wroteVL w:yearXN w:yearsPT w:yesPR w:yetPN w:youPS w:you'llMY w:you'veQQ w:yourPV w:yoursNT w:yourselfJ[ w:zoomVP \
        x:canyou_?TP x:canyou_cPN x:canyou_hOP x:canyou_pMR x:doesQP x:fault_QN x:fault_bothPU x:fault_homePQ x:fault_screenWP x:othersP] x:our_PT x:our_screenOU x:petOd x:sellsH^ x:story1MX x:youdid]K x:youdid_homePQ x:youdid_screen[F \
        x:yoursP]
        """
    //weights>
}

// MARK: - What Talk asks besides

extension Turns {
    private static let opener = set("okay ok yes yeah yep no nope so now then and but also please hey hi hello well right alright actually maybe perhaps first next great good cool nice perfect thanks sorry wait um uh oh ah hmm again meanwhile anyway otherwise instead finally quick quickly just really still here there today tomorrow tonight later afterwards after before when if while what who where why how which that this these those it i you he she we they one everything something anything nothing everyone someone anyone nobody somebody everybody claude")
    private static let toPerson = set("stop come look listen wait give get go leave put sit eat be don't bring take help tell let watch hold shut close open turn pass hurry try say show call move clean wash finish do stay calm make have please grab hand see drink sleep answer")
    private static let before = set("this that it me here there now please you him them us morning night afternoon evening bye goodbye hello hi hey thanks sorry yes no okay right love again done dinner lunch breakfast ready")

    /// A word that could be somebody's name: nothing that is known here.
    private static func stranger(_ x: String, _ labels: [String]) -> Bool {
        guard x.count > 1, x.allSatisfy({ $0.isLetter || $0 == "-" }), !x.hasSuffix("ing"), !opener.contains(x), !["claude", "claud", "clawed", "nine"].contains(x) else { return false }
        if kin.contains(x) || pet.contains(x) { return true }
        if orders(x) || adj.contains(x) || feel.contains(x) || curse.contains(x) || pVerb.contains(x) || past.contains(x) || app.contains(x) || english.contains(x) || filler.contains(x) { return false }
        if [det, prep, conj, aux, be, neg, wh, subject, object, day, ordinal].contains(where: { $0.contains(x) }) || num(x) || has(cNoun, x) || has(hNoun, x) { return false }
        return !labels.contains { $0.lowercased().split(separator: " ").first.map(String.init) == x }
    }
    /// Somebody else is spoken to by name: "Lena can you open the window", "Mia stop that", "listen to this Thabo".
    static func calls(_ text: String, labels: [String]) -> Bool {
        let t = short(text)
        if named(t) != nil { return false }
        var s = words(t).map(\.s)
        let greets = s.first.map { ["hey", "hi", "hello", "dear"].contains($0) } ?? false
        while s.count > 1, opener.contains(s[0]), !["you", "i", "it", "that", "this", "he", "she", "we", "they", "what", "who", "where", "why", "how", "which", "when", "if"].contains(s[0]) { s.removeFirst() }
        let n = s.count
        guard n > 1 || greets else { return false }
        if greets, stranger(s[0], labels) { return true }
        guard n > 1 else { return false }
        if stranger(s[0], labels) {
            let b = s[1]
            if n > 2, ["can", "could", "would", "will", "do", "did", "are", "have", "were", "should"].contains(b), s[2] == "you" { return true }
            if toPerson.contains(b) || ["where's", "what's", "what", "where", "why", "how", "who", "when", "you", "your", "i", "i'm", "let's"].contains(b) { return true }
        }
        let l = s[n - 1]
        if s[n - 2] == "that", s.prefix(4).contains(where: { telling.contains($0) }) { return false }
        return stranger(l, labels) && !hNoun.contains(l) && before.contains(s[n - 2]) && !(n > 2 && ["to", "for", "with", "call"].contains(s[n - 2]))
    }

    private static let telling = set("write text message email mail tell reply answer note say")

    /// The first word could be somebody's name. What follows will tell.
    static func mayCall(_ text: String, labels: [String]) -> Bool {
        var s = words(text).map(\.s)
        while s.count > 1, opener.contains(s[0]) { s.removeFirst() }
        return s.first.map { stranger($0, labels) } ?? false
    }
    private static let nodding = set("okay ok yes yeah yep yup right alright good great perfect nice cool awesome lovely wonderful excellent brilliant thanks thank you thankyou cheers very much so a lot job work well done fine super amazing sweet mm-hm mmhm mhm uh-huh hmm ah oh wow it's that's is that this looks sounds all exactly correct got it i see sure there we go love")
    /// Nothing but “okay”, “thanks”, “perfect”: said to be kind, or to say that one is still there.
    static func nods(_ text: String) -> Bool {
        let t = short(text), s = words(named(t)?.rest ?? t).map(\.s)
        guard !s.isEmpty, s.count < 7, s.allSatisfy({ nodding.contains($0) || filler.contains($0) }), !s.allSatisfy({ filler.contains($0) && $0 != "mhm" }) else { return false }
        return !["is that", "is this", "is it", "it's", "that's", "this", "that", "that is", "this is", "all that", "is that all", "is this it", "is that it", "is it done", "is it good", "so"].contains(s.joined(separator: " "))
    }
    /// A question about what it is doing just now.
    static func asksHow(_ text: String) -> Bool {
        let j = words(short(text)).map(\.s).joined(separator: " ")
        return ["how far are you", "how far along", "how long will", "how long does it", "how much longer", "how's it going", "how is it going", "are you done", "are you finished", "are you ready", "are you still", "is it done", "is it ready", "is it finished",
                "is that done", "what are you doing", "what are you waiting", "why are you", "did you find", "did it work", "does it work", "have you finished", "have you done", "have you found", "where are you", "what's taking", "what happened", "is everything"].contains { j.hasPrefix($0) || j.hasPrefix("and " + $0) || j.hasPrefix("so " + $0) || j.hasPrefix("okay " + $0) }
    }
    private static let more = set("and also then plus or but instead without not no yes same another both either neither only as")
    /// It leans on what was said before: "and some milk", "the other one", "what about Friday".
    static func leansBack(_ text: String) -> Bool {
        let s = words(short(text)).map(\.s), j = s.joined(separator: " ")
        guard let a = s.first, s.count < 12 else { return false }
        if s.count > 3, s.contains(where: { ["she", "he", "they", "she's", "he's", "they're", "she'd", "he'd", "they'd", "said", "told"].contains($0) }) { return false }
        return more.contains(a) || j.hasPrefix("what about") || j.hasPrefix("how about") || j.hasPrefix("the other") || j.hasPrefix("that one") || j.hasPrefix("this one") || a == "the" && s.last == "one"
    }
    /// The words after “type” or “write” are a text of the person's own. Nobody but them knows where it ends.
    static func dictates(_ text: String) -> Bool {
        let t = short(text)
        var s = words(named(t)?.rest ?? t).map(\.s)
        while s.count > 1, opener.contains(s[0]) || ["can", "could", "you", "would"].contains(s[0]) { s.removeFirst() }
        guard s.count > 3 else { return false }
        if s[0] == "type" { return !["the", "in", "my", "this", "it"].contains(s[1]) || s.count > 6 }
        if s[0] == "write" || s[0] == "dictate" { return s[1] == "down" || ["dear", "hi", "hello", "hey", "i", "we", "you", "thank", "thanks", "sorry", "that"].contains(s[1]) || s.count > 5 && s.contains("that") }
        if ["say", "answer", "reply", "tell", "message", "text", "send", "add", "note", "put"].contains(s[0]) { return s.count > 5 && s.contains { ["that", "saying", "says"].contains($0) } }
        return false
    }
}
