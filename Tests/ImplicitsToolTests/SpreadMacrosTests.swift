// Copyright 2026 Yandex LLC. All rights reserved.

import ImplicitsMacros
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

struct SpreadMacrosTests {
  @Test func `spreadable generates writes for given fields`() {
    expand(
      """
      @Spreadable @MainActor
      public final class Provider {
        @Given(\\.flag) public let flag: Bool
        @Given public let features: Features
        let ignored: Int
      }
      """,
      """
      @MainActor
      public final class Provider {
        public let flag: Bool
        public let features: Features
        let ignored: Int
      }

      extension Provider: @MainActor _ImplicitSpreadable {
        public func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
          writer.give(self.flag, \\.flag)
          writer.give(self.features)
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

  @Test func `given outside a spreadable type is an error`() {
    expandFails(
      "struct S { @Given var n: Int }",
      "'@Given' works only inside a '@Spreadable' type"
    )
    expandFails(
      "extension S { @Given var n: Int { 1 } }",
      "'@Given' is not supported in extensions; declare the field in the '@Spreadable' type"
    )
  }

  @Test func `generic fields need named keys`() {
    expandFails(
      "@Spreadable struct Box<T> { @Given var items: [T] }",
      "'@Given' on 'items' derives its key from a generic parameter; use a named key: '@Given(\\.key)'"
    )
  }

  @Test func `empty spreadable is an error`() {
    expandFails(
      "@Spreadable struct S {}",
      "'@Spreadable' type 'S' has no '@Given' fields"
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

  @Test func `package type gets a package method`() {
    expand(
      """
      @Spreadable
      package struct Provider {
        @Given package var flag: Flag
      }
      """,
      """
      package struct Provider {
        package var flag: Flag
      }

      extension Provider: _ImplicitSpreadable {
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
