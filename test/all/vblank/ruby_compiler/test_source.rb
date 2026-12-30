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

  # On Windows a locked file cannot be read by anyone else, so a lock on a source file stops another
  # Ractor or process that reads it with "Permission denied". Two lambdas on one line are a game
  # that must be told apart by where each starts.
  def test_no_source_file_is_locked_while_a_game_is_compiled
    locked = []
    game = VBlank.game("NO LOCK", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      k = 0
      up, down = -> { k += 2 }, -> { k -= 1 }
      game_loop do
        up.call
        down.call
        fill_rect k, 0, 1, 1, :red
      end
    end
    trace = TracePoint.new(:c_call) { |point| locked << point.self.path if point.method_id == :flock }
    trace.enable(target_thread: Thread.current) { game.program(console: game_console) }

    assert_empty locked.grep(/\.rb\z/), "a source file was locked while the game was compiled"
  end

  # Each of several blocks and lambdas written on one line is found. The last lambda starts after
  # another one on its line, and its body is on the line below. Each adds its own amount, shown as
  # the place of a dot on a row of its own.
  def test_each_of_several_blocks_on_a_line_is_found
    game = VBlank.game("ONE LINE", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      a = 0
      b = 0
      c = 0
      d = 0
      e = 0
      f = 0
      func(:first) { a += 10 }; func(:second) { b += 20 } # rubocop:disable Style/Semicolon -- two blocks on one line
      third, fourth = -> { c += 30 }, -> { d += 40 }
      sixth, fifth = -> { f += 60 }, ->(left,
                                      right) { e += left + right }
      game_loop do
        a = 0
        b = 0
        c = 0
        d = 0
        e = 0
        f = 0
        call :first
        call :second
        third.call
        fourth.call
        fifth.call(25, 25)
        sixth.call
        fill_rect a, 0, 1, 1, :red
        fill_rect b, 8, 1, 1, :red
        fill_rect c, 16, 1, 1, :red
        fill_rect d, 24, 1, 1, :red
        fill_rect e, 32, 1, 1, :red
        fill_rect f, 40, 1, 1, :red
      end
    end
    screen = game_player.run(game.program(console: game_console), frames: 3).screen
    lit = [0, 8, 16, 24, 32, 40].map { |row| (0..70).find { |x| screen.pixel(x, row) == shown(:red) } }

    assert_equal [10, 20, 30, 40, 50, 60], lit
  end

  private

  # The top left pixel of the game written to +path+, painting +color+ every pass, its file marked
  # changed at +time+, built and played a pass, as `vblank run` builds a game it loaded again.
  def corner_after_writing(path, color, time)
    written = "proc { screen :bitmap; game_loop { fill_rect 0, 0, 4, 4, :#{color} } }"
    File.write(path, written)
    File.utime(time, time, path)
    block = eval(written, binding, path, 1) # rubocop:disable Security/Eval -- the game this test wrote
    game = VBlank.game("RELOADED", consoles: %i[gba gbc snes genesis ps1 dos], &block)
    game_player.run(game.program(console: game_console), frames: 1).screen.pixel(1, 1)
  end
end
