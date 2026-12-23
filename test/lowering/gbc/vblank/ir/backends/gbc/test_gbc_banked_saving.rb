# frozen_string_literal: true

require "test_helper"

# Save memory's routines in a bank of the cartridge (Runtime.sections), where a game too big for the
# part always in view keeps them. They read their numbers off the stack, further down after a far
# call than after a CALL, and the interrupts that read a bank of their own (the music player for
# banked notes, the timer for a recording) come in the middle of them.
class TestGBCBankedSaving < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  Linker = GBC::Linker

  PITCHES = %i[C4 D4 E4 F4 G4 A4 B4 C5 D5 E5 F5 G5].freeze
  NOTES = 1800 # more than the part always in view holds for two voices, so they go to a bank
  ROW = 2000
  FRAMES = 90
  SAVING = %w[rt_save_read rt_save_write rt_save_sum rt_save_load_list rt_save_store_list].freeze

  private def program_of(&game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      colors :dot_colors, [:transparent, :white]
      image :dot, width: 8, height: 8, colors: :dot_colors, places: Array.new(64, 1)
      sprite :dot, at: [0, 0]
      instance_eval(&game)
    end
    builder.finalize_program
    builder.program
  end

  # A record of a number and a long list, saved early and loaded on every pass after, from the game
  # loop and from a routine of the game's, beside a save_var. +filler+ is bytes of tables of the
  # game's own, +repeats+ how many times a pass reads one of them, which makes the loop too long
  # for one bank.
  private def saving(filler: 0, repeats: 0, music: false, recording: false, rumble: false)
    pitches = PITCHES
    program_of do
      if music
        enable_sound
        song :tune do
          tempo 240
          voice(:lead) { |v| NOTES.times { |n| v.note pitches[n % pitches.length], :sixteenth } }
          voice(:harmony) { |v| NOTES.times { |n| v.note pitches[(n * 5) % pitches.length], :sixteenth } }
        end
      end
      hum = sample :hum, pcm: (([80] * 16) + ([-80] * 16)) * 100 if recording
      amounts = table :amounts, [1, 2, 3, 4, 5, 6, 7, 8]
      pads = (0...(filler + 999) / 1000).map do |n|
        table :"pad#{n}", Array.new([filler - (n * 1000), 1000].min) { |i| (i + n) % 100 }, width: :byte
      end
      copies = [amounts] * repeats
      source = table :source, Array.new(ROW + 64) { |i| (i * 7) % 100 }, width: :byte
      best = save_var :best, 5
      score = var :score, 0
      restored = var :restored, 0
      total = var :total, 0
      pass = var :pass, 0
      row = list :row, capacity: ROW, width: :byte
      files = save_data(:files, copies: 2) { keep score, row }
      func :keep_best do
        best += 1
        files[0].load if files[0].good?
      end
      play_song :tune if music
      game_loop do
        pass += 1
        if pass == 1
          files[0].load if files[0].good?
          restored = score
        end
        hum.play(loop: true) if recording && pass == 1
        rumble frames: 60, pattern: "##.##.##" if rumble && pass == 2
        pads.each { |pad| total += pad[pass & 7] }
        copies.each { |one| total += one[pass & 7] }
        score += 3
        if pass == 3
          row.copy_from source, at: score & 63, count: ROW
          files[0].save
        end
        files[0].load if pass > 10 && (pass & 7) == 0
        call :keep_best if (pass & 3) == 0
        best += 1 if (pass & 7) == 0
      end
    end
  end

  # A word written one byte past the end of save memory, after a read of each of +filler+ bytes of
  # tables: a game too big for the part always in view by that much.
  private def writing_outside(filler: 0)
    build = VBlank::IR::Build
    sizes = (0...(filler + 999) / 1000).map { |n| [filler - (n * 1000), 1000].min }
    tables = sizes.each_with_index.map do |size, n|
      build.table(:"pad#{n}", Array.new(size) { |i| (i + n) % 100 }, width: :byte, signed: false)
    end
    reads = sizes.each_index.map { |n| build.add(:total, build.table_get(:"pad#{n}", build.var_ref(:at))) }
    program = build.program(*tables, build.set(:at, 1), *reads, build.save_write(build.int(0x7FFD), build.int(7)),
                            build.loop_(build.wait_vblank))
    program.console = :gbc
    program
  end

  private def code_of(program) = GBC.new.build(program, title: "SAVES").built.code

  # The tables kept in banks: in every build, the one only ever copied into a list.
  private def table_parts(code) = code.keys.grep(/\Atable .* part /).sort

  private def bytes_in_view(code) = code.values.map(&:address).select { |address| address < Linker::BANK_SIZE }.max

  # Filler that leaves the game over by a few bytes, less than the save routines take.
  private def filler_that_banks_saving(**options)
    Linker::BANK_SIZE - bytes_in_view(code_of(saving(**options))) + 32
  end

  private def assert_saving_is_banked(code)
    SAVING.each { |label| assert_operator code.fetch(label).bank, :>, 0, "#{label} goes to a bank" }
  end

  # The banks holding a far call of one of saving's routines: each is CALL rt_far_call, the
  # routine's bank, the routine's address (Runtime::Calls).
  private def banks_calling_saving(cartridge)
    code = cartridge.built.code
    far_call = code.fetch("rt_far_call").address
    calls = SAVING.map do |label|
      [0xCD, far_call & 0xFF, far_call >> 8, code.fetch(label).bank, code.fetch(label).address & 0xFF,
       code.fetch(label).address >> 8].pack("C*")
    end
    calls.flat_map do |call|
      found = []
      at = -1
      found << (at / Linker::BANK_SIZE) while (at = cartridge.bytes.b.index(call, at + 1))
      found
    end.uniq
  end

  # An interrupt puts back the bank noted last, so a call whose note is missed shows only where it
  # comes from another bank than the routine's.
  private def assert_saves_from_another_bank(program)
    cartridge = GBC.new.build(program, title: "SAVES")
    saving_bank = cartridge.built.code.fetch("rt_save_read").bank

    refute_empty banks_calling_saving(cartridge) - [saving_bank], "a save routine is called from another bank"
  end

  private def play_across_a_power_off(program)
    store = SaveImage.new
    GBC::CheckedRun.new(save: store).run(program, frames: FRAMES)
    again = GBC::CheckedRun.new(save: store).run(program, frames: FRAMES)

    assert_operator again[:restored], :>, 0, "the second run started from the first's save"
  end

  def test_a_game_that_fits_keeps_saving_in_view
    code = code_of(saving)

    SAVING.each { |label| assert_equal 0, code.fetch(label).bank, label }
  end

  def test_a_game_a_little_too_big_keeps_saving_in_a_bank_and_takes_less_of_view
    filler = filler_that_banks_saving
    fits = code_of(saving)
    code = code_of(saving(filler: filler))

    assert_saving_is_banked(code)
    assert_equal table_parts(fits), table_parts(code), "no table more goes to a bank while saving is enough"
    assert_operator bytes_in_view(code), :<, bytes_in_view(fits) + filler - 500
  end

  def test_saves_from_banks_other_than_saving_survive_the_power_going_off
    options = { repeats: 900 }
    program = saving(filler: filler_that_banks_saving(**options), **options)
    code = code_of(program)

    assert_saving_is_banked(code)
    assert_saves_from_another_bank(program)
    play_across_a_power_off(program)
  end

  def test_saving_is_right_with_the_music_player_reading_a_bank_beside_it
    program = saving(music: true)
    code = code_of(program)

    assert_saving_is_banked(code)
    assert_operator code.fetch("music_notes_0_0_first").bank, :>, 0
    play_across_a_power_off(program)
  end

  def test_saving_from_a_bank_is_right_with_the_motor_running
    options = { rumble: true }
    program = saving(filler: filler_that_banks_saving(**options), **options)

    assert_saving_is_banked(code_of(program))
    play_across_a_power_off(program)
  end

  def test_a_write_past_save_memory_from_a_bank_stops_the_game_as_the_interpreter_does
    program = writing_outside(filler: Linker::BANK_SIZE - bytes_in_view(code_of(writing_outside)) + 32)

    assert_operator code_of(program).fetch("rt_save_write").bank, :>, 0
    expected = assert_raises(VBlank::IR::ProgramError) { Reference.new.run(program, frames: 1) }
    error = assert_raises(VBlank::IR::ProgramError) { GBC::HeadlessRun.new.run(program, frames: 1) }

    assert_equal expected.message, error.message
  end

  def test_saving_is_right_with_a_recording_playing
    options = { recording: true, repeats: 900 }
    program = saving(filler: filler_that_banks_saving(**options), **options)
    assert_saving_is_banked(code_of(program))
    assert_saves_from_another_bank(program)
    play_across_a_power_off(program)
  end
end
