# frozen_string_literal: true

require "test_helper"
require "stringio"

# A build reads a game more than once. Its log says for each reading what it took and why the game
# is read again, so a slow build can be told apart from one that reads too often.
class TestReadingReasons < Minitest::Test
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
