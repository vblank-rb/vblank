# frozen_string_literal: true

require "test_helper"

# A song with recorded parts, at a music volume, on a sound driver's timer plays from the sound program
# (SNES::Runtime::SoundProgram) and agrees with the interpreter (Reference::Player, Reference::Mixer) in
# SNES::CheckedRun for a whole song, a recorded sound effect beside it.
class TestSNESTimerRecordedParts < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  # Timer 0 on the sound unit counts 8000 a second, so a divider of 96 wakes 83 and a third a second.
  WAKES = Rational(8000, 96)

  private def tune(plays, envelope)
    keys = %i[C4 E4 G4 C5 G4 E4]
    Score.new(tempo: 120, ticks_per_beat: 24, length: 96, plays_once: true, priority: 5,
              parts: [Score::Part.new(plays: plays, envelope: envelope, notes: keys.each_with_index.map { |key, i| Score::Note.new(at: i * 16, key: key, length: 12) })])
  end

  private def click(envelope)
    Score.new(tempo: 150, ticks_per_beat: 24, length: 8, plays_once: true,
              parts: [Score::Part.new(plays: :click, envelope: envelope, notes: [Score::Note.new(at: 0, key: :C4, length: 6)])])
  end

  # A song of one recorded part (+plays+ names its instrument, +envelope+ the shape of its notes), a recorded
  # effect beside it where +effect+, and the music volume lowered at pass 20 where +volume+.
  private def game(volume: true, effect: true, plays: :pluck, start: 0, envelope: nil, effect_every: 41, effect_at: 7, **driver)
    song = tune(plays, envelope)
    chime = click(envelope)
    VBlank.game("TIMER RECORDED", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES, **driver
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4
      fx = sound_effects :sfx, { click: chime }
      music = songs :music, [song]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == start
        music_volume 60 if volume && count == 20
        fx.play :click if effect && count % effect_every == effect_at
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  def test_a_recorded_part_at_a_music_volume_on_a_timer_plays_from_the_sound_program
    program = game

    assert SNES::Lowering::Sound.timer_on_program?(program), "the sound program plays it"
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"
  end

  # Where each pass left unread had its wake begin, in samples from the blank that ends its frame.
  class UnreadPasses < SNES::CheckedRun
    attr_reader :unread_from_frame_end

    def initialize(...)
      super
      @unread_from_frame_end = []
    end

    private def wake_delayed_by_blank_work?(frame, work)
      super.tap { |excused| @unread_from_frame_end << from_frame_end(frame) if excused }
    end

    private def from_frame_end(frame)
      began = stamps.tick_moment(@wakes_by_pass[frame])
      @timeline.sample(began - @timeline.blank((began / @timeline.blank(1)).round))
    end
  end

  # Wakes here are nearly in step with the blanks, so now and then a pass's tick falls at the blank
  # that ends its frame, and the wake is still running as the frame ends: its registers cannot be
  # read apart from the next wake's. The console reaches that by itself, its timer and its picture
  # having clocks of their own: the same game reads one such pass by its 800th frame with the sound
  # turns all sent in the blank too. That is the one way a pass may go unread.
  AT_THE_FRAMES_END = 2 # samples either side of the blank

  private def unread_any_other_way(run) = run.unread_from_frame_end.reject { |from| from.abs <= AT_THE_FRAMES_END }

  # A song's recorded notes and a recorded effect beside them, the music volume lowered part way: the
  # recordings sounding, and what each voice of the sound chip is told, agree after every pass.
  def test_the_cartridge_agrees_with_the_interpreter_for_a_whole_song
    run = UnreadPasses.new.run(game, frames: 800)

    assert_operator run.audio.size, :>, 0
    assert_empty unread_any_other_way(run), "a pass goes unread only for a wake begun at its frame's end"
  end

  # The nearest wrong: a wake begun earlier, a few samples before its blank, and still running as
  # the frame ends. It is stood in for by not reading the registers of the first such pass,
  # which the checker excuses, being beside a blank.
  class EarlierWakeUnread < UnreadPasses
    def dsp_registers_after_pass(pass)
      return super if @unread_pass && @unread_pass != pass

      wake = @wakes_by_pass[pass]
      return super unless wake && stamps.tick_moment(wake) && from_frame_end(pass).then { |from| from < -3 && from > -8 }

      @unread_pass = pass
      nil
    end
  end

  def test_a_wake_begun_earlier_and_left_unread_is_not_the_allowed_state
    run = EarlierWakeUnread.new.run(game, frames: 800)

    refute_empty unread_any_other_way(run)
  end

  # A wake every 16.625 ms, about a frame, so ticks fall beside the blanks, on either side, for
  # many passes running: a wake that runs ahead of its blank's counter or requests shows as a
  # recording sounding a pass long or short, or as a wake late on the driver's clock.
  def test_a_recorded_effect_on_wakes_nearly_in_step_with_the_blanks_agrees
    click = Score.new(tempo: 150, ticks_per_beat: 24, length: 2, plays_once: true,
                      parts: [Score::Part.new(plays: :click, notes: [Score::Note.new(at: 0, key: :C4, length: 1)])])
    program = VBlank.game("WAKES IN STEP", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4
      fx = sound_effects :sfx, { click: click }
      count = var(:count, 0)
      game_loop do
        fx.play :click if count % 5 == 3
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 1000)

    assert_operator run.audio.size, :>, 0
  end

  # A recorded effect of two notes, the second after a wait of effect ticks. The effects' tick is slower than the timer's wakes, so
  # the second note's step falls due on a wake with no tick, and the interpreter plays it on the next one that ticks
  # (Reference::Player#walk_effects_on_wake). The cartridge must wait for that tick too, not key the note on the wake before and
  # again on the tick. The gaps between the notes put the step's wake at several places among the ticks and the blanks.
  def test_a_second_note_of_a_recorded_effect_waits_for_the_effects_tick
    [6, 10, 12, 14, 20].each do |gap|
      effect = Score.new(tempo: 150, ticks_per_beat: 24, length: gap * 2, plays_once: true,
                         parts: [Score::Part.new(plays: :click, notes: [Score::Note.new(at: 0, key: :C4, length: 3),
                                                                        Score::Note.new(at: gap, key: :E4, length: 3)])])
      program = VBlank.game("TWO NOTES", consoles: %i[snes]) do
        screen :bitmap
        enable_sound
        sound_driver interrupts_per_second: WAKES
        instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4
        fx = sound_effects :sfx, { two: effect }
        count = var(:count, 0)
        game_loop do
          fx.play :two if count % 41 == 7
          count = count + 1
          wait_vblank
        end
      end.program(console: :snes)

      run = SNES::CheckedRun.new.run(program, frames: 300)

      assert_operator run.audio.size, :>, 0, "a gap of #{gap} ticks"
    end
  end

  # A recording runs out on the blank's beat, not the timer's: the interpreter's mix counts a recording's
  # frames at each blank (Reference#advance_frame), and the timer wakes between blanks.
  def test_a_recording_ends_on_the_blank_and_not_on_a_wake
    run = SNES::CheckedRun.new.run(game(volume: false, effect: false), frames: 40)

    assert_operator run.audio.size, :>, 1
  end

  # Notes that fall away by a shape step it at each blank too, so each voice's volume agrees pass by pass.
  def test_notes_with_a_shape_fall_on_the_blank_beat
    run = SNES::CheckedRun.new.run(game(envelope: { decay: 0.1, sustain: 0.5, release: 0.05 }), frames: 600)

    assert_operator run.audio.size, :>, 0
  end

  # A cartridge that steps its shapes a blank late is told from one that does not, on every pass:
  # the reader of a pass's places takes the row the blank's work lands in
  # (HeadlessRun#wake_keeping_blank_work), and a pass whose row holds the level a blank before is a
  # difference. The stand-in hands each pass the places of the pass before.
  def test_notes_whose_shape_steps_a_blank_late_disagree_with_the_interpreter
    late = Class.new(SNES::CheckedRun) do
      define_method(:lane_recordings_at) do |frame|
        @read_by_pass ||= {}
        now = super(frame)
        @read_by_pass[frame] = now
        frame.is_a?(Integer) && @read_by_pass.key?(frame - 1) ? @read_by_pass[frame - 1] : now
      end
    end.new
    program = game(envelope: { decay: 0.1, sustain: 0.5, release: 0.05 })

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { late.run(program, frames: 120) }
    assert_match(/the mixer sounds/, error.message)
  end

  # The song asked part way through a pass of the timer's, not at the start. At 17 a tick falls between the blank and
  # the console's words in a game with a music volume, so the cartridge hears the ask a wake after the interpreter's grid.
  def test_a_song_started_later_agrees_too
    run = SNES::CheckedRun.new.run(game(start: 17, effect: false), frames: 200)

    assert_operator run.audio.size, :>, 0
  end

  # A song asked at pass 17 goes to the sound program at blank 19. The blank's counter and the turn
  # that asks for the song are one write of one mailbox: with two writes, a wake between them took
  # the blank without the song.
  def test_a_blanks_counter_goes_in_the_write_of_its_first_turn
    run = Class.new(SNES::CheckedRun) { def stamps_of_the_run = stamps }.new
    run.run(game(start: 17, effect: false), frames: 40)

    assert run.stamps_of_the_run.counter_written_with_turn?(19)
  end

  # At these passes a tick falls between the blank that asks for the song and the write that carries
  # it, so the song starts a wake later than the interpreter's stamp at the blank, which the checker
  # allows for that state alone.
  def test_a_song_asked_as_a_tick_falls_before_the_write_agrees
    [84, 787].each do |start|
      run = SNES::CheckedRun.new.run(game(start: start, effect: false), frames: start + 30)

      assert_operator run.audio.size, :>, 0, "start #{start}"
    end
  end

  # The song asked on every early pass, so the ask meets every place a tick can fall beside the blank. At 17 the
  # ask was read after a tick that fell while the blank's work on the places ran, so the first note came a wake late.
  def test_a_song_started_on_any_early_pass_agrees
    (1..60).each do |start|
      run = SNES::CheckedRun.new.run(game(start: start, effect: false), frames: start + 40)

      assert_operator run.audio.size, :>, 0, "start #{start}"
    end
  end

  # A checked run whose registers each pass are those the pass before left: a cartridge whose sound chip writes land
  # a blank late.
  private def run_with_writes_a_blank_late
    Class.new(SNES::CheckedRun) do
      private def dsp_registers_after_pass(pass) = super(pass - 1)
    end.new
  end

  # The checked run holds each recorded voice's registers to the interpreter's place as it stood before the blank's mix
  # (and a note with a shape to the place after it, which the program's first level for it is), not to either place in
  # a blank's reach: writes a blank late fail, with a shape and with none.
  def test_registers_a_blank_late_disagree_with_the_interpreter
    [nil, { decay: 0.1, sustain: 0.5, release: 0.05 }].each do |envelope|
      failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement, "envelope #{envelope.inspect}") do
        run_with_writes_a_blank_late.run(game(envelope: envelope, volume: false, effect: false), frames: 100)
      end
      assert_match(/the wake ending pass/, failure.message)
    end
  end

  # A cartridge that keys a shaped note off a wake early: each pass's registers have every voice's key-off bit set.
  private def run_with_notes_keyed_off
    Class.new(SNES::CheckedRun) do
      private def dsp_registers_after_pass(pass)
        registers = super&.dup or return
        registers.setbyte(SNES::DSPWrites::KEY_OFF, 0xFF)
        registers
      end
    end.new
  end

  # Only a shaped note's volume registers may match the place after the blank's mix; its key-off is the place before's.
  def test_a_shaped_note_keyed_off_a_wake_early_disagrees_with_the_interpreter
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_with_notes_keyed_off.run(game(envelope: { decay: 0.1, sustain: 0.5, release: 0.05 }, volume: false, effect: false), frames: 100)
    end
    assert_match(/key-off bit is set/, failure.message)
  end

  # The passes a run may leave unread are a hundredth of them (CheckedRun::UNREAD_PASSES_SHARE): the shaped game over
  # thousands of frames leaves a few, so a run that allows none fails.
  def test_the_run_fails_where_passes_unread_pass_the_share
    allowing_none = Class.new(SNES::CheckedRun) do
      private def unread_passes_allowed(_passes) = 0
    end
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      allowing_none.new.run(game(envelope: { decay: 0.1, sustain: 0.5, release: 0.05 }), frames: 3000)
    end
    assert_match(/passes had their wake's registers held to nothing/, failure.message)
  end

  # The passes a run leaves unread (+unread+ of them, the first ones with a wake) with the real allowance in force: no
  # #unread_passes_allowed override, and each such pass counted as one whose wake was delayed by the blank's work.
  private def run_leaving_passes_unread(unread)
    Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        @left_unread ||= []
        if @left_unread.size < unread && !@left_unread.include?(pass) && !@wakes_by_pass[pass].zero?
          @left_unread << pass
        end
        @left_unread.include?(pass) ? nil : super(pass)
      end
      private :dsp_registers_after_pass
      private def wake_delayed_by_blank_work?(_frame, _work) = true
    end.new
  end

  # A hundred passes may leave one unread (CheckedRun::UNREAD_PASSES_SHARE, a hundredth, rounded up to a whole pass): a run
  # at that allowance passes and one pass more fails.
  def test_the_real_unread_passes_allowance_holds_at_one_in_a_hundred
    shaped = { decay: 0.1, sustain: 0.5, release: 0.05 }
    at_allowance = run_leaving_passes_unread(1).run(game(envelope: shaped, volume: false), frames: 100)

    assert_equal 1, at_allowance.passes_read_with_the_next_wake
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run_leaving_passes_unread(2).run(game(envelope: shaped, volume: false), frames: 100)
    end
    assert_match(/passes had their wake's registers held to nothing/, failure.message)
  end

  # A cartridge that writes one voice's volume a blank late: wherever the voice's note (source and pitch) is the same two
  # passes before and one after, its volume registers are the pass before's. +log+ gets the pass of each volume it changed.
  private def run_with_one_voice_volume_a_blank_late(log)
    Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        registers = super(pass)&.dup or next nil
        around = [super(pass - 2), super(pass - 1), super(pass + 1)]
        next registers if around.any?(&:nil?)

        voice = compact_songs_played.recording_voices.first
        steady = [0x02, 0x03, 0x04].all? { |register| around.all? { |other| other.getbyte((voice << 4) | register) == registers.getbyte((voice << 4) | register) } }
        next registers unless steady

        [0, 1].each do |register|
          at = (voice << 4) | register
          next if registers.getbyte(at) == around[1].getbyte(at)

          log << pass if register.zero?
          registers.setbyte(at, around[1].getbyte(at))
        end
        registers
      end
      private :dsp_registers_after_pass
    end.new
  end

  # A shaped note's volume is at the step the blank's work has reached, one step and not the other: a pass read after the
  # work holds every note at the step after the mix, a pass read before holds older notes at the step before. So one
  # voice's volume a blank late fails within a pass of its first, whether the lone shaped note sounds alone (no effect),
  # beside an effect asked every third pass, or beside one asked every 41st.
  def test_one_voice_volume_a_blank_late_fails_at_once
    shaped = { decay: 0.1, sustain: 0.5, release: 0.05 }
    [[false, 3, 0], [true, 3, 0], [true, 41, 7]].each do |effect, every, at|
      log = []
      failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement, "effect #{effect} every #{every}") do
        run_with_one_voice_volume_a_blank_late(log).run(game(envelope: shaped, volume: false, effect: effect, effect_every: every, effect_at: at, start: 3), frames: 300)
      end
      failed_at = failure.message[/pass (\d+)/, 1].to_i

      assert_operator log.count { |pass| pass < failed_at }, :<=, 1, "effect #{effect} every #{every}: late volumes accepted"
    end
  end

  # A recorded effect asked every few passes, beside a song whose notes have a shape: notes begin at the blank where others
  # step. Each offset of the asking agrees (period 3 offset 0 once read pluck's volume as nought at pass 86).
  def test_shaped_notes_agree_with_an_effect_asked_every_few_passes
    shape = { decay: 0.1, sustain: 0.5, release: 0.05 }
    [[3, 0], [3, 1], [3, 2], [5, 4], [7, 5], [11, 10]].each do |every, offset|
      run = SNES::CheckedRun.new.run(game(envelope: shape, volume: false, effect_every: every, effect_at: offset, start: 3), frames: 90)

      assert_operator run.audio.size, :>, 0, "every #{every} at #{offset}"
    end
  end

  # Many wakes and blanks drift against each other, so the two meet at every offset.
  def test_the_cartridge_agrees_over_thousands_of_frames
    run = SNES::CheckedRun.new.run(game(envelope: { decay: 0.1, sustain: 0.5, release: 0.05 }), frames: 3000)

    assert_operator run.audio.size, :>, 100
    # The wake with the shapes' steps is most of the tick's period, so a frame sometimes ends in none of the little between
    # it and the next wake (6 of 3000 passes when measured); more than a hundredth of the passes is a wake gone wrong.
    assert_operator run.passes_read_with_the_next_wake, :<=, 30, "passes whose wake's registers were held to nothing"
  end
end
