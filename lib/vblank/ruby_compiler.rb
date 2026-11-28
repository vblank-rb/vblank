# frozen_string_literal: true

require_relative "ruby_compiler/refused"          # The one compiler error
require_relative "ruby_compiler/node_table"       # What each kind of Prism node is in per-frame code and in setup
require_relative "ruby_compiler/source"           # A block's tree, found from where Ruby says it was written
require_relative "ruby_compiler/constants"        # The rule for a constant named in per-frame code
require_relative "ruby_compiler/core_effects"     # Which core methods are pure
require_relative "ruby_compiler/places"           # The places per-frame code writes
require_relative "ruby_compiler/calls"            # A call per-frame code makes, run for real
require_relative "ruby_compiler/walk"             # Per-frame code compiled from its tree
require_relative "ruby_compiler/per_frame_verbs"  # The builder of a game built on the compiler

module VBlank
  # The compiler from plain Ruby to the IR, which a game opts in to with `plain_ruby: :compiled`
  # on `VBlank.game`. Setup code runs as real Ruby, once, while the game is built; per-frame code
  # (the blocks of the game verbs, and what they reach) is compiled from its Prism tree, with the
  # real objects setup made in hand. A place per-frame code writes lives on the console, and
  # anything else stays Ruby. No answer comes from how a line is spelled or how its file was
  # loaded. docs/plain-ruby-compiler.md is the design it is built to.
  #
  # It sits beside today's front end, DSL::PlainRuby, behind one seam: VBlank.build asks either one
  # for the game's block and gets back a block that records the game on a builder, so the checks
  # and every lowering see the same kind of block either way.
  module RubyCompiler
    # What a game tells the compiler. +allow+ names constants per-frame code may use, on the game's
    # word that they are safe there.
    Settings = Data.define(:allow) do
      def initialize(allow: []) = super(allow: allow.map(&:to_s).freeze)
    end

    # The block a game built on the compiler runs on its builder. It is a Proc of its own kind, so
    # nothing reads it as plain Ruby a second time.
    class GameBlock < Proc; end

    module_function

    # What a game runs for +block+, its `VBlank.game` block, given its +settings+ (Settings): a block
    # that runs +block+'s setup as Ruby on the builder it is run on, compiling its per-frame code.
    def game_block(block, settings)
      return block if block.is_a?(GameBlock)

      refuse_block_with_no_file!(block)
      GameBlock.new do
        extend(PerFrameVerbs)
        start_compiling(settings)
        instance_exec(&block)
      end
    end

    # Is +builder+ building a game on the compiler? A test's game blocks are read by today's front
    # end (Testing::RewrittenBlocks), and a game on the compiler's are not.
    def compiling?(builder) = builder.is_a?(PerFrameVerbs)

    # A game read from standard input, given with `ruby -e` or made by `eval` has no file whose tree
    # the compiler can read.
    def refuse_block_with_no_file!(block)
      path = block.source_location&.first
      return unless path.nil? || ["-", "-e"].include?(path) || path.start_with?("(eval")

      raise Refused, "This game has no file, so VBlank cannot read it. To fix this, save it in a `.rb` file and run " \
                     "that file."
    end
  end
end
