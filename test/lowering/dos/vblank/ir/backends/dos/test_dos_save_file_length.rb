# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The save file's length, as the program finds it (Runtime::Saving). A program holds the
# longer of what its records need and what the file holds, so a file is never made shorter.
# One longer than the program can hold stops it in words, and the file is left as it was.
class TestDOSSaveFileLength < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # A game that keeps a mark, moves it on by ten each time it is played, and saves it.
  MARKED = VBlank.game("MARKED", consoles: %i[dos]) do
    screen :bitmap
    mark = list :mark, capacity: 8, width: :byte
    8.times { mark.push 1 }
    marks = save_data(:mark, copies: 1) { keep mark }
    pass = 0
    now = 0
    game_loop do
      pass += 1
      if pass == 2
        marks[0].load
        mark[0] = mark[0] + 10
        marks[0].save
      end
      now = mark[0]
    end
  end

  # The program played with +file+ beside it as its save (nil: with none): the file it leaves,
  # the mark it came to hold, and the words on a text screen.
  private def played(variant, file)
    built = DOS.new.build(MARKED.program(console: :dos, variant: variant))
    Dir.mktmpdir("dos-save-length") do |dir|
      path = File.join(dir, "GAME.EXE")
      built.write(path)
      File.binwrite(File.join(dir, "GAME.sav"), file) if file
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false, save_dir: dir)
      probe.step(60)
      left = [probe.save_memory_file, probe.read32(built.built.variables.fetch(:now)), probe.text_screen]
      probe.close
      left
    end
  end

  # The save a first play leaves, filled out with bytes nothing wrote to +bytes+ long.
  private def save_of(variant, bytes)
    file, = played(variant, nil)
    file.ljust(bytes, "\xFF".b)
  end

  # A 16-bit program's save memory is one segment: 63K is the most whole K inside it.
  def test_a_16_bit_program_holds_a_longer_file_up_to_63k_and_leaves_it_that_long
    file, now, = played(:sixteen_bit, save_of(:sixteen_bit, 63 * 1024))

    assert_equal 21, now
    assert_equal 63 * 1024, file.bytesize
  end

  def test_a_16_bit_program_stops_at_a_file_past_63k_and_leaves_it_as_it_was
    longer = save_of(:sixteen_bit, (63 * 1024) + 1)
    file, now, words = played(:sixteen_bit, longer)

    assert_match(/GAME\.SAV/, words.to_s)
    assert_match(/too long for the game to hold/, words.to_s)
    assert_match(/63K at most/, words.to_s)
    assert_equal 0, now, "the game did not start"
    assert_equal longer, file
  end

  # A PC has 640K below the first megabyte, and DOS takes some of it.
  def test_a_program_stops_at_a_file_the_memory_cannot_hold_and_leaves_it_as_it_was
    longer = save_of(:none, 700 * 1024)
    file, now, words = played(:none, longer)

    assert_match(/too long for the game to hold/, words.to_s)
    assert_match(/The game did not start/, words.to_s)
    assert_equal 0, now
    assert_equal longer, file
  end

  def test_a_file_that_is_not_a_whole_k_long_is_made_whole_and_keeps_what_it_held
    short = save_of(:none, 32 * 1024).byteslice(0, (32 * 1024) - 100)
    file, now, = played(:none, short)

    assert_equal 21, now
    assert_equal 32 * 1024, file.bytesize

    longer = save_of(:none, (40 * 1024) + 100)
    file, now, = played(:none, longer)

    assert_equal 21, now
    assert_equal 41 * 1024, file.bytesize
  end
end
