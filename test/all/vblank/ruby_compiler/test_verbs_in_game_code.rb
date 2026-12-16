# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "verbs_in_game_recorded"

# Games in per-frame code that each play as the old front end showed them, and how that is asked:
# shared with the consoles' own files for the verbs only some consoles can do
# (test/console/gba/vblank/ruby_compiler/test_verbs_in_game_code_on_the_advance.rb,
# test/console/gbc/vblank/ruby_compiler/test_verbs_in_game_code_on_the_color.rb).
module VerbsInGameCodeGames
  include RubyAnswers

  PASSES = 40
  # A press read as the game plays, handed to `now:`, on the frames the now-flag game presses A.
  NOW_KEYS = { 3 => [:a], 4 => [:a], 11 => [:a] }.freeze
  # The cells of the now-flag game's bar, in its picture.
  NOW_FLAG_SPOTS = [[4, 102], [12, 102], [20, 102], [28, 102]].freeze

  private

  # A circle closing on the screen and opening again.
  def iris_game = proc do
    screen :tiled, backdrop: :blue
    t = 0
    game_loop do
      t += 1
      iris_out at: [60 + t, 80], frames: 10 if t == 3
      iris_in frames: 10 if t == 20
    end
  end

  # The picture broken into blocks and back.
  def pixelate_game = proc do
    screen :tiled
    image(:dot, "#" => :red) { "########\n" * 8 }
    tiles :set, "#" => :dot
    background :floor, tiles: :set, map: Array.new(20) { "# # # # # # # # # # # # # # # " }
    t = 0
    game_loop do
      t += 1
      pixelate_out frames: 8 if t == 3
      pixelate_in frames: 8 if t == 20
    end
  end

  # A press read as the game plays, handed to `now:`, picks each pass whether the cell is written at once or in the
  # gap between frames, as an `if` written around the two writes would.
  def now_flag_game = proc do
    screen :tiled
    image(:dark, "#" => :blue) { "########\n" * 8 }
    image(:light, "#" => :white) { "########\n" * 8 }
    tiles :set, "d" => :dark, "l" => :light
    bar = status_bar :bar, tiles: :set, top: 100, map: ["dddd"]
    step = 0
    game_loop do
      step += 1
      now = pressed(:a)
      if step % 8 < 4
        bar.set_tile step % 4, 0, "l", now: now
      else
        bar.set_tile step % 4, 0, "d", now: now
      end
    end
  end

  COLOR_NAMES = %i[black red white green blue yellow orange gray].freeze

  # +game+ plays on the compiler as `VerbsInGameRecorded` lists for the test (+recorded+ where a
  # console's own list is given): the color at each of +spots+ as each of +passes+ passes begins, as
  # the old front end showed them, and the picture changes as it plays. +keys+ are the buttons held
  # on a frame, by its number.
  def plays_alike(spots:, passes: PASSES, keys: {}, recorded: nil, &game)
    expected = recorded ||
               VerbsInGameRecorded.for_lag(VerbsInGameRecorded::SHOWS.fetch(name.to_sym), framework_drawing_lag)
    assert_operator expected.uniq.size, :>, 1, "the game must change as it plays"
    got = color_names_seen(spots, passes, keys, &game)
    differs = expected.each_index.find { |at| expected[at] != got[at] }
    assert_nil differs, "built on the compiler, the game plays otherwise from pass #{differs}"
  end

  # The name of the color at each of +spots+ as each of +passes+ passes begins, by pass.
  def color_names_seen(spots, passes, keys, &game)
    seen = []
    player = game_player
    player.input_each_frame { |frame| keys.fetch(frame, []) }
    player.each_vblank do
      seen << spots.map do |x, y|
        pixel = player.screen.pixel(x, y)
        COLOR_NAMES.find { |color| VBlank::Testing.shown(color) == pixel } || pixel
      end
    end
    player.run(built_program(:compiled, &game), frames: passes)
    seen
  end
end

