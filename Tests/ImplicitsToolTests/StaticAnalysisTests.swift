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
}

private func expectNoDiagnostics(
  _ diagnostics: [Diagnostic],
  sourceLocation: Testing.SourceLocation = #_sourceLocation
) {
  #expect(
    diagnostics.isEmpty,
    "got:\n\(diagnostics.map { $0.swiftcLikeRender() }.joined(separator: "\n"))",
    sourceLocation: sourceLocation
  )
}

private let anotherModule = (modulename: "AnotherModule", files: ["another_module.swift"])
