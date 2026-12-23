# frozen_string_literal: true

require "test_helper"

# A painted screen that changed more than a blank can copy takes several blanks to copy, and the
# pass waits through them. The sound driver's wakes come through that wait, each at its moment, and
# the pass's requests are heard by the wakes the interpreter gives them to, at the pass's last
# blank.
class TestGenesisPaintedUploadWakes < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Console = VBlank::Console

  # The passes the game paints on, and plays a sound of its own on.
  PAINT_AT = [20, 40].freeze
  PLAIN_PASS = 10
  FRAMES = 60
  RECORDING_RATE = 13_317
  RECORDING_SAMPLES = 20_000
  # Long enough for the songs below to put a long wake across a blank.
  SONG_FRAMES = 150
  # The passes the game that paints late copies paints on, and long enough for it to be copied.
  PAINTING_PASSES = 8
  SPLIT_FRAMES = 250
  LINES_A_FRAME = 262

  # Each paints far more than one blank's copy of tiles (100): every way a painted screen is
  # changed, and an amount that is a whole number of blanks' copies, so the last blank copies the
  # last of them.
  PAINTS = %i[clear fill picture text whole_blanks].freeze
  # The sleeps of a painting pass's copy, one for each lot of 100 tiles it changes: a clear changes
  # 1120 tiles, a fill of 200 tiles two lots.
  CLEAR_LOTS = 12
  WHOLE_LOTS = 2

  # The lines between two looks of the line interrupt (register $0A), so how much later one wake
  # can be seen than another that waits on the same thing.
  STRIDE_LINES = Genesis::Runtime::Wakes::STRIDE

  PAINTS.each do |paint|
    define_method("test_wakes_come_through_a_#{paint}_at_one_a_frame") { assert_wakes_through_the_painting(60, paint) }
    define_method("test_wakes_come_through_a_#{paint}_at_two_a_frame") { assert_wakes_through_the_painting(120, paint) }
  end

  # The copy sleeps once for each lot, with no sleep for nothing after an amount that is exactly
  # two lots.
  def test_the_copy_sleeps_once_for_each_lot_of_tiles
    { clear: CLEAR_LOTS, whole_blanks: WHOLE_LOTS }.each do |paint, lots|
      assert_equal [lots, lots], marks_each_pass(checked(120, paint)).max(2), "the sleeps of the two passes that #{paint}"
    end
  end

  # A recording playing through both paintings is the interpreter's: the same one sounding at every
  # pass, and played out where the chip's clock has it.
  def test_a_recording_plays_through_the_painting
    checked(120, :clear, recording: true)
  end

  # The pass is marked as waiting again before each sleep of the copy, so a game that paints over
  # and over is slept through one blank from each mark, the one that wakes it.
  def test_every_sleep_of_the_copy_ends_at_its_blank
    arrivals = checked(120, :over_and_over).sound_clock.counted_arrivals
    marks = arrivals.each_index.select { |at| arrivals[at].kind == :wait_marked }
    slept = marks.filter_map do |at|
      upto = (at + 1...arrivals.size).find { |each| %i[wait_over wait_marked].include?(arrivals[each].kind) } or next
      arrivals[at..upto].count { |arrival| arrival.kind == :blank }
    end

    assert_operator slept.size, :>, 100, "the wait was marked over and over"
    assert_equal [1], slept.uniq, "the blanks from each mark to the next, or to its pass's end"
  end

  # One small square repainted each pass, with a song whose every note changes the voice's
  # instrument: the wakes are long, and one can be running as a pass's blank begins. That copy is
  # the pass's first, so it is not held to the lines left, and every pass takes one blank.
  def test_a_small_repaint_keeps_every_pass_to_one_blank
    [2, 3].each do |parts|
      run = Genesis::CheckedRun.new.run(song_game(parts, apart: 4) { |pass| fill_rect 40, 40, 8, 8, pass % 2 == 0 ? :red : :blue },
                                        frames: SONG_FRAMES)
      slept = marks_each_pass(run).drop(1)

      assert_operator slept.size, :>, SONG_FRAMES - 10, "a pass a frame with #{parts} parts"
      assert_equal 1, slept.max, "the sleeps of a pass with #{parts} parts"
    end
  end

  # A copy slept for while the wakes go on can start well into its blank. It sends the tiles the
  # lines left hold and leaves the rest to the next blank, so that none is sent while the picture
  # is drawn, and all of them are sent.
  def test_a_copy_late_in_its_blank_sends_what_the_lines_left_hold
    paints = PAINTING_PASSES
    game = song_game(2, apart: 3) { |pass| fill_rect 0, 0, 320, 224, pass % 2 == 0 ? :red : :blue if pass <= paints }
    lots, picture = lots_after_wakes(game, SPLIT_FRAMES)

    assert lots.any? { |lot| lot.left > 0 }, "some blank had room for only part of its lot"
    assert_operator lots.map(&:line).max, :<, Genesis::Runtime::Wakes::BLANK_LINES, "the line each copy ended on, from the blank's first"
    assert_equal 1, picture.bytes.uniq.size, "every tile has the colour of the last painting"
    refute_equal 0, picture.getbyte(0), "the last painting is on the screen"
  end

  # +line+ = where a copy ended, in lines from its blank's start; +left+ = how many of the
  # queued runs it left for the next blank.
  Lot = Data.define(:line, :left)

  # Every copy of +program+ made after a sleep the wakes went through, and the painted screen's
  # tiles as the video chip holds them after +frames+ frames.
  private def lots_after_wakes(program, frames)
    rom = Genesis.new.build(program)
    names = %w[rt_vblank_interrupt rt_upload_queue_after_wakes rt_upload_queue_copied rt_upload_keep_run]
    at = names.to_h { |name| [rom.built.code.fetch(name), name] }
    seen = []
    picture = nil
    VBlank::Diagnostics::Emulator.load_genesis!
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gen") do |core|
      core.watch_arrivals(at.keys)
      frames.times do
        core.run_frame
        core.take_arrivals.last.each { |address, cycle| seen << [at[address], cycle] }
      end
      picture = core.vram.byteslice(Genesis::Runtime::Paint::FIRST_TILE_AT, Genesis::Runtime::Paint::SCREEN_BYTES)
    end
    [ends_of_lots(seen), picture]
  end

  private def ends_of_lots(seen)
    frame = Console::GENESIS.cycles_a_line * LINES_A_FRAME
    # Where in a frame the blank's interrupt is taken when nothing holds it off.
    blank = seen.filter_map { |name, cycle| cycle % frame if name == "rt_vblank_interrupt" }.tally.max_by(&:last).first
    lots = []
    line = nil
    looked = 0 # looks at whether a run is left: one more than were
    late = false
    seen.each do |name, cycle|
      case name
      when "rt_upload_queue_after_wakes" then late = true
      when "rt_upload_queue_copied" then line = ((cycle - blank) % frame) / Console::GENESIS.cycles_a_line
      when "rt_upload_keep_run" then looked += 1
      else next
      end
      next unless name != "rt_upload_keep_run" && looked > 0

      lots << Lot.new(line: line, left: looked - 1) if late
      looked = 0
      late = name == "rt_upload_queue_after_wakes"
    end
    lots
  end

  # A game that paints as +paint+ says each pass, with a song of +parts+ parts, a note every
  # +apart+ ticks and each on an instrument unlike the one before, on a timer of 60 wakes a second.
  private def song_game(parts, apart:, &paint)
    score = VBlank::Audio::Score
    keys = %i[C4 E4 G4 A4 D4 F4]
    voices = Array.new(parts) do |part|
      notes = Array.new(8) { |i| score::Note.new(at: i * apart, key: keys[i % 6], length: apart, instrument: instrument(part + i)) }
      score::Part.new(plays: instrument(part), length: apart * 8, notes: notes)
    end
    tune = score.new(tempo: 150, ticks_per_beat: 24, parts: voices)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 60
      songs(:music, [tune]).play 0
      pass = var :pass, 0
      game_loop do
        pass += 1
        instance_exec(pass, &paint)
      end
    end
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :genesis }
  end

  private def instrument(number)
    odd = number % 2
    operators = Array.new(4) do |i|
      { multiple: 1 + (odd * 4) + i, detune: (odd * 2) + 1, total_level: 20 + (odd * 30) + i, attack: 31 - (odd * 9) - i,
        rate_scaling: 1 + odd, decay: 3 + (odd * 7) + i, sustain_rate: 2 + (odd * 5), sustain_level: 1 + (odd * 6),
        release: 5 + (odd * 4) }
    end
    VBlank::Audio::FMInstrument.new(algorithm: 2 + odd, feedback: 3 + odd, operators: operators)
  end

  # How many times each pass was marked as waiting, from one pass's wait to the next.
  private def marks_each_pass(run)
    run.sound_clock.counted_arrivals.chunk_while { |before, _| before.kind != :wait_over }
       .map { |pass| pass.count { |arrival| arrival.kind == :wait_marked } }
  end

  # The longest between two wakes, in the console's clock.
  private def longest_between_wakes(run)
    run.sound_clock.counted_arrivals.select { |arrival| arrival.kind == :wake }.map(&:cycle)
       .each_cons(2).map { |before, after| after - before }.max
  end

  # No longer between two wakes than in a game whose every pass paints what one blank copies,
  # which is the lateness an ordinary painted pass already has: a wake due near the blank waits
  # until the picture is copied.
  private def assert_wakes_through_the_painting(rate, paint)
    run = checked(rate, paint)
    wakes = run.sound_clock.counted_arrivals.count { |arrival| arrival.kind == :wake }

    assert_operator wakes, :>, FRAMES * rate / 60 / 2, "the wakes were made"
    ordinary = longest_between_wakes(checked(rate, :one_blank))
    assert_operator longest_between_wakes(run), :<=, ordinary + (STRIDE_LINES * Console::GENESIS.cycles_a_line),
                    "the longest between two wakes, in the console's clock"
  end

  private def checked(rate, paint, **options) = Genesis::CheckedRun.new.run(game(rate, paint, **options), frames: FRAMES)

  # A painted screen painted on PAINT_AT, +paint+ how, with a tune on a timer of +rate+ wakes a
  # second (none: no sound), and a chime asked for in a plain pass and in each pass that paints.
  private def game(rate, paint, recording: false)
    paint_at = PAINT_AT
    plain = PLAIN_PASS
    score = VBlank::Audio::Score
    scale = %i[C4 E4 G4 C5].each_with_index.map { |key, i| score::Note.new(at: i * 12, key: key) }
    tune = score.new(parts: [score::Part.new(notes: scale)], tempo: 150, ticks_per_beat: 24, length: 48)
    chime = score.new(plays_once: true, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :A5, length: 6)])],
                      tempo: 150, ticks_per_beat: 24)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :bitmap
      image(:block, "#" => :white, "." => :green) { "########\n" * 8 } if paint == :picture
      if rate
        enable_sound
        sound_driver interrupts_per_second: rate
        music = songs :music, [tune]
        effects = sound_effects :sfx, { chime: chime }
        music.play 0
      end
      hum = sample :hum, pcm: Array.new(RECORDING_SAMPLES) { |i| (i % 101) - 50 }, rate: RECORDING_RATE if recording
      pass = var :pass, 0
      seen = var :seen, 0
      painting = var :painting, 0
      game_loop do
        pass += 1
        once_a_frame { seen += 1 }
        painting = 0
        if paint == :over_and_over || paint == :one_blank
          painting = 1 if pass % 3 == 0 || paint == :one_blank
        else
          painting = 1 if pass == paint_at.first
          painting = 2 if pass == paint_at.last
        end
        hum.play if recording && pass == plain
        effects.play :chime if rate && (pass == plain || painting > 0)
        if painting > 0
          case paint
          when :clear then clear_screen pass == paint_at.first ? :green : :blue
          when :fill then fill_rect 0, 0, 320, 112, pass == paint_at.first ? :green : :blue
          when :picture then 14.times { |row| 40.times { |x| blit :block, x * 8, (row * 8) + (painting * 8) } }
          when :text then 20.times { |row| draw_text "ABCDEFGHIJKLMNOPQRSTUVWXYZABCDEF", 0, (row * 8) + painting, :white }
          when :whole_blanks then fill_rect 0, 0, 320, 40, pass == paint_at.first ? :green : :blue
          when :over_and_over then fill_rect 0, 0, 320, 112, pass % 2 == 0 ? :green : :blue
          when :one_blank then fill_rect 0, 0, 200, 32, pass % 2 == 0 ? :green : :blue
          end
        end
      end
    end
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :genesis }
  end
end
