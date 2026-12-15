import Foundation

struct NodusMemoryRetriever: Sendable {
    /// Partition-scoped by construction: a specialist casebook retrieval
    /// can never see Personal memory, and the Personal can never see a
    /// casebook; quarantined (unknown-partition) items match nothing.
    /// Pinned active in-scope entries come first, most recently updated
    /// first, within the topK bound the caller sets (5 in chat, 3 in
    /// Moliboo chat — stated in the memory centre); the rest need keyword
    /// overlap.
    func retrieve(
        query: String,
        snapshot: NodusMemorySnapshot,
        conversationID: UUID?,
        topK: Int = 5,
        partition: NodusMemoryPartition = .personal,
        door: MolibooDoorAccess = .denied
    ) -> [NodusMemoryMatch] {
        // Doors (187), fail closed: the default is denied, so a caller
        // that forgets the door retrieves nothing rather than everything.
        // A never door also retrieves nothing; ask-first is prompted-only,
        // so pinned memories are not injected unprompted and only what the
        // person's own words matched can surface.
        guard topK > 0, partition.isValid, door != .denied else { return [] }
        let queryTerms = terms(query)
        let eligible = snapshot.items.filter { item in
            guard item.active, item.partition == partition else { return false }
            if item.scope == .conversation, item.conversationID != conversationID { return false }
            return true
        }
        let pinned = (door == .allowed ? eligible.filter(\.isPinned) : [])
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { NodusMemoryMatch(item: $0, relevance: 1) }
        guard !queryTerms.isEmpty else { return Array(pinned.prefix(topK)) }
        // Ask first needs both halves, in this order: explicit
        // recall intent in the person's own words, and a specific
        // subject phrase (see promptedMatch). Without the intent
        // -- an ordinary question, a statement, a reminder to do
        // something -- ask-first surfaces nothing at all, however
        // exact the wording it happens to share with a memory,
        // pinned memories included.
        let promptedSegments = door == .promptedOnly ? Self.segments(query) : []
        let promptedPhrases = Self.subjectPhrases(promptedSegments)
        if door == .promptedOnly {
            guard Self.hasExplicitRecallIntent(promptedSegments),
                  !promptedPhrases.isEmpty else { return [] }
        }
        let matched = eligible.filter { door == .promptedOnly || !$0.isPinned }.compactMap { item -> NodusMemoryMatch? in
            let overlap: Set<String>
            if door == .promptedOnly {
                // Pinned items are in this pool on exactly the same
                // terms as everything else: pinning never bypasses
                // the door, earns no boost, and a shared common word
                // is not being asked about a memory.
                guard let subjectOverlap = Self.promptedMatch(
                    queryPhrases: promptedPhrases, memory: item.text) else { return nil }
                overlap = subjectOverlap
            } else {
                let memoryTerms = terms(item.text)
                overlap = Set(queryTerms).intersection(memoryTerms)
                guard !overlap.isEmpty else { return nil }
            }
            var score = Double(overlap.count) / Double(max(1, Set(queryTerms).count))
            if item.kind == .instruction || item.kind == .preference { score += 0.15 }
            if item.scope == .conversation { score += 0.1 }
            return NodusMemoryMatch(item: item, relevance: score)
        }
        .sorted { lhs, rhs in
            if lhs.relevance != rhs.relevance { return lhs.relevance > rhs.relevance }
            return lhs.item.updatedAt > rhs.item.updatedAt
        }
        return Array((pinned + matched).prefix(topK))
    }

