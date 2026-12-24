# frozen_string_literal: true

require "test_helper"
require "differential"
require "status_bar_games"

# `shares_colors_with:` on `status_bar` and `background`: the two change colours together, by the
# field's number. Every game here is played on the interpreter and on each run's own build.
class TestStatusBarSharesColors < Minitest::Test
  include Differential
  include StatusBarGames

  OWN = %i[transparent red green].freeze
  STEPS = %i[yellow white cyan].freeze

  # A field and a bar of one-colour tiles drawn from OWN, three lists that show a colour of their
  # own in the tiles' first place. The bar is never told draw_with: it shares the field's step.
  # Step 3 is none of the lists, so both are drawn in their own colours then.
  private def shared_field_and_bar(&effect)
    compiled_program("A bar that shares its field's colours") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      STEPS.each_with_index { |color, at| colors :"s#{at}", [:transparent, color, :green] }
      tiles :ground, "#" => :solid
      field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
      status_bar :score, tiles: :ground, map: ["#" * 32, "#" * 32], top: screen_height - 16, shares_colors_with: field
      pass = 0
      game_loop do
        pass += 1
        field.draw_with %i[s0 s1 s2], showing: pass % 4
        instance_exec(pass, &effect) if effect
      end
    end
  end

  private def assert_bar_follows_field(prog, frames: (2..10))
    frames.map do |count|
      screen = game_player.run(prog, frames: count).screen
      assert_equal screen.pixel(4, 4), screen.pixel(4, screen_height - 4), "the bar shows the field's colour after #{count} frames"
      screen.pixel(4, screen_height - 4)
    end
  end

  def test_the_bar_shows_the_fields_step_on_every_frame
    shown = assert_bar_follows_field(shared_field_and_bar)

    assert_equal STEPS.map { |color| Color.resolve(color) }.sort, (shown & STEPS.map { |c| Color.resolve(c) }).uniq.sort
    assert_includes shown, RED, "its own colours, for a step past the lists"
  end

  def test_the_two_backends_agree
    [3, 5, 8].each { |frames| assert_backends_agree(shared_field_and_bar, frames: frames) }
  end

  def test_a_tint_in_force_covers_both
    prog = shared_field_and_bar { |_pass| fade :black, 50 }

    assert_bar_follows_field(prog, frames: (3..7))
    [4, 6].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  def test_a_bar_shows_only_the_lists_the_field_walks
    prog = compiled_program("A bar with one list of its field and one of its own") do
      screen :tiled
      colors :shared, OWN
      colors :plate_own, %i[transparent blue green]
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: :shared
      image :plate, width: 8, height: 8, data: Array.new(64, :blue), colors: :plate_own
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      tiles :ground, "#" => :solid
      tiles :plates, "#" => :solid, "." => :plate
      field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
      status_bar :score, tiles: :plates, map: ["#" * 16 + "." * 16] * 2, top: screen_height - 16, shares_colors_with: field
      pass = 0
      game_loop do
        pass += 1
        field.draw_with({ shared: %i[s0 s1] }, showing: pass % 3)
      end
    end
    (2..7).each do |frames|
      screen = game_player.run(prog, frames: frames).screen
      assert_equal screen.pixel(4, 4), screen.pixel(4, screen_height - 4)
      assert_equal BLUE, screen.pixel([screen_width - 20, 230].min, screen_height - 4), "a list the field does not walk stays"
    end
    [3, 5].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  # A shares with B through `recolor`: both draw with the list and both follow what it holds.
  private def following_one_list(shares)
    compiled_program("Two that follow one list") do
      screen :tiled
      colors :shared, OWN
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: :shared
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      tiles :ground, "#" => :solid
      field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
      bar = if shares
              status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
            else
              status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16
            end
      field.draw_with({ shared: :shared })
      bar.draw_with({ shared: :shared }) unless shares
      pass = 0
      game_loop do
        pass += 1
        recolor :shared, %i[s0 s1], showing: pass % 3
      end
    end
  end

  def test_two_that_follow_one_recolored_list_show_it_together
    [false, true].each do |shares|
      prog = following_one_list(shares)
      assert_bar_follows_field(prog, frames: (2..7))
      [3, 5].each { |frames| assert_backends_agree(prog, frames: frames) }
    end
  end

  # Two told their steps at different times keep their own colours, sharing nothing.
  def test_two_without_the_setting_each_keep_their_own_step
    prog = compiled_program("Two told at different times") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      tiles :ground, "#" => :solid
      field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16
      pass = 0
      game_loop do
        pass += 1
        field.draw_with %i[s0 s1], showing: 0 if pass == 2
        bar.draw_with %i[s0 s1], showing: 1 if pass == 4
      end
    end
    screen = game_player.run(prog, frames: 8).screen

    assert_equal Color.resolve(:yellow), screen.pixel(4, 4)
    assert_equal Color.resolve(:white), screen.pixel(4, screen_height - 4)
    assert_backends_agree(prog, frames: 8)
  end

  # No game loop: two told apart, at different moments, keep palettes of their own.
  def test_two_told_apart_with_no_game_loop_keep_their_own_colors
    prog = compiled_program("Told apart") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      tiles :ground, "#" => :solid
      field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16
      field.draw_with %i[s0 s1], showing: 0
      bar.draw_with %i[s0 s1], showing: 1
    end
    screen = game_player.run(prog, frames: 4).screen

    assert_equal Color.resolve(:yellow), screen.pixel(4, 4)
    assert_equal Color.resolve(:white), screen.pixel(4, screen_height - 4)
  end

  # No game loop, so no gap between frames: the two are written where the field was told.
  def test_a_program_with_no_game_loop_shows_the_fields_step_on_both
    prog = compiled_program("No game loop") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      tiles :ground, "#" => :solid
      field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
      status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
      field.draw_with %i[s0 s1], showing: 1
    end
    screen = game_player.run(prog, frames: 4).screen

    assert_equal Color.resolve(:white), screen.pixel(4, 4)
    assert_equal Color.resolve(:white), screen.pixel(4, screen_height - 4)
  end

  # A field and a bar in one scene, left for another scene and come back to.
  private def scenes_of_field_and_bar(bar_in_scene: true)
    compiled_program("Scenes that leave and return") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      image :other_art, width: 8, height: 8, data: Array.new(64, :blue), colors: %i[transparent blue green]
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      tiles :ground, "#" => :solid
      tiles :others, "#" => :other_art
      state = 0
      tick = 0
      field = nil
      unless bar_in_scene
        field = background :outer, tiles: :ground, map: Array.new(32) { "#" * 32 }
        status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
      end
      scene(:play) do
        if bar_in_scene
          field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
          status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
        end
        field.draw_with %i[s0 s1], showing: (tick / 2) % 3
      end
      scene(:away) do
        background :sea, tiles: :others, map: Array.new(32) { "#" * 32 } if bar_in_scene
      end
      game_loop do
        tick += 1
        state = 1 if tick == 5
        state = 0 if tick == 9
        call({ 0 => :play, 1 => :away }, number: state)
      end
    end
  end

  def test_a_scene_left_and_come_back_to_shows_one_step_on_both
    prog = scenes_of_field_and_bar
    (2..16).reject { |n| (5..9).cover?(n) }.each do |frames|
      screen = game_player.run(prog, frames: frames).screen
      assert_equal screen.pixel(4, 4), screen.pixel(4, screen_height - 4), "after #{frames} frames"
    end
    [3, 7, 10, 11, 14].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  # A title screen draws a background of the field's name and is never told draw_with, so it has
  # no step for a bar to follow, and the bar is declared in the play scene alone.
  def test_a_title_that_reuses_the_fields_name_shows_its_own_colors
    prog = compiled_program("A title with the field's name") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      tiles :ground, "#" => :solid
      state = 0
      tick = 0
      scene(:title) { background :field, tiles: :ground, map: Array.new(32) { "#" * 32 } }
      scene(:play) do
        field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
        status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
        field.draw_with %i[s0 s1], showing: (tick / 2) % 3
      end
      game_loop do
        tick += 1
        state = 1 if tick == 4
        state = 0 if tick == 10
        state = 1 if tick == 14
        call({ 0 => :title, 1 => :play }, number: state)
      end
    end
    [2, 3, 12, 13].each do |frames|
      assert_equal RED, game_player.run(prog, frames: frames).screen.pixel(4, 4), "the title, after #{frames} frames"
    end
    [6, 7, 8, 9, 16, 17].each do |frames|
      screen = game_player.run(prog, frames: frames).screen
      assert_equal screen.pixel(4, 4), screen.pixel(4, screen_height - 4), "the play scene, after #{frames} frames"
    end
    [3, 7, 12, 17].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  def test_sharers_of_fields_that_follow_one_list_in_two_scenes_agree_on_every_frame
    prog = compiled_program("Sharers that follow a list") do
      screen :tiled
      colors :shared, OWN
      colors :s0, %i[transparent yellow white red]
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: :shared
      tiles :ground, "#" => :solid
      state = 0
      tick = 0
      [%i[one first bar_one], %i[two second bar_two]].each do |name, field_name, bar_name|
        scene(name) do
          field = background field_name, tiles: :ground, map: Array.new(32) { "#" * 32 }
          status_bar bar_name, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
          field.draw_with({ shared: :shared })
        end
      end
      game_loop do
        tick += 1
        recolor :shared, %i[s0], showing: (tick / 5) % 2
        state = (tick / 8) % 2
        call({ 0 => :one, 1 => :two }, number: state)
      end
    end

    assert_backends_agree(prog, frames: 60)
  end

  # The field is up in one scene and the bar in two. +walked+ has the field's number change while
  # it is away; else it is one number for good.
  private def bar_in_more_scenes_than_its_field(walked:)
    compiled_program("A bar in more scenes than its field") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      image :other_art, width: 8, height: 8, data: Array.new(64, :blue), colors: %i[transparent blue green]
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      tiles :ground, "#" => :solid
      tiles :others, "#" => :other_art
      state = 0
      tick = 0
      field = nil
      scene(:play) do
        field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
        status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
        field.draw_with %i[s0 s1], showing: 1 unless walked
      end
      scene(:away) do
        background :sea, tiles: :others, map: Array.new(32) { "#" * 32 }
        status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
      end
      func(:walk) { field.draw_with %i[s0 s1], showing: (tick / 2) % 3 } if walked
      game_loop do
        tick += 1
        state = (tick / 7) % 2
        call :walk if walked
        call({ 0 => :play, 1 => :away }, number: state)
      end
    end
  end

  def test_a_bar_in_more_scenes_than_its_field_shows_the_fields_number_in_each
    assert_backends_agree(bar_in_more_scenes_than_its_field(walked: false), frames: 30)
  end

  def test_a_bar_in_more_scenes_than_its_field_follows_it_while_the_field_is_away
    assert_backends_agree(bar_in_more_scenes_than_its_field(walked: true), frames: 30)
  end

  # The field's name is up in two scenes, told draw_with in one, and the bar in that one.
  def test_a_field_name_in_more_scenes_than_the_bar_shows_right_in_each_with_one_number
    prog = compiled_program("A field name in more scenes than the bar") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      colors :s0, %i[transparent yellow green]
      tiles :ground, "#" => :solid
      state = 0
      tick = 0
      scene(:title) { background :field, tiles: :ground, map: Array.new(32) { "#" * 32 } }
      scene(:play) do
        field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
        status_bar :score, tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
        field.draw_with %i[s0], showing: 0
      end
      game_loop do
        tick += 1
        state = (tick / 7) % 2
        call({ 0 => :title, 1 => :play }, number: state)
      end
    end

    assert_backends_agree(prog, frames: 30)
  end

  def test_a_bar_outside_scenes_beside_a_field_outside_scenes_agrees
    prog = scenes_of_field_and_bar(bar_in_scene: false)

    [3, 6, 10, 14].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  # A field and a bar in each of two scenes, each pair sharing, under one name each when
  # +fields+ gives one name.
  private def bar_per_scene(fields: %i[field field], bars: %i[score score])
    compiled_program("A bar in each scene") do
      screen :tiled
      image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      image :other_art, width: 8, height: 8, data: Array.new(64, :blue), colors: %i[transparent blue green]
      colors :s0, %i[transparent yellow green]
      colors :s1, %i[transparent white green]
      colors :t0, %i[transparent magenta green]
      colors :t1, %i[transparent cyan green]
      tiles :ground, "#" => :solid
      tiles :others, "#" => :other_art
      state = 0
      tick = 0
      scene(:upper) do
        field = background fields[0], tiles: :ground, map: Array.new(32) { "#" * 32 }
        status_bar bars[0], tiles: :ground, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
        field.draw_with %i[s0 s1], showing: (tick / 2) % 3
      end
      scene(:lower) do
        field = background fields[1], tiles: :others, map: Array.new(32) { "#" * 32 }
        status_bar bars[1], tiles: :others, map: ["#" * 32] * 2, top: screen_height - 16, shares_colors_with: field
        field.draw_with %i[t0 t1], showing: (tick / 3) % 3
      end
      game_loop do
        tick += 1
        state = 1 if tick == 6
        state = 0 if tick == 13
        call({ 0 => :upper, 1 => :lower }, number: state)
      end
    end
  end

  def test_one_bar_and_field_name_in_two_scenes_show_one_step_on_every_frame
    prog = bar_per_scene
    (2..20).each do |frames|
      screen = game_player.run(prog, frames: frames).screen
      assert_equal screen.pixel(4, 4), screen.pixel(4, screen_height - 4), "after #{frames} frames"
    end
    [3, 7, 9, 14, 17].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  def test_names_of_their_own_in_two_scenes_each_follow_their_field
    prog = bar_per_scene(fields: %i[upper lower], bars: %i[upper_score lower_score])
    (2..20).each do |frames|
      screen = game_player.run(prog, frames: frames).screen
      assert_equal screen.pixel(4, 4), screen.pixel(4, screen_height - 4), "after #{frames} frames"
    end
    [3, 7, 9, 14, 17].each { |frames| assert_backends_agree(prog, frames: frames) }
  end

  def test_one_bar_name_sharing_two_field_names_is_refused
    error = assert_raises(ArgumentError) { bar_per_scene(fields: %i[upper lower]) }

    assert_match(/name of its own/, error.message)
  end

  def test_a_sharer_in_fewer_scenes_than_its_leader_is_refused
    error = refused do |field|
      scene(:one) { status_bar :score, tiles: :ground, map: ["#"], top: 128, shares_colors_with: field }
      field.draw_with :s0
      pick = 0
      game_loop do
        pick += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :one }, number: pick)
      end
    end

    assert_match(/outside every scene/, error.message)
  end

  private def refused(&setting)
    assert_raises(ArgumentError) do
      compiled_program("Refused") do
        screen :tiled
        image :solid, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
        image :plate, width: 8, height: 8, data: Array.new(64, :blue), colors: %i[transparent blue green]
        colors :s0, %i[transparent yellow green]
        tiles :ground, "#" => :solid
        tiles :plates, "#" => :plate
        field = background :field, tiles: :ground, map: Array.new(32) { "#" * 32 }
        instance_exec(field, &setting)
      end
    end
  end

  def test_a_setting_that_is_not_a_background_is_refused
    error = refused { |_field| status_bar :score, tiles: :ground, map: ["#"], top: 128, shares_colors_with: :field }

    assert_match(/shares_colors_with/, error.message)
    assert_match(/not a background/, error.message)
  end

  # Scene blocks run after the lines around them, so a field a scene declares is still nil on a
  # line outside every scene.
  def test_a_field_that_does_not_exist_yet_is_refused
    error = refused do
      field = nil
      scene(:one) { field = background :inner, tiles: :ground, map: ["#"] }
      status_bar :score, tiles: :ground, map: ["#"], top: 128, shares_colors_with: field
    end

    assert_match(/does not exist yet/, error.message)
    assert_match(/in the scene/, error.message)
  end

  def test_a_background_given_nil_is_refused
    error = refused { |_field| background :more, tiles: :ground, map: ["#"], shares_colors_with: nil }

    assert_match(/does not exist yet/, error.message)
  end

  # A `func` is outside every scene too, and its lines can run after a scene's.
  def test_a_bar_outside_scenes_sharing_with_a_field_in_a_scene_is_refused
    error = refused do
      field = nil
      scene(:one) do
        field = background :inner, tiles: :ground, map: ["#"]
        field.draw_with :s0
      end
      func(:hud) { status_bar :score, tiles: :ground, map: ["#"], top: 128, shares_colors_with: field }
      pick = 0
      game_loop do
        pick += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :one }, number: pick)
        call :hud
      end
    end

    assert_match(/outside every scene/, error.message)
    assert_match(/in the scene/, error.message)
  end

  def test_a_bar_that_shares_and_draws_with_is_refused
    error = refused do |field|
      bar = status_bar :score, tiles: :ground, map: ["#"], top: 128, shares_colors_with: field
      field.draw_with :s0
      bar.draw_with :s0
    end

    assert_match(/cannot also use draw_with/, error.message)
  end

  def test_sharing_with_a_layer_that_shares_is_refused
    error = refused do |field|
      bar = status_bar :score, tiles: :ground, map: ["#"], top: 128, shares_colors_with: field
      background :more, tiles: :ground, map: ["#"], shares_colors_with: bar
      field.draw_with :s0
    end

    assert_match(/cannot also be shared with/, error.message)
  end

  def test_a_bar_with_no_list_of_the_fields_is_refused
    error = refused do |field|
      status_bar :score, tiles: :plates, map: ["#"], top: 128, shares_colors_with: field
      field.draw_with :s0
    end

    assert_match(/never change/, error.message)
  end

  def test_a_field_never_told_draw_with_is_refused
    error = refused { |field| status_bar :score, tiles: :ground, map: ["#"], top: 128, shares_colors_with: field }

    assert_match(/draw_with/, error.message)
  end

  def test_a_turning_background_keeps_the_refusal_draw_with_has
    error = refused do |field|
      spun = background :spun, tiles: :ground, map: ["#"], shares_colors_with: field
      spun.rotate!(1)
      field.draw_with :s0
    end

    assert_match(/turn/, error.message)
  end
end
