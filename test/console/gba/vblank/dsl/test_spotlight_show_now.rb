# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "differential"
require "midpoint_circle"

# The game whose loop waits for frames under a shaped light, kept once for the console's own
# count of it (test/lowering/gba/vblank/dsl/test_spotlight_show_now_cartridge.rb).
module SpotlightShowNowGames
  include SharedConstants
  include CompiledProgram

  # A white room under a shaped light, whose loop opens the light three times a turn, waiting for
  # the next frame after each, and counts its turns and its waits.
  private def loop_waiting_under_a_shaped_light
    compiled_program do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 10, dark: 100
      # `var`: nothing writes it, and a plain number would be a constant.
      loops = var :shape_loops, 2
      light.shape do |row|
        # `var`: declared inside a shape's block, which runs for every row.
        steps = var :shape_steps, 0
        repeat(loops) { steps += 1 }
        light.circle(row) + steps - 2
      end
      waited = 0
      turns = 0
      game_loop do
        turns += 1
        repeat(3) do
          light.radius += 5
          waited += 1
          wait_vblank
        end
        light.radius = 10
      end
    end
  end
end

# `light.show_now`: the light as it stands, on the picture being drawn rather than the next one.
# A light's rows are otherwise worked out in the gap before a frame, so a change made during a
# pass shows a picture later, the way a sprite's place does. A game that copies its rows to the
# display while the picture is being drawn — The Minish Cap opening its circle — shows the first
# one on the frame it asks for it, and this is how a game says that.
class TestSpotlightShowNow < Minitest::Test
  include Differential
  include MidpointCircle
  include SpotlightShowNowGames

  OPENS = 5

  # A white room under a light that starts shut and black, whose loop counts its turns and opens
  # the light to 4 on turn OPENS, then 4 more each turn; with +now+ it shows the first at once.
  private def opening_game(now:)
    compiled_program do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 0, dark: 100
      turn = 0
      game_loop do
        turn += 1
        light.radius += 4 if turn > OPENS
        if turn == OPENS
          light.radius = 4
          light.show_now if now
        end
      end
    end
  end

  # Each row's lit span on every picture: entry n is read at the end of turn n.
  private def pictures(program, frames)
    seen = []
    run = game_player
    run.each_vblank { seen << lit_spans(run.screen) }
    run.run(program, frames: frames)
    seen
  end

  private def shut = Array.new(HEIGHT)

  def test_a_light_shown_now_is_on_the_picture_of_the_turn_that_changed_it
    seen = pictures(opening_game(now: true), OPENS + 3)

    assert_same_spans shut, seen[OPENS - 1], "the turn before"
    assert_same_spans game_circle_spans(120, 80, 4), seen[OPENS], "the turn it opens"
    assert_same_spans game_circle_spans(120, 80, 4), seen[OPENS + 1], "the turn after, drawn from the turn it opened"
    assert_same_spans game_circle_spans(120, 80, 8), seen[OPENS + 2], "and on a picture behind from there"
  end

  def test_without_show_now_the_light_shows_on_the_next_picture
    seen = pictures(opening_game(now: false), OPENS + 2)

    assert_same_spans shut, seen[OPENS], "the turn it opens"
    assert_same_spans game_circle_spans(120, 80, 4), seen[OPENS + 1], "the turn after"
  end

  def test_the_console_and_every_other_backend_show_it_on_the_same_picture
    assert_backends_agree(opening_game(now: true), frames: [OPENS - 1, OPENS, OPENS + 1, OPENS + 2], name: "SHOWNOW")
  end

  # Shown now inside a counted loop, the light's own working out — a loop of its own here — leaves
  # the outer loop's count alone: the loop makes all its passes, and the light it sets after
  # them is the size that count says.
  def test_showing_the_light_now_inside_a_loop_keeps_the_loops_count
    counted_program = compiled_program do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 10, dark: 100
      # `var`: nothing writes it, and a plain number would be a constant.
      loops = var :shape_loops, 2
      light.shape do |row|
        # `var`: declared inside a shape's block, which runs for every row.
        steps = var :shape_steps, 0
        repeat(loops) { steps += 1 }
        light.circle(row) + steps - 2
      end
      passes = 0
      game_loop do
        passes = 0
        repeat(3) do
          passes += 1
          light.radius = passes * 10
          light.show_now
        end
      end
    end
    seen = pictures(counted_program, 4)

    assert_same_spans game_circle_spans(120, 80, 30), seen[3], "three passes make a radius of 30"
    assert_backends_agree(counted_program, frames: [3, 4], name: "SHOWLOOP")
  end

  # ...and so does the gap between frames, where the same working out runs: a loop that waits for
  # the next frame inside itself makes all its passes. (The console's own count of its turns and
  # waits, read in the emulator, is in
  # test/lowering/gba/vblank/dsl/test_spotlight_show_now_cartridge.rb.)
  def test_a_loop_waiting_for_frames_keeps_its_count_under_a_shaped_light
    assert_backends_agree(loop_waiting_under_a_shaped_light, frames: 2..8, name: "WAITLOOP")
  end

  # The frames above are paired one for one with the console's (Pictures#waits_inside_passes?).
  # That pairing cannot slip a frame unseen where the interpreter's picture is a different one on
  # every frame: a console a frame off would then differ on every frame it was read.
  def test_the_waiting_loop_shows_a_different_picture_on_every_frame
    program = loop_waiting_under_a_shaped_light
    pictures = (1..14).map { |frame| VBlank::IR::Backends::Reference.new.run(program, frames: frame).screen.shown }

    pictures.each_cons(2).with_index(1) do |(earlier, later), frame|
      refute_equal earlier, later, "frames #{frame} and #{frame + 1} show the same picture"
    end
  end

  # A scene that sees through a layer has the light off. The scene after it shows the light now
  # on its first pass, and every backend shows it on the same picture; a scene the light is off
  # in shows nothing however often it asks.
  def test_showing_the_light_now_as_a_scene_takes_turns_with_it
    taking_turns_program = compiled_program do
      screen :tiled
      layers :ground, :water
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 32 }
      light = spotlight at: [120, 80], radius: 30, dark: 100
      mode = 0
      turn = 0
      scene(:title) do
        layer(:water, transparency: 50) { background :pond, tiles: :set, map: ["#" * 32] * 32 }
        light.show_now
      end
      scene(:playing) { light.show_now }
      game_loop do
        turn += 1
        mode = 1 if turn == OPENS
        call({ 0 => :title, 1 => :playing }, number: :mode)
      end
    end

    assert_backends_agree(taking_turns_program, frames: (OPENS - 1..OPENS + 2), name: "SHOWTURNS")
  end
end
