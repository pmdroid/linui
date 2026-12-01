import Foundation

/// Estimates a query's cost with Linear's published rule: a scalar field costs
/// 0.1, an object costs 1, and a connection multiplies everything under it by
/// its `first` / `last` argument (50 when absent). Nested connections multiply
/// together, which is stricter than a server that resets the multiplier.
///
/// Linear rejects single queries above `limit`. This parser understands the
/// subset of GraphQL LinUI writes: one operation, fields, arguments, aliases,
/// and nested selections. A field is a connection when its selection has
/// `nodes` or `edges`.
enum GraphQLComplexity {
    static let limit = 10000
    static let defaultPageSize = 50

    static func estimate(_ document: String, variables: [String: Int] = [:]) -> Int {
        var parser = SelectionParser(tokens: tokenize(document))
        let fields = parser.document()
        // Snap to tenths first so float noise (1.2000000000000002) does not round up.
        let total = (cost(of: fields, multiplier: 1, variables: variables) * 10).rounded() / 10
        return max(1, Int(total.rounded(.up)))
    }

    struct Field {
        var name: String
        var pageArgument: String?
        var children: [Field]?
    }

    private static func cost(of fields: [Field], multiplier: Double, variables: [String: Int]) -> Double {
        fields.reduce(0) { total, field in
            guard let children = field.children else {
                return total + 0.1 * multiplier
            }
            if field.name == "nodes" || field.name == "edges" || field.name == "node" {
                return total + cost(of: children, multiplier: multiplier, variables: variables)
            }
            if children.contains(where: { $0.name == "nodes" || $0.name == "edges" }) {
                let page = Double(pageSize(field.pageArgument, variables: variables))
                let scaled = multiplier * page
                return total + scaled + cost(of: children, multiplier: scaled, variables: variables)
            }
            return total + multiplier + cost(of: children, multiplier: multiplier, variables: variables)
        }
    }

    private static func pageSize(_ argument: String?, variables: [String: Int]) -> Int {
        guard let argument else {
            return defaultPageSize
        }
        if argument.hasPrefix("$") {
            return variables[String(argument.dropFirst())] ?? defaultPageSize
        }
        return Int(argument) ?? defaultPageSize
    }

    private static func tokenize(_ document: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inString = false
        var inComment = false
        func flush() {
            if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        for character in document {
            if inComment {
                inComment = !character.isNewline
                continue
            }
            if inString {
                inString = character != "\""
                continue
            }
            switch character {
            case "#":
                flush()
                inComment = true
            case "\"":
                flush()
                tokens.append("\"\"")
                inString = true
            case "{", "}", "(", ")", ":", "!", "[", "]", "=", "@":
                flush()
                tokens.append(String(character))
            case _ where character.isWhitespace || character == ",":
                flush()
            default:
                current.append(character)
            }
        }
        flush()
        return tokens
    }
}

private struct SelectionParser {
    var tokens: [String]
    var index = 0

    /// Skips the operation header and returns the top-level selection.
    mutating func document() -> [GraphQLComplexity.Field] {
        while index < tokens.count, tokens[index] != "{" {
            if tokens[index] == "(" {
                skipGroup()
            } else {
                index += 1
            }
        }
        guard index < tokens.count else {
            return []
        }
        index += 1
        return selectionSet()
    }

    /// Parses fields up to the matching `}`, which it consumes.
    private mutating func selectionSet() -> [GraphQLComplexity.Field] {
        var fields: [GraphQLComplexity.Field] = []
        while index < tokens.count, tokens[index] != "}" {
            var name = tokens[index]
            index += 1
            if peek == ":" {
                index += 1
                name = peek ?? name
                index += 1
            }
            var page: String?
            if peek == "(" {
                page = pageArgument()
            }
            var children: [GraphQLComplexity.Field]?
            if peek == "{" {
                index += 1
                children = selectionSet()
            }
            fields.append(GraphQLComplexity.Field(name: name, pageArgument: page, children: children))
        }
        index += 1
        return fields
    }

    /// Reads `first: N` or `last: N` from an argument list and consumes it.
    private mutating func pageArgument() -> String? {
        let start = index
        skipGroup()
        let arguments = Array(tokens[start ..< index])
        for key in ["first", "last"] {
            if let position = arguments.firstIndex(of: key), position + 2 < arguments.count,
               arguments[position + 1] == ":"
            {
                return arguments[position + 2]
            }
        }
        return nil
    }

    private mutating func skipGroup() {
        var depth = 0
        repeat {
            if tokens[index] == "(" {
                depth += 1
            } else if tokens[index] == ")" {
                depth -= 1
            }
            index += 1
        } while depth > 0 && index < tokens.count
    }

    private var peek: String? {
        index < tokens.count ? tokens[index] : nil
    }
}
