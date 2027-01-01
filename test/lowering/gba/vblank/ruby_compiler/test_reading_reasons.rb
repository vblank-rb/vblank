# frozen_string_literal: true

require "test_helper"
require "stringio"

# A build reads a game more than once. Its log says for each reading what it took and why the game
# is read again, so a slow build can be told apart from one that reads too often.
class TestReadingReasons < Minitest::Test
  # An object whose field holds a Cat as setup leaves it, and is given a Dog in play.
  class Cat
    attr_reader :n
    def initialize = @n = 1
    def add = @n += 1
  end

  class Dog
    attr_reader :n
    def initialize = @n = 9
    def add = @n += 2
  end

  class Kennel
    attr_accessor :pet
    def initialize = @pet = Cat.new
  end

  # An object that holds one whose field no room can hold.
  class Span
    attr_reader :n
    def initialize = (@range = (1..3); @n = 0)
    def bump = @n += 1
  end

  class Holder
    attr_reader :span
    def initialize = @span = Span.new
  end

  # Records, which are kept by value where they are held.
  Size = Data.define(:wide, :tall)
  Spot = Struct.new(:x, :y)

  class Tile
    attr_reader :size, :spot
    attr_accessor :seen
    def initialize(wide) = (@seen = wide; @size = Size.new(wide, 2); @spot = Spot.new(wide, 1).freeze)
  end

  runs_on_the_main_ractor! # sets the logger for the whole process

  def setup
    @said = StringIO.new
    @saved_logger = VBlank.logger
    VBlank.logger = VBlank::Logger.new(@said, level: :info)
  end

  def teardown = VBlank.logger = @saved_logger

  # The reading lines of the log of a build of +game+ from nothing.
  def reading_lines(game)
    game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new)
    @said.string.lines.grep(/\[reading\]/).map(&:chomp)
  end

  # The room found early for Cat is not borne out: the field holds one of two classes. So the game
  # is read again without it, and the log says so.
  def test_a_room_found_early_that_is_not_needed_is_given_as_the_reason
    lines = reading_lines(VBlank.game("REASONS", consoles: %i[gba]) do
      screen :tiled
      kennels = [Kennel.new, Kennel.new]
      dog = Dog.new
      at = n = 0
      game_loop do
        n += 1
        at = (at + 1) & 1
        kennels[at].pet = dog if n == 5
        kennels[at].pet.add
        draw_number kennels[at].pet.n, 10, 10, :white
      end
    end)

    assert(lines.any? { |line| line.include?("rooms found early from what setup made: TestReadingReasons::Cat") }, lines.join("\n"))
    assert(lines.any? { |line| line.include?("rooms found early that were not needed: TestReadingReasons::Cat") }, lines.join("\n"))
    assert_match(/Found nothing new\z/, lines.last)
  end

  # A reading that stops with a room found early is read again without it, so a game that builds
  # with no such room still builds.
  def test_a_reading_that_stops_with_a_room_found_early_is_read_again_without_it
    lines = reading_lines(VBlank.game("REASONS", consoles: %i[gba]) do
      screen :tiled
      holders = [Holder.new, Holder.new]
      at = 0
      game_loop do
        at = (at + 1) & 1
        holders[at].span.bump
        draw_number holders[at].span.n, 10, 10, :white
      end
    end)

    assert(lines.any? { |line| line.include?("rooms found early that were not needed: TestReadingReasons::Span") }, lines.join("\n"))
    assert_match(/Found nothing new\z/, lines.last)
  end

  # So no room is looked for for a record, though the objects that hold it need one.
  def test_a_held_record_is_given_no_room
    lines = reading_lines(VBlank.game("REASONS", consoles: %i[gba]) do
      screen :tiled
      tiles = [Tile.new(1), Tile.new(3)]
      at = 0
      game_loop do
        at = (at + 1) & 1
        tiles[at].seen += 1
        draw_number tiles[at].seen, 10, 10, :white
      end
    end)

    refute(lines.any? { |line| line.include?("room") && line.match?(/Reasons::(Size|Spot)/) }, lines.join("\n"))
  end

  def test_a_name_the_game_changes_is_given_as_the_reason
    game = VBlank.game("REASONS", consoles: %i[gba]) do
      screen :tiled
      turn = 0
      game_loop do
        turn += 1
        draw_number turn, 10, 10, :white
      end
    end

    first, last, *rest = reading_lines(game)

    assert_match(/\[reading\] 1: \d+\.\d s CPU\. Read again for names the game changes: turn\z/, first)
    assert_match(/\[reading\] 2: \d+\.\d s CPU\. Found nothing new\z/, last)
    assert_empty rest
  end

  def test_a_read_past_the_end_of_an_array_tested_for_nil_is_given_as_the_reason
    game = VBlank.game("REASONS", consoles: %i[gba]) do
      screen :tiled
      items = [1, 2, 3]
      at = seen = 0
      game_loop do
        at += 1
        seen += 1 if items[at & 7]
        draw_number seen, 10, 10, :white
      end
    end

    lines = reading_lines(game)

    assert(lines.any? { |line| line.include?("reads past an Array's end that give nil: 1") }, lines.join("\n"))
    assert_match(/Found nothing new\z/, lines.last)
  end

  def test_a_nil_test_of_a_sprite_to_play_is_given_as_the_reason
    game = VBlank.game("REASONS", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      me = nil
      func(:make) { me = sprite :dot, at: [0, 4] }
      func :look do
        if me
          me.x += 1
        else
          seen += 1
        end
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 2
        draw_number seen, 10, 10, :white
      end
    end

    lines = reading_lines(game)

    assert(lines.any? { |line| line.include?("nil tests of sprites to play: 1") }, lines.join("\n"))
  end
end
