# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
VBlank.require_game_file "../../../scene_setup_parts"

# A part of a game's that is counted in +made+, and keeps what it is given.
class AnswerSceneSetupPart
  def initialize(made, list = [], other = nil)
    made << made.size
    @list = list
    @other = other
    @steps = 0
    other&.note
    @number = made.size
  end

  attr_reader :list, :number, :steps

  def note = @steps += 10

  def step
    @steps += 1
    @other&.note if @steps == 3
    @steps + @number
  end

  def restart = @steps = 0
end

# The blocks of in_scene are setup, in Ruby's order: what a part made in one is, and what it changes, is what Ruby says, pass by pass.
class TestSceneSetup < Minitest::Test
  include RubyAnswers

  def test_parts_made_in_order_change_the_ones_before_them
    { compiled: AnswerSceneSetupPart, rewritten: AnswerSceneSetupRead }.each { |front_end, part| parts_made_in_order(front_end, part) }
  end

  private def parts_made_in_order(front_end, part)
    agrees("a part's initialize changes an earlier part", reads: %i[m n], passes: 8, on: [front_end]) do
      made = []
      mode = 0
      k = m = n = 0
      first = in_scene(:one) { part.new(made) }
      second = in_scene(:two) { part.new(made, [1, 2], first) }
      scene(:one) do
        m += first.step
        mode = 1 if k == 3
      end
      scene(:two) do
        n += second.step + first.steps
        first.restart if k == 6
      end
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_block_changes_a_local_a_global_and_an_array_of_setup_once
    agrees("total += 1, $counted, Array <<, an iterator", reads: %i[m], passes: 6, on: COMPILER) do
      total = 0
      names = []
      numbers = [4, 5, 6].each
      mode = 0
      k = m = 0
      in_scene(:one) { total += 1; names << :one; total += numbers.next }
      in_scene(:two) { total += 2; names << :two; total += numbers.next }
      in_scene(:one) { total += names.size * 100 }
      scene(:one) do
        m += total
        mode = 1 if k == 3
      end
      scene(:two) { m -= total }
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  # A number a pass changes is setup's in the part, and the pass's where the part is read.
  def test_a_part_keeps_the_number_setup_had
    agrees("in_scene { Part.new(list) } with a number game code changes", reads: %i[m k], passes: 6, on: COMPILER) do
      made = []
      mode = 0
      k = 2
      m = 0
      part = in_scene(:two) { k += 5; AnswerSceneSetupPart.new(made, [k]) }
      scene(:one) { mode = 1 if k == 9 }
      scene(:two) { m += (part.list[0] * 10) + k }
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  # The block's own answer, nil and a value left early with `next`.
  def test_the_blocks_answer
    agrees("nil, next 7, break 8 from in_scene", reads: %i[m], passes: 3, on: COMPILER) do
      mode = 0
      k = m = 0
      none = in_scene(:one) { nil }
      early = in_scene(:one) do
        next 7 if k.zero?

        9
      end
      left = in_scene(:one) { break 8 }
      scene(:one) do
        m += early + left
        m += 100 if none.nil?
        mode = 1 if k == 9
      end
      scene(:two) { m += 1 }
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  # Made above game code's use of it, by a part's own method.
  def test_a_part_makes_its_scenes_parts
    agrees("builder.in_scene in a method of the game's", reads: %i[m], passes: 5, on: COMPILER) do
      made = []
      mode = 0
      k = m = 0
      make = ->(game, name) { game.in_scene(name) { AnswerSceneSetupPart.new(made) } }
      one = make.call(self, :one)
      two = make.call(self, :two)
      scene(:one) do
        m += one.step
        mode = 1 if k == 2
      end
      scene(:two) { m += two.step * 100 }
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  # A bend declared where the scene's parts are made, whose block reads a number the scene's body changes: asked each
  # row as the screen is drawn, so the rows of the picture slide as the number moves.
  def test_a_bend_declared_in_in_scene_follows_the_number_the_scene_changes
    game = proc do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      split_line = 40
      slide = 0
      in_scene(:title) do
        logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
        logo.scroll_each_row { |row| row >= split_line ? slide : 0 }
      end
      state = 0
      scene(:title) do
        slide += 1
        state = 1 if slide > 100
      end
      scene(:other) { slide += 1 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :other
        end
      end
    end
    bar_rows = lambda do |passes|
      screen = game_player.run(built_program(:compiled, &game), frames: passes).screen
      [10, 60].map { |y| (0...12).map { |x| screen.pixel(x, y).to_i.zero? ? "." : "R" }.join }
    end
    first = bar_rows.call(2)
    later = bar_rows.call(5)
    assert_equal "RR......RR..", first.first, "above the split line the bars sit as drawn"
    assert_equal "RR......RR..", later.first
    refute_equal first.last, later.last, "below the split line the bars slid as the scene's number grew"
  end

  # A bend written in the scene's body is asked for each row, not when the line runs, so it is refused, naming where it goes.
  def test_a_bend_in_a_scene_body_is_refused_naming_in_scene
    refused("scroll_each_row in a scene", /`scroll_each_row` in code that runs as the game plays.*in `in_scene\(:name\)`.*initialize/m, on: :compiled) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      slide = 0
      state = 0
      scene(:title) do
        logo.scroll_each_row { |row| row >= 40 ? slide : 0 }
        slide += 1
        state = 1 if slide > 100
      end
      scene(:other) { slide += 1 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :other
        end
      end
    end
  end

  def test_game_code_is_no_place_for_it
    refused("in_scene in a scene", /`in_scene` in code that runs as the game plays cannot run on the console\..*setup, and runs one time.*To fix this, write it above `game_loop`/m, on: :compiled) do
      mode = k = 0
      scene(:one) do
        in_scene(:one) { 1 }
        k += 1
      end
      game_loop do
        case mode
        when 0, 1 then call :one
        end
        mode = k % 2
      end
    end
  end

  # The first build of a game knows no number a `case` picks scenes by, so no scene of it is picked.
  def test_a_scene_no_case_picks_is_refused_once_the_build_is_settled
    refused("in_scene(:two)", /`in_scene\(:two\)` at .* is for a scene that the game loop never picks/, on: :compiled) do
      mode = k = 0
      in_scene(:two) { 1 }
      scene(:one) { k += 1 }
      scene(:two) { k += 2 }
      game_loop do
        case mode
        when 0, 1 then call :one
        end
        mode = k % 2
      end
    end
  end

  # The scene whose parts show is the one the game's own variable names as the pass leaves it, not the one it named as
  # the pass began: the sprite of the second scene is up as soon as the pass that hands over to it has ended. Where every
  # copy is kept (shortcut copies_left_out off) the dispatch must still be on the variable itself, not a copy of it
  # made as the pass began, which shows the first scene's sprite a frame too long.
  def test_the_scene_shown_is_the_one_the_pass_leaves_up_with_every_copy_kept
    [VBlank::RubyCompiler::Shortcuts::ALL_ON, VBlank::RubyCompiler::Shortcuts.without(:copies_left_out)].each do |shortcuts|
      program = built_program(:compiled, shortcuts: shortcuts) do
        screen :tiled
        image(:block, "#" => :red) { "########\n" * 8 }
        in_scene(:first) { sprite(:one, image: :block, at: [10, 10]) }
        in_scene(:second) { sprite(:two, image: :block, at: [50, 50]) }
        state = 0
        k = 0
        scene(:first) do
          k += 1
          state = 1 if k >= 3
        end
        scene(:second) { k += 1 }
        game_loop do
          case state
          when 0 then call :first
          when 1 then call :second
          end
        end
      end

      shown = []
      player = game_player
      player.each_vblank { shown << player.sprites.map(&:x) }
      player.run(program, frames: 6)

      # The sprites are put up in the gap after a pass, from what the pass before left (the framework's drawing lags a
      # pass). Pass 3 sets `state`, so the second scene's sprite is up from the picture after pass 4 on.
      assert_equal [[10], [10], [50], [50]], shown[2..5], "shortcuts off: #{shortcuts.off.inspect}"
    end
  end
end
