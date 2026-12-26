# frozen_string_literal: true

require "test_helper"

# The HUD games these tests play, shared with the Advance's cartridge's tests
# (test/lowering/gba/vblank/builder/test_tiled_text_cartridge.rb).
module TiledTextGames
  include SharedConstants

  Fonts = VBlank::Graphics::Fonts

  # Build a tiled program that declares some HUD text once, then loops one frame and
  # halts (long enough for the sprites to be composited).
  private def hud_program(&declare)
    b = Builder.new
    b.instance_eval do
      screen :tiled
      instance_eval(&declare)
      game_loop do
        wait_vblank
        halt
      end
    end
    b.finalize_program
    b.program
  end

  # A prompt that flips on and off every frame: shown while `blink` is 1, gone while
  # it's 0, with a second label beside it that named no condition and therefore never
  # goes away (so "gone" reads as this glyph, not as a blank screen).
  private def blinking_prompt_program
    b = Builder.new
    b.instance_eval do
      screen :tiled
      blink = 1
      state = 0
      draw_text "A", 100, 20, :white # always on: the control
      # Declared once, in a scene the loop dispatches (one nothing dispatches is built every pass).
      scene :prompt do
        draw_text "B", 140, 20, :white if blink == 1 # only while blink is 1
      end
      game_loop do
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :prompt }, number: state)
        if blink == 1
          blink = 0
        else
          blink = 1
        end
      end
    end
    b.finalize_program
    b.program
  end
end

