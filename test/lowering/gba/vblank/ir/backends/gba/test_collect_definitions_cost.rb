# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# A build lowers one program several times: once for each measurement, then for the cartridge. What
# the lowering learns from the program alone is the same each time, so it is worked out once.
class TestCollectDefinitionsCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # A game with an Array, lowered three times, counting the walks of the whole program that find
  # which lists are read at written places, and which a frame touches.
  COUNT_WALKS = <<~SCRIPT
    require "vblank"
    require "vblank/ir/backends/gba"
    require "stringio"
    built = VBlank.game("TWICE", consoles: %i[gba]) do
      shown = [1, 2, 3]
      total = 0
      game_loop { total += shown[1] }
    end.build_rom(console: :gba, profile: false, out: StringIO.new, err: StringIO.new)
    program = built.source_program
    walks = Hash.new(0)
    trace = TracePoint.new(:call) do |called|
      walks[called.method_id] += 1 if %i[lists_read_at_written_slots touched_lists_of].include?(called.method_id)
    end
    trace.enable { 3.times { VBlank::IR::Backends::GBA.new.lower(program) } }
    puts walks[:lists_read_at_written_slots]
    puts walks[:touched_lists_of]
  SCRIPT

  def test_lowering_a_program_again_does_not_look_for_its_lists_again
    output, status = run_as_a_file(COUNT_WALKS)

    assert_predicate status, :success?, output
    written, touched = output.lines.last(2).map(&:to_i)
    assert_operator written, :<=, 1, "the lists read at written places were looked for again"
    assert_operator touched, :<=, 1, "the lists a frame touches were looked for again"
  end

  private

  def run_as_a_file(script)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "game.rb")
      File.write(path, script)
      Open3.capture2e(RUBY, "-I", LIB, path)
    end
  end
end
