// Copyright 2026 Yandex LLC. All rights reserved.

@testable import ImplicitsTool
import Testing

/// Spread cases that need compilation conditions, several modules, or types
/// the shared compilation target cannot hold, so they are analyzed from
/// source strings.
struct SpreadAnalysisTests {
  @Test func `local spread without a value is an error`() {
    let source = """
    import Implicits

    struct Flag {}

    @Spreadable
    struct Provider {
      @Given var flag: Flag = Flag()
    }

    private func entry() {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var provider: Provider
      @Implicit() var flag: Flag
    }
    """
    let messages = Set(
      analyzeSources(source, filename: "no_value.swift", modulename: "App").map(\.message)
    )
    #expect(messages == [
      "'@Spread' variable must have an initial value",
      "Unresolved requirement: Flag",
    ])
  }

  @Test func `markers under an unresolved if config are context mutations`() {
    let source = """
    import Implicits

    struct Flag {}
    struct Leaf {}

    @Spreadable
    struct Inner {
      @Given var leaf: Leaf { Leaf() }
    }

    @Spreadable
    struct Provider {
      @Given var always: Int { 1 }
    #if DEBUG
      @Given var flag: Flag { Flag() }
    #else
      @Spread var inner: Inner { Inner() }
    #endif
    }
    """
    let diagnostics = analyzeSources(
      source, filename: "if_config.swift", modulename: "App"
    ).map { "\($0.loc.line) \($0.severity.render()): \($0.message)" }
    #expect(diagnostics.sorted() == [
      "14 note: Unable to resolve condition",
      "14 note: Unable to resolve condition",
      "15 error: Cannot mutate implicit context inside '#if' block with unresolved condition",
      "17 error: Cannot mutate implicit context inside '#if' block with unresolved condition",
    ])
  }

  @Test func `markers under a resolved if config keep only the active clause`() {
    let source = """
    import Implicits

    struct Flag {}
    struct Other {}

    @Spreadable
    struct Provider {
    #if DEBUG
      @Given var flag: Flag { Flag() }
    #else
      @Given var other: Other { Other() }
    #endif
    }

    private func entry(value: Provider) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var provider = value
      @Implicit() var other: Other
    }
    """
    let debug = analyzeSources(
      source, filename: "if_config_debug.swift", modulename: "App",
      compilationConditions: .enabled(["DEBUG"])
    ).map(\.message)
    #expect(debug == ["Unresolved requirement: Other"])
    expectNoDiagnostics(analyzeSources(
      source, filename: "if_config_release.swift", modulename: "App",
      compilationConditions: .enabled([])
    ))
  }

  @Test func `spreadable in an extension and under top-level if config`() {
    let source = """
    import Implicits

    struct Flag {}
    struct Outer {}

    extension Outer {
      @Spreadable
      struct AppLevel {
        @Given var flag: Flag = Flag()
      }
    }

    #if os(iOS)
    @Spreadable
    struct Platform {
      @Given var flag: Flag = Flag()
    }
    #else
    @Spreadable
    struct Platform {
      @Given var flag: Flag = Flag()
    }
    #endif

    private func entry(app: Outer.AppLevel, platform: Platform) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var appLevel: Outer.AppLevel = app
      @Implicit() var first: Flag
      @Spread var spreadPlatform: Platform = platform
      @Implicit() var second: Flag
    }
    """
    expectNoDiagnostics(
      analyzeSources(source, filename: "extension.swift", modulename: "App")
    )
  }

  @Test func `spreadables follow the visibility of symbols in the interface`() {
    let source = """
    import Implicits

    struct PrivateValue {}
    struct InternalValue {}
    package struct PackageValue {}
    public struct PublicValue {}

    @Spreadable
    private struct PrivateProvider {
      @Given var value: PrivateValue = PrivateValue()
    }

    @Spreadable
    struct InternalProvider {
      @Given var value: InternalValue = InternalValue()
    }

    @Spreadable
    package struct PackageProvider {
      @Given package var value: PackageValue = PackageValue()
    }

    @Spreadable
    public struct PublicProvider {
      @Given public var value: PublicValue = PublicValue()
    }
    """
    let interface = analyzeModule([("owner.swift", source)], modulename: "Owner")
      .publicInterface
    #expect(interface.spreadables.map(\.type) == ["Owner.PackageProvider", "Owner.PublicProvider"])
    #expect(
      interface.testableSpreadables.map(\.type)
        == ["Owner.InternalProvider", "Owner.PackageProvider"]
    )
  }

  @Test func `internal spreadable of a dependency needs testable import in that file`() {
    let owner = """
    import Implicits

    struct Flag {}

    @Spreadable
    struct InternalProvider {
      @Given var flag: Flag = Flag()
    }
    """
    func app(_ importLine: String) -> String {
      """
      import Implicits
      \(importLine)

      private func entry(value: InternalProvider) {
        let scope = ImplicitScope()
        defer { scope.end() }
        @Spread var provider = value
      }
      """
    }
    let interface = analyzeModule([("owner.swift", owner)], modulename: "Owner").publicInterface
    let diagnostics = analyzeModule(
      [("testable.swift", app("@testable import Owner")), ("plain.swift", app("import Owner"))],
      modulename: "App", dependencies: [interface]
    ).diagnostics.map { "\($0.loc.file): \($0.message)" }
    #expect(diagnostics == [
      "plain.swift: Type 'InternalProvider' is not '@Spreadable' or has no '@Given' fields",
    ])
  }

  @Test func `spread without a local scope is reported once`() {
    let source = """
    import Implicits

    struct First {}
    struct Second {}

    @Spreadable
    struct Provider {
      @Given var first: First = First()
      @Given var second: Second = Second()
    }

    private func entry(value: Provider, _ scope: ImplicitScope) {
      @Spread var provider = value
    }
    """
    let messages = analyzeSources(source, filename: "inherited.swift", modulename: "App")
      .map(\.message)
    #expect(messages == ["Writing to implicit scope without local 'ImplicitScope'"])
  }

  @Test func `spreadable declared differently in two if config clauses is ambiguous`() {
    let source = """
    import Implicits

    public struct IOSOnly {}
    public struct Flag {}

    #if os(iOS)
    @Spreadable
    public struct Platform {
      @Given public var ios: IOSOnly = IOSOnly()
    }
    #else
    @Spreadable
    public struct Platform {
      @Given public var flag: Flag = Flag()
    }
    #endif

    private func entry(value: Platform) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var platform = value
    }
    """
    let diagnostics = analyzeSources(source, filename: "platform.swift", modulename: "Owner")
      .map { "\($0.loc.line) \($0.severity.render()): \($0.message)" }
    #expect(diagnostics.sorted() == [
      "12 note: Found this candidate",
      "21 error: Ambiguous use of 'Platform'",
      "7 note: Found this candidate",
    ])
  }

  @Test func `unknown nested spread names that type`() {
    let source = """
    import Implicits

    struct NotSpreadable {}
    struct Flag {}

    @Spreadable
    struct Provider {
      @Given var flag: Flag = Flag()
      @Spread var inner: NotSpreadable
    }

    private func entry(p: Provider) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var provider = p
      @Implicit() var flag: Flag
    }
    """
    let messages = analyzeSources(source, filename: "nested.swift", modulename: "App")
      .map(\.message)
    let notSpreadable = "Type 'NotSpreadable' is not '@Spreadable' or has no '@Given' fields"
    #expect(messages == [notSpreadable, notSpreadable])
  }

  @Test func `nested spread of a type from another module`() {
    let leafs = """
    import Implicits

    public struct LeafFlag {}

    @Spreadable
    public struct Leaf {
      @Given public var flag: LeafFlag = LeafFlag()
    }
    """
    func mid(_ written: String) -> String {
      """
      import Implicits
      import Leafs

      @Spreadable
      public struct Mid {
        @Spread public var leaf: \(written)
      }
      """
    }
    let app = """
    import Implicits
    import Leafs
    import Mid

    private func entry(value: Mid) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var mid = value
      @Implicit() var flag: LeafFlag
    }
    """
    for written in ["Leaf", "Leafs.Leaf"] {
      expectNoDiagnostics(analyzeSources(
        app, filename: "app.swift", modulename: "App",
        dependencies: [
          (modulename: "Leafs", filename: "leafs.swift", source: leafs),
          (modulename: "Mid", filename: "mid.swift", source: mid(written)),
        ]
      ))
    }
  }

  @Test func `internal nested spreadable of a dependency needs testable import in that file`() {
    let owner = """
    import Implicits

    struct Flag {}

    @Spreadable
    struct Leaf {
      @Given var flag: Flag = Flag()
    }
    """
    func mid(_ importLine: String) -> String {
      """
      import Implicits
      \(importLine)

      @Spreadable
      struct Mid {
        @Spread var leaf: Leaf
      }
      """
    }
    let interface = analyzeModule([("owner.swift", owner)], modulename: "Owner").publicInterface
    let notSpreadable = "Type 'Leaf' is not '@Spreadable' or has no '@Given' fields"
    let cases = [("@testable import Owner", []), ("import Owner", [notSpreadable])]
    for (importLine, expected) in cases {
      let messages = analyzeModule(
        [("mid.swift", mid(importLine))], modulename: "App", dependencies: [interface]
      ).diagnostics.map(\.message)
      #expect(messages == expected)
    }
  }

  @Test func `ambiguous spreadable reached through a nested spread`() {
    let source = """
    import Implicits

    public struct IOSOnly {}
    public struct Flag {}

    #if os(iOS)
    @Spreadable
    public struct Platform {
      @Given public var ios: IOSOnly = IOSOnly()
    }
    #else
    @Spreadable
    public struct Platform {
      @Given public var flag: Flag = Flag()
    }
    #endif

    @Spreadable
    public struct AppProvider {
      @Spread public var platform: Platform
    }

    private func entry(value: AppProvider) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var app = value
    }
    """
    let diagnostics = analyzeSources(source, filename: "app.swift", modulename: "Owner")
      .map { "\($0.loc.line) \($0.severity.render()): \($0.message)" }
    #expect(diagnostics.sorted() == [
      "12 note: Found this candidate",
      "20 error: Ambiguous use of 'Platform'",
      "26 error: Ambiguous use of 'Platform'",
      "7 note: Found this candidate",
    ])
  }
}
