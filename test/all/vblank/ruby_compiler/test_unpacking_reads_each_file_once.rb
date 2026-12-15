# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# Objects the unpacking routine makes and calls, whose methods the walk reads to learn which
# fields they read.
module FilesReadOnce
  class Scaler
    def initialize(base)
      @base = base
    end

    def scaled(number) = number * @base
  end

  class Filler
    def initialize(given)
      @given = given
      @scaler = Scaler.new(3)
      @offset = 2
    end

    def scaled_plus_offset(number) = @scaler.scaled(number) + @offset

    def fill
      @given[:out][0] = scaled_plus_offset(1)
      @given[:out][1] = scaled_plus_offset(2)
      @given[:out][2] = scaled_plus_offset(3)
      @given[:out][3] = scaled_plus_offset(4)
    end
  end
end

# A routine of many lines that call methods of the objects it made reads each source file from the
# disk and parses it once, however many lines ask about its methods.
class TestUnpackingReadsEachFileOnce < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  # The most parses of any file the walk may make: one for each file the routine's objects are
  # defined in, with room for a file read before the count starts. A parse for each line asked
  # would be far above it (the count was 14 before files were parsed once).
  FILES_THE_WALK_READS = 6

  def test_a_file_the_routine_walks_is_parsed_once
    parsed = 0
    watch = TracePoint.new(:c_call) do |point|
      parsed += 1 if point.method_id == :parse_file && point.self.equal?(Prism)
    end
    answers = nil
    # This thread's calls alone: without Ractors the other tests run in threads beside it, and parse
    # too.
    watch.enable(target_thread: Thread.current) { answers = routine_answers }

    assert_equal [5, 8, 11, 14], answers
    assert_operator parsed, :<=, FILES_THE_WALK_READS
  end

  private

  def routine_answers
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 4, width: :word, signed: false
          slots.fill_from_copy { |_copy, given| FilesReadOnce::Filler.new(given).fill }
        end
        out = table :out, pack[:out]
        n0 = n1 = n2 = n3 = 0
        game_loop do
          n0 = out[0]
          n1 = out[1]
          n2 = out[2]
          n3 = out[3]
        end
      end
      %i[n0 n1 n2 n3].map { |name| player[name] }
    end
  end
end
