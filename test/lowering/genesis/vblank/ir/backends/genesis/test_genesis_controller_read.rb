# frozen_string_literal: true

require "test_helper"
require "stringio"

# The controllers read beside a sound processor that reads a recording from the cartridge
# (Genesis::Runtime::ControllerRead).
class TestGenesisControllerRead < Minitest::Test
  # Thirty samples of a square wave, up then down.
  CLIP = (([100] * 15) + ([-100] * 15)) * 600
  FRAMES = 600

  # A game with a recording looping and another played over it now and then, a button counted for
  # the last player, and +work+ turns of a loop in each pass.
  private def looping_game(players: 2, rate: 13_317, work: 0)
    VBlank.game("PADS LOOP", consoles: %i[genesis], players: players) do
      enable_sound
      horn = sample :horn, pcm: CLIP, rate: rate
      bell = sample :bell, pcm: CLIP, rate: 11_025
      n = var :n, 0
      steps = var :steps, 0
      sum = var :sum, 0
      game_loop do
        horn.play(loop: true) if n == 3
        bell.play if n % 90 == 40
        n += 1
        steps += 1 if held(:right, player: players)
        work.times { |turn| sum = (sum + n + turn) & 0xFFFF } if work > 0
      end
    end
  end

  # A game whose passes take one, two and three frames in turn, counting each button.
  private def counting_game(players: 1, button: :b, turns: PASS_TURNS)
    VBlank.game("PADS COUNT", consoles: %i[genesis], players: players) do
      enable_sound
      sample(:horn, pcm: CLIP, rate: 13_317).play(loop: true)
      n = var :n, 0
      sum = var :sum, 0
      pressed_count = var :pressed_count, 0
      held_count = var :held_count, 0
      others = var :others, 0
      before = var :before, 0
      one = var :one, 0
      two = var :two, 0
      three = var :three, 0
      game_loop do
        took = frames_since_power_on - before
        before = frames_since_power_on
        one += 1 if took == 1
        two += 1 if took == 2
        three += 1 if took == 3
        n += 1
        pressed_count += 1 if pressed(:a)
        held_count += 1 if held(button)
        (2..players).each { |player| others += player if pressed(:a, player: player) }
        work = (n % 3) * turns
        work.times { |turn| sum = (sum + n + turn) & 0xFFFF }
      end
    end
  end

  # Turns of the loop that add about a frame to a pass.
  PASS_TURNS = 1_200

  # Presses that last one frame, most of them inside a pass of two or three frames, and buttons held
  # for a few, on each controller in turn.
  def buttons_pressed(frame, players, button)
    names = []
    names << :a if frame % 7 == 3
    names << button if frame % 11 < 4
    (2..players).each { |player| names << :"p#{player}_a" if frame % (5 + player) == 2 }
    names
  end

  private def assert_buttons_as_interpreter(players: 1, button: :b)
    test = self
    run = game_player.input_each_frame { |frame| test.buttons_pressed(frame, players, button) }
                     .run(counting_game(players: players, button: button).program(console: :genesis), frames: 120)

    %i[one two three].each { |length| assert_operator run[length], :>, 5, "passes of #{length} frames" }
    assert_operator run[:pressed_count], :>, 3
    assert_operator run[:held_count], :>, 3
  end

  def test_every_frames_buttons_as_the_interpreter_with_one_pad = assert_buttons_as_interpreter

  def test_every_frames_buttons_as_the_interpreter_with_six_buttons = assert_buttons_as_interpreter(button: :x)

  def test_every_frames_buttons_as_the_interpreter_with_two_pads = assert_buttons_as_interpreter(players: 2)

  def test_every_frames_buttons_as_the_interpreter_with_a_team_player = assert_buttons_as_interpreter(players: 4)

  # Where the sound processor's program copies a byte from the cartridge.
  private def copy_instructions
    z80 = VBlank::IR::Backends::Genesis::Runtime::Recordings.driver(glides: false)
    z80.code.each_cons(2).with_index.filter_map { |pair, at| at if pair == [0xED, 0xA0] }
  end

  # The reads of the controllers that a read of the cartridge by the sound processor fell inside,
  # and how many reads of the controllers and of the cartridge there were: by the emulator's record
  # of the 68000 at the read's first and last instructions, and of the Z80 at each instruction that
  # copies from the cartridge.
  private def reads_beside_cartridge_reads(game, players:, frames: 300, copies: copy_instructions)
    with_core(game, players: players) do |core, code|
      starts, ends = code.fetch_values("rt_pad_read", "rt_pad_read_done")
      core.watch_arrivals([starts, ends])
      core.watch_z80_arrivals(copies)
      port_reads = []
      cartridge_reads = []
      frames.times do
        core.run_frame
        port_reads.concat(core.take_arrivals.last)
        cartridge_reads.concat(core.take_z80_arrivals.last.map(&:last))
      end
      spans = port_reads.slice_after { |address, _| address == ends }.filter_map { |span| (span.first.last - Z80_COPY_CYCLES)..span.last.last if span.size == 2 }
      cartridge_reads.sort!
      spoiled = spans.count do |span|
        first = cartridge_reads.bsearch { |clock| clock >= span.begin }
        first && first <= span.end
      end
      [spoiled, spans.size, cartridge_reads.size]
    end
  end

  # One copy of a byte from the cartridge, in the master clock's cycles: an LDI, 16 of the Z80's.
  Z80_COPY_CYCLES = 16 * 15

  private def assert_no_read_beside_a_cartridge_read(players:, work: 0)
    spoiled, reads, copied = reads_beside_cartridge_reads(looping_game(players: players, work: work), players: players)

    assert_operator reads, :>, 90
    assert_operator copied, :>, 10_000
    assert_equal 0, spoiled, "reads of the controllers with the sound processor on the cartridge, of #{reads}"
  end

  def test_no_read_of_the_controllers_while_the_sound_processor_reads_the_cartridge
    assert_no_read_beside_a_cartridge_read(players: 2)
  end

  def test_no_read_of_a_team_player_while_the_sound_processor_reads_the_cartridge
    assert_no_read_beside_a_cartridge_read(players: 4)
  end

  def test_no_read_beside_a_cartridge_read_in_passes_that_run_late
    assert_no_read_beside_a_cartridge_read(players: 2, work: PASS_TURNS * 2)
  end

  # The nearest wrong settle, one that reads without looking, is caught by the same count.
  def test_a_settle_that_does_not_look_is_caught
    VBlank::IR::Backends::Genesis::Runtime::ControllerRead.with_settle_that_never_looks do
      spoiled, = reads_beside_cartridge_reads(looping_game(work: PASS_TURNS * 2), players: 2)

      assert_operator spoiled, :>, 0
    end
  end

  # The cartridge played in the emulator, the block given the core and the places of the code's
  # labels before the first frame.
  private def with_core(game, players: 2)
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "pads.gen")
      rom.write(path)
      core = VBlank::Diagnostics::Emulator.open_genesis(path)
      core.plug_in_team_player(six_buttons: false) if players > 2
      yield core, rom.built.code
    ensure
      core&.destroy
    end
  end

  # The master clock's cycles the 68000 spends each frame in a loop that waits to look again.
  private def wait_cycles(game, players: 2, frames: FRAMES, labels: /\Art_(z80_kept_off_for_pad|pads_\w+)_wait\z/)
    with_core(game, players: players) do |core, code|
      places = code.to_a.sort_by(&:last)
      waits = places.each_cons(2).filter_map { |(name, at), (_, after)| (at...after) if name.to_s.match?(labels) }
      core.run_frame
      core.take_processor_time
      (1...frames).map do
        core.run_frame
        core.take_processor_time.sum { |address, cycles| waits.any? { |range| range.cover?(address) } ? cycles : 0 }
      end
    end
  end

  # The longest wait in a frame, exact. Before, the 68000 counted down longer than a whole chunk
  # copy before it looked again: 13832.
  LONGEST_WAIT_CYCLES = 9436

  def test_the_wait_for_the_sound_processor_is_short
    assert_equal LONGEST_WAIT_CYCLES, wait_cycles(looping_game).max
  end
  # A pass that has run past its blank has its read settled inside the interrupt, where no work
  # overlaps the wait, so its longest wait is held on its own.
  LONGEST_LATE_SETTLE_CYCLES = 9464

  def test_the_longest_wait_of_a_late_pass
    waits = wait_cycles(looping_game(work: PASS_TURNS * 2), labels: /\Art_pads_settled_late_wait\z/)

    assert_equal LONGEST_LATE_SETTLE_CYCLES, waits.max
  end
  ControllerRead = VBlank::IR::Backends::Genesis::Runtime::ControllerRead

  # A game that redraws its whole painted screen each pass, whose copies are long picture work, with
  # a recording read at just under two samples a step, the fastest that is copied ahead, and a Team
  # Player.
  private def repainting_game
    VBlank.game("PADS PAINT", consoles: %i[genesis], players: 4) do
      enable_sound
      sample(:horn, pcm: CLIP, rate: FASTEST_COPIED_RATE).play(loop: true)
      n = var :n, 0
      game_loop do
        n += 1
        clear_screen(n % 2 == 0 ? :red : :blue)
      end
    end
  end

  FASTEST_COPIED_RATE = 26_500

  # Each time the read was held pending, the cycles from the blank's ask to BLOCK cleared; and the
  # blanks after which the sound processor did not get its read-ahead full again before the next.
  private def held_times_and_blanks_not_refilled
    z80 = VBlank::IR::Backends::Genesis::Runtime::Recordings.driver(glides: false)
    full = z80.address_of(:full)
    with_core(repainting_game, players: 4) do |core, code|
      asked, back = code.fetch_values("rt_pads_asked", "rt_pads_let_back")
      60.times { core.run_frame }
      core.watch_arrivals([asked, back])
      core.watch_z80_arrivals([full])
      arrivals = []
      filled = []
      300.times do
        core.run_frame
        arrivals.concat(core.take_arrivals.last)
        filled.concat(core.take_z80_arrivals.last.map(&:last))
      end
      held = []
      asked_at = nil
      arrivals.each do |address, clock|
        if address == asked
          asked_at ||= clock
        elsif asked_at
          held << [asked_at, clock]
          asked_at = nil
        end
      end
      filled.sort!
      short = held.each_cons(2).count do |(at, _), (after, _)|
        first = filled.bsearch { |clock| clock >= at }
        !(first && first < after)
      end
      [held.map { |from, to| to - from }, short]
    end
  end

  def test_the_longest_a_read_is_held_lasts_within_the_read_ahead
    held, = held_times_and_blanks_not_refilled

    assert_operator held.size, :>, 250
    assert_operator held.max, :>, 50_000, "the read waited on the picture"
    assert_operator held.max, :<=, ControllerRead::LONGEST_UNSAFE_CYCLES + ControllerRead::LONGEST_STAGE_CYCLES
    assert_operator held.max, :<, ControllerRead.read_ahead_cycles
  end

  def test_the_read_ahead_fills_again_before_the_next_blank_at_the_fastest_step
    _, short = held_times_and_blanks_not_refilled

    assert_equal 0, short
  end

  def test_a_bound_the_read_ahead_cannot_last_is_refused_in_plain_words
    error = assert_raises(VBlank::BuildError) do
      ControllerRead.refuse_bound_past_read_ahead!(unsafe_cycles: ControllerRead.read_ahead_cycles)
    end

    assert_match(/kept off the cartridge/, error.message)
  end

  # A game that plays no recording has nothing to keep off the cartridge and builds none of this.
  def test_a_game_with_no_recording_has_none_of_this
    game = VBlank.game("NO SAMPLE", consoles: %i[genesis]) do
      enable_sound
      n = var :n, 0
      game_loop { n += 1 if held(:a) }
    end
    code = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false).built.code

    refute(code.keys.any? { |name| name.to_s.start_with?("rt_pads_") })
  end
  # The whole painted screen repainted each pass, with forty sprites and a Team Player.
  private def heavy_painted_game
    VBlank.game("PADS HEAVY PAINT", consoles: %i[genesis], players: 4) do
      enable_sound
      sample(:horn, pcm: CLIP, rate: FASTEST_COPIED_RATE).play(loop: true)
      n = var :n, 0
      image(:dot, "#" => :white) { Array.new(8, "########").join("\n") }
      things = (0...40).map { |i| sprite :"t#{i}", image: :dot, at: [8 + ((i % 10) * 28), 100 + ((i / 10) * 24)] }
      game_loop do
        n += 1
        clear_screen(n % 2 == 0 ? :red : :blue)
        things.each { |thing| thing.move :right, by: 1 }
      end
    end
  end

  # The fewest samples read ahead over five seconds of `game`, counted from the emulator's record of
  # the sound processor: a byte more for each copy from the cartridge, a step fewer for each tick it
  # sounds or passes over, and no more than it fills to. +rate+ is the fastest recording the game
  # plays, and +drain+ how many times its step the reader takes: one is the run as played.
  private def lowest_read_ahead(game, players: 2, rate: FASTEST_COPIED_RATE, drain: 1)
    recordings = VBlank::IR::Backends::Genesis::Runtime::Recordings
    z80 = recordings.driver(glides: false)
    copies = z80.code.each_cons(2).with_index.filter_map { |pair, at| at if pair == [0xED, 0xA0] }
    ticks = %i[tick chunk_tick owed].map { |label| z80.address_of(label) }
    full = z80.address_of(:full)
    step = recordings.z80_step((rate * 65_536 / 13_000r), 13_000) / 256.0 * drain
    level = lowest = recordings::FIFO_FULL.to_f
    with_core(game, players: players) do |core, _code|
      30.times { core.run_frame }
      core.watch_z80_arrivals(copies + ticks + [full])
      300.times do
        core.run_frame
        core.take_z80_arrivals.last.each do |address, _|
          if address == full
            level = [level, recordings::FIFO_FULL.to_f].max
          elsif ticks.include?(address)
            level -= step
            lowest = [lowest, level].min
          else
            level = [level + 1, recordings::FIFO_FULL + recordings::FIFO_CHUNK - 1.0].min
          end
        end
      end
    end
    lowest
  end

  private def assert_read_ahead_never_runs_empty(game, players: 2, rate: FASTEST_COPIED_RATE)
    assert_operator lowest_read_ahead(game, players: players, rate: rate), :>, 0, "samples read ahead at the least"
  end

  def test_a_heavy_painted_game_never_runs_the_read_ahead_empty
    assert_read_ahead_never_runs_empty(heavy_painted_game, players: 4)
  end

  def test_a_repainting_game_never_runs_the_read_ahead_empty
    assert_read_ahead_never_runs_empty(repainting_game, players: 4)
  end

  def test_the_looping_games_never_run_the_read_ahead_empty
    assert_read_ahead_never_runs_empty(looping_game, rate: 13_317)
    assert_read_ahead_never_runs_empty(looping_game(players: 4), players: 4, rate: 13_317)
    assert_read_ahead_never_runs_empty(looping_game(work: PASS_TURNS * 2), rate: 13_317)
    assert_read_ahead_never_runs_empty(counting_game, players: 1, rate: 13_317)
  end

  def test_the_games_that_set_up_stop_and_start_never_run_the_read_ahead_empty
    assert_read_ahead_never_runs_empty(setting_up_game(START_DELAYS.first), rate: 13_317)
    assert_read_ahead_never_runs_empty(stopping_game { |n, _empty| halt if n == 30 }, rate: 13_317)
    assert_read_ahead_never_runs_empty(playing_and_stopping_game, rate: 13_317)
  end

  # The nearest wrong: a reader that takes three times the samples it plays empties it.
  def test_a_reader_that_drains_far_faster_than_it_plays_empties_the_read_ahead
    assert_operator lowest_read_ahead(heavy_painted_game, players: 4, drain: 3), :<=, 0
  end

  # The longest BLOCK was up after the frames of +settle+, in cycles, and the frames played.
  private def longest_hold(game, frames:, settle: 0, players: 2)
    longest = 0
    with_core(game, players: players) do |core, code|
      asked, back = code.fetch_values("rt_pads_asked", "rt_pads_let_back")
      settle.times { core.run_frame }
      core.watch_arrivals([asked, back])
      asked_at = nil
      frames.times do
        core.run_frame
        core.take_arrivals.last.each do |address, clock|
          if address == asked
            asked_at ||= clock
          elsif asked_at
            longest = [longest, clock - asked_at].max
            asked_at = nil
          end
        end
      end
    end
    longest
  end

  # The longest BLOCK may be up: what the Z80 takes to get off the cartridge and the longest part of
  # a picture a read waits on.
  MOST_HOLD_CYCLES = ControllerRead::LONGEST_UNSAFE_CYCLES + ControllerRead::LONGEST_STAGE_CYCLES

  # A recording started in a long setup, with a game that reads how many frames it has shown since
  # power-on, so the blanks of the setup are counted and the first real one comes in the setup too.
  private def setting_up_game(delay)
    clip = CLIP.first(18_000)
    VBlank.game("PADS SETUP", consoles: %i[genesis]) do
      enable_sound
      horn = sample :horn, pcm: clip, rate: 13_317
      sum = var :sum, 0
      shown = var :shown, 0
      delay.times { |i| sum = (sum + i) & 0xFFFF }
      horn.play(loop: true)
      20_000.times { |i| sum = (sum + i) & 0xFFFF }
      game_loop do
        shown = frames_since_power_on
        sum += 1 if pressed(:a)
      end
    end
  end

  # Turns of the setup's loop before the play, a step apart, over more than a chunk's time: the
  # first real blank then falls at every part of the sound processor's copy.
  START_DELAYS = (80..136).step(8).to_a.freeze

  private def assert_first_blank_read_at_once(delay)
    assert_operator longest_hold(setting_up_game(delay), frames: 40), :<=, MOST_HOLD_CYCLES, "setup delay #{delay}"
  end

  def test_the_first_blank_of_a_long_setup_keeps_the_sound_processor_off_no_longer_than_any_other
    assert_first_blank_read_at_once(80)
  end

  def test_no_start_delay_keeps_the_sound_processor_off_for_a_frame
    START_DELAYS.each { |delay| assert_first_blank_read_at_once(delay) }
  end

  # A game that stops with a recording looping, by `halt` or an error.
  private def stopping_game(&stop)
    VBlank.game("PADS STOP", consoles: %i[genesis]) do
      enable_sound
      sample(:horn, pcm: CLIP, rate: 13_317).play(loop: true)
      n = var :n, 0
      empty = list :empty, capacity: 4
      game_loop do
        n += 1
        instance_exec(n, empty, &stop) if n == 30
      end
    end
  end

  private def assert_stopped_game_keeps_the_read_short(&stop)
    longest = longest_hold(stopping_game(&stop), frames: 120, settle: 10)

    assert_operator longest, :<=, MOST_HOLD_CYCLES
  end

  def test_a_game_that_halts_keeps_the_sound_processor_off_no_longer_than_any_other
    assert_stopped_game_keeps_the_read_short { |n, _empty| halt if n == 30 }
  end

  def test_a_game_that_stops_on_an_error_keeps_the_sound_processor_off_no_longer_than_any_other
    assert_stopped_game_keeps_the_read_short { |n, empty| n = empty[n] }
  end

  # A recording of two samples a step or more is read straight from the cartridge, and the sound
  # processor is stopped for the read of the controllers.
  STRAIGHT_RATE = 30_000

  private def straight_game(players:)
    VBlank.game("PADS STRAIGHT", consoles: %i[genesis], players: players) do
      enable_sound
      sample(:horn, pcm: CLIP, rate: STRAIGHT_RATE).play(loop: true)
      steps = var :steps, 0
      game_loop { steps += 1 if held(:right, player: players) }
    end
  end

  private def straight_reads_beside_cartridge_reads(players:)
    z80 = VBlank::IR::Backends::Genesis::Runtime::Recordings.driver(glides: false)
    reads_beside_cartridge_reads(straight_game(players: players), players: players, copies: [z80.address_of(:direct_loop)])
  end

  private def assert_no_read_beside_a_straight_cartridge_read(players:)
    spoiled, reads, copied = straight_reads_beside_cartridge_reads(players: players)

    assert_operator reads, :>, 90
    assert_operator copied, :>, 10_000
    assert_equal 0, spoiled, "reads of the controllers with the sound processor on the cartridge, of #{reads}"
  end

  def test_no_read_while_a_recording_is_read_straight_from_the_cartridge
    assert_no_read_beside_a_straight_cartridge_read(players: 2)
  end

  def test_no_read_of_a_team_player_while_a_recording_is_read_straight_from_the_cartridge
    assert_no_read_beside_a_straight_cartridge_read(players: 4)
  end

  def test_a_settle_that_does_not_look_is_caught_with_a_recording_read_straight
    ControllerRead.with_settle_that_never_looks do
      spoiled, = straight_reads_beside_cartridge_reads(players: 2)

      assert_operator spoiled, :>, 0
    end
  end

  # A recording started and stopped every few passes, in passes that run past their blanks.
  private def playing_and_stopping_game
    VBlank.game("PADS STARTS", consoles: %i[genesis]) do
      enable_sound
      horn = sample :horn, pcm: CLIP.first(2000), rate: 13_317
      n = var :n, 0
      sum = var :sum, 0
      game_loop do
        horn.play(loop: true) if n % 5 == 1
        horn.stop if n % 5 == 4
        n += 1
        work = (n % 3) * PASS_TURNS
        work.times { |turn| sum = (sum + turn) & 0xFFFF }
      end
    end
  end

  def test_a_read_pending_as_a_recording_starts_and_stops_is_made_in_time
    spoiled, = reads_beside_cartridge_reads(playing_and_stopping_game, players: 2)

    assert_equal 0, spoiled
    assert_operator longest_hold(playing_and_stopping_game, frames: 300), :<=, MOST_HOLD_CYCLES
  end
end
