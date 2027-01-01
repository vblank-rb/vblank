# frozen_string_literal: true

require "test_helper"

# Small games of words on a tiled screen, their words read back a row at a time, for the tests of
# which words show on which frame. A row is 8 pixels high and a letter 6 wide from column 0.
module WordsOnScreen
  GLYPHS = ((" ".."Z").to_a + ("a".."z").to_a).filter_map do |char|
    pixels = VBlank::Graphics::Fonts.get(:default).enum_for(:each_pixel, char).to_a.sort
    [pixels, char.downcase] unless pixels.empty?
  end.to_h.freeze

  private def plain_ruby_program(&game)
    VBlank::Cartridge::EvaluatedGame.new(VBlank.game_block(game)).program
  end

  # What the screen shows after each of the first +frames+ frames, each as { row => "text" } in
  # small letters. A hook runs as its frame starts, so one frame more is run and the first left out.
  private def rows_each_frame(program, frames)
    shown = []
    player = game_player
    player.each_vblank { shown << rows_of(player.screen) }
    player.run(program, frames: frames + 1)
    shown.drop(1)
  end

  private def rows_of(screen)
    (0...18).each_with_object({}) do |row, rows|
      text = (0...26).map { |column| char_at(screen, column * 6, row * 8) }.join.rstrip
      rows[row] = text unless text.empty?
    end
  end

  private def char_at(screen, left, top)
    lit = (0...6).to_a.product((0...8).to_a).select { |dx, dy| screen.pixel(left + dx, top + dy) == VBlank::Graphics::Color.rgb(31, 31, 31) }
    lit.empty? ? " " : GLYPHS.fetch(lit, "?")
  end

  # Each frame from +from+ shows the rows the block gives for the pass the frame shows.
  private def assert_rows(program, frames:, from: 2)
    rows_each_frame(program, frames).each.with_index(1) do |rows, frame|
      next if frame < from

      pass = frame - framework_drawing_lag
      assert_equal yield(pass), rows, "frame #{frame}, which shows pass #{pass}"
    end
  end
end

