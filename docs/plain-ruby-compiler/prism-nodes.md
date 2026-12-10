# Every Prism node is decided

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

A class made while the game plays is one of the refused nodes. This is real output:

```
refuse2.rb:12: `class` cannot run on the console.
This changes the game's classes while the game plays, and they are fixed when the game is built.
To fix this, write the class above the game block.
```

```
Prism node class --> row in NodeTable: per-frame mark + setup mark
a Prism with a class that has no row --> the node-table test fails until somebody decides
```



The compiler keeps a table with one row for each node class of the Prism that VBlank loads
(`Prism::Node`'s subclasses, read at load; Prism 1.9.0's `config.yml` lists 151 and Ruby 4.0's
loaded Prism has 152). Each row has two marks, one for per-frame code and one for setup: compiled,
runs as Ruby, or refused with the one error. A test fails on a node class with no row, so a new
Prism with a new kind fails until somebody decides. Decision: the loaded classes, not a path into
the gem's install, since they are what parses the game.

Setup runs as Ruby, so in setup every row is "runs as Ruby". In per-frame code these rows are
refused (the node-table test holds `RubyCompiler::NodeTable` to this list):

- `XStringNode`, `InterpolatedXStringNode`: a command in backticks.
- `PreExecutionNode`, `PostExecutionNode`: `BEGIN` and `END`.
- `FlipFlopNode`: a flip-flop.
- `MatchLastLineNode`, `InterpolatedMatchLastLineNode`: a Regexp alone as a test.
- `UndefNode`, `AliasGlobalVariableNode`, `AliasMethodNode`, `ClassNode`, `ModuleNode`,
  `SingletonClassNode`, `DefNode`: a class or a method made while the game plays.
- `ImaginaryNode`, `RationalNode`: the console has no complex or rational numbers.
- `ErrorRecoveryNode`, `MissingNode`: code Prism could not read (Prism 2's stand-in for a syntax
  error, and Prism 1's), met only in a file changed after it was loaded.

Every other row is compiled. `BackReferenceReadNode` and `NumberedReferenceReadNode` go with
Regexp, refused on played text and known on known text.

A game's bundle resolves its own Prism, so the table holds both lines: a row for a kind one line has
and the other lacks (Prism 2 added `NoBlockParameterNode` and renamed `MissingNode` to
`ErrorRecoveryNode`) is kept, and is simply absent where the loaded Prism has no such class.

