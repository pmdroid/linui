// Swift port of InflectorKit's TTTStringInflector (Objective-C, macOS only), limited to the
// API apollo-ios-codegen's Pluralizer calls. Same rule order and regex options.
import Foundation

public final class StringInflector: NSObject, @unchecked Sendable {
    private struct Rule {
        let regex: NSRegularExpression
        let replacement: String
    }

    private var singularRules: [Rule] = []
    private var pluralRules: [Rule] = []
    private var uncountables: Set<String> = []
    private var irregularPluralsBySingular: [String: String] = [:]

    private static let options: NSRegularExpression.Options = [
        .anchorsMatchLines, .caseInsensitive, .useUnicodeWordBoundaries,
    ]

    override public init() {}

    public func singularize(_ string: String) -> String {
        if uncountables.contains(string) {
            return string
        }
        if let singular = irregularPluralsBySingular.first(where: { $0.value == string })?.key {
            return singular
        }
        return apply(singularRules, to: string)
    }

    public func pluralize(_ string: String) -> String {
        if uncountables.contains(string) {
            return string
        }
        if let plural = irregularPluralsBySingular[string] {
            return plural
        }
        return apply(pluralRules, to: string)
    }

    public func addSingularRule(_ rule: String, replacement: String) {
        uncountables.remove(rule)
        if let regex = try? NSRegularExpression(pattern: rule, options: Self.options) {
            singularRules.insert(Rule(regex: regex, replacement: replacement), at: 0)
        }
    }

    public func addPluralRule(_ rule: String, replacement: String) {
        uncountables.remove(rule)
        uncountables.remove(replacement)
        if let regex = try? NSRegularExpression(pattern: rule, options: Self.options) {
            pluralRules.insert(Rule(regex: regex, replacement: replacement), at: 0)
        }
    }

    public func addIrregular(singular: String, plural: String) {
        irregularPluralsBySingular[singular] = plural
        irregularPluralsBySingular[singular.capitalized] = plural.capitalized
    }

    public func addUncountable(_ word: String) {
        uncountables.insert(word)
    }

    private func apply(_ rules: [Rule], to string: String) -> String {
        let mutable = NSMutableString(string: string)
        for rule in rules {
            let count = rule.regex.replaceMatches(
                in: mutable,
                options: [],
                range: NSRange(location: 0, length: mutable.length),
                withTemplate: rule.replacement
            )
            if count > 0 {
                break
            }
        }
        return mutable as String
    }
}
