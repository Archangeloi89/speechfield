import Accelerate
import CoreML
import Foundation

/// Keeps out the writing systems of languages the user did not choose. Naming a language is only a hint for the speech
/// models: told "German", they still write Japanese. So the pieces of text they may pick are limited themselves.
/// Latin letters are always allowed, for names and foreign words.
struct Scripts: Hashable, Sendable {
    enum Script: Hashable, Sendable { case latin, vietnamese, greek, arabic, kana, han, hangul, other }
    let allowed: Set<Script>
    /// The chosen languages that write with Latin letters.
    let named: [String]

    /// Nil: any language, nothing is kept out.
    init?(languages: Set<String>) {
        guard !languages.isEmpty else { return nil }
        var a: Set<Script> = [.latin]
        for l in languages {
            switch l {
            case "vi": a.insert(.vietnamese)
            case "el": a.insert(.greek)
            case "ar": a.insert(.arabic)
            case "ja": a.formUnion([.kana, .han])
            case "zh": a.insert(.han)
            case "ko": a.insert(.hangul)
            default: break
            }
        }
        allowed = a; named = languages.filter { !["el", "ar", "ja", "zh", "ko"].contains($0) }.sorted()
    }

    /// Nil for digits, punctuation, symbols and whatever else every language uses.
    static func script(_ u: Unicode.Scalar) -> Script? {
        switch u.value {
        case 0x110, 0x111, 0x1A0, 0x1A1, 0x1AF, 0x1B0, 0x1EA0...0x1EF9: return .vietnamese
        case 0x370...0x3FF, 0x1F00...0x1FFF: return .greek
        case 0x600...0x6FF, 0x750...0x77F, 0x8A0...0x8FF, 0xFB50...0xFDFF, 0xFE70...0xFEFC: return .arabic
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: return .kana
        // With the full stops and brackets that only these languages use.
        case 0x2E80...0x303F, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFF65, 0x20000...0x3FFFF: return .han
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7FF: return .hangul
        default: break
        }
        guard u.properties.isAlphabetic else { return nil }
        return u.value < 0x250 || (0x1E00...0x1EFF).contains(u.value) ? .latin : u.value < 0x370 ? nil : .other
    }

    private var isEastAsian: Bool { !allowed.isDisjoint(with: [.kana, .han, .hangul]) }
    func allows(_ piece: String) -> Bool {
        if piece.hasPrefix("<|") { return true }
        // Rare letters are put together from single bytes. The first one tells the writing system.
        if piece.count == 6, piece.hasPrefix("<0x"), let b = UInt8(piece.dropFirst(3).prefix(2), radix: 16) {
            switch b {
            case 0xCD...0xCF: return allowed.contains(.greek)
            case 0xD0...0xD7, 0xE0: return false
            case 0xD8...0xDF: return allowed.contains(.arabic)
            case 0xE3...0xED: return isEastAsian
            default: return true
            }
        }
        return piece.unicodeScalars.allSatisfy { u in
            guard let s = Self.script(u) else { return true }
            return allowed.contains(s) || s == .han && !(0x3400...0x9FFF).contains(u.value) && isEastAsian
        }
    }
    /// How far the likeliest allowed piece may trail a blocked one. Unclear sounds are close: "はい" and "Hi".
    /// Speech that really is in another writing system is far off, and forcing it would only produce nonsense.
    static let gap: Float = 4

    /// Reads with this limit. `read` gets a language to name and whether the limit holds, and returns nil when the speech
    /// is in another writing system. Only then is it read again: something short with each of up to three chosen
    /// languages named, which often finds the right words, and otherwise freely, without the foreign characters.
    func read(_ audio: [Float], language: String?, isolation: isolated (any Actor)? = #isolation, _ read: (String?, Bool) async throws -> String?) async throws -> String {
        if let t = try await read(language, true) { return t }
        if language == nil, audio.count < 16000 * 6 {
            for l in named.prefix(3) { if let t = try await read(l, true), !t.isEmpty { return t } }
        }
        return strip(try await read(language, false) ?? "")
    }

