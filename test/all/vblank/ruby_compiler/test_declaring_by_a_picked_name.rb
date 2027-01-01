# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A sprite, a picture or a sound is made as the game is built, so the build must know its name.
# Where only the running game can tell it, and the game has nothing the name can pick, the line is
# refused in plain words in place of doing nothing.
class TestDeclaringByAPickedName < Minitest::Test
  include CompiledProgram

  # The refusal of a game whose scene is +line+, where `level` is a number the game changes.
  private def refusal_of(&line)
    assert_raises(VBlank::RubyCompiler::Refused) do
      compiled_program do
        screen :tiled
        image(:dot, "#" => :white) { "########\n" * 8 }
        timer :t1, per_second: 60
        colors :c1, %i[transparent red]
        level = 2
        mode = :calm
        scene(:play) { instance_exec(level, &line) }
        pick = 0
        game_loop do
          level += 1 if pressed(:a)
          mode = :wild if pressed(:b)
          case pick
          when 0 then call :play
          end
        end
      end
    end.message
  end

  def test_a_name_made_from_a_number_the_game_works_out_is_refused
    assert_match(/`sprite` given a name the game picks/, refusal_of { |level| sprite :"s#{level}", at: [8, 8] })
  end

  def test_the_other_verbs_that_make_a_thing_refuse_it_too
    {
      viewer: refusal_of { |level| viewer :"z#{level}", at: [0, 0, 0] },
      save_var: refusal_of { |level| save_var :"z#{level}", 0 },
      define_sound: refusal_of { |level| define_sound :"z#{level}", frequency: 440 },
      shading: refusal_of { |level| shading :"z#{level}", colors: %i[red green], levels: [[0, 1]] },
      place: refusal_of { |level| place :"z#{level}", points: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], faces: [{ points: [0, 1, 2], color: :red }] },
      sprite_tiles: refusal_of { |level| sprite_tiles :"z#{level}", count: 1, colors: %i[transparent red] }
    }.each { |verb, message| assert_match(/`#{verb}` given a name the game picks/, message) }
  end

  def test_a_picture_with_a_block_is_refused_as_one_without_is
    message = refusal_of { |level| image(:"p#{level}", "#" => :red) { "########\n" * 8 } }

    assert_match(/`image` given a name the game picks/, message)
  end

  # Timers and lists of colors the game declared are not names a made one can pick, so the message
  # does not say that the game has nothing of that name.
  def test_the_message_says_only_that_the_build_must_know_the_name
    [refusal_of { |level| timer :"t#{level}", per_second: 60 },
     refusal_of { |level| colors :"c#{level}", %i[transparent red] }].each do |message|
      assert_match(/The build must know the name then/, message)
      refute_match(/has nothing/, message)
    end
  end

  def test_a_picture_name_that_is_none_of_the_games_says_to_make_an_image
    message = refusal_of { |level| sprite :mine, image: :"z#{level}", at: [8, 8] }

    assert_match(/`sprite` given `image:` a name that is no picture of the game/, message)
    assert_match(/give the game an `image` of that name/, message)
  end

  # In a loop the game can leave, the round's number is the game's, so the fix is a loop of a fixed
  # count with the test on the line.
  def test_a_line_in_a_loop_the_game_can_leave_says_to_put_the_test_on_the_line
    message = refusal_of do |level|
      80.times do |i|
        break if level > 50

        sprite :"s#{i}", image: :dot, at: [i, 8]
      end
    end

    assert_match(/Do not leave the loop with `break`, `next` or `return`/, message)
    assert_match(/`sprite ... if i < level`/, message)
  end

  def test_the_same_where_the_count_of_the_loop_is_worked_out
    message = refusal_of { |level| level.times { |i| sprite :"s#{i}", image: :dot, at: [i * 9, 8] } }

    assert_match(/`sprite ... if i < level`/, message)
  end

  # A `func` is walked once for every call of it, which is no loop of the game's.
  def test_a_line_in_a_func_with_no_loop_says_to_write_the_name
    message = refusal_of do |level|
      func(:put_up) { sprite :"s#{level}", image: :dot, at: [8, 8] }
      call :put_up
    end

    assert_match(/To fix this, write the name on the line/, message)
    refute_match(/Do not leave the loop/, message)
  end

  # Where the game has pictures of the shape, the name picks among them, and the line is built.
  def test_a_made_name_that_picks_among_the_pictures_of_the_game_still_builds
    program = compiled_program do
      screen :tiled
      image(:s1, "#" => :white) { "########\n" * 8 }
      image(:s2, "#" => :red) { "########\n" * 8 }
      level = 1
      scene(:play) { sprite :"s#{level}", at: [8, 8] }
      pick = 0
      game_loop do
        level = 2 if pressed(:a)
        case pick
        when 0 then call :play
        end
      end
    end

    assert_equal 2, program.walk.count { |node| node.kind == :object }
  end
end
