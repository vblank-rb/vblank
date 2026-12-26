# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game with rows bent by scroll_each_row, a tune on the sound driver's timer, a recording and a
# chime asked for again and again. The recording's timer is taken by its samples, so the driver's
# wakes come on the display's interrupt (Runtime::LineWakes), and a pass can span several frames.
# Each pass is held to the interpreter's picture and each entry of the sound log to its place
# (GBC::CheckedRun).
class TestGBCSoundDriverTimerRecordingOrder < Minitest::Test
  runs_on_the_main_ractor! # one test builds with a line of the runtime's changed for the build

  Game = SoundMomentsGame

  # A call, six machine cycles of four of the emulator's clock each, against the 912 of a line.
  LONGEST_INSTRUCTION_LINES = 24.0 / 912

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
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      water.scroll_each_row { |row| row & 7 }
      count = 0
      spin = 0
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
  private def calls_in_last_pass_game(calls:, beep: false)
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
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      water.scroll_each_row { |row| row & 7 }
      count = 0
      spin = 0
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
        beep(:blip) if beep && count == 19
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

  # The game's own sounds of that pass are held too, beside its calls.
  def test_a_beep_beside_a_call_in_the_pass_a_run_ends_in_agrees
    played(calls_in_last_pass_game(calls: true, beep: true), frames: 20)
  end

  def test_a_beep_lost_beside_a_call_in_the_pass_a_run_ends_in_is_refused
    run = Against.new
    run.interpreted_program = calls_in_last_pass_game(calls: true, beep: true)

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run.run(calls_in_last_pass_game(calls: true), frames: 20)
    end

    assert_match(/made these sounds of the game's own as \[\] in the cartridge and \[\[:beep/, error.message)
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

  # A painted screen written with far more text than a blank can copy, so the copies of one pass
  # go on over many blanks. With +recording+ a looping one plays from the second pass.
  private def copying_game(recording:, driver: {})
    tune = Game.tune
    chime = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("COPYING", consoles: %i[gbc]) do
      screen :bitmap
      sound_driver(**driver)
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm if recording
      count = 0
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if recording && count == 2
        if count % 12 == 4
          16.times { |row| draw_text "COPIES ON COPIES #{row}", 4, row * 8, :white }
        elsif count % 12 == 8
          clear_screen :black
        end
        effects.play :chime
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # A tune with a note on each of three parts at every one of its steps.
  private def busy_tune
    score = VBlank::Audio::Score
    notes = ->(key) { (0...32).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    score.new(tempo: 240, ticks_per_beat: 48, length: 32,
              parts: [score::Part.new(notes: notes.call(:C4)), score::Part.new(notes: notes.call(:E4)),
                      score::Part.new(plays: :noise, notes: notes.call(:A5))])
  end

  # A painted screen beside a tune and, with +recording+, a looping recording: +rows+ lines of
  # text drawn a third of the way into every +every+ passes, and cleared two thirds of the way.
  # With +chime+ one is asked for every pass.
  private def repainting_game(rows:, every:, driver: {}, chime: false, tune: Game.tune, recording: true)
    ring = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("REPAINTING", consoles: %i[gbc]) do
      screen :bitmap
      sound_driver(**driver)
      effects = sound_effects :sfx, { chime: ring } if chime
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm if recording
      count = 0
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if recording && count == 2
        if count % every == every / 3
          rows.times { |row| draw_text "COPIES ON COPIES #{row}", 4, row * 8, :white }
        elsif count % every == every * 2 / 3
          clear_screen :black
        end
        effects.play :chime if chime
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # A tiled screen with six rows of cells changed every pass.
  private def retiling_game(driver:, tune:)
    VBlank.game("RETILING", consoles: %i[gbc]) do
      screen :tiled
      image(:on, "." => :transparent, "#" => :red) { (["########"] * 8).join("\n") }
      image(:off, "." => :transparent, "#" => :blue) { (["##..##.."] * 8).join("\n") }
      tiles :blocks, "#" => :on, "o" => :off
      wall = background :wall, tiles: :blocks, map: Array.new(18) { "o" * 20 }
      sound_driver(**driver)
      music = songs :music, [tune]
      count = 0
      game_loop do
        music.play 0 if count == 1
        if count % 2 == 0
          repeat(6) { |row| repeat(20) { |column| wall.set_tile column, row, "#" } }
        else
          repeat(6) { |row| repeat(20) { |column| wall.set_tile column, row, "o" } }
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # How many passes of +program+ end in +frames+ frames of its cartridge.
  private def passes_in(program, frames:) = pass_ends(program, frames: frames).size

  # The most frames one pass of +program+ takes in +frames+ frames.
  private def longest_pass(program, frames:)
    [*pass_ends(program, frames: frames), frames].each_cons(2).map { |first, second| second - first }.max
  end

  # How many of a recording's samples +program+ loses in +frames+ frames. The timer's interrupt
  # keeps one raise pending, so a second raise before the first is answered is a sample lost.
  private def lost_samples(program, frames:)
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    vector = VBlank::Console::GBCHardware::TIMER_VECTOR
    VBlank::Diagnostics::Emulator.with_cartridge(cartridge, file_name: "game.gbc") do |core|
      core.record_arrivals([vector])
      core.watch_raises
      answered = []
      raised = []
      frames.times do
        core.run_frame
        answered.concat(core.take_arrivals.map(&:last))
        raised.concat(core.take_raises)
      end
      answered.sum do |cycle|
        waiting = raised.take_while { |at| at <= cycle }.size
        raised.shift(waiting)
        [waiting - 1, 0].max
      end
    end
  end

  # The frame of each end of a pass of +program+ in +frames+ frames of its cartridge.
  private def pass_ends(program, frames:)
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    wait = cartridge.built.code.fetch("rt_wait_vblank_buttons").address
    VBlank::Diagnostics::Emulator.with_cartridge(cartridge, file_name: "game.gbc") do |core|
      core.record_arrivals([wait])
      (1..frames).flat_map do |frame|
        core.run_frame
        core.take_arrivals.map { frame }
      end
    end
  end

  # Samples and a wake can take so much of every blank that a long run of the painted screen's
  # tiles never fits in what is left. A blank sends part of it: the game stopped for good where it
  # sent none. Each count is a little under what these games do with no wake held for a share.
  def test_a_small_painted_screen_beside_a_recording_keeps_sending_its_copies
    { [1, 2] => 179, [2, 2] => 109, [2, 3] => 160, [2, 5] => 224 }.each do |(rows, every), passes|
      assert_operator passes_in(repainting_game(rows: rows, every: every), frames: 600), :>=, passes, "#{rows} rows every #{every}"
    end
  end

  # A wake that comes due about once a frame comes due beside every blank of a long copy. A share
  # of the copies that sent nothing keeps its wakes held, so the next blank is the copies' own:
  # played there, the wake takes that blank's room too, and the screen stands still for seconds.
  # Each count is a frame or three over what these games take with no wake played between the
  # blanks of a pass.
  def test_a_wake_due_about_once_a_frame_leaves_a_long_copy_its_blanks
    [299 / 5r, 4096 / 69r].each do |rate|
      driver = { interrupts_per_second: rate }
      [[false, 4], [true, 7]].each do |recording, longest|
        game = repainting_game(rows: 2, every: 3, driver: driver, tune: busy_tune, recording: recording)

        assert_operator longest_pass(game, frames: 1200), :<=, longest, "painted at #{rate.to_f}, recording #{recording}"
      end
      assert_operator longest_pass(retiling_game(driver: driver, tune: busy_tune), frames: 1200), :<=, 7, "tiled at #{rate.to_f}"
    end
  end

  # A game that asks for a chime every pass and, a third of the way into every twelve passes,
  # has +rows+ rows to copy, and as many again to clear: of text on a painted screen, or of cells
  # on a tiled one.
  private def crowded_game(kind:, rate:, rows: 16, tune: Game.tune, recording: true)
    ring = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("CROWDED", consoles: %i[gbc]) do
      screen(kind == :tiled ? :tiled : :bitmap)
      if kind == :tiled
        image(:on, "." => :transparent, "#" => :red) { (["########"] * 8).join("\n") }
        image(:off, "." => :transparent, "#" => :blue) { (["##..##.."] * 8).join("\n") }
        tiles :blocks, "#" => :on, "o" => :off
        wall = background :wall, tiles: :blocks, map: Array.new(18) { "o" * 20 }
      end
      sound_driver(**(rate ? { interrupts_per_second: rate } : {}))
      effects = sound_effects :sfx, { chime: ring }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm if recording
      count = 0
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if recording && count == 2
        if kind == :tiled
          if count % 12 == 4
            repeat(rows) { |row| repeat(20) { |column| wall.set_tile column, row, "#" } }
          elsif count % 12 == 0
            repeat(rows) { |row| repeat(20) { |column| wall.set_tile column, row, "o" } }
          end
        elsif count % 12 == 4
          rows.times { |row| draw_text "COPIES ON COPIES #{row}", 4, row * 8, :white }
        elsif count % 12 == 8
          clear_screen :black
        end
        effects.play :chime
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # A share that sent nothing leaves the pass's end where it was, so a wake due after it waits.
  # Where the copies are all made at the next blank, the pass ends there, and that wake is heard
  # in it.
  def test_the_copies_made_after_a_share_that_sent_nothing_end_the_pass_on_their_blank
    played(crowded_game(kind: :painted, rate: 160, rows: 9, recording: false), frames: 60)
    played(crowded_game(kind: :painted, rate: 120, tune: busy_tune), frames: 60)
    played(crowded_game(kind: :tiled, rate: nil), frames: 60)
  end

  # Two shares in a row that keep their wakes leave more of them to play than the next blank has
  # room for, so the one after a share that kept its wakes plays them.
  def test_no_two_shares_in_a_row_keep_their_wakes
    played(crowded_game(kind: :tiled, rate: 120, tune: busy_tune), frames: 60)
  end

  # A run of tiles is copied in parts with interrupts let in between them: a part the console's
  # copy hardware holds the processor for longer than a sample's period loses that sample.
  def test_a_long_copy_beside_a_recording_loses_no_sample
    assert_equal 0, lost_samples(repainting_game(rows: 16, every: 3), frames: 600)
  end

  # An interrupt between the look at the line and the start of a copy makes the copy late, past
  # the blank, where the display drops its tiles.
  def test_a_copy_starts_in_the_blank_with_wakes_and_samples_due_beside_it
    played(repainting_game(rows: 16, every: 12, driver: { interrupts_per_second: 64 }, chime: true), frames: 30)
  end

  # The display reads the top row first, as the blank ends. A line of text there, sent late in the
  # blank, has its cells written before then: waited for cell by cell, they land after the display
  # has drawn the row.
  def test_a_line_of_text_on_the_top_row_beside_a_recording_is_up_in_time
    played(repainting_game(rows: 1, every: 2, chime: true), frames: 90)
  end

  # A wake of the sound driver's can take lines between a run's start and its cells' writes, so
  # a run on the top rows that would start late in the blank waits for the next one.
  def test_a_run_on_the_top_rows_is_not_started_late_in_the_blank
    played(repainting_game(rows: 2, every: 2, chime: true, driver: { interrupts_per_second: 200 }), frames: 90)
  end

  # A game whose every blank starts later than the top rows' last line still sends them, since a
  # run waits for the next blank once only. Here no line of the blank is early enough.
  def test_a_run_on_the_top_rows_waits_for_one_blank_only
    with_top_rows_last_line(VBlank::Console::GBCHardware::SCREEN_HEIGHT - 1) do
      played(repainting_game(rows: 2, every: 2), frames: 30)
    end
  end

  private def with_top_rows_last_line(line)
    paint = VBlank::IR::Backends::GBC::Runtime::Paint
    written = paint::TOP_ROWS_LAST_LINE
    paint.module_eval { remove_const(:TOP_ROWS_LAST_LINE) && const_set(:TOP_ROWS_LAST_LINE, line) }
    yield
  ensure
    paint.module_eval { remove_const(:TOP_ROWS_LAST_LINE) && const_set(:TOP_ROWS_LAST_LINE, written) }
  end

  # A recording's samples and the display's wakes come by interrupt while the painted screen is
  # copied. One that lands in a run of tiles makes its cells' writes late, past the blank, where
  # the display drops them: a piece of the text never shows.
  def test_a_long_copy_beside_a_recording_leaves_the_painted_screen_whole
    played(copying_game(recording: true, driver: { interrupts_per_second: 200 }), frames: 70)
  end

  # A tiled screen whose top rows change every third pass, beside a song, a chime and a looping
  # recording.
  private def changing_tiles_game(rows:, driver:)
    tune = Game.tune
    chime = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("CHANGING", consoles: %i[gbc]) do
      screen :tiled
      image(:on, "." => :transparent, "#" => :red) { (["########"] * 8).join("\n") }
      image(:off, "." => :transparent, "#" => :blue) { (["##..##.."] * 8).join("\n") }
      tiles :blocks, "#" => :on, "o" => :off
      wall = background :wall, tiles: :blocks, map: Array.new(18) { "o" * 20 }
      sound_driver(**driver)
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      count = 0
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if count == 2
        if count % 6 == 3
          repeat(rows) { |row| repeat(20) { |column| wall.set_tile column, row, "#" } }
        elsif count % 6 == 0
          repeat(rows) { |row| repeat(20) { |column| wall.set_tile column, row, "o" } }
        end
        effects.play :chime
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # A wake is held for the copies of the blank it comes due at, and played as that blank's share of
  # them ends: held until the last copy, the wakes behind it wait too, and the music stops.
  def test_wakes_are_played_between_the_blanks_of_a_long_copy
    played(copying_game(recording: false), frames: 40)
  end

  def test_wakes_are_played_between_the_blanks_of_a_long_copy_beside_a_recording
    played(copying_game(recording: true), frames: 40)
  end

  # At 200 wakes a second a wake made to wait in one blank is played as that blank's share ends,
  # and another waits in a later blank of the same wait.
  def test_a_wake_waits_again_in_a_later_blank_of_a_long_copy
    played(copying_game(recording: false, driver: { interrupts_per_second: 200 }), frames: 40)
  end

  # A recording's samples and wakes can fall between the cells of a tiled screen too: a few,
  # written one by one and four at a time, and many, copied a half row at a time.
  def test_a_few_cells_changed_beside_a_recording_are_all_written
    played(changing_tiles_game(rows: 6, driver: { interrupts_per_second: 160 }), frames: 45)
  end

  def test_half_rows_of_cells_copied_beside_a_recording_are_all_written
    played(changing_tiles_game(rows: 14, driver: { interrupts_per_second: 200 }), frames: 70)
  end

  # A pass copied in shares ends on a later blank, and the check reads a wake due after the last
  # one as the next pass's. This game holds such a wake behind one still to be played.
  def test_a_wake_due_after_the_blank_the_last_cells_are_written_at_is_the_next_passs
    played(changing_tiles_game(rows: 6, driver: { interrupts_per_second: 200 }), frames: 200)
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
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      count = 0
      spin = 0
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
        frames[at].any? { |arrival| line_match_taken?((144 + (((arrival.last - start) % (154 * 912)) / 912.0)) % 154, line) }
      end
    end
  end

  # Whether an interrupt taken on display line +taken+ is late enough to be +line+'s match, which
  # is asked for as the line before begins.
  private def line_match_taken?(taken, line) = taken.between?(line - 1 - LONGEST_INSTRUCTION_LINES, 143.9)

  # Where line 144 starts, in the emulator's clock within a frame (912 a line, 154 lines): the
  # soonest a blank's interrupt is taken. An interrupt waits for the instruction under way (Pan
  # Docs, "Interrupt Handling"), so that can be up to one instruction after the line began, and
  # another line's interrupt, taken at once, measures that much before its line.
  private def start_of_line_144(frames)
    blank = VBlank::Console::GBCHardware::VBLANK_VECTOR
    frames.drop(10).flatten(1).filter_map { |pc, *, cycle| cycle % (154 * 912) if pc == blank }.min
  end

  # A line match written over the same way leaves a status bar's sprites on: the bar's interrupt
  # never comes. Which of these games' plays reaches that moment depends on where the code's
  # timing falls, so there are several.
  def test_a_play_that_clears_the_timers_request_as_the_bars_line_begins_loses_no_interrupt
    [17, 40, 60, 117].each do |gap|
      assert_empty frames_with_no_line_interrupt_from(128, covering_bar_game(gap: gap), 100..200), "gap #{gap}"
    end
  end

  def test_an_interrupt_a_line_early_is_not_taken_for_the_lines_match
    assert line_match_taken?(127 - LONGEST_INSTRUCTION_LINES, 128)
    refute line_match_taken?(126.0, 128)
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