    /// Takes the foreign characters out; everything around them stays.
    func strip(_ text: String) -> String {
        // A Vietnamese word shares most of its letters with ours, so it goes as a whole instead of leaving scraps.
        let text = allowed.contains(.vietnamese) ? text : text.split(separator: " ").filter { !$0.unicodeScalars.contains { Self.script($0) == .vietnamese } }.joined(separator: " ")
        let kept = String(String.UnicodeScalarView(text.unicodeScalars.map { allows(String($0)) ? $0 : " " }))
        let words = kept.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }
        // A number that stood in a foreign sentence says nothing by itself.
        return kept != text && !kept.contains { $0.isLetter } ? "" : words.joined(separator: " ")
    }
    /// The numbers of all pieces the models may not pick, in ascending order. Both models share one vocabulary.
    func blocked(in vocabulary: [Int: String]) -> [Int32] {
        vocabulary.filter { !allows($0.value) }.map { Int32($0.key) }.sorted()
    }
}

/// The Neural Engine model's decoder. When its likeliest piece is blocked, the likeliest allowed one takes its place.
final class LimitedDecoder: MLModel, @unchecked Sendable {
    private let inner: MLModel, blocked: [Int32], isBlocked: [Bool]
    init(_ inner: MLModel, blocked: [Int32]) {
        self.inner = inner; self.blocked = blocked
        var b = [Bool](repeating: false, count: Int(blocked.last ?? -1) + 1)
        for i in blocked { b[Int(i)] = true }
        isBlocked = b
        super.init()
    }
    /// The speech really is in another writing system.
    struct OtherScript: Error {}
    override var modelDescription: MLModelDescription { inner.modelDescription }
    override var configuration: MLModelConfiguration { inner.configuration }
    override func prediction(from input: any MLFeatureProvider) throws -> any MLFeatureProvider { try limit(try inner.prediction(from: input)) }
    override func prediction(from input: any MLFeatureProvider, options: MLPredictionOptions) throws -> any MLFeatureProvider {
        try limit(try inner.prediction(from: input, options: options))
    }

    private func limit(_ out: any MLFeatureProvider) throws -> any MLFeatureProvider {
        guard let l = out.featureValue(for: "logits")?.multiArrayValue, l.dataType == .float32 || l.dataType == .float16 else { return out }
        func best(_ p: UnsafePointer<Float>, _ n: Int) -> Int { var v: Float = 0, i: vDSP_Length = 0; vDSP_maxvi(p, 1, &v, &i, vDSP_Length(n)); return Int(i) }
        func needed(_ i: Int) -> Bool { i < isBlocked.count && isBlocked[i] }
        if l.dataType == .float32, !needed(best(l.dataPointer.assumingMemoryBound(to: Float.self), l.count)) { return out }
        guard let copy = try? MLMultiArray(shape: l.shape, dataType: .float32) else { return out }
        let p = copy.dataPointer.assumingMemoryBound(to: Float.self)
        if l.dataType == .float32 { memcpy(p, l.dataPointer, l.count * 4) } else {
            let q = l.dataPointer.assumingMemoryBound(to: Float16.self)
            for i in 0..<l.count { p[i] = Float(q[i]) }
            if !needed(best(p, l.count)) { return out }
        }
        let top = p[best(p, l.count)]
        for i in blocked where Int(i) < l.count { p[Int(i)] = -1e9 }
        let next = p[best(p, l.count)]
        if top - next > Scripts.gap { throw OtherScript() }
        return Changed(out, copy)
    }
    private final class Changed: NSObject, MLFeatureProvider {
        let out: any MLFeatureProvider, logits: MLFeatureValue
        init(_ out: any MLFeatureProvider, _ l: MLMultiArray) { self.out = out; logits = MLFeatureValue(multiArray: l) }
        var featureNames: Set<String> { out.featureNames }
        func featureValue(for name: String) -> MLFeatureValue? { name == "logits" ? logits : out.featureValue(for: name) }
    }
}