# VBlank's verbs, their handles' methods and the blocks they take, written in per-frame code of a
# game on the compiler: each plays as it did on the old front end, spot by spot and pass by pass, or
# is refused naming the line.
class TestVerbsInGameCode < Minitest::Test
  include VerbsInGameCodeGames

  # --- a block run where the verb is written ---

  def test_inside_draws_its_block_in_its_area
    plays_alike(spots: [[20, 30], [45, 30], [55, 30]], passes: 14) do
      screen :bitmap
      x = 0
      game_loop do
        x = (x + 3) % 200
        clear_screen :black
        inside(10, 10, 40, 40) { fill_rect x, 12, 30, 30, :red }
      end
    end
  end

  # A local the block writes is the one outside it, read after the verb as Ruby reads it.
  def test_inside_writes_a_local_read_after_it
    plays_alike(spots: [[5, 103], [20, 103], [40, 103]], passes: 20) do
      screen :bitmap
      x = 0
      w = 1
      game_loop do
        x = (x + 3) % 200
        inside(0, 0, 120, 80) { w = x / 4 + 1 }
        fill_rect 0, 100, w, 8, :green
      end
    end
  end

  # --- a block run as the game plays, under the verb's own tests ---

  def test_a_verb_with_a_block_given_an_array_of_tests_is_refused
    refused("every", /An Array of other than numbers, worked out by the game and handed to `every`/, on: :compiled) do
      a = 0
      game_loop do
        a += 1
        every([a > 2]) { a += 1 }
      end
    end
  end

  # A written-out Array is handed on as its numbers, as to a verb that takes no block, and the verb says what is wrong.
  def test_a_verb_with_a_block_given_an_array_says_what_it_takes
    refused("every", /every needs a positive number of frames/, on: :compiled) do
      a = 0
      game_loop do
        a += 1
        every([a]) { a += 1 }
      end
    end
  end

  def test_bounce_runs_its_block_at_each_turn
    plays_alike(spots: [[2, 11], [10, 11], [18, 11], [26, 11], [31, 11], [1, 41], [5, 41], [9, 41]], passes: 24) do
      screen :bitmap
      x = var :x, 5
      dx = var :dx, 3
      turns = 0
      game_loop do
        x += dx
        x.bounce!(dx, 0..30) { turns += 1 }
        clear_screen :black
        fill_rect x, 10, 4, 4, :white
        fill_rect 0, 40, turns * 2, 4, :red
      end
    end
  end

  # The speed is a plain number that only `bounce!` changes: it is a number the game changes all the
  # same.
  def test_bounce_changes_a_plain_speed_that_nothing_else_writes
    plays_alike(spots: [[2, 11], [10, 11], [18, 11], [26, 11], [31, 11]], passes: 24) do
      screen :bitmap
      x = 5
      dx = 3
      game_loop do
        x += dx
        x.bounce!(dx, 0..30)
        clear_screen :black
        fill_rect x, 10, 4, 4, :white
      end
    end
  end

