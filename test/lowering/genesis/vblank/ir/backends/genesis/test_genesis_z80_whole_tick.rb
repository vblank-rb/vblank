# frozen_string_literal: true

require "test_helper"

# A song whose tempo equals the wake rate gains a whole tick a wake, 65536 in the 65536ths the
# tempo count adds (IR::Tunes.count_step). The song table keeps a step in 16 bits, so the
# whole tick is written as 0 (Z80SongTable::WHOLE_TICK_STEP) and the player makes every wake a tick
# where it reads that. A step the field cannot hold stops the build in plain words.
#
# The play test passes on this base with or without the check: count_step still caps the step at
# 65,535 here, so the song never has a whole tick step and the check is never reached. Once
# count_step gives the whole tick (65,536 for a tempo equal to the wake rate) the interpreter ticks
# every wake, and the test fails unless the player does too. The program tests at the end of the
# file are red without the check on any base: they build the player for a plan with the step.
class TestGenesisZ80WholeTick < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Table = Genesis::Z80SongTable
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  # A table whose tempo stretches are the given [tick, step] pairs, whatever the song's tempo.
  class TableWithSteps < Genesis::Z80SongTable
    def initialize(program, steps)
      @steps = steps
      super(program)
    end

    private def tempo_stretches(_song) = @steps
  end

  WAKES = 100

  # A note on each of eight ticks, at 250 ticks a second (tempo 250, 24 ticks a beat) on 100 wakes
  # a second.
  private def program_of_a_note_every_tick(wakes: WAKES, tempo: 250)
    notes = (0...8).map { |at| Score::Note.new(at: at, key: at.even? ? :C4 : :E4, length: 1) }
    score = Score.new(tempo: tempo, ticks_per_beat: 24, length: 8, parts: [Score::Part.new(notes: notes)])
    game = VBlank.game("Z80 WHOLE TICK", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, [score]
      count = 0
      game_loop do
        music.play 0 if count == 1
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def u16(bytes, at) = bytes[at] | (bytes[at + 1] << 8)

  # The tempo stretches of the table's first song, read back: [tick, step] each.
  private def stretches_with_steps(steps)
    program = program_of_a_note_every_tick
    bytes = TableWithSteps.new(program, steps).data { 1 }
    at = u16(bytes, u16(bytes, Table::SONGS_PLACE_AT))
    parts = bytes[at + Table::SONG_PARTS_AT]
    first = at + Table::SONG_HEAD_BYTES + (Table::PART_BYTES * parts)
    Array.new(bytes[at + Table::SONG_STRETCHES_AT]) { |number| [u16(bytes, first + (Table::STRETCH_BYTES * number)), u16(bytes, first + (Table::STRETCH_BYTES * number) + 2)] }
  end

  def test_a_step_of_a_whole_tick_is_kept_as_nought
    assert_equal [[0, 0], [4, 12_345]], stretches_with_steps([[0, 65_536], [4, 12_345]])
  end

  def test_a_step_that_fits_is_kept_as_it_is
    assert_equal [[0, 1], [4, 65_535]], stretches_with_steps([[0, 1], [4, 65_535]])
  end

  def test_a_step_of_more_than_a_tick_stops_the_build
    error = assert_raises(Genesis::Lowering::NotMadeYet) { stretches_with_steps([[0, 131_072]]) }
    assert_match(/tempo/, error.message)
  end

  def test_a_tempo_that_is_too_slow_says_so_and_names_the_song_and_the_slowest_tempo
    error = assert_raises(Genesis::Z80SongTable::FieldTooBig) { stretches_with_steps([[0, 0]]) }

    assert_includes error.message, "music.0"
    assert_match(/too slow/, error.message)
    assert_includes error.message, "#{(Rational(WAKES) / 65_536).to_f.round(4)} ticks a second"
  end

  # A song or an effect of one note with +length+ ticks.
  private def long_score(length)
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 1)])])
  end

  # A song whose one part has a note on each of +ticks+ ticks: a table of about 8 bytes a tick.
  private def dense_score(ticks)
    notes = (0...ticks).map { |at| Score::Note.new(at: at, key: at.even? ? :C4 : :E4, length: 1) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: ticks, plays_once: true, parts: [Score::Part.new(notes: notes)])
  end

  private def table_of(scores: [], sounds: nil)
    game = VBlank.game("Z80 TOO BIG", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, scores unless scores.empty?
      sfx = sound_effects :sfx, sounds if sounds
      game_loop do
        tunes.play 0 if tunes
        sfx.play sounds.keys.first if sounds
        wait_vblank
      end
    end
    Table.new(game.program(console: :genesis)).data { 1 }
  end

  def test_a_song_that_is_too_long_says_so_and_names_the_song
    error = assert_raises(Genesis::Z80SongTable::FieldTooBig) { table_of(scores: [long_score(70_000)]) }

    assert_includes error.message, 'The song "music.0" is too long'
    assert_includes error.message, "70000 ticks"
  end

  def test_a_sound_effect_that_is_too_long_says_so_and_names_the_effect
    error = assert_raises(Genesis::Z80SongTable::FieldTooBig) { table_of(sounds: { chime: long_score(70_000) }) }

    assert_includes error.message, 'The sound effect "sfx.chime" is too long'
  end

  def test_songs_that_are_together_too_big_for_the_table_name_the_song_that_did_not_fit
    error = assert_raises(Genesis::Z80SongTable::FieldTooBig) { table_of(scores: [dense_score(3_500), dense_score(3_500), dense_score(3_500)]) }

    assert_includes error.message, 'The song "music.2" does not fit in the sound processor\'s table'
    assert_match(/together too big/, error.message)
  end

  # Each of the eight notes sounds on its own wake, as the interpreter has it.
  def test_a_song_at_the_wake_rate_plays_a_note_on_every_wake
    program = program_of_a_note_every_tick
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: 30) }
  end

  # The song's tempo count in the Z80's program: a game with no step of a whole tick builds the
  # player it always did, without the check, and one with the step has it. The play test above
  # needs IR::Tunes.count_step to give the whole tick, which it does only where the interpreter
  # does too, so these two read the program built for each plan.
  private def program_for_steps(steps)
    plan = Genesis::Runtime::Wakes.plan_of(program_of_a_note_every_tick)
    plan = plan.with(song_steps: [steps])
    Driver.with_clock_driver_built(plays_songs: true) { Driver.program(plan) }
  end

  # The check is in the player of a game with a whole tick step and no other: the programs built
  # for two plans whose steps are not whole are the same bytes.
  def test_a_game_with_no_whole_tick_step_has_no_check_in_its_count
    one = program_for_steps([[0, 65_535]])
    another = program_for_steps([[0, 30_000], [4, 1]])

    assert_equal one.code, another.code
  end

  def test_a_game_with_a_whole_tick_step_has_the_check_in_its_count
    plain = program_for_steps([[0, 65_535]])
    built = program_for_steps([[0, 65_536]])
    # The jump is a JR: 12 T-states taken and 7 not, where the conditional return it follows
    # was 11 and 5. So a wake that carries pays 7 more, and one that makes no tick 15 more.

    assert_equal 4, built.code.size - plain.code.size
  end
end
