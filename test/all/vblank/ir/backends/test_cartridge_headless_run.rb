# frozen_string_literal: true

require "test_helper"

# The stand-ins a test is handed on the run of a console whose own cartridge is played, in place of
# the interpreter (CartridgeHeadlessRun, and each console's run on top of it).
class TestCartridgeHeadlessRun < Minitest::Test
  RUNS = [*VBlank::Console.kits.grep(VBlank::Console::LoweredKit).map { |kit| kit.lowering::HeadlessRun },
          VBlank::IR::Backends::GBA::HeadlessRun].freeze

  # Every question a test can ask the interpreter is one each console's run has a method for, an
  # answer or a refusal by name, so none of them meets a bare NoMethodError.
  def test_every_question_the_interpreter_answers_has_a_method_on_each_consoles_run
    RUNS.each do |run|
      unanswered = Reference.public_instance_methods.reject { |name| run.public_method_defined?(name) }

      assert_empty unanswered, "give #{run} a method for each, `refuses` if nothing else"
    end
  end

  def test_each_consoles_run_is_one_of_the_cartridge_runs
    refute_empty RUNS

    RUNS.each { |run| assert_operator run, :<, VBlank::IR::Backends::CartridgeHeadlessRun }
  end

  # A question no console's run has yet is refused by name, saying which console's run refused it
  # and how to skip there.
  def test_a_refused_question_names_the_console_and_its_skip
    RUNS.each do |run|
      error = assert_raises(VBlank::IR::Backends::RunComparison::CannotAnswer) { run.new.peak_voices }

      assert_match(/peak_voices/, error.message)
      assert_match(/skip_on_(gbc|snes|genesis|ps1|dos)/, error.message) unless run == VBlank::IR::Backends::GBA::HeadlessRun
    end
  end

  # A question only the interpreter will ever have fails the test, saying where such a test goes.
  def test_a_question_only_the_interpreter_has_says_where_the_test_goes
    RUNS.each do |run|
      error = assert_raises(VBlank::IR::Backends::RunComparison::AsksTheInterpreter) { run.new.frames_each_pass { 2 } }

      assert_match(/frames_each_pass/, error.message)
      assert_match(/interpreter_tests/, error.message)
    end
  end

  # What the checked runs set on and read from their interpreter's sound program.
  def test_the_sound_programs_own_questions_are_the_interpreters_alone
    RUNS.each do |run|
      console = run.new
      asked = [-> { console.before_each_mix {} }, -> { console.mix_lines_before_blank(160) },
               -> { console.move_request_stamps({}, rows: {}) }, -> { console.move_sound_calls([]) },
               -> { console.move_recording_calls([]) }, -> { console.recording_calls_heard_at_wake }, -> { console.move_wakes({}) },
               -> { console.sound_timeline }, -> { console.sound_wake_moments }, -> { console.row_request_stamps },
               -> { console.heard_effects }, -> { console.effect_tick_wakes }]

      asked.each do |ask|
        error = assert_raises(VBlank::IR::Backends::RunComparison::AsksTheInterpreter, &ask)

        assert_match(/only the interpreter has that/, error.message)
      end
    end
  end
end
