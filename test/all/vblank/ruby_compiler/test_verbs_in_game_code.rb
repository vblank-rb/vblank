# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# VBlank's verbs, their handles' methods and the blocks they take, written in per-frame code of a game on the
# compiler: each plays as it does on today's front end, every pass's picture and sound alike, or is refused naming
# the line.
class TestVerbsInGameCode < Minitest::Test
  include RubyAnswers

  PASSES = 40

  # --- a block run where the verb is written ---

  def test_inside_draws_its_block_in_its_area
    plays_alike do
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
    plays_alike do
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
    plays_alike do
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

  def test_a_block_given_to_layer_in_game_code_is_refused
    refused("layer", /A block given to `layer` cannot run on the console yet/, on: :compiled) do
      screen :tiled
      layers :top
      game_loop { layer(:top) { wait_vblank } }
    end
  end

  # --- the effect packs' verbs ---

  def test_iris_closes_and_opens
    plays_alike do
      screen :tiled, backdrop: :blue
      t = 0
      game_loop do
        t += 1
        iris_out at: [60 + t, 80], frames: 10 if t == 3
        iris_in frames: 10 if t == 20
      end
    end
  end

  def test_pixelate_breaks_up_the_picture_and_back
    plays_alike do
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
  end

  def test_music_fades_out_and_in
    plays_alike do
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
  end

  # The drawing is a routine of its own, which the game's per-frame code asks to be drawn again.
  def test_redraw_on_change_draws_its_block_after_a_change
    plays_alike do
      screen :bitmap, tear_free: true
      score = 0
      board = redraw_on_change(:board) { fill_rect 0, 0, score * 4 + 1, 8, :white }
      game_loop do
        score += 1 if score < 20
        board.changed if score % 5 == 0
        board.draw
      end
    end
  end

  # The block is run where `menu` is written, handed the rows; the handle says which row is picked.
  def test_menu_adds_its_rows_and_is_read_back
    plays_alike(keys: { 4 => %i[down], 12 => %i[down], 20 => %i[up] }) do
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
  end

  def test_a_block_given_to_a_menu_row_is_refused
    refused("item", /A block given to `item` cannot run on the console yet/, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        menu(:rows, at: [40, 20]) { |m| m.item("GO") { n += 1 } }
      end
    end
  end

  # A font's measures are known while building, and never change.
  def test_a_font_measured_in_game_code
    plays_alike do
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

  # --- a played true or false handed to a verb's setting ---

  # A press read as the game plays, handed to `now:`, picks each pass whether the cell is written at once or in the
  # gap between frames, as an `if` written around the two writes would.
  def test_a_played_flag_handed_to_now_writes_the_cell
    plays_alike(keys: { 3 => [:a], 4 => [:a], 11 => [:a] }) do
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
  end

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

  private

  # +game+ plays on the compiler as on today's front end: each pass's picture and the sounds it adds, alike, and
  # the picture changes as it plays. +keys+ are the buttons held on a frame, by its number.
  def plays_alike(passes: PASSES, keys: {}, &game)
    expected = passes_seen(:rewritten, passes, keys, &game)
    assert_operator expected.uniq.size, :>, 1, "the game must change as it plays"
    got = passes_seen(:compiled, passes, keys, &game)
    differs = expected.each_index.find { |at| expected[at] != got[at] }
    assert_nil differs, "built on the compiler, the game plays otherwise from pass #{differs}"
  end

  def passes_seen(front_end, passes, keys, &game)
    seen = []
    heard = 0
    player = game_player
    player.input_each_frame { |frame| keys.fetch(frame, []) }
    player.each_vblank do
      seen << [player.screen.shown.hash, player.audio.drop(heard)]
      heard = player.audio.size
    end
    player.run(built_program(front_end, &game), frames: passes)
    seen
  end
end
