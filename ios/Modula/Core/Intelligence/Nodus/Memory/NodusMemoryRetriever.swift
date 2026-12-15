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
        // Ask first with no subject asked about ("the", "what do you
        // remember?", "suddenly wanted") surfaces nothing at all.
        if door == .promptedOnly, promptedQuery.isEmpty { return [] }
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
    /// by hoping a word list is complete. Length is no evidence at
    /// all: "cannot", "thought", "suddenly" and "similarly" are
    /// long and still raise no subject, so there is deliberately no
    /// distinctive-length rule and no lone-common-word rule, however
    /// the query is phrased. A Personal memory surfaces only on one
    /// of three kinds of evidence that the person raised its subject:
    ///
    /// 1. a proper or identifier term, as the memory itself wrote it
    ///    -- capitalised away from a sentence start ("in Porto",
    ///    "la Brasov"), carrying an internal capital ("CMake",
    ///    "iPhone", "NASA"), or mixing letters and digits
    ///    ("modula701"). Sentence-initial capitals prove nothing,
    ///    and a stopword or inflected verb or adverb is not made a
    ///    subject by being capitalised or shouted.
    /// 2. a shared subject phrase: two subject terms next to each
    ///    other, in the same order, in both the query and the memory
    ///    once non-subjects are removed ("metric units", "sister
    ///    doctor"). Two subject terms that merely co-occur, in
    ///    either text, are not enough.
    /// 3. three or more distinct subject terms in common, for a
    ///    subject raised in different words or a different order.
    ///
    /// Subject terms exclude the English and Romanian stopwords
    /// below, the finite closed class (auxiliaries, irregular verb
    /// forms, adverbs that do not end in -ly), and the productive
    /// inflections that make verbs, adverbs and evaluative
    /// adjectives -- -ly, -ed, -ing, -est, -able/-ible, -ous, -ful,
    /// -less, -ive -- so a common verb or adverb contributes no
    /// evidence alone, in a pair, or towards the three. The lists
    /// only remove evidence; the thresholds above are what keep an
    /// unlisted common word from opening the door by itself or with
    /// one scattered companion.
    ///
    /// Privacy beats recall, and the losses are real: a lone
    /// common-looking word ("pizza?", "sister?") no longer surfaces
    /// anything, a place written lower-case or only at a sentence
    /// start needs a phrase or three terms, and nouns that wear a
    /// verb or adverb ending ("family", "building", "seedling")
    /// count for nothing here. The allowed door and Specialist
    /// casebooks are untouched by all of this.
    private struct Token {
        let original: String
        let folded: String
        let sentenceInitial: Bool
    }

    private static func tokens(_ value: String) -> [Token] {
        var result: [Token] = []
        var current = ""
        var currentIsInitial = true
        var nextIsInitial = true
        func flush() {
            if current.count > 1 {
                result.append(Token(
                    original: current,
                    folded: current.folding(
                        options: [.caseInsensitive, .diacriticInsensitive],
                        locale: .current),
                    sentenceInitial: currentIsInitial))
            }
            current = ""
        }
        for character in value {
            if character.isLetter || character.isNumber {
                if current.isEmpty {
                    currentIsInitial = nextIsInitial
                    nextIsInitial = false
                }
                current.append(character)
            } else {
                flush()
                if character == "." || character == "!" || character == "?"
                    || character == "\n" {
                    nextIsInitial = true
                }
            }
        }
        flush()
        return result
    }

    private static func isIdentifier(_ term: String) -> Bool {
        term.contains { $0.isLetter } && term.contains { $0.isNumber }
    }

    private static func isSubject(_ term: String) -> Bool {
        if isIdentifier(term) { return true }
        guard term.count >= 3, !stopwords.contains(term),
              !closedClass.contains(term) else { return false }
        // Productive non-subject endings, with a floor each so short
        // nouns survive ("forest", "table", "king", "olive").
        let endings: [(suffix: String, minimum: Int)] = [
            ("ly", 5), ("ed", 5), ("ing", 6), ("est", 7), ("able", 7),
            ("ible", 7), ("ous", 6), ("ful", 7), ("less", 7), ("ive", 8),
        ]
        return !endings.contains { term.count >= $0.minimum && term.hasSuffix($0.suffix) }
    }

    private static func subjectSequence(_ tokens: [Token]) -> [String] {
        tokens.map(\.folded).filter { isSubject($0) }
    }

    private static func isProperOrIdentifier(_ token: Token) -> Bool {
        guard isSubject(token.folded) else { return false }
        if isIdentifier(token.folded) { return true }
        let characters = Array(token.original)
        guard let first = characters.first else { return false }
        if characters.dropFirst().contains(where: { $0.isUppercase }) { return true }
        return !token.sentenceInitial && first.isUppercase
    }

    /// Adjacent subject pairs, in order. Both terms must carry some
    /// weight, and a pair of -s forms ("walks talks", "plants
    /// tomatoes") is as likely two third-person verbs as a subject,
    /// so it needs the three-term rule instead.
    private static func subjectPhrases(_ sequence: [String]) -> Set<String> {
        var phrases: Set<String> = []
        guard sequence.count >= 2 else { return phrases }
        for index in 0..<(sequence.count - 1) {
            let first = sequence[index]
            let second = sequence[index + 1]
            guard first != second, first.count >= 4, second.count >= 4,
                  !(first.hasSuffix("s") && second.hasSuffix("s")) else { continue }
            phrases.insert(first + "\u{1}" + second)
        }
        return phrases
    }

    private static func promptedMatch(
        querySubjects: [String], memory: String
    ) -> Set<String>? {
        let memoryTokens = tokens(memory)
        let memorySubjects = subjectSequence(memoryTokens)
        let overlap = Set(querySubjects).intersection(memorySubjects)
        guard !overlap.isEmpty else { return nil }
        let proper = Set(memoryTokens.filter { isProperOrIdentifier($0) }.map(\.folded))
        if !overlap.isDisjoint(with: proper) { return overlap }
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
