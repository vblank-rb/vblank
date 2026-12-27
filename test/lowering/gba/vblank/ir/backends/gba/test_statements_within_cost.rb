# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# What a finished build does to list each routine's statements, counted in reads of where a
# statement starts. A game of many routines has many statements too, so reading every statement for
# every routine grows with the square of the game.
class TestStatementsWithinCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # A game reads its own file, so the script is one. A game of 60 routines, lowered, then asked for
  # what it built.
  COUNT_STARTS_READ = <<~SCRIPT
    require "vblank"
    require "vblank/ir/backends/gba"
    require "stringio"
    built = VBlank.game("MANY", consoles: %i[gba]) do
      total = 0
      names = (0...60).map { |at| :"add_\#{at}" }
      names.each_with_index { |name, at| func(name) { total += at } }
      game_loop { names.each { |name| call name } }
    end.build_rom(console: :gba, profile: false, out: StringIO.new, err: StringIO.new)
    backend = VBlank::IR::Backends::GBA.new
    program = built.source_program
    backend.lower(program)
    spans = backend.attribution.statement_spans.size
    reads = 0
    trace = TracePoint.new(:c_call) do |called|
      span = VBlank::IR::Backends::GBA::Attribution::StatementSpan
      reads += 1 if called.method_id == :from && called.self.is_a?(span)
    end
    record = trace.enable { backend.build_record(program) }
    puts record.routine_statements.size
    puts spans
    puts reads
  SCRIPT

  def test_listing_each_routines_statements_does_not_read_every_statement_for_each
    output, status = run_as_a_file(COUNT_STARTS_READ)

    assert_predicate status, :success?, output
    routines, spans, reads = output.lines.last(3).map(&:to_i)
    assert_operator routines, :>=, 60, "the game has its routines"
    assert_operator reads, :<, spans * 10, "#{reads} reads of where #{spans} statements start, for #{routines} routines"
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
