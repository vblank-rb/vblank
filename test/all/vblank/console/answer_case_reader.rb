# frozen_string_literal: true

require "prism"

# Reads a file of cases (AnswerCases) without running it, so a case that is written down and not
# played, or whose game never calls its verb, is found.
module AnswerCaseReader
  # The verb a case is of, the part of it (nil for the verb itself), the test method the case is
  # in, and what stops it proving anything (nil when nothing does).
  Case = Data.define(:verb, :limit, :test, :fault)

  # What a test method may wrap a case in: a folder of its own to write files to.
  FOLDER_BLOCK = :mktmpdir

  # The cases +source+ makes. +helpers+ are the sources whose methods its games are made by.
  def self.cases(source, helpers: [])
    file = Prism.parse(source).value
    methods = [file, *helpers.map { |helper| Prism.parse(helper).value }]
              .flat_map { |tree| nodes(tree).grep(Prism::DefNode) }.group_by(&:name)
    tests = nodes(file).grep(Prism::DefNode).select { |node| node.name.start_with?("test_") }
    names = tests.map(&:name).tally
    hidden = private_definitions(file)
    named_private = names_made_private(file)
    tests.flat_map do |test|
      never = if names.fetch(test.name) > 1
                "is one of two tests of one name, and only the last runs"
              elsif hidden.include?(test) || named_private.include?(test.name)
                "is in a private method, which does not run"
              end
      cases_of(test, methods, never: never)
    end
  end

  # The methods +tree+ makes private: written after `private`, or after a bare `private` in the
  # same body.
  def self.private_definitions(tree)
    nodes(tree).grep(Prism::StatementsNode).flat_map do |body|
      hidden = false
      body.body.flat_map do |statement|
        next hidden ? [statement] : [] unless private_call?(statement)

        hidden = true unless statement.arguments
        Array(statement.arguments&.arguments)
      end
    end.grep(Prism::DefNode).to_set.compare_by_identity
  end
  private_class_method :private_definitions

  # The names given to `private` as symbols or strings, wherever in +tree+ it is written
  # (`private :test_one`).
  def self.names_made_private(tree)
    given = nodes(tree).select { |node| private_call?(node) }.flat_map { |node| Array(node.arguments&.arguments) }
    given.grep(Prism::SymbolNode).concat(given.grep(Prism::StringNode)).to_set { |node| node.unescaped.to_sym }
  end
  private_class_method :names_made_private

  def self.private_call?(node) = node.is_a?(Prism::CallNode) && node.name == :private && !node.receiver
  private_class_method :private_call?

  def self.cases_of(test, methods, never:)
    nodes(test).select { |node| case_call?(node) }.map do |call|
      verb, *settings = call.arguments.arguments
      pairs = settings.grep(Prism::KeywordHashNode).flat_map(&:elements).to_h { |pair| [pair.key.unescaped.to_sym, pair.value] }
      verb = verb.unescaped.to_sym
      Case.new(verb: verb, limit: pairs[:limit]&.unescaped&.to_sym, test: test.name,
               fault: never || fault_of(test, call, verb, pairs[:program], methods))
    end
  end
  private_class_method :cases_of

  def self.fault_of(test, call, verb, program, methods)
    return "is under a condition, or inside another call" unless always_reached?(test.body, call)
    return "is in a method that can return or skip first" if leaves_early?(test.body, call)

    "has a game that never calls `#{verb}`" unless calls?(games_of(test, call, program), verb, methods)
  end
  private_class_method :fault_of

  # Whether +call+ is a statement of +body+, or of a folder's block that is.
  def self.always_reached?(body, call)
    Array(body&.child_nodes).any? do |statement|
      next true if statement.equal?(call)

      statement.is_a?(Prism::CallNode) && statement.name == FOLDER_BLOCK && always_reached?(statement.block&.body, call)
    end
  end
  private_class_method :always_reached?

  def self.leaves_early?(body, call)
    nodes(body, apart_from: call).any? do |node|
      node.is_a?(Prism::ReturnNode) || (node.is_a?(Prism::CallNode) && node.name.start_with?("skip"))
    end
  end
  private_class_method :leaves_early?

  # Where the game of a case is written: its block, and what its `program:` names.
  def self.games_of(test, call, program)
    written = program
    if program.is_a?(Prism::LocalVariableReadNode)
      written = nodes(test).grep(Prism::LocalVariableWriteNode).find { |write| write.name == program.name }&.value
    end
    [call.block, written].compact
  end
  private_class_method :games_of

  # Whether any of +trees+ calls +verb+ as a game does, with no receiver, or calls a method
  # that does.
  def self.calls?(trees, verb, methods, seen = Set.new)
    trees.any? do |tree|
      nodes(tree).grep(Prism::CallNode).reject(&:receiver).any? do |node|
        next true if node.name == verb
        next false unless seen.add?(node.name)

        calls?(methods.fetch(node.name, []), verb, methods, seen)
      end
    end
  end
  private_class_method :calls?

  def self.case_call?(node) = node.is_a?(Prism::CallNode) && node.name == :assert_answer && !node.receiver
  private_class_method :case_call?

  # +tree+ and every node under it, but for the subtree +apart_from+.
  def self.nodes(tree, apart_from: nil)
    return [] if tree.nil? || tree.equal?(apart_from)

    [tree, *tree.compact_child_nodes.flat_map { |node| nodes(node, apart_from: apart_from) }]
  end
  private_class_method :nodes
end
