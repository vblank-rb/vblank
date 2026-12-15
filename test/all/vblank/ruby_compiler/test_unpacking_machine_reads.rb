# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# What a data pack's unpacking routine would read from the machine it runs on: an environment
# variable, what a Ractor keeps, or whether the build is a shell's. Each is refused in words of
# its own, which say where to read the value instead, however many methods the read is inside.
module MachineReads
  def self.folder = ENV.fetch("VBLANK_TEST_MACHINE_READS", "none")

  def self.folder_length = folder.size

  def self.kept = Ractor[:vblank_test_machine_reads] ||= 7

  def self.kept_twice = kept * 2

  def self.shell? = VBlank::Original.copies_hidden?

  def self.step = shell? ? 10 : 1

  def self.sizes = [folder.size, folder.size + 1]

  # A part that reads nothing of its own, whose call is one the build would offer to work out once.
  class Bare
    def env_length = MachineReads.sizes.sum

    def shell_step = [MachineReads.step, 2].sum
  end

  class Part
    def initialize(pack)
      @pack = pack
    end

    def env_in_place
      @pack[:cell][0] = ENV.fetch("VBLANK_TEST_MACHINE_READS", "none").size
    end

    def env_in_a_method
      @pack[:cell][0] = MachineReads.folder_length
    end

    def memo_in_place
      @pack[:cell][0] = (Ractor[:vblank_test_machine_reads] ||= 7)
    end

    def memo_in_a_method
      @pack[:cell][0] = MachineReads.kept_twice
    end

    def shell_in_a_method
      @pack[:cell][0] = MachineReads.step
    end
  end
end

class TestUnpackingMachineReads < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  private def answer_parts = [*super, "MachineReads"]

  FIX = /[Rr]ead (?:it|the value you need) above the unpacking routine/

  # A call whose refused line is some calls in is not offered as one to work out once: the answer
  # would be this machine's, or this build's.
  def test_env_read_below_a_call_that_reads_nothing_else
    words = refusal_of(:env_below)

    assert_match(/`ENV` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_whether_the_build_is_a_shells_asked_below_a_call_that_reads_nothing_else
    words = refusal_of(:shell_below)

    assert_match(/`VBlank::Original.copies_hidden\?` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_env_read_in_the_routine
    words = refusal_of(:env_in_place)

    assert_match(/`ENV` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_env_read_in_a_method_the_routine_calls
    words = refusal_of(:env_in_a_method)

    assert_match(/`ENV` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_a_memo_kept_in_a_ractor_in_the_routine
    words = refusal_of(:memo_in_place)

    assert_match(/`Ractor` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_a_memo_kept_in_a_ractor_by_a_method_the_routine_calls
    words = refusal_of(:memo_in_a_method)

    assert_match(/`Ractor` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_whether_the_build_is_a_shells_asked_by_a_method_the_routine_calls
    words = refusal_of(:shell_in_a_method)

    assert_match(/`VBlank::Original.copies_hidden\?` cannot run on the console/, words)
    assert_own_words(words)
  end

  private

  def assert_own_words(words)
    assert_match FIX, words
    refute_match(/allow:/, words)
    refute_match(/`every`/, words)
    refute_match(/worked out once/, words)
  end

  def refusal_of(way)
    Dir.mktmpdir do |folder|
      assert_raises(VBlank::RubyCompiler::Refused) { played_game(1, :compiled, &game_filling(original(folder), way)) }.message
    end
  end

  def game_filling(from, way)
    fill = filler(way)
    proc do
      pack = data_pack(from: from, version: "1") do |slots|
        slots.numbers :cell, count: 1, width: :byte, signed: false
        slots.fill_from_copy(&fill)
      end
      cells = table :cells, pack[:cell]
      n = 0
      game_loop { n = cells[0] }
    end
  end

  def filler(way)
    case way
    when :env_in_place then proc { |_copy, pack| MachineReads::Part.new(pack).env_in_place }
    when :env_in_a_method then proc { |_copy, pack| MachineReads::Part.new(pack).env_in_a_method }
    when :memo_in_place then proc { |_copy, pack| MachineReads::Part.new(pack).memo_in_place }
    when :memo_in_a_method then proc { |_copy, pack| MachineReads::Part.new(pack).memo_in_a_method }
    when :shell_in_a_method then proc { |_copy, pack| MachineReads::Part.new(pack).shell_in_a_method }
    when :env_below then proc { |_copy, pack| pack[:cell][0] = MachineReads::Bare.new.env_length }
    when :shell_below then proc { |_copy, pack| pack[:cell][0] = MachineReads::Bare.new.shell_step }
    end
  end
end
