# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A routine that calls itself, with no local of the pass across the call, builds on the compiler
# and answers as Ruby does (PerFrameVerbs#refuse_recursive_calls! refuses only the calls a local
# lives across). The cartridge consoles' builds refuse any routine that calls itself, so this plays
# on the interpreter's run; the refusals every run gives are test/all/vblank/ruby_compiler/test_methods.rb's.
class TestRecursiveCalls < Minitest::Test
  include RubyAnswers

  def test_a_routine_that_calls_itself_with_no_local_across_the_call
    agrees("call :deeper with setup's numbers alone", reads: %i[m], passes: 2, on: COMPILER) do
      d = 0
      m = 0
      func :deeper do
        if d < 2
          d += 1
          call :deeper
        end
        m = (m * 10) + d
      end
      game_loop do
        d = 0
        m = 0
        call :deeper
      end
    end
  end

  def test_a_row_added_to_by_routines_that_call_each_other
    agrees("rounds recursive func", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      func(:a) do
        @q << 1 if @q.size < 9
        m += 1
        call :b if m < 20
      end
      func(:b) do
        @q << 2 if @q.size < 9
        call :a if m < 12
      end
      @q = [1]
      game_loop do
        m += 1
        @r = [m]
        @q = @r if m.even?
        call :a
        m += @q.size
        m = m % 25
      end
    end
  end
end
