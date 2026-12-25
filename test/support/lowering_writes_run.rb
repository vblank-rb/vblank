# frozen_string_literal: true

# Examples built for each console with the lowerings' stores watched, in a Ruby of their own, for
# the test that no lowering writes a variable NumberRanges has a proof of
# (test/interpreter/vblank/ir/backends/test_lowering_writes.rb). A Ruby of its own because the
# watching is put on the lowerings' classes, which every build in a process shares.
#
#   ruby -Ilib test/support/lowering_writes_run.rb cave sparks
#
# Prints a line of JSON for each cartridge: how many stores were watched, and each variable a
# lowering stored while writing a statement that does not declare writing it, though NumberRanges
# holds it to a range.

require "vblank"
require "json"
require "set"
require "stringio"

module LoweringWritesRun
  # The statements being written, innermost last, and what has been stored in the build.
  class Watch
    attr_reader :stored, :program, :count

    def initialize
      @statements = []
      clear
    end

    def clear
      @stored = Set.new
      @program = nil
      @count = 0
    end

    def writing(node)
      @statements << node
      @program = node.root if node.root.kind == :program
      yield
    ensure
      @statements.pop
    end

    def note(name)
      @count += 1
      @stored << name unless @statements.last&.variables_written&.include?(name)
    end
  end

  WATCH = Watch.new

  module Statements
    def statement(node) = WATCH.writing(node) { super }
  end

  # The Advance's stores, by name or by the address a variable was given.
  module AdvanceStores
    def store_var(reg, name)
      WATCH.note(name)
      super
    end

    def store_word_immediate(value, address)
      super
      note_address(address)
    end

    def store_word_acc(address)
      super
      note_address(address)
    end

    def store_halfword_acc(address)
      super
      note_address(address)
    end

    def emit_start_copy_engine(from:, to:, control:)
      note_address(to) if to.is_a?(Integer)
      super
    end

    private

    def note_address(address)
      name = vars.key(address)
      WATCH.note(name) if name
    end
  end

  # The other lowerings' stores, each of which names its variable.
  module NamedStores
    def emit_store(name, *rest)
      WATCH.note(name)
      super
    end

    def emit_store_zero(name)
      WATCH.note(name)
      super
    end

    def emit_store_number(name, *rest)
      WATCH.note(name)
      super
    end

    def store(name, *rest, **named)
      WATCH.note(name) if name.is_a?(Symbol)
      super
    end

    def store_number(name, *rest)
      WATCH.note(name) if name.is_a?(Symbol)
      super
    end

    def store_number_into(name, number)
      WATCH.note(name)
      super
    end

    def store_half_number(name, number)
      WATCH.note(name)
      super
    end
  end

  backends = VBlank::IR::Backends
  backends::GBA::Lowering.prepend(Statements)
  backends::GBA::Primitives.prepend(AdvanceStores)
  [backends::GBC, backends::SNES, backends::Genesis, backends::PS1].each do |backend|
    backend::Lowering.prepend(Statements, NamedStores)
  end

  CONSOLES = %i[gba gbc snes genesis ps1].freeze

  module_function

  def built(example)
    VBlank.forget_registered_games!
    require VBlank.root.join("examples", "#{example}.rb").to_s
    VBlank.registered_games.flat_map do |game|
      (game.consoles & CONSOLES).map { |console| [console, game] }
    end
  end

  # The variables of each walk's own are left out. A lowering steps a walk itself and stores only a
  # slot of the pool or NONE in them (IR::WalkShape#own_variables), which a proof of them holds.
  def proven_writes
    ranges = VBlank::IR::Backends::NumberRanges.new(WATCH.program)
    walks = WATCH.program.walk.filter_map { |node| node.pool_walk if node.kind == :repeat }
    (WATCH.stored.to_a - walks.flat_map(&:own_variables)).filter_map do |name|
      range = ranges.variable(name)
      "#{name} #{range}" if range
    end
  end

  def run(examples)
    examples.each do |example|
      built(example).each do |console, game|
        WATCH.clear
        game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
        puts JSON.generate(cartridge: "#{example} #{console}", stores: WATCH.count, proven: proven_writes)
      end
    end
  end
end

LoweringWritesRun.run(ARGV)
