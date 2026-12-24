# frozen_string_literal: true

require "test_helper"

# What a game built through the DSL does when it plays: its variables, its picture and its sound
# on the interpreter, which is the answer key every lowering is checked against. Each test builds
# a small game with a different kind of verb and asserts the result a player would see, not the
# tree the verbs build.
class TestBuilderIR < Minitest::Test
  # Build through the DSL and hand back the program, finalized as a real build does it.
  private def tree(&block)
    builder = Builder.new
    builder.instance_eval(&block)
    builder.finalize_program
    builder.program
  end

  def test_variable_ops_change_the_variables_as_named
    played = game_player.run(tree {
      x = 5
      y = 10
      z = 0
      w = 0
      game_loop do
        y += 1 if pressed(:a) # a write, so that y is a number the game keeps
        x += 3                # a plain number: 8
        x -= y                # another variable: -2
        z = x                 # -2
        z = -z # 2
        w = z
        w = w.abs # 2
        z = -z.abs # -2
        x = x.clamp(0, 100)  # -2 is below 0: 0
        halt
      end
    })

    assert_equal 0, played[:x]
    assert_equal 10, played[:y]
    assert_equal(-2, played[:z])
    assert_equal 2, played[:w]
  end

  def test_clamp_keeps_a_number_inside_its_range_from_either_side
    played = game_player.run(tree {
      low = -5
      high = 150
      inside = 40
      game_loop do
        low = low.clamp(0, 100)
        high = high.clamp(0, 100)
        inside = inside.clamp(0, 100)
        halt
      end
    })

    assert_equal [0, 100, 40], [played[:low], played[:high], played[:inside]]
  end

  def test_the_built_tree_runs_in_the_interpreter
    got = tree do
      x = 10
      game_loop do
        x += 100         # 110
        x = x.clamp(0, 20)   # -> 20
        halt
      end
    end
    assert_equal 20, game_player.run(got)[:x]
  end

  def test_draw_ops_paint_the_screen_in_the_order_written
    picture = game_player.run(tree {
      screen :bitmap
      clear_screen :black
      pixel 10, 20, :red
      fill_rect 5, 5, 4, 3, :green
      fill_rect 100, 50, 2, 12, :gray
      ball_x = 70
      game_loop do
        ball_x += 1 if pressed(:a) # a write, so that ball_x is a number the game keeps
        draw_rect_at ball_x, 40, 4, 4, :white # a variable x position
        halt
      end
    }).screen
    color = ->(name) { VBlank::Testing.shown(name) } # as the console shows it

    assert_equal color.call(:black), picture.pixel(0, 0)
    assert_equal color.call(:red), picture.pixel(10, 20)
    assert_equal color.call(:green), picture.pixel(8, 7)
    assert_equal color.call(:black), picture.pixel(9, 7), "the rectangle is four wide"
    assert_equal color.call(:gray), picture.pixel(101, 61)
    assert_equal color.call(:black), picture.pixel(102, 61), "the rectangle is two wide"
    assert_equal [color.call(:black), color.call(:white), color.call(:white), color.call(:black)],
                 [69, 70, 73, 74].map { |x| picture.pixel(x, 41) }, "four wide from the variable's x"
    assert_equal [color.call(:black), color.call(:white), color.call(:white), color.call(:black)],
                 [39, 40, 43, 44].map { |y| picture.pixel(71, y) }, "four tall from y 40"
  end

  def test_text_draws_in_the_colour_asked_and_leaves_the_rest
    picture = game_player.run(tree {
      screen :bitmap
      clear_screen :black
      draw_text "HI", 40, 30, :white
    }).screen
    white = VBlank::Graphics::Color.resolve(:white)
    lit = (30...40).sum { |y| (40...56).count { |x| picture.pixel(x, y) == white } }

    assert_operator lit, :>, 0
    assert_equal VBlank::Graphics::Color.resolve(:black), picture.pixel(0, 0)
  end

  def test_the_built_draw_tree_renders_in_the_interpreter
    got = tree do
      screen :bitmap
      clear_screen :black
      pixel 10, 20, :red
      fill_rect 5, 5, 4, 3, :green
    end
    picture = game_player.run(got).screen
    assert_equal VBlank::Graphics::Color.resolve(:red), picture.pixel(10, 20)
    assert_equal VBlank::Graphics::Color.resolve(:green), picture.pixel(5, 5)
    assert_equal VBlank::Graphics::Color.resolve(:black), picture.pixel(0, 0)
  end

  # ---- control flow: conditions, routines, scenes ----

  # A game that adds one each pass through a routine, ten more while UP is held, and starts over
  # past five.
  private def counting_game
    tree do
      x = 0
      func :bump do
        x += 1
      end
      game_loop do
        wait_vblank
        x = 0 if x > 5
        call :bump
        x += 10 if held(:up)
      end
    end
  end

  def test_a_test_a_routine_and_a_held_button_each_change_the_count
    assert_equal 3, game_player.run(counting_game, frames: 3)[:x], "no button: one each pass"
  end

  def test_a_held_button_adds_ten_each_pass_until_the_test_starts_it_over
    # Passes: 0 -> 11 (bump, up) -> 0 (over five) then 1 and 11.
    assert_equal 11, game_player.hold(:up).run(counting_game, frames: 2)[:x]
    assert_equal 1, game_player.hold(:up).run(counting_game, frames: 1)[:x] - 10
  end

  def test_scenes_picked_by_a_number_run_the_one_the_number_names
    scenes = lambda do |state|
      tree do
        picked = state
        scene :title do
          clear_screen :black
        end
        scene :playing do
          clear_screen :white
        end
        game_loop do
          picked += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
          call({ 0 => :title, 1 => :playing }, number: picked)
        end
      end
    end
    pixel = ->(state) { game_player.run(scenes.call(state), frames: 2).screen.pixel(0, 0) }

    assert_equal VBlank::Graphics::Color.resolve(:black), pixel.call(0)
    assert_equal VBlank::Graphics::Color.resolve(:white), pixel.call(1)
  end

  def test_a_press_test_runs_its_body_once_however_long_the_button_is_held
    got = tree do
      go = 0
      game_loop { go += 1 if pressed(:start) }
    end

    assert_equal 0, game_player.run(got, frames: 3)[:go]
    assert_equal 1, game_player.hold(:start).run(got, frames: 3)[:go]
  end

  def test_the_built_control_flow_tree_runs_in_the_interpreter
    got = tree do
      x = 0
      func :bump do
        x += 1
      end
      game_loop do
        call :bump
        halt if x >= 3
      end
    end
    assert_equal 3, game_player.run(got)[:x]
  end

  # ---- sound ----

  def test_sound_ops_make_the_sounds_named
    audio = game_player.run(tree {
      enable_sound
      define_sound :hit, frequency: 880, duty: :quarter, decay: :fast, volume: 12
      beep :hit
      stop_music
    }).audio

    assert_equal [:enabled], audio[0]
    assert_equal VBlank::Audio::Sound::Effect.new(frequency: 880, duty: :quarter, decay: :fast, volume: 12), audio[1][1]
    assert_equal 2, audio.length, "no tune is playing, so stopping the music makes no sound"
  end

  def test_a_sound_keeps_the_duty_decay_and_volume_it_was_defined_with
    audio = game_player.run(tree {
      enable_sound
      define_sound :soft, frequency: 440, duty: :half, decay: :slow, volume: 5
      beep :soft
    }).audio

    assert_equal [440, :half, :slow, 5], audio[1][1].then { |sound| [sound.frequency, sound.duty, sound.decay, sound.volume] }
  end

  def test_a_song_started_plays_its_first_note
    audio = game_player.run(tree {
      enable_sound
      song :tune do
        tempo 120
        note :C4, :quarter
        rest :quarter
      end
      play_song :tune
      game_loop { wait_vblank }
    }, frames: 3).audio
    notes = audio.select { |entry| entry[0] == :note }

    assert_equal [[:note, :tune, 262]], notes, "C4 is 262 Hz, played once"
  end

  def test_the_built_sound_tree_runs_in_the_interpreter
    got = tree do
      enable_sound
      beep :high
      stop_music
    end
    audio = game_player.run(got).audio
    assert_equal [:enabled], audio[0]
    assert_equal 880, audio[1][1].frequency # :high resolves to 880 Hz
    assert_equal 2, audio.length, "no tune is playing, so stopping the music makes no sound"
  end

  # ---- everything together: draws + sound + control + funcs in one program ----

  def test_a_full_mini_program_builds_and_runs
    got = tree do
      screen :bitmap
      enable_sound
      score = 0
      func :award do
        score += 1
        beep :high
      end
      game_loop do
        wait_vblank
        call :award
        if score >= 2
          stop_music
          halt
        end
      end
    end

    i = game_player.run(got)
    assert_equal 2, i[:score]
    assert_equal 2, i.audio.count { |e| e[0] == :beep } # awarded twice
  end
end
