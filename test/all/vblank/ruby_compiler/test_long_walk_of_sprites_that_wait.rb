# frozen_string_literal: true

require "test_helper"

# A long walk that waits for a frame in a round shows one round at a time, so it stays a loop the
# game runs: one set of sprites holds each round's words in turn. The waits are asked of what the
# rounds do, so one in a method, under a test or in a walk inside the walk counts too.
class TestLongWalkOfSpritesThatWait < Minitest::Test
  ROUNDS = 180
  # The frames a picture is taken after, each in a different round of the walk.
  MOMENTS = [20, 90, 150].freeze

  # A method of the game's that waits.
  module Steps
    def self.step(game) = game.wait_vblank
  end

  private def built(&block)
    b = Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  private def declared(program) = program.walk.select { |node| node.kind == :object }.map(&:name)

  private def drawn(program) = program.walk.select { |node| node.kind == :present_objects }.flat_map(&:names).uniq

  # Declares +sprites+ and draws each, and no more.
  private def assert_declares_what_it_draws(sprites, program)
    assert_equal sprites, declared(program).size
    assert_equal declared(program).sort, drawn(program).sort
  end

  # The top left corner of the screen after +frames+, as the rows of its lit pixels.
  private def corner(program, frames)
    screen = game_player.run(program, frames: frames).screen
    (0...8).flat_map { |y| (0...32).map { |x| screen.pixel(x, y) } }
  end

  # The corner as a scene that only shows +words+ draws it.
  private def still(words)
    program = built do
      screen :tiled
      mode = :count
      scene(:count) { draw_text words, 0, 0, :white }
      game_loop { call mode }
    end
    corner(program, 8)
  end

  # A frame a round: the number moves on by as many as the frames do.
  private def assert_counts_up(program)
    first = MOMENTS.first
    number = ((first - 6)..first).find { |n| still_number(n) == corner(program, first) }

    refute_nil number, "no number near the frame's own is on the screen"
    MOMENTS.each { |frames| assert_equal still_number(number + frames - first), corner(program, frames) }
  end

  private def still_number(number)
    @still_numbers ||= {}
    @still_numbers[number] ||= still_shown(number)
  end

  private def still_shown(number)
    program = built do
      screen :tiled
      mode = :count
      scene(:count) { draw_number number, 0, 0, :white }
      game_loop { call mode }
    end
    corner(program, 8)
  end

  def test_a_number_that_counts_up_a_round_a_frame
    program = built do
      screen :tiled
      mode = :count
      scene(:count) do
        ROUNDS.times do |i|
          draw_number i, 0, 0, :white
          wait_vblank
        end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws 4, program
    assert_counts_up program
  end

  def test_a_number_that_counts_up_in_a_while
    program = built do
      screen :tiled
      mode = :count
      scene(:count) do
        i = 0
        while i < ROUNDS
          draw_number i, 0, 0, :white
          wait_vblank
          i += 1
        end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws 4, program
    assert_counts_up program
  end

  def test_words_shown_and_then_gone
    program = built do
      screen :tiled
      mode = :count
      scene(:count) do
        ROUNDS.times do |i|
          draw_text(i < 60 ? "GO" : "  ", 0, 0, :white)
          wait_vblank
        end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws 2, program
    assert_equal still("GO"), corner(program, 30)
    assert_equal 1, corner(program, 100).uniq.size, "the words are gone"
  end

  def test_a_wait_in_a_method_the_walk_calls
    program = built do
      screen :tiled
      mode = :count
      scene(:count) do
        Steps.step(self)
        ROUNDS.times do
          draw_text "GO", 0, 0, :white
          Steps.step(self)
        end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws 2, program
    assert_equal still("GO"), corner(program, 30)
  end

  # Any round may be the one whose wait shows a frame, and the one set holds what it wrote.
  def test_a_round_that_waits_only_under_a_test
    program = built do
      screen :tiled
      mode = :count
      scene(:count) do
        ROUNDS.times do |i|
          draw_text "GO", 0, 0, :white
          wait_vblank if i.even?
        end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws 2, program
    assert_equal still("GO"), corner(program, 30)
  end

  def test_a_wait_in_a_walk_inside_the_walk
    program = built do
      screen :tiled
      mode = :count
      scene(:count) do
        ROUNDS.times do
          draw_text "GO", 0, 0, :white
          2.times { wait_vblank }
        end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws 2, program
    assert_equal still("GO"), corner(program, 30)
  end
end
