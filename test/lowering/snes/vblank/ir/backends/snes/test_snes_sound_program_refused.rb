# frozen_string_literal: true

require "test_helper"

# A Super Nintendo game that names a sound driver on a timer, and whose sound the sound program cannot play
# (Lowering::Sound.sound_program?), is refused when the cartridge is built. The console's own player cannot
# follow a timer, so building the game on it would play other beats than the interpreter does.
class TestSNESSoundProgramRefused < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  private def chime(tempo: 125, length: 2)
    Score.new(tempo: tempo, length: length, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5)])])
  end

  # A game on a driver at +rate+ wakes a second that plays one effect, and where +recorded+ a song of a recorded part.
  private def game(rate: 100, recorded: false, effects: { chime: chime }, tune: nil)
    VBlank.game("REFUSED", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: rate if rate
      fx = sound_effects :sfx, effects
      music = songs :music, [tune] if tune
      if recorded
        instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
        song(:tune) do
          tempo 450
          voice(:bells, plays: :pluck) { note :C4, :half }
        end
      end
      game_loop do
        play_song :tune if recorded
        fx.play :chime
        music.play 0 if tune
        wait_vblank
      end
    end.program(console: :snes)
  end

  def test_a_recorded_song_on_a_timer_driver_is_not_refused_for_being_recorded
    runtime = SNES.new.build(game(recorded: true)).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
  end

  # The sound program walks one tick a wake, and the count it adds them up in holds less than one.
  # A tempo of 240 is 96 ticks a second.
  def test_a_tempo_faster_than_the_wakes_is_refused_saying_what_to_change
    program = game(rate: Rational(8000, 133), tune: chime(tempo: 240, length: 8))

    error = assert_raises(VBlank::IR::Backends::SNES::LoweringError) { SNES.new.build(program) }
    assert_match(/96 ticks a second/, error.message)
    assert_match(%r{8000 / 83r}, error.message)
  end

  def test_more_different_beeps_than_the_sound_program_can_name_are_refused
    program = VBlank.game("MANY", consoles: %i[snes]) do
      sound_driver interrupts_per_second: 100
      fx = sound_effects :sfx, { chime: Score.new(tempo: 125, length: 2, plays_once: true, parts: [Score::Part.new(notes: [])]) }
      129.times { |n| func(:"beep_#{n}") { beep 100 + n } }
      game_loop { fx.play :chime }
    end.program(console: :snes)

    error = assert_raises(SNES::LoweringError) { SNES.new.build(program) }
    assert_match(/129 different beeps, noises and waves/, error.message)
  end

  # A `song` block moves a tick a sixtieth of a second, so wakes slower than that fall behind it.
  def test_a_song_block_on_wakes_slower_than_its_ticks_is_refused
    program = game(rate: 50, recorded: true)

    error = assert_raises(VBlank::IR::Backends::SNES::LoweringError) { SNES.new.build(program) }
    assert_match(/60 ticks a second/, error.message)
  end

  # The advice builds when followed: the timer it names, and each second number it allows.
  def test_the_timer_the_refusal_names_builds_the_game
    tune = chime(tempo: 240, length: 8)
    [83, 82, 17].each do |counts|
      assert SNES.new.build(game(rate: Rational(8000, counts), tune: tune)), counts.to_s
    end
    assert_match(%r{Any 8000 / Nr with N from 17 to 83 also works}, refusal(game(rate: Rational(8000, 133), tune: tune)))
  end

  # A `song` block has 60 ticks a second at any tempo, so only the timer can mend it.
  def test_a_song_block_is_told_to_change_the_timer_and_not_the_tempo
    said = refusal(game(rate: 50, recorded: true))

    refute_match(/lower the tempo/i, said)
    assert_match(/A `song` block always has 60 ticks a second/, said)
    assert_match(%r{8000 / 133r}, said)
    assert SNES.new.build(game(rate: Rational(8000, 133), recorded: true))
  end

  # No count of the timer makes more than 8000 wakes a second.
  def test_more_ticks_than_any_timer_wakes_is_told_to_lower_the_tempo
    said = refusal(game(rate: Rational(8000, 133), tune: chime(tempo: 30_000, length: 8)))

    assert_match(/Lower the tempo/, said)
    refute_match(/Rational/, said)
  end

  private def refusal(program) = assert_raises(VBlank::IR::Backends::SNES::LoweringError) { SNES.new.build(program) }.message

  # Late is all a dear wake is (test_snes_slow_sound_wakes.rb): a warning, not a refusal.
  def test_a_wake_too_dear_for_its_tick_builds_with_a_warning
    backend = SNES.new
    runtime = backend.build(game(rate: Rational(8000, 8))).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    assert_equal [:snes_slow_sound_wake], backend.findings.map(&:check)
  end

  # With no driver the game is not refused: the sound program plays its recorded song on the blank's beat.
  def test_a_game_that_names_no_driver_is_not_refused
    runtime = SNES.new.build(game(rate: nil, recorded: true)).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
  end
end
