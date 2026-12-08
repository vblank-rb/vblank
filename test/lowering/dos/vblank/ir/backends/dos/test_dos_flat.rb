# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The flat build (`variants: { dos: :flat }`, DOS::Runtime::Flat): the program is switched into 32-bit protected
# mode as it starts and runs there, so a table, a picture or the code can be more than the 64K a real-mode
# segment holds. It is held to the interpreter pass for pass (DOS::CheckedRun), and the card is read as a
# player's monitor is.
class TestDOSFlat < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  BARS = %i[red green blue white].freeze

  # A build that puts an instruction the processor does not know (0Fh 0Bh, vector 6) at the start of the game's own
  # code, to see a fault in protected mode named.
  class FaultingBuild < VBlank::IR::Backends::DOS
    UNDEFINED_INSTRUCTION = "\x0F\x0B".b

    def build(program, **options)
      exe = super
      header_bytes = (exe.bytes.getbyte(8) | (exe.bytes.getbyte(9) << 8)) * 16 # the header's size in paragraphs, at 08h
      exe.bytes[header_bytes + exe.built.labels.fetch("main"), 2] = UNDEFINED_INSTRUCTION
      exe
    end
  end

  class FaultingRun < VBlank::IR::Backends::DOS::CheckedRun
    private

    def cartridge_builder = FaultingBuild.new
  end

  private def color(name) = VBlank::Graphics::Color.resolve(name)

  private def program_of(variant: :flat, &game)
    VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: variant }, &game).program(console: :dos)
  end

  private def checked(frames: 2, **options, &game) = DOS::CheckedRun.new.run(program_of(**options, &game), frames: frames)

  # What the first picture of a flat program shows on the card, and that its passes go on a frame each: the
  # timer interrupt that counts them and the card's retrace are both handled in protected mode.
  def test_a_flat_program_shows_its_picture_and_counts_its_passes
    exe = DOS.new.build(program_of do
      screen :bitmap
      passes = var :passes, 0
      clear_screen :blue
      fill_rect 317, 196, 3, 4, :white
      game_loop { passes += 1 }
    end)
    Dir.mktmpdir("dos-flat") do |dir|
      path = File.join(dir, "GAME.EXE")
      exe.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false)
      probe.step(10)
      started = probe.read32(exe.built.variables.fetch(:passes))
      probe.step(50)

      assert_equal 50, probe.read32(exe.built.variables.fetch(:passes)) - started
      assert_equal [320, 200], [probe.width, probe.height]
      shown = probe.frame_buffer.unpack("V*").map do |pixel|
        ((pixel & 0xFF) >> 3) | (((pixel >> 8) & 0xFF) >> 3 << 5) | (((pixel >> 16) & 0xFF) >> 3 << 10)
      end
      blue, white = %i[blue white].map { |name| VBlank::Graphics::Color.resolve(name) }

      assert_equal [blue, white, white, blue], [[0, 0], [317, 196], [319, 199], [316, 199]].map { |x, y| shown[(y * 320) + x] }
    ensure
      probe&.close
    end
  end

  # A program that went wrong in protected mode leaves a mark where a reader can see it (Flat::FAULT_MARK_AT).
  def test_a_flat_program_that_runs_leaves_no_fault_mark
    exe = DOS.new.build(program_of do
      screen :bitmap
      game_loop { clear_screen :red }
    end)
    Dir.mktmpdir("dos-flat") do |dir|
      path = File.join(dir, "GAME.EXE")
      exe.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false)
      probe.step(20)

      assert_equal 0, probe.peek_linear(DOS::Runtime::Flat::FAULT_MARK_AT, 1).getbyte(0)
    ensure
      probe&.close
    end
  end

  # What a flat program does besides draw one colour, each held to the interpreter pass for pass (a fault in
  # protected mode stops the run and names the vector): a sprite over a picture, a fade, and a tiled screen
  # pixelated, which works the picture through the scratch rows of the one shown.
  def test_a_sprite_over_a_picture_and_a_fade_play_in_protected_mode
    run = checked(frames: 6) do
      screen :bitmap
      image :block, width: 6, height: 6, data: [:white] * 36
      clear_screen :blue
      sprite :block, at: [314, 194], over_picture: true
      passes = var :passes, 0
      game_loop do
        passes += 1
        fade :black, 50 if passes == 3
      end
    end

    assert_operator run.screen.pixel(10, 10), :<, color(:blue), "the fade has darkened the blue"
    assert_operator run.screen.pixel(10, 10), :>, 0, "and not blackened it"
    assert_operator run.screen.pixel(319, 199), :>, run.screen.pixel(10, 10), "the sprite's last pixel, white faded, is lighter than the picture faded"
  end

  # The vector of a fault is said, and not left as a program stuck in its first pass.
  def test_a_fault_in_protected_mode_is_named_by_its_vector
    program = program_of do
      screen :bitmap
      game_loop { clear_screen :red }
    end
    error = assert_raises(VBlank::IR::Backends::RunComparison::StuckPass) { FaultingRun.new.run(program, frames: 2) }

    assert_match(/processor fault \(vector 6\)/, error.message)
  end

  def test_a_tiled_screen_in_blocks_plays_in_protected_mode
    checked(frames: 6) do
      screen :tiled
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      background :field, tiles: :ground, map: ["#" * 32] * 20
      size = var :size, 1
      game_loop do
        size = 4
        pixelate size
      end
    end
  end

  # A game whose art is more than the machine can hold above the first megabyte (15 MB, what the BIOS can report on
  # every machine) is refused in words, not left to a loader that cannot start it.
  def test_a_game_too_big_for_the_machines_memory_is_refused
    error = assert_raises(DOS::Lowering::NotMadeYet) do
      DOS.new.build(program_of do
        screen :bitmap
        big = table :big, Array.new(4_000_000) { |n| n & 0xFFFF }, width: :word
        value = var :value, 0
        game_loop { value = big[value & 1023] }
      end)
    end

    assert_match(/15 MB/, error.message)
  end

  # The keyboard's interrupt is handled in protected mode too (IRQ 1, moved off the processor's fault vectors).
  def test_keys_reach_a_flat_program_as_the_interpreter_counts_them
    frames = { 3 => [:left], 4 => [:left], 5 => %i[left a], 7 => [:b] }
    program = program_of do
      screen :bitmap
      held_frames = var :held_frames, 0
      presses = var :presses, 0
      game_loop do
        held_frames += 1 if held(:any)
        presses += 1 if pressed(:any)
      end
    end
    played = DOS::CheckedRun.new.input_each_frame { |frame| frames.fetch(frame, []) }.run(program, frames: 10)

    assert_equal [4, 3], [played[:held_frames], played[:presses]]
  end

  # Tables of more than 64K are read at any entry: halves, bytes and whole numbers, with their ends.
  def test_a_table_past_sixty_four_kilobytes_is_read_at_every_end_of_it
    halves = Array.new(40_000) { |n| (n * 7) % 65_521 }
    words = Array.new(20_000) { |n| (n * 104_729) - 1_000_000_000 }
    reads = { halves: [0, 32_767, 32_768, 39_999], words: [0, 16_383, 16_384, 19_999] }
    run = checked(frames: 2) do
      screen :bitmap
      tables = { halves: table(:halves, halves, width: :half, signed: false), words: table(:words, words, width: :word) }
      at = var :at, 0
      reads.each do |name, places|
        places.each_with_index do |place, n|
          out = var :"#{name}_#{n}", 0
          at = place
          out = tables.fetch(name)[at]
        end
      end
      halt
    end

    reads.each do |name, places|
      table = { halves: halves, words: words }.fetch(name)
      places.each_with_index { |place, n| assert_equal table[place], run[:"#{name}_#{n}"], "#{name} entry #{place}" }
    end
  end

  # A table the game copies into a list is read past 64K too.
  def test_a_run_of_a_table_past_sixty_four_kilobytes_is_copied_into_a_list
    entries = Array.new(70_000) { |n| (n * 3) % 251 }
    run = checked(frames: 2) do
      screen :bitmap
      source = table :source, entries, width: :word
      copy = list :copy, capacity: 4, width: :word
      first = var :first, 0
      last = var :last, 0
      copy.copy_from(source, at: 69_990, count: 4)
      first = copy[0]
      last = copy[3]
      halt
    end

    assert_equal [entries[69_990], entries[69_993]], [run[:first], run[:last]]
  end

  # What is not made yet is refused in words, for a game that names the flat build.
  def test_a_flat_game_that_saves_or_makes_sound_is_refused_by_name
    saves = program_of do
      screen :bitmap
      best = save_var :best, 0
      best += 1
      halt
    end
    sounds = program_of do
      screen :bitmap
      enable_sound
      beep 440
      halt
    end

    [saves, sounds].each do |program|
      error = DOSFlatRefusalsAreSkips.refused_as_errors { assert_raises(DOS::Lowering::NotMadeYet) { DOS.new.build(program) } }

      assert_includes error.message, "32-bit flat memory"
    end
  end
end
