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
        // Ask first needs the whole message to be nothing but an
        // optional greeting and explicit interrogative recalls,
        // each ending exactly at its own specific subject phrase
        // (see authorizedRecallPhrases). Intent and subject are
        // never computed over the whole query and combined
        // afterwards, and any other sentence, clause, quote or
        // trailing word refuses the message whole, so nothing
        // beside a recall question can borrow its intent or
        // qualify it away.
        // Without one -- an ordinary question, a statement, an
        // instruction to store or to act -- ask-first surfaces
        // nothing at all, however exact the wording it happens to
        // share with a memory, pinned memories included.
        let promptedPhrases = door == .promptedOnly
            ? Self.authorizedRecallPhrases(query) : []
        if door == .promptedOnly {
            guard !promptedPhrases.isEmpty else { return [] }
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
    /// 1. The whole message, and nothing but the whole message:
    ///    an optional greeting, then one or more unquoted recall
    ///    questions and no other content of any kind. The grammar
    ///    is deliberately tiny and every character is read, never
    ///    discarded. A greeting is greeting words only, standing
    ///    as its own sentence before the questions or as a prefix
    ///    (past at most one comma) inside one. Every remaining
    ///    sentence must end in a question mark, open -- past that
    ///    greeting -- with one of the closed interrogative markers
    ///    below ("do you remember", "can you recall", "what did I
    ///    tell you about", "did I mention", the Romanian
    ///    equivalents), and end exactly at that marker's immediate
    ///    object: the next two tokens, past an optional
    ///    "about"/"despre" and one determiner, with no token,
    ///    clause or punctuation beyond them but the question mark
    ///    itself. Anything else anywhere refuses the WHOLE
    ///    message, never just its own sentence, because a recall
    ///    question is not self-authenticating beside wording that
    ///    says it is not this person asking for that memory now:
    ///    another sentence before, between or after the questions
    ///    (a retraction, a prohibition, a planning request, an
    ///    ordinary question, a benign remark -- the structure
    ///    refuses them on the same terms, so no list of retraction
    ///    or prohibition words is needed and none could be
    ///    complete), a trailing relative or coordinated clause, an
    ///    alternative after "or", one trailing word, a second
    ///    phrase typed straight after the object, or a question in
    ///    the same message that is not itself exactly this shape.
    ///    Quoting refuses it too, in every form: a straight or
    ///    curly single quote at a token boundary (the ordinary
    ///    British and iOS-autocorrected quotation, told apart from
    ///    a token-internal apostrophe, which stands between two
    ///    letters or digits), double and curly double quotes,
    ///    guillemets, low-high quotes, corner brackets, backticks
    ///    and primes -- and, since the grammar admits no
    ///    punctuation beyond its own, every other delimiter,
    ///    bracket, colon, semicolon, dash, slash, bullet or emoji
    ///    with them, listed or not. A full stop is admitted only
    ///    as the terminator of a greeting-only sentence, so no
    ///    abbreviation, initial or decimal can manufacture a fresh
    ///    sentence for an example question to stand at the start
    ///    of: "e.g. do you remember ..." holds sentences that are
    ///    neither greetings nor recall questions, and the message
    ///    is refused whole without enumerating abbreviations.
    ///    An unterminated tail, an empty sentence, a doubled
    ///    question mark and a stray comma are refused the same
    ///    way. Negation inside a question -- not, never, nothing,
    ///    without, a contraction's "t", Romanian nu or niciodata
    ///    -- still refuses the message, though the exact shape
    ///    already leaves it nowhere to stand but the object. The
    ///    shapes that ordinarily mean "store this" are not markers
    ///    at all, question mark or not: clause-initial or bare
    ///    "remember ...", "please/can/will you remember ...",
    ///    "keep this in your memory", "from your memory",
    ///    memorise, note, save and their kin, and neither are
    ///    imperatives ("remind me about ..."), an ordinary
    ///    question, the person remembering something themselves,
    ///    or a reminder to act. Recall is asked for alone, in a
    ///    question, or not at all.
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
    /// ask-first now answers only a message that is nothing but an
    /// optional greeting and question-marked interrogative recalls,
    /// each ending exactly at its immediate object, worded
    /// adjacently in both the question and the memory. A recall
    /// asked beside anything else -- a plan, a second topic, a
    /// thank-you, an emoji -- surfaces nothing, and neither does
    /// "what did I tell you about my sister", a subject raised in
    /// a different order, across a comma, with any word at all in
    /// between or after it, behind an adjective or a "how"/"when",
    /// as the second thing a sentence asks about, or without a
    /// question mark. Digit tokens, plurals and other final -s,
    /// and nouns that wear a verb, adjective or degree ending
    /// ("sister", "mother", "therapy", "city", "forest", "family",
    /// "building") count for nothing here. Multi-intent messages
    /// do not keep working under ask-first, deliberately: the
    /// alternative is deciding that a retraction in the same
    /// message may still put the memory in the prompt. What remains
    /// is the person explicitly asking about a specific subject,
    /// and about nothing else, in words the memory itself uses
    /// side by side. The allowed door and Specialist casebooks are
    /// untouched, and pinned memories get exactly these terms and
    /// no others.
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

    /// The recall verbs, never a subject term themselves: asking
    /// to recall is not the thing asked about.
    private static let recallVerbs: Set<String> = [
        "remember", "recall", "recollect",
    ]

    /// The closed interrogative markers, in either language, as
    /// consecutive original tokens opening a clause. Every one is
    /// a question about a memory that already exists. Deliberately
    /// absent, because they ordinarily mean "store this" or are
    /// not questions at all: bare or clause-initial "remember",
    /// "please/can/could/will you remember" ("can you remember my
    /// schedule starts at midnight?" is an instruction to
    /// memorise, where "can you recall" can only retrieve), the
    /// bare meta phrases "in/from your memory" and "din memoria
    /// ta", and the imperatives "remind me ..." and
    /// "aminteste-mi ...". No open vocabulary is listed here: a
    /// way of asking that is not one of these simply does not open
    /// ask-first.
    private static let recallMarkers: [[String]] = [
        ["do", "you", "remember", "what", "i", "told", "you", "about"],
        ["do", "you", "remember", "what", "i", "said", "about"],
        ["what", "did", "i", "tell", "you", "about"],
        ["what", "have", "i", "told", "you", "about"],
        ["do", "you", "remember", "anything", "about"],
        ["do", "you", "recall", "anything", "about"],
        ["what", "do", "you", "remember", "about"],
        ["what", "do", "you", "recall", "about"],
        ["what", "did", "i", "mention", "about"],
        ["what", "did", "i", "say", "about"],
        ["what", "have", "i", "said", "about"],
        ["did", "i", "tell", "you", "about"],
        ["have", "i", "told", "you", "about"],
        ["do", "you", "still", "remember"],
        ["do", "you", "still", "recall"],
        ["do", "you", "still", "recollect"],
        ["do", "you", "remember"], ["do", "you", "recall"],
        ["do", "you", "recollect"], ["can", "you", "recall"],
        ["could", "you", "recall"], ["can", "you", "recollect"],
        ["could", "you", "recollect"], ["did", "i", "mention"],
        ["have", "i", "mentioned"],
        ["ce", "ti", "am", "spus", "despre"],
        ["ce", "ti", "am", "zis", "despre"],
        ["ce", "iti", "amintesti", "despre"],
        ["ce", "ai", "retinut", "despre"],
        ["ai", "retinut", "despre"], ["ti", "am", "mentionat"],
        ["iti", "amintesti"], ["ti", "amintesti"],
    ]

    /// Negation, closed class in either language, including what
    /// the tokenizer makes of contractions: "don't" and "can't"
    /// leave a lone "t", Romanian "n-ai" a lone "n". One of these
    /// anywhere in a question refuses the whole message.
    private static let negations: Set<String> = [
        "not", "no", "nope", "nah", "never", "neither", "nor",
        "none", "nothing", "nobody", "nowhere", "cannot", "cant",
        "wont", "dont", "isnt", "arent", "wasnt", "werent",
        "hasnt", "havent", "hadnt", "wouldnt", "couldnt",
        "shouldnt", "mustnt", "didnt", "doesnt", "aint", "t",
        "without", "forget",
        "nu", "n", "nici", "niciodata", "nimic", "nimeni",
        "nicaieri", "fara", "uita",
    ]

    /// What may stand before the marker: a greeting or a discourse
    /// word, nothing with content of its own. Any other word first
    /// -- "she asked", "if I ask", "make a schedule and" -- and
    /// the sentence is not this person opening a recall question.
    /// These are also the only words a greeting sentence may hold.
    private static let greetingWords: Set<String> = [
        "hi", "hey", "hello", "please", "so", "well", "ok", "okay",
        "and", "moliboo", "salut", "buna", "deci", "si",
    ]

    /// The one determiner that may stand between a marker and its
    /// object ("the Porto build", "my sleep schedule").
    private static let objectDeterminers: Set<String> = [
        "the", "a", "an", "my", "our", "this", "that",
        "o", "un", "acea", "acel", "aceasta", "acesta",
    ]

    private struct QuerySentence {
        let tokens: [String]
        let terminator: Character
        /// Tokens before the sentence's one comma, when it has one.
        let commaIndex: Int?
    }

    /// Quote delimiters that are never an apostrophe: double and
    /// curly double quotes, low-high quotes, guillemets single and
    /// double, corner and angle brackets, backticks, primes, and
    /// the modifier letters that wear a quote's shape (which the
    /// letter test below would otherwise admit into a token). The
    /// straight and curly single quotes are handled where they
    /// stand, because between two letters or digits they are an
    /// apostrophe and at a token boundary they are quoting. This
    /// set only names the quoting forms; it is not what keeps the
    /// door closed, since the parser admits no punctuation beyond
    /// the grammar's own and refuses an unlisted delimiter on
    /// exactly the same terms.
    private static let quoteDelimiters: Set<Character> = [
        "\"", "`", "\u{00B4}", "\u{2018}", "\u{201A}", "\u{201B}",
        "\u{201C}", "\u{201D}", "\u{201E}", "\u{201F}", "\u{00AB}",
        "\u{00BB}", "\u{2039}", "\u{203A}", "\u{2032}", "\u{2033}",
        "\u{2034}", "\u{FF02}", "\u{FF07}", "\u{300C}", "\u{300D}",
        "\u{300E}", "\u{300F}", "\u{3008}", "\u{3009}", "\u{300A}",
        "\u{300B}", "\u{FE41}", "\u{FE42}", "\u{FE43}", "\u{FE44}",
        "\u{FE47}", "\u{FE48}", "\u{02BC}", "\u{02BB}", "\u{02B9}",
        "\u{02BA}", "\u{02C8}", "\u{02CA}", "\u{02CB}",
    ]

    /// The query as sentences of folded tokens, or nil when any
    /// character stands outside the tiny grammar ask-first admits:
    /// letters and digits, whitespace, a hyphen or apostrophe
    /// between two of them ("ti-am", a contraction), at most one
    /// comma in a sentence and never at either end of it, and a
    /// sentence terminator -- a question mark, a full stop or an
    /// exclamation mark -- closing a sentence that holds tokens.
    /// A quote delimiter anywhere, a single quote at a token
    /// boundary, any other punctuation or symbol, an empty
    /// sentence (a doubled terminator, an ellipsis) and an
    /// unterminated tail each refuse the whole message here,
    /// before any sentence is looked at, so punctuation can never
    /// be discarded into a shape the person did not write.
    private static func querySentences(_ value: String) -> [QuerySentence]? {
        let characters = Array(value.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: .current))
        var sentences: [QuerySentence] = []
        var tokens: [String] = []
        var token = ""
        var commaIndex: Int?
        func endToken() {
            if !token.isEmpty { tokens.append(token); token = "" }
        }
        for (index, character) in characters.enumerated() {
            if quoteDelimiters.contains(character) {
                return nil
            } else if character.isLetter || character.isNumber {
                token.append(character)
            } else if character.isWhitespace {
                endToken()
            } else if character == "-" || character == "'"
                        || character == "\u{2019}" {
                // Token-internal or nothing: a hyphen or apostrophe
                // stands between two letters or digits, as in
                // "ti-am" or a contraction. At a boundary a single
                // quote is quoting and a hyphen is a dash, a bullet
                // or a clause, and either refuses the message.
                guard !token.isEmpty, index + 1 < characters.count,
                      characters[index + 1].isLetter
                        || characters[index + 1].isNumber,
                      !quoteDelimiters.contains(characters[index + 1])
                else { return nil }
                endToken()
            } else if character == "," {
                endToken()
                guard commaIndex == nil, !tokens.isEmpty else { return nil }
                commaIndex = tokens.count
            } else if character == "?" || character == "\u{FF1F}"
                        || character == "." || character == "!" {
                endToken()
                // A terminator closes a sentence that holds tokens,
                // and never straight after its comma: no empty
                // sentence for a doubled mark or an ellipsis to
                // hide in.
                guard !tokens.isEmpty, commaIndex != tokens.count
                else { return nil }
                sentences.append(QuerySentence(
                    tokens: tokens, terminator: character,
                    commaIndex: commaIndex))
                tokens = []
                commaIndex = nil
            } else {
                return nil
            }
        }
        endToken()
        // Nothing unterminated may trail the last sentence.
        guard tokens.isEmpty, commaIndex == nil else { return nil }
        return sentences
    }

    /// The only subject phrases ask-first may ever match, and only
    /// when the whole message is exactly the shape above: greeting
    /// sentences first, then recall questions and nothing else.
    /// Every refusal here refuses the whole message, never one
    /// sentence of it -- a valid recall question beside a
    /// retraction, a prohibition, a plan, an ordinary question or
    /// a recall question with anything beyond its object
    /// authorises nothing at all, whichever order they stand in,
    /// so there is no sentence for another sentence's intent to
    /// borrow and no wording after an object to ignore. Two recall
    /// questions in one message each authorise their own object,
    /// because two recall questions are still nothing but recall
    /// questions.
    private static func authorizedRecallPhrases(_ query: String) -> Set<String> {
        guard let sentences = querySentences(query), !sentences.isEmpty
        else { return [] }
        var index = 0
        // The greeting, and only before the questions: sentences
        // of greeting words alone, closed by a full stop or an
        // exclamation mark. A full stop is admitted nowhere else,
        // so an abbreviation, an initial or a decimal can
        // manufacture no sentence a question could open: what it
        // leaves behind is neither a greeting nor a recall
        // question, and the message is refused whole below.
        while index < sentences.count,
              sentences[index].terminator == "."
                || sentences[index].terminator == "!",
              sentences[index].tokens.allSatisfy({ greetingWords.contains($0) }) {
            index += 1
        }
        guard index < sentences.count else { return [] }
        var phrases: Set<String> = []
        let markers = recallMarkers.sorted { $0.count > $1.count }
        for sentence in sentences[index...] {
            guard sentence.terminator == "?"
                    || sentence.terminator == "\u{FF1F}" else { return [] }
            // Negation refuses the message whole. The exact shape
            // leaves it nowhere to stand but the object, and it is
            // refused there on the same terms.
            guard !sentence.tokens.contains(where: { negations.contains($0) })
            else { return [] }
            var tokens = sentence.tokens
            if let comma = sentence.commaIndex {
                // The one comma a question may hold stands after
                // its greeting and nowhere else: a comma after the
                // marker is a trailing clause, whatever it says.
                guard tokens[..<comma].allSatisfy({ greetingWords.contains($0) })
                else { return [] }
                tokens = Array(tokens[comma...])
            }
            while let first = tokens.first, greetingWords.contains(first) {
                tokens.removeFirst()
            }
            // Anchored, longest first: the marker opens what is
            // left or there is no marker, and "do you remember
            // anything about" is never read as "do you remember"
            // with an object called anything.
            guard let marker = markers.first(where: { tokens.starts(with: $0) })
            else { return [] }
            var object = marker.count
            if object < tokens.count,
               tokens[object] == "about" || tokens[object] == "despre" {
                object += 1
            }
            if object < tokens.count,
               objectDeterminers.contains(tokens[object]) {
                object += 1
            }
            // The immediate object, exactly, and the end of the
            // sentence: two subject tokens and then the question
            // mark. One token more -- a relative clause, a
            // coordination, an alternative, a prohibition in any
            // wording, a lone "please" -- and this is not a message
            // that consists solely of recall questions.
            guard object + 2 == tokens.count else { return [] }
            let first = tokens[object]
            let second = tokens[object + 1]
            guard first != second, first.count >= 4, second.count >= 4,
                  isSubject(first), isSubject(second) else { return [] }
            phrases.insert(first + "\u{1}" + second)
        }
        return phrases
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
