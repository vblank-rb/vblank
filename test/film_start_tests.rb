# frozen_string_literal: true

require "tmpdir"

# A press on a film's two sides of one game, the cartridge and the interpreter, moves the game on the
# same frame (Diagnostics::FilmCartridge): the interpreter's side is handed each frame's buttons as
# late as the cartridge's pass acts on them (the reading's BUTTONS_TO_PICTURE_FRAMES). Played by every
# console. Each including test says +console+, and the Genesis's plays the game of sprites
# (#sprite_pressing_game), since its painted picture does not line up in a film.
module FilmPressTests
  FRAMES = 30

  # The film's frames on which A is held, numbered from nought as the film plays them: a press
  # a few frames after the game shows, and held for two.
  PRESS_FRAMES = [12, 13].freeze

  # A square the game paints a pixel further right each pass, and a row lower on each pass A is held.
  private def pressing_game
    VBlank.build("PRESSED", console: console, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      x = var :x, 8
      y = var :y, 16
      game_loop do
        x += 1
        y += 1 if held(:a)
        clear_screen :blue
        draw_rect_at x, y, 8, 8, :red
      end
    end
  end

  # The same with a sprite the framework draws over a background.
  private def sprite_pressing_game
    VBlank.build("PRESSED", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      image(:sea, "." => :blue) { "........\n" * 8 }
      tiles :set, "." => :sea
      background :field, tiles: :set, map: Array.new(32) { "." * 32 }
      dot = sprite :dot, at: [8, 24]
      game_loop do
        dot.x += 1
        dot.y += 1 if held(:a)
      end
    end
  end

  def test_a_press_moves_the_game_on_the_same_frame_on_both_sides
    a = VBlank::IR::Buttons.mask([:a])
    assert_sides_alike_from_first_pass(pressing_game) { |frame| PRESS_FRAMES.include?(frame) ? a : 0 }
  end

  # Every frame's picture on the cartridge's side and the interpreter's, from the frame the
  # interpreter's side first shows the game. The block, if given, answers the buttons held on each
  # frame (IR::Buttons.mask), from nought.
  private def assert_sides_alike_from_first_pass(built, frames: FRAMES)
    Dir.mktmpdir("film-start") do |folder|
      cartridge = VBlank::Diagnostics::FilmCartridge.open(built)
      lowered = VBlank::Diagnostics::FilmCartridge.open(built, lowering: "interpreter")
      pictures = Array.new(frames) do |frame|
        held = block_given? ? yield(frame) : 0
        [cartridge, lowered].map do |side|
          File.binread(side.step(1, keys: held).screenshot(File.join(folder, "frame#{frame}.png")))
        end
      end
      switched_off = pictures.first.last
      first_pass = pictures.index { |_, shown| shown != switched_off }

      refute_nil first_pass, "the interpreter's side never showed the game in #{frames} frames"
      shown = pictures.drop(first_pass)
      assert_equal shown.size, shown.map(&:last).uniq.size, "the game moves every pass, so no two frames look alike"
      shown.each_with_index do |(on_cartridge, on_interpreter), at|
        assert_equal on_cartridge, on_interpreter,
                     "frame #{first_pass + at + 1}: the cartridge and the interpreter show different pictures " \
                     "(the interpreter's side first showed the game on frame #{first_pass + 1})"
      end
    ensure
      cartridge&.close
      lowered&.close
    end
  end
end

# A film's two sides of one game, the cartridge and the interpreter, show the same pass on the same
# frame (Diagnostics::FilmCartridge): the interpreter's side is held back, a switched-off screen, for
# the frames the game's own cartridge takes to start up and show its first pass, on each screen a game
# can start on, and for a game with more to copy as it sets up. Played by each console whose cartridge
# shows the interpreter's pictures pass for pass (not the Genesis, whose cartridge shows a sprite a
# pass later). Each including test says +console+.
#
# Held to what the hold-back means, not to a number: from the frame the interpreter's side first shows
# the game, every frame of the two sides is the same picture. The games move something a pixel every
# pass, so no two passes look alike, and a side a frame early or late fails on its first frame.
module FilmStartTests
  include FilmPressTests

  # Characters for the cells of a map of many distinct tiles.
  CELL_LETTERS = Ractor.make_shareable(("A".."Z").to_a + ("a".."z").to_a + ("0".."9").to_a +
                                       %w[! @ # $ % & * + = ? / < > ~ ^ : ; , -])

  # A sprite moving over a background of 80 distinct tiles on a map 40 cells wide: more to copy before
  # the first pass than #sprite_game, which takes a frame longer to set up on the Color and the Super
  # Nintendo.
  private def big_sprite_game
    letters = CELL_LETTERS
    VBlank.build("BIG", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      kinds = letters.each_with_index.to_h do |letter, at|
        name = :"tile#{at}"
        image(name, "." => :blue, "o" => :green) do
          Array.new(8) { |row| Array.new(8) { |col| ((row * 8) + col + at).to_s(2).count("1").even? ? "." : "o" }.join }.join("\n")
        end
        [letter, name]
      end
      tiles :set, kinds
      background :field, tiles: :set, map: Array.new(32) { |row| Array.new(40) { |col| letters[((row * 40) + col) % letters.size] }.join }
      dot = sprite :dot, at: [8, 24]
      game_loop { dot.x += 1 }
    end
  end

  def test_a_game_with_more_to_set_up_shows_its_first_pass_on_the_same_frame_on_both_sides
    assert_sides_alike_from_first_pass(big_sprite_game)
  end

  # A square the game paints itself, a pixel further right each pass.
  private def painted_game
    VBlank.build("PAINTED", console: console, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      x = var :x, 8
      game_loop do
        x += 1
        clear_screen :blue
        draw_rect_at x, 16, 8, 8, :red
      end
    end
  end

  # A sprite the framework draws for the game, a pixel further right each pass, over a background.
  private def sprite_game
    VBlank.build("SPRITED", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      image(:sea, "." => :blue) { "........\n" * 8 }
      tiles :set, "." => :sea
      background :field, tiles: :set, map: Array.new(32) { "." * 32 }
      dot = sprite :dot, at: [8, 24]
      game_loop { dot.x += 1 }
    end
  end

  def test_a_painted_game_shows_its_first_pass_on_the_same_frame_on_both_sides
    assert_sides_alike_from_first_pass(painted_game)
  end

  def test_a_tiled_game_shows_its_first_pass_on_the_same_frame_on_both_sides
    assert_sides_alike_from_first_pass(sprite_game)
  end

  # Passes a game shows nothing but white before anything moves: more than a second, as a game that
  # starts on a white screen and fades in from it can be.
  STILL_PASSES = 70

  # A white screen for STILL_PASSES passes, the picture a switched-off screen shows, and then a
  # sprite a pixel further right each pass.
  private def late_moving_game
    still = STILL_PASSES
    VBlank.build("LATE", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      image(:snow, "." => :white) { "........\n" * 8 }
      tiles :set, "." => :snow
      background :field, tiles: :set, map: Array.new(32) { "." * 32 }
      dot = sprite :dot, at: [8, 24]
      dot.hide
      passes = var :passes, 0
      game_loop do
        passes += 1
        if passes > still
          dot.show
          dot.x += 1
        end
      end
    end
  end

  def test_a_game_still_for_long_at_its_start_shows_its_first_move_on_the_same_frame_on_both_sides
    assert_sides_alike_from_first_pass(late_moving_game, frames: STILL_PASSES + FRAMES)
  end
end
