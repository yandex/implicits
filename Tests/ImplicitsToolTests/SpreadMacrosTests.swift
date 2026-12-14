// Copyright 2026 Yandex LLC. All rights reserved.

import ImplicitsMacros
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

struct SpreadMacrosTests {
  @Test func `spreadable generates writes for given and nested fields`() {
    expand(
      """
      @Spreadable @MainActor
      public final class Graph {
        @Given(\\.flag) public let flag: Bool
        @Given public let features: Features
        @Spread let nested: Nested
        let ignored: Int
      }
      """,
      """
      @MainActor
      public final class Graph {
        public let flag: Bool
        public let features: Features
        let nested: Nested
        let ignored: Int
      }

      extension Graph: @MainActor _ImplicitSpreadable {
        public func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
          writer.give(self.flag, \\.flag)
          writer.give(self.features)
          writer.spread(self.nested)
        }
      }
      """
    )
  }

  @Test func `given on a lazy property is an error`() {
    expandFails(
      "@Spreadable struct S { @Given lazy var x: Int = 1 }",
      "'@Given' cannot be applied to a 'lazy' property: spread would initialize it at the spread site"
    )
  }

  @Test func `given without key needs an explicit type`() {
    expandFails(
      "@Spreadable struct S { @Given var n = 1 }",
      "'@Given' without a key requires an explicit type: '@Given var n: T'"
    )
  }

  @Test func `markers outside a spreadable type are errors`() {
    expandFails(
      "struct S { @Given var n: Int }",
      "'@Given' works only inside a '@Spreadable' type"
    )
    expandFails(
      "final class Creator { @Spread var graph: Graph }",
      "'@Spread' on a property works only inside a '@Spreadable' type; to spread a value into the scope, use '@Spread' on a local variable"
    )
    expandFails(
      "extension S { @Given var n: Int { 1 } }",
      "'@Given' and '@Spread' are not supported in extensions; declare the field in the '@Spreadable' type"
    )
  }

  @Test func `generic fields need named keys`() {
    expandFails(
      "@Spreadable struct Box<T> { @Given var items: [T] }",
      "'@Given' on 'items' derives its key from a generic parameter; use a named key: '@Given(\\.key)'"
    )
    expandFails(
      "@Spreadable struct Box<T> { @Spread var inner: Inner<T> }",
      "'@Spread' on 'inner' has a generic parameter type; spread a concrete type"
    )
  }

  @Test func `spread member needs an explicit type`() {
    expandFails(
      "@Spreadable struct S { @Spread var inner = Inner() }",
      "'@Spread' on 'inner' requires an explicit type: '@Spread var inner: T'"
    )
  }

  @Test func `spread on a lazy property is an error`() {
    expandFails(
      "@Spreadable struct S { @Spread lazy var inner: Inner = Inner() }",
      "'@Spread' cannot be applied to a 'lazy' property: spread would initialize it at the spread site"
    )
  }

  @Test func `available on a spread field is an error`() {
    expandFails(
      "@Spreadable struct S { @Given @available(macOS 99, *) var value: Int { 42 } }",
      "'@Given' on 'value' has '@available' that the generated spread method cannot guarantee"
    )
  }

  @Test func `typealias to a generic parameter is still generic`() {
    expandFails(
      "@Spreadable struct Box<T> { typealias Item = T; @Given var item: Item }",
      "'@Given' on 'item' derives its key from a generic parameter; use a named key: '@Given(\\.key)'"
    )
    expandFails(
      "@Spreadable struct Box<T> { typealias A = T; typealias B = A; @Spread var item: B }",
      "'@Spread' on 'item' has a generic parameter type; spread a concrete type"
    )
  }

  @Test func `empty spreadable is an error`() {
    expandFails(
      "@Spreadable struct S {}",
      "'@Spreadable' type 'S' has no '@Given' or '@Spread' fields"
    )
  }

  @Test func `conditional fields keep their conditions`() {
    expand(
      """
      @Spreadable
      struct G {
        #if os(iOS)
        @Given var a: Int
        #elseif os(macOS)
        @Given var b: Int
        #else
        @Given var c: Int
        #endif
      }
      """,
      """
      struct G {
        #if os(iOS)
        var a: Int
        #elseif os(macOS)
        var b: Int
        #else
        var c: Int
        #endif
      }

      extension G: _ImplicitSpreadable {
        func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
          #if os(iOS)
          writer.give(self.a)
          #elseif os(macOS)
          writer.give(self.b)
          #else
          writer.give(self.c)
          #endif
        }
      }
      """
    )
  }

  @Test func `given and spread on one field read it once`() {
    expand(
      """
      @Spreadable
      struct Parent {
        @Given @Spread var child: Child { Child() }
      }
      """,
      """
      struct Parent {
        var child: Child { Child() }
      }

      extension Parent: _ImplicitSpreadable {
        func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
          let _implicit_child = self.child
          writer.give(_implicit_child)
          writer.spread(_implicit_child)
        }
      }
      """
    )
  }

  @Test func `package type gets a package method`() {
    expand(
      """
      @Spreadable
      package struct Graph {
        @Given package var flag: Flag
      }
      """,
      """
      package struct Graph {
        package var flag: Flag
      }

      extension Graph: _ImplicitSpreadable {
        package func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
          writer.give(self.flag)
        }
      }
      """
    )
  }

  @Test func `type in a public extension gets a public method`() {
    expand(
      """
      public extension Outer {
        @Spreadable
        struct AppLevel {
          @Given var flag: Flag
        }
      }
      """,
      """
      public extension Outer {
        struct AppLevel {
          var flag: Flag
        }
      }

      extension Outer.AppLevel: _ImplicitSpreadable {
        public func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
          writer.give(self.flag)
        }
      }
      """
    )
  }

  @Test func `protocols and actors are not spreadable`() {
    let message =
      "'@Spreadable' applies to a struct, class or enum; protocols and actors are not supported"
    expandFails("@Spreadable protocol P {}", message)
    expandFails("@Spreadable actor A {}", message)
  }
}

private let spreadMacros: [String: MacroSpec] = [
  "Spreadable": MacroSpec(type: SpreadableMacro.self, conformances: ["_ImplicitSpreadable"]),
  "Given": MacroSpec(type: GivenMacro.self),
  "Spread": MacroSpec(type: SpreadMemberMacro.self),
]

private func expand(
  _ source: String, _ expanded: String,
  sourceLocation: Testing.SourceLocation = #_sourceLocation
) {
  SwiftSyntaxMacrosGenericTestSupport.assertMacroExpansion(
    source, expandedSource: expanded, macroSpecs: spreadMacros,
    failureHandler: {
      Issue.record(Comment(rawValue: $0.message), sourceLocation: sourceLocation)
    }
  )
}

/// Checks only that expansion reports exactly `message`.
private func expandFails(
  _ source: String, _ message: String,
  sourceLocation: Testing.SourceLocation = #_sourceLocation
) {
  var messages: [String] = []
  SwiftSyntaxMacrosGenericTestSupport.assertMacroExpansion(
    source, expandedSource: "", macroSpecs: spreadMacros,
    failureHandler: { messages.append($0.message) }
  )
  #expect(
    messages.contains { $0.contains(message) },
    "expected diagnostic: \(message)\ngot: \(messages)",
    sourceLocation: sourceLocation
  )
}
