import SwiftUI

/// A vocabulary written by the user's own AI: the prompt to hand over, and reading what comes back.
@MainActor enum WordList {
    static func prompt() -> String {
        let chosen = UserDefaults.standard.stringArray(forKey: "languages") ?? []
        let spoken = chosen.isEmpty ? "" : " I dictate in " + chosen.map(Languages.name).sorted().joined(separator: " and ") + "."
        return """
        Please write a vocabulary for Speechfield, my dictation app on the Mac. It turns speech into text and often misspells names and special terms it doesn't know.\(spoken)

        Use what you know about me: our conversations, your memory, and the projects and files you can already open. If you know too little, first ask me about my work, the people I write to and the tools I use.

        Choose the words I am likely to say often and a speech recognizer is likely to get wrong:
        - names of people, companies, places and pets
        - products, apps and projects, above all my own, and names written as one word or in an unusual way
        - technical terms and abbreviations from my work and hobbies

        Leave out ordinary words, and anything secret such as passwords, addresses or numbers. Don't invent names. Up to 150 words, the most useful first.

        One word per line, written exactly as it should be spelled. If you can guess how it is misheard, add that after an equals sign, separated by commas:

        ```
        Speechfield = speech field, speech shield
        Omarchy = oh marchy, omarchi
        Siobhan
        ```

        Never list as misheard an ordinary word I could really mean. For Claude, don't write cloud: every cloud would turn into Claude. No numbering, no comments. The three lines above are only examples.

        If you can edit files on my Mac, add the words yourself, to this text file:
        \(Vocabulary.path)
        Read it first; if it is missing, create it. Put new words at the end, and add new misheard forms to the line of a word that is already there. Change nothing else: a line that begins with ~ was learned from my corrections, and one that begins with ! is a word I removed, so never add that one again. Speechfield reads the file each time I start to dictate\(Vocabulary.shared.isSynced ? ", and iCloud Drive brings it to my other Macs" : ""). Then tell me briefly what you added.

        If you can't, answer with the list in one code block. I will paste it into Speechfield.
        """
    }

    /// Takes the word list out of an answer. Leaves out everything that would do harm: ordinary words, and misheard forms the user may really mean.
    static func read(_ answer: String, into v: Vocabulary) -> [Term] {
        // Longer than any honest list: something else was in the clipboard.
        guard answer.count < 60_000 else { return [] }
        let parts = answer.components(separatedBy: "```"), fenced = parts.count > 2
        let text = fenced ? stride(from: 1, to: parts.count, by: 2).map { i in
            // The first line of a block may name its language.
            parts[i].hasPrefix("\n") ? parts[i] : parts[i].drop { !$0.isNewline }.description
        }.joined(separator: "\n") : answer
        var out: [Term] = []
        let taken = Set(v.terms.flatMap { $0.heardAs + [$0.word] }.map { $0.lowercased() })
        for raw in text.split(whereSeparator: \.isNewline) {
            var l = raw.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
            l = l.replacingOccurrences(of: "^([-*•]|\\d+[.)])\\s+", with: "", options: .regularExpression)
            guard !l.isEmpty, !l.hasPrefix("#"), !l.hasPrefix("!"), !l.hasPrefix("~") else { continue }
            // Without a code block, sentences around the list are not words.
            if !fenced, !l.contains("="), l.split(separator: " ").count > 3 || ".:!?,".contains(l.last!) { continue }
            guard let t = Vocabulary.parse(l).first, t.word.count <= 50, t.word.contains(where: \.isLetter), t.word.split(separator: " ").count <= 4, !v.isRejected(t.word) else { continue }
            let known = v.terms.first { $0.word == t.word }
            var heard: [String] = []
            for h in t.heardAs where h.count <= 60 && h.lowercased() != t.word.lowercased() && !taken.contains(h.lowercased()) && !heard.contains(h)
                && !(h.split(separator: " ").count == 1 && (v.isOrdinary(h) || v.isOrdinary(h.lowercased()) || v.isOrdinary(h.capitalized))) { heard.append(h) }
            if known != nil, heard.isEmpty { continue }
            // An ordinary word on its own would only force its capital on every sentence.
            if heard.isEmpty, !t.word.contains(" "), v.isOrdinary(t.word.lowercased()) { continue }
            guard !out.contains(where: { $0.word == t.word }) else { continue }
            heard.removeAll { h in out.contains { ($0.heardAs + [$0.word]).contains { $0.caseInsensitiveCompare(h) == .orderedSame } } }
            out.append(Term(word: t.word, heardAs: heard))
            if out.count == 300 { break }
        }
        return out
    }
}

/// What the AI suggested, before anything is added.
struct WordListOffer: View {
    let terms: [Term], add: ([Term]) -> Void, cancel: () -> Void
    @State private var left: Set<String> = []

    var body: some View {
        let chosen = terms.filter { !left.contains($0.word) }
        VStack(spacing: 10) {
            List(terms) { t in
                Toggle(isOn: Binding { !left.contains(t.word) } set: { if $0 { left.remove(t.word) } else { left.insert(t.word) } }) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.word)
                        if !t.heardAs.isEmpty { Text("Heard as " + t.heardAs.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                    }.padding(.leading, 4)
                }.padding(.vertical, 2)
            }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("Untick what you don’t need.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel)
                Button("Add \(chosen.count) \(chosen.count == 1 ? "word" : "words")") { add(chosen) }.disabled(chosen.isEmpty)
            }
        }
    }
}
