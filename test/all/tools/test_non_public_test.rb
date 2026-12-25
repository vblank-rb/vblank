# frozen_string_literal: true

require "test_helper"
require VBlank.root.join("tools/rubocop/non_public_test").to_s

# A test method that is private or protected stops a commit: minitest runs only the public ones, so
# the test never runs and nothing fails.
class TestNonPublicTest < Minitest::Test
  runs_on_the_main_ractor! # RuboCop keeps its registry of cops in the process

  def test_a_test_below_private_or_protected_is_flagged
    source = <<~RUBY
      class TestThing < Minitest::Test
        def test_runs; end

        private

        def test_below_private; end

        protected

        def test_below_protected
          assert true
        end
      end
    RUBY

    assert_equal %w[test_below_private test_below_protected], flagged(source)
  end

  def test_a_test_written_with_private_def_is_flagged
    source = <<~RUBY
      class TestThing < Minitest::Test
        private def test_private_def = assert(true)
        protected def test_protected_def; end
        def test_runs; end
      end
    RUBY

    assert_equal %w[test_private_def test_protected_def], flagged(source)
  end

  def test_a_test_named_to_private_after_its_def_is_flagged
    source = <<~RUBY
      class TestThing < Minitest::Test
        def test_made_private; end
        def test_made_private_in_a_list; end
        def test_runs; end
        private :test_made_private
        private %i[test_made_private_in_a_list]
      end
    RUBY

    assert_equal %w[test_made_private test_made_private_in_a_list], flagged(source)
  end

  def test_a_test_made_public_again_is_left_alone
    source = <<~RUBY
      class TestThing < Minitest::Test
        private

        def helper; end

        public

        def test_after_public; end

        private

        public def test_public_def; end
        def test_named_back; end
        public :test_named_back
      end
    RUBY

    assert_empty flagged(source)
  end

  # Each class has a section of its own, and the outer one goes on after the inner one ends.
  def test_a_class_inside_a_class_is_read_by_itself
    source = <<~RUBY
      class TestOuter < Minitest::Test
        private

        class TestInner < Minitest::Test
          def test_inner_runs; end

          private

          def test_inner_hidden; end
        end

        def test_outer_hidden; end

        public

        class TestAnother < Minitest::Test
          private
        end

        def test_outer_runs; end
      end
    RUBY

    assert_equal %w[test_inner_hidden test_outer_hidden], flagged(source)
  end

  def test_a_test_in_a_module_of_tests_is_flagged
    source = <<~RUBY
      module ThingTests
        def test_runs; end

        private

        def test_hidden; end
      end
    RUBY

    assert_equal %w[test_hidden], flagged(source)
  end

  def test_a_test_behind_a_condition_is_read_too
    source = <<~RUBY
      class TestThing < Minitest::Test
        private

        if ENV["SLOW"]
          def test_hidden; end
        end
      end
    RUBY

    assert_equal %w[test_hidden], flagged(source)
  end

  # A block is no argument: minitest would run this one if it were public.
  def test_a_private_test_that_takes_only_a_block_is_flagged
    source = <<~RUBY
      class TestThing < Minitest::Test
        private def test_takes_a_block(&body) = body
      end
    RUBY

    assert_equal %w[test_takes_a_block], flagged(source)
  end

  def test_helpers_and_methods_that_take_arguments_are_left_alone
    source = <<~RUBY
      class TestThing < Minitest::Test
        def test_runs; end

        private

        def helper; end
        def test_pattern(width) = width
        def self.test_on_the_class; end

        class << self
          private

          def test_on_the_singleton; end
        end
      end
    RUBY

    assert_empty flagged(source)
  end

  def test_the_message_says_why_and_what_to_do
    report = investigate("class TestThing\n  private def test_hidden; end\nend\n")

    message = report.offenses.fetch(0).message
    assert_match(/Minitest never runs `test_hidden`/, message)
    assert_match(/above `private`/, message)
  end

  private

  # The names of the tests the cop flags in +source+, in the order written.
  def flagged(source)
    investigate(source).offenses.sort_by { |offense| offense.location.line }.map { |offense| offense.location.source }
  end

  # The settings are made each time: a test class's constants are frozen, and RuboCop fills its own
  # in.
  def investigate(source)
    settings = RuboCop::Config.new({ "VBlank/NonPublicTest" => { "Enabled" => true } }, "/project/.rubocop.yml")
    processed = RuboCop::ProcessedSource.new(source, 3.4, "test/all/test_planted.rb")
    report = RuboCop::Cop::Commissioner.new([RuboCop::Cop::VBlank::NonPublicTest.new(settings)]).investigate(processed)
    assert_empty report.errors
    report
  end
end