class TestWordsOnceRun < Minitest::Test
  include WordsOnScreen

  def test_words_stay_as_the_number_that_picks_their_scene_changes_to_another_of_its_numbers
    program = plain_ruby_program do
      screen :tiled
      lives = 3
      t = 0
      scene(:over) { draw_text "OVER", 0, 16, :white }
      scene(:play) do
        t += 1
        draw_text "LIVES", 0, 0, :white
        draw_number lives, 36, 0, :white, digits: 1
        lives -= 1 if t % 2 == 0
      end
      game_loop do
        case lives
        when 0 then call :over
        when 1, 2, 3 then call :play
        end
      end
    end

    assert_rows(program, frames: 6, from: 3) { |pass| { 0 => "lives #{3 - ((pass - 1) / 2)}" } }
  end

  def test_a_line_under_every_shows_from_the_first_time_it_runs
    program = plain_ruby_program do
      screen :tiled
      game_loop { every(4) { draw_text "BLINK", 0, 0, :white } }
    end

    assert_rows(program, frames: 10) { |pass| pass < 4 ? {} : { 0 => "blink" } }
  end

  def test_a_number_under_every_stands_as_it_was_the_last_time_its_line_ran
    program = plain_ruby_program do
      screen :tiled
      t = 0
      game_loop do
        t += 1
        every(3) { draw_number t, 0, 0, :white, digits: 2 }
      end
    end

    assert_rows(program, frames: 12) { |pass| pass < 3 ? {} : { 0 => (pass - (pass % 3)).to_s.rjust(2) } }
  end

  def test_a_column_the_game_works_out_under_every_is_where_the_line_put_it
    program = plain_ruby_program do
      screen :tiled
      left = 0
      game_loop do
        left += 6
        every(3) { draw_text "X", left, 0, :white }
      end
    end

    assert_rows(program, frames: 11) { |pass| pass < 3 ? {} : { 0 => "#{' ' * (pass - (pass % 3))}x" } }
  end

  def test_a_line_under_an_if_inside_every_blinks_as_the_block_says
    program = plain_ruby_program do
      screen :tiled
      on = 0
      game_loop do
        every(3) do
          on = 1 - on
          draw_text "X", 0, 0, :white if on == 1
        end
      end
    end

    assert_rows(program, frames: 13) { |pass| (pass / 3).odd? ? { 0 => "x" } : {} }
  end

  def test_the_words_of_after_stay_while_the_pass_reaches_its_block
    program = plain_ruby_program do
      screen :tiled
      t = 0
      game_loop do
        t += 1
        if t < 5 || t > 7
          after(2) { draw_text "GO", 0, 0, :white }
        end
        after(3) { draw_text "SET", 0, 8, :white }
      end
    end

    assert_rows(program, frames: 12) do |pass|
      rows = {}
      rows[0] = "go" if (2..4).cover?(pass) || pass > 7
      rows[1] = "set" if pass >= 3
      rows
    end
  end

  def test_a_scene_left_and_picked_again_shows_nothing_until_its_every_runs_again
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :a
      scene(:a) { every(4) { draw_text "A", 0, 0, :white } }
      scene(:b) { draw_text "B", 0, 8, :white }
      game_loop do
        t += 1
        mode = :b if t == 6
        mode = :a if t == 8
        call mode
      end
    end

    assert_rows(program, frames: 13) do |pass|
      case pass
      when 4, 5, 10.. then { 0 => "a" }
      when 6, 7 then { 1 => "b" }
      else {}
      end
    end
  end

  def test_a_line_under_an_every_inside_an_every_is_refused_in_the_game_loop
    error = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        game_loop { every(2) { every(3) { draw_text "HI", 0, 0, :white } } }
      end
    end

    assert_match(/inside another `every`/, error.message)
    assert_match(/\Atest_words_once_run\.rb:\d+: /, error.message)
  end

  def test_a_line_under_an_every_that_waits_is_refused_in_the_game_loop
    error = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        game_loop do
          every(2) do
            draw_text "HI", 0, 0, :white
            2.times { wait_vblank }
          end
        end
      end
    end

    assert_match(/`every` that waits for a frame/, error.message)
  end

  def test_two_arms_of_an_if_show_one_at_a_time_where_one_is_under_every
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :play
      scene(:play) do
        if t.odd?
          draw_text "PRESSSTART", 0, 0, :white
          draw_text "GAMEOVERXX", 0, 8, :white
          draw_text "LEVELCLEAR", 0, 16, :white
        else
          every(1) do
            draw_text "TRYAGAINXX", 0, 24, :white
            draw_text "HIGHSCOREX", 0, 32, :white
            draw_text "WELLDONEXX", 0, 40, :white
          end
        end
        t += 1
      end
      game_loop { call mode }
    end

    odd = { 0 => "pressstart", 1 => "gameoverxx", 2 => "levelclear" }
    even = { 3 => "tryagainxx", 4 => "highscorex", 5 => "welldonexx" }
    rows_each_frame(program, 8).drop(1).each.with_index(2) do |rows, frame|
      assert_includes [odd, even], rows, "frame #{frame}"
    end
  end

  def test_a_case_shows_one_message_while_its_pass_waits
    messages = %w[PRESSSTART GAMEOVERXX LEVELCLEAR TRYAGAINXX HIGHSCOREX WELLDONEXX]
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :play
      scene(:play) do
        t += 1
        case t % 6
        when 0 then draw_text "PRESSSTART", 0, 0, :white
        when 1 then draw_text "GAMEOVERXX", 0, 8, :white
        when 2 then draw_text "LEVELCLEAR", 0, 16, :white
        when 3 then draw_text "TRYAGAINXX", 0, 24, :white
        when 4 then draw_text "HIGHSCOREX", 0, 32, :white
        else draw_text "WELLDONEXX", 0, 40, :white
        end
        3.times { wait_vblank } if t > 0
      end
      game_loop { call mode }
    end

    rows_each_frame(program, 20).drop(2).each.with_index(3) do |rows, frame|
      assert_equal 1, rows.size, "frame #{frame} shows #{rows}"
      row, text = rows.first
      assert_equal messages[row].downcase, text, "frame #{frame}"
    end
  end

  # The scene of words and the painted scene are picked by one variable.
  def test_words_of_a_scene_leave_for_a_painted_scene_and_come_back
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :play
      scene(:title) do
        screen :bitmap
        clear_screen :black
        mode = :play if t == 6
      end
      scene(:play) do
        screen :tiled
        draw_text "PLAY", 0, 0, :white
        mode = :title if t == 3
      end
      game_loop do
        t += 1
        call mode
      end
    end

    seen = rows_each_frame(program, 10).drop(1)

    assert_equal [{}, { 0 => "play" }], seen.uniq.sort_by(&:size), "the frames show #{seen}"
    assert_equal({ 0 => "play" }, seen.last)
  end

  # The frames in turn, frames the same as the one before left out, and the blank ones before any
  # word.
  private def screens_in_turn(program, frames)
    rows_each_frame(program, frames).chunk_while(&:==).map(&:first).drop_while(&:empty?)
  end

  def test_a_wait_takes_down_the_words_of_a_line_passed_by
    program = plain_ruby_program do
      screen :tiled
      step = 0
      mode = :intro
      scene(:intro) do
        draw_text "READY", 0, 0, :white if step == 0
        draw_text "GO", 0, 8, :white if step == 1
        4.times { wait_vblank } if step < 2
        step += 1
      end
      game_loop { call mode }
    end

    assert_equal [{ 0 => "ready" }, { 1 => "go" }, {}], screens_in_turn(program, 16)
  end

  def test_a_wait_in_each_arm_shows_the_arm_that_runs
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :play
      scene(:play) do
        t += 1
        if t.odd?
          draw_text "HIT", 0, 0, :white
          wait_vblank
          wait_vblank
        else
          draw_text "MISS", 0, 8, :white
          wait_vblank
          wait_vblank
        end
      end
      game_loop { call mode }
    end

    hit = { 0 => "hit" }
    miss = { 1 => "miss" }
    assert_equal [hit, miss, hit, miss], screens_in_turn(program, 16).first(4)
    rows_each_frame(program, 16).drop(3).each { |rows| assert_includes [hit, miss], rows }
  end

  def test_a_line_below_a_wait_stands_as_the_last_run_left_it
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :play
      scene(:play) do
        t += 1
        draw_text "TOP", 0, 0, :white if t.odd?
        2.times { wait_vblank } if t > 0
        draw_text "LOW", 0, 8, :white if t.odd?
      end
      game_loop { call mode }
    end

    top = { 0 => "top" }
    low = { 1 => "low" }
    both = top.merge(low)
    assert_equal [top, both, low, {}, top, both, low], screens_in_turn(program, 16).first(7)
  end

  def test_a_line_every_run_reaches_below_a_wait_does_not_show_before_it_runs
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :play
      scene(:play) do
        t += 1
        draw_text "ONE", 0, 0, :white
        2.times { wait_vblank } if t < 3
        draw_text "TWO", 0, 8, :white
      end
      game_loop { call mode }
    end

    assert_equal [{ 0 => "one" }, { 0 => "one", 1 => "two" }], screens_in_turn(program, 10)
  end

  # Two tests of one variable are exclusive within a run, and not across one: at the wait the line
  # below still shows what the last run drew.
  def test_the_words_of_two_tests_either_side_of_a_wait_show_together
    program = plain_ruby_program do
      screen :tiled
      t = 0
      s = 0
      mode = :play
      scene(:play) do
        t += 1
        s = t % 2
        if s == 0
          draw_text "ABCDEFGH", 0, 0, :white
          draw_text "IJKLMNOP", 0, 8, :white
        end
        2.times { wait_vblank } if t > 0
        if s == 1
          draw_text "QRSTUVWX", 0, 16, :white
          draw_text "YZABCDEF", 0, 24, :white
        end
      end
      game_loop { call mode }
    end

    first = { 0 => "abcdefgh", 1 => "ijklmnop" }
    second = { 2 => "qrstuvwx", 3 => "yzabcdef" }
    assert_equal [second, first.merge(second), first, {}, second, first.merge(second)], screens_in_turn(program, 16).first(6)
  end

  # 48 letters in two ifs that one run shows one of: the Color has room for 40 at once.
  def test_the_words_of_two_tests_with_the_wait_after_both_count_as_one
    program = plain_ruby_program do
      screen :tiled
      t = 0
      s = 0
      mode = :play
      scene(:play) do
        t += 1
        s = t % 2
        if s == 0
          draw_text "ABCDEFGH", 0, 0, :white
          draw_text "IJKLMNOP", 0, 8, :white
          draw_text "QRSTUVWX", 0, 16, :white
        end
        if s == 1
          draw_text "ABCDEFGH", 0, 24, :white
          draw_text "IJKLMNOP", 0, 32, :white
          draw_text "QRSTUVWX", 0, 40, :white
        end
        2.times { wait_vblank } if t > 0
      end
      game_loop { call mode }
    end

    first = { 0 => "abcdefgh", 1 => "ijklmnop", 2 => "qrstuvwx" }
    second = { 3 => "abcdefgh", 4 => "ijklmnop", 5 => "qrstuvwx" }
    assert_equal [second, first, second, first], screens_in_turn(program, 14).first(4)
  end

  # A menu's rows follow the game, so they show by the test as the sprites are placed, and the
  # words beside them by the line that ran. One `if` can then show both arms.
  def test_the_words_of_an_arm_and_the_menu_of_the_other_can_show_together
    program = plain_ruby_program do
      screen :tiled
      s = 1
      mode = :play
      scene(:play) do
        s = 1 - s
        if s == 0
          draw_text "ABCDEFGH", 0, 0, :white
          draw_text "IJKLMNOP", 0, 8, :white
        else
          menu :pick, at: [12, 32], spacing: 8, color: :white do |m|
            m.item("QRSTUVWX") {}
            m.item("YZABCDEF") {}
          end
        end
        s = 1 - s if s == 0
      end
      game_loop { call mode }
    end

    rows_each_frame(program, 8).drop(2).each { |rows| assert_equal [0, 1, 4, 5], rows.keys, rows.to_s }
  end

  def test_fixed_words_and_numbers_of_a_scene_show_together
    program = plain_ruby_program do
      screen :tiled
      n = 0
      mode = :title
      scene(:title) do
        draw_text "TITLE", 0, 0, :white
        mode = :play if n == 3
      end
      scene(:play) do
        draw_text "SCORE", 0, 16, :white
        draw_number n, 36, 16, :white, digits: 2
      end
      game_loop do
        n += 1
        call mode
      end
    end

    rows_each_frame(program, 8).each.with_index(1) do |rows, frame|
      text = rows[2] or next

      assert_match(/\Ascore +\d+\z/, text, "frame #{frame}")
    end
  end

  def test_fixed_words_in_the_game_loop_show_once_their_line_has_run
    program = plain_ruby_program do
      screen :tiled
      mode = :splash
      scene(:splash) { draw_text "SPLASH", 0, 0, :white }
      scene(:play) { draw_text "PLAY", 0, 8, :white }
      call mode
      4.times { wait_vblank }
      mode = :play
      game_loop do
        draw_text "SCORE", 0, 16, :white
        call mode
      end
    end

    rows_each_frame(program, 4).drop(1).each.with_index(2) { |rows, frame| assert_equal({ 0 => "splash" }, rows, "frame #{frame}") }
  end

  def test_fixed_words_after_a_wait_do_not_show_before_it
    program = plain_ruby_program do
      screen :tiled
      go = 0
      game_loop do
        if go == 0
          draw_text "READY", 0, 0, :white
          2.times { wait_vblank }
          draw_text "SET", 0, 8, :white
          2.times { wait_vblank }
          go = 1
        end
        draw_text "GO", 0, 16, :white
      end
    end

    seen = rows_each_frame(program, 10)
    first = seen.find { |rows| rows.value?("go") }
    assert_equal({ 0 => "ready", 1 => "set", 2 => "go" }, first, "the first frame that shows GO")
    assert_equal({ 2 => "go" }, seen.last) if seen.size > 1
  end

  def test_a_number_read_by_name_shows_what_its_line_read
    program = plain_ruby_program do
      screen :tiled
      score = 3
      game_loop do
        score = 1
        draw_number :score, 0, 0, :white, digits: 1
        score = 5
      end
    end

    assert_rows(program, frames: 5, from: 3) { { 0 => "1" } }
  end

  def test_words_in_a_loop_written_out_that_waits_are_refused_in_the_game_loop
    error = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        game_loop do
          3.times do |i|
            draw_number 3 - i, 0, 0, :white, digits: 1
            2.times { wait_vblank }
          end
        end
      end
    end

    assert_match(/loop that waits/, error.message)
  end

  def test_words_in_a_loop_written_out_that_waits_are_refused_in_a_scene
    error = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        t = 0
        mode = :play
        scene(:play) do
          3.times do |i|
            t += 1
            draw_number t, 0, 0, :white, digits: 1
            wait_vblank
          end
        end
        game_loop { call mode }
      end
    end

    assert_match(/loop that waits/, error.message)
  end

  def test_letters_appear_one_at_a_time_from_a_loop_written_out_that_waits
    program = plain_ruby_program do
      screen :tiled
      mode = :intro
      told = 0
      scene(:intro) do
        3.times do |i|
          draw_text "ABC"[i], i * 6, 0, :white
          3.times { wait_vblank } if told == 0
        end
        told = 1
      end
      game_loop { call mode }
    end

    assert_equal [{ 0 => "a" }, { 0 => "ab" }, { 0 => "abc" }], screens_in_turn(program, 16)
  end

  def test_a_word_that_grows_round_by_round_stays_in_one_place
    program = plain_ruby_program do
      screen :tiled
      mode = :intro
      told = 0
      scene(:intro) do
        3.times do |i|
          draw_text "ABC"[0, i + 1], 0, 0, :white
          3.times { wait_vblank } if told == 0
        end
        told = 1
      end
      game_loop { call mode }
    end

    assert_equal [{ 0 => "a" }, { 0 => "ab" }, { 0 => "abc" }], screens_in_turn(program, 16)
  end

  def test_letters_at_a_column_the_game_moves_on_each_round_appear_one_at_a_time
    program = plain_ruby_program do
      screen :tiled
      mode = :intro
      told = 0
      column = 0
      scene(:intro) do
        column = 0
        3.times do |i|
          draw_text "ABC"[i], column, 0, :white
          column += 6
          3.times { wait_vblank } if told == 0
        end
        told = 1
      end
      game_loop { call mode }
    end

    assert_equal [{ 0 => "a" }, { 0 => "ab" }, { 0 => "abc" }], screens_in_turn(program, 16)
  end

  def test_rounds_that_wait_with_words_at_one_column_the_game_keeps_are_refused
    error = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        mode = :intro
        column = 12
        scene(:intro) do
          3.times do |i|
            draw_number 3 - i, column, 0, :white, digits: 1
            wait_vblank
          end
        end
        game_loop do
          column += 1
          call mode
        end
      end
    end

    assert_match(/loop that waits/, error.message)
    assert_match(/same place/, error.message)
  end

  def test_a_scene_picked_as_a_pause_starts_keeps_its_words_through_the_pause
    program = plain_ruby_program do
      screen :tiled
      t = 0
      paused = 0
      mode = :play
      scene(:play) { draw_text "PLAY", 0, 0, :white }
      scene(:over) { draw_text "OVER", 0, 16, :white }
      game_loop do
        t += 1
        mode = :over if t == 4
        call mode if paused == 0
        paused = 1 if t == 4
        paused = 0 if t == 8
      end
    end

    assert_equal [{ 0 => "play" }, { 2 => "over" }], screens_in_turn(program, 14)
  end

  def test_the_words_of_a_scene_left_stay_until_the_next_scene_shows_its_own
    program = plain_ruby_program do
      screen :tiled
      t = 0
      paused = 0
      mode = :play
      scene(:play) { draw_text "PLAY", 0, 0, :white }
      scene(:over) { draw_text "OVER", 0, 16, :white }
      game_loop do
        t += 1
        paused = 1 if t == 100
        mode = :over if t == 4
        mode = :play if t == 8
        call mode if paused == 0
      end
    end

    assert_equal [{ 0 => "play" }, { 2 => "over" }, { 0 => "play" }], screens_in_turn(program, 14)
  end

  def test_a_scene_picked_again_while_nothing_runs_it_shows_nothing_from_the_time_before
    program = plain_ruby_program do
      screen :tiled
      t = 0
      paused = 0
      mode = :play
      scene(:play) { draw_text "PLAY", 0, 0, :white }
      scene(:over) { draw_text "OVER", 0, 16, :white }
      game_loop do
        t += 1
        mode = :over if t == 3
        mode = :play if t == 5
        paused = 1 if t == 6
        mode = :over if t == 7
        call mode if paused == 0
      end
    end

    # A console that places a pass's sprites before its wait goes on showing the scene run last
    # (IR::Frames.loop_in_console_order).
    after = VBlank::Console.described(game_console).sprites_placed_before_wait ? [] : [{}]
    assert_equal [{ 0 => "play" }, { 2 => "over" }, { 0 => "play" }, *after], screens_in_turn(program, 14)
  end

  def test_a_line_passed_by_is_taken_down_at_the_waits_of_a_while_below_it
    program = plain_ruby_program do
      screen :tiled
      t = 0
      k = 0
      mode = :play
      scene(:play) do
        t += 1
        draw_text "ODD", 0, 0, :white if t.odd?
        k = 0
        while k < 3
          k += 1
          wait_vblank
        end
      end
      game_loop { call mode }
    end

    turns = rows_each_frame(program, 22).chunk_while(&:==).map { |same| [same.first, same.size] }
    # A pass takes four frames, so an odd one's words and an even one's blank are four each.
    assert_equal [[{}, 4], [{ 0 => "odd" }, 4], [{}, 4]], turns.drop_while { |rows, _| rows.empty? }.drop(1).first(3)
  end

  def test_a_refusal_under_an_every_inside_another_names_every_and_the_file_as_other_messages_do
    error = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        t = 0
        mode = :play
        scene(:play) { every(2) { every(2) { draw_number t + 1, 0, 8, :white, digits: 1 } } }
        game_loop do
          t += 1
          call mode
        end
      end
    end

    assert_match(/under `every`/, error.message)
    assert_match(/\Atest_words_once_run\.rb:\d+: /, error.message)
  end

  def test_a_refusal_beside_an_arm_under_an_every_inside_another_names_every
    error = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        t = 0
        mode = :play
        scene(:play) do
          if t < 3
            draw_number t - 1, 0, 0, :white, digits: 1
          else
            every(2) { every(2) { draw_text "GO", 0, 8, :white } }
          end
        end
        game_loop do
          t += 1
          call mode
        end
      end
    end

    assert_match(/other arm.*under `every`/, error.message)
  end

  # What a line showed belongs with its block's counter, so a new game starts both over.
  def test_the_words_of_a_timer_start_over_with_its_counter
    program = plain_ruby_program do
      screen :tiled
      part :play
      t = 0
      n = 0
      game_loop do
        t += 1
        n += 1
        start_over :play if t == 9
        after(4) { draw_text "HURRY", 0, 0, :white }
        every(3) { draw_number n, 0, 8, :white, digits: 1 }
      end
    end

    turns = screens_in_turn(program, 20)
    started = [{ 1 => "3" }, { 0 => "hurry", 1 => "3" }, { 0 => "hurry", 1 => "6" }]
    again = [{ 1 => "2" }, { 0 => "hurry", 1 => "2" }, { 0 => "hurry", 1 => "5" }]
    assert_equal started + [{}] + again, turns.first(7)
  end

  def test_start_over_of_a_scene_shows_the_words_of_its_after_again
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :title
      scene(:title) { after(2) { draw_text "GO", 0, 0, :white } }
      scene(:menu) { draw_text "MENU", 0, 8, :white }
      game_loop do
        t += 1
        mode = :menu if t == 5
        if t == 8
          start_over :title
          mode = :title
        end
        call mode
      end
    end

    assert_equal [{ 0 => "go" }, { 1 => "menu" }, {}, { 0 => "go" }], screens_in_turn(program, 14)
  end

  # A length the game changes is one `every` of the game, so its line has one set of words.
  def test_the_words_of_an_every_whose_length_the_game_changes_stay_as_one_line
    program = plain_ruby_program do
      screen :tiled
      t = 0
      fast = 0
      game_loop do
        t += 1
        fast = 1 if t == 7
        fast = 0 if t == 11
        every(fast == 1 ? 2 : 5) { draw_number t, 0, 0, :white, digits: 2 }
      end
    end

    shown = screens_in_turn(program, 20).map { |rows| rows[0] }
    assert_equal [" 5", " 8", "10", "14", "19"], shown.first(5)
  end

  # One written line at two places is two lines of the game, each with its own words.
  def test_an_every_written_out_at_two_places_keeps_the_words_of_both
    program = plain_ruby_program do
      screen :tiled
      game_loop do
        [2, 3].each { |n| every(n) { draw_number n, 0, n * 8, :white, digits: 1 } }
      end
    end

    assert_equal [{ 2 => "2" }, { 2 => "2", 3 => "3" }], screens_in_turn(program, 8)
  end

  # Every line has flags of its own, however many the builds of a picked length have.
  def test_a_line_beside_an_every_whose_length_the_game_picks_has_flags_of_its_own
    program = plain_ruby_program do
      screen :tiled
      t = 0
      game_loop do
        t += 1
        every(t < 90 ? 6 : 2) { draw_text "HIT", 0, 0, :white }
        draw_text "SCORE", 0, 8, :white
      end
    end

    assert_equal [{ 1 => "score" }, { 0 => "hit", 1 => "score" }], screens_in_turn(program, 10)
  end

  # Two blocks of the game are two, though one method writes the line of both.
  def test_the_words_of_a_method_called_in_two_blocks_are_two_lines
    program = plain_ruby_program do
      screen :tiled
      t = 0
      def say(word) = draw_text(word, 0, 0, :white)
      game_loop do
        t += 1
        every(6) { say "READY" }
        every(2) { say "HIT" if t > 15 }
      end
    end

    assert_equal [{ 0 => "ready" }], screens_in_turn(program, 14)
  end

  def test_a_block_that_stops_being_reached_takes_down_its_own_words_alone
    program = plain_ruby_program do
      screen :tiled
      t = 0
      def say(word) = draw_text(word, 0, 0, :white)
      game_loop do
        t += 1
        after(2) { say "GO" }
        every(3) { say "BOSS" } if t > 5 && t < 12
      end
    end

    both = screens_in_turn(program, 18)
    assert_equal [{ 0 => "go" }], [both.last]
  end

  def test_a_next_in_an_every_with_words_is_refused_saying_what_to_write
    err = assert_raises(ArgumentError) do
      plain_ruby_program do
        screen :tiled
        n = 0
        game_loop do
          every(2) do
            n += 1
            next if n > 3

            draw_text "HI", 0, 0, :white
          end
        end
      end
    end
    assert_match(/`next`/, err.message)
    assert_match(/`unless`/, err.message)
  end

  def test_a_line_of_a_scene_left_under_an_if_shows_nothing_as_the_scene_comes_back
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :a
      scene(:a) do
        every(4) { draw_number t, 0, 0, :white, digits: 2 } if t > 0
      end
      scene(:b) { draw_text "BBB", 0, 8, :white }
      game_loop do
        t += 1
        mode = :b if t == 7
        mode = :a if t == 9
        call mode
      end
    end

    assert_equal [{ 0 => " 4" }, { 1 => "bbb" }, {}, { 0 => "10" }], screens_in_turn(program, 14).first(4)
  end

  def test_a_wait_takes_down_the_words_of_a_timer_an_if_passed_by
    program = plain_ruby_program do
      screen :tiled
      t = 0
      mode = :a
      scene(:a) do
        t += 1
        every(1) { draw_text "ODD", 0, 0, :white } if t.odd?
        2.times { wait_vblank } if t > 0
      end
      game_loop { call mode }
    end

    # Each pass waits three times, its own wait among them, so the frames are counted: a pass that
    # takes the words down late shows them a frame or two longer, in the same order.
    shown, gone = [{ 0 => "odd" }] * 3, [{}] * 3
    assert_equal [{}, *shown, *gone, *shown], rows_each_frame(program, 14).first(10)
  end
end
