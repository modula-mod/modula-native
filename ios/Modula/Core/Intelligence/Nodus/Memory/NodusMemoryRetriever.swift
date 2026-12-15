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
        let promptedQuery = door == .promptedOnly
            ? Self.subjectSequence(Self.tokens(query)) : []
        // Ask first with fewer than two distinct subject terms
        // asked about surfaces nothing at all: no single token --
        // common, capitalised, shouted, an acronym or an
        // identifier -- is ever enough on its own.
        if door == .promptedOnly, Set(promptedQuery).count < 2 { return [] }
        let matched = eligible.filter { door == .promptedOnly || !$0.isPinned }.compactMap { item -> NodusMemoryMatch? in
            let overlap: Set<String>
            if door == .promptedOnly {
                // Pinned items are in this pool on exactly the same
                // terms as everything else: pinning never bypasses
                // the door, earns no boost, and a shared common word
                // is not being asked about a memory.
                guard let subjectOverlap = Self.promptedMatch(
                    querySubjects: promptedQuery, memory: item.text) else { return nil }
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
    /// by hoping a word list is complete. Length, capitalisation
    /// and spelling are no evidence at all: "cannot" and
    /// "similarly" are long, "WORK" is shouted, "Sleep" after a
    /// colon is capitalised, "NASA" and "CMake" carry internal
    /// capitals, and "5pm", "2nd", "v2" and "modula701" mix
    /// letters and digits -- none of that raises a subject, so
    /// there is deliberately no distinctive-length rule, no
    /// proper or identifier rule, and no lone-term rule of any
    /// kind. Tokens are case- and diacritic-folded before anything
    /// looks at them, and a token containing a digit is never a
    /// subject term: naming a time, an ordinal, a version, a seat
    /// or a year is no more raising what happens then than naming
    /// a day. A Personal memory surfaces only on multi-term
    /// evidence that the person raised its subject:
    ///
    /// 1. a shared subject phrase: two subject terms next to each
    ///    other, in the same order, in both the query and the
    ///    memory once non-subjects are removed ("metric system",
    ///    "sister doctor", "porto build"). Two subject terms that
    ///    merely co-occur, in either text, are not enough --
    ///    however they were capitalised.
    /// 2. three or more distinct subject terms in common, for a
    ///    subject raised in a different order.
    ///
    /// Subject terms exclude the English and Romanian stopwords
    /// below, the finite closed class (auxiliaries, irregular verb
    /// forms, and the flat adverbs that do not end in -ly --
    /// "hard", "fast", "deep", "loud" and their kin), and the
    /// productive inflections that make verbs, adverbs and
    /// evaluative adjectives -- final -s, -ly, -ed, -ing, -est,
    /// -able/-ible, -ous, -ful, -less, -ive. Final -s is rejected
    /// outright, with no attempt to tell a third-person verb from
    /// a plural, so "works", "runs", "walks", "talks" and
    /// "sleeps" contribute no evidence alone, in a pair, or
    /// towards the three, and neither do "units" or "seedlings".
    /// The lists only remove evidence; the thresholds above are
    /// what keep an unlisted common word from opening the door by
    /// itself or with one scattered companion.
    ///
    /// Privacy beats recall, and the losses are real and accepted:
    /// a lone word of any kind ("pizza?", "Porto?", "cmake?",
    /// "modula701?", "5pm") surfaces nothing, times, ordinals,
    /// versions and other digit tokens count for nothing even in
    /// a phrase, plural nouns and -s acronyms count for nothing,
    /// and nouns that wear a verb or adverb ending ("family",
    /// "building", "seedling", "business") count for nothing
    /// here. What remains is a genuinely specific multi-term
    /// subject, asked about in the person's own words. The
    /// allowed door and Specialist casebooks are untouched.
    private static func tokens(_ value: String) -> [String] {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 1 }
    }

    private static func isSubject(_ term: String) -> Bool {
        // No digit token is a subject (times, ordinals, versions,
        // seats, years, identifiers), and no final -s is a subject
        // (third-person verbs, and plurals with them).
        guard term.count >= 3, !term.contains(where: { $0.isNumber }),
              !term.hasSuffix("s"), !stopwords.contains(term),
              !closedClass.contains(term) else { return false }
        // Productive non-subject endings, with a floor each so short
        // nouns survive ("forest", "table", "king", "olive").
        let endings: [(suffix: String, minimum: Int)] = [
            ("ly", 5), ("ed", 5), ("ing", 6), ("est", 7), ("able", 7),
            ("ible", 7), ("ous", 6), ("ful", 7), ("less", 7), ("ive", 8),
        ]
        return !endings.contains { term.count >= $0.minimum && term.hasSuffix($0.suffix) }
    }

    private static func subjectSequence(_ tokens: [String]) -> [String] {
        tokens.filter { isSubject($0) }
    }

    /// Adjacent subject pairs, in order. Both terms must carry some
    /// weight; -s forms, digit tokens and flat adverbs never reach
    /// a sequence, so no pair here can be built from them.
    private static func subjectPhrases(_ sequence: [String]) -> Set<String> {
        var phrases: Set<String> = []
        guard sequence.count >= 2 else { return phrases }
        for index in 0..<(sequence.count - 1) {
            let first = sequence[index]
            let second = sequence[index + 1]
            guard first != second, first.count >= 4, second.count >= 4 else { continue }
            phrases.insert(first + "\u{1}" + second)
        }
        return phrases
    }

    private static func promptedMatch(
        querySubjects: [String], memory: String
    ) -> Set<String>? {
        let memorySubjects = subjectSequence(tokens(memory))
        let overlap = Set(querySubjects).intersection(memorySubjects)
        // Multi-term or nothing, whatever the terms are.
        guard overlap.count >= 2 else { return nil }
        if overlap.count >= 3 { return overlap }
        guard !subjectPhrases(querySubjects)
            .isDisjoint(with: subjectPhrases(memorySubjects)) else { return nil }
        return overlap
    }

    /// The finite closed class the suffix rules cannot see:
    /// auxiliaries and contraction spellings, irregular past and
    /// participle forms, and adverbs with no -ly to give them away.
    /// Open vocabulary is not listed here and does not need to be --
    /// the evidence thresholds above carry that weight.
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
