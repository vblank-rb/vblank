# frozen_string_literal: true

require "test_helper"

# A song with `exact_loop: true` (IR::Tunes.exact_loop) played by the Z80 (Runtime::ClockPlayer).
#
# A game on a sound driver's timer lays every Score out a tick a frame (Audio::Score#one_tick_a_frame,
# Builder::Music#score_laid_out), so a loop is always a whole number of the song's own ticks and
# `exact_loop: true` has no fraction to keep: the interpreter plays it as an ordinary loop, and so
# does the Z80. The loop whose length is a fraction of a tick is reachable only by hand-built IR
# (a song node with a fractional `loop_length`), and the Z80 table refuses it by name
# (Z80SongTable#refuse_not_made_yet!). These tests hold both halves: the DSL's score plays as the
# interpreter does across several times round, and the hand-built loop is refused.
class TestGenesisZ80SongExactLoops < Minitest::Test
  include VBlank::IR::Build

  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  WAKES = 50
  FRAMES = 240

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # Seven ticks at 90 beats a minute and 24 ticks a beat: 5/3 of a frame a tick on a plain game, so
  # the loop is 35/3 frames long there, which is what `exact_loop: true` keeps.
  private def exact_score(from: 2, exact: true)
    Score.new(tempo: 90, ticks_per_beat: 24, length: 7, loop_from: from, exact_loop: exact,
              parts: [Score::Part.new(notes: [note(0, :C4, 2), note(3, :E4, 1, volume: 8), note(5, :G4, 2)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(4, :A5, 1, volume: 9)])])
  end

  private def program_of(score)
    game = VBlank.game("Z80 EXACT LOOP", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def played(program, frames: FRAMES)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
    [z80, Reference.new.run(program, frames: frames).audio]
  end

  private def first_difference(one, other)
    [one.size, other.size].min.times.find { |number| one[number] != other[number] }
  end

  def test_a_timer_game_lays_the_loop_out_in_whole_ticks
    song = VBlank::IR::Tunes.declared_songs(program_of(exact_score)).first

    assert song.laid_in_ticks
    assert_nil VBlank::IR::Tunes.exact_loop(song), "a loop in whole ticks has no fraction to keep"
  end

  def test_the_z80_logs_an_exact_loop_score_as_the_interpreter_does
    z80, interpreter = played(program_of(exact_score))
    at = first_difference(z80, interpreter)

    assert_operator z80.count { |entry| entry.first == :note }, :>=, 20, "several times round"
    assert_nil at, -> { "the Z80's entry #{at} is #{z80[at].inspect}, the interpreter's is #{interpreter[at].inspect}" }
  end

  def test_the_checked_run_holds_an_exact_loop_score_to_the_interpreter
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(exact_score), frames: 400) }

    assert_operator run.audio.size, :>=, 100
  end

  # The check can fail: a loop point one tick on is another song.
  def test_a_loop_point_one_tick_out_is_not_the_interpreters_song
    z80, = played(program_of(exact_score))
    _, wrong = played(program_of(exact_score(from: 3)))

    refute_nil first_difference(z80, wrong)
  end

  # A song node with a loop that is a fraction of a tick long is the one the player does not make.
  def test_a_hand_built_loop_with_a_fraction_of_a_tick_is_refused_by_name
    tune = song(:tune, total_frames: 8, events: [[0, 440], [3, 880]], loop_start: 0r, loop_length: Rational(15, 2),
                       laid_in_ticks: true, tick_rate: 60, tick_rates: [[0, 60]], interrupt_rate: WAKES)
    hand_built = program(tune, play_song(:tune), halt)
    hand_built.console = :genesis
    table = Genesis::Z80SongTable.new(hand_built)
    error = assert_raises(Genesis::Lowering::NotMadeYet) { table.data }

    assert_match(/exact_loop/, error.message)
  end
end
