// Copyright 2023 Yandex LLC. All rights reserved.

@testable import ImplicitsTool
import Testing

struct StaticAnalysisTests {
  @Test func `syntax structure`() {
    verify(file: "syntax_structure.swift")
  }

  @Test func `basic graph`() {
    verify(file: "graph_basic.swift")
  }

  @Test func `nested scopes`() {
    verify(file: "nested_scope.swift")
  }

  @Test func recursion() {
    verify(file: "graph_recursion.swift")
  }

  @Test func `object scope`() {
    verify(file: "object_scope.swift")
  }

  @Test func `symbol resolution`() {
    verify(file: "symbol_resolution.swift")
  }

  @Test func `implicit bag`() {
    verify(file: "implicit_bag.swift")
  }

  @Test func `stored implicit bag`() {
    verify(file: "stored_implicit_bag.swift")
  }

  @Test func `implicit scope order`() {
    verify(file: "implicit_scope_order.swift")
  }

  @Test func `key resolving`() {
    verify(file: "key_resolving.swift")
  }

  @Test func expressions() {
    verify(file: "expressions.swift")
  }

  @Test func `implicit map`() {
    verify(file: "implicit_map.swift")
  }

  @Test func `with scope`() {
    verify(file: "with_scope.swift")
  }

  @Test func `with named implicits`() {
    verify(file: "with_named_implicits.swift")
  }

  @Test func `with implicits macro`() {
    verify(file: "with_implicits_macro.swift")
  }

  @Test func `generated init`() {
    verify(file: "generated_init.swift")
  }

  @Test func `type resolution`() {
    verify(file: "type_resolution.swift")
  }

  @Test func `multiple file resolution`() {
    verify(files: [
      "multiple_file_resolution_f1.swift",
      "multiple_file_resolution_f2.swift",
    ])
  }

  @Test func `using implicit interface`() {
    verify(
      files: [
        "using_implicit_interface.swift",
      ],
      dependencies: [anotherModule]
    )
  }

  @Test func `using testable implicit interface`() {
    verify(
      files: [
        "using_testable_implicit_interface.swift",
      ],
      dependencies: [anotherModule]
    )
  }

  @Test func exporting() {
    verify(file: "exporting.swift", enableExporting: true)
  }

  @Test func `support file`() {
    verify(
      files: ["support_file.swift"],
      enableExporting: true,
      supportFile: "support_file_snapshot.swift",
      dependencies: [
        (modulename: "AnotherModule", files: ["another_module.swift"]),
      ]
    )
  }

  @Test func `if config filtering`() {
    verify(file: "if_config_filtering.swift", compilationConditions: ["A", "B", "C"])
  }

  @Test func `if config code block`() {
    verify(file: "if_config_code_block.swift", compilationConditions: ["A", "B", "C"])
  }

  @Test func `immediate closure`() {
    verify(file: "immediate_closure.swift")
  }

  @Test func `requirements trace`() {
    verify(file: "graph_trace.swift", traceUnresolved: true)
  }

  @Test func spread() {
    verify(file: "spread.swift")
  }

  @Test func `spread across modules`() {
    verify(
      files: ["spread_cross_module.swift"],
      dependencies: [(modulename: "SpreadOwner", files: ["spread_owner_module.swift"])]
    )
  }

  @Test func `spread type identity`() {
    verify(file: "spread_identity.swift")
  }

  @Test func `unsupported given argument`() {
    verify(file: "spread_given_argument.swift")
  }

  @Test func `qualified given and spread are markers`() {
    verify(file: "spread_qualified.swift")
  }

  @Test func `user spread wrapper is not the marker`() {
    verify(file: "spread_user_wrapper.swift")
  }

  @Test func `spread method access level`() {
    verify(file: "spread_access.swift")
  }

  @Test func `marker order`() {
    verify(file: "spread_order.swift")
  }

  @Test func `member under a false if config is dropped`() {
    let source = """
    import Implicits

    public struct Holder {
      public func always() {}
    #if FLAG
      public func flagOnly() {}
    #endif
    }
    """
    func names(_ conditions: Set<String>) -> [String] {
      analyzeModule(
        [("holder.swift", source)], modulename: "Owner",
        compilationConditions: .enabled(conditions)
      ).publicInterface.symbols.compactMap {
        switch $0.info.kind {
        case let .memberFunction(name), let .staticFunction(name): name
        default: nil
        }
      }.sorted()
    }
    #expect(names([]) == ["always"])
    #expect(names(["FLAG"]) == ["always", "flagOnly"])
  }

