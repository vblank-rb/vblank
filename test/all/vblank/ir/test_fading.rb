# frozen_string_literal: true

require "test_helper"

# Which part of the display a fade to black or white uses.
#
# There are two ways to darken a whole picture on this console and a game gets one of
# them, decided here rather than in either backend, so the ROM and the headless
# interpreter cannot drift apart about it. What the two look like is asserted where the
# picture is — `test/all/vblank/builder/test_layer_transparency.rb`. This file is the
# rule: four decisions, each in the words somebody would ask them in.
class TestFading < Minitest::Test
  private def program(&block)
    b = Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  private def fading(prog) = VBlank::IR::Fading.resolve(prog)

  private def fades(prog) = prog.walk.select { |node| node.kind == :fade }

  # A red floor with a white pane over it, the pane's layer half see-through, and a fade
  # written either over the whole screen or placed under the badge on top.
  private def see_through_program(under: nil, transparency: 50)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:front, "#" => :white) { tile }
      image(:badge, "#" => :green) { tile }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass, :ui
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
      # :worked_out asks for an amount the game computes, which is the case nothing at
      # build time can settle — a number the game changes, the way fog that thickens is written.
      # The layer is handed the number itself: a copy of it would be a constant.
      mist = 100
      pane = -> { background :pane, tiles: :frontset, map: Array.new(20) { "#" * 20 } }
      if transparency == :worked_out
        layer(:glass, transparency: mist, &pane)
      else
        layer(:glass, transparency: transparency, &pane)
      end
      layer(:ui) { sprite :badge, at: [200, 8] }
      game_loop do
        mist -= 1 if pressed(:a) # a write, so that mist is a number the game keeps
        under ? fade(:black, 60, under: under) : fade(:black, 60)
      end
    end
  end

  # The same tiled game with nothing see-through in it at all.
  private def plain_tiled_program
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      tiles :backset, "#" => :back
      background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 }
      game_loop { fade :black, 60 }
    end
  end

  private def bitmap_program(tear_free:)
    program do
      screen :bitmap, tear_free: tear_free
      clear_screen :red
      game_loop { fade :black, 60 }
    end
  end

  # Decision one: a fade walks the colours exactly when there is a layer to keep.
  #
  # Walking them is not free — it is a blend per colour the game declared, on each frame
  # the fade moves — where the display's own blend is free however much is on screen. So
  # a game that has nothing to see through keeps the free one, and the picture it draws
  # is the same either way, so nothing about that choice reaches the author.
  def test_a_fade_walks_the_colours_when_there_is_a_see_through_layer_to_keep
    prog = see_through_program

    assert fading(prog).palette_walk?(fades(prog).first)
  end

  def test_a_fade_keeps_the_free_blend_when_there_is_nothing_to_see_through
    prog = plain_tiled_program

    refute fading(prog).palette_walk?(fades(prog).first)
  end

  def test_a_game_with_nothing_to_see_through_has_no_colours_to_walk_at_all
    refute_predicate fading(plain_tiled_program), :any_fade_walks_palette?
  end

  # A layer declared see-through and then fixed at nothing is solid, so there is nothing
  # behind it to keep and walking the colours would buy a picture nobody can tell from the
  # free fade. Worth its own test because the declaration is what a reader notices, and
  # naming the layer is the easy thing to key the whole decision off.
  def test_a_layer_that_is_see_through_by_nothing_does_not_buy_the_walk
    prog = see_through_program(transparency: 0)

    refute fading(prog).palette_walk?(fades(prog).first)
  end

  # ...and an amount the game works out does buy it, because nothing at build time knows
  # what it will be and it is not 0 for long if it was worth writing.
  def test_a_layer_as_see_through_as_the_game_works_out_buys_the_walk
    prog = see_through_program(transparency: :worked_out)

    assert fading(prog).palette_walk?(fades(prog).first)
  end

  # Decision two: neither bitmap screen changes.
  #
  # Seeing through a layer needs a tiled screen, so a bitmap screen never has anything
  # for a fade to protect. The tear-free one is the one worth asserting: it does draw
  # through a colour table, so it is the screen somebody would expect to change, and it
  # does not.
  def test_a_plain_bitmap_screen_fades_the_way_it_always_did
    prog = bitmap_program(tear_free: false)

    refute fading(prog).palette_walk?(fades(prog).first)
  end

  def test_a_tear_free_bitmap_screen_fades_the_way_it_always_did_too
    prog = bitmap_program(tear_free: true)

    refute fading(prog).palette_walk?(fades(prog).first)
  end

  # Decision three: a fade placed in the stack keeps the display's blend.
  #
  # Being placed is the one thing only the blend unit can do — the console hides a
  # brightness change from the layers in front of a line, where a table of colours is
  # read by everything that draws and has no notion of who is reading it. So this fade
  # still trades the layer away, which is what the guardrail is left warning about.
  def test_a_fade_placed_in_the_stack_keeps_the_blend
    placed = see_through_program(under: :ui)

    refute fading(placed).palette_walk?(fades(placed).first)
  end

  def test_a_placed_fade_is_the_one_the_game_is_warned_about
    placed = see_through_program(under: :ui)

    assert_equal fades(placed), fading(placed).blend_fades
  end

  def test_a_whole_screen_fade_leaves_nothing_to_warn_about
    assert_empty fading(see_through_program).blend_fades
  end

  # Decision four: a fade that asks for finer steps walks the colours wherever there is a
  # table to walk.
  #
  # An amount with a fraction is the asking. The display counts in sixteenths, so a long
  # fade on it changes every other frame; a walk counts in 256ths. Nothing about a
  # see-through layer comes into this one.
  private def finely_faded(screen_kind, tear_free: false, under: nil)
    tile = SOLID_TILE
    program do
      screen_kind == :tiled ? screen(:tiled) : screen(:bitmap, tear_free: tear_free)
      if screen_kind == :tiled
        image(:back, "#" => :red) { tile }
        image(:badge, "#" => :green) { tile }
        tiles :backset, "#" => :back
        layers :world, :ui
        layer(:world) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
        layer(:ui) { sprite :badge, at: [200, 8] }
      else
        clear_screen :red
      end
      level = 60.0
      game_loop do
        level += 0.5 if pressed(:a) # a write, so that level is a number the game keeps
        fade :black, level, under: under
      end
    end
  end

  def test_a_fraction_walks_the_colours_on_a_tiled_screen
    prog = finely_faded(:tiled)

    assert fading(prog).palette_walk?(fades(prog).first)
    assert_predicate fading(prog), :fine_palette_fade?
  end

  def test_a_fraction_walks_the_colours_on_the_tear_free_screen
    prog = finely_faded(:bitmap, tear_free: true)

    assert fading(prog).palette_walk?(fades(prog).first)
  end

  def test_a_fraction_keeps_the_display_fade_on_the_plain_bitmap_screen
    prog = finely_faded(:bitmap)

    refute fading(prog).palette_walk?(fades(prog).first)
    refute_predicate fading(prog), :fine_palette_fade?
  end

  def test_a_placed_fade_keeps_the_display_steps_and_is_named
    prog = finely_faded(:tiled, under: :ui)

    refute fading(prog).palette_walk?(fades(prog).first)
    assert_equal fades(prog), fading(prog).kept_coarse
  end
end
