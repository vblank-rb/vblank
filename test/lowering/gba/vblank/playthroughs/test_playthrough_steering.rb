# frozen_string_literal: true

require "test_helper"
require "stringio"

# A script that chooses its presses from the game. The prize here jumps about by itself, so what to
# press depends on where it is on that frame, and no list of presses written down beforehand could
# catch it. A steering script catches it three times, and the tape it wrote does it again with no
# block at all.
class TestPlaythroughSteering < Minitest::Test
  private def prize_game(console = :gba)
    VBlank.build("PRIZE", console: console, out: StringIO.new, err: StringIO.new, plain_ruby: :compiled) do
      screen :tiled
      image(:dot, "#" => :white) { (["#" * 8] * 8).join("\n") }
      hero = sprite :dot, at: [0, 8]
      ticks = var :ticks, 0
      me = var :me, 0
      prize = var :prize, 7
      caught = var :caught, 0
      game_loop do
        ticks += 1
        me += 1 if held(:right)
        me -= 1 if held(:left)
        if me == prize
          caught += 1
          prize = ((prize * 7) + ticks) % 31
        end
        hero.move_to me, 8
      end
    end
  end

  private def catching
    VBlank.playthrough "catch three" do
      steer "catch the prize three times", within: 500 do |game|
        # Before the first frame, memory holds what it held at power-on: all ones on the Color.
        next [] unless game.game_started?
        next :done if game.var(:caught) >= 3

        if game.var(:me) < game.var(:prize) then [:right]
        elsif game.var(:me) > game.var(:prize) then [:left]
        else []
        end
      end
      moment :caught
    end
  end

  def test_a_steered_script_plays_a_game_that_moves_by_itself_to_its_end
    played = catching.play(prize_game)

    assert_equal 3, played.game.var(:caught)
    assert_equal played.moments[:caught], played.frames
  end

  # The point of a tape: it needs no block and no reader, and ends where the script ended.
  def test_the_tape_of_a_steered_script_plays_back_the_same
    rom = prize_game
    played = catching.play(rom)
    again = VBlank::Playthroughs::Tape.parse(played.tape.to_s).play(rom)

    assert_equal played.frames, again.frames
    assert_equal played.moments, again.moments
    assert_equal played.pictures, again.pictures
    %i[me prize caught ticks].each { |name| assert_equal played.game.var(name), again.game.var(name), name }
  end

  def test_it_works_on_the_color
    assert_equal 3, catching.play(prize_game(:gbc)).game.var(:caught)
  end

  # Buttons answered are held for one frame: a frame is not a trip round the game's loop.
  def test_the_buttons_are_held_for_one_frame
    played = VBlank.playthrough("one frame") do
      steps = 0
      steer "move four frames" do
        steps += 1
        steps > 4 ? :done : [:right]
      end
    end.play(prize_game)

    assert_equal 4, played.frames
    assert_equal [[1..4, [:right]]], played.tape.presses_within(1..4).map { |stretch| [stretch.frames, stretch.buttons] }
  end

  # A count kept beside a steer starts again on every playing: the same playthrough played twice
  # walks as far each time.
  private def walk_ten
    VBlank.playthrough("walk ten") do
      walked = 0
      steer "walk ten frames" do
        walked += 1
        walked > 10 ? :done : [:right]
      end
    end
  end

  def test_a_count_kept_beside_a_steer_starts_again_on_each_playing
    walk = walk_ten
    rom = prize_game
    once = walk_ten.play(rom).game.var(:me)

    assert_operator once, :>, 0
    assert_equal [once, once], Array.new(2) { walk.play(rom).game.var(:me) }
  end

  # A comparison plays the first cartridge's lead-in twice, once to learn the presses and once
  # beside the second cartridge. The side-by-side run starts where one playing of it ends, read
  # on the first cartridge and held to what a single playing of the lead-in walks.
  def test_a_comparison_lead_in_that_counts_brings_the_first_cartridge_to_the_same_place
    rom = prize_game
    one_frame = VBlank.playthrough("one frame") do
      wait frames: 1
      moment :looked
    end
    walked = walk_ten.play(rom).game.var(:me)
    as_far = { me: [:me, ->(_game) { walked }] }

    result = one_frame.compare(rom, rom, lead_ins: [walk_ten, nil], readings: as_far, comparing: [:readings])

    refute_predicate result, :drift?, -> { "the first cartridge read #{result.drift.readings.inspect}" }
  end

  def test_a_step_that_never_ends_gives_up_with_its_words_and_a_picture
    never = VBlank.playthrough("no end") { steer("reach the moon", within: 5) { [] } }
    error = assert_raises(VBlank::Playthroughs::GaveUp) { never.play(prize_game) }

    assert_match(/tried to reach the moon/, error.message)
    assert_equal 5, error.frame
    assert_path_exists error.picture
  end

  def test_a_button_the_console_does_not_have_names_the_step
    wrong = VBlank.playthrough("wrong") { steer("jump") { [:x] } }
    error = assert_raises(ArgumentError) { wrong.play(prize_game) }

    assert_match(/steer "jump"/, error.message)
    assert_match(/does not have/, error.message)
  end

  def test_an_answer_that_is_neither_buttons_nor_done_names_the_step
    wrong = VBlank.playthrough("wrong") { steer("jump") { :up } }
    error = assert_raises(ArgumentError) { wrong.play(prize_game) }

    assert_match(/steer "jump"/, error.message)
    assert_match(/list of the buttons/, error.message)
  end

  def test_a_step_with_no_block_is_refused_where_it_is_declared
    error = assert_raises(ArgumentError) { VBlank.playthrough("none") { steer "jump" } }

    assert_match(/has no block/, error.message)
  end
end
