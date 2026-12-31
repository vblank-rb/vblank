# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A spotlight beside something that needs the same part of the display: a see-through
# layer, a fade placed in the stack, a bitmap screen, or no frames to work the light out
# before. Each is refused; a plain fade beside a light is not.
#
# The `var` lines in this file stay: `number: :mode` reads the number by the name it was declared
# with.
class TestIrGuardrailLightCannotShare < Minitest::Test
  include CompiledProgram
  Check = VBlank::IR::Guardrails::Checks::LightCannotShare

  # A tiled room with a light, and +said+ run before the loop. +loop+ false leaves the game
  # with no frames, and +outside+ is the light's (`outside: :nothing` shows nothing outside it).
  private def findings(loop: true, outside: :darkened, &said)
    builder_program = compiled_program do
      screen :tiled
      layers :ground, :water, :ui
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 20 }
      layer(:ui) { sprite :score, at: [8, 8], facing: { right: :tile } }
      spotlight at: [120, 80], radius: 40, outside: outside
      instance_exec(&said) if said
      game_loop { nil } if loop
    end
    Check.new.detect(builder_program)
  end

  def test_a_light_alone_or_beside_a_plain_fade_is_fine
    assert_empty findings
    assert_empty findings { fade :black, 50 }
  end

  def test_a_light_beside_a_see_through_layer_is_an_error
    found = findings do
      layer(:water, transparency: 40) { background :pond, tiles: :set, map: ["#" * 32] * 20 }
    end

    assert_equal [:light_cannot_share], found.map(&:check)
    assert_predicate found.first, :error?
    assert_match(/:water is see-through/, found.first.message)
    assert_match(/outside: :nothing/, found.first.message, "it names the light that can share")
  end

  # A light that shows nothing outside it darkens nothing, so it never asks for the part of the
  # display a see-through layer mixes with, and the two share a screen.
  def test_a_light_that_shows_nothing_outside_it_beside_a_see_through_layer_is_fine
    found = findings(outside: :nothing) do
      layer(:water, transparency: 40) { background :pond, tiles: :set, map: ["#" * 32] * 20 }
    end

    assert_empty found
  end

  # ...and a fade placed in the stack is still refused beside it: the fade keeps some sprites out
  # with a window of its own, which the light's window takes the place of.
  def test_a_light_that_shows_nothing_outside_it_beside_a_placed_fade_is_an_error
    found = findings(outside: :nothing) { fade :black, 50, under: :ui }

    assert_equal [:light_cannot_share], found.map(&:check)
    assert_match(/remove `under: :ui`/, found.first.message)
  end

  def test_a_light_beside_a_placed_fade_is_an_error
    found = findings { fade :black, 50, under: :ui }

    assert_equal [:light_cannot_share], found.map(&:check)
    assert_match(/remove `under: :ui`/, found.first.message)
  end

  # A game of two scenes, :title and :playing, on a tiled screen: +title+ and +playing+ list what
  # each scene does (:water sees through a layer, :iris_out and :iris_in work the light,
  # :placed_fade fades under the ui layer), and +before+ may be :light_showing_nothing_outside.
  private def scene_findings(title:, playing:, before: nil)
    program = VBlank.game("SCENES", consoles: %i[gba]) do
      screen :tiled
      layers :ground, :water, :ui
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 20 }
      spotlight outside: :nothing if before == :light_showing_nothing_outside
      mode = 0
      scene(:title) do
        title.each do |part|
          case part
          when :water then layer(:water, transparency: 40) { background :pond, tiles: :set, map: ["#" * 32] * 20 }
          when :iris_out then iris_out from: 150, by: 4
          when :iris_in then iris_in by: 4, to: 150
          when :placed_fade then fade :black, 50, under: :ui
          end
        end
      end
      scene(:playing) do
        playing.each do |part|
          case part
          when :iris_out then iris_out from: 150, by: 4
          when :placed_fade then fade :black, 50, under: :ui
          end
        end
      end
      game_loop do
        call({ 0 => :title, 1 => :playing }, number: mode)
        mode += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end.program(console: :gba)
    Check.new.detect(program)
  end

  # A scene the light is off in can read a number the light's shape is worked out from, so long as
  # it does not change it: here the number picks which scene runs next.
  def test_a_dark_scene_that_picks_a_scene_by_a_number_of_the_light_does_not_move_it
    program = VBlank.game("PICKS", consoles: %i[gba]) do
      screen :tiled
      layers :ground, :ui
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 20 }
      reach = 40
      light = spotlight at: [120, 80], radius: 40, outside: :nothing
      light.shape { |row| reach - (row - 80).abs }
      scene(:left) { }
      scene(:right) { }
      scene(:title) do
        fade :black, 50, under: :ui
        call({ 0 => :left, 1 => :right }, number: reach)
      end
      scene(:playing) { iris_out from: 150, by: 4 }
      mode = 0
      game_loop do
        call({ 0 => :title, 1 => :playing }, number: mode)
        mode += 1 if pressed(:start)
        reach += 1 if mode == 1
      end
    end.program(console: :gba)

    assert_empty Check.new.detect(program)
  end

  # A game whose light reads the count of frames, with a title scene that sees through the light's
  # stack level and holds a frame. +widens+ has that scene change the light's radius too.
  private def holding_title(widens: false)
    VBlank.game("HOLDS", consoles: %i[gba]) do
      screen :tiled
      layers :ground, :ui
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 20 }
      light = spotlight at: [120, 80], radius: 40, outside: :nothing
      light.shape { |_row| light.radius + (frames_since_power_on & 31) }
      scene(:title) do
        fade :black, 50, under: :ui
        light.radius = 20 if widens
        hold_frame
      end
      scene(:playing) { }
      mode = 0
      game_loop do
        call({ 0 => :title, 1 => :playing }, number: mode)
        mode += 1 if pressed(:start)
      end
    end.program(console: :gba)
  end

  # The screen moves the count of frames on, so a scene the light is off in that holds a frame does
  # not move a light that reads it.
  def test_a_dark_scene_that_holds_a_frame_does_not_move_a_light_that_reads_the_count
    assert_empty Check.new.detect(holding_title)
  end

  # The same scene is still refused where it changes a number of the light's own.
  def test_a_dark_scene_that_holds_a_frame_and_changes_the_radius_is_refused
    refute_empty Check.new.detect(holding_title(widens: true))
  end

  # The display's mixing is set a frame at a time, so a scene that sees through a layer and a
  # scene with the light can take turns with it: the light is off while the first is up.
  def test_a_light_in_one_scene_and_a_see_through_layer_in_another_is_fine
    assert_empty scene_findings(title: [:water], playing: [:iris_out])
  end

  # The same through a whole build, every check and every step of finishing the program
  # included: the switch the build adds to each scene is not the game moving the light.
  def test_a_whole_build_with_the_light_and_a_see_through_layer_in_different_scenes_builds
    rom = VBlank.build("TURNS", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      layers :ground, :water
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 20 }
      mode = 0
      scene(:title) { layer(:water, transparency: 40) { background :pond, tiles: :set, map: ["#" * 32] * 20 } }
      scene(:playing) { iris_out from: 150, by: 4 }
      game_loop do
        call({ 0 => :title, 1 => :playing }, number: mode)
        mode += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end

    refute_nil rom
  end

  def test_a_light_in_one_scene_and_a_placed_fade_in_another_is_fine
    assert_empty scene_findings(title: [:placed_fade], playing: [:iris_out])
  end

  def test_a_scene_that_sees_through_a_layer_and_uses_the_light_is_an_error
    found = scene_findings(title: %i[water iris_out], playing: [])

    assert_equal [:light_cannot_share], found.map(&:check)
    assert_match(/scene :title/, found.first.message)
    assert_match(/:water is see-through/, found.first.message)
  end

  # A scene that sees through a layer and closes a circle that shows nothing outside it: the
  # game's light is declared so before the scenes.
  def test_a_scene_that_sees_through_a_layer_and_closes_a_circle_showing_nothing_outside_is_fine
    found = scene_findings(before: :light_showing_nothing_outside, title: %i[water iris_out], playing: [])

    assert_empty found
  end

  def test_a_whole_build_with_a_see_through_layer_and_a_circle_showing_nothing_outside_builds
    rom = VBlank.build("SHUTS", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      layers :ground, :water
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 20 }
      layer(:water, transparency: 40) { background :pond, tiles: :set, map: ["#" * 32] * 20 }
      spotlight outside: :nothing
      turn = 0
      game_loop do
        turn += 1
        iris_out from: 150, by: 4 if turn == 2
        iris_in by: 4, to: 150 if turn == 90
      end
    end

    refute_nil rom
  end

  def test_a_scene_that_fades_under_a_layer_and_uses_the_light_is_an_error
    found = scene_findings(title: %i[placed_fade iris_in], playing: [])

    assert_equal [:light_cannot_share], found.map(&:check)
    assert_match(/scene :title/, found.first.message)
    assert_match(/remove `under: :ui`/, found.first.message)
  end

  # A fade placed in the stack by the game loop itself, outside every scene, is in force in all of
  # them, the light's scene too.
  def test_a_placed_fade_outside_every_scene_is_an_error
    program = VBlank.game("OUTSIDE", consoles: %i[gba]) do
      screen :tiled
      layers :ground, :ui
      image(:tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :tile
      layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 20 }
      mode = 0
      scene(:playing) { iris_out from: 150, by: 4 }
      game_loop do
        fade :black, 50, under: :ui
        call({ 0 => :playing }, number: mode)
        mode += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end.program(console: :gba)
    found = Check.new.detect(program)

    assert_equal [:light_cannot_share], found.map(&:check)
    assert_match(/remove `under: :ui`/, found.first.message)
  end

  def test_a_light_in_a_game_that_shows_a_bitmap_screen_is_an_error
    found = findings do
      var :mode, 0
      scene(:title) { screen :bitmap }
      call({ 0 => :title }, number: :mode)
    end

    assert_match(/screen :bitmap/, found.map(&:message).join)
  end

  def test_a_light_with_no_frames_is_an_error
    found = findings(loop: false)

    assert_equal [:light_cannot_share], found.map(&:check)
    assert_match(/no `game_loop`/, found.first.message)
  end
end
