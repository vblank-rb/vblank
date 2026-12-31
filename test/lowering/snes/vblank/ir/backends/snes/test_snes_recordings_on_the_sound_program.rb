# frozen_string_literal: true

require "test_helper"
require "stringio"

# The game's own `play` and `stop` of a recording beside a song or sound effects, on a sound
# driver's timer, on the Super Nintendo's sound program (SNES::Runtime::SoundProgram, "The game's
# own recordings"). The interpreter hears each at the first wake after the pass that asked for it,
# in the order asked, among eight places (Reference::Mixer#start). The checked run holds the
# cartridge's sound log, the recordings sounding at each moment, its drops and the sound unit's
# registers to that after every pass.
class TestSNESRecordingsOnTheSoundProgram < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  Program = SNES::Runtime::SoundProgram

  RATE = Rational(8000, 133) # the driver's wakes a second, about one a frame

  private def tune(tempo)
    every = ->(key, plays) { Part.new(plays: plays, notes: (0...6).map { |n| Note.new(at: n * 8, key: key, length: 6) }) }
    Score.new(tempo: tempo, length: 48, parts: [every.(:C4, nil), every.(:E4, nil), every.(:C3, :wave), every.(:C4, :noise)])
  end

  private def chime(tempo)
    notes = (0...4).map { |n| Note.new(at: n * 4, key: :A5, length: 3) }
    Score.new(tempo: tempo, length: 16, plays_once: true, parts: [Part.new(notes: notes)])
  end

  # A game on a timer at +rate+ that does what +asks+ lists for the pass's number less one, in turn:
  # [:play, name] or [:stop, name], or [:play, name, options]. +beside+ names what else it plays:
  # a :song, a sound :effect, or :both.
  private def game(asks, beside: :both, rate: RATE, every: 40)
    tempo = rate < 60 ? 100 : 150 # no more ticks a second than the driver has wakes
    music = tune(tempo)
    sounds = { chime: chime(tempo) }
    VBlank.game("RECORDINGS", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: rate
      recordings = { long: sample(:long, pcm: [60, -60] * 4000, rate: 8000, note: :C4),
                     short: sample(:short, pcm: [40, -40] * 400, rate: 8000, note: :C4),
                     other: sample(:other, pcm: [20, -20] * 2000, rate: 8000, note: :C4) }
      songs_of = songs(:music, [music]) unless beside == :effect
      sfx = sound_effects(:sfx, sounds) unless beside == :song
      pass = 0
      turn = 0
      game_loop do
        pass += 1
        turn += 1
        turn = 1 if turn > every
        songs_of.play 0 unless beside == :effect
        sfx.play :chime if beside != :song && turn == 5
        asks.each do |at, calls|
          case turn
          when at
            calls.each do |verb, name, options|
              verb == :stop ? recordings.fetch(name).stop : recordings.fetch(name).play(**(options || {}))
            end
          end
        end
      end
    end.program(console: :snes)
  end

  private def checked(program, frames)
    built = SNES.new.build(program).built
    assert built.runtime.key?(Program::MARKS), "on the sound program"
    SNES::CheckedRun.new.run(program, frames: frames) # raises where the two part
  end

  private def plays_logged(run) = run.audio.count { |entry| entry.first == :sample }

  # The turns of plays and stops the sound program has taken up at its wakes.
  private def turns_heard(run) = run.apu_ram.byteslice(Program::PLAY_TURNS_HEARD, 2).unpack1("v")

  private def plays(count, name = :long) = [[:play, name]] * count

  # A song of six recorded parts and sound effects of two, one every +fx+ passes: notes find every
  # place held with no `play` in the game.
  private def recorded_parts_game(fx:)
    part = ->(o) { Part.new(plays: :hit, notes: (0...12).map { |i| Note.new(at: i * 4, key: %i[C4 E4 G4 C5][(i + o) % 4], length: 4) }) }
    music = Score.new(tempo: 100, length: 48, parts: (0...6).map(&part))
    hits = [Note.new(at: 0, key: :C4, length: 4), Note.new(at: 4, key: :E4, length: 4)]
    sounds = %i[a b c].to_h { |name| [name, Score.new(tempo: 100, length: 8, plays_once: true, parts: Array.new(2) { Part.new(plays: :hit, notes: hits) })] }
    VBlank.game("DROPS", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      instrument(:hit, pcm: [60, -60] * 3000, rate: 8000, note: :C4)
      songs_of = songs(:music, [music])
      sfx = sound_effects(:sfx, sounds)
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0 if pass > 5
        sfx.play :a if pass % fx == 0
        sfx.play :b if pass % fx == 1
        sfx.play :c if pass % fx == 2
      end
    end.program(console: :snes)
  end

  def test_a_play_beside_a_song_effects_or_both_is_on_the_sound_program
    %i[song effect both].each do |beside|
      run = checked(game({ 3 => plays(1), 9 => [[:stop, :long]] }, beside: beside, every: 20), 60)

      assert_operator plays_logged(run), :>=, 2, "plays beside #{beside}"
      assert_includes run.audio.map(&:first), :stop_sample, "a stop beside #{beside}"
    end
  end

  def test_plays_and_stops_beside_a_tune_and_effects_play_as_the_interpreter_does
    asks = {
      2 => [[:play, :long], [:play, :short], [:play, :other, { volume: :half }]],
      5 => [[:stop, :short]],
      # A play before a stop of another recording stays, and one after it starts.
      7 => [[:play, :other], [:stop, :long], [:play, :short, { pitch: :G4 }]],
      9 => [[:stop, :other], [:stop, :other], [:play, :long], [:stop, :long], [:play, :long]],
      12 => [[:play, :short, { volume: :mute }], [:play, :long, { pitch: :E4 }]],
      20 => [[:stop, :long], [:stop, :short], [:stop, :other]]
    }

    run = checked(game(asks), 90)

    assert_operator plays_logged(run), :>=, 16
    assert_equal 0, run.sound_drops.dropped
  end

  # Six frames of the short recording, so its places come free and are taken again, one frame before
  # and one frame after.
  def test_a_place_is_free_from_the_frame_its_recording_runs_out
    asks = (2..16).to_h { |turn| [turn, plays(turn.even? ? 8 : 1, :short)] }

    run = checked(game(asks, every: 30), 80)

    assert_operator run.sound_drops.dropped, :positive?
  end

  def test_eight_plays_between_stops_are_sent_and_the_ninth_is_counted_a_drop
    eight = checked(game({ 3 => plays(8), 30 => [[:stop, :long]] }, every: 200), 40)
    assert_equal 0, eight.sound_drops.dropped
    assert_equal 9, turns_heard(eight), "eight plays and the stop"

    nine = checked(game({ 3 => plays(9), 30 => [[:stop, :long]] }, every: 200), 40)
    assert_equal 1, nine.sound_drops.dropped
    assert_equal 9, turns_heard(nine), "the ninth play needs no turn"

    # A stop lets eight more be sent, though it frees only its own recording's places.
    again = checked(game({ 3 => plays(8) + [[:stop, :short]] + plays(2) }, every: 200), 40)
    assert_equal 2, again.sound_drops.dropped
    assert_equal 11, turns_heard(again)
  end

  # The places full across passes: the sound unit is what finds none, and counts it.
  def test_a_play_that_finds_every_place_held_is_counted_a_drop
    run = checked(game({ 3 => plays(5), 6 => plays(5), 30 => [[:stop, :long]] }), 60)

    assert_operator run.sound_drops.dropped, :>=, 2
  end

  # A stop is sent again once a play has come between, of the same recording or of another.
  def test_the_same_stop_again_after_a_play_is_sent_again
    asks = { 3 => [[:play, :other]], 4 => [[:play, :long]],
             6 => [[:stop, :long], [:play, :other], [:stop, :long], [:play, :long], [:stop, :long]] }

    run = checked(game(asks, every: 200), 20)

    assert_equal 7, turns_heard(run), "four plays and three stops"
  end

  # The cartridge's count is read after the last pass compared, by when the next wake may have
  # dropped more. The count held to the interpreter's stops at the wake that pass ends on. Each of
  # these runs ends on the frame after a drop: the first with plays, the second with notes alone.
  def test_a_drop_after_the_last_pass_compared_is_not_counted
    assert_equal 0, checked(game({ 20 => plays(9) }, every: 200), 21).sound_drops.dropped
    assert_operator checked(recorded_parts_game(fx: 11), 32).sound_drops.dropped, :positive?
  end

  # A drop is counted by the sound unit where it finds no place, and by the console where it sends
  # no turn. A count one short of either fails.
  def test_a_drop_the_cartridge_did_not_count_disagrees
    one_short = Class.new(SNES::CheckedRun) do
      def lane_drops_now = super.then { |dropped, held| [[dropped - 1, 0].max, held] }
    end
    { "the sound unit's" => game({ 3 => plays(5), 6 => plays(5), 30 => [[:stop, :long]] }),
      "the console's" => game({ 3 => plays(9), 30 => [[:stop, :long]] }, every: 200) }.each do |counted_by, program|
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement, counted_by) { one_short.new.run(program, frames: 40) }

      assert_match(/lost to a full mixer/, error.message, counted_by)
    end
  end

  # One pass can send 32 plays and stops. A checked run stops where one past that is lost.
  def test_a_play_past_what_a_pass_can_send_stops_the_checked_run
    asks = [[3, Array.new(4) { [[:stop, :long], *plays(8, :short)] }.flatten(1)]]

    error = assert_raises(SNES::LoweringError) { checked(game(asks), 10) }
    assert_match(/lost/, error.message)
  end

  # A tick of the driver's falls a few samples from the blank about frame 477, so the wake hears
  # that pass's play one wake before the timeline puts it there, after it did the blank's work.
  def test_a_play_heard_at_a_tick_beside_a_blank_agrees
    checked(played_every_seventh_pass, 490)
  end

  # +plays+ plays of the long recording on pass 8, and a beep on the next, beside a tune.
  private def beep_after_plays(plays, rate: RATE)
    music = tune(rate < 60 ? 100 : 150)
    VBlank.game("RECORDINGS", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: rate
      long = sample(:long, pcm: [60, -60] * 4000, rate: 8000, note: :C4)
      songs_of = songs(:music, [music])
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        plays.times { long.play } if pass == 8
        beep 800 if pass == 9
      end
    end.program(console: :snes)
  end

  # A short recording beside a tune of four parts, played every seventh pass.
  private def played_every_seventh_pass
    music = tune(125)
    VBlank.game("RECORDINGS", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: RATE
      short = sample(:short, pcm: [60, -60] * 40, rate: 8000, note: :C4)
      songs_of = songs(:music, [music])
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        short.play if pass % 7 == 0
      end
    end.program(console: :snes)
  end

  # The sound unit does its work on the places the plays hold between taking a beep's turn and
  # writing it, which is more than the writes are otherwise given.
  def test_a_beep_after_a_pass_of_eight_plays_is_written_while_the_places_are_worked_on
    checked(beep_after_plays(8), 16)
  end

  def test_a_beep_written_later_than_the_work_on_the_places_allows_disagrees
    program = beep_after_plays(8)
    work = SNES::EffectWakeCost.from_program(program).blank_work_samples * SNES::SoundStamps::CLOCKS_A_SAMPLE
    allowed = SNES::OwnSoundWrites::WRITTEN_WITHIN_CLOCKS + work
    late = Class.new(SNES::CheckedRun) do
      define_method(:sound_unit_writes) do
        turns = (1..stamps.blanks_seen).flat_map { own_sound_turns(it) }
        written = super().map do |write|
          turn = turns.find { write.clocks.between?(it.seen, it.seen + allowed) }
          turn ? write.with(clocks: turn.seen + allowed + 1) : write
        end
        written.sort_by.with_index { |write, at| [write.clocks, at] }
      end
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { late.new.run(program, frames: 16) }

    assert_match(/the sound unit did not write/, error.message)
  end

  # At 40 wakes a second the play of the pass before has not been heard as the beep's pass ends.
  def test_a_beep_after_a_play_no_wake_has_heard_agrees
    checked(beep_after_plays(1, rate: 40), 16)
  end

  # At 40 wakes a second a wake can hear two passes.
  def test_a_driver_slower_than_the_picture_hears_two_passes_at_one_wake
    asks = (2..30).to_h do |turn|
      [turn, turn.even? ? [[:play, :short], [:stop, :long], [:play, :long]] : [[:play, :other], [:stop, :short]]]
    end

    checked(game(asks, rate: 40), 90)
  end
end