    /// Prompted-only matching, fail closed by structure rather than
    /// by hoping a word list is complete. A Personal memory
    /// surfaces under ask-first only when BOTH hold:
    ///
    /// 1. Explicit recall intent: the person actually asked for
    ///    a memory -- a recall verb addressed to the Moliboo
    ///    ("do you remember", "can you recall", a clause-initial
    ///    "remember ..."), a question about
    ///    what they themselves said ("what did I tell you", "what
    ///    did I say about", "did I mention"), or the Romanian
    ///    equivalents ("iti amintesti", "ce ti-am spus"). An ordinary
    ///    question about the same words, a statement, the person
    ///    remembering something themselves ("I remember ..."), and
    ///    a reminder to act ("remember to ...", "remind me to ...")
    ///    are none of them asking, and surface nothing.
    /// 2. A genuinely specific subject: a subject phrase of two
    ///    subject terms that stand next to each other, in the same
    ///    order, in the ORIGINAL tokens of both the query and the
    ///    memory. Adjacency is measured before anything is removed
    ///    and inside one clause, so no deleted word can manufacture
    ///    it: "work hard and sleep deep" never puts work beside
    ///    sleep, "cook, clean, drive" never puts cook beside drive,
    ///    and a stopword, a one-letter word, a digit token or a
    ///    comma between two terms breaks the phrase just as a
    ///    content word does. There is no scattered-terms rule of
    ///    any size: three, or thirty, terms that merely co-occur in
    ///    both texts are not a subject the person raised, and no
    ///    lone term -- common, capitalised, shouted, an acronym or
    ///    an identifier -- is ever enough on its own.
    ///
    /// Length, capitalisation and spelling are no evidence at all:
    /// tokens are case- and diacritic-folded before anything looks
    /// at them, and a token containing a digit is never a subject
    /// term. Subject terms exclude the English and Romanian
    /// stopwords and the finite closed class below, the recall
    /// verbs themselves, and the productive endings that make
    /// verbs, adverbs, adjectives and their degrees -- final -s,
    /// -ed, -ing, -ize/-ise/-ate, -ly, adjectival -y, -able/-ible,
    /// -ous, -ful, -ive, -ish, and the comparative and superlative
    /// -er and -est, with the Romanian -esc/-easca, -oasa and
    /// -bil/-bila on the same terms. So "faster stronger", "older
    /// wiser", "happy angry" and "sleepy grumpy" carry no subject
    /// evidence even typed as an exact phrase under explicit
    /// recall, and neither do third-person verbs, gerunds or flat
    /// adverbs. The lists only remove evidence; the two structural
    /// halves above are what keep an unlisted common word, a base
    /// verb in its own clause, or a pile of either from opening the
    /// door. No list here tries to enumerate common verbs or
    /// adjectives, and none needs to.
    ///
    /// Privacy beats recall, and the losses are real and accepted:
    /// ask-first now answers only an explicit request to recall,
    /// and only for a subject phrase worded adjacently in both the
    /// question and the memory -- "what did I tell you about my
    /// sister" surfaces nothing, and neither does a subject raised
    /// in a different order, across a comma, or with any word at
    /// all in between. Digit tokens, plurals and other final -s,
    /// and nouns that wear a verb, adjective or degree ending
    /// ("sister", "mother", "therapy", "city", "forest", "family",
    /// "building") count for nothing here. What remains is the
    /// person explicitly asking about a specific subject in words
    /// the memory itself uses side by side. The allowed door and
    /// Specialist casebooks are untouched, and pinned memories get
    /// exactly these terms and no others.
    ///
    /// Clauses of folded tokens, every token kept -- one-letter
    /// words and digit tokens included, because they are what
    /// stands between two terms in the original. Whitespace, a
    /// hyphen and an apostrophe separate tokens inside a clause;
    /// any other punctuation ends the clause, so terms on either
    /// side of a comma, colon or full stop are never adjacent.
    private static func segments(_ value: String) -> [[String]] {
        var segments: [[String]] = []
        var segment: [String] = []
        var token = ""
        func endToken() {
            if !token.isEmpty { segment.append(token); token = "" }
        }
        func endSegment() {
            endToken()
            if !segment.isEmpty { segments.append(segment); segment = [] }
        }
        for character in value.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: .current) {
            if character.isLetter || character.isNumber {
                token.append(character)
            } else if character.isWhitespace || character == "-"
                        || character == "'" || character == "\u{2019}" {
                endToken()
            } else {
                endSegment()
            }
        }
        endSegment()
        return segments
    }

    /// The recall verbs that, addressed to the Moliboo, ask for a
    /// memory. Finite and closed, like the phrases below: intent
    /// is a small set of ways of asking, not open vocabulary.
    private static let recallVerbs: Set<String> = [
        "remember", "recall", "recollect",
    ]

    /// Explicit recall intent, in either language, as consecutive
    /// original tokens inside one clause: questions about what the
    /// person themselves told, said or mentioned, being reminded
    /// of something, and the Romanian equivalents (diacritic-
    /// folded, so "ce ti-am spus" is ce/ti/am/spus).
    private static let recallPhrases: [[String]] = [
        ["what", "did", "i", "tell"], ["what", "did", "i", "say"],
        ["what", "have", "i", "told"], ["what", "have", "i", "said"],
        ["what", "i", "told", "you"], ["did", "i", "tell", "you"],
        ["have", "i", "told", "you"],
        ["did", "i", "mention"], ["have", "i", "mentioned"],
        ["what", "did", "i", "mention"], ["remind", "me", "what"],
        ["remind", "me", "about"], ["what", "do", "you", "know", "about", "me"],
        ["from", "your", "memory"], ["in", "your", "memory"],
        ["iti", "amintesti"], ["ti", "amintesti"],
        ["ce", "ti", "am", "spus"], ["ce", "ti", "am", "zis"],
        ["ti", "am", "mentionat"], ["aminteste", "mi", "ce"],
        ["aminteste", "mi", "despre"], ["ce", "ai", "retinut"],
        ["ai", "retinut", "despre"], ["ce", "stii", "despre", "mine"],
        ["din", "memoria", "ta"],
    ]

    private static func hasExplicitRecallIntent(_ segments: [[String]]) -> Bool {
        for segment in segments {
            // A recall verb addressed to the Moliboo: opening a
            // clause, after "please", or with "you" just before it
            // ("do you still remember"). Anyone else remembering
            // something -- "I remember", "she will remember", "the
            // app should remember" -- is a statement, and a
            // reminder to act ("remember to sleep") asks for no
            // memory either.
            for index in segment.indices where recallVerbs.contains(segment[index]) {
                let before = index > 0 ? segment[index - 1] : ""
                let after = index + 1 < segment.count ? segment[index + 1] : ""
                let addressed = index == 0 || before == "please"
                    || segment[max(0, index - 2)..<index].contains("you")
                if addressed, after != "to" { return true }
            }
            for phrase in recallPhrases where phrase.count <= segment.count {
                for start in 0...(segment.count - phrase.count)
                where Array(segment[start..<(start + phrase.count)]) == phrase {
                    return true
                }
            }
        }
        return false
    }

    private static func isSubject(_ term: String) -> Bool {
        // No digit token is a subject (times, ordinals, versions,
        // seats, years, identifiers), no final -s is a subject
        // (third-person verbs, and plurals with them), and asking
        // to recall is never itself the subject.
        guard term.count >= 3, !term.contains(where: { $0.isNumber }),
              !term.hasSuffix("s"), !stopwords.contains(term),
              !closedClass.contains(term),
              !recallVerbs.contains(term) else { return false }
        // The productive non-subject endings, with a floor each so
        // the shortest nouns survive ("king", "table", "olive",
        // "sky"). Degrees are here in full: -er catches "faster"
        // and "older" alike, -est "fastest" and "oldest", and
        // adjectival -y "happy", "angry" and "sleepy" -- with the
        // nouns that wear those endings accepted as losses.
        let endings: [(suffix: String, minimum: Int)] = [
            ("ly", 5), ("ed", 5), ("ing", 6), ("er", 5), ("est", 6),
            ("y", 4), ("able", 6), ("ible", 6), ("ous", 6),
            ("ful", 6), ("ive", 6), ("ish", 6), ("ize", 6),
            ("ise", 7), ("ate", 8), ("esc", 6), ("easca", 7),
            ("oasa", 6), ("bila", 6), ("bil", 7),
        ]
        return !endings.contains { term.count >= $0.minimum && term.hasSuffix($0.suffix) }
    }

    /// Subject phrases: two subject terms next to each other in
    /// the original tokens of one clause, in order, each carrying
    /// some weight. Nothing has been removed from the token
    /// stream, so a pair here was adjacent as written -- no
    /// deleted adverb, stopword, digit or comma can have made it.
    private static func subjectPhrases(_ segments: [[String]]) -> Set<String> {
        var phrases: Set<String> = []
        for segment in segments where segment.count >= 2 {
            for index in 0..<(segment.count - 1) {
                let first = segment[index]
                let second = segment[index + 1]
                guard first != second, first.count >= 4, second.count >= 4,
                      isSubject(first), isSubject(second) else { continue }
                phrases.insert(first + "\u{1}" + second)
            }
        }
        return phrases
    }

    private static func promptedMatch(
        queryPhrases: Set<String>, memory: String
    ) -> Set<String>? {
        // One shared original-adjacent subject phrase, or nothing:
        // no lone term, and no number of scattered terms.
        let shared = queryPhrases.intersection(subjectPhrases(segments(memory)))
        guard !shared.isEmpty else { return nil }
        return Set(shared.flatMap { $0.split(separator: "\u{1}").map(String.init) })
    }

    /// The finite closed class the suffix rules cannot see:
    /// auxiliaries and contraction spellings, irregular past and
    /// participle forms, and adverbs with no -ly to give them away.
    /// Open vocabulary is not listed here and does not need to be --
    /// explicit recall plus original adjacency carry that weight.
    private static let closedClass: Set<String> = [
        "cannot", "ought", "gonna", "wanna", "gotta", "dunno", "cant",
        "wont", "dont", "isnt", "arent", "wasnt", "werent", "hasnt",
        "havent", "hadnt", "wouldnt", "couldnt", "shouldnt", "mustnt",
        "didnt", "doesnt", "aint", "youre", "theyre", "weve", "theyve",
        "youll", "theyll", "youd", "theyd", "thats", "whats", "heres",
        "theres", "yeah", "yep", "nope",
        "arose", "arisen", "awoke", "awoken", "ate", "bore", "borne",
        "beaten", "became", "began", "begun", "bitten", "blew", "blown",
        "broke", "broken", "brought", "built", "bought", "came",
        "caught", "chose", "chosen", "crept", "dealt", "did", "done",
        "drew", "drawn", "dreamt", "drank", "drunk", "drove", "driven",
        "eaten", "fell", "fallen", "felt", "fought", "fled", "flew",
        "flown", "forbade", "forbidden", "forgave", "forgiven", "found",
        "froze", "frozen", "gave", "given", "gone", "gotten", "grew",
        "grown", "heard", "held", "hidden", "kept", "knelt", "knew",
        "known", "laid", "leapt", "learnt", "left", "lent", "lain",
        "lost", "made", "meant", "misled", "mistook", "mistaken",
        "overcame", "rang", "ridden", "risen", "rung", "said", "sang",
        "sank", "saw", "seen", "sent", "shaken", "shone", "shook",
        "shown", "slept", "slid", "sold", "sought", "spat", "spent",
        "spoke", "spoken", "spun", "stood", "stole", "stolen", "stuck",
        "struck", "sung", "sunk", "swam", "swept", "swore", "sworn",
        "swum", "swung", "taken", "taught", "thought", "threw",
        "thrown", "told", "took", "tore", "torn", "understood", "went",
        "wept", "withdrew", "withdrawn", "woke", "woken", "wore",
        "worn", "wrote", "written",
        "abroad", "afterward", "afterwards", "backward", "backwards",
        "downstairs", "forth", "forward", "forwards", "henceforth",
        "indoors", "onward", "onwards", "outdoors", "overnight",
        "thereby", "thrice", "twice", "upstairs", "whereby", "wherein",
        "bineinteles", "fireste", "oarecum", "totodata",
        // The flat adverbs -- the finite manner, degree and place
        // adverbs with no -ly to give them away, including the
        // adjective-shaped ones. "works hard" and "runs fast" are
        // the shape: the -s rule removes the verb, this removes
        // the adverb, and the same words beside a base verb or a
        // real subject still add nothing.
        "hard", "fast", "deep", "high", "low", "loud", "quick",
        "slow", "straight", "direct", "clear", "clean", "close",
        "dead", "fair", "flat", "sharp", "soft", "strong", "tight",
        "wide", "bright", "smooth", "thick", "thin", "rough",
        "plain", "light", "sound", "stiff", "wild", "cheap", "easy",
        "fresh", "warm", "cool", "back", "home", "ill", "aloud",
        "alike", "anew", "awhile", "hence", "thence", "whence",
        "hither", "thither", "yonder", "north", "south", "east",
        "west", "uphill", "downhill", "upward", "upwards",
        "downward", "downwards", "inward", "inwards", "outward",
        "outwards", "sideways", "lengthwise", "crosswise",
        "clockwise", "otherwise", "likewise", "moreover",
        "furthermore", "nonetheless", "nevertheless", "meanwhile",
        "somewhat", "somehow", "anyhow", "anyway", "someday",
        "sometime", "nowadays", "tonight", "overhead", "underfoot",
        "underway", "headlong", "headfirst", "barefoot", "nonstop",
        "outright", "downright", "flatout", "hardly", "barely",
        "scarcely", "merely", "purely", "truly", "fully", "wholly",
        "solely", "mainly", "largely", "mostly", "partly",
        "tare", "repede", "incet", "departe", "aproape", "sus",
        "jos", "inapoi", "inainte", "acasa",
        // Labels and meta words: "Note: Sleep" is a heading, not a
        // subject phrase, and neither is a reminder about one.
        "note", "memo", "reminder", "entry", "memory", "record",
        "label", "heading", "title", "subject", "topic", "item",
        "list", "option", "thing", "stuff", "detail", "info",
    ]

    private static let stopwords: Set<String> = [
        // English function words, including the long ones a bare
        // length rule would mistake for a distinctive subject:
        // conjunctions, prepositions, pronouns, auxiliaries and
        // their folded contraction scraps, determiners, quantifiers.
        "the", "and", "for", "with", "without", "within", "about", "into",
        "onto", "from", "because", "before", "between", "through",
        "against", "during", "after", "above", "below", "across", "along",
        "alongside", "amid", "among", "around", "behind", "beneath",
        "beside", "besides", "beyond", "inside", "outside", "toward",
        "towards", "upon", "until", "since", "while", "whether", "although",
        "though", "however", "therefore", "thus", "hence", "instead",
        "otherwise", "anyway", "moreover", "furthermore", "nevertheless",
        "nonetheless", "meanwhile", "regardless", "unless", "whereas",
        "whenever", "wherever", "whatever", "whichever", "whoever",
        "whomever", "despite", "except", "excepting", "excluding",
        "concerning", "considering", "regarding", "according", "opposite",
        "underneath", "unlike", "versus", "ahead", "apart", "aside",
        "away", "together", "alone", "everywhere", "somewhere", "anywhere",
        "nowhere", "elsewhere", "nearby", "near", "far", "further",
        "farther", "past", "round", "down", "out", "off", "per", "via",
        "plus", "minus", "aboard", "absent",
        "that", "this", "these", "those", "there", "here", "where", "when",
        "what", "which", "whom", "whose", "why", "how", "who", "was", "were",
        "are", "been", "being", "isn", "aren", "wasn", "weren", "has",
        "have", "had", "having", "hadn", "hasn", "haven", "will", "would",
        "shall", "should", "can", "could", "may", "might", "must", "does",
        "did", "doing", "done", "don", "didn", "doesn", "wouldn", "couldn",
        "shouldn", "mustn", "mightn", "needn", "shan", "won", "ain",
        "not", "nor", "but", "then", "than", "too", "very", "just", "also",
        "only", "own", "same", "such", "any", "all", "each", "few", "more",
        "most", "other", "others", "another", "some", "over", "under",
        "again", "once", "always", "never", "ever", "still", "yet", "now",
        "every", "either", "neither", "both", "none", "several", "various",
        "certain", "entire", "whole", "enough", "plenty", "lots", "much",
        "many", "less", "least", "fewer", "single", "double", "extra",
        "additional", "anyone", "anybody", "everyone", "everybody",
        "someone", "somebody", "nobody",
        "you", "your", "yours", "yourself", "yourselves", "she", "her",
        "hers", "herself", "him", "his", "himself", "they", "them", "their",
        "theirs", "themselves", "our", "ours", "ourselves", "its", "itself",
        "mine", "myself", "ive", "ill",
        // Generic adverbs, adjectives and evaluatives: a wider query
        // sharing only one of these has raised no subject.
        "perhaps", "maybe", "probably", "possibly", "certainly",
        "definitely", "exactly", "especially", "generally", "usually",
        "often", "sometimes", "rarely", "seldom", "frequently",
        "occasionally", "recently", "soon", "later", "earlier", "early",
        "late", "long", "short", "small", "large", "little", "great",
        "good", "better", "best", "bad", "worse", "worst", "new", "old",
        "young", "different", "similar", "important", "available", "able",
        "unable", "ready", "sure", "possible", "impossible", "necessary",
        "real", "true", "false", "right", "wrong", "next", "last",
        "previous", "following", "current", "currently", "recent",
        "former", "latest", "final", "finally", "initial", "main",
        "major", "minor", "general", "specific", "particular", "basically",
        "literally", "honestly", "obviously", "clearly", "simply",
        "totally", "completely", "absolutely", "entirely", "perfectly",
        "slightly", "somewhat", "pretty", "fairly", "rather", "indeed",
        "almost", "already", "quite", "amazing", "wonderful", "terrible",
        "horrible", "beautiful", "nice", "fine", "okay", "well",
        // Time and number words: naming a day is not raising what
        // happened on it.
        "today", "yesterday", "tomorrow", "morning", "afternoon",
        "evening", "night", "week", "weeks", "weekend", "month", "months",
        "year", "years", "day", "days", "time", "times", "moment",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
        "sunday", "january", "february", "march", "april", "june", "july",
        "august", "september", "october", "november", "december",
        "one", "two", "three", "four", "five", "six", "seven", "eight",
        "nine", "ten", "eleven", "twelve", "hundred", "thousand",
        "million", "first", "second", "third",
        // Generic nouns and light verbs.
        "people", "person", "persons", "man", "woman", "men", "women",
        "guy", "guys", "thing", "things", "stuff", "something", "anything",
        "everything", "nothing", "way", "ways", "part", "parts", "place",
        "places", "point", "case", "fact", "idea", "ideas", "kind", "sort",
        "type", "lot", "bit", "remember", "remind", "tell", "know",
        "think", "say", "said", "ask", "asked", "please", "thanks",
        "thank", "hello", "use", "using", "used", "get", "got", "make",
        "made", "like", "want", "need", "really", "actually", "become",
        "became", "seem", "seems", "seemed", "feel", "feels", "felt",
        "going", "goes", "went", "gone", "come", "came", "coming", "take",
        "took", "taken", "give", "gave", "given", "keep", "kept", "let",
        "lets", "put", "bring", "brought", "happen", "happened", "happens",
        "start", "started", "begin", "began", "end", "ended", "continue",
        "try", "tried", "trying", "look", "looking", "looked", "see",
        "seen", "saw", "hear", "heard", "speak", "talk", "talking",
        "talked", "mention", "mentioned", "mean", "means", "meant",
        "suppose", "guess", "forget", "forgot", "understand", "explain",
        "check", "show", "shown", "find", "found", "leave", "left",
        "stay", "stayed", "move", "moved", "turn", "turned", "call",
        "called", "answer", "help", "helps",
        // Romanian, diacritic-folded, on the same terms: function
        // words long and short, pronouns, quantifiers, time and
        // number words, generic nouns and light verbs.
        "si", "este", "sunt", "care", "pentru", "despre", "cum", "cand",
        "unde", "ceva", "asta", "acest", "aceasta", "meu", "mea", "mei",
        "mele", "tau", "ta", "lui", "ei", "noi", "voi", "lor", "mai",
        "foarte", "doar", "tot", "toate", "fost", "fi", "sa", "nu", "da",
        "azi", "ieri", "maine", "acum", "atunci", "spune", "stii", "tine",
        "minte", "rog", "multumesc", "deoarece", "fiindca", "inainte",
        "dupa", "intre", "prin", "impotriva", "timpul", "timp", "oameni",
        "putin", "putina", "putini", "putine", "mic", "mica", "mici",
        "mare", "mari", "langa", "peste", "sub", "dintre", "catre", "spre",
        "fara", "intr", "dintr", "printr", "deasupra", "dedesubt",
        "inauntru", "afara", "impreuna", "totusi", "insa", "deci",
        "astfel", "asadar", "altfel", "schimb", "desi", "chiar", "daca",
        "oricand", "oriunde", "oricum", "oricine", "orice", "oricare",
        "cineva", "nimeni", "nimic", "cine", "cui", "carui", "carei",
        "carora", "acesta", "acestia", "acestea", "acela", "aceea",
        "aceia", "acele", "acelea", "alt", "alta", "alti", "alte", "altul",
        "altceva", "fiecare", "toti", "totul", "toata", "mult", "multa",
        "multi", "multe", "cativa", "cateva", "anumit", "anumita",
        "anumiti", "anumite", "vreun", "vreo", "niste", "niciun", "nicio",
        "nici", "macar", "deja", "inca", "mereu", "intotdeauna",
        "niciodata", "uneori", "adesea", "rar", "curand", "tarziu",
        "devreme", "dimineata", "seara", "noapte", "noaptea", "ziua",
        "saptamana", "luna", "anul", "ani", "zile", "momentul", "astazi",
        "candva", "vreodata", "obicei", "poate", "probabil", "sigur",
        "desigur", "evident", "clar", "exact", "tocmai", "aproape",
        "destul", "prea", "cel", "cea", "cei", "cele", "extrem",
        "complet", "total", "simplu", "bine", "rau", "bun", "buna",
        "buni", "bune", "nou", "noua", "vechi", "veche", "lucru",
        "lucruri", "treaba", "fel", "mod", "moduri", "parte", "parti",
        "loc", "locuri", "persoana", "persoane", "barbat", "femeie",
        "asemenea", "urmare", "urma", "precum", "parca", "pana",
        "incat", "sau", "ori", "dar",
        "era", "erau", "fii", "fim", "fiti", "avea", "avem",
        "aveti", "avut", "aveam", "pot", "poti", "putem", "puteti",
        "putea", "putut", "trebuie", "trebuia", "vrea", "vreau", "vrei",
        "vrem", "vreti", "vor", "vrut", "voiam", "stiu", "stie", "stim",
        "stiti", "stiut", "cred", "crezi", "crede", "credem", "zice",
        "zic", "zis", "spun", "spui", "spunem", "spus", "face", "fac",
        "faci", "facem", "facut", "merge", "merg", "mergi", "mergem",
        "mers", "veni", "vin", "vii", "vine", "venim", "venit", "pleca",
        "plec", "plecat", "ajunge", "ajuns", "ramane", "ramas", "incepe",
        "inceput", "termina", "terminat", "continua", "intampla",
        "intamplat", "pare", "parea", "fie", "vom", "voua", "mie",
        "sine", "nostru", "noastra", "nostri", "noastre",
        "vostru", "voastra", "vostri", "voastre", "dumneata",
        "dumneavoastra", "dansul", "dansa", "dansii", "insusi", "insasi",
        "luni", "marti", "miercuri", "joi", "vineri", "sambata",
        "duminica", "ianuarie", "februarie", "martie", "aprilie",
        "iunie", "iulie", "septembrie", "octombrie",
        "noiembrie", "decembrie", "unul", "una", "doi", "doua", "trei",
        "patru", "cinci", "sase", "sapte", "opt", "zece", "unsprezece",
        "doisprezece", "suta", "sute", "mii", "milion", "primul",
        "prima", "doilea", "treilea", "treia", "ale", "din", "imi", "iti",
        "unei", "oamenii", "lucrurile", "persoanele", "femeia",
        "barbatul", "acasa", "aici", "acolo",
        // Common inflections and meta words, same reasoning.
        "working", "making", "getting", "taking", "thinking", "knowing",
        "saying", "telling", "asking", "feeling", "leaving", "calling",
        "showing", "finding", "keeping", "letting", "beginning",
        "starting", "happening", "becoming", "wanting", "needing",
        "liking", "helping", "remembered", "remembers", "remembering",
        "forgotten", "understood", "explained", "checked", "answered",
        "answers", "question", "questions", "message", "messages",
        "conversation", "somehow", "anyhow", "nowadays", "tonight",
        "daily", "weekly", "monthly", "yearly", "annual", "firstly",
        "secondly", "thirdly", "lastly", "oneself", "special",
        "complete", "full", "empty", "closed", "free", "busy",
        "oamenilor", "persoanelor", "lucrurilor", "tuturor", "amintesc",
        "amintesti", "aminteste", "amintim", "amintit", "uitat",
        "intrebare", "intrebari", "raspuns", "raspunsuri", "mesaj",
        "mesaje", "conversatie", "cumva", "diseara", "zilnic",
        "saptamanal", "lunar", "anual", "speciala", "inchis",
        "deschis", "liber", "ocupat",
    ]

    private func terms(_ value: String) -> [String] {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 1 }
    }
}
