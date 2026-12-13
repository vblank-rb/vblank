# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods run the block they are given.
class ProcCallingPart
  def once_each = yield
  def twice = (yield; yield)
  def with_one(given) = yield(given)
end

# `f = proc { }` made in the pass, called from a block given to a method of a part.
class TestProcCalledInABlockGivenToAMethod < Minitest::Test
  include RubyAnswers

  def test_a_proc_that_reads_a_number_the_pass_changes
    agrees("reads", reads: %i[m], passes: 3) do
      part = ProcCallingPart.new
      m = 0
      k = 0
      game_loop do
        k += 1
        f = proc { k * 2 }
        m = part.once_each { f.call }
      end
    end
  end

  def test_a_proc_that_writes_a_local_of_the_pass
    agrees("writes a local", reads: %i[m], passes: 3) do
      part = ProcCallingPart.new
      m = 0
      game_loop do
        t = 0
        f = proc { t += 1 }
        part.twice { f.call }
        m = t
      end
    end
  end

  def test_a_proc_that_writes_a_game_variable
    agrees("writes a game variable", reads: %i[m], passes: 3) do
      part = ProcCallingPart.new
      m = 0
      game_loop do
        f = proc { m += 5 }
        part.twice { f.call }
      end
    end
  end

  def test_a_proc_read_after_the_block_changes_what_it_reads
    agrees("reads a changed local", reads: %i[m], passes: 3) do
      part = ProcCallingPart.new
      m = 0
      game_loop do
        t = 1
        f = proc { t * 10 }
        m = part.once_each { part.with_one(0) { t = 4; f.call } }
      end
    end
  end

  def test_the_same_proc_one_block_deeper
    agrees("deeper", reads: %i[m], passes: 3) do
      part = ProcCallingPart.new
      m = 0
      k = 0
      game_loop do
        k += 1
        f = proc { k * 2 }
        m = part.once_each { part.with_one(1) { |g| f.call + g } }
      end
    end
  end
end
