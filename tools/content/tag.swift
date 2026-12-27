import Foundation
import NaturalLanguage

// One batch per book. UTF-16 indices agree with NSString and the iOS importer.
let sentences = try JSONDecoder().decode(
  [String].self, from: FileHandle.standardInput.readDataToEndOfFile())
let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass])
var result = [[String: [String: String]]]()
for text in sentences {
  tagger.string = text
  var words = [String: [String: String]]()
  let range = text.startIndex..<text.endIndex
  tagger.setLanguage(.english, range: range)
  tagger.enumerateTags(
    in: range, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]
  ) { pos, r in
    let key = String(NSRange(r, in: text).location)
    var info = [String: String]()
    if let p = pos?.rawValue { info["pos"] = p.lowercased() }
    if let lemma = tagger.tag(at: r.lowerBound, unit: .word, scheme: .lemma).0?.rawValue {
      info["lemma"] = lemma.lowercased()
    }
    words[key] = info
    return true
  }
  result.append(words)
}
FileHandle.standardOutput.write(try JSONEncoder().encode(result))
