# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Looks at one square of a board, which its caller names by a number.
class FullMemoryBoard
  attr_reader :found

  def initialize
    @cells = Array.new(60) { |i| i % 3 }
    @found = 0
  end

  def stir(turn) = @cells[turn % 60] = turn % 3

  def look_at(square)
    @found += 1 if @cells[square] == 0 && @cells[square + 9] != 0
    @found += 2 if @cells[square + 5] == 1 && @cells[square + 4] == 0
    @found += 3 if @cells[square + 9] == 2 || @cells[square + 5] == 0
    @found &= 0xFFF
  end
end

# A routine made of several copies keeps the numbers it is handed in work memory, which a Game Boy
# Color has 8 KB of. A game that fits only without that is built with the copies apart.
class TestCopiedRoutinesInAFullMemory < Minitest::Test
  # A board looked over a few squares a pass, among enough other work that the copies are made one,
  # with +items+ numbers kept beside it. +blits+ names a picture, and +builds+ counts the setups
  # run.
  def game_keeping(items, blits: nil, builds: nil)
    proc do
      screen :bitmap
      builds << :built if builds
      board = FullMemoryBoard.new
      filler = Array.new(4080, 0)
      kept = Array.new(items, 0)
      turn = sum = 0
      game_loop do
        turn += 1
        filler[turn % 4080] = 1
        kept[turn % items] = 1
        board.stir(turn)
        6_000.times { |i| sum = (sum + i + turn + filler[5] + kept[3]) & 0xFF }
        12.times { |i| board.look_at(i + 5) }
        blit blits, 0, 0 if blits
      end
    end
  end

  # The cartridge of the game with +items+, or nil where it does not fit.
  def cartridge(items, shortcuts: VBlank::RubyCompiler::Shortcuts.default)
    block = VBlank::RubyCompiler.game_block(game_keeping(items), VBlank::RubyCompiler::Settings.new(shortcuts: shortcuts))
    VBlank.build("FULL", console: :gbc, out: StringIO.new, err: StringIO.new, &block)
  rescue VBlank::BuildError
    nil
  end

  # How many times a build runs the setup of a game that blits a picture it never declared.
  def times_read(shortcuts:)
    builds = RubyAnswers::Builds.new
    block = VBlank::RubyCompiler.game_block(game_keeping(1000, blits: :nobody, builds: builds), VBlank::RubyCompiler::Settings.new(shortcuts: shortcuts))
    stopped = assert_raises(VBlank::StoppedByChecks) { VBlank.build("FULL", console: :gbc, out: StringIO.new, err: StringIO.new, &block) }

    refute_kind_of VBlank::WorkMemoryFull, stopped
    builds.count
  end

  def routines_that_look(rom)
    rom.source_program.children.count { |node| node.kind == :func && node.name.to_s.include?("look_at") }
  end

  def test_a_game_that_fits_only_with_its_copies_apart_is_built_so
    apart = VBlank::RubyCompiler::Shortcuts.without(:copied_routines_merged)
    most = (1000..4000).bsearch { |items| cartridge(items, shortcuts: apart).nil? } - 1

    assert_equal 1, routines_that_look(cartridge(most - 100)), "a game with room to spare keeps one routine"
    assert_equal 12, routines_that_look(cartridge(most)), "a game with no room to spare keeps each copy"
  end

  # A caller of the build is handed one game, the one that its cartridge is made from.
  def test_the_game_handed_to_a_caller_is_the_one_that_is_built
    apart = VBlank::RubyCompiler::Shortcuts.without(:copied_routines_merged)
    most = (1000..4000).bsearch { |items| cartridge(items, shortcuts: apart).nil? } - 1
    read = []

    rom = VBlank.build("FULL", console: :gbc, out: StringIO.new, err: StringIO.new, on_read: ->(game) { read << game }, &game_keeping(most))

    assert_equal [rom.source_program], read.map(&:program)
  end

  # A game stopped for any other reason is not read again: its author would wait for the same words.
  def test_a_game_with_a_mistake_is_read_no_more_than_without_the_merge
    without = VBlank::RubyCompiler::Shortcuts.without(:copied_routines_merged)

    assert_equal times_read(shortcuts: without), times_read(shortcuts: VBlank::RubyCompiler::Shortcuts.default)
  end

  def test_a_game_that_fits_neither_way_says_so_once
    err = StringIO.new
    game = game_keeping(4000)

    assert_raises(VBlank::StoppedByChecks) { VBlank.build("FULL", console: :gbc, out: StringIO.new, err: err, &game) }

    assert_equal 1, err.string.scan("only 8KB of work memory").size
  end
end
