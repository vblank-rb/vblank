# frozen_string_literal: true

require "test_helper"

# Where the compiler reads a game's code: the file Ruby says it was written in, read again when it
# changed since the last build read it.
class TestSource < Minitest::Test
  def test_a_file_changed_between_builds_is_read_again
    Dir.mktmpdir("reloaded") do |folder|
      path = File.join(folder, "reloaded.rb")

      assert_equal shown(:red), corner_after_writing(path, :red, Time.at(1_000_000))
      assert_equal shown(:blue), corner_after_writing(path, :blue, Time.at(2_000_000))
    end
  end

  # A build started inside another, as a game's setup can build a second game, is part of the outer
  # one: it keeps what the outer build learnt of the file, and leaves it to the outer build to forget.
  def test_a_build_inside_a_build_keeps_the_outer_build_s_answers
    source = VBlank::RubyCompiler::Source
    file = __FILE__
    asked = 0
    trace = TracePoint.new(:c_call) { |point| asked += 1 if point.method_id == :mtime && point.self == File }
    trace.enable(target_thread: Thread.current) do
      source.checking_files_once do
        source.changed_at(file)
        source.checking_files_once { source.changed_at(file) }
        source.changed_at(file)
      end
    end

    assert_equal 1, asked
  end

  # A node's Place is made once in a build, and says the same line each time it is read.
  def test_a_build_makes_the_place_of_a_node_once
    source = VBlank::RubyCompiler::Source
    node = Prism.parse("a = 1\nb = 2\n").value.statements.body.last
    made = source.checking_files_once { [source.place(__FILE__, node), source.place(__FILE__, node)] }

    assert_same made.first, made.last
    assert_equal "test_source.rb:2", made.first
    assert_equal node.location.start_offset, made.first.offset
  end

  # Outside a build nothing is kept: the next walk makes its own Place.
  def test_outside_a_build_a_place_is_made_each_time
    source = VBlank::RubyCompiler::Source
    node = Prism.parse("a = 1\n").value.statements.body.first

    refute_same source.place(__FILE__, node), source.place(__FILE__, node)
  end

  # What Ruby is asked once of a class in a build is worked out once, by receiver and by name.
  def test_a_build_answers_a_question_about_a_class_once
    source = VBlank::RubyCompiler::Source
    asked = 0
    source.checking_files_once do
      3.times { source.remembered(:test_question, String) { asked += 1 } }
      3.times { source.remembered_by_name(:test_named, String, :size) { asked += 1 } }
      source.remembered_by_name(:test_named, String, :upcase) { asked += 1 }
    end

    assert_equal 3, asked
  end

  # A table keyed by objects a game made does not keep them all alive for the build: it empties
  # past a limit, and every answer is still right.
  def test_a_table_of_made_objects_is_emptied_past_its_limit
    source = VBlank::RubyCompiler::Source
    asked = 0
    keys = Array.new(source::MOST_NAMED_KEYS + 10) { Object.new }
    source.checking_files_once do
      keys.each { |key| source.remembered_by_name(:test_made, key, :size) { asked += 1 } }
      before = asked
      source.remembered_by_name(:test_made, keys.last, :size) { asked += 1 }

      assert_equal before, asked, "a key still held is not asked again"
      source.remembered_by_name(:test_made, keys.first, :size) { asked += 1 }

      assert_equal before + 1, asked, "the first key was let go when the table filled"
    end
  end

  private

  # The top left pixel of the game written to +path+, painting +color+ every pass, its file marked
  # changed at +time+, built and played a pass, as `vblank run` builds a game it loaded again.
  def corner_after_writing(path, color, time)
    written = "proc { screen :bitmap; game_loop { fill_rect 0, 0, 4, 4, :#{color} } }"
    File.write(path, written)
    File.utime(time, time, path)
    block = eval(written, binding, path, 1) # rubocop:disable Security/Eval -- the game this test wrote
    game = VBlank.game("RELOADED", consoles: %i[gba gbc snes genesis ps1 dos], plain_ruby: :compiled, &block)
    game_player.run(game.program(console: game_console), frames: 1).screen.pixel(1, 1)
  end
end
