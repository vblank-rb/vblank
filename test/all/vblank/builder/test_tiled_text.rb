# frozen_string_literal: true

require "test_helper"

# The HUD games these tests play, shared with the Advance's cartridge's tests
# (test/lowering/gba/vblank/builder/test_tiled_text_cartridge.rb).
module TiledTextGames
  include SharedConstants

  Fonts = VBlank::Graphics::Fonts

  # A game block built as a game is, on the compiler.
  private def plain_ruby_program(&game)
    VBlank::Cartridge::EvaluatedGame.new(VBlank.game_block(game)).program
  end

  # A fixed B beside a count its scene draws and then steps, the scene left out for passes 4 to 8
  # as by a pause.
  private def paused_count_program
    plain_ruby_program do
      screen :tiled
      n = 0
      t = 0
      paused = false
      mode = :count
      scene(:count) do
        draw_text "B", 140, 20, :white
        draw_number n, 100, 20, :white, digits: 1
        n = (n + 1) % 9
      end
      game_loop do
        t += 1
        paused = !paused if t == 4 || t == 9
        call mode unless paused
      end
    end
  end

  # The count the last run of paused_count_program's scene drew, as pass +pass+ ends: it runs on
  # passes 1 to 3 and from pass 9 on.
  private def paused_count(pass)
    runs = pass.clamp(0, 3) + [pass - 8, 0].max
    ((runs - 1) % 9).to_s
  end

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
  # A scene written as a class, with a fixed word beside the count it draws and steps.
  class CountingScene < VBlank::Scene
    def initialize
      @n = 0
    end

    def update
      draw_text "B", 140, 20, :white
      draw_number @n, 100, 20, :white, digits: 1
      @n = (@n + 1) % 9
    end
  end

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

  # --- text declared under a condition: a blinking prompt ---
  #
  # A tiled glyph is not painted where the call sits — it is a sprite the console
  # redraws every frame from a list settled at build time — so an `if` around the
  # call has to reach the glyph itself, or a prompt written to blink stands still.

  # The words show what `blink` was on their own line: 1 on the first pass and 0 on the second,
  # since the game loop changes it after the scene. A console that draws a pass's picture a frame
  # later shows the first pass on the second frame (Testing#framework_drawing_lag).
  private def frames_on_and_off = framework_drawing_lag == 1 ? [2, 3] : [1, 2]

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

  # --- coming back into a scene ---

  # The frame after `frames` frames shows the pass `frames - framework_drawing_lag`. The list is up
  # on passes 1 to 3, the other scene on passes 4 to 8, and the list again from pass 9. `n`
  # changes while the other scene is up.
  LAST_FRAME = 12

  def test_words_do_not_show_the_last_visit_as_their_scene_comes_back
    program = plain_ruby_program do
      screen :tiled
      n = 3
      turn = 0
      mode = :list
      scene(:list) do
        a = n
        draw_text "A", 100, 20, :white if a == 3
        a = 0
      end
      scene(:other) { a = 0 }
      game_loop do
        turn += 1
        mode = :other if turn == 4
        n = 4 if turn == 6
        call mode
        mode = :list if turn == 8
      end
    end

    assert_shows(program) { |pass| "A" if (1..3).cover?(pass) }
  end

  def test_a_number_does_not_show_the_last_visit_as_its_scene_comes_back
    program = plain_ruby_program do
      screen :tiled
      n = 3
      turn = 0
      mode = :list
      scene(:list) do
        a = n
        draw_number a, 100, 20, :white, digits: 1
        a = 0
      end
      scene(:other) { a = 0 }
      game_loop do
        turn += 1
        mode = :other if turn == 4
        n = 4 if turn == 6
        call mode
        mode = :list if turn == 8
      end
    end

    assert_shows(program) do |pass|
      next "3" if (1..3).cover?(pass)

      "4" if pass >= 9
    end
  end

  # --- a pass that does not run the scene ---
  #
  # A fixed word of a scene stays up where the scene is not run, and so does its number, as the
  # last run of the line saw it.

  def test_a_number_stays_up_while_a_test_skips_the_call_of_its_scene
    assert_beside_fixed_word(paused_count_program, frames: 2..14) { |pass| paused_count(pass) }
  end

  def test_a_number_stays_up_while_next_skips_the_call_of_its_scene
    program = plain_ruby_program do
      screen :tiled
      n = 0
      t = 0
      paused = false
      mode = :count
      scene(:count) do
        draw_text "B", 140, 20, :white
        draw_number n, 100, 20, :white, digits: 1
        n = (n + 1) % 9
        mode = :count
      end
      game_loop do
        t += 1
        paused = !paused if t == 4 || t == 9
        next if paused

        call mode
      end
    end

    assert_beside_fixed_word(program, frames: 2..14) { |pass| paused_count(pass) }
  end

  def test_a_number_stays_up_while_a_test_skips_the_update_of_its_scene
    program = plain_ruby_program do
      screen :tiled
      t = 0
      paused = false
      counter = scene CountingScene
      game_loop do
        t += 1
        paused = !paused if t == 4 || t == 9
        counter.update unless paused
      end
    end

    assert_beside_fixed_word(program, frames: 2..14) { |pass| paused_count(pass) }
  end

  def test_a_number_stands_still_where_its_scene_runs_on_every_other_pass
    program = plain_ruby_program do
      screen :tiled
      n = 0
      t = 0
      mode = :count
      scene(:count) do
        draw_text "B", 140, 20, :white
        draw_number n, 100, 20, :white, digits: 1
        n = (n + 1) % 9
      end
      game_loop do
        t += 1
        call mode if t.even?
      end
    end

    assert_beside_fixed_word(program, frames: 3..14) { |pass| ((pass / 2) - 1).to_s }
  end

  # The other scene is up for one pass, chosen by the game loop before the call, so the count's
  # words, its fixed one too, are not shown until the count's scene has run again.
  def test_a_number_does_not_show_the_last_visit_where_its_scene_comes_back_at_once
    program = plain_ruby_program do
      screen :tiled
      n = 0
      t = 0
      mode = :count
      scene(:count) do
        draw_text "B", 140, 20, :white
        draw_number n, 100, 20, :white, digits: 1
        n = (n + 1) % 9
      end
      scene(:flash) { mode = :count }
      game_loop do
        t += 1
        mode = :flash if t == 4
        call mode
      end
    end

    (2..9).each do |frames|
      pass = frames - framework_drawing_lag
      number = if pass < 4 then (pass - 1).to_s
               elsif pass > 4 then (pass - 2).to_s
               end
      word = "B" unless pass == 4
      assert_characters(program, frames, number, word)
    end
  end

  # The variable that picks the scene changes after the dispatch, to a value that runs no scene
  # and back. So the sprites of the pass after it comes back are placed before the scene has run.
  def test_a_number_does_not_show_the_last_visit_where_no_scene_ran_between
    program = plain_ruby_program do
      screen :tiled
      n = 0
      t = 0
      state = 0
      scene(:count) do
        draw_text "B", 140, 20, :white
        draw_number n, 100, 20, :white, digits: 1
        n = (n + 1) % 9
      end
      game_loop do
        t += 1
        case state
        when 0 then call :count
        end
        state = 1 if t == 3
        state = 0 if t == 6
      end
    end

    # The state changes after the dispatch, at the end of passes 3 and 6. A console that places a
    # pass's sprites before its wait shows the change from the pass after.
    later = framework_drawing_lag.zero? ? 1 : 0
    (2..11).each do |frames|
      pass = frames - framework_drawing_lag
      number = if pass < 3 + later then (pass - 1).to_s
               elsif pass > 6 then (pass - 4).to_s
               end
      word = "B" if pass < 3 + later || pass > 6
      assert_characters(program, frames, number, word)
    end
  end

  # A scene that puts the game's part back after its line, so the number it shows stands through a
  # pause as the line saw it, not as the variable now is.
  def test_a_number_stays_up_through_a_pause_after_its_scene_starts_over
    program = plain_ruby_program do
      screen :tiled
      t = 0
      paused = false
      mode = :count
      part :play
      n = 3
      scene(:count) do
        draw_text "B", 140, 20, :white
        draw_number n, 100, 20, :white, digits: 1
        n += 1
        start_over :play if n == 6
      end
      game_loop do
        t += 1
        paused = !paused if t == 6 || t == 9
        call mode unless paused
      end
    end

    assert_beside_fixed_word(program, frames: 2..11) { |pass| "34534444534"[pass - 1] }
  end

  # Every frame of +frames+ shows the B at (140, 20), and at (100, 20) the character the block
  # gives for the pass the frame shows.
  private def assert_beside_fixed_word(program, frames:)
    frames.each { |frame| assert_characters(program, frame, yield(frame - framework_drawing_lag), "B") }
  end

  # The frame after +frames+ frames shows +number+ at (100, 20) and +word+ at (140, 20), nothing
  # where one is nil.
  private def assert_characters(program, frames, number, word)
    screen = game_player.run(program, frames: frames).screen
    { 100 => number, 140 => word }.each do |x, character|
      lit = (0...8).to_a.product((0...8).to_a).select { |dx, dy| screen.pixel(x + dx, 20 + dy) == WHITE }
      wanted = character ? Fonts.get(:default).enum_for(:each_pixel, character).to_a : []

      assert_equal wanted.sort, lit.sort, "frame #{frames}: #{character.inspect} at column #{x}"
    end
  end

  # Every frame of +frames+ shows at (100, 20) the character the block gives for the pass the
  # frame shows, or nothing where it gives none.
  private def assert_shows(program, frames: 1..LAST_FRAME)
    frames.each do |frames|
      pass = frames - framework_drawing_lag
      expected = yield(pass)
      screen = game_player.run(program, frames: frames).screen
      lit = (0...8).to_a.product((0...8).to_a).select { |dx, dy| screen.pixel(100 + dx, 20 + dy) == WHITE }
      wanted = expected ? Fonts.get(:default).enum_for(:each_pixel, expected).to_a : []

      assert_equal wanted.sort, lit.sort, "frame #{frames} shows pass #{pass}, where #{expected.inspect} is drawn"
    end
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

  # A line in the game loop is drawn on each pass, and shows what its test and its number were on
  # that line: what a later line makes of them shows on no frame.
  def test_a_line_in_the_game_loop_shows_what_was_so_on_the_line
    program = plain_ruby_program do
      screen :tiled
      n = 3
      on = 0
      game_loop do
        on = 1
        draw_text "A", 100, 20, :white if on == 1
        draw_number n, 120, 20, :white, digits: 1
        draw_text "B", 140, 20, :white if on == 0
        on = 0
        n = (n == 3 ? 4 : 3)
      end
    end

    screen = game_player.run(program, frames: 3).screen
    assert_glyph(screen, "A", 100, 20, WHITE)
    refute_glyph(screen, "B", 140, 20, WHITE)
  end

  def test_a_number_inside_words_in_the_game_loop_shows_what_was_so_on_the_line
    in_loop = plain_ruby_program do
      screen :tiled
      n = 4
      game_loop do
        n = 3
        draw_text "HP #{n}", 100, 20, :white
        n = 4
      end
    end
    in_setup = plain_ruby_program do
      screen :tiled
      n = 3
      draw_text "HP #{n}", 100, 20, :white
      game_loop { n = 3 }
    end

    drawn, expected = [in_loop, in_setup].map { |program| game_player.run(program, frames: 3).screen }
    assert_equal((100...180).flat_map { |x| (20...28).map { |y| expected.pixel(x, y) } },
                 (100...180).flat_map { |x| (20...28).map { |y| drawn.pixel(x, y) } })
  end

  def test_a_line_in_the_game_loop_goes_as_the_pass_stops_drawing_it
    program = plain_ruby_program do
      screen :tiled
      passes = 0
      game_loop do
        passes += 1
        next if passes > 3

        draw_text "A", 100, 20, :white
      end
    end

    assert_glyph(game_player.run(program, frames: 3).screen, "A", 100, 20, WHITE)
    refute_glyph(game_player.run(program, frames: 8).screen, "A", 100, 20, WHITE)
  end

  # A line that runs takes its column and row from the game, and keeps them for its sprites.
  def test_words_at_a_column_and_a_row_the_game_works_out_show_where_the_line_put_them
    program = plain_ruby_program do
      screen :tiled
      left = 100
      top = 20
      mode = :play
      scene(:play) do
        left += 8 if pressed(:a)
        top += 8 if pressed(:b)
        draw_text "AB", left, top, :white
        draw_number 7, left, top + 16, :white, digits: 1
        draw_number left + 1, left, top + 32, :white, digits: 3
      end
      game_loop { call mode }
    end

    screen = game_player.run(program, frames: 4).screen
    assert_glyph(screen, "A", 100, 20, WHITE)
    assert_glyph(screen, "7", 100, 36, WHITE)
    assert_reads(program, "101", 100, 52, frames: 4)
  end

  # A column the game takes from a few values is written out, a line for each.
  def test_words_at_a_column_of_a_few_values_in_a_scene_show_at_it
    program = plain_ruby_program do
      screen :tiled
      left = 20
      mode = :play
      scene(:play) do
        left = 100 if left == 20
        draw_text "AB", left, 20, :white
      end
      game_loop { call mode }
    end

    assert_glyph(game_player.run(program, frames: 4).screen, "A", 100, 20, WHITE)
  end

  def test_a_number_worked_out_on_a_line_shows_what_it_was_there
    program = plain_ruby_program do
      screen :tiled
      hp = 5
      game_loop do
        hp = 9
        draw_number hp - 1, 100, 20, :white, digits: 1
        hp = 3
      end
    end

    assert_reads(program, "8", 100, 20, frames: 4)
  end

  # A line under an `every` inside another keeps no record, so its place is settled as the game is
  # built.
  def test_a_column_the_game_works_out_under_an_every_inside_another_is_a_friendly_error
    err = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        left = 20
        mode = :play
        scene(:play) do
          left += 8 if pressed(:a)
          every(2) { every(2) { draw_text "AB", left, 20, :white } }
        end
        game_loop { call mode }
      end
    end

    assert_match(/takes a left edge written in the program/, err.message)
  end

  # The letters of a hidden line are passed over as one. Those beside it move up in the sprite
  # table, and the hidden ones are placed afresh when the line shows again.
  def test_a_line_hidden_and_shown_again_beside_another_shows_as_the_game_says
    program = plain_ruby_program do
      screen :tiled
      passes = 0
      mode = :play
      scene(:play) do
        passes += 1
        draw_text "ABC", 100, 20, :white if passes < 3 || passes > 5
        draw_text "DE", 100, 40, :white if passes < 9
      end
      game_loop { call mode }
    end

    { 2 => [true, true], 5 => [false, true], 8 => [true, true], 12 => [true, false] }.each do |frames, (first, second)|
      screen = game_player.run(program, frames: frames).screen
      first ? assert_glyph(screen, "C", 112, 20, WHITE) : refute_glyph(screen, "C", 112, 20, WHITE)
      second ? assert_glyph(screen, "E", 106, 40, WHITE) : refute_glyph(screen, "E", 106, 40, WHITE)
    end
  end

  def test_tiled_text_in_a_func_called_twice_is_a_friendly_error
    err = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :tiled
        func(:say) { draw_text "HI", 10, 10, :white }
        game_loop do
          say
          say
        end
      end
    end
    assert_match(/once, above your game_loop/, err.message)
    assert_match(/not in a loop, `once` or a `func`/, err.message)
  end

  # A number written in the program in a font of pictures is drawn as its digits' pictures, by the
  # steps that draw text. The message names the verb the game wrote.
  def test_a_fixed_number_in_a_font_of_pictures_in_a_func_is_named_as_draw_number
    err = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :tiled
        ("0".."9").each { |digit| image(:"digit_#{digit}", "#" => :red) { (["#" * 8] * 8).join("\n") } }
        font :numerals, pictures: ("0".."9").to_h { |digit| [digit, :"digit_#{digit}"] }
        func(:score) { draw_number 42, 10, 10, font: :numerals, digits: 2 }
        game_loop do
          score
          score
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
