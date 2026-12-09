# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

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

# A scene that makes one part, and keeps what its part's step gave.
class AnswerSceneSetupOne < VBlank::Scene
  attr_reader :part, :got

  def initialize(made)
    @part = AnswerSceneSetupPart.new(made)
    @got = 0
  end

  def update = @got = @part.step
  def restart = @part.restart
end

# A scene whose part is made with the part of the scene before it.
class AnswerSceneSetupTwo < VBlank::Scene
  attr_reader :got

  def initialize(made, first)
    @first = first
    @part = AnswerSceneSetupPart.new(made, [1, 2], first)
    @got = 0
  end

  def update = @got = @part.step + @first.steps
end

# A scene whose setup changes a number and an Array the game handed it.
class AnswerSceneSetupAdds < VBlank::Scene
  def initialize(total, names, numbers, name, by)
    total.n += by
    names << name
    total.n += numbers.next
  end

  def update = nil
end

# A scene that has nothing to show or do.
class AnswerSceneSetupIdle < VBlank::Scene
  def update = nil
end

class AnswerSceneSetupTotal
  attr_accessor :n

  def initialize = @n = 0
end

# A scene with a part made from a number as setup had it.
class AnswerSceneSetupListed < VBlank::Scene
  def initialize(made, number) = @part = AnswerSceneSetupPart.new(made, [number])
  def list = @part.list
  def update = nil
end

# A scene with a sprite of its own, at +at+.
class AnswerSceneSetupShowing < VBlank::Scene
  def initialize(name, at) = sprite(name, image: :block, at: at)
  def update = nil
end

# The scenes' setup is Ruby, in Ruby's order: what a part made in one scene's initialize is, and what it changes, is what
# Ruby says, pass by pass.
class TestSceneSetup < Minitest::Test
  include RubyAnswers

  def test_parts_made_in_order_change_the_ones_before_them
    agrees("a part's initialize changes an earlier part", reads: %i[m n], passes: 8, on: COMPILER) do
      made = []
      mode = 0
      k = m = n = 0
      first = scene AnswerSceneSetupOne, made
      second = scene AnswerSceneSetupTwo, made, first.part
      game_loop do
        k += 1
        if mode == 0
          first.update
          m += first.got
          mode = 1 if k == 3
        else
          second.update
          n += second.got
          first.restart if k == 6
        end
      end
    end
  end

  def test_setup_changes_a_number_and_an_array_the_game_handed_it_once
    agrees("total += 1, Array <<, an iterator", reads: %i[m], passes: 6, on: COMPILER) do
      total = AnswerSceneSetupTotal.new
      names = []
      numbers = [4, 5, 6].each
      mode = 0
      k = m = 0
      one = scene AnswerSceneSetupAdds, total, names, numbers, :one, 1
      two = scene AnswerSceneSetupAdds, total, names, numbers, :two, 2
      total.n += names.size * 100
      game_loop do
        k += 1
        if mode == 0
          one.update
          m += total.n
          mode = 1 if k == 3
        else
          two.update
          m -= total.n
        end
      end
    end
  end

  # A number a pass changes is setup's in the part, and the pass's where the part is read.
  def test_a_part_keeps_the_number_setup_had
    agrees("scene Listed, number with a number game code changes", reads: %i[m k], passes: 6, on: COMPILER) do
      made = []
      mode = 0
      k = 2
      m = 0
      k += 5
      idle = scene AnswerSceneSetupIdle
      listed = scene AnswerSceneSetupListed, made, k
      game_loop do
        k += 1
        if mode == 0
          idle.update
          mode = 1 if k == 9
        else
          listed.update
          m += (listed.list[0] * 10) + k
        end
      end
    end
  end

  # A bend written in the scene's body is asked for each row, not when the line runs, so it is refused, naming where it goes.
  def test_a_bend_in_a_scene_body_is_refused_naming_the_scene_class
    refused("scroll_each_row in a scene", /`scroll_each_row` in code that runs as the game plays.*`initialize` of a scene class/m, on: :compiled) do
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

  # The scene whose parts show is the one whose `update` ran last, and its sprite is put up in the gap after that pass
  # (the framework's drawing lags a pass). Where every copy is kept (shortcut copies_left_out off) the dispatch must still
  # be on the variable itself, not a copy of it made as the pass began, which shows the first scene's sprite a frame too long.
  def test_the_scene_shown_is_the_one_the_pass_leaves_up_with_every_copy_kept
    [VBlank::RubyCompiler::Shortcuts::ALL_ON, VBlank::RubyCompiler::Shortcuts.without(:copies_left_out)].each do |shortcuts|
      program = built_program(:compiled, shortcuts: shortcuts) do
        screen :tiled
        image(:block, "#" => :red) { "########\n" * 8 }
        first = scene AnswerSceneSetupShowing, :one, [10, 10]
        second = scene AnswerSceneSetupShowing, :two, [50, 50]
        k = 0
        game_loop do
          k += 1
          if k < 4
            first.update
          else
            second.update
          end
        end
      end

      shown = []
      player = game_player
      player.each_vblank { shown << player.sprites.map(&:x) }
      player.run(program, frames: 7)

      # Pass 4 is the first the second scene runs, so its sprite is up from the picture after that pass on.
      assert_equal [[10], [10], [10], [50], [50]], shown[2..6], "shortcuts off: #{shortcuts.off.inspect}"
    end
  end

  # `in_scene` is gone: its line is refused, saying to write the scene as a class.
  def test_in_scene_is_refused_naming_the_scene_class
    both_front_ends_refuse("in_scene above game_loop") do
      in_scene(:one) { 1 }
      scene(:one) { 1 }
      game_loop { call :one }
    end
  end

  def test_in_scene_in_game_code_is_refused_naming_the_scene_class
    both_front_ends_refuse("in_scene in a scene") do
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

  private def both_front_ends_refuse(name, &game)
    %i[rewritten compiled].each do |front_end|
      # Only today's front end must say a scene class needs the compiler; the compiler builds the class.
      words = front_end == :rewritten ? /plain_ruby: :compiled/ : /write the scene as a class/
      refused("#{name}, #{front_end}", /`in_scene`.*not a verb any more.*#{words}.*VBlank::Scene/m, on: front_end, &game)
    end
  end
end
