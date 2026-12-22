# frozen_string_literal: true

require "test_helper"
require "digest"
require "tmpdir"

# A falling note (`fall:` on a Score::Note) on a Genesis whose sound is on a timer. A fall is
# counted in time from the note's own strike, and each step is made on the wake nearest its time,
# the earlier of two that are as near (Audio::NoteFall#attenuation_after_wakes). The times here are
# worked out from the settings and from the wake each note was struck on, never taken from a run.
class TestGenesisSongFallsOnWakes < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites
  Note = VBlank::Original::PackNote
  # Each part's slot holds this many notes, ended where it is shorter.
  MOST = 10

  # The master clock cycles of a frame of the console: 262 lines of 3420.
  FRAME_CYCLES = 3420 * 262
  # The master clock cycles a second.
  CLOCK_CYCLES = 53_693_175

  # A fall's ticks are 1/TICKS of a second, while the song walks a tick on every wake
  # (`fall_tempo:`): a tick of 1/39 is 2.56 wakes of 100 a second, so the steps do not come due on a
  # wake, or half way between two.
  TICKS = 39
  FALL = { steps: 1, every: 1 }.freeze

  private def note(at, length, key = :A4, volume: 15, fall: FALL) = Score::Note.new(at: at, key: key, length: length, volume: volume, fall: fall)

  # +notes+ on the first square, and a note on every tick of the song on the second, so each wake
  # the song walked is known by the loudness the second square is given on it.
  private def score(notes, ticks, wakes, fall_tempo: TICKS, third: nil, third_plays: :square)
    ruler = (0...ticks).map { |tick| Score::Note.new(at: tick, key: tick.even? ? :C5 : :D5, length: 1, volume: tick.even? ? 5 : 6) }
    parts = [notes, ruler].map { |part| Score::Part.new(notes: part) }
    parts << Score::Part.new(notes: third, plays: third_plays) if third
    Score.new(tempo: wakes * 60, fall_tempo: fall_tempo * 60, ticks_per_beat: 1, length: ticks, plays_once: true, parts: parts)
  end

  private def program_of(song, wakes:, held: nil)
    from, to = held
    game = VBlank.game("WAKE FALLS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      tunes = songs :music, [song]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        if from
          hold_music if count == from
          release_music if count == to
        end
        count += 1
      end
    end
    game.program(console: :genesis)
  end

  Latch = Data.define(:value, :clock)

  # The loudness writes of PSG voice +voice+ in the order made, one for each wake that wrote it (the
  # last of them).
  private def loudness_writes(run, voice)
    writes = run.sound_clock.sound_writes.filter_map do |chip, _register, value, clock|
      Latch.new(value & 0x0F, clock) if chip == :psg && (value & 0xF0) == (0x90 | (voice << 5))
    end
    writes.chunk_while { |one, other| other.clock - one.clock < FRAME_CYCLES / 16 }.map(&:last)
  end

  # What the first square was given on each wake the song walked, as [tick, loudness].
  private def heard(run, strikes_at, voice: 0)
    ticks = wake_clocks(run).first(strikes_at)
    writes = loudness_writes(run, voice).select { |write| write.clock > ticks.first - (FRAME_CYCLES / 16) && write.clock < ticks.last + (FRAME_CYCLES / 16) }
    writes.map do |write|
      tick = ticks.each_index.min_by { |at| (ticks[at] - write.clock).abs }
      (ticks[tick] - write.clock).abs < FRAME_CYCLES / 16 ? [tick, write.value] : [tick, write.value, :between_wakes]
    end
  end

  # The clock of each wake the song walked, in order: the second square is given a loudness on every
  # one.
  private def wake_clocks(run) = loudness_writes(run, 1).reject { |write| write.value == Chip::SILENT }.map(&:clock)

  # The wake, counted from the strike, on which each step of a fall of `every: 1` at TICKS is due:
  # the earliest wake at or past half a wake before its time. A tick's time is kept as a whole
  # number of 256ths of a frame (Audio::NoteFall), at the 60 frames a second a Score is laid out at,
  # and a wake is 60 over the wakes of those.
  private def due_wakes(wakes, drops, ticks_a_second: TICKS)
    tick = ((Rational(Score::FRAME_RATE, ticks_a_second) * 256) + Rational(1, 2)).floor
    wake = Rational(Score::FRAME_RATE, wakes) * 256
    (1..drops).map { |drop| (Rational(drop * tick) / wake - Rational(1, 2)).ceil }
  end

  # [tick, loudness] as a note struck on tick +at+ and lasting +length+ ticks must be heard, each
  # step +late+ wakes late.
  private def wanted(at, length, wakes, late: 0, ticks_a_second: TICKS)
    steps = due_wakes(wakes, 15, ticks_a_second: ticks_a_second).map { |wake| wake + late }.each_with_index.map { |wake, drop| [at + wake, drop + 1] }
    [[at, 0], *steps.take_while { |tick, _| tick < at + length }]
  end

  # What each of +notes+ (as [at, length]) is heard as, from the loudness writes of a run.
  private def of_notes(writes, notes) = notes.map { |at, length| writes.select { |tick, _| tick >= at && tick < at + length } }

  private def run_of(program, frames) = Genesis::CheckedRun.new.run(program, frames: frames)

  # The attenuation the rule (Audio::NoteFall#attenuation_after_wakes) gives a note of FALL on each
  # wake of its length from the strike.
  private def as_the_rule_says(wakes, length)
    timing = Score::Timing.new(Score.new(tempo: TICKS * 60, ticks_per_beat: 1, parts: []))
    fall = VBlank::Audio::NoteFall.in_frames(FALL, at: 0, timing: timing, where: "the test's fall")
    (0...length).map { |wake| fall.attenuation_after_wakes(0, wake, Rational(Score::FRAME_RATE, wakes)) }
  end

  # The attenuation heard on each wake of a note struck on tick +at+, from +changes+, the
  # [tick, loudness] written.
  private def level_each_wake(changes, at, length)
    (at...(at + length)).map { |tick| changes.take_while { |from, _| from <= tick }.last.last }
  end

  NOTES = (0...10).map { |place| [1 + (place * 44), 40] }.freeze

  private def assert_falls_on_wakes(wakes, frames: 300, notes: NOTES)
    run = run_of(program_of(score(notes.map { |at, length| note(at, length) }, notes.last.sum + 2, wakes), wakes: wakes), frames)
    writes = heard(run, notes.last.sum + 1)

    notes.zip(of_notes(writes, notes)).each do |(at, length), got|
      expected = wanted(at, length, wakes)

      assert_equal expected, got.first(expected.size), "the note struck on tick #{at}"
      assert_equal as_the_rule_says(wakes, length), level_each_wake(got, at, length), "the rule, on the note struck on tick #{at}"
      refute_equal wanted(at, length, wakes, late: 1).first(got.size), got.first(expected.size), "a step a wake late is told apart"
    end
    run
  end

  def test_each_step_is_made_on_the_wake_nearest_its_time_where_the_wakes_are_no_multiple_of_the_step
    run = assert_falls_on_wakes(100)
    ticks = wake_clocks(run)
    places = NOTES.map { |at, _| (ticks.fetch(at) % FRAME_CYCLES).fdiv(FRAME_CYCLES) }

    assert_operator places.min, :<, 0.25, "a note struck soon after a frame starts"
    assert_operator places.max, :>, 0.75, "a note struck soon before a frame ends"
  end

  def test_several_wakes_a_frame
    notes = (0...6).map { |place| [1 + (place * 120), 100] }
    assert_falls_on_wakes(240, notes: notes)
  end

  def test_a_note_cut_in_the_middle_of_its_fall_leaves_the_next_to_fall_from_its_own_strike
    notes = [[1, 7], [8, 9], [17, 40]]
    assert_falls_on_wakes(100, frames: 80, notes: notes)
  end

  def test_holding_the_music_holds_the_fall
    run = run_of(program_of(score([note(1, 60)], 62, 100), wakes: 100, held: [8, 30]), 90)
    writes = heard(run, 61)
    ticks = wake_clocks(run)

    assert_operator ticks.each_cons(2).map { |one, other| other - one }.max, :>, 15 * FRAME_CYCLES, "the song was held"
    expected = wanted(1, 60, 100)
    assert_equal expected, of_notes(writes, [[1, 60]]).first.first(expected.size)
    assert_empty writes.select { |_, _, between| between }, "no step is made while the tune is held"
  end

  # A sound effect takes the square the held tune plays on, and its fall goes on while the tune's
  # stands.
  def test_an_effects_fall_goes_on_while_the_tune_it_took_the_voice_of_is_held
    wakes = 100
    tune = score([note(1, 60)], 62, wakes)
    chime = Score.new(tempo: wakes * 60, fall_tempo: TICKS * 60, ticks_per_beat: 1, length: 60, plays_once: true,
                      parts: [Score::Part.new(notes: [note(0, 60, :C6)])])
    program = VBlank.game("FALLS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes, effects_take_voices_from_song: true
      tunes = songs :music, [tune]
      sfx = sound_effects :sfx, { chime: chime }
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        hold_music if count == 8
        sfx.play :chime if count == 12
        count += 1
      end
    end.program(console: :genesis)
    writes = loudness_writes(run_of(program, 60), 0)
    struck = writes.drop(writes.rindex { |write| write.value == 0 }) # the chime's strike, the last full loudness
    wake = Rational(CLOCK_CYCLES, wakes)
    steps = struck.first(12).map { |write| [((write.clock - struck.first.clock) / wake).round, write.value] }

    assert_equal [[0, 0], *due_wakes(wakes, 11).each_with_index.map { |due, drop| [due, drop + 1] }], steps
  end

  # A rate whose wake is a fraction of a 256th that needs more than 32 bits to count exactly. A step
  # every tenth of a second: the last is due a second and a half in.
  def test_a_wake_rate_whose_exact_count_does_not_fit_still_makes_each_step_on_its_wake
    wakes = 997 / 7r
    run = run_of(program_of(score([note(1, 240)], 242, wakes, fall_tempo: 10), wakes: wakes), 120)
    expected = wanted(1, 240, wakes, ticks_a_second: 10)

    assert_equal 16, expected.size, "the strike and fifteen steps"
    assert_equal expected, of_notes(heard(run, 241), [[1, 240]]).first.first(expected.size)
  end

  # At 120 wakes a second a wake is exactly half a 60th, and a tick of 1/80 of a second is exactly a
  # wake and a half: every odd step is due half way between two wakes, in the whole numbers the
  # cartridge counts in, and is made on the earlier.
  def test_a_step_due_half_way_between_two_wakes_is_made_on_the_earlier
    run = run_of(program_of(score([note(1, 30)], 32, 120, fall_tempo: 80), wakes: 120), 40)
    expected = [[1, 0], [2, 1], [4, 2], [5, 3], [7, 4], [8, 5], [10, 6], [11, 7]]

    assert_equal expected, of_notes(heard(run, 31), [[1, 30]]).first.first(expected.size)
  end

  # A game with sound effects whose tune is held keeps the tune's own falling notes where they are,
  # on the noise voice, which the effect does not take, whether an effect is playing or none is.
  def test_a_held_tunes_fall_stands_still_in_a_game_with_effects
    wakes = 100
    tune = score([note(1, 60)], 62, wakes, third: [note(1, 60, :E5)], third_plays: :noise)
    chime = Score.new(tempo: wakes * 60, fall_tempo: TICKS * 60, ticks_per_beat: 1, length: 60, plays_once: true,
                      parts: [Score::Part.new(notes: [note(0, 60, :C6)])])
    [true, false].each do |effect_plays|
      program = VBlank.game("FALLS", consoles: %i[genesis]) do
        enable_sound
        sound_driver interrupts_per_second: wakes
        tunes = songs :music, [tune]
        sfx = sound_effects :sfx, { chime: chime }
        count = 0
        game_loop do
          tunes.play 0 if count == 2
          hold_music if count == 8
          sfx.play :chime if effect_plays && count == 12
          release_music if count == 30
          count += 1
        end
      end.program(console: :genesis)
      writes = heard(run_of(program, 90), 61, voice: 3)
      expected = wanted(1, 60, wakes)

      assert_empty writes.select { |_, _, between| between }, "no step while held, effect #{effect_plays}"
      assert_equal expected, of_notes(writes, [[1, 60]]).first.first(expected.size), "the tune's noise voice, effect #{effect_plays}"
    end
  end

  # The same falling notes read from a data pack, one of our own making, cut into the cartridge as
  # it is built.
  def test_a_song_read_from_a_data_pack_falls_on_the_wakes_too
    wakes = 100
    records = NOTES.first(6).map { |at, length| [at, length, 69, Note::PART_OWN, 15, nil, nil, nil, { fall: FALL.merge(after: FALL.fetch(:every)) }] }
    ending = [[Note::END_OF_PART, 0, 0, 0, 0, nil, nil, nil, {}]]
    bytes = Note.bytes_of([*records, *(ending * (MOST - records.length))], count: MOST, voiced: true)
    Dir.mktmpdir do |folder|
      original = File.join(folder, "made_up.md")
      File.binwrite(original, bytes)
      from = made_up_game(folder, original, bytes)
      notes, ticks = NOTES.first(6).last
      ruler = score([], notes + ticks + 2, wakes).parts.last
      test = self
      program = VBlank.game("PACK FALLS", consoles: %i[genesis]) do
        enable_sound
        sound_driver interrupts_per_second: wakes
        pack = data_pack(from: from, version: "1") { |slots| slots.voiced_notes :lead, at: 0, count: MOST }
        tunes = songs :music, [test.pack_score(pack[:lead].notes(falls: true), ruler, ruler.notes.size, wakes)]
        count = 0
        game_loop do
          tunes.play 0 if count == 2
          count += 1
        end
      end.program(console: :genesis)
      writes = heard(run_of(program, 200), notes + ticks + 1)

      NOTES.first(6).zip(of_notes(writes, NOTES.first(6))).each do |(at, length), got|
        expected = wanted(at, length, wakes)

        assert_equal expected, got.first(expected.size), "the note struck on tick #{at}"
      end
    end
  end

  # Called back from the game's block, so it is public.
  def pack_score(lead, ruler, ticks, wakes)
    Score.new(tempo: wakes * 60, fall_tempo: TICKS * 60, ticks_per_beat: 1, length: ticks, plays_once: true,
              parts: [Score::Part.new(notes: lead), ruler])
  end

  private def made_up_game(folder, path, bytes)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(bytes), "size" => bytes.bytesize } })
  end

  # The sound processor's own song player (Runtime::ClockPlayer), on songs whose tempo is the wake
  # rate. It counts a fall's ticks as ticks of the song, so a Score whose falls have a tempo of
  # their own (`fall_tempo:`) is not held here.
  def test_the_sound_processors_song_player_makes_the_same_steps
    fall = { steps: 1, every: 3, after: 5 }
    [[100, NOTES], [240, (0...6).map { |place| [1 + (place * 120), 100] }]].each do |wakes, notes|
      song = score(notes.map { |at, length| note(at, length, fall: fall) }, notes.last.sum + 2, wakes, fall_tempo: wakes)
      program = program_of(song, wakes: wakes)
      frames = 300
      run = Genesis::Runtime::ClockDriver.with_clock_driver_built(plays_songs: true) { run_of(program, frames) }
      writes = heard(run, notes.last.sum + 1)

      notes.zip(of_notes(writes, notes)).each do |(at, length), got|
        # A tick is a wake, so the first drop is 5 wakes in and each after it 3 on.
        expected = [[at, 0], *(0...15).map { |drop| [at + 5 + (3 * drop), drop + 1] }.take_while { |tick, _| tick < at + length }]

        assert_equal expected, got.first(expected.size), "the note struck on tick #{at} at #{wakes} wakes a second"
      end
    end
  end

  # A first drop four seconds in, where a 60th of a second taken for a frame of the console would be
  # a wake out. (The sound processor's player takes no wait longer than 255 ticks.)
  def test_a_long_waited_step_is_on_its_wake
    song = score([note(1, 440, fall: { steps: 4, every: 3, after: 400 })], 450, 100, fall_tempo: 100)
    run = run_of(program_of(song, wakes: 100), 290)

    assert_equal [[1, 0], [401, 4], [404, 8], [407, 12], [410, 15]], of_notes(heard(run, 420), [[1, 440]]).first.first(5)
  end

  def test_the_cartridge_logs_the_song_as_the_interpreter_does
    program = program_of(score(NOTES.map { |at, length| note(at, length) }, 440, 100), wakes: 100)
    frames = 120

    assert_equal Reference.new.run(program, frames: frames).audio, run_of(program, frames).audio
  end
end
