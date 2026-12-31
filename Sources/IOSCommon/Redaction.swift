import Foundation

/// Takes out of a line what a log must not hold: anything shaped like a secret, the query and
/// fragment of an address, and email and IP addresses.
///
/// The patterns are those of `redact` in `@kaperkunde/kaido`, but stricter: a log can do without a
/// harmless word after "token:", and a person cannot check each line. What is no more than a word,
/// such as a password with nothing in front that says so, cannot be recognised.
enum Redaction {
  /// Longer lines are cut to this before they are read.
  static let maxLength = 8_000

  private struct Rule {
    let pattern: NSRegularExpression
    let template: String

    init(_ pattern: String, _ template: String) {
      // The patterns are fixed, and the tests use each.
      self.pattern = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
      self.template = template
    }
  }

  private static let secretName = """
    [\\w-]{0,40}(?:passw(?:or)?d|passphrase|passcode|pwd|secret|token|credential|session[ _-]?id\
    |(?:api|access|private|signing|encryption|client|auth)[ _-]?key)[\\w-]{0,20}
    """
  /// Between a name and its value, also in JSON inside a string and in a printed dictionary.
  private static let isSetTo = #"(?:[\\"')\]]{0,4}\s{0,3}[:=]>?\s{0,3}|\s{1,3}is:?\s{1,3})"#
  /// A value in quotes can have spaces. One whose end was cut off counts too.
  private static let value = #"(?:\\"(?:(?!\\").)*+|(?:Optional\()?"(?:[^"\\]|\\.)*+|'[^']*+|[^\s"',;&]+)"#
  private static let uuid = #"[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}(?![\w-])"#

  /// None may read the same run of characters again from each place in it: a line is cleaned where
  /// it is written, which can be the main thread.
  private static let rules = [
    Rule(#"-----BEGIN [A-Z ]{0,40}PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]{0,40}PRIVATE KEY-----|$(?![\s\S]))"#, "[secret]"),
    // Whole headers: a cookie has many values.
    Rule(#"(\b(?:[\w-]{0,20}authorization|(?:set-)?cookie)"# + isSetTo + #")[^\r\n]+"#, "$1[secret]"),
    Rule(#"(\b[a-z][a-z\d+.-]{0,20}://[^\s?#"'<>:]*+(?::(?!//)[^\s?#"'<>:]*+)*+)([?#])[^\s"'<>)\]]+"#, "$1$2[removed]"),
    Rule(#"\?[\w.%~+\[\]-]{1,200}=[^\s"'<>)]*"#, "?[removed]"),
    Rule(#"(\b[a-z][a-z\d+.-]{0,20}://)[^\s/@"'<>]{1,500}@"#, "$1[secret]@"),
    Rule(#"\beyJ[\w-]{5,}\.[\w-]{5,}(?:\.[\w-]*)*"#, "[secret]"),
    Rule(#"\b(Bearer|Basic)\s+(?:[\w.~+/=-]{20,}|(?=[a-z.~+/=_-]{0,20}\d)[\w.~+/=-]{8,})"#, "$1 [secret]"),
    Rule(#"\b(?:sk|pk|rk|tk|kd|whsec|gh[pousr]|github_pat|glpat|xox[a-z]|npm|hf)[_-](?=[a-z_-]{0,64}\d)[\w-]{12,}"#, "[secret]"),
    Rule(#"\b(?:(?:AKIA|ASIA)[A-Z\d]{16}|AIza[\w-]{30,})"#, "[secret]"),
    Rule("(?<![\\w-])(" + secretName + isSetTo + ")" + value, "$1[secret]"),
    // Anything else long and mixed, such as a key in hex or base64. A UUID is mostly a harmless id.
    Rule(#"(?<![\w-])(?!"# + uuid + #")(?=[a-z_-]*\d)(?=[\d_-]*[a-z])[\w-]{32,}"#, "[secret]"),
    Rule(#"(?<![a-z\d+/])(?:[a-z\d+/]{20,}={1,2}(?![\w"'])|(?=[a-z\d/]*\+)[a-z\d+/]{40,})"#, "[secret]"),
    Rule(#"(?<![\p{L}\p{N}._%+'-])[\p{L}\p{N}._%+'-]+(?:@|%40)[\p{L}\p{N}-]{1,63}(?:\.[\p{L}\p{N}-]{1,63}){0,8}\.\p{L}{2,63}"#, "[address]"),
    Rule(#"(?<![\w.])\d{1,3}(?:\.\d{1,3}){3}(?!\w|\.\d)"#, "[address]"),
  ]

  static func clean(_ line: String) -> String {
    let (whole, wasCut) = cut(line)
    var text = String(String.UnicodeScalarView(whole.unicodeScalars.filter {
      $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control
    }))
    for rule in rules {
      text = rule.pattern.stringByReplacingMatches(
        in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.template)
    }
    return wasCut ? text + " [cut]" : text
  }

  /// Cuts before a word, as half a secret may no longer look like one.
  private static func cut(_ line: String) -> (Substring, Bool) {
    guard line.utf16.count > maxLength else { return (line[...], false) }
    let end = line.utf16.index(line.startIndex, offsetBy: maxLength)
    let kept = line[..<end]
    return (kept[..<(kept.lastIndex(where: \.isWhitespace) ?? kept.startIndex)], true)
  }
}
