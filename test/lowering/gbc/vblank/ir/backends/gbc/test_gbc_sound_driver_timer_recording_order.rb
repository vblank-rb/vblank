# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game with rows bent by scroll_each_row, a tune on the sound driver's timer, a recording and a
# chime asked for again and again. The recording's timer is taken by its samples, so the driver's
# wakes come on the display's interrupt (Runtime::LineWakes), and a pass can span several frames.
# Each pass is held to the interpreter's picture and each entry of the sound log to its place
# (GBC::CheckedRun).
class TestGBCSoundDriverTimerRecordingOrder < Minitest::Test
  Game = SoundMomentsGame

  # The chime is asked for every +every+ passes. +driver+ is the sound driver's settings. +work+
  # loops of counting make a pass take several frames. With +stop_every+ the recording is played
  # and stopped again every that many passes, and otherwise played once, in pass 3.
  private def recording_game(every:, driver: {}, loop_it: true, work: 0, stop_every: nil)
    tune = Game.tune
    chime = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("RECORDING ORDER", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver(**driver)
      enable_sound
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      spin = var(:spin, 0)
      game_loop do
        music.play 0 if count == 1
        repeat(work) { spin += 1 }
        if stop_every
          hum.play(loop: loop_it) if count % stop_every == 2
          hum.stop if count % stop_every == stop_every - 1
        elsif count == 3
          hum.play(loop: loop_it)
        end
        effects.play :chime if count % every == 5 % every
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  private def played(program, frames:)
    run = VBlank::IR::Backends::GBC::CheckedRun.new
    run.run(program, frames: frames) # raises where the two part
    run
  end

  # One arrival as the emulator records it: +back+ is what is on top of the stack.
  private def arrival(place, sp:, cycle:, back: 0) = [place, 0, 0, 0, 0, sp, back, nil, cycle]

  # An interrupt taken just as the processor reaches an instruction has the emulator record that
  # instruction twice. Interrupts nest, so a second place can wait to be come back to before the
  # first is, and the call to play must still count once.
  def test_a_play_reached_twice_over_nested_interrupts_is_one_play
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(recording_game(every: 37))
    log = VBlank::IR::Backends::GBC::SoundLog.new(rom.built)
    play = rom.built.code.fetch("rt_clip_play").address
    check = rom.built.code.fetch("rt_wake_check").address
    hardware = VBlank::Console::GBCHardware

    log.read([arrival(play, sp: 100, cycle: 1),
              arrival(hardware::TIMER_VECTOR, sp: 98, back: play, cycle: 2),
              arrival(check, sp: 80, cycle: 3),
              arrival(hardware::STAT_VECTOR, sp: 78, back: check, cycle: 4),
              arrival(check, sp: 80, cycle: 5),
              arrival(play, sp: 100, cycle: 6),
              arrival(play, sp: 100, cycle: 7)]) # a second call

    assert_equal [1, 7], log.recording_cycles
  end

  # The instruction an interrupt comes back to is the one it broke into, so their stacks match.
  # One that broke in at another depth is not waiting on the last arrival, and the next run of
  # that place at the last arrival's depth is a run of its own.
  def test_an_interrupt_at_another_depth_does_not_swallow_the_next_play
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(recording_game(every: 37))
    log = VBlank::IR::Backends::GBC::SoundLog.new(rom.built)
    play = rom.built.code.fetch("rt_clip_play").address

    log.read([arrival(play, sp: 100, cycle: 1),
              arrival(VBlank::Console::GBCHardware::TIMER_VECTOR, sp: 60, back: play, cycle: 2),
              arrival(play, sp: 100, cycle: 3)])

    assert_equal [1, 3], log.recording_cycles
  end

  # An interrupt's own code can reach the place that was interrupted, deeper in the stack, and
  # that is a second run of it.
  def test_a_play_made_by_the_interrupt_that_broke_into_a_play_is_its_own
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(recording_game(every: 37))
    log = VBlank::IR::Backends::GBC::SoundLog.new(rom.built)
    play = rom.built.code.fetch("rt_clip_play").address

    log.read([arrival(play, sp: 100, cycle: 1),
              arrival(VBlank::Console::GBCHardware::TIMER_VECTOR, sp: 98, back: play, cycle: 2),
              arrival(play, sp: 60, cycle: 3),
              arrival(play, sp: 100, cycle: 4)])

    assert_equal [1, 3], log.recording_cycles
  end

  # A run stopped after a frame stops inside the next pass. Where that pass plays or stops the
  # recording, the interpreter has logged what the call made and the cartridge still holds it.
  def test_a_run_that_ends_inside_a_pass_with_a_play_or_stop_agrees
    [14, 21].each { |frames| played(recording_game(every: 3, stop_every: 7), frames: frames) }
  end

  # A cartridge whose log is wrong in its last entry.
  class LastEntryWrong < VBlank::IR::Backends::GBC::CheckedRun
    private def audio_played = super[0...-1] << [:stop_music]
  end

  # The nearest wrong cartridge: that pass is left out, and the one before it is still held.
  def test_the_last_finished_pass_is_still_held_where_the_run_ends_inside_a_play
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      LastEntryWrong.new.run(recording_game(every: 3, stop_every: 7), frames: 14)
    end

    assert_match(/entry \d+ of the sound log: cartridge has \[:stop_music\]/, error.message)
  end

  # The cartridge can have logged the first of that pass's calls and not yet the second.
  def test_a_run_that_ends_between_two_calls_of_a_pass_agrees
    played(recording_game(every: 4, stop_every: 3, work: 113, driver: { interrupts_per_second: 120 }), frames: 90)
  end

  # Nothing sounds until the pass a run of 20 frames ends in, which plays a recording and stops
  # it, or with +calls+ false does not: the mixer sounds the same either way.
  private def calls_in_last_pass_game(calls:)
    tune = Game.tune
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("LAST PASS", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver(interrupts_per_second: Game::WAKES)
      enable_sound
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      spin = var(:spin, 0)
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if count == 1000 # in the cartridge, and never reached
        repeat(300) { spin += 1 }
        if count == 19
          if calls
            hum.play(loop: true)
            hum.stop
          else
            spin += 0
          end
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # A cartridge of one game held to the interpreter playing another.
  class Against < VBlank::IR::Backends::GBC::CheckedRun
    attr_writer :interpreted_program

    private def play_on_interpreter(_program, *rest) = super(@interpreted_program, *rest)
  end

  # The nearest wrong cartridge: the calls of the pass the run ends in are lost.
  def test_a_play_and_stop_lost_in_the_pass_a_run_ends_in_are_refused
    run = Against.new
    run.interpreted_program = calls_in_last_pass_game(calls: true)

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run.run(calls_in_last_pass_game(calls: false), frames: 20)
    end

    assert_match(/the pass the run ends in played and stopped recordings as \[\] in the cartridge/, error.message)
  end

  # The emulator's report of a cartridge that reaches the routine making a play or stop 20 lines
  # later than this one does.
  class LateCallLog < VBlank::IR::Backends::GBC::SoundLog
    CYCLES = 20 * 912

    def initialize(built, **options)
      super
      @making = %w[rt_clip_play_held rt_clip_stop_held].filter_map { |name| built.code[name]&.address }
    end

    def read(arrivals)
      super(arrivals.map { |arrival| @making.include?(arrival.first) ? arrival[0...-1] << (arrival.last + CYCLES) : arrival })
    end
  end

  class LateCall < VBlank::IR::Backends::GBC::CheckedRun
    private def start_run(program)
      super
      @sound_log = LateCallLog.new(@places, blank_of_wake: blank_of_wake(program))
    end
  end

  # A call is dated by the last look before it, so one made long after that look would be heard
  # late with its entry still in its place. The log alone does not show it, and the check does.
  def test_a_play_made_long_after_its_last_look_for_a_wake_is_refused
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      LateCall.new.run(recording_game(every: 3, stop_every: 7), frames: 30)
    end

    assert_match(/made 2\d lines after the last look/, error.message)
  end

  # Rows flat, and a status bar that covers sprites, whose line has an interrupt of its own that
  # waits for the line's end: a game that plays and stops the recording again and again.
  private def covering_bar_game(gap: 7)
    tune = Game.tune
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("COVERING BAR", consoles: %i[gbc]) do
      screen :tiled
      image(:stripe, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :stripe
      background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      tiles :bar_tiles, "#" => :stripe
      bar = status_bar(:score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: 128)
      bar.covers_sprites = true
      sprite :stripe, at: [40, 124]
      sound_driver(interrupts_per_second: Rational(8000, 96))
      enable_sound
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      count = var(:count, 0)
      spin = var(:spin, 0)
      game_loop do
        music.play 0 if count == 1
        repeat(25) do
          hum.stop
          repeat(gap) { spin += 1 }
          hum.play(loop: true)
          spin += 1
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  def test_calls_beside_a_status_bar_that_covers_sprites_are_made_in_the_time_it_leaves
    played(covering_bar_game, frames: 40)
  end

  # The nearest wrong cartridge: the same game, its calls made long after their looks.
  def test_a_play_made_long_after_its_last_look_beside_a_covering_bar_is_refused
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { LateCall.new.run(covering_bar_game, frames: 40) }

    assert_match(/made 2\d lines after the last look/, error.message)
  end

  # The longest the console goes between two vertical blanks' interrupts in +frames+ frames of
  # +program+, in frames, from the emulator.
  private def longest_wait_between_blanks(program, frames:)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      core.record_arrivals([VBlank::Console::GBCHardware::VBLANK_VECTOR])
      cycles = Array.new(frames) do
        core.run_frame
        core.take_arrivals.map(&:last)
      end.flatten
      core.destroy
      cycles.each_cons(2).map { |from, to| (to - from).fdiv(2 * 70_224) }.max
    end
  end

  # Clearing the sample timer's request writes every pending request back, so one the blank makes
  # between the read and the write is written over, and the game waits a whole frame more. This
  # game's plays reach that moment within the frames run.
  def test_a_play_that_clears_the_timers_request_as_the_blank_begins_loses_no_blank
    assert_operator longest_wait_between_blanks(covering_bar_game(gap: 12), frames: 90), :<, 1.5
  end

  # The frames of +range+ in which the console takes no interrupt of the display's from line
  # +line+ of the screen to the blank, from the emulator.
  private def frames_with_no_line_interrupt_from(line, program, range)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      vectors = [VBlank::Console::GBCHardware::STAT_VECTOR, VBlank::Console::GBCHardware::VBLANK_VECTOR]
      core.record_arrivals(vectors)
      frames = Array.new(range.end + 1) do
        core.run_frame
        core.take_arrivals
      end
      core.destroy
      start = start_of_line_144(frames)
      range.reject do |at|
        frames[at].any? { |arrival| ((144 + (((arrival.last - start) % (154 * 912)) / 912.0)) % 154).between?(line - 1, 143.9) }
      end
    end
  end

  # Where line 144 starts, in the emulator's clock within a frame (912 a line, 154 lines): the
  # soonest a blank's interrupt is taken.
  private def start_of_line_144(frames)
    blank = VBlank::Console::GBCHardware::VBLANK_VECTOR
    frames.drop(10).flatten(1).filter_map { |pc, *, cycle| cycle % (154 * 912) if pc == blank }.min
  end

  # A line match written over the same way leaves a status bar's sprites on: the bar's interrupt
  # never comes. This game's plays reach that moment in some of these frames.
  def test_a_play_that_clears_the_timers_request_as_the_bars_line_begins_loses_no_interrupt
    assert_empty frames_with_no_line_interrupt_from(128, covering_bar_game(gap: 31), 100..200)
  end

  # A recording coming round is logged at its frame's blank, ahead of the notes of every wake after
  # it, in a pass that takes several frames too.
  def test_a_recording_comes_round_before_the_notes_of_the_wakes_after_its_blank
    [1, 37].each { |every| played(recording_game(every: every), frames: 120) }
  end

  # The publish of a pass can run past the blank it named, and the pass then ends a blank later. A
  # wake made to wait for the next pass in between is this pass's.
  def test_a_pass_that_ends_a_blank_later_plays_the_wakes_that_waited_on_the_first
    played(recording_game(every: 1, driver: { interrupts_per_second: Game::WAKES }, loop_it: false), frames: 60)
  end

  # A wake that comes due in a blank whose interrupt is not taken yet holds the interrupt off until
  # it ends, and the blank's copies then run into the frame, so it waits for them.
  def test_a_wake_in_a_blank_not_yet_taken_leaves_the_copies_in_the_blank
    played(recording_game(every: 5, driver: { interrupts_per_second: Game::WAKES }), frames: 180)
  end

  # A play or a stop is logged after every wake due before the game made it, though a line's
  # interrupt finds a wake as much as a line late, and after every blank passed by then.
  def test_a_play_or_stop_is_logged_after_the_wakes_and_blanks_before_it
    played(recording_game(every: 3, stop_every: 7), frames: 100)
    played(recording_game(every: 3, stop_every: 7, work: 3000, driver: { interrupts_per_second: Game::WAKES }), frames: 100)
  end

  # A wake comes due at the start of a line, so one due later in the line of a play or stop has not
  # come due yet: it is logged after the call, though it is due before the clock the call was at.
  def test_a_wake_due_later_in_the_line_of_a_play_or_stop_comes_after_it
    played(recording_game(every: 4, stop_every: 3, work: 178, driver: { interrupts_per_second: 120 }), frames: 40)
  end

  # The runtime reads the screen's first drawn line as the blank's last, the line before it, so a
  # play or stop made after a look there comes before the wakes due at the first drawn line.
  def test_a_play_or_stop_on_the_first_drawn_line_is_dated_as_the_runtime_counts_it
    played(recording_game(every: 1, stop_every: 7, work: 89, driver: { interrupts_per_second: 120 }), frames: 84)
  end

  # A wake due in the blank is found by the display's line match, which can come while a sample of
  # the recording plays. It is asked about again on the next line, not a frame on.
  def test_a_wake_due_in_the_blank_while_a_sample_plays_is_played_in_that_frame
    played(recording_game(every: 3, stop_every: 11, work: 20_000, driver: { interrupts_per_second: Game::WAKES }), frames: 40)
  end

  # Where the wakes are held off, what holds them asks once they are let on, so the line is not
  # asked about again: the interrupts it would take run the blank's copies into the frame.
  def test_a_line_match_while_the_wakes_are_held_off_leaves_the_copies_in_the_blank
    played(recording_game(every: 3, driver: { interrupts_per_second: Game::WAKES }), frames: 285)
  end

  # With bent rows a row's interrupt comes every line and a wake takes a bit over twice as long, so
  # one is held for the blank's copies from further before the blank.
  def test_a_wake_a_bent_screen_makes_long_leaves_the_copies_in_the_blank
    played(recording_game(every: 5, driver: { interrupts_per_second: 37 }), frames: 30)
  end

  # At 200 wakes a second a wake held past its pass's end is moved to the waiting ones, and another
  # comes due while their run has yet to play it: it waits behind the moved one. The first such
  # wake is after nine seconds of play.
  def test_a_wake_queued_behind_a_hold_moved_to_the_waiting_ones_agrees
    played(recording_game(every: 1, work: 100, driver: { interrupts_per_second: 200 }), frames: 560)
  end

  # How many lines after the start of its line each wake due on the blank's last line was decided.
  private def lateness_on_last_blank_line(program, frames:)
    run = played(program, frames: frames)
    timeline = VBlank::IR::SoundTimeline.of(program)
    frame = program.described_console.cycles_a_frame * 2 # the processor runs at double speed
    line = frame / VBlank::Console::GBCHardware::LINES
    first_blank = run.blank_cycles.each_with_index.map { |cycles, at| cycles - (at * frame) }.min
    decided = run.sound_arrivals.select { |arrival| arrival.kind == :wake_decided }

    decided.each_with_index.filter_map do |arrival, at|
      moment = Rational(timeline.timer_wake(at + 1), program.described_console.cycles_a_frame)
      due = (((moment - 1) * frame) / line).ceil # in lines from the first blank
      (arrival.cycle - first_blank).fdiv(line) - due if due % VBlank::Console::GBCHardware::LINES == 9
    end
  end

  # A wake due on the blank's last line has no line after it to move LYC to, so the drawn rows are
  # told to ask from the first on: it is found as the screen starts, not at the next blank.
  def test_a_wake_due_on_the_blanks_last_line_is_found_as_the_screen_starts
    program = recording_game(every: 1, driver: { interrupts_per_second: 120 })
    late = lateness_on_last_blank_line(program, frames: 300)
    blank = VBlank::Console::GBCHardware::LINES - VBlank::Console::GBCHardware::SCREEN_HEIGHT

    refute_empty late
    assert_operator late.max, :<, blank
  end

  # The nearest wrong cartridge: the same log with the first note after a lap ahead of it, as a lap
  # counted a frame late would have it.
  def test_a_note_logged_ahead_of_the_lap_before_it_is_refused
    run = played(recording_game(every: 37), frames: 120)
    made = run.audio_played
    lap = made.each_index.select { |at| made[at].first == :sample }.fetch(1) # the first is the play
    moved = made.dup
    moved[lap], moved[lap + 1] = moved[lap + 1], moved[lap]

    assert_match(/entry #{lap} of the sound log/, VBlank::IR::Backends::GBC::CheckedRun.sounds_difference(made, moved))
  end
end
