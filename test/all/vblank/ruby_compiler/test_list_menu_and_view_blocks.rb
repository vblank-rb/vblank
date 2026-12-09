# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A `list`'s `each` and `each_with_index`, a menu row's block, `layer` where the game plays and `drawing_for_local_player`'s are game code the cartridge
# runs as the game plays. On the compiler they are walked as game code where they are written. The answer key is the same
# game on today's front end.
class TestListMenuAndViewBlocks < Minitest::Test
  include RubyAnswers

  # Each of +reads+ after +passes+ passes is what today's front end gives.
  private def same_as_old_front_end(passes, reads, &game)
    old = played_game(passes, :rewritten, &game)
    built = played_game(passes, :compiled, &game)
    reads.each { |read| assert_equal old[read], built[read], "#{read} after #{passes} passes" }
    old
  end

  def test_list_each_plays_as_on_the_old_front_end
    old = same_as_old_front_end(3, %i[total]) do
      items = list(:items, capacity: 3)
      items.push(4)
      items.push(5)
      total = 0
      game_loop do
        total = 0
        items.each { |item| total += item }
      end
    end

    assert_equal 9, old[:total]
  end

  def test_list_each_with_index_plays_as_on_the_old_front_end
    old = same_as_old_front_end(2, %i[total]) do
      items = list(:items, capacity: 3)
      items.push(1)
      items.push(2)
      total = 0
      game_loop do
        total = 0
        items.each_with_index { |item, at| total += item * 10 + at }
      end
    end

    assert_equal 31, old[:total]
  end

  # An item pushed while the game plays is walked too: the count is the list's length where the walk starts.
  def test_list_each_walks_what_the_game_pushed_as_on_the_old_front_end
    same_as_old_front_end(4, %i[total]) do
      items = list(:items, capacity: 4)
      total = 0
      game_loop do
        items.push(total + 1)
        total = 0
        items.each { |item| total += item }
      end
    end
  end

  # A menu row's block runs when the row is picked: down once, then the button that picks.
  def test_a_menu_rows_block_runs_when_the_row_is_picked_as_on_the_old_front_end
    game = proc do
      screen :tiled
      count = 0
      game_loop do
        menu(:main, at: [10, 10]) do |m|
          m.item("ONE") { count += 1 }
          m.item("TWO") { count += 10 }
        end
      end
    end
    answers = %i[rewritten compiled].map do |front_end|
      player = game_player.input_each_frame { |frame| { 3 => [:down], 5 => [:a] }.fetch(frame, []) }
      player.run(built_program(front_end, &game), frames: 8)
      player[:count]
    end

    assert_equal 10, answers.first
    assert_equal answers.first, answers.last
  end

  # A menu made on one side of a test, in a local the same side reads (`opening`'s frame sets the cursor), is walked as
  # on the old front end.
  def test_a_menu_in_a_local_made_under_a_test_is_set_where_it_is_made_as_on_the_old_front_end
    game = proc do
      screen :tiled
      second = false
      open_on = 2
      count = 0
      game_loop do
        second = true if pressed(:b)
        if second
          rows = menu(:second, at: [10, 10]) do |m|
            m.item("ONE") { count += 1 }
            m.item("TWO") { count += 10 }
            m.item("THREE") { count += 100 }
          end
          rows.picked = open_on if pressed(:b)
        end
      end
    end
    answers = %i[rewritten compiled].map do |front_end|
      player = game_player.input_each_frame { |frame| { 2 => [:b], 6 => [:a] }.fetch(frame, []) }
      player.run(built_program(front_end, &game), frames: 8)
      player[:count]
    end

    assert_equal 100, answers.first
    assert_equal answers.first, answers.last
  end

  # A row's `showing:` given a number its own block changes follows that number, as on the old front end.
  def test_a_menu_rows_showing_follows_the_number_its_block_changes_as_on_the_old_front_end
    game = proc do
      screen :tiled
      on = 1
      count = 0
      game_loop do
        menu(:main, at: [10, 10]) do |m|
          m.item("ONE") { nil }
          m.item(%w[OFF ON], showing: on) { on = 1 - on; count += 10 }
        end
      end
    end
    answers = %i[rewritten compiled].map do |front_end|
      player = game_player.input_each_frame { |frame| { 3 => [:down], 5 => [:a] }.fetch(frame, []) }
      player.run(built_program(front_end, &game), frames: 8)
      [player[:on], player[:count]]
    end

    assert_equal 10, answers.first.last
    assert_equal answers.first, answers.last
  end

  def test_drawing_for_local_player_draws_as_on_the_old_front_end
    game = proc do
      screen :bitmap
      left = 5
      game_loop do
        left += 1
        drawing_for_local_player do |me|
          draw_rect_at(left, 20, 4, 4, :green) if me == 1
          draw_rect_at(50, 20, 4, 4, :red) if me == 2
        end
      end
    end
    pixels = %i[rewritten compiled].map do |front_end|
      player = game_player
      player.run(built_program(front_end, &game), frames: 3)
      [player.screen.pixel(8, 21), player.screen.pixel(51, 21)]
    end

    assert_equal pixels.first, pixels.last
    refute_equal 0, pixels.last.first
    assert_equal 0, pixels.last.last
  end

  # A `drawing_for_local_player` written above the loop, over an Array setup made, tests `me` in a plain Ruby loop's block
  # as the old front end does: the test is the game's, not a Ruby `if` on an object (examples/wanderers.rb's arrow).
  def test_drawing_for_local_player_above_the_loop_tests_me_inside_a_plain_loop_as_on_the_old_front_end
    game = proc do
      screen :bitmap
      columns = [10, 50]
      drawing_for_local_player do |me|
        columns.each.with_index(1) { |column, seat| draw_rect_at(column, 20, 4, 4, :green) if me == seat }
      end
      count = 0
      game_loop { count += 1 }
    end
    pixels = %i[rewritten compiled].map do |front_end|
      player = game_player
      player.run(built_program(front_end, &game), frames: 3)
      [player.screen.pixel(11, 21), player.screen.pixel(51, 21)]
    end

    assert_equal pixels.first, pixels.last
    refute_equal 0, pixels.last.first
    assert_equal 0, pixels.last.last
  end

  # A `layer` block where the game plays runs its lines there, once, as the old front end does.
  def test_layer_in_game_code_plays_as_on_the_old_front_end
    old = same_as_old_front_end(3, %i[count]) do
      screen :tiled
      layers :back, :front
      image(:brick, "#" => :orange) { "#" }
      tiles(:ground, "#" => :brick)
      background(:floor, tiles: :ground, map: ["#"])
      count = 0
      func(:bump) { layer(:front) { count += 2 } }
      game_loop do
        count += 1
        call :bump
      end
    end

    assert_equal 9, old[:count]
  end

  # The player number is not kept in a variable, so a block that changes the game is refused as on the old front end.
  def test_drawing_for_local_player_that_changes_the_game_gets_the_verbs_own_error
    game = proc do
      screen :bitmap
      count = 0
      game_loop { drawing_for_local_player { |_me| count += 1 } }
    end
    %i[rewritten compiled].each do |front_end|
      error = assert_raises(ArgumentError, front_end.to_s) { built_program(front_end, &game) }
      assert_match(/can only draw/, error.message, front_end.to_s)
    end
  end
end