# Tiled-mode text & numbers: on a `screen :tiled` there's no framebuffer, so
# draw_text / draw_number render each glyph as a little hardware sprite the console
# composites over the game. The surface is the same as bitmap mode, with one rule —
# declare it once, above the game loop, because (like a sprite) it's redrawn for you
# every frame and a live number updates itself from its variable. These assert the
# observable result: the right glyph lands in the right place, the number tracks its
# variable, leading zeros blank out — on the interpreter oracle and on real hardware.
#
# The same text on the Advance's cartridge, read in the emulator, is in
# test/lowering/gba/vblank/builder/test_tiled_text_cartridge.rb.
#
# The `var` lines in this file stay: the trees are hand-built, and a number is drawn by its `var`
# name.
#
# The `var` lines in this file stay: `draw_number :score` reads a number by its name, and a
# plain number that no loop writes is not one the game keeps.
class TestTiledText < Minitest::Test
  include VBlank::Console::Hardware
  include TiledTextGames

  WHITE = Color.resolve(:white)

  # Assert the glyph for +char+ of the default font is painted in +color+ at origin
  # (gx, gy) on +screen+: every lit pixel of the glyph is that color. Reading the font
  # itself keeps this independent of the exact glyph shape.
  private def assert_glyph(screen, char, gx, gy, color)
    lit = []
    Fonts.get(:default).each_pixel(char) { |dx, dy| lit << [dx, dy] }
    refute_empty lit, "the font should have a glyph for #{char.inspect}"
    lit.each do |dx, dy|
      assert_equal color, screen.pixel(gx + dx, gy + dy),
                   "glyph #{char.inspect} pixel (#{dx},#{dy}) should be painted at (#{gx + dx},#{gy + dy})"
    end
  end

  def test_draw_text_paints_its_glyphs_as_sprites
    prog = hud_program { draw_text "AB", 100, 20, :white }
    s = game_player.run(prog, frames: 3).screen
    assert_glyph(s, "A", 100, 20, WHITE)
    assert_glyph(s, "B", 100 + Fonts.get(:default).cell_w, 20, WHITE) # one cell over
  end

  def test_a_live_number_shows_its_variables_value
    prog = hud_program do
      var :score, 7
      draw_number :score, 100, 20, :white, digits: 1
    end
    s = game_player.run(prog, frames: 3).screen
    assert_glyph(s, "7", 100, 20, WHITE)
  end

  def test_a_two_digit_number_places_both_digits
    prog = hud_program do
      var :score, 42
      draw_number :score, 100, 20, :white, digits: 2
    end
    s = game_player.run(prog, frames: 3).screen
    cell = Fonts.get(:default).cell_w
    assert_glyph(s, "4", 100, 20, WHITE)
    assert_glyph(s, "2", 100 + cell, 20, WHITE)
  end

  def test_leading_zeros_are_blank_not_drawn
    prog = hud_program do
      var :score, 5
      draw_number :score, 100, 20, :white, digits: 3 # shows "  5"
    end
    s = game_player.run(prog, frames: 3).screen
    cell = Fonts.get(:default).cell_w
    # The ones column (third) shows 5; the two leading columns are blank — no white
    # pixel anywhere in their 8x8 boxes.
    assert_glyph(s, "5", 100 + 2 * cell, 20, WHITE)
    # A blank column draws nothing in its own advance width. (The 8x8 glyph sprites
    # overlap the narrower advance, so we check only this column's own `cell` pixels —
    # past that we'd be reading the neighbouring digit's sprite.)
    [0, 1].each do |col|
      box = (0...8).flat_map { |dy| (0...cell).map { |dx| s.pixel(100 + col * cell + dx, 20 + dy) } }
      refute_includes box, WHITE, "leading column #{col} should be blank"
    end
  end

  def test_a_live_number_updates_itself_each_frame
    # No per-frame draw call: the number is declared once and its digit sprite reads
    # the variable every frame. Increment past 9 and halt; the last composited frame
    # must show the current value.
    b = Builder.new
    b.instance_eval do
      screen :tiled
      score = 0
      draw_number score, 100, 20, :white, digits: 1
      game_loop do
        wait_vblank            # composites the score's current digit
        score += 1
        halt if score == 6     # after this frame's present showed 6-1... see below
      end
    end
    b.finalize_program
    s = game_player.run(b.program, frames: 10).screen
    # Frame N presents score, then adds 1; it halts the frame it presents 5 then makes 6.
    # That is where the Advance's picture is left, a pass behind; the Color's shows the 6
    # the last pass made (Testing#framework_drawing_lag).
    assert_glyph(s, (6 - framework_drawing_lag).to_s, 100, 20, WHITE)
  end

  # An item of a plain Ruby Array is followed as a variable is: each frame shows what the item
  # holds then, whether its index is written in the program or worked out by the game.
  def test_a_live_number_follows_an_item_of_an_array
    prog = plain_ruby_program do
      screen :tiled
      shown = Array.new(3, 0)
      at = 0
      item_one = 0
      chosen = 0
      draw_number item_one, 100, 20, :white, digits: 1
      draw_number chosen, 120, 20, :white, digits: 1
      game_loop do
        shown[1] = 7
        shown[2] = 4
        at = 2
        item_one = shown[1]
        chosen = shown[at]
      end
    end
    s = game_player.run(prog, frames: 3).screen
    assert_glyph(s, "7", 100, 20, WHITE)
    assert_glyph(s, "4", 120, 20, WHITE)
  end

  # A number's digits are worked out again only as it changes, so one that changed while it was not
  # on screen is worked out as it comes back.
  def test_a_live_number_that_changed_while_hidden_comes_back_showing_it
    b = Builder.new
    b.instance_eval do
      screen :tiled
      score = 12
      shown = 1
      passes = 0
      state = 0
      scene :hud do
        draw_number score, 100, 20, :white, digits: 2 if shown == 1
      end
      game_loop do
        state = 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :hud }, number: state)
        passes += 1
        shown = 0 if passes == 2
        score = 34 if passes == 4
        shown = 1 if passes == 6
      end
    end
    b.finalize_program
    prog = b.program
    s = game_player.run(prog, frames: 10).screen
    assert_glyph(s, "3", 100, 20, WHITE)
    assert_glyph(s, "4", 100 + Fonts.get(:default).cell_w, 20, WHITE)
  end

  # Two numbers of one digit count, changing apart: each shows its own digits.
  def test_two_numbers_of_one_digit_count_each_show_their_own
    program = plain_ruby_program do
      screen :tiled
      score = 1234
      lives = 9
      passes = 0
      draw_number score, 100, 20, :white, digits: 4
      draw_number lives, 100, 40, :white, digits: 4
      game_loop do
        passes += 1
        score = 5678 if passes == 3
        lives = 42 if passes == 5
      end
    end

    assert_reads(program, "5678", 100, 20, frames: 10)
    assert_reads(program, "42", 100 + (2 * Fonts.get(:default).cell_w), 40, frames: 10)
  end

  # A column a number has not reached is not worked out, and it shows the space again once the
  # number has shrunk, though the other number of its kind fills the column.
  def test_a_number_that_shrinks_blanks_the_columns_it_no_longer_reaches
    program = plain_ruby_program do
      screen :tiled
      big = 9876
      small = 1234
      passes = 0
      draw_number big, 100, 20, :white, digits: 4
      draw_number small, 100, 40, :white, digits: 4
      game_loop do
        passes += 1
        small = 7 if passes == 3
        big += 1 if passes == 3
      end
    end

    screen = game_player.run(program, frames: 8).screen
    cell = Fonts.get(:default).cell_w
    assert_reads(program, "7", 100 + (3 * cell), 40, frames: 8)
    blank = (0...(3 * cell)).flat_map { |dx| (0...8).map { |dy| screen.pixel(100 + dx, 40 + dy) } }
    refute_includes blank, WHITE, "the three columns 7 does not reach are blank"
  end

  # A further number of a digit count already drawn works its digits out where the others do,
  # rather than carrying the divisions of its own.
  def test_numbers_of_one_digit_count_share_their_working_out
    divisions = [2, 4].map do |count|
      program = plain_ruby_program do
        screen :tiled
        score = 0
        count.times { |at| draw_number score, 8, 8 + (at * 8), :white, digits: 4 }
        game_loop { score += 1 }
      end
      program.walk.count { |node| node.kind == :binop && %i[/ %].include?(node.op) }
    end

    assert_equal divisions.first, divisions.last
  end

  def test_a_live_number_follows_an_item_of_a_list_of_bytes_and_one_of_halves
    program = plain_ruby_program do
      screen :tiled
      bytes = list :bytes, capacity: 1, width: :byte
      halves = list :halves, capacity: 1, width: :half
      bytes.push 5
      halves.push 300
      passes = 0
      draw_number bytes[0], 100, 20, :white, digits: 3
      draw_number halves[0], 100, 40, :white, digits: 4
      game_loop do
        passes += 1
        if passes == 3
          bytes[0] = 117
          halves[0] = 1234
        end
      end
    end

    assert_reads(program, "117", 100, 20, frames: 8)
    assert_reads(program, "1234", 100, 40, frames: 8)
  end

  def test_a_number_named_by_a_symbol_is_worked_out_again_as_it_changes
    program = plain_ruby_program do
      screen :tiled
      score = 3
      passes = 0
      draw_number :score, 100, 20, :white, digits: 1
      game_loop do
        passes += 1
        score = 8 if passes == 3
      end
    end

    assert_reads(program, "8", 100, 20, frames: 8)
  end

  # A saved number is loaded as the game boots, and its digits are worked out from what was loaded.
  def test_a_saved_number_shows_after_a_power_cycle
    program = plain_ruby_program do
      screen :tiled
      high = save_var :high_score, 0
      draw_number high, 100, 20, :white, digits: 2
      game_loop { high = 42 if held(:a) }
    end
    store = SaveImage.new
    game_player(save: store).hold(:a).run(program, frames: 4)

    assert_reads(program, "42", 100, 20, frames: 3, player: game_player(save: store))
  end

  # The characters of +text+ stand from (+x+, +y+) in the default font, one cell apart.
  private def assert_reads(program, text, x, y, frames:, player: game_player)
    screen = player.run(program, frames: frames).screen
    text.each_char.with_index { |char, at| assert_glyph(screen, char, x + (at * Fonts.get(:default).cell_w), y, WHITE) }
  end

  # A game block built as a game is, on the compiler.
  private def plain_ruby_program(&game)
    VBlank::Cartridge::EvaluatedGame.new(VBlank.game_block(game)).program
  end

  # --- text declared under a condition: a blinking prompt ---
  #
  # A tiled glyph is not painted where the call sits — it is a sprite the console
  # redraws every frame from a list settled at build time — so an `if` around the
  # call has to reach the glyph itself, or a prompt written to blink stands still.

  # The first frame shows `blink` as 1 where the text is drawn from the pass before, and as 0
  # where it is drawn from the pass just ended (Testing#framework_drawing_lag).
  private def frames_on_and_off = framework_drawing_lag == 1 ? [1, 2] : [2, 1]

  def test_text_under_a_condition_is_shown_only_while_it_holds
    on_frames, off_frames = frames_on_and_off
    on = game_player.run(blinking_prompt_program, frames: on_frames).screen
    off = game_player.run(blinking_prompt_program, frames: off_frames).screen

    assert_glyph(on, "A", 100, 20, WHITE)
    assert_glyph(on, "B", 140, 20, WHITE)
    assert_glyph(off, "A", 100, 20, WHITE) # the unconditional label stays
    refute_glyph(off, "B", 140, 20, WHITE) # ...the conditional one has gone
  end

  # The other side of the same test: a declaration in the `else` shows when the
  # condition is false.
  def test_text_in_an_else_is_shown_while_the_condition_is_false
    b = Builder.new
    b.instance_eval do
      screen :tiled
      blink = 1
      state = 0
      scene :prompt do
        if blink == 1
          draw_text "A", 100, 20, :white
        else
          draw_text "B", 140, 20, :white
        end
      end
      game_loop do
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :prompt }, number: state)
        if blink == 1
          blink = 0
        else
          blink = 1
        end
      end
    end
    b.finalize_program
    prog = b.program

    on_frames, off_frames = frames_on_and_off
    first = game_player.run(prog, frames: on_frames).screen
    second = game_player.run(prog, frames: off_frames).screen

    assert_glyph(first, "A", 100, 20, WHITE)
    refute_glyph(first, "B", 140, 20, WHITE)
    refute_glyph(second, "A", 100, 20, WHITE)
    assert_glyph(second, "B", 140, 20, WHITE)
  end

  # No lit pixel of +char+'s glyph is painted in +color+ at (gx, gy) — the negative of
  # #assert_glyph, for a glyph that should not be on screen at all.
  private def refute_glyph(screen, char, gx, gy, color)
    Fonts.get(:default).each_pixel(char) do |dx, dy|
      refute_equal color, screen.pixel(gx + dx, gy + dy),
                   "glyph #{char.inspect} pixel (#{dx},#{dy}) should NOT be painted at (#{gx + dx},#{gy + dy})"
    end
  end

  # --- friendly guardrails ---

  def test_declaring_tiled_text_inside_the_loop_is_a_friendly_error
    err = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :tiled
        game_loop do
          wait_vblank
          draw_text "HI", 10, 10, :white # wrong: inside the loop
        end
      end
    end
    assert_match(/once, above your game_loop/, err.message)
  end

  # A number written in the program in a font of pictures is drawn as its digits' pictures, by the
  # steps that draw text. The message names the verb the game wrote.
  def test_a_fixed_number_in_a_font_of_pictures_inside_the_loop_is_named_as_draw_number
    err = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :tiled
        ("0".."9").each { |digit| image(:"digit_#{digit}", "#" => :red) { (["#" * 8] * 8).join("\n") } }
        font :numerals, pictures: ("0".."9").to_h { |digit| [digit, :"digit_#{digit}"] }
        game_loop do
          draw_number 42, 10, 10, font: :numerals, digits: 2
        end
      end
    end
    assert_match(/Call draw_number once/, err.message)
  end

  def test_a_live_number_needs_a_variable_not_an_expression
    err = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :tiled
        hp = 10
        draw_number hp - 1, 10, 10, :white # an expression can't be tracked per frame
        game_loop do
          hp += 1 if pressed(:a) # a write, so that hp is a number the game keeps
        end
      end
    end
    assert_match(/follows a variable/, err.message)
    assert_match(/The number at test_tiled_text\.rb:\d+ is a working-out/, err.message, "it says where, early")
    assert_match(/Then draw `shown`\.\z/, err.message, "and ends on the fix")
  end

  # Every way a game makes a variable counts: `save_var` and `roll` make one by name, as `var` does.
  def test_a_live_number_follows_a_saved_variable
    prog = hud_program do
      save_var :high, 4
      draw_number :high, 100, 20, :white, digits: 1
    end
    assert_glyph(game_player.run(prog, frames: 3).screen, "4", 100, 20, WHITE)
  end

  def test_a_live_number_follows_a_rolled_variable
    prog = hud_program do
      roll :lives, 3..3
      draw_number :lives, 100, 20, :white, digits: 1
    end
    assert_glyph(game_player.run(prog, frames: 3).screen, "3", 100, 20, WHITE)
  end

  def test_a_live_number_follows_a_variable_made_after_it
    prog = hud_program do
      draw_number :lives, 100, 20, :white, digits: 1
      var :lives, 5
    end
    assert_glyph(game_player.run(prog, frames: 3).screen, "5", 100, 20, WHITE)
  end

  # A name no variable has would be a variable of its own that starts at 0 and that nothing changes,
  # so the number would show 0 all game.
  def test_a_live_number_named_for_no_variable_is_refused
    err = assert_raises(ArgumentError) do
      hud_program { draw_number :lives, 100, 20, :white, digits: 1 }
    end
    assert_match(/no variable named :lives/, err.message)
    assert_match(/test_tiled_text\.rb:\d+/, err.message, "it says where")
  end
end
