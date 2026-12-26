# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# A test asks Reference#crowded_row_messages after every pass, so the call must compare only the
# rows it tells, and not build the whole screen again for each row of a crowd.
class TestCrowdedRowCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # Objects made by each call while sixty sprites in two crowds move, counted in a Ruby of its own
  # where nothing else allocates.
  COUNT_OBJECTS_MADE = <<~'SCRIPT'
    require "vblank"
    game = proc do
      screen :tiled
      image(:man, "#" => :red) { Array.new(16) { "#" * 16 }.join("\n") }
      men = (0...60).map { |i| sprite :"man#{i}", image: :man, at: [(i % 30) * 8, 40 + ((i / 30) * 40)] }
      game_loop { men.each { |man| man.y = man.y.odd? ? man.y - 1 : man.y + 1 } }
    end
    block = VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new)
    options = VBlank::Cartridge::Options.new(console: :snes)
    run = VBlank::IR::Backends::Reference.new
    made = []
    run.input_each_frame do
      GC.disable
      before = GC.stat(:total_allocated_objects)
      run.crowded_row_messages
      made << (GC.stat(:total_allocated_objects) - before)
      GC.enable
      []
    end
    run.run(VBlank::Cartridge::EvaluatedGame.new(block, options: options).program, frames: 12)
    puts made.drop(2).max
  SCRIPT

  # The game's block is read from its file, so the script is run from one.
  def test_a_call_while_a_crowd_moves_compares_only_the_rows_it_tells
    output, status = Dir.mktmpdir do |dir|
      script = File.join(dir, "count.rb")
      File.write(script, COUNT_OBJECTS_MADE)
      Open3.capture2e(RUBY, "-I", LIB, script)
    end

    assert_predicate status, :success?, output
    # About 5,000 objects a call; the screen built whole and every row of the crowds mended made
    # about 37,000.
    assert_operator output.lines.last.to_i, :<, 12_000, "a call made more of the picture than the rows it tells"
  end
end
