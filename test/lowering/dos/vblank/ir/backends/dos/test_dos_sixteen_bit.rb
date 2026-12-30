# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A DOS game is a 32-bit program, and 16-bit real mode is the variant :sixteen_bit
# (Console::DOSKit). A game too big for a 16-bit program is told to leave the variant out, since the
# 32-bit build has no such limit.
class TestDOSSixteenBit < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # Enough one-line statements that the code passes the 64K one real-mode segment holds
  # (TestDOSFlatCode).
  BLOCKS = 3
  ROUNDS = VBlank::RubyCompiler::Loops::MOST_ROUNDS_WRITTEN_OUT

  def test_a_game_that_names_no_variant_is_a_32_bit_program_and_plays_with_code_past_64k
    program = long_game.program(console: :dos, variant: VBlank::Console::NO_VARIANT)

    assert_predicate DOS::Screen.of(program), :flat?
    assert_operator DOS.new.build(program).bytes.bytesize, :>, 64 * 1024
    assert_operator DOS::CheckedRun.new.run(program, frames: 3)[:passes], :>=, 1
  end

  # The 16-bit program keeps code of its own in the runtime, so games of each kind that code serves
  # are played as 16-bit programs too, held to the interpreter pass for pass.
  def test_a_16_bit_game_asks_whether_two_pictures_touch
    run = played_as_16_bit(frames: 30) do
      screen :bitmap
      image(:rim, "#" => :white, "." => :transparent) { "#...#\n#...#\n#...#" }
      image(:dot, "#" => :red) { "##\n##" }
      rim = sprite :rim, at: [20, 20]
      dot = sprite :dot, at: [8, 20]
      hits = 0
      game_loop do
        dot.x += 1
        hits += 1 if dot.overlaps?(rim)
      end
    end

    assert_operator run[:hits], :>, 0
    assert_operator run[:hits], :<, 30
  end

  def test_a_16_bit_game_turns_a_sprite
    played_as_16_bit(frames: 20) do
      screen :bitmap
      image :arrow, width: 8, height: 6, data: Array.new(48) { |i| i < 8 ? :red : :blue }
      clear_screen :gray
      arrow = sprite :arrow, at: [100, 80], over_picture: true
      passes = 0
      game_loop do
        arrow.face_angle passes * 37
        passes += 1
      end
    end
  end

  def test_a_16_bit_game_plays_an_adlib_log
    writes = [[0x20, 0x21, 0], [0x23, 0x21, 0], [0x43, 0x00, 0], [0x63, 0xf0, 0], [0x83, 0x0f, 0],
              [0xa0, 0x41, 0], [0xb0, 0x32, 100], [0xb0, 0x12, 50]]
    other = [[0x20, 0x22, 0], [0x23, 0x22, 0], [0xa0, 0x57, 0], [0xb0, 0x31, 60], [0xb0, 0x11, 20]]
    run = played_as_16_bit(frames: 40) do
      screen :bitmap
      # Two logs, so one of them starts past the other in the sound memory and finding it is played
      # too.
      tune = chip_song :tune, chip: :adlib, writes: writes, ticks_per_second: 700
      after = chip_song :after, chip: :adlib, writes: other, ticks_per_second: 700
      pass = 0
      game_loop do
        pass += 1
        tune.play if pass == 3
        after.play if pass == 25
      end
    end

    refute_empty run.opl_writes
  end

  def test_a_16_bit_game_reads_tables_of_every_width
    run = played_as_16_bit(frames: 20) do
      screen :bitmap
      bytes = table :bytes, [3, -5, 7, -9], width: :byte
      halves = table :halves, [300, -500, 700, -900], width: :half
      words = table :words, [100_000, -200_000, 300_000, -400_000], width: :word
      total = 0
      k = 0
      game_loop do
        total += bytes[k] + halves[k] + words[k]
        k += 1
      end
    end

    refute_equal 0, run[:total]
  end

  def test_a_16_bit_game_scrolls_tiles
    played_as_16_bit(frames: 12) do
      screen :tiled, backdrop: :black
      image(:red, "#" => :red) { "########\n" * 8 }
      image(:checker, "#" => :yellow, "." => :transparent) { "#.#.#.#.\n.#.#.#.#\n" * 4 }
      tiles :set, "R" => :red, "C" => :checker
      floor = background :floor, tiles: :set, map: Array.new(32) { "R" * 32 }
      over = background :over, tiles: :set, map: Array.new(32) { |r| Array.new(32) { |c| (c + r).even? ? "R" : "C" }.join }
      step = 0
      game_loop do
        step += 1
        floor.scroll_to step * 3, step * 5
        over.scroll_to step * 37, step * 29
      end
    end
  end

  # The save file is left beside the program by the first run and read by the second.
  def test_a_16_bit_game_reads_back_what_it_saved
    program = VBlank.game("KEEP", consoles: %i[dos]) do
      screen :bitmap
      hearts = 3
      found = save_var :found, 0
      progress = save_data(:progress) { keep hearts }
      first_pass = 1
      game_loop do
        if first_pass == 1
          first_pass = 0
          if progress[0].good?
            progress[0].load
            found = hearts * 100
          else
            hearts = 7
            progress[0].save
          end
        end
      end
    end.program(console: :dos, variant: :sixteen_bit)

    Dir.mktmpdir("dos-16-bit") do |dir|
      path = File.join(dir, "KEEP.EXE")
      DOS.new.build(program).write(path)
      2.times do
        core = VBlank::Diagnostics::Emulator.open_dos(path, in_place: true)
        10.times { core.run_frame }
        core.destroy
      end
      file = File.binread(Dir.children(dir).grep(/\Akeep\.sav\z/i).map { |name| File.join(dir, name) }.fetch(0))

      assert_equal 700, VBlank::IR::SaveImage.from_sav(file).word(VBlank::IR::SaveLayout.save_var_at(0))
    end
  end

  def test_a_16_bit_game_with_code_past_64k_is_told_to_leave_the_variant_out
    error = refusal(long_game, :sixteen_bit)

    assert_match(/code is \d+ bytes.*remove dos: sixteen_bit/, error.message)
    refute_match(/smaller/, error.message)
  end

  def test_a_16_bit_game_with_tables_past_64k_is_told_to_leave_the_variant_out
    game = VBlank.game("DOSGAME", consoles: %i[dos]) do
      screen :bitmap
      big = table :big, Array.new(40_000) { |n| n & 0xFFFF }, width: :word
      value = 0
      game_loop { value = big[value & 1023] }
    end

    assert_match(/pictures and tables are \d+ bytes.*remove dos: sixteen_bit/, refusal(game, :sixteen_bit).message)
  end

  # A 32-bit program keeps its pictures past one segment, so leaving the variant out builds the
  # game.
  def test_a_16_bit_game_with_pictures_past_64k_is_told_to_leave_the_variant_out
    message = refusal(game_of_big_pictures, :sixteen_bit).message

    assert_match(/pictures and tables are \d+ bytes.*remove dos: sixteen_bit/, message)
    refute_match(/smaller/, message)
  end

  # The 320 x 240 screen's program is a 32-bit one, so its pictures pass a segment too.
  def test_a_mode_x_game_with_pictures_past_64k_is_drawn
    program = game_of_big_pictures.program(console: :dos, variant: :mode_x)

    assert_equal VBlank::Graphics::Color.resolve(:red), DOS::CheckedRun.new.run(program, frames: 3).screen.pixel(5, 5)
  end

  def test_two_variants_for_one_console_are_refused_in_plain_words
    error = assert_raises(ArgumentError) do
      VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: %i[mode_x sixteen_bit] }) do
        screen :bitmap
        game_loop {}
      end.program(console: :dos)
    end

    assert_match(/takes one variant at a time/, error.message)
  end

  # The 320 x 240 screen is a 32-bit program's too, so it has no such limit.
  def test_a_mode_x_game_with_code_past_64k_is_a_32_bit_program
    program = long_game.program(console: :dos, variant: :mode_x)

    assert_predicate DOS::Screen.of(program), :flat?
    assert_operator DOS.new.build(program).bytes.bytesize, :>, 64 * 1024
    assert_operator DOS::CheckedRun.new.run(program, frames: 3)[:passes], :>=, 1
  end

  private

  def played_as_16_bit(frames:, &game)
    program = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos, variant: :sixteen_bit)
    refute_predicate DOS::Screen.of(program), :flat?
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  def game_of_big_pictures
    VBlank.game("DOSGAME", consoles: %i[dos]) do
      screen :bitmap
      names = Array.new(7) { |n| :"wall#{n}" }
      names.each { |name| image name, width: 100, height: 100, data: [:red] * 10_000 }
      game_loop { names.each { |name| blit name, 0, 0 } }
    end
  end

  def refusal(game, variant)
    assert_raises(DOS::Lowering::NotMadeYet) { DOS.new.build(game.program(console: :dos, variant: variant)) }
  end

  def long_game
    VBlank.game("DOSGAME", consoles: %i[dos]) do
      screen :bitmap
      sum = 0
      passes = 0
      game_loop do
        BLOCKS.times { ROUNDS.times { |row| ROUNDS.times { |i| sum += (row * ROUNDS) + i } } }
        passes += 1
      end
    end
  end
end