# The same, where the speed is a field of a Struct the game makes while it builds, or an entry of a
# Hash: Ruby sees nothing write it, but `bounce!` does, so it plays as the plain local speed does.
  BOUNCE_SPOTS = [[2, 11], [10, 11], [18, 11], [26, 11], [31, 11]].freeze
  Mover = Struct.new(:x, :dx)

  def test_bounce_changes_a_plain_speed_held_in_a_struct_field
    assert_bounces_as_a_plain_local_speed do
      screen :bitmap
      mover = Mover.new(5, 3)
      game_loop do
        mover.x += mover.dx
        mover.x.bounce!(mover.dx, 0..30)
        clear_screen :black
        fill_rect mover.x, 10, 4, 4, :white
      end
    end
  end

  def test_bounce_changes_a_plain_speed_held_in_a_hash
    assert_bounces_as_a_plain_local_speed do
      screen :bitmap
      mover = { x: 5, dx: 3 }
      game_loop do
        mover[:x] += mover[:dx]
        mover[:x].bounce!(mover[:dx], 0..30)
        clear_screen :black
        fill_rect mover[:x], 10, 4, 4, :white
      end
    end
  end

  private def assert_bounces_as_a_plain_local_speed(&game)
    local_speed = proc do
      screen :bitmap
      x = 5
      dx = 3
      game_loop do
        x += dx
        x.bounce!(dx, 0..30)
        clear_screen :black
        fill_rect x, 10, 4, 4, :white
      end
    end
    expected = color_names_seen(BOUNCE_SPOTS, 24, {}, &local_speed)
    assert_operator expected.uniq.size, :>, 1, "the ball must move as it plays"
    assert_equal expected, color_names_seen(BOUNCE_SPOTS, 24, {}, &game)
  end

  # Ruby reads the number before the arguments change it, and `bounce!` changes the number it read.
  def test_bounce_on_a_number_its_arguments_change_is_refused
    refused("bounce!", /`bounce!` on a number its own arguments change/, on: :compiled) do
      screen :bitmap
      x = var :x, 5
      dx = var :dx, 3
      game_loop do
        x.bounce!((x += dx) && dx, 0..30) { dx += 0 }
        fill_rect x, 10, 4, 4, :white
      end
    end
  end

  # A `layer` block where the game plays runs its lines there: a line that is not built is refused as it is outside one.
  def test_a_layer_block_in_game_code_refuses_what_is_not_built_inside_it
    refused("layer", /A block given to `song` cannot run on the console yet/, on: :compiled) do
      screen :tiled
      layers :top
      image(:brick, "#" => :orange) { "#" }
      tiles(:ground, "#" => :brick)
      background(:floor, tiles: :ground, map: ["#"])
      game_loop { layer(:top) { song(:tune) { note :c4, 4 } } }
    end
  end

  # --- a block setup hands a verb, run for every row as the screen is drawn ---

  # The block is game code, asked for each row of every frame: the numbers of setup's that per-frame code changes are
  # read as they are on that pass, never as they were while building.
  def test_scroll_each_row_reads_the_numbers_the_game_changes
    plays_alike(spots: [[0, 20], [2, 20], [0, 100], [1, 100], [2, 100], [3, 100], [5, 100], [7, 100]], passes: 16) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      split_line = 40
      upper_x = 0
      lower_x = 0
      logo.scroll_each_row { |row| row >= split_line ? lower_x - upper_x : 0 }
      game_loop do
        upper_x += 1
        lower_x += 3
        split_line = (split_line + 7) % 160
      end
    end
  end

  # `next` under a test the game makes gives the row's answer there, and the lines below it are left
  # on those rows.
  def test_scroll_each_row_answers_with_next
    plays_alike(spots: [[0, 20], [1, 20], [2, 21], [0, 90], [1, 90], [2, 90], [5, 90]], passes: 16) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      step = 0
      logo.scroll_each_row do |row|
        next step if row > 80

        row % 4
      end
      game_loop { step = (step + 1) % 8 }
    end
  end

  # The row is the bend's own number, read where it is; a block that gives its name another number changes only its own.
  def test_scroll_each_row_changes_its_own_row_name
    plays_alike(spots: [[0, 4], [1, 4], [2, 4], [0, 60], [1, 60], [2, 60], [5, 60]], passes: 16) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      step = 0
      logo.scroll_each_row do |row|
        row /= 8
        row + step
      end
      game_loop { step = (step + 1) % 8 }
    end
  end

  # A number the block adds to is added to once for each row it is asked, as the game plays.
  def test_scroll_each_row_counts_the_rows_it_is_asked
    plays_alike(spots: [[0, 142], [4, 142], [10, 142], [20, 142], [30, 142], [50, 142], [90, 142]], passes: 40) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      image(:dot, "#" => :white) { "########\n" * 8 }
      dot = sprite :dot, at: [0, 140]
      asked = 0
      logo.scroll_each_row do |row|
        asked += 1
        row % 4
      end
      game_loop { dot.x = asked / 100 % 200 }
    end
  end

  # Ruby's `break` would leave the verb, which runs for every row as the game plays.
  def test_scroll_each_row_with_break_is_refused_naming_the_line
    refused("scroll_each_row", /test_verbs_in_game_code\.rb:\d+: `break` out of a game block cannot run/, on: :compiled) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      logo.scroll_each_row { |row| row > 9 ? break : row }
      game_loop { wait_vblank }
    end
  end

  # A bend is declared once, where the background is made; written in per-frame code it would be declared again on
  # every pass.
  def test_scroll_each_row_in_game_code_is_refused
    refused("scroll_each_row", /`scroll_each_row` in code that runs as the game plays cannot run on the console/, on: :compiled) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      game_loop { logo.scroll_each_row { |row| row } }
    end
  end

  # --- a block setup hands a verb, asked each thing's number as the game plays ---

  # The block is asked a number for each sprite before every frame is drawn: a test of which sprite it is, its place,
  # and a number of setup's that per-frame code changes, read as it is on that pass.
  def test_draw_in_order_reads_the_numbers_the_game_changes
    plays_alike(spots: [[110, 70], [102, 62], [122, 78]], passes: 14) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      image(:blue, "#" => :blue) { "################\n" * 16 }
      hero = sprite :red, at: [100, 60]
      guard = sprite :blue, at: [108, 64]
      lift = 0
      draw_in_order(hero, guard) { |thing| thing == hero ? thing.bottom + lift : thing.bottom }
      game_loop { lift = (lift + 3) % 12 }
    end
  end

  # With no block, the order is by the bottoms of the sprites, as the old front end did.
  def test_draw_in_order_with_no_block_orders_by_the_bottoms
    plays_alike(spots: [[110, 70], [102, 62], [122, 78]], passes: 14) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      image(:blue, "#" => :blue) { "################\n" * 16 }
      hero = sprite :red, at: [100, 60]
      guard = sprite :blue, at: [108, 64]
      draw_in_order hero, guard
      t = 0
      game_loop do
        t += 1
        hero.y = 60 + (t % 9)
      end
    end
  end

  # Numbers kept by sprite in Hashes setup made, asked of each sprite the Hash holds, and a number per-frame code
  # changes for the one it does not: each sprite's live place.
  def test_draw_in_order_reads_hashes_of_sprites
    plays_alike(spots: [[110, 70], [102, 62], [122, 78], [106, 58]], passes: 14) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      image(:blue, "#" => :blue) { "################\n" * 16 }
      image(:green, "#" => :green) { "################\n" * 16 }
      hero = sprite :red, at: [100, 60]
      guard = sprite :blue, at: [108, 64]
      bat = sprite :green, at: [104, 56]
      walker_top = 50
      tops = { hero => walker_top, guard => walker_top }.compare_by_identity
      turns = { hero => 1, guard => 0 }.compare_by_identity
      lift = 0
      draw_in_order(hero, guard, bat) do |thing|
        if tops.key?(thing)
          ((thing.y - tops.fetch(thing)) << 2) + turns.fetch(thing)
        else
          (thing.bottom - walker_top + lift) << 2
        end
      end
      t = 0
      game_loop do
        t += 1
        hero.y = 60 + (t % 9)
        lift = (t * 5) % 23
      end
    end
  end

  # A test the game makes picks the number: the hero is drawn behind the guard until `lift > 4`.
  def test_draw_in_order_picks_a_number_by_a_test_the_game_changes
    plays_alike(spots: [[110, 70], [102, 62], [122, 78]], passes: 20) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      image(:blue, "#" => :blue) { "################\n" * 16 }
      hero = sprite :red, at: [100, 60]
      guard = sprite :blue, at: [108, 64]
      lift = 0
      draw_in_order(hero, guard) do |thing|
        place = thing.bottom
        thing == hero && lift > 4 ? 200 : place
      end
      game_loop { lift = (lift + 1) % 9 }
    end
  end

  # The order asks its block while building too, to learn what kind of number each thing has, so a block that changed
  # the game would change it before the game starts. A block of an order works a number out and does nothing else.
  def test_draw_in_order_writing_a_local_of_setup_is_refused_naming_the_line
    refused("draw_in_order", /test_verbs_in_game_code\.rb:\d+: A `draw_in_order` block that changes the game cannot run/, on: :compiled) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      hero = sprite :red, at: [100, 60]
      guard = sprite :red, at: [108, 64]
      asked = 0
      draw_in_order(hero, guard) do |thing|
        asked += 1
        thing.bottom
      end
      game_loop { hero.x = asked % 100 }
    end
  end

  def test_draw_in_order_moving_a_sprite_is_refused_naming_the_line
    refused("draw_in_order", /test_verbs_in_game_code\.rb:\d+: A `draw_in_order` block that changes the game cannot run/, on: :compiled) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      hero = sprite :red, at: [100, 60]
      guard = sprite :red, at: [108, 64]
      lift = 0
      draw_in_order(hero, guard) do |thing|
        thing.x = 100 if lift > 3
        thing.bottom
      end
      game_loop { lift = (lift + 1) % 9 }
    end
  end

  # Ruby's `return` would leave the code the block was written in, long gone when the order asks.
  def test_draw_in_order_with_return_is_refused_naming_the_line
    refused("draw_in_order", /test_verbs_in_game_code\.rb:\d+: `return` out of a game block cannot run/, on: :compiled) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      hero = sprite :red, at: [100, 60]
      guard = sprite :red, at: [108, 64]
      draw_in_order(hero, guard) { |thing| return 1 if thing == hero; thing.bottom } # rubocop:disable Style/Semicolon -- the refused line is one line
      game_loop { wait_vblank }
    end
  end

  # --- the effect packs' verbs ---

  # A frame held on every fourth pass, in a branch of per-frame code.
  def test_hold_frame_holds_the_picture_for_a_frame
    plays_alike(spots: [[2, 12], [10, 12], [18, 12], [26, 12], [34, 12], [42, 12]], passes: 14) do
      screen :bitmap
      clear_screen :black
      x = 0
      game_loop do
        hold_frame if x % 32 == 24
        fill_rect x, 10, 4, 4, :white
        x += 8
      end
    end
  end

  # The fade is the library's own game code, walked as written: the volume steps down from where it
  # was once the fade starts, holds at nothing, and steps back up when the fade in starts.
  def test_music_fades_out_and_in
    game = proc do
      enable_sound
      song(:tune) { note :C4, :whole }
      t = 0
      game_loop do
        t += 1
        play_song :tune if t == 1
        fade_music_out frames: 8 if t == 5
        fade_music_in frames: 8 if t == 20
      end
    end
    volume = ->(frames) { game_player.run(built_program(:compiled, &game), frames: frames).music_volume }

    assert_equal 100, volume.call(4), "full before the fade starts"
    assert_operator volume.call(8), :<, 100, "going down"
    assert_equal 0, volume.call(16), "silent when the fade out is over"
    assert_equal 0, volume.call(19), "and held there"
    assert_operator volume.call(24), :>, 0, "coming back"
    assert_equal 100, volume.call(34), "full when the fade in is over"
  end

  # What the pictures of the two tests below show, per console, as the old front end showed
  # them (the same on the compiler). The Advance holds a tear-free picture on two pages, so its bar
  # lags the Color's by a pass, and its frames count a press one pass later than the Color's:
  # a press at frame 4 moves the pick in the picture after 4 frames on the Advance, after 3 on the
  # Color; one at frame 20 after 20 and 18.
  private def redraw_widths = framework_drawing_lag.zero? ? { 6 => 25, 12 => 45, 19 => 65 } : { 6 => 21, 12 => 41, 19 => 57 }

  private def menu_widths
    framework_drawing_lag.zero? ? { 2 => 10, 7 => 20, 14 => 30, 22 => 20 } : { 3 => 10, 8 => 20, 16 => 30, 24 => 20 }
  end

  private def menu_moved_at = framework_drawing_lag.zero? ? [3, 11, 18] : [4, 12, 20]

  # The drawing is a routine of its own, which the game's per-frame code asks to be drawn again.
  def test_redraw_on_change_draws_its_block_after_a_change
    game = proc do
      screen :bitmap, tear_free: true
      score = 0
      board = redraw_on_change(:board) { fill_rect 0, 0, score * 4 + 1, 8, :white }
      game_loop do
        score += 1 if score < 20
        board.changed if score % 5 == 0
        board.draw
      end
    end
    white = VBlank::Testing.shown(:white)
    # The block draws again at each score that is a multiple of 5, so the bar is as wide as that.
    redraw_widths.each do |frames, width|
      player = game_player.run(built_program(:compiled, &game), frames: frames)

      assert_equal white, player.screen.pixel(width - 1, 4), "at pass #{frames} the bar reaches #{width}"
      refute_equal white, player.screen.pixel(width + 4, 4), "at pass #{frames} the bar stops near #{width}"
    end
  end

  # The block is run where `menu` is written, handed the rows; the handle says which row is picked.
  def test_menu_adds_its_rows_and_is_read_back
    game = proc do
      screen :bitmap
      labels = %w[ONE TWO THREE]
      game_loop do
        clear_screen :black
        rows = menu :rows, at: [40, 20], color: :gray do |m|
          labels.each { |label| m.item label, picked: :yellow }
        end
        fill_rect 0, 100, (rows.picked + 1) * 10, 4, :red
        fill_rect 0, 110, 8, 4, :green if rows.moved
      end
    end
    keys = { 4 => %i[down], 12 => %i[down], 20 => %i[up] }
    red = VBlank::Testing.shown(:red)
    # Each bar is as wide as the row the cursor is on, and one more wide than the row's number.
    menu_widths.each do |frames, width|
      player = game_player.input_each_frame { |frame| keys.fetch(frame, []) }
      player.run(built_program(:compiled, &game), frames: frames)

      assert_equal red, player.screen.pixel(width - 1, 101), "at pass #{frames} the bar reaches #{width}"
      refute_equal red, player.screen.pixel(width, 101), "at pass #{frames} the bar stops at #{width}"
    end
    # The green bar is up on the passes the cursor moved: where a button went down.
    green = VBlank::Testing.shown(:green)
    moved_at = menu_moved_at
    [3, 4, 5, 11, 12, 13, 18, 19, 20, 21].each do |frames|
      player = game_player.input_each_frame { |frame| keys.fetch(frame, []) }
      player.run(built_program(:compiled, &game), frames: frames)

      assert_equal moved_at.include?(frames), player.screen.pixel(3, 111) == green, "the green bar at pass #{frames}"
    end
  end

  # A menu row's block is game code, walked where it is written: what it does not build is refused as it is outside a menu.
  def test_a_menu_rows_block_refuses_what_is_not_built_inside_it
    refused("item", /A block given to `song` cannot run on the console yet/, on: :compiled) do
      screen :bitmap
      game_loop do
        menu(:rows, at: [40, 20]) { |m| m.item("GO") { song(:tune) { note :c4, 4 } } }
      end
    end
  end

  # A font's measures are known while building, and never change.
  def test_a_font_measured_in_game_code
    plays_alike(spots: [[0, 1], [6, 1], [12, 1], [18, 1], [24, 1], [30, 1], [40, 1], [60, 1]], passes: 14) do
      screen :bitmap
      letters = VBlank::Graphics::Fonts.default
      n = 0
      game_loop do
        n = (n + 1) % 9
        clear_screen :black
        fill_rect n * letters.cell_w, 0, letters.text_width("AB") + letters.spacing, letters.height, :white
      end
    end
  end

  # A handle a verb gave in setup, or nil where setup gave none, is asked `nil?` as Ruby asks it.
  def test_a_handle_from_setup_asked_nil
    plays_alike(spots: [[4, 102], [12, 102], [20, 102], [28, 102]], passes: 40) do
      screen :tiled
      image(:dark, "#" => :blue) { "########\n" * 8 }
      image(:light, "#" => :white) { "########\n" * 8 }
      tiles :set, "d" => :dark, "l" => :light
      bar = status_bar :bar, tiles: :set, top: 100, map: ["dddd"]
      letters = VBlank::Graphics::Fonts.default
      none = nil
      step = 0
      game_loop do
        step += 1
        step += 2 unless bar.nil?
        step += 4 unless letters.nil?
        step += 8 if none.nil?
        bar.set_tile((step / 15) % 4, 0, "l")
      end
    end
  end

  # --- a played true or false handed to a verb's setting ---

  # A number is no answer to `now:`, and the refusal names it in plain words, never as a Ruby object: printing the
  # game's own objects took minutes on a large game.
  def test_a_played_number_handed_to_now_is_refused_in_plain_words
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        screen :tiled
        image(:dark, "#" => :blue) { "########\n" * 8 }
        tiles :set, "d" => :dark
        bar = status_bar :bar, tiles: :set, top: 100, map: ["dddd"]
        step = 0
        game_loop do
          step += 1
          bar.set_tile 0, 0, "d", now: step
        end
      end
    end
    assert_match(/true or false/, error.message)
    refute_match(/#</, error.message, "the refusal names no Ruby object")
  end
end
