# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A loop that makes a sprite on each round makes that many sprites, however long it is: Ruby makes
# one for every round, so the game has a place for each, not one for the loop.
class TestSpritesMadeInALongLoop < Minitest::Test
  include CompiledProgram

  SQUARE = {
    points: [[-1.0, 1.0, 2.0], [1.0, 1.0, 2.0], [1.0, -1.0, 2.0], [-1.0, -1.0, 2.0]].freeze,
    faces: [{ points: [0, 1, 2, 3].freeze, color: :red }.freeze].freeze
  }.freeze

  private def sprites_of(rounds, scene: false)
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      if scene
        scene(:play) { rounds.times { |i| sprite :dot, at: [i % 30 * 8, i / 30 * 8] } }
        where = 0
        game_loop do
          call({ 0 => :play }, number: where)
          where += 1 if pressed(:start) # a write, so that where is a number the game keeps
        end
      else
        rounds.times { |i| sprite :dot, at: [i % 30 * 8, i / 30 * 8] }
        game_loop { wait_vblank }
      end
    end
    program.walk.count { |node| node.kind == :object }
  end

  def test_a_loop_past_sixty_four_rounds_makes_a_sprite_for_each
    assert_equal [64, 65, 200], [64, 65, 200].map { |rounds| sprites_of(rounds) }
  end

  def test_the_same_in_a_scene
    assert_equal 100, sprites_of(100, scene: true)
  end

  # A scene a `case` picks is tried as a loop the game runs first. A name made from the round is
  # still a new name each round, as Ruby has it, however the loop is written.
  def test_names_made_from_the_round_make_a_sprite_for_each_in_a_scene_a_case_picks
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      scene(:counted) { 65.times { |i| sprite :"a#{i}", image: :dot, at: [i, 8] } }
      scene(:ranged) { (0...65).each { |i| sprite :"b#{i}", image: :dot, at: [i, 16] } }
      scene(:stepped) { 0.step(128, 2) { |i| sprite :"c#{i}", image: :dot, at: [i, 24] } }
      scene(:climbed) { 1.upto(65) { |i| sprite :"d#{i}", image: :dot, at: [i, 32] } }
      scene :walked do
        for i in 0...65
          name = :"e#{i}"
          sprite name, image: :dot, at: [i, 40]
        end
      end
      pick = 0
      game_loop do
        case pick
        when 0 then call :counted
        when 1 then call :ranged
        when 2 then call :stepped
        when 3 then call :climbed
        when 4 then call :walked
        end
        pick += 1 if pressed(:start)
      end
    end

    assert_equal 5 * 65, program.walk.count { |node| node.kind == :object }
  end

  # Ten sprites, so that every console can show them, made by the last rounds of a long loop.
  def test_the_sprite_of_a_round_past_the_sixty_fourth_is_shown
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      scene(:play) { 80.times { |i| sprite :"s#{i}", image: :dot, at: [i % 8 * 8, i / 8 * 8] if i >= 70 } }
      pick = 0
      game_loop do
        case pick
        when 0 then call :play
        end
      end
    end
    screen = game_player.run(program, frames: 3).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal [white, VBlank::Testing.shown(0)], [screen.pixel(7 * 8, 9 * 8), screen.pixel(8 * 8, 9 * 8)]
  end

  def test_a_sound_defined_on_a_round_past_the_sixty_fourth_can_be_played
    program = compiled_program do
      screen :bitmap
      scene :play do
        70.times { |i| define_sound :"z#{i}", frequency: 440 }
        beep :z69
      end
      pick = 0
      game_loop do
        case pick
        when 0 then call :play
        end
      end
    end

    assert_includes game_player.run(program, frames: 3).audio.map(&:first), :beep
  end

  def test_seventy_sets_of_sprite_tiles_are_declared_by_a_long_loop
    program = compiled_program do
      screen :tiled
      scene :play do
        70.times { |i| sprite_tiles :"z#{i}", count: 1, colors: %i[transparent red] }
        image :last, tiles_from: :z69, pieces: [[0, 0, 0]]
        sprite :last, at: [8, 8]
      end
      pick = 0
      game_loop do
        case pick
        when 0 then call :play
        end
      end
    end

    assert_equal [70, 1], %i[sprite_tiles object].map { |kind| program.walk.count { |node| node.kind == kind } }
  end

  # A long loop is walked as a loop of a known count first, and that walk is taken back. The names
  # it declared are taken back with it, so the next walk can declare them.
  def test_a_name_declared_on_a_line_of_a_long_loop_is_declared_one_time
    program = compiled_program do
      screen :tiled
      level = 1
      scene :play do
        70.times { |i| colors :"c#{i}", %i[transparent red] if level > 0 }
        70.times { |i| viewer :"v#{i}", at: [0, 0, 0] if level > 0 }
        70.times { |i| sprite_tiles :one, count: 1, colors: %i[transparent red] if i == 3 }
        70.times { |i| shading :dim, colors: %i[red green], levels: [[0, 1]] if i == 3 }
        70.times { |i| place :room, points: SQUARE[:points], faces: SQUARE[:faces] if i == 3 }
      end
      pick = 0
      game_loop do
        level += 1 if pressed(:a)
        case pick
        when 0 then call :play
        end
      end
    end

    assert_equal 1, program.walk.count { |node| node.kind == :sprite_tiles }
  end

  def test_places_and_shadings_of_a_long_loop_are_all_there
    program = compiled_program do
      screen :bitmap, tear_free: true
      scene :play do
        70.times { |i| shading :"shade#{i}", colors: %i[red green], levels: [[0, 1]] }
        70.times { |i| place :"room#{i}", points: SQUARE[:points], faces: SQUARE[:faces] }
        place :last, shading: :shade69, points: SQUARE[:points], faces: SQUARE[:faces]
        eye = viewer :eye, at: [0.0, 0.0, 0.0]
        draw_place :room69, seen_by: eye
      end
      pick = 0
      game_loop do
        case pick
        when 0 then call :play
        end
      end
    end

    assert_equal 70, program.walk.count { |node| node.kind == :shading }
  end

  # A `||=` keeps its answer and does not run again, so what it declared stays declared where the
  # walk it ran in is taken back: a loop left early, or one too long to write out.
  def test_a_list_of_colors_made_once_in_a_loop_left_early_stays_declared
    program = compiled_program do
      screen :tiled
      level = 1
      scene :play do
        10.times do
          @tint ||= colors(:tint, %i[transparent red])
          break if level > 50
        end
        image(:square, "#" => :red, colors: :tint) { "########\n" * 8 }
        sprite :square, at: [8, 8]
      end
      pick = 0
      game_loop do
        level += 1 if pressed(:a)
        case pick
        when 0 then call :play
        end
      end
    end
    red = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))

    assert_equal red, game_player.run(program, frames: 3).screen.pixel(8, 8)
  end

  def test_the_same_for_a_begin_block_in_a_long_loop
    program = compiled_program do
      screen :tiled
      rounds = 0
      scene :play do
        200.times do
          @ready ||= begin
            colors(:shade, %i[transparent red])
            true
          end
          rounds += 1
        end
        image(:square, "#" => :red, colors: :shade) { "########\n" * 8 }
        sprite :square, at: [8, 8]
      end
      pick = 0
      game_loop do
        case pick
        when 0 then call :play
        end
      end
    end
    red = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))

    assert_equal red, game_player.run(program, frames: 3).screen.pixel(8, 8)
  end

  def test_a_picture_with_a_block_under_a_test_in_a_long_loop_is_made_by_every_round
    program = compiled_program do
      screen :tiled
      level = 1
      scene :play do
        70.times { |i| image(:"p#{i}", "#" => :red) { "########\n" * 8 } if level > 0 }
        sprite :p69, at: [8, 8]
      end
      pick = 0
      game_loop do
        level += 1 if pressed(:a)
        case pick
        when 0 then call :play
        end
      end
    end
    red = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))

    assert_equal red, game_player.run(program, frames: 3).screen.pixel(8, 8)
  end
end
