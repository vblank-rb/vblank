# frozen_string_literal: true

require "test_helper"
require "fm_part_tests"

# A square note that slides its pitch, stepped by the 68000, which plays the songs of a game whose
# sound stays off the Z80. The PSG has no slide of its own, and the interpreter logs a slide only as
# the voice entry's slide, so the checked run holds the voice's tone to the shared model
# (Genesis::ChipWrites::SlidingVoice) by the wakes of the sound driver, or by the frames the player
# has run where the game names no driver.
class TestGenesisSongSlides < Minitest::Test
  include FMPartTests

  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score

  TONE = Genesis::ChipWrites.psg_tone_register(0)

  # The note begins at setup, or with `now: true` on pass 10 where +now+.
  private def sliding_program(wakes, parts: [sliding_part], now: false)
    tune = Score.new(tempo: 150, ticks_per_beat: 4, parts: parts)
    begin_on = now ? 10 : 0
    game = VBlank.game("68000 SLIDES", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes if wakes
      music = songs :music, [tune]
      music.play 0 if begin_on == 0
      passes = var :passes, 0
      game_loop do
        passes += 1
        music.play 0, now: true if passes == begin_on
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def sliding_part
    Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5, length: 30)], slide_down: { every: 1, shift: 5 })
  end

  def test_the_checked_run_passes_a_sliding_note_with_and_without_a_driver
    [nil, 120].each do |wakes|
      run = Genesis::CheckedRun.new.run(sliding_program(wakes), frames: 60)

      assert(run.audio.any? { |entry| entry.first == :voice }, "a note was struck")
    end
  end

  # With no driver the game is read once a frame, so a voice that holds at each read the tone of the
  # read before is a slide one frame late.
  def test_a_slide_a_frame_late_is_named_by_the_checked_run
    late = Class.new(Genesis::CheckedRun) do
      define_method(:chip_reads) do
        reads = super()
        reads.first(1) + reads.each_cons(2).map do |(logged_before, (before, _)), (logged, (psg, fm))|
          next [logged, [psg, fm]] unless logged == logged_before

          [logged, [psg.dup.tap { |registers| registers[TONE] = before[TONE] }, fm]]
        end
      end
    end
    [false, true].each do |now|
      failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        late.new.run(sliding_program(nil, now: now), frames: 60)
      end

      assert_match(/sliding voice 0 holds tone \d+, .*the slide says \d+/, failure.message)
    end
  end

  # A note begun now is struck between two of the player's steps, so its slide counts from the
  # next one.
  def test_a_sliding_note_begun_now_is_counted_from_the_next_step
    [nil, 40, 75].each do |wakes|
      run = Genesis::CheckedRun.new.run(sliding_program(wakes, now: true), frames: 60)

      assert(run.audio.any? { |entry| entry.first == :voice }, "a note was struck")
    end
  end

  # Only the first square slides, as on the Advance, so a second square part's slide leaves its
  # voice on the note's own pitch, which the checked run holds it to.
  def test_a_second_square_parts_slide_leaves_its_pitch_alone
    [nil, 120].each do |wakes|
      run = Genesis::CheckedRun.new.run(sliding_program(wakes, parts: [sliding_part, sliding_part]), frames: 60)

      assert(run.audio.any? { |entry| entry.first == :voice && entry[1] == 2 }, "the second square struck a note")
    end
  end

  def test_a_sliding_fm_note_begun_now_is_counted_from_the_next_step
    part = Score::Part.new(notes: [Score::Note.new(at: 0, key: :A4, length: 30)], plays: bell_instrument, slide_down: :slow)
    [nil, 40, 75].each do |wakes|
      run = Genesis::CheckedRun.new.run(sliding_program(wakes, parts: [part], now: true), frames: 60)

      assert(run.audio.any? { |entry| entry.first == :voice }, "a note was struck")
    end
  end

  # The second square's note is the first's here, so only the slide tells the two voices apart.
  def test_a_second_square_given_the_firsts_pitch_is_named_by_the_checked_run
    second = Genesis::ChipWrites.psg_tone_register(1)
    slid_too = Class.new(Genesis::CheckedRun) do
      define_method(:chip_reads) do
        super().map { |logged, (psg, fm)| [logged, [psg.dup.tap { |held| held[second] = held.fetch(TONE) }, fm]] }
      end
    end
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      slid_too.new.run(sliding_program(nil, parts: [sliding_part, sliding_part]), frames: 60)
    end

    assert_match(/psg register \$02 holds \$\h+, the log says \$\h+/, failure.message)
  end

  # A slide so steep it runs off on its first frame switches the voice off only once that frame
  # is run: a `now: true` note, or a timer wake with no frame due, leaves it sounding till then.
  def test_a_note_that_runs_off_at_once_sounds_till_its_first_frame_is_run
    part = Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5, length: 30)], slide_up: { every: 1, shift: 1 })
    [nil, Rational(1000, 7), 250].each do |wakes|
      [false, true].each do |now|
        run = Genesis::CheckedRun.new.run(sliding_program(wakes, parts: [part], now: now), frames: 40)

        assert(run.audio.any? { |entry| entry.first == :voice }, "a note was struck")
      end
    end
  end

  private def fm_game(&parts) = song_game(&parts).tap { |game| game.console = :genesis }

  # The player keys an FM voice off itself where its slide runs off the top, which the log does not
  # hold, so the key register is held to that from the frame it happens.
  def test_an_fm_slide_off_the_top_is_keyed_off_where_the_slide_says
    bell = bell_instrument
    game = fm_game { voice(:lead, plays: bell) { |v| v.note :A4, :whole, slide_up: { every: 3, shift: 5 } } }
    run = Genesis::CheckedRun.new.run(game, frames: 60)
    sliding = Genesis::ChipWrites.sliding_fm_after(run.audio).fetch(0)

    assert_operator sliding.frames_to_run_off, :>, 0
  end

  KEY = Genesis::ChipWrites::KEY
  # The key register's two values for the first FM voice: its number, and the four operators on.
  KEYED_OFF = Genesis::ChipWrites.key_code(0)
  KEYED_ON = Genesis::ChipWrites::KEY_ON | KEYED_OFF

  # A checked run whose reads hold in the key register what +keys+ makes of the values read.
  private def run_with_key_register(keys)
    Class.new(Genesis::CheckedRun) do
      define_method(:chip_reads) do
        reads = super()
        made = keys.call(reads.map { |_, (_, fm)| fm.getbyte(KEY) })
        reads.zip(made).map { |(logged, (psg, fm)), key| [logged, [psg, fm.dup.tap { |held| held.setbyte(KEY, key) }]] }
      end
    end
  end

  # With no driver the game is read once a frame, so each of these is wrong by a frame, or for good.
  def test_an_fm_key_off_at_the_wrong_frame_is_named_by_the_checked_run
    bell = bell_instrument
    rising = fm_game { voice(:lead, plays: bell) { |v| v.note :A4, :whole, slide_up: { every: 3, shift: 5 } } }
    falling = fm_game { voice(:lead, plays: bell) { |v| v.note :A4, :whole, slide_down: :slow } }
    early = ->(keys) { keys.drop(1) + keys.last(1) }
    late = lambda do |keys|
      struck = keys.index(KEYED_ON) # a read behind only once the note is on
      keys.first(struck + 1) + keys[struck...-1]
    end
    never = lambda do |keys|
      struck = keys.index(KEYED_ON)
      keys.first(struck) + keys.drop(struck).map { KEYED_ON }
    end
    spurious = ->(keys) { keys[0...-1] + [KEYED_OFF] }
    off_where_on = format("register $28 holds $%02X, the log says $%02X", KEYED_OFF, KEYED_ON)
    on_where_off = format("register $28 holds $%02X, the log says $%02X", KEYED_ON, KEYED_OFF)

    [[rising, early, off_where_on], [rising, late, on_where_off], [rising, never, on_where_off],
     [falling, spurious, off_where_on]].each do |game, keys, said|
      failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        run_with_key_register(keys).new.run(game, frames: 60)
      end

      assert_includes failure.message, said
    end
  end

  # At 25 wakes a second a wake steps two or three frames, so two slides can run off on one wake,
  # each in a frame of its own: the later frame's key-off is the one the register holds.
  def test_two_fm_slides_off_the_top_on_one_wake_are_keyed_off_in_frame_order
    parts = [[:As4, bell_instrument], [:D5, organ_instrument]].map do |key, instrument|
      note = Score::Note.new(at: 0, key: key, length: 30)
      Score::Part.new(notes: [note], plays: instrument, slide_up: { every: 3, shift: 5 })
    end
    run = Genesis::CheckedRun.new.run(sliding_program(25, parts: parts), frames: 40)

    assert_equal 2, Genesis::ChipWrites.sliding_fm_after(run.audio).count(&:frames_to_run_off)
  end

  def test_an_fm_slide_a_frame_late_is_named_by_the_checked_run
    bell = bell_instrument
    registers = [Genesis::ChipWrites::FREQUENCY_HIGH, Genesis::ChipWrites::FREQUENCY_LOW].map do |register|
      Genesis::ChipWrites.fm_register(register, 0)
    end
    late = Class.new(Genesis::CheckedRun) do
      define_method(:chip_reads) do
        reads = super()
        reads.first(1) + reads.each_cons(2).map do |(logged_before, (_, before)), (logged, (psg, fm))|
          next [logged, [psg, fm]] unless logged == logged_before

          [logged, [psg, fm.dup.tap { |held| registers.each { |at| held.setbyte(at, before.getbyte(at)) } }]]
        end
      end
    end
    game = fm_game { voice(:lead, plays: bell) { |v| v.note :A4, :whole, slide_down: :slow } }
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { late.new.run(game, frames: 40) }

    assert_match(/sliding FM channel 5 holds \$\h\h in/, failure.message)
  end
end
