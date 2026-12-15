# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

VBlank.require_game_file "../../../../ruby_answers_parts"

# Plain Ruby held to Ruby's own answers (see test_plain_ruby_answers.rb) where a scene calls a
# routine that the game picks as it plays, so the routine can call itself again before it has
# finished. The Color's build refuses a routine that can call itself (the console keeps no call
# stack deep enough for it), so these cases play on the runs of the consoles that make it.
class TestPlainRubyAnswersSelfCalling < Minitest::Test
  include RubyAnswers

  # A part made above the game loop counts, in a number, the screens kept with `||=` in a scene.
  # Ruby makes each screen once, so the count goes up once, while building, as it would above
  # the loop: it names a routine, and reads as the number it reached. The screen's `initialize`
  # changes the count of `drains`, an object the once did not make, so the once runs as the game
  # plays (OnceAllowList) and a routine's name cannot be made from the count: refused, with where
  # else to make the part.
  def test_a_number_another_part_changes_while_a_kept_part_is_made_stays_ruby_s
    agrees("@screen ||= AnswerDrainedScreen.new(drains) in a scene", reads: %i[m n], passes: 3) do
      drains = AnswerDrains.new
      m = n = 0
      func(:answer_drain1) { m += 1 }
      mode = :answer_kept_drain
      scene(:answer_kept_drain) do
        @screen ||= AnswerDrainedScreen.new(drains)
        call @screen.routine
        n = drains.drains
        mode = :answer_kept_drain
      end
      game_loop { call mode }
    end
  end

  # The same count kept by the right side of `||=` from a class method, any calls down: refused the
  # same way.
  def test_a_number_another_part_changes_in_a_kept_right_side_stays_ruby_s
    agrees("@routine ||= drains.declare in a scene", reads: %i[m n], passes: 3) do
      drains = AnswerDrains.new
      m = n = 0
      func(:answer_drain1) { m += 2 }
      mode = :answer_kept_declare
      scene(:answer_kept_declare) do
        @routine ||= drains.declare
        call @routine
        n = drains.drains
        mode = :answer_kept_declare
      end
      game_loop { call mode }
    end
  end

  # The same count kept in a Struct's field made above the game loop: the once uses `point`, which a
  # once that runs while the game builds cannot use, so it runs as the game plays, and is refused
  # the same way.
  def test_a_field_changed_while_a_kept_part_is_made_stays_ruby_s
    agrees("@screen ||= AnswerPointCountedScreen.new(point) in a scene", reads: %i[m n], passes: 3) do
      point = AnswerPoint.new(0, 0, 0)
      m = n = 0
      func(:answer_drain1) { m += 3 }
      mode = :answer_kept_point_drain
      scene(:answer_kept_point_drain) do
        @screen ||= AnswerPointCountedScreen.new(point)
        call @screen.routine
        n = point.x
        mode = :answer_kept_point_drain
      end
      game_loop { call mode }
    end
  end
end
