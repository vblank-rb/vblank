# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_case_reader"

# The reader that holds each case to being played and to calling its verb (AnswerCaseReader).
class TestAnswerCaseReader < Minitest::Test
  def test_a_case_reads_as_its_verb_and_part
    cases = cases_in(<<~RUBY)
      assert_answer :sprite, limit: :turning, shows: {} do
        sprite :flag, at: [0, 0]
      end
    RUBY

    assert_equal [[:sprite, :turning, :test_one, nil]], cases.map(&:deconstruct)
  end

  def test_a_case_under_a_condition_proves_nothing
    assert_match "condition", fault_in(<<~RUBY)
      if VBlank::Testing.checked?
        assert_answer(:blit, shows: {}) { blit :flag, 0, 0 }
      end
    RUBY
    assert_match "condition", fault_in("assert_answer(:blit, shows: {}) { blit :flag, 0, 0 } if ENV['ALL']")
    assert_match "condition", fault_in("[].each { assert_answer(:blit, shows: {}) { blit :flag, 0, 0 } }")
  end

  def test_a_case_a_method_can_leave_before_proves_nothing
    case_of_blit = "assert_answer(:blit, shows: {}) { blit :flag, 0, 0 }"

    assert_match "return or skip", fault_in("return unless ENV['ALL']\n#{case_of_blit}")
    assert_match "return or skip", fault_in("skip 'later'\n#{case_of_blit}")
  end

  def test_a_case_whose_game_never_calls_its_verb_proves_nothing
    assert_match "never calls `blit`", fault_in("assert_answer(:blit, shows: {}) { clear_screen :red }")
    assert_match "never calls `blit`", fault_in("assert_answer(:blit, shows: {}) { ship.blit }")
  end

  def test_a_game_may_call_its_verb_in_a_method_and_be_in_a_folder
    assert_nil fault_in(<<~RUBY, helpers: ["def flag_game(folder) = VBlank.game { blit :flag, 0, 0 }"])
      Dir.mktmpdir do |folder|
        program = -> { flag_game(folder) }
        assert_answer :blit, shows: {}, program: program
      end
    RUBY
  end

  def test_a_case_in_a_test_method_that_never_runs_proves_nothing
    case_of_blit = "assert_answer(:blit, shows: {}) { blit :flag, 0, 0 }"
    twice = "class TestCases\n  def test_one\n#{case_of_blit}\n  end\n  def test_one = nil\nend\n"
    private_def = "class TestCases\n  private def test_one\n#{case_of_blit}\n  end\nend\n"
    below_private = "class TestCases\n  private\n\n  def test_one\n#{case_of_blit}\n  end\nend\n"

    assert_match "two tests of one name", AnswerCaseReader.cases(twice).fetch(0).fault
    assert_match "private", AnswerCaseReader.cases(private_def).fetch(0).fault
    assert_match "private", AnswerCaseReader.cases(below_private).fetch(0).fault
    named_later = "class TestCases\n  def test_one\n#{case_of_blit}\n  end\n  private :test_one\nend\n"
    assert_match "private", AnswerCaseReader.cases(named_later).fetch(0).fault
  end

  private def cases_in(body, helpers: [])
    AnswerCaseReader.cases("class TestCases\n  def test_one\n#{body}\n  end\nend\n", helpers: helpers)
  end

  private def fault_in(body, helpers: []) = cases_in(body, helpers: helpers).fetch(0).fault
end
