// Copyright 2024 Yandex LLC. All rights reserved.

import ImplicitsTool
import Testing

private typealias TestAutomaton = Automaton<Character, Int>

struct AutomatonTests {
  @Test func exact() {
    var me = TestAutomaton()
    me.addPattern(.exact("a"), value: 1)
    me.addPattern(.exact("b"), value: 2)
    me.addPattern(.exact("c"), value: 3)

    me.check("a", expected: [1])
    me.check("b", expected: [2])
    me.check("c", expected: [3])
    me.check("d", expected: [])
  }

  @Test func sequence() {
    var me = TestAutomaton()
    me.addPattern(["a", "b", "c"], value: 1)
    me.addPattern(["a", "b"], value: 2)

    me.check("abc", expected: [1])
    me.check("ab", expected: [2])
    me.check("abcd", expected: [])
    me.check("a1b", expected: [])
  }

  @Test func optional() {
    var me = TestAutomaton()
    me.addPattern(["a", .optional("b"), "c"], value: 1)
    me.addPattern(["a", "c"], value: 2)
    me.addPattern([.optional("b"), "b"], value: 3)

    me.check("abc", expected: [1])
    me.check("ac", expected: [1, 2])
    me.check("a1c", expected: [])
    me.check("abcd", expected: [])
    me.check("b", expected: [3])
  }

  @Test func nested() {
    var me = TestAutomaton()
    // 1: a(bc)?d
    me.addPattern(["a", .optional(["b", "c"]), "d"], value: 1)
    // 2: a(bc)?de
    me.addPattern(["a", .optional(["b", "c"]), "d", "e"], value: 2)
    // 3: a(bc)?de?
    me.addPattern(["a", .optional(["b", "c"]), "d", .optional("e")], value: 3)

    me.check("abcd", expected: [1, 3])
    me.check("ad", expected: [1, 3])
    me.check("abcde", expected: [2, 3])
    me.check("ade", expected: [2, 3])
    me.check("abcdef", expected: [])
  }

  @Test func `many optionals doesnt cause exponential growth`() {
    let alphabet = "abcdefghijklmnopqrstuvwxyz"
    var me = TestAutomaton()
    me.addPattern(
      .sequence(alphabet.map { .optional($0) }),
      value: 1
    )
    me.addPattern(
      .sequence(Array(alphabet.reversed()).map { .optional($0) }),
      value: 2
    )

    me.check("", expected: [1, 2])
    me.check("a", expected: [1, 2])
    me.check("z", expected: [1, 2])
    me.check("ab", expected: [1])
    me.check("az", expected: [1])
    me.check(alphabet, expected: [1])
    me.check("ba", expected: [2])
    me.check("bad", expected: [])
    me.check("a" + alphabet, expected: [])
    // The start, a state for each first letter, and a state for each later letter in each order.
    #expect(me.stateCount == 1 + 26 + 25 + 25)
  }

  @Test func `zero or more`() {
    var me = TestAutomaton()
    me.addPattern([.zeroOrMore("a")], value: 1)
    me.addPattern(["b", .zeroOrMore("c"), "d"], value: 2)

    me.check("", expected: [1])
    me.check("a", expected: [1])
    me.check("aaaa", expected: [1])

    me.check("b", expected: [])
    me.check("bd", expected: [2])
    me.check("bcd", expected: [2])
    me.check("bccccd", expected: [2])
  }

  @Test func mixed() {
    var me = TestAutomaton()
    me.addPattern(["a", .zeroOrMore("b"), "c"], value: 1)
    me.addPattern(["a", .zeroOrMore("b"), "c", "d"], value: 2)
    me.addPattern(["a", .zeroOrMore("b"), "c", .optional("d")], value: 3)

    me.check("ac", expected: [1, 3])
    me.check("abbbbbbbc", expected: [1, 3])
    me.check("accccd", expected: [])
    me.check("abbbbbbbc", expected: [1, 3])
    me.check("abbbbbbbcd", expected: [2, 3])
    me.check("abbbd", expected: [])
  }

  @Test func `zero or more repeats only its own group`() {
    var me = TestAutomaton()
    let patterns: [(TestAutomaton.Pattern, Int)] = [("aa", 1), ("a*", 2), ("c?(de)*", 3)]
    me.addPatterns(patterns)

    me.check("aa", expected: [1, 2])
    me.check("aaa", expected: [2])
    me.check("cdede", expected: [3])
    me.check("ccde", expected: [])
    me.check("dec", expected: [])
    me.check("dee", expected: [])
  }

  @Test func `long pattern`() {
    let count = 100
    var me = TestAutomaton()
    me.addPattern(.sequence(Array(repeating: "ab?c*", count: count)), value: 1)

    me.check(String(repeating: "a", count: count), expected: [1])
    me.check(String(repeating: "abcc", count: count), expected: [1])
    me.check(String(repeating: "a", count: count - 1), expected: [])
    me.check(String(repeating: "a", count: count + 1), expected: [])
  }
}

extension TestAutomaton {
  func check(_ input: String, expected: [Int]) {
    #expect(Set(match(input)) == Set(expected))
  }
}

extension TestAutomaton.Pattern:
  ExpressibleByUnicodeScalarLiteral,
  ExpressibleByExtendedGraphemeClusterLiteral,
  ExpressibleByStringLiteral {
  /// `ab?(cd)*`: a letter matches itself, `?` and `*` apply to the letter or group before them.
  /// A string that is not written this way fails the test.
  public init(stringLiteral value: String) {
    var rest = value[...]
    self = Self.sequence(parsing: &rest, of: value, isGroup: false)
  }

  private static func sequence(
    parsing rest: inout Substring, of literal: String, isGroup: Bool
  ) -> Self {
    var items = [Self]()
    while let character = rest.popFirst() {
      switch character {
      case "?", "*":
        if let item = items.popLast() {
          items.append(character == "?" ? .optional(item) : .zeroOrMore(item))
        } else {
          Issue.record("Nothing before \(character) in pattern \(literal)")
        }
      case "(":
        items.append(sequence(parsing: &rest, of: literal, isGroup: true))
      case ")":
        if isGroup {
          return .sequence(items)
        }
        Issue.record("No ( for ) in pattern \(literal)")
      default:
        items.append(.exact(character))
      }
    }
    if isGroup {
      Issue.record("No ) for ( in pattern \(literal)")
    }
    return .sequence(items)
  }
}
