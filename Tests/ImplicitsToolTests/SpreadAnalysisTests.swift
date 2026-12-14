// Copyright 2026 Yandex LLC. All rights reserved.

@testable import ImplicitsTool
import Testing

/// Spread resolution cases that need several modules or files with the same
/// type names, so they are analyzed from source strings.
struct SpreadAnalysisTests {
  @Test func `local spread without a value is an error`() {
    let source = """
    import Implicits

    struct Flag {}

    @Spreadable
    struct Graph {
      @Given var flag: Flag = Flag()
    }

    private func entry() {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var graph: Graph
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

  @Test func `short nested name resolves from the enclosing type`() {
    let source = """
    import Implicits

    struct Flag {}

    struct Outer {
      @Spreadable
      struct Inner {
        @Given var flag: Flag = Flag()
      }

      func use(inner value: Inner) {
        let scope = ImplicitScope()
        defer { scope.end() }
        @Spread var inner: Inner = value
        @Implicit() var flag: Flag
      }
    }
    """
    expectNoDiagnostics(
      analyzeSources(source, filename: "nested.swift", modulename: "App")
    )
  }

  @Test func `enclosing type wins over a dependency type with the same name`() {
    let dependency = """
    import Implicits

    public struct AKey {}

    @Spreadable
    public struct Graph {
      @Given public var a: AKey = AKey()
    }
    """
    let source = """
    import Implicits
    import A

    struct BKey {}

    enum Feature {
      @Spreadable
      struct Graph {
        @Given var b: BKey = BKey()
      }

      static func useOwn(value: Graph) {
        let scope = ImplicitScope()
        defer { scope.end() }
        @Spread var graph: Graph = value
        @Implicit() var b: BKey
      }

      static func readForeign(value: Graph) {
        let scope = ImplicitScope()
        defer { scope.end() }
        @Spread var graph: Graph = value
        @Implicit() var a: AKey
      }
    }
    """
    let messages = analyzeSources(
      source, filename: "feature.swift", modulename: "App",
      dependencies: [(modulename: "A", filename: "a.swift", source: dependency)]
    ).map(\.message)
    #expect(messages == ["Unresolved requirement: AKey"])
  }

  @Test func `private types with one name in two files stay separate`() {
    func file(_ key: String) -> String {
      """
      import Implicits

      struct \(key) {}

      @Spreadable
      private struct Graph {
        @Given var value: \(key) = \(key)()
      }

      private func use\(key)(value: Graph) {
        let scope = ImplicitScope()
        defer { scope.end() }
        @Spread var graph: Graph = value
        @Implicit() var key: \(key)
      }
      """
    }
    let result = analyzeModule(
      [("first.swift", file("First")), ("second.swift", file("Second"))],
      modulename: "App"
    )
    expectNoDiagnostics(result.diagnostics)
    #expect(result.publicInterface.spreadables.isEmpty)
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
      let result = analyzeModule(
        [("app.swift", app)],
        modulename: "App",
        dependencies: [
          (modulename: "Leafs", files: [("leafs.swift", leafs)]),
          (modulename: "Mid", files: [("mid.swift", mid(written))]),
        ]
      )
      expectNoDiagnostics(result.diagnostics)
    }
  }

  @Test func `owner reports a nested spread it cannot resolve`() {
    let source = """
    import Implicits

    struct NotSpreadable {}

    @Spreadable
    public struct Mid {
      @Spread public var leaf: NotSpreadable
    }
    """
    let messages = analyzeSources(source, filename: "mid.swift", modulename: "Mid")
      .map(\.message)
    #expect(messages == ["Type 'NotSpreadable' is not '@Spreadable' or has no '@Given' fields"])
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
    struct Graph {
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
    struct Graph {
      @Given var flag: Flag { Flag() }
    #if DEBUG
      @Given var debugFlag: Flag { Flag() }
    #else
      @Given var other: Other { Other() }
    #endif
    }

    private func entry(value: Graph) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var graph = value
      @Implicit() var other: Other
    }
    """
    let debug = analyzeSources(
      source, filename: "if_config_debug.swift", modulename: "App",
      compilationConditions: .enabled(["DEBUG"])
    ).map(\.message)
    #expect(debug.sorted() == [
      "Spread of 'Graph' provides 'Flag' more than once",
      "Spread of 'Graph' provides 'Flag' more than once",
      "Unresolved requirement: Other",
    ])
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

  @Test func `only types visible to other modules are exported`() {
    let ownerA = """
    import Implicits

    struct AInt {}
    struct AInternal {}

    @Spreadable
    private struct Graph {
      @Given var value: AInt = AInt()
    }

    @Spreadable
    struct Internal {
      @Given var value: AInternal = AInternal()
    }
    """
    let ownerB = """
    import Implicits

    public struct BInt {}
    public struct BInternal {}

    @Spreadable
    public struct Graph {
      @Given public var value: BInt = BInt()
    }

    @Spreadable
    public struct Internal {
      @Given public var value: BInternal = BInternal()
    }
    """
    func app(_ importA: String) -> String {
      """
      import Implicits
      \(importA)
      import OwnerB

      private func entry(graph value: Graph, other: Internal) {
        let scope = ImplicitScope()
        defer { scope.end() }
        @Spread var graph = value
        @Implicit() var b: BInt
        @Spread var internalGraph = other
      }
      """
    }
    let owners = [
      (modulename: "OwnerA", filename: "a.swift", source: ownerA),
      (modulename: "OwnerB", filename: "b.swift", source: ownerB),
    ]
    expectNoDiagnostics(
      analyzeSources(app("import OwnerA"), filename: "app.swift", modulename: "App",
                     dependencies: owners)
    )
    let testable = analyzeSources(
      app("@testable import OwnerA"), filename: "app.swift", modulename: "App",
      dependencies: owners
    ).map(\.message)
    #expect(testable == [
      "Type 'Internal' is ambiguous; qualify it as 'OwnerA.Internal' or 'OwnerB.Internal'",
    ])

    let interfaceA = analyzeModule([("a.swift", ownerA)], modulename: "OwnerA").publicInterface
    #expect(interfaceA.spreadables.isEmpty)
    #expect(interfaceA.testableSpreadables.map(\.type) == ["OwnerA.Internal"])
  }

  @Test func `testable spreadables follow testable symbols`() {
    let source = """
    import Implicits

    struct InternalValue {}
    package struct PackageValue {}
    public struct PublicValue {}

    @Spreadable
    struct InternalGraph {
      @Given var value: InternalValue = InternalValue()
    }

    @Spreadable
    package struct PackageGraph {
      @Given package var value: PackageValue = PackageValue()
    }

    @Spreadable
    public struct PublicGraph {
      @Given public var value: PublicValue = PublicValue()
    }

    internal func internalFunction() {}
    package func packageFunction() {}
    public func publicFunction() {}
    """
    let interface = analyzeModule([("owner.swift", source)], modulename: "Owner")
      .publicInterface
    func names(_ symbols: [ImplicitModuleInterface.Symbol]) -> [String] {
      symbols.compactMap {
        switch $0.info.kind {
        case let .staticFunction(name), let .memberFunction(name): name
        default: nil
        }
      }.sorted()
    }
    #expect(names(interface.symbols) == ["packageFunction", "publicFunction"])
    #expect(names(interface.testableSymbols) == ["internalFunction", "packageFunction"])
    #expect(interface.spreadables.map(\.type) == ["Owner.PackageGraph", "Owner.PublicGraph"])
    #expect(
      interface.testableSpreadables.map(\.type) == ["Owner.InternalGraph", "Owner.PackageGraph"]
    )
  }

  @Test func `spread without a local scope is reported once`() {
    let source = """
    import Implicits

    struct First {}
    struct Second {}

    @Spreadable
    struct Graph {
      @Given var first: First = First()
      @Given var second: Second = Second()
    }

    private func entry(value: Graph, _ scope: ImplicitScope) {
      @Spread var graph = value
    }
    """
    let messages = analyzeSources(source, filename: "inherited.swift", modulename: "App")
      .map(\.message)
    #expect(messages == ["Writing to implicit scope without local 'ImplicitScope'"])
  }

  @Test func `spreadable declared differently in two if config clauses is ambiguous`() {
    let owner = """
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
    let diagnostics = analyzeSources(owner, filename: "platform.swift", modulename: "Owner")
      .map { "\($0.loc.line) \($0.severity.render()): \($0.message)" }
    #expect(diagnostics.sorted() == [
      "12 note: Found this candidate",
      "21 error: Ambiguous use of 'Platform'",
      "7 note: Found this candidate",
    ])

    let consumer = """
    import Implicits
    import Owner

    private func use(value: Platform) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var platform = value
    }
    """
    let messages = analyzeSources(
      consumer, filename: "consumer.swift", modulename: "App",
      dependencies: [(modulename: "Owner", filename: "platform.swift", source: owner)]
    ).map(\.message)
    #expect(messages == ["Ambiguous use of 'Platform'"])
  }

  @Test func `ambiguous spreadable reached through a nested spread`() {
    let owner = """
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
    public struct AppGraph {
      @Spread public var platform: Platform
    }

    private func entry(value: AppGraph) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var app = value
    }
    """
    let diagnostics = analyzeSources(owner, filename: "app.swift", modulename: "Owner")
      .map { "\($0.loc.line) \($0.severity.render()): \($0.message)" }
    #expect(diagnostics.sorted() == [
      "12 note: Found this candidate",
      "20 error: Ambiguous use of 'Platform'",
      "26 error: Ambiguous use of 'Platform'",
      "7 note: Found this candidate",
    ])

    let consumer = """
    import Implicits
    import Owner

    private func use(value: AppGraph) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var app = value
    }
    """
    let messages = analyzeSources(
      consumer, filename: "consumer.swift", modulename: "App",
      dependencies: [(modulename: "Owner", filename: "app.swift", source: owner)]
    ).map(\.message)
    #expect(messages == ["Ambiguous use of 'Platform'"])
  }
}
