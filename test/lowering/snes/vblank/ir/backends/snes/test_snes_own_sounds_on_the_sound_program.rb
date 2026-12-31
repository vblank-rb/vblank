# frozen_string_literal: true

require "test_helper"
require "slow_pass_games"
require "stringio"
require "tmpdir"

# The game's own `beep`, `noise`, `wave` and `stop_wave` on a sound driver's timer, on the Super
# Nintendo's sound program (SNES::Runtime::SoundProgram). The interpreter makes each one at the
# blank that ends the pass that asked for it, after the wakes before that blank and before the wakes
# after it (Reference::SoundProgram#play_own_sound_before), and a sound effect's or song's next note
# on the voice writes over it. The checked run holds the cartridge's sound log and the sound unit's
# registers to that after every pass.
class TestSNESOwnSoundsOnTheSoundProgram < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  RATE = 100 # the driver's wakes a second, twice the effects' ticks at tempo 125

  # Notes on both squares, the wave and the noise, so every voice a game's sound takes has a part
  # that takes it back.
  private def tune
    every = ->(key, plays) { Part.new(plays: plays, notes: (0...6).map { |n| Note.new(at: n * 8, key: key, length: 6) }) }
    Score.new(tempo: 125, length: 48, parts: [every.(:C4, nil), every.(:E4, nil), every.(:C3, :wave), every.(:C4, :noise)])
  end

  private def chime(plays)
    notes = (0...4).map { |n| Note.new(at: n * 4, key: :A5, length: 3) }
    Score.new(tempo: 125, length: 16, plays_once: true, priority: 1, parts: [Part.new(plays: plays, notes: notes)])
  end

  # Every own sound, on passes of its own and two or more on one pass, beside a tune and two
  # effects. With +work+ each sounding pass counts that high first, so it takes more than a frame.
  private def game(work: 0)
    music = tune
    effects = { wave: chime(:wave), square: Score.new(tempo: 125, length: 16, plays_once: true,
                                                      parts: [Part.new(notes: []), Part.new(notes: [Note.new(at: 0, key: :G5, length: 12)])]) }
    VBlank.game("OWN SOUNDS", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: RATE
      define_sound :ping, frequency: 1500, duty: :quarter, decay: :slow, volume: 12
      songs_of = songs :music, [music]
      sfx = sound_effects :sfx, effects
      pass = 0
      busy = 0
      game_loop do
        pass += 1
        songs_of.play 0
        case pass % 24
        when 2 then sfx.play :square
        when 3 then beep :ping
        when 7 then noise :hit
        when 9 then wave :triangle, :A4
        when 12 then sfx.play :wave
        when 14 then stop_wave
        when 17
          repeat(work) { busy += 1 } if work.positive?
          beep 800
          noise :snare
          wave :square, :C5
          beep 400
        when 20
          sfx.play :square
          beep :ping
        end
      end
    end.program(console: :snes)
  end

  def test_the_games_own_sounds_beside_effects_and_a_tune_play_as_the_interpreter_does
    program = game
    assert SNES.new.build(game).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 80) # raises where the two part

    kinds = run.audio.map(&:first)
    assert_includes kinds, :beep
    assert_includes kinds, :noise
    assert_includes kinds, :wave
    assert_includes kinds, :stop_wave
  end

  def test_the_games_own_sounds_on_a_pass_of_several_frames_wait_for_its_end
    program = game(work: SlowPassGames.pass_turns(:snes, 2))

    run = SNES::CheckedRun.new.run(program, frames: 90)

    assert_operator (1..20).map { |pass| run.frames_took(pass) }.max, :>=, 2, "a pass of several frames"
  end

  # The run ends part way through a pass, whose own sounds the interpreter still plays, after every
  # wake it played. Wherever in the game that falls, the two logs end alike.
  def test_a_run_ending_after_any_pass_plays_as_the_interpreter_does
    program = game

    (70..92).each { |frames| SNES::CheckedRun.new.run(program, frames: frames) }
  end

  def test_a_pass_that_makes_a_sound_of_its_own_and_halts_plays_as_the_interpreter_does
    (9..12).each do |last|
      program = halting_after_a_beep(last).program(console: :snes)

      run = SNES::CheckedRun.new.run(program, frames: 40)

      assert_equal 1, run.audio.count { |entry| entry.first == :beep }, "halting in pass #{last}"
    end
  end

  private def halting_after_a_beep(last)
    music = tune
    VBlank.game("OWN HALT", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      songs_of = songs :music, [music]
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        if pass == last
          beep 800
          halt
        end
      end
    end
  end

  # A driver that keeps the last request weighs one effect's ask against the next at its wake, so
  # its asks are not made ahead as the game asks them, while the game's own sounds still are.
  def test_the_games_own_sounds_on_a_driver_that_keeps_the_last_request_play_as_the_interpreter_does
    effects = { lo: chime(nil), wave: chime(:wave) }
    program = VBlank.game("OWN LAST ASK", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE, keeps_last_request: true
      sfx = sound_effects :sfx, effects
      pass = 0
      game_loop do
        pass += 1
        sfx.play :lo if pass % 20 == 14
        sfx.play :wave if pass % 20 == 15
        beep 800 if pass % 5 == 1
        noise :hit if pass % 5 == 1
        wave :square, :C5 if pass % 5 == 2
      end
    end.program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 60)

    assert_equal 6, run.audio.count { |entry| entry.first == :sound_effect }, "every effect asked was logged"
  end

  # A part that plays a recording has the sound program key its notes, so the writes to KON are
  # counted wake by wake, and the game's own sounds are keyed between them.
  def test_own_sounds_beside_a_recorded_part_play_as_the_interpreter_does
    [100, 125].each do |wakes|
      [false, true].each { |two| SNES::CheckedRun.new.run(beside_a_recorded_part(wakes, two: two), frames: 63) }
    end
  end

  private def beside_a_recorded_part(wakes, two:)
    VBlank.game("RECORDED PART", consoles: %i[snes]) do
      sound_driver interrupts_per_second: wakes
      instrument :tone, pcm: [60, -60] * 8000, rate: 16_000, note: :C4
      song :tune do
        tempo 150
        voice(:melody, plays: :tone) { volume 15; note :C4, :eighth; note :E4, :eighth }
        voice(:lead) { note :C5, :eighth; note :E5, :eighth }
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune
        beep 800 if pass % 11 == 5
        if two && pass % 11 == 8
          beep 600
          noise :hit
        end
      end
    end.program(console: :snes)
  end

  # The same as on the console's own player (test_snes_songs.rb): a note's fade and the speaker it
  # plays from are its own.
  def test_on_a_timer_the_games_noise_and_wave_take_neither_a_songs_fade_nor_its_side
    [{ decay: :slow }, { pan: :left }].each do |named|
      run = SNES::CheckedRun.new.run(sounding_after_a_note(**named).program(console: :snes), frames: 20) # raises where the two part

      assert_equal 1, run.audio.count { |entry| entry.first == :noise }, "the noise was asked for"
    end
  end

  # A square note with +named+ held, then on passes after it a noise and a wave of the game's own.
  private def sounding_after_a_note(**named)
    note = Note.new(at: 0, key: :C4, length: 8, **named)
    music = Score.new(tempo: 125, length: 32, parts: [Part.new(notes: [note])])
    VBlank.game("OWN AFTER", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      songs_of = songs :music, [music]
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        noise :hit if pass == 4
        wave :triangle, :A4 if pass == 6
      end
    end
  end

  # A tune's wave note writes its voice just as the game's own wave at its pitch does, so its
  # writes are not the game's sound made again.
  def test_a_tunes_note_that_writes_as_the_games_wave_does_is_not_that_wave_made_again
    run = SNES::CheckedRun.new.run(a_tune_and_the_same_wave.program(console: :snes), frames: 30) # raises where the two part

    assert_operator run.audio.count { |entry| entry.first == :wave }, :>, 1, "the tune's notes and the game's wave"
  end

  private def a_tune_and_the_same_wave
    notes = (0...4).map { |at| Note.new(at: at * 4, key: :A4, length: 4, volume: 15) }
    music = Score.new(tempo: 125, length: 16, parts: [Part.new(plays: :wave, notes: notes)])
    VBlank.game("OWN SAME", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      songs_of = songs :music, [music]
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        wave :triangle, :A4 if pass == 9
      end
    end
  end

  # A beep on the pass before the halting one and another on the halting pass: at the look made as
  # the game halts only the second is unmade, so the first is still held to the registers.
  def test_a_beep_on_the_pass_before_a_halting_pass_and_one_on_it_agree
    (21..24).each do |halting|
      SNES::CheckedRun.new.run(beeping_up_to_a_halt(halting).program(console: :snes), frames: 60) # raises where the two part
    end
  end

  private def beeping_up_to_a_halt(halting)
    VBlank.game("OWN HALT TWO", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      music = Score.new(tempo: 125, length: 48, parts: [Part.new(notes: [])])
      songs_of = songs :music, [music]
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0 if pass > 1000
        beep 220 if pass == 4
        beep 880 if pass == halting - 1
        beep 440 if pass == halting
        halt if pass == halting
      end
    end
  end

  # ### Right games, wherever they end
  #
  # A check that reads the sound unit's writes has to agree with every game the sound program plays
  # right. These are each sound of the game's own on two passes running, beside a tune and a sound
  # effect, at the slowest wake that plays them (two passes' blanks can fall between two wakes) and
  # a fast one, ending by `halt` and by the run's end on passes one after another.
  def test_each_own_sound_agrees_wherever_the_game_ends
    [50, 125].each do |rate|
      [20, 21, 25, 26].each do |last|
        [true, false].each do |halts|
          game = every_own_sound(rate, halt_on: (last if halts))

          SNES::CheckedRun.new.run(game.program(console: :snes), frames: halts ? 60 : last) # raises where the two part
        end
      end
    end
  end

  private def every_own_sound(rate, halt_on:)
    notes = [Note.new(at: 0, key: :C4, length: 6), Note.new(at: 6, key: :E4, length: 6)]
    music = Score.new(tempo: 125, length: 12, parts: [Part.new(notes: notes)])
    chime = Score.new(tempo: 125, length: 4, plays_once: true, parts: [Part.new(notes: [Note.new(at: 0, key: :C5, length: 4)])])
    VBlank.game("OWN SWEEP", consoles: %i[snes]) do
      sound_driver interrupts_per_second: rate
      songs_of = songs :music, [music]
      sfx = sound_effects :sfx, { chime: chime }
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        sfx.play :chime if pass % 11 == 3
        beep 880 if pass % 5 == 0 || pass % 5 == 1
        noise :hit if pass % 7 == 0 || pass % 7 == 6
        wave :triangle, :A4 if pass % 9 == 0 || pass % 9 == 1
        stop_wave if pass % 9 == 4
        halt if pass == halt_on
      end
    end
  end

  # A `wave` has the most to write and keys its voice on, so the sound unit is the longest at it
  # without a look at its timer, and a tick that fell meanwhile had its wake start late.
  def test_a_wake_is_in_time_where_a_tick_falls_as_a_wave_is_made
    (39..40).each do |last|
      SNES::CheckedRun.new.run(waves_beside_an_effect(last).program(console: :snes), frames: 60) # raises where a wake is late
    end
  end

  private def waves_beside_an_effect(last)
    notes = [Note.new(at: 0, key: :C5, length: 4), Note.new(at: 4, key: :G5, length: 4)]
    chime = Score.new(tempo: 125, length: 8, plays_once: true, parts: [Part.new(notes: notes)])
    VBlank.game("OWN LATE", consoles: %i[snes]) do
      sound_driver interrupts_per_second: 200
      sfx = sound_effects :sfx, { chime: chime }
      pass = 0
      game_loop do
        pass += 1
        sfx.play :chime if pass % 11 == 3
        wave :triangle, :A4 if pass == 4 || pass == last - 1 || pass == last
        halt if pass == last
      end
    end
  end

  # Where a tick falls just after a blank, the sound unit can hear the pass's requests at that wake
  # or the next, and the check moves the interpreter's hearing to match (RequestStampMoves). The
  # game's own sound of that pass is logged by the console all the same.
  def test_a_sound_of_its_own_beside_an_effect_heard_a_wake_late_agrees
    SNES::CheckedRun.new.run(a_wave_beside_an_effect_near_a_blank.program(console: :snes), frames: 8) # raises where the two part
  end

  def test_an_effect_moved_to_a_later_wake_leaves_the_games_own_sound_on_its_blank
    program = a_wave_beside_an_effect_near_a_blank.program(console: :snes)
    frame_length = nil
    logged = lambda do |moves|
      interpreter = VBlank::IR::Backends::Reference.new
      counts = []
      interpreter.each_vblank { counts << interpreter.audio.size }
      interpreter.move_request_stamps(moves).run(program, frames: 8)
      frame_length = interpreter.sound_timeline.blank(1)
      counts
    end
    unmoved = logged.({})

    moved = logged.({ 4 => (4 * frame_length) + 170 })

    assert_equal unmoved[3], moved[3], "the log as frame 4 ends"
  end

  # A timer whose wakes drift slowly across the blanks: 8000 counts a second, 133 to a wake.
  private def a_wave_beside_an_effect_near_a_blank
    notes = (0...2).map { |n| Note.new(at: n * 2, key: :C4, length: 2) }
    music = Score.new(tempo: 150, length: 24, parts: [Part.new(notes: notes)])
    chimed = (0...4).map { |n| Note.new(at: n * 2, key: :C5, length: 2) }
    chime = Score.new(tempo: 150, length: 8, plays_once: true, parts: [Part.new(notes: chimed)])
    VBlank.game("OWN MOVED", consoles: %i[snes]) do
      sound_driver interrupts_per_second: Rational(8000, 133)
      songs_of = songs :music, [music]
      sfx = sound_effects :sfx, { chime: chime }
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        if pass == 3
          sfx.play :chime
          wave :triangle, :A4
        end
      end
    end
  end

  # ### A sound of the game's own made wrong
  #
  # Each of these stands in a cartridge whose sound unit does one thing wrong with the writes of a
  # sound of its own, in the pass the game halts in and in one past the last frame asked for, which
  # no wait ends and no registers are read after.

  def test_a_sound_of_its_own_never_written_disagrees
    assert_own_sound_disagrees(/did not write \$78 to \$10/) { nil }
  end

  def test_a_sound_of_its_own_at_the_wrong_pitch_disagrees
    assert_own_sound_disagrees(/did not write \$CD to \$12/) { |write| write.register == 0x12 ? write.with(value: write.value ^ 1) : write }
  end

  def test_a_sound_of_its_own_on_the_wrong_voice_disagrees
    assert_own_sound_disagrees(/did not key on the voices \$02/) do |write|
      write.register == SNES::DSPWrites::KEY_ON ? write.with(value: write.value << 1) : write
    end
  end

  def test_a_sound_of_its_own_never_keyed_on_disagrees
    assert_own_sound_disagrees(/did not key on the voices \$02/) { |write| write unless write.register == SNES::DSPWrites::KEY_ON }
  end

  def test_a_sound_of_its_own_keyed_on_twice_disagrees
    assert_own_sound_disagrees(/a second time/) { |write| write.register == SNES::DSPWrites::KEY_ON ? [write, write] : write }
  end

  # A sound program that sounds each sound of the game's own twice: the whole of it made again a
  # few samples after its key-on, its voice keyed on again as the next wake ends, or a voice
  # nothing asked for (the wave's) keyed on as that wake ends. It is the one the test asks for in
  # Thread.current[:snes_sounds_twice], since every test builds its own.
  module SoundsTwice
    # Turns of an empty loop, several samples past the two the program waits after a key-on.
    WAIT_TURNS = 40

    def emit_own_sounds(spc, ports, own_sounds, steps:)
      super
      return unless SoundsTwice.at_a_wake_end?

      spc.instance_eval do
        label "again_keys_on"
        mov :a, abs("again_keys")
        beq "again_keys_done"
        mov direct(SNES::Runtime::Sound::DSP_ADDRESS), imm(SNES::DSPWrites::KEY_ON)
        mov direct(SNES::Runtime::Sound::DSP_DATA), :a
        mov :a, imm(0)
        mov abs("again_keys"), :a
        label "again_keys_done"
        ret
        label "again_keys"
        data_bytes([0])
      end
    end

    def emit_own_sound_keys_kept(spc, sound)
      super
      keys = SNES::DSPWrites.keyed_and_let_go(sound.writes).first
      return if keys.zero?

      case Thread.current[:snes_sounds_twice]
      when :samples_later
        emit_sound_again(spc, sound)
        super # kept again, so keyed on again at the pass's last turn
      when :a_wake_later, :a_stray_voice
        keys = 1 << SNES::DSPWrites::WAVE_VOICE if Thread.current[:snes_sounds_twice] == :a_stray_voice
        spc.instance_eval do
          mov :a, imm(keys)
          mov abs("again_keys"), :a
        end
      end
    end

    def emit_wake_end(spc, timer: nil)
      spc.call("again_keys_on") if SoundsTwice.at_a_wake_end?
      super
    end

    def self.at_a_wake_end? = %i[a_wake_later a_stray_voice].include?(Thread.current[:snes_sounds_twice])

    private

    def emit_sound_again(spc, sound)
      waiting = "again_waiting_#{sound.object_id}"
      spc.instance_eval do
        call "own_sound_keys"
        mov :y, imm(WAIT_TURNS)
        label waiting
        dbnz :y, waiting
      end
      sound.writes.reject { |write| write.first == SNES::DSPWrites::KEY_ON }.each { |write| emit_own_sound_write(spc, write) }
    end
  end
  SNES::Runtime::SoundProgram.singleton_class.prepend(SoundsTwice)

  def test_a_sound_of_its_own_made_again_a_few_samples_later_disagrees
    assert_sounding_twice_disagrees(:samples_later)
  end

  def test_a_sound_of_its_own_keyed_on_again_a_wake_later_disagrees
    assert_sounding_twice_disagrees(:a_wake_later)
  end

  # A game whose tune is one square part plays no recording, so the voices it never sounds are no
  # recording's either.
  def test_a_voice_the_game_never_sounds_keyed_on_disagrees
    assert_sounding_twice_disagrees(:a_stray_voice, [a_square_part_and_a_beep_then_halt], voice: 2)
  end

  # The log holds both of a pass's beeps, and the sound unit keys their voice once.
  def test_the_voice_of_two_sounds_in_one_pass_keyed_on_twice_disagrees
    assert_sounding_twice_disagrees(:samples_later, [two_beeps_in_a_pass, two_beeps_in_a_pass(halting: true)])
  end

  # In a pass the game goes on from, and in the one it halts in.
  private def assert_sounding_twice_disagrees(again, games = [beeping_past_the_last_frame(11), halting_after_a_beep(11)], voice: 1)
    Thread.current[:snes_sounds_twice] = again

    games.each do |game|
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        SNES::CheckedRun.new.run(game.program(console: :snes), frames: 40)
      end

      assert_match(/keyed on voice #{voice} more times over the run \(\d+\) than the log calls for \(\d+\)/, error.message)
    end
  ensure
    Thread.current[:snes_sounds_twice] = nil
  end

  private def a_square_part_and_a_beep_then_halt
    music = Score.new(tempo: 125, length: 48, parts: [Part.new(notes: [Note.new(at: 0, key: :C4, length: 6)])])
    VBlank.game("OWN STRAY", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      songs_of = songs :music, [music]
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        if pass == 11
          beep 800
          halt
        end
      end
    end
  end

  private def two_beeps_in_a_pass(halting: false)
    VBlank.game("OWN PAIR", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      music = Score.new(tempo: 125, length: 48, parts: [Part.new(notes: [])])
      songs_of = songs :music, [music]
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        if pass == 11
          beep 600
          beep 800
          halt if halting
        end
      end
    end
  end

  def test_a_sound_of_its_own_keyed_off_just_after_its_key_on_disagrees
    assert_own_sound_disagrees(/straight after keying on/) do |write|
      next write unless write.register == SNES::DSPWrites::KEY_ON

      [write, write.with(register: SNES::DSPWrites::KEY_OFF, clocks: write.clocks + 20)]
    end
  end

  def test_a_sound_of_its_own_turned_to_nought_just_after_its_key_on_disagrees
    assert_own_sound_disagrees(/straight after keying on/) do |write|
      next write unless write.register == SNES::DSPWrites::KEY_ON

      [write, write.with(register: 0x10, value: 0, clocks: write.clocks + 20)]
    end
  end

  # A write among a sound's own, before its key-on, that none of its writes is.
  def test_a_sound_of_its_own_turned_to_nought_before_its_key_on_disagrees
    assert_own_sound_disagrees(/did not key on the voices \$02/) do |write|
      next write unless write.register == SNES::DSPWrites::KEY_ON

      [write.with(register: 0x10, value: 0, clocks: write.clocks - 1), write]
    end
  end

  # As made by a wake's end rather than as its turn is taken.
  def test_a_sound_of_its_own_written_a_wake_late_disagrees
    assert_own_sound_disagrees(/did not write \$78 to \$10/) { |write| write.with(clocks: write.clocks + 10_240) }
  end

  def test_a_sound_of_its_own_sent_a_blank_late_disagrees
    late = Class.new(SNES::CheckedRun) do
      def own_sound_turns(blank) = super(blank - 1)
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      late.new.run(beeping_past_the_last_frame(11).program(console: :snes), frames: 40)
    end

    assert_match(/pass 12 asked for sounds of its own \(beep\), and the console sent none/, error.message)
  end

  def test_the_sound_of_a_halting_pass_sent_a_blank_late_disagrees
    late = Class.new(SNES::CheckedRun) do
      def own_sound_turns(blank) = super(blank - 1)
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      late.new.run(halting_after_a_beep(11).program(console: :snes), frames: 40)
    end

    assert_match(/the pass the run ended in asked for sounds of its own \(beep\), and the console sent none/, error.message)
  end

  # A checked run that reads the sound unit's writes of the game's own sounds as the block changes
  # them: each write made as long after such a sound's turn as the check allows.
  private def run_writing_own_sounds(&change)
    Class.new(SNES::CheckedRun) do
      define_method(:sound_unit_writes) do
        turns = (1..stamps.blanks_seen).flat_map { own_sound_turns(it) }
        within = SNES::OwnSoundWrites::WRITTEN_WITHIN_CLOCKS
        changed = super().flat_map do |write|
          turns.any? { write.clocks.between?(it.seen, it.seen + within) } ? change.call(write) : write
        end
        changed.compact.sort_by.with_index { |write, at| [write.clocks, at] }
      end
    end.new
  end

  private def assert_own_sound_disagrees(words, &change)
    [[halting_after_a_beep(11), 40], [beeping_past_the_last_frame(30), 30]].each do |game, frames|
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        run_writing_own_sounds(&change).run(game.program(console: :snes), frames: frames)
      end

      assert_match words, error.message
      assert_match(/the pass the run ended in/, error.message)
    end
  end

  # One beep, on the pass after the last frame of a run of +frames+, which the interpreter's log
  # holds.
  private def beeping_past_the_last_frame(frames)
    VBlank.game("OWN LAST", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      music = Score.new(tempo: 125, length: 48, parts: [Part.new(notes: [])])
      songs_of = songs :music, [music]
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0 if pass > 1000
        beep 800 if pass == frames
      end
    end
  end

  # A blank can fall while the end of a pass is handing over what the pass asked. Its effects and
  # its own sounds then all go at that blank or all at the next, and the sound log says which. The
  # work before the sounds is measured, so that the blank falls further into the pass's end each
  # time.
  #
  # The first turns past a one-frame pass put the blank in the few instructions between the last
  # turn going to the blank and the start of the wait, where the blank takes the turns and the pass
  # still waits for the next. That is so for a pass that asks only effects too, and is not what
  # this holds, so the turns here start past it.
  def test_a_blank_falling_as_a_pass_ends_takes_all_it_asked_or_none
    [true, false].each do |effects|
      longest = most_turns_of_a_one_frame_pass(effects)
      [5, 8, 12, 18, 24, 30].each do |past|
        SNES::CheckedRun.new.run(racing(longest + past, effects: effects), frames: 12)
      end
    end
  end

  private def racing(turns, effects:)
    music = tune
    chime_of = { a: chime(nil) }
    VBlank.game("RACE", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      songs_of = songs :music, [music]
      sfx = sound_effects(:sfx, chime_of) if effects
      pass = 0
      busy = 0
      game_loop do
        pass += 1
        songs_of.play 0
        if pass % 5 == 3
          sfx.play :a if effects
          repeat(turns) { busy += 1 }
          beep 500
          noise :hit
          wave :triangle, :A4
          beep 600
          noise :snare
          wave :square, :C5
          beep 700
          noise :hit
        end
      end
    end.program(console: :snes)
  end

  # The most turns of the busy loop whose pass still ends within its first frame.
  private def most_turns_of_a_one_frame_pass(effects)
    one, two = 100, 6000
    while two - one > 1
      middle = (one + two) / 2
      run = SNES::HeadlessRun.new.run(racing(middle, effects: effects), frames: 12)
      run.frames_took(4) >= 2 ? two = middle : one = middle # the first pass that asks
    end
    one
  end

  # ### What the sounds of one pass cost
  #
  # The program makes each as its turn comes, before the wake after the blank, so their turns are in
  # the build's sum of a wake (EffectWakeCost): as many as one pass sends, each measured here in
  # bsnes by the program's phase marks.

  def test_the_own_sounds_of_one_pass_are_made_within_the_sum_the_build_holds_a_wake_to
    spans = own_sound_spans(every_way_a_pass(100))

    refute_empty spans, "the sounds marked"
    assert_equal [SNES::Runtime::SoundProgram::OWN_SOUNDS_MOST], spans.map(&:first).uniq
    assert_operator spans.map(&:last).max, :<=,
                    SNES::Runtime::SoundProgram::OWN_SOUNDS_MOST * SNES::EffectWakeCost::KEY_OWN_SOUND,
                    "the SPC700's cycles from the first sound of a pass taken to the last made"
  end

  # A tick at 266 wakes a second, 3,840 of the sound unit's cycles, holds this tune's wake and not a
  # pass's five sounds too.
  def test_a_tick_too_short_for_a_wake_and_the_sounds_of_a_pass_is_warned_of
    wakes = Rational(8000, 30)
    assert_empty slow_wake_warnings(tune_with(wakes) { })
    warnings = slow_wake_warnings(every_way_a_pass(wakes))

    assert_equal 1, warnings.size
    assert_match(/beeps, noises and waves/, warnings.first.message)
  end

  # The sound unit is sent one turn for each way the game's sounds write a voice, however many
  # lines ask and however often, so a game is charged for the ways it has.
  def test_many_sounds_that_write_a_voice_one_way_are_charged_as_one
    wakes = Rational(8000, 30)

    assert_empty slow_wake_warnings(tune_with(wakes) { beep 800 })
    assert_empty slow_wake_warnings(tune_with(wakes) do
      repeat(20) { beep 800 }
      beep :ping
      beep 400
    end)
  end

  # A pass that asks far more sounds than the sound unit is sent turns for: every one is logged, as
  # the interpreter logs it, and the sound unit makes the last of each that writes the voices its
  # own way. The registers and the log are both held to the interpreter's.
  def test_a_pass_asking_many_sounds_of_its_own_plays_as_the_interpreter_does
    program = tune_with do
      wave :square, :C5
      stop_wave
      noise :hit, metallic: true
      repeat(20) { beep 800 }
      noise :snare
      wave :triangle, :A4
      10.times { |n| beep 500 + (n * 100) }
      stop_wave
    end.program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 40) # raises where the two part

    assert_operator run.audio.count { |entry| entry.first == :beep }, :>=, 30, "every beep of a pass logged"
  end

  # A tune of one part on a timer waking +wakes+ times a second, running +sounds+ as game code every
  # eighth pass.
  private def tune_with(wakes = 200, &sounds)
    part = Part.new(notes: [Note.new(at: 0, key: :C4, length: 6)])
    music = Score.new(tempo: 125, length: 48, parts: [part])
    VBlank.game("OWN COST", consoles: %i[snes]) do
      sound_driver interrupts_per_second: wakes
      define_sound :ping, frequency: 1500, duty: :quarter, decay: :slow, volume: 12
      songs_of = songs :music, [music]
      pass = 0
      game_loop do
        pass += 1
        songs_of.play 0
        instance_exec(&sounds) if pass % 8 == 2
      end
    end
  end

  private def every_way_a_pass(wakes)
    tune_with(wakes) do
      beep :ping
      noise :hit
      noise :hit, metallic: true
      wave :triangle, :A4
      stop_wave
      beep 800
      noise :snare
      wave :square, :C5
      beep 400
    end
  end

  private def slow_wake_warnings(game)
    backend = SNES.new
    backend.build(game.program(console: :snes))
    backend.findings.select { |finding| finding.check == :snes_slow_sound_wake }
  end

  # For each pass's sounds, [how many, the SPC700 cycles from the first one's turn taken to the last
  # one made].
  private def own_sound_spans(game)
    rom = SNES::Runtime::SoundProgram.marking_phases do
      game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false)
    end
    Dir.mktmpdir do |folder|
      path = File.join(folder, "marked.sfc")
      rom.write(path)
      own_sound_marks(path).slice_when { |(was, _), (now, _)| now - was > SAMPLES_BETWEEN_PASSES }.map do |marks|
        [marks.count { |_, name| name == :own_sound_begun }, ((marks.last.first - marks.first.first) * SNES::EffectWakeCost::CYCLES_A_SAMPLE).ceil]
      end
    end
  end

  SAMPLES_BETWEEN_PASSES = 200 # fewer than a frame's, more than any turn's

  private def own_sound_marks(path, frames: 60)
    VBlank::Diagnostics::Emulator.load_snes!
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    probe = VBlank::Playthroughs::Probe.new(path)
    probe.watch_sound
    Array.new(frames) do
      probe.step(1)
      probe.sound_writes.filter_map do |write|
        next unless write.chip == :dsp && write.address == SNES::Runtime::SoundProgram::PHASE_MARK

        name = phases[write.value]
        [write.sample.to_f, name] if %i[own_sound_begun own_sound_made].include?(name)
      end
    end.flatten(1)
  end
end