  @Test func `same spread type name in two modules`() {
    let ownerA = """
    import Implicits

    public struct OwnerAInt {}

    @Spreadable
    public struct Graph {
      @Given public var value: OwnerAInt = OwnerAInt()
    }
    """
    let ownerB = """
    import Implicits

    public struct OwnerBString {}

    @Spreadable
    public struct Graph {
      @Given public var value: OwnerBString = OwnerBString()
    }
    """
    let specific = """
    import Implicits
    import OwnerA
    import struct OwnerB.Graph

    private func useSpecific(g: Graph) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var graph = g
      @Implicit() var value: OwnerBString
    }
    """
    let qualified = """
    import Implicits
    import OwnerA
    import OwnerB

    private func useQualified(g: OwnerB.Graph) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var graph: OwnerB.Graph = g
      @Implicit() var value: OwnerBString
    }
    """
    let ambiguous = """
    import Implicits
    import OwnerA
    import OwnerB

    private func useAmbiguous(g: Graph) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var graph = g
      @Implicit() var value: OwnerBString
    }
    """

    let moduleA = (modulename: "OwnerA", filename: "owner_a.swift", source: ownerA)
    let moduleB = (modulename: "OwnerB", filename: "owner_b.swift", source: ownerB)
    for owners in [[moduleA, moduleB], [moduleB, moduleA]] {
      expectNoDiagnostics(
        analyzeSources(
          specific, filename: "specific.swift", modulename: "App", dependencies: owners
        )
      )
      expectNoDiagnostics(
        analyzeSources(
          qualified, filename: "qualified.swift", modulename: "App", dependencies: owners
        )
      )
      let diagnostics = analyzeSources(
        ambiguous, filename: "ambiguous.swift", modulename: "App", dependencies: owners
      )
      let messages = Set(diagnostics.map(\.message))
      #expect(messages.contains(
        "Type 'Graph' is ambiguous; qualify it as 'OwnerA.Graph' or 'OwnerB.Graph'"
      ))
      #expect(messages.contains("Unresolved requirement: OwnerBString"))
    }
  }

  @Test func `unknown nested spread names that type`() {
    let source = """
    import Implicits

    struct NotSpreadable {}
    struct Flag {}

    @Spreadable
    struct Graph {
      @Given var flag: Flag = Flag()
      @Spread var inner: NotSpreadable
    }

    private func entry(g: Graph) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var graph = g
      @Implicit() var flag: Flag
    }
    """
    let messages = analyzeSources(
      source, filename: "nested.swift", modulename: "App"
    ).map(\.message)
    #expect(messages.contains(
      "Type 'NotSpreadable' is not '@Spreadable' or has no '@Given' fields"
    ))
    #expect(!messages.contains { $0.contains("Type 'Graph'") })
    #expect(!messages.contains { $0.contains("Unresolved") })
  }

  @Test func `empty spreadable is rejected by the analyzer`() {
    let source = """
    import Implicits
    @Spreadable
    struct Empty {}
    """
    let messages = analyzeSources(
      source, filename: "empty.swift", modulename: "App"
    ).map(\.message)
    #expect(messages.contains(
      "'@Spreadable' type 'Empty' has no '@Given' or '@Spread' fields"
    ))
  }

  @Test func `spreadable rejects a property wrapper above it`() {
    let source = """
    import Implicits

    @propertyWrapper
    struct Above<Value> {
      var wrappedValue: Value
    }

    @Above
    @Spreadable
    struct Graph {
      @Given var value: Int = 1
    }

    @MainActor
    @Spreadable
    struct ActorGraph {
      @Given var value: Int = 1
    }
    """
    let messages = analyzeSources(
      source, filename: "order.swift", modulename: "App"
    ).map(\.message)
    #expect(messages.contains("'@Spreadable' must be outermost"))
    #expect(messages.filter { $0.contains("outermost") }.count == 1)
  }

  @Test func `available above given is not an outermost wrapper`() {
    let source = """
    import Implicits
    @Spreadable
    struct S {
      @available(macOS 99, *)
      @Given var value: Int { 42 }
    }
    """
    let messages = analyzeSources(
      source, filename: "available_order.swift", modulename: "App"
    ).map(\.message)
    #expect(messages.contains(
      "'@Given' on 'value' has '@available' that the generated spread method cannot guarantee"
    ))
    #expect(!messages.contains { $0.contains("outermost") })
  }

  @Test func `available spread field is rejected by the analyzer`() {
    let source = """
    import Implicits
    @Spreadable
    struct S {
      @Given @available(macOS 99, *) var value: Int { 42 }
    }
    """
    let messages = analyzeSources(
      source, filename: "available.swift", modulename: "App"
    ).map(\.message)
    #expect(messages.contains(
      "'@Given' on 'value' has '@available' that the generated spread method cannot guarantee"
    ))
  }

  @Test func `duplicate and cycle survive a module boundary`() {
    let owner = """
    import Implicits

    @Spreadable
    public struct DupAcross {
      @Given public var a: Int = 0
      @Given public var b: Int = 1
    }

    @Spreadable
    public class CycA {
      @Spread public var other: CycB
    }

    @Spreadable
    public class CycB {
      @Spread public var back: CycA
    }
    """
    let duplicate = """
    import Implicits
    import Owner

    private func entry(value: Owner.DupAcross) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var g: Owner.DupAcross = value
    }
    """
    let cycle = """
    import Implicits
    import Owner

    private func entry(value: Owner.CycA) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var g: Owner.CycA = value
    }
    """
    let owners = [(modulename: "Owner", filename: "owner.swift", source: owner)]
    let duplicateMessages = analyzeSources(
      duplicate, filename: "dup.swift", modulename: "App", dependencies: owners
    ).map(\.message)
    #expect(duplicateMessages.contains(
      "Spread of 'DupAcross' provides 'Int' more than once"
    ))
    #expect(!duplicateMessages.contains { $0.contains("not '@Spreadable'") })

    let cycleMessages = analyzeSources(
      cycle, filename: "cycle.swift", modulename: "App", dependencies: owners
    ).map(\.message)
    #expect(cycleMessages.contains("Cyclic spread: CycA -> CycB -> CycA"))
    #expect(!cycleMessages.contains { $0.contains("not '@Spreadable'") })
  }
}

private let anotherModule = (modulename: "AnotherModule", files: ["another_module.swift"])
