# frozen_string_literal: true

require "test_helper"

# What SNES::CheckedRun leaves out of its comparison of the sound unit's registers with the
# interpreter's sound log (CheckedRun#dsp_difference), each held to the nearest wrong cartridge: one
# register wrong beside an allowance still fails. The cartridge is played in the emulator as it
# is; the run's record of the sound unit's registers is then written over with the wrong one, the
# way the cartridge's own write would have left it.
class TestSNESCheckedRunSoundAllowances < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  DSP = SNES::DSPWrites
  Score = VBlank::Audio::Score
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  FRAMES = 40

  # A checked run whose reads of the registers are changed by the block, for a game on the
  # sound program, whose registers are read at its wakes (HeadlessRun#dsp_reads). The block is
  # handed each read's number from 1, a copy of its registers, and the KON the read before held.
  private def run_rewriting_reads(&wrong)
    Class.new(SNES::CheckedRun) do
      define_method(:dsp_reads) do
        reads = super()
        reads.each_with_index.map do |(logged, registers), at|
          before = at.zero? ? 0 : reads[at - 1].last.getbyte(DSP::KEY_ON)
          [logged, registers.dup.tap { |r| wrong.call(at + 1, r, before) }]
        end
      end
    end.new
  end

  # A checked run whose record of the registers is changed by the block, which is handed the
  # registers (a copy, a string of 128 bytes) at each pass's end.
  private def run_writing(&wrong)
    Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_strikes) do
        registers = super()
        wrong.call(registers.dup)
      end
    end.new
  end

  # A song of three notes' voices and a chime, both on the sound driver's timer. With no +driver+
  # it is the chime alone, its notes laid a frame a tick at +ticks_a_second+ of sixty.
  private def striking_game(driver: true, ticks_a_second: 50)
    chime = Score.new(tempo: ticks_a_second, ticks_per_beat: 60, length: 15, plays_once: true,
                      parts: [Score::Part.new(notes: (0...5).map { |n| Score::Note.new(at: n * 3, key: :E5, length: 1) })])
    wakes = (WAKES if driver)
    code = proc do
      sound_driver interrupts_per_second: wakes if wakes
      if wakes
        song(:tune) do
          voice(:low) { 256.times { note :C3, :sixteenth } }
          voice(:middle) { 256.times { note :G3, :sixteenth } }
          voice(:high, plays: :wave) { 256.times { note :C4, :sixteenth } }
        end
        play_song :tune
      end
      sfx = sound_effects :sfx, { chime: chime }
      pass = 0
      started = 0
      game_loop do
        pass += 1
        # Never reached. A beep keeps the game off the sound program, on the console's own player.
        beep 1000, duty: :eighth, decay: :none if !wakes && pass == 30_000
        if started == 0 && frames_since_power_on >= 10
          started = 1
          sfx.play :chime
        end
      end
    end
    builder = VBlank::Builder.new
    builder.instance_eval(&code)
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :snes }
  end

  # The same game on the console's own player, which strikes the chime inside the frame
  # (Runtime::Strikes): an effect with a timer's rate and no driver. No verb declares one, so the
  # rate is put on the effect's song, at a tick a frame: the interpreter counts an effect on a
  # timer only on a driver's wakes, so at any other rate the two logs would differ.
  private def old_player_striking_game
    striking_game(driver: false, ticks_a_second: 60).tap do |program|
      effects = VBlank::IR::Tunes.effects(program)
      songs = program.walk.select { |node| node.kind == :song && effects.include?(node.name) }
      tick_a_frame = 1 / Rational(program.described_console.frame_seconds)
      songs.each { |song| song.set_operand(:timer_rate, tick_a_frame) }
    end
  end

  # Timer 0 on the sound unit counts 8000 a second, so a divider of 96 wakes 83 and a third a second.
  WAKES = Rational(8000, 96)

  # A song with a recorded part, and a recorded effect beside it: the recordings take voices past
  # the Advance's four.
  private def recording_game
    keys = %i[C4 E4 G4 C5 G4 E4]
    song = Score.new(tempo: 120, ticks_per_beat: 24, length: 96, plays_once: true, priority: 5,
                     parts: [Score::Part.new(plays: :pluck, notes: keys.each_with_index.map { |key, i| Score::Note.new(at: i * 16, key: key, length: 12) })])
    click = Score.new(tempo: 150, ticks_per_beat: 24, length: 8, plays_once: true,
                      parts: [Score::Part.new(plays: :click, notes: [Score::Note.new(at: 0, key: :C4, length: 6)])])
    VBlank.game("RECORDINGS WRONG", consoles: %i[snes]) do
      screen :bitmap
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4
      fx = sound_effects :sfx, { click: click }
      music = songs :music, [song]
      count = 0
      game_loop do
        music.play 0 if count == 0
        fx.play :click if count % 41 == 7
        beep 1000, duty: :eighth, decay: :none if count == 3
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  # A song of recorded notes alone, on the driver's timer: the sound program plays it, so its
  # notes are keyed by that program at its wakes.
  private def sound_program_game
    keys = %i[C4 E4 G4 C5 G4 E4]
    song = Score.new(tempo: 120, ticks_per_beat: 24, length: 96, plays_once: true,
                     parts: [Score::Part.new(plays: :pluck, notes: keys.each_with_index.map { |key, i| Score::Note.new(at: i * 16, key: key, length: 12) })])
    VBlank.game("PROGRAM KEYS", consoles: %i[snes]) do
      screen :bitmap
      sound_driver interrupts_per_second: WAKES
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      music = songs :music, [song]
      count = 0
      game_loop do
        music.play 0 if count == 0
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  # The same with a part on one of the tune's own voices, whose notes fall between the recorded
  # ones, so the sound program keys that voice too and KON shows its bit on other passes.
  private def sound_program_game_with_a_tune_voice
    keys = %i[C4 E4 G4 C5 G4 E4]
    recorded = keys.each_with_index.map { |key, i| Score::Note.new(at: i * 16, key: key, length: 6) }
    plain = keys.each_with_index.map { |key, i| Score::Note.new(at: (i * 16) + 8, key: key, length: 6) }
    song = Score.new(tempo: 120, ticks_per_beat: 24, length: 104, plays_once: true,
                     parts: [Score::Part.new(plays: :pluck, notes: recorded), Score::Part.new(notes: plain)])
    VBlank.game("PROGRAM KEYS BOTH", consoles: %i[snes]) do
      screen :bitmap
      sound_driver interrupts_per_second: WAKES
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      music = songs :music, [song]
      count = 0
      game_loop do
        music.play 0 if count == 0
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def assert_disagrees(run, program, phrase)
    failure = assert_raises(Disagreement) { run.run(program, frames: FRAMES) }
    assert_match(phrase, failure.message)
  end

  # The cartridge written over with nothing is the cartridge itself: the games agree with the
  # interpreter, so what the tests below see is the wrong write and not the game.
  def test_the_games_agree_with_the_interpreter_as_they_are
    SNES::CheckedRun.new.run(striking_game, frames: FRAMES)
    SNES::CheckedRun.new.run(recording_game, frames: FRAMES)
  end
  # A beep and a noise asked on one pass, on the driver's timer, and nothing else sounding.
  private def own_sound_game
    chime = Score.new(tempo: 125, length: 2, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :E5, length: 1)])])
    VBlank.game("OWN SOUNDS WRONG", consoles: %i[snes]) do
      sound_driver interrupts_per_second: 100
      sfx = sound_effects :sfx, { chime: chime }
      pass = 0
      game_loop do
        pass += 1
        sfx.play :chime if pass == 30_000 # never reached; a sound effect puts the game on the sound program
        if pass == 10
          beep 800
          noise :snare
        end
      end
    end.program(console: :snes)
  end

  # The console logs a sound of the game's own as its pass ends, and the sound unit makes it at the
  # blank after, so the read between them holds the registers without it (CheckedRun#places_made).
  def test_the_game_with_sounds_of_its_own_agrees_with_the_interpreter_as_it_is
    run = SNES::CheckedRun.new.run(own_sound_game, frames: FRAMES)

    assert_includes run.own_sounds_unmade_each_read, %i[beep metallic_noise], "a read with the sounds logged and not made"
  end

  # ...and one blank is all it waits: the sounds still not made at the read after disagree.
  def test_sounds_of_its_own_made_a_blank_late_disagree
    late = Class.new(SNES::CheckedRun) do
      define_method(:dsp_reads) do
        reads = super().dup
        logged_at = own_sounds_unmade_as_read.index(&:any?)
        reads[logged_at + 1] = [reads[logged_at + 1].first, reads[logged_at].last]
        reads
      end

      define_method(:own_sounds_unmade_each_read) do
        unmade = own_sounds_unmade_as_read.dup
        logged_at = unmade.index(&:any?)
        unmade[logged_at + 1] = unmade[logged_at]
        unmade
      end

      define_method(:own_sounds_unmade_as_read) { @own_sounds_unmade_each_read }
    end.new

    assert_disagrees(late, own_sound_game, /DSP registers/)
  end

  # The voices of one blank's sounds are keyed on in one write, and a write short of one of them
  # disagrees.
  def test_sounds_of_its_own_keyed_on_one_voice_short_disagree
    short = Class.new(SNES::CheckedRun) do
      define_method(:dsp_reads) do
        super().map do |logged, registers|
          keys = registers.getbyte(DSP::KEY_ON)
          [logged, keys.zero? ? registers : registers.dup.tap { |r| r.setbyte(DSP::KEY_ON, keys & (keys - 1)) }]
        end
      end
    end.new

    assert_disagrees(short, own_sound_game, /\$4C/)
  end

  # ...and what the allowance leaves in is held: a key-off bit wrong beside it fails.
  def test_a_key_off_wrong_disagrees_where_effects_strike
    wrong = run_rewriting_reads { |_, r, _| r.setbyte(DSP::KEY_OFF, r.getbyte(DSP::KEY_OFF) ^ 0x01) }
    assert_disagrees(wrong, striking_game, /\$5C/)
  end

  # The main volume on the right is the last thing the sound unit is told at power-on, so a look
  # made as the game is first found waiting can come while that is still on its way. That register
  # can hold what it held before at that look, and is held to the log at every other.
  def test_a_main_volume_never_written_disagrees
    wrong = run_writing { |registers| registers.tap { |r| r.setbyte(DSP::MAIN_RIGHT, 0) } }
    assert_disagrees(wrong, old_player_striking_game, /\$1C holds \$00, the log says \$7F/)
  end

  def test_a_main_volume_written_wrong_disagrees
    wrong = run_writing { |registers| registers.tap { |r| r.setbyte(DSP::MAIN_RIGHT, 0x60) } }
    assert_disagrees(wrong, old_player_striking_game, /\$1C holds \$60, the log says \$7F/)
  end

  # At such a look only the register that command writes may still hold what it held before, or
  # hold its new value. Whether the first look finds the command still on its way turns on how
  # many instructions the game takes to get there, so these tests make it so
  # (#run_writing_with_a_command_on_its_way) rather than count on it.
  def test_the_old_value_where_a_command_is_on_its_way_agrees
    run = run_writing_with_a_command_on_its_way(DSP::MAIN_RIGHT, 0)
    run.run(old_player_striking_game, frames: FRAMES)

    assert_equal DSP::MAIN_RIGHT, run.register_on_way_each_read.first
  end

  # ...and these are the nearest ways to be wrong beside that.
  def test_the_old_value_still_there_at_the_next_look_disagrees
    wrong = run_writing_look(2, DSP::MAIN_RIGHT, 0) do |run|
      # Every look finds a command on its way, a different one each frame.
      run.define_singleton_method(:unanswered_command) { super() || @frames_played }
    end
    assert_disagrees(wrong, old_player_striking_game, /pass 2: .*\$1C holds \$00, the log says \$7F/)
    refute_nil wrong.register_on_way_each_read[1]
  end

  def test_another_register_a_step_behind_where_a_command_is_on_its_way_disagrees
    wrong = run_writing_with_a_command_on_its_way(DSP::MAIN_LEFT, 0)
    assert_disagrees(wrong, old_player_striking_game, /pass 1: .*\$0C holds \$00, the log says \$7F/)
    assert_equal DSP::MAIN_RIGHT, wrong.register_on_way_each_read.first
  end

  def test_a_third_value_where_a_command_is_on_its_way_disagrees
    wrong = run_writing_with_a_command_on_its_way(DSP::MAIN_RIGHT, 0x60)
    assert_disagrees(wrong, old_player_striking_game, /pass 1: .*\$1C holds \$60, the log says \$7F/)
    assert_equal DSP::MAIN_RIGHT, wrong.register_on_way_each_read.first
  end

  # ...and waits a frame at most: a command the sound unit has not taken by then fails the run.
  def test_a_command_the_sound_unit_does_not_take_in_a_frame_disagrees
    slow = Class.new(SNES::CheckedRun) do
      define_method(:unanswered_command) { 20 }
    end.new
    assert_disagrees(slow, old_player_striking_game, /had not taken command 20 a whole frame after/)
  end

  # A voice of the Advance's four, where recordings play beside them, is held to the log: its pitch
  # wrong fails.
  def test_a_console_voice_register_wrong_disagrees_where_recordings_play
    pitch = (DSP::CHANNEL_VOICES.fetch(VBlank::IR::Backends::Reference::Player::BEEP_CHANNEL) << 4) + DSP::PITCH_LOW
    wrong = run_writing { |registers| registers.tap { |r| r.setbyte(pitch, r.getbyte(pitch) ^ 0x10) } }
    assert_disagrees(wrong, recording_game, /\$#{format('%02X', pitch)}/)
  end

  # The key-off bits of the console's own voices stay held where recordings play.
  def test_a_console_voice_key_off_bit_wrong_disagrees_where_recordings_play
    bit = 1 << DSP::CHANNEL_VOICES.fetch(VBlank::IR::Backends::Reference::Player::BEEP_CHANNEL)
    wrong = run_writing { |registers| registers.tap { |r| r.setbyte(DSP::KEY_OFF, r.getbyte(DSP::KEY_OFF) ^ bit) } }
    assert_disagrees(wrong, recording_game, /\$5C/)
  end

  # A checked run whose record of KON is the one the cartridge had a read before: every key-on lands a
  # pass late, the registers otherwise as they are.
  private def run_keying_a_pass_late
    Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_strikes) do
        registers = super().dup
        late = @key_on_before || 0
        @key_on_before = registers.getbyte(DSP::KEY_ON)
        registers.tap { |r| r.setbyte(DSP::KEY_ON, late) }
      end
    end.new
  end

  # A checked run whose +register+ holds +value+ at the +nth+ look (counted from 1) and is as it is
  # otherwise. The block, where given, changes the run further.
  private def run_writing_look(nth, register, value)
    run = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_strikes) do
        @looks = (@looks || 0) + 1
        registers = super().dup
        registers.tap { |r| r.setbyte(register, value) if @looks == nth }
      end
    end.new
    yield run if block_given?
    run
  end

  # A checked run that counts a command as on its way at its first look, whatever the timing, and
  # whose +register+ holds +value+ at that look. The last command sent by then is the one that
  # sets the main volume on the right.
  private def run_writing_with_a_command_on_its_way(register, value)
    run_writing_look(1, register, value) do |run|
      run.define_singleton_method(:unanswered_command) { super() || (1 if @dsp_reads.empty?) }
    end
  end

  # A checked run whose KON holds +bits+ at the +nth+ read (counted from 1) and is as it is otherwise.
  private def run_keying_at_read(nth, bits)
    Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_strikes) do
        @reads_made = (@reads_made || 0) + 1
        registers = super().dup
        registers.tap { |r| r.setbyte(DSP::KEY_ON, bits) if @reads_made == nth }
      end
    end.new
  end

  # Where effects strike, KON is left out of the comparison with the log's last key-on (a note struck at
  # its tick's time is keyed after a tune's note the log puts later in the frame), but each key-on must
  # show on the pass the log makes it: a voice keyed a pass late disagrees.
  def test_a_key_on_a_pass_late_disagrees_where_effects_strike
    late = run_rewriting_reads { |_, r, before| r.setbyte(DSP::KEY_ON, before) }
    assert_disagrees(late, striking_game, /\$4C/)
  end

  # ...and where the log keys nothing since the read before, KON is what that read held, so a voice
  # keyed on with no key-on to show for it disagrees.
  def test_a_key_on_the_log_never_made_disagrees_where_effects_strike
    wrong = run_rewriting_reads { |read, r, _| r.setbyte(DSP::KEY_ON, 0x40) if read == 30 }
    assert_disagrees(wrong, striking_game, /\$4C/)
  end

  # The same three on the console's own player, whose registers are read with the key-ons it has
  # listed for its sound unit.
  def test_the_old_players_striking_game_agrees_with_the_interpreter_as_it_is
    listed = false
    watching = Class.new(SNES::CheckedRun) do
      define_method(:listed_key_ons_each_read) { super().tap { |reads| listed ||= reads.any?(&:any?) } }
    end.new
    watching.run(old_player_striking_game, frames: FRAMES)

    assert listed, "a key-on waits in the sound unit's list at some read"
  end

  def test_a_key_off_wrong_disagrees_where_effects_strike_on_the_old_player
    wrong = run_writing { |registers| registers.tap { |r| r.setbyte(DSP::KEY_OFF, r.getbyte(DSP::KEY_OFF) ^ 0x01) } }
    assert_disagrees(wrong, old_player_striking_game, /\$5C/)
  end

  def test_a_key_on_a_pass_late_disagrees_where_effects_strike_on_the_old_player
    assert_disagrees(run_keying_a_pass_late, old_player_striking_game, /\$4C/)
  end

  def test_a_key_on_the_log_never_made_disagrees_where_effects_strike_on_the_old_player
    assert_disagrees(run_keying_at_read(30, 0x02), old_player_striking_game, /\$4C/)
  end

  # Two key-ons waiting in the sound unit's list are struck in the order listed, so what shows at
  # the next read is the last one still listed, never the earlier: a stand-in list of two at a read
  # after the chime has ended, and KON showing one or the other at the read after. The last is let
  # through there, and caught a read later, where nothing is listed to show for it.
  private def run_listing_two_then_keying(bits)
    Class.new(SNES::CheckedRun) do
      define_method(:listed_key_ons_each_read) do
        super().each_with_index.map { |listed, at| at == 33 ? [0x04, 0x02] : listed }
      end
      define_method(:dsp_registers_after_strikes) do
        @reads_made = (@reads_made || 0) + 1
        super().dup.tap { |r| r.setbyte(DSP::KEY_ON, bits) if @reads_made == 35 }
      end
    end.new
  end

  def test_the_earlier_of_two_listed_key_ons_disagrees_where_effects_strike
    assert_disagrees(run_listing_two_then_keying(0x04), old_player_striking_game, /pass 35: .*\$4C holds \$04/)
    assert_disagrees(run_listing_two_then_keying(0x02), old_player_striking_game, /pass 36: .*\$4C/)
  end

  # Where recordings play, a recording's voice is keyed on only where its place starts holding the
  # recording, and a key-on of its voice a pass late disagrees.
  def test_a_key_on_a_pass_late_disagrees_where_recordings_play
    assert_disagrees(run_keying_a_pass_late, recording_game, /\$4C/)
  end

  # A recording voice's bit on a pass no recording starts on is no key-on the game made (the second
  # recording voice at pass 12, where one recording sounds on the first and nothing starts).
  def test_a_recording_voice_key_on_where_none_starts_disagrees
    assert_disagrees(run_keying_at_read(12, 0x20), recording_game, /\$4C/)
  end

  # The sound program keys a recorded note on the voice of its place, at its own wakes, and lists no
  # key-on for the console to read, so KON is held to the places the interpreter starts a note on.
  def test_the_sound_program_game_agrees_with_the_interpreter_as_it_is
    SNES::CheckedRun.new.run(sound_program_game, frames: FRAMES)
  end

  def test_a_key_on_a_pass_late_disagrees_on_the_sound_program
    late = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        registers = super(pass) or next
        before = super(pass - 1)&.getbyte(DSP::KEY_ON) || 0
        registers.dup.tap { |r| r.setbyte(DSP::KEY_ON, before) }
      end
    end.new
    assert_disagrees(late, sound_program_game, /\$4C/)
  end

  def test_a_key_on_of_another_voice_disagrees_on_the_sound_program
    other = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        registers = super(pass) or next
        keys = registers.getbyte(DSP::KEY_ON)
        registers.dup.tap { |r| r.setbyte(DSP::KEY_ON, ((keys << 1) | (keys >> 7)) & 0xFF) }
      end
    end.new
    assert_disagrees(other, sound_program_game, /\$4C/)
  end

  # A key-on of the tune's own voice belongs to no place, and is no disagreement.
  def test_the_game_keying_a_tune_voice_beside_recordings_agrees_as_it_is
    keyed = 0
    watching = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        super(pass)&.tap { |registers| keyed |= registers.getbyte(DSP::KEY_ON) }
      end
    end.new
    watching.run(sound_program_game_with_a_tune_voice, frames: FRAMES)

    refute_equal 0, keyed & 0x0F, "a tune voice is keyed"
    refute_equal 0, keyed & 0xF0, "a recording voice is keyed"
  end

  # ...while a recording never keyed still is one, though the tune's voice keys as it should.
  def test_a_recording_never_keyed_disagrees_beside_a_tune_voice_that_keys
    never = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        registers = super(pass) or next
        registers.dup.tap { |r| r.setbyte(DSP::KEY_ON, r.getbyte(DSP::KEY_ON) & 0x0F) }
      end
    end.new
    assert_disagrees(never, sound_program_game_with_a_tune_voice, /\$4C holds \$0/)
  end

  # A checked run whose list of the key-ons written (HeadlessRun#key_ons_after_pass) is changed by
  # the block. The block is handed the list for a pass, the list the pass before had (empty before
  # the first) and the pass, and gives the list to be read instead.
  private def run_writing_key_ons(&wrong)
    Class.new(SNES::CheckedRun) do
      define_method(:key_ons_after_pass) do |pass|
        keys = super(pass) or next
        wrong.call(keys, super(pass - 1) || [], pass)
      end
    end.new
  end

  # A run that changes the first key-on that +first_where+ picks, by the block (given the list and
  # the key-on's place in it), only in the pass whose list holds it for the first time: one note
  # wrong while all the rest are as they were.
  private def run_changing_note(first_where, &change)
    run_writing_key_ons do |keys, before, _|
      at = keys.index(&first_where)
      at && before.size <= at ? change.call(keys, at) : keys
    end
  end

  # KON is never cleared, so a voice keyed a second time while its bit is set reads as it did. The
  # writes to it are counted instead: a voice's second note keyed a pass late, or never, disagrees.
  def test_a_second_note_keyed_a_pass_late_disagrees_on_the_sound_program
    late = run_writing_key_ons { |keys, before, _| before.size == 1 && keys.size == 2 ? before : keys }
    assert_disagrees(late, sound_program_game, /\$4C was written 0 times since the read before, and the interpreter made 1 key-ons/)
  end

  def test_a_second_note_never_keyed_disagrees_on_the_sound_program
    never = run_writing_key_ons { |keys, _, _| keys.reject.with_index { |_, at| at == 1 } }
    assert_disagrees(never, sound_program_game, /\$4C was written 0 times since the read before, and the interpreter made 1 key-ons/)
  end

  # The same song on the blank clock, with no timer for the sound driver: the sound program keys
  # its notes at the blanks. The writes to KON are counted there too.
  private def blank_clock_sound_program_game
    keys = %i[C4 E4 G4 C5 G4 E4]
    song = Score.new(tempo: 120, ticks_per_beat: 24, length: 96, plays_once: true,
                     parts: [Score::Part.new(plays: :pluck, notes: keys.each_with_index.map { |key, i| Score::Note.new(at: i * 16, key: key, length: 12) })])
    VBlank.game("BLANK CLOCK KEYS", consoles: %i[snes]) do
      screen :bitmap
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      music = songs :music, [song]
      count = 0
      game_loop do
        music.play 0 if count == 0
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  def test_the_blank_clock_sound_program_game_agrees_with_the_interpreter_as_it_is
    run = SNES::CheckedRun.new
    run.run(blank_clock_sound_program_game, frames: FRAMES)
    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    refute_empty run.key_ons_after_pass(FRAMES / 2).to_a, "the writes to KON are listed"
  end

  def test_a_second_note_keyed_a_pass_late_disagrees_on_the_blank_clock
    late = run_writing_key_ons { |keys, before, _| before.size == 1 && keys.size == 2 ? before : keys }
    assert_disagrees(late, blank_clock_sound_program_game, /\$4C was written 0 times since the read before, and the interpreter made 1 key-ons/)
  end

  def test_a_second_note_never_keyed_disagrees_on_the_blank_clock
    never = run_writing_key_ons { |keys, _, _| keys.reject.with_index { |_, at| at == 1 } }
    assert_disagrees(never, blank_clock_sound_program_game, /\$4C was written 0 times since the read before, and the interpreter made 1 key-ons/)
  end

  # One note keyed on a pass late while every other is on time: it is missing from the pass it
  # belongs to, and shows in the next.
  def test_one_tune_voice_note_a_pass_late_disagrees_beside_recordings
    late = run_changing_note(->(value) { value.anybits?(0x0F) }) { |keys, at| keys.reject.with_index { |_, i| i == at } }
    assert_disagrees(late, sound_program_game_with_a_tune_voice, /\$4C was written 0 times since the read before, and the interpreter made 1 key-ons/)
  end

  def test_one_tune_voice_note_never_keyed_disagrees_beside_recordings
    never = run_writing_key_ons do |keys, _, _|
      first = keys.index { |value| value.anybits?(0x0F) }
      keys.reject.with_index { |_, at| at == first }
    end
    assert_disagrees(never, sound_program_game_with_a_tune_voice, /\$4C was written 0 times since the read before, and the interpreter made 1 key-ons/)
  end

  # A note keyed on the wrong voice, the one beside it ($02 for $01), with every other as it was.
  def test_one_tune_voice_note_on_the_wrong_voice_disagrees_beside_recordings
    wrong = run_changing_note(->(value) { value == 0x01 }) { |keys, at| keys.dup.tap { |copy| copy[at] = 0x02 } }
    assert_disagrees(wrong, sound_program_game_with_a_tune_voice,
                     /\$4C was keyed on the voices \$02 since the read before, and the interpreter keyed \$01/)
  end

  # A note keyed twice while the interpreter made one key-on.
  def test_one_tune_voice_note_keyed_twice_disagrees_beside_recordings
    twice = run_changing_note(->(value) { value.anybits?(0x0F) }) { |keys, at| keys.dup.tap { |copy| copy.insert(at, keys[at]) } }
    assert_disagrees(twice, sound_program_game_with_a_tune_voice, /\$4C was written 2 times since the read before, and the interpreter made 1 key-ons/)
  end

  # KON read as another pass's holds what the last write did not: it is held to the last write.
  def test_a_tune_voice_key_on_read_a_pass_late_disagrees_beside_recordings
    late = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        registers = super(pass) or next
        before = super(pass - 1)&.getbyte(DSP::KEY_ON) || 0
        registers.dup.tap { |r| r.setbyte(DSP::KEY_ON, before) }
      end
    end.new
    assert_disagrees(late, sound_program_game_with_a_tune_voice, /\$4C holds \$\h\h, and the last key-on written was/)
  end

  # A tune voice's bit where the game keyed none is a key-on made up.
  def test_a_tune_voice_key_on_the_game_never_made_disagrees_beside_recordings
    made_up = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        registers = super(pass) or next
        registers.dup.tap { |r| r.setbyte(DSP::KEY_ON, 0x01) if pass == 12 }
      end
    end.new
    assert_disagrees(made_up, sound_program_game_with_a_tune_voice, /\$4C/)
  end

  # A game's own recording played once, with no effect striking: the sample is logged once, and no recording
  # voice is keyed on any pass after it.
  private def sample_game
    clip = (((-7..7).to_a + (-7..7).to_a.reverse) * 2).map { |n| n * 16 }.pack("c*")
    build = VBlank::IR::Build
    build.program(build.enable_sound, build.sample(:clip, clip, 32_000), build.play_sample(:clip),
                  build.loop_(build.wait_vblank)).tap { |program| program.console = :snes }
  end

  def test_the_sample_game_agrees_with_the_interpreter_as_it_is
    SNES::CheckedRun.new.run(sample_game, frames: 10)
  end

  # Where nothing strikes, KON is held the same way: a recording voice's bit on a pass the log plays no recording
  # on, with another voice's bit held before, is no key-on the game made.
  def test_a_recording_voice_key_on_where_the_log_plays_none_disagrees_where_nothing_strikes
    failure = assert_raises(Disagreement) { run_keying_at_read(6, 0x20).run(sample_game, frames: 10) }
    assert_match(/\$4C/, failure.message)
  end

  # A game's sample is keyed on the voice of the place the interpreter put it on (the first place, voice 4 here):
  # the voice of another place, keyed in the same pass, is the wrong recording voice.
  def test_a_sample_keyed_on_another_recording_voice_disagrees
    assert_disagrees_on_the_sample_game(run_keying_at_read(1, 0x20))
  end

  private def assert_disagrees_on_the_sample_game(run)
    failure = assert_raises(Disagreement) { run.run(sample_game, frames: 10) }
    assert_match(/end of pass 1: .*\$4C/, failure.message) # on the pass the sample is keyed, not the one after
  end

  # A checked run for a cartridge that put each recording on the second place when the interpreter chose the
  # first, and the other way: its record of the places and its KON both say so, as a cartridge choosing the
  # wrong free place would leave them.
  private def run_with_places_swapped
    swap = ->(keys) { ((keys & 0x10) << 1) | ((keys & 0x20) >> 1) | (keys & ~0x30 & 0xFF) }
    Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_strikes) do
        registers = super().dup
        registers.tap { |r| r.setbyte(DSP::KEY_ON, swap.call(r.getbyte(DSP::KEY_ON))) }
      end
      define_method(:recording_places_at) do |frame|
        places = super(frame)
        places.empty? ? places : [places[1], places[0], *places.drop(2)]
      end
    end.new
  end

  # The voice a recording is keyed on is the one of the place the interpreter put it on, so a cartridge's own
  # record of its places cannot make its voice the right one.
  def test_a_recorded_note_on_the_wrong_recording_voice_disagrees
    assert_disagrees(run_with_places_swapped, recording_game, /\$4C/)
  end

  def test_a_sample_on_the_wrong_recording_voice_with_places_to_match_disagrees
    assert_disagrees_on_the_sample_game(run_with_places_swapped)
  end

  # A looping sample, then a beep that is keyed after it: the loop's end comes round every frame and is
  # logged each time, and keyed once.
  private def looping_sample_game
    clip = (((-7..7).to_a + (-7..7).to_a.reverse) * 2).map { |n| n * 16 }.pack("c*")
    build = VBlank::IR::Build
    build.program(build.enable_sound, build.sample(:clip, clip, 32_000), build.play_sample(:clip, loop: true),
                  build.beep(1000, duty: :eighth, decay: :none),
                  build.loop_(build.wait_vblank)).tap { |program| program.console = :snes }
  end

  def test_the_looping_sample_game_agrees_with_the_interpreter_as_it_is
    SNES::CheckedRun.new.run(looping_sample_game, frames: 10)
  end

  # The loop's voice is not keyed again where its loop comes round: a cartridge that does is a restart of
  # the sample the game started once.
  def test_a_looping_sample_keyed_again_at_its_loop_end_disagrees
    failure = assert_raises(Disagreement) { run_keying_at_read(5, 0x10).run(looping_sample_game, frames: 10) }
    assert_match(/pass 5: .*\$4C/, failure.message)
  end
end
