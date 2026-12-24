# frozen_string_literal: true

require "test_helper"
require "stringio"
require "many_tiles"
require "lowering/genesis/vblank/ir/backends/genesis/z80_longest_path"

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
  LONGEST_LATE_SETTLE_CYCLES = 14_154

  def test_the_longest_wait_of_a_late_pass
    waits = wait_cycles(looping_game(work: PASS_TURNS * 2), labels: /\Art_pads_settled_late_wait\z/)

    assert_equal LONGEST_LATE_SETTLE_CYCLES, waits.max
  end
  ControllerRead = VBlank::IR::Backends::Genesis::Runtime::ControllerRead

  # A game that redraws its whole painted screen each pass, which is the longest picture work a
  # pending read waits on, with a recording read at just under two samples a step, the fastest that
  # is copied ahead, and a Team Player.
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
    assert_operator held.max, :<=, ControllerRead::LONGEST_BLOCK_CYCLES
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

  # The controllers' read counts with the rest: a cycle of it past what is left is refused.
  def test_the_bound_counts_the_controllers_read
    left = ControllerRead.read_ahead_cycles - ControllerRead::LONGEST_BLOCK_CYCLES

    assert_operator ControllerRead::LONGEST_READ_CYCLES, :<=, left
    ControllerRead.refuse_bound_past_read_ahead!(read_cycles: left)
    assert_raises(VBlank::BuildError) { ControllerRead.refuse_bound_past_read_ahead!(read_cycles: left + 1) }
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
  # A recording a few frames long that loops and one played over it every few frames, so the sound
  # processor runs past a recording's end all the time.
  private def ending_game
    VBlank.game("PADS ENDS", consoles: %i[genesis]) do
      enable_sound
      horn = sample :horn, pcm: CLIP.first(1001), rate: 13_317
      bell = sample :bell, pcm: CLIP.first(1003), rate: 11_025
      n = var :n, 0
      game_loop do
        horn.play(loop: true) if n == 3
        bell.play if n % 7 == 5
        n += 1
      end
    end
  end

  # The longest the sound processor goes on with UNSAFE up without looking at BLOCK, by the
  # emulator's record of it: from the flag raised, or a look, to the next look or the flag cleared.
  # A 68000 that sets BLOCK just after a look waits that long, and no longer.
  private def longest_between_looks_with_unsafe_up
    z80 = VBlank::IR::Backends::Genesis::Runtime::Recordings.driver(glides: false)
    raised = %i[unsafe_raised given_way_unsafe_raised].map { |label| z80.address_of(label) }
    cleared = %i[chunk_unsafe_cleared blocked_unsafe_cleared given_way_unsafe_cleared].map { |label| z80.address_of(label) }
    look = z80.address_of(:give_way)
    longest = 0
    with_core(ending_game) do |core, _code|
      core.watch_z80_arrivals(raised + cleared + [look])
      since = nil
      FRAMES.times do
        core.run_frame
        core.take_z80_arrivals.last.each do |address, clock|
          if raised.include?(address)
            since ||= clock
          elsif since
            longest = [longest, clock - since].max
            since = address == look ? clock : nil
          end
        end
      end
    end
    longest
  end

  # Exact. Before, a copy past a recording's end went from the flag raised to cleared with no look:
  # 31575 cycles in this game.
  LONGEST_BETWEEN_LOOKS_CYCLES = 19_605

  def test_the_sound_processor_looks_often_while_it_copies_past_a_recordings_end
    assert_equal LONGEST_BETWEEN_LOOKS_CYCLES, longest_between_looks_with_unsafe_up
    assert_operator LONGEST_BETWEEN_LOOKS_CYCLES, :<=, ControllerRead::LONGEST_UNSAFE_CYCLES
  end
  # While a read is pending the flag stays down: the sound processor looks at BLOCK before it puts
  # UNSAFE up. Put up first, it was up for a moment in every sample's time, and looks a whole number
  # of samples apart found it up again and again.
  def test_the_flag_is_not_put_up_again_while_a_read_is_pending
    z80 = VBlank::IR::Backends::Genesis::Runtime::Recordings.driver(glides: false)
    raised = z80.address_of(:unsafe_raised)
    given_way = z80.address_of(:blocked_unsafe_cleared)
    put_up = 0
    held = 0
    with_core(repainting_game, players: 4) do |core, code|
      asked, back = code.fetch_values("rt_pads_asked", "rt_pads_let_back")
      60.times { core.run_frame }
      core.watch_arrivals([asked, back])
      core.watch_z80_arrivals([raised, given_way])
      300.times do
        core.run_frame
        arrivals = core.take_arrivals.last
        z80_arrivals = core.take_z80_arrivals.last
        arrivals.each_cons(2) do |(from, at), (to, after)|
          next unless from == asked && to == back

          inside = z80_arrivals.select { |_, clock| clock > at && clock < after }
          since = inside.index { |address, _| address == given_way }
          next unless since

          held += 1
          put_up += inside.drop(since).count { |address, _| address == raised }
        end
      end
    end

    assert_operator held, :>, 100, "reads the sound processor gave way to"
    assert_equal 0, put_up
  end
  # A game that sends more picture a pass than any other here: two scenes of a background of
  # different tiles that take turns, two hundred cells changed a pass, a hundred and twenty-eight
  # tiles painted from a list, forty sprites and three with a pose of a hundred tiles, a Team
  # Player, and a recording read at just under two samples a step.
  private def heavy_tiled_game(pcm: CLIP, rate: FASTEST_COPIED_RATE)
    VBlank.game("PADS HEAVY", consoles: %i[genesis], players: 4) do
      screen :tiled
      enable_sound
      sample(:horn, pcm: pcm, rate: rate).play(loop: true)
      near = ManyTiles.declare(self, :near, 300, :red)
      far = ManyTiles.declare(self, :far, 300, :blue, from: 300)
      poses = ManyTiles.declare_sprite_pictures(self, :boss, 4, :green, from: 600)
      colors :ink, %i[transparent white]
      canvas = list :canvas, capacity: 4096, width: :byte
      repeat(4096) { canvas.push 0x11 }
      state = var :state, 0
      n = var :n, 0
      image(:dot, "#" => :white) { Array.new(8, "########").join("\n") }
      things = (0...40).map { |i| sprite :"t#{i}", image: :dot, at: [8 + ((i % 10) * 28), 100 + ((i / 10) * 24)] }
      (0...3).map { |i| sprite :"walker#{i}", at: [8 + (i * 90), 16], frames: poses, rate: 1 }
      scene(:near) do
        front = background :front, tiles: :near, map: near
        box = tiles :box, from: canvas, count: 128, colors: :ink
        canvas[0] = n & 0xFF
        box.changed
        (0...200).each { |i| front.set_tile(i % 30, i / 30, (n + i) % 2) }
        state = 1 if n % 40 == 39
      end
      scene(:far) do
        back = background :back, tiles: :far, map: far
        (0...200).each { |i| back.set_tile(i % 30, i / 30, (n + i) % 2) }
        state = 0 if n % 40 == 39
      end
      game_loop do
        n += 1
        things.each { |thing| thing.move :right, by: 1 }
        call({ 0 => :near, 1 => :far }, number: :state)
      end
    end
  end

  # Every cell of the screen changed every pass, which is as many as the queue holds, with a Team
  # Player and a recording.
  private def screen_of_cells_game(pcm: CLIP, rate: FASTEST_COPIED_RATE)
    VBlank.game("PADS CELLS", consoles: %i[genesis], players: 4) do
      screen :tiled
      enable_sound
      sample(:horn, pcm: pcm, rate: rate).play(loop: true)
      image(:red_art, "#" => :red) { Array.new(8, "########").join("\n") }
      image(:blue_art, "#" => :blue) { Array.new(8, "########").join("\n") }
      tiles :set, "#" => :red_art, "." => :blue_art
      field = background :field, tiles: :set, map: Array.new(28) { "#" * 40 }
      n = var :n, 0
      game_loop do
        n += 1
        (0...1120).each { |i| field.set_tile(i % 40, i / 40, (n + i) % 2) }
      end
    end
  end

  # The same weight on a painted screen: the whole of it repainted each pass, and forty sprites.
  private def heavy_painted_game(pcm: CLIP, rate: FASTEST_COPIED_RATE)
    VBlank.game("PADS HEAVY PAINT", consoles: %i[genesis], players: 4) do
      enable_sound
      sample(:horn, pcm: pcm, rate: rate).play(loop: true)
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

  def test_a_screen_of_cells_changed_every_pass_never_runs_the_read_ahead_empty
    assert_read_ahead_never_runs_empty(screen_of_cells_game, players: 4)
  end

  def test_a_heavy_tiled_game_never_runs_the_read_ahead_empty
    assert_read_ahead_never_runs_empty(heavy_tiled_game, players: 4)
  end

  def test_the_games_that_end_and_fill_the_queue_never_run_the_read_ahead_empty
    assert_read_ahead_never_runs_empty(ending_game, rate: 13_317)
    assert_read_ahead_never_runs_empty(long_pass_queue_game, rate: 13_317)
    assert_read_ahead_never_runs_empty(queue_filling_game(loop_samples: 1001, paint: true), rate: 13_317)
  end

  # The nearest wrong: a reader that takes three times the samples it plays empties it.
  def test_a_reader_that_drains_far_faster_than_it_plays_empties_the_read_ahead
    assert_operator lowest_read_ahead(heavy_painted_game, players: 4, drain: 3), :<=, 0
  end

  ### Each read on its own
  #
  # The same two heavy games at six rates up to the fastest copied, their recording a ramp, so the
  # byte the DAC is written says where in the recording the reader is.

  RAMP_WAVE = 251
  # A whole number of waves, so the reader going round to the start does not show as a jump.
  RAMP = Array.new(RAMP_WAVE * 72) { |i| (i % RAMP_WAVE) - 125 }.freeze
  RATES = [26_500, 26_300, 26_100, 25_900, 25_500, 25_000].freeze

  # One read of the controllers: the samples read ahead as it was asked for and the fewest until
  # the first chunk after it was whole, how many ends of a recording that chunk ran past, the
  # sample timer's overflows while BLOCK was up, and between the first write of the DAC in the
  # read and the last, its writes, the overflows, the samples passed over and how far the reader
  # went (all nought in a read with fewer than two writes).
  Read = Data.define(:at_ask, :lowest, :chunk_ends, :overflows_held, :writes, :overflows, :passed, :advance)

  private def reads_of(game, step, frames: 300)
    recordings = VBlank::IR::Backends::Genesis::Runtime::Recordings
    z80 = recordings.driver(glides: false)
    named = %i[tick chunk_tick full copy_past_end chunk_unsafe_cleared].to_h { |name| [z80.address_of(name), name] }
    copies = z80.code.each_cons(2).with_index.filter_map { |pair, at| at if pair == [0xED, 0xA0] }
    # The instruction after :owed has moved the reader on: it reads what is still owed.
    owed = recordings::PLAYING + recordings::PLAYING_OWED
    passed = (z80.address_of(:owed)...z80.address_of(:owed_paid)).find { |at| z80.code[at, 3] == [0x3A, owed & 0xFF, owed >> 8] }
    events = []
    with_core(game, players: 4) do |core, code|
      asked, back = code.fetch_values("rt_pads_asked", "rt_pads_let_back")
      30.times { core.run_frame }
      core.list_dac_writes
      core.watch_arrivals([asked, back])
      core.watch_z80_arrivals(named.keys + copies + [passed])
      core.take_timer_overflows
      core.take_sound_writes(timed: true)
      frames.times do
        core.run_frame
        core.take_arrivals.last.each { |address, clock| events << [clock, address == asked ? :ask : :back] }
        core.take_z80_arrivals.last.each { |address, clock| events << [clock, address == passed ? :passed : named.fetch(address, :copy)] }
        core.take_timer_overflows.last.each { |timer, clock| events << [clock, :overflow] if timer == :a }
        core.take_sound_writes(timed: true).last.each do |chip, register, byte, clock|
          events << [clock, :write, byte] if chip == :fm && register == VBlank::IR::Backends::Genesis::ChipWrites::DAC_SAMPLE
        end
      end
    end
    reads_in(events.sort_by(&:first), step)
  end

  # The reads among `events`, the read-ahead counted along the way as #lowest_read_ahead counts it.
  private def reads_in(events, step)
    recordings = VBlank::IR::Backends::Genesis::Runtime::Recordings
    level = recordings::FIFO_FULL.to_f
    reads = []
    open = nil
    events.each do |event|
      kind = event[1]
      case kind
      when :ask then open ||= { at_ask: level, lowest: level, ends: 0, held: 0, back: false, inside: [] }
      when :back then open[:back] = true if open
      when :tick, :chunk_tick, :passed then level -= step
      when :copy then level = [level + 1, recordings::FIFO_FULL + recordings::FIFO_CHUNK - 1.0].min
      when :full then level = [level, recordings::FIFO_FULL.to_f].max
      when :overflow then open[:held] += 1 if open && !open[:back]
      when :copy_past_end then open[:ends] += 1 if open
      when :chunk_unsafe_cleared
        if open&.fetch(:back)
          reads << read_of(open)
          open = nil
        elsif open
          open[:ends] = 0
        end
      end
      next unless open

      open[:lowest] = [open[:lowest], level].min
      open[:inside] << event if %i[write overflow passed].include?(kind)
    end
    reads
  end

  private def read_of(open)
    inside = open[:inside]
    first = inside.index { |_, kind| kind == :write }
    span = first ? inside[first..inside.rindex { |_, kind| kind == :write }] : []
    writes = span.select { |_, kind| kind == :write }
    Read.new(at_ask: open[:at_ask], lowest: open[:lowest], chunk_ends: open[:ends], overflows_held: open[:held],
             writes: writes.size, overflows: span.count { |_, kind| kind == :overflow },
             passed: span.count { |_, kind| kind == :passed },
             advance: writes.size > 1 ? (writes.last[2] - writes.first[2]) % RAMP_WAVE : 0)
  end

  # The step of a recording of `rate`, in samples a tick.
  private def step_of(rate)
    VBlank::IR::Backends::Genesis::Runtime::Recordings.z80_step(rate * 65_536 / 13_000r, 13_000) / 256.0
  end

  # The reads in which the reader did not go a step for each write of the DAC and each sample
  # passed over, to the fraction it carries, or wrote more often than the timer overflowed. A
  # write can follow its overflow late, so one more than the overflows between is right. +drain+
  # is how many times its step the reader takes: one is the run as played.
  private def speed_faults(reads, step, drain: 1)
    reads.reject do |read|
      next true if read.writes < 2

      moved = (((read.writes - 1) + read.passed) * step).floor
      (moved..(moved + 1)).cover?(read.advance * drain) && read.writes - 1 <= read.overflows + 1
    end
  end

  # The ends of a recording one chunk can run past: a bank's, and the recording's on its edge.
  CHUNK_ENDS = (0..2)

  # The most ticks the sound processor can sound from BLOCK cleared to a chunk whole, for a chunk
  # that runs past `ends` ends of a recording: counted from its program, from the wait that finds
  # BLOCK clear, with the tick that can come just before the look, the second timer's turn and a
  # queued write in it, then the chunk and the ticks that fall in that time. A chunk that gave way
  # to BLOCK part way through is counted from the wait it gave way in.
  private def chunk_start_ticks(ends)
    z80 = VBlank::IR::Backends::Genesis::Runtime::Recordings.driver(glides: false) # as these games' is
    walk = Z80LongestPath.new(z80)
    whole = z80.address_of(:chunk_unsafe_cleared)
    to_whole = lambda do |from, **state|
      walk.longest(from: from, ends: ->(pc, _) { pc == whole }, reads: :clear, **state)
    end
    paths = [to_whole.call(z80.address_of(:blocked_wait), tick_fill: z80.address_of(:fill_unless_blocked),
                                                          passed: { copy_past_end: CHUNK_ENDS.max - ends })]
    if ends.positive?
      give_way = z80.address_of(:give_way)
      calls = (0...(z80.code.size - 2)).select { |at| z80.code[at, 3] == [0xCD, give_way & 0xFF, give_way >> 8] }
      paths += calls.map do |at|
        to_whole.call(z80.address_of(:give_way_wait), stack: [at + 3], passed: { copy_past_end: CHUNK_ENDS.max - ends + 1 })
      end
    end
    a_tick = ControllerRead::TICK_CYCLES / Z80_CYCLE_CLOCKS
    paths.max.fdiv(a_tick - walk.chunk_tick(second_timer: false)).ceil
  end

  private def chunk_start_ticks_by_ends = CHUNK_ENDS.to_h { |ends| [ends, chunk_start_ticks(ends)] }

  # The reads whose fall is more than the timer sounds while BLOCK is up and in the chunk's start
  # after it (`start_ticks`, by how many ends the chunk ran past), or which were asked for with
  # less read ahead than the fewest the guard counts.
  private def fall_faults(reads, step, start_ticks)
    reads.select do |read|
      read.at_ask - read.lowest > (read.overflows_held + start_ticks.fetch(read.chunk_ends)) * step ||
        read.at_ask < ControllerRead::LOWEST_READ_AHEAD
    end
  end

  RATES.each do |rate|
    define_method(:"test_each_read_at_#{rate}_moves_at_its_step_and_falls_no_further_than_it_is_held") do
      step = step_of(rate)
      start_ticks = chunk_start_ticks_by_ends
      { tiled: heavy_tiled_game(pcm: RAMP, rate: rate), painted: heavy_painted_game(pcm: RAMP, rate: rate) }.each do |name, game|
        reads = reads_of(game, step)

        assert_operator reads.size, :>, 250, name
        assert_operator reads.count { |read| read.writes > 3 }, :>, 100, "#{name}: reads the reader is timed in"
        assert_empty speed_faults(reads, step), "#{name}: reads the reader did not go at its step in"
        assert_empty fall_faults(reads, step, start_ticks), "#{name}: reads that fell further than they were held"
        refute_empty speed_faults(reads, step, drain: 1.25), "#{name}: a reader a quarter fast passes"
      end
    end
  end

  # The nearest wrong: one sample past what that chunk can take to start.
  def test_a_fall_a_sample_past_its_chunks_start_is_caught
    step = step_of(RATES.first)
    start_ticks = chunk_start_ticks_by_ends

    assert_operator start_ticks[0], :<, start_ticks[1], "an end past takes longer"
    assert_operator start_ticks[1], :<, start_ticks[2]
    start_ticks.each do |ends, ticks|
      most = (20 + ticks) * step
      read = Read.new(at_ask: 126.0, lowest: 126.0 - most, chunk_ends: ends, overflows_held: 20,
                      writes: 0, overflows: 0, passed: 0, advance: 0)

      assert_empty fall_faults([read], step, start_ticks), "#{ends} ends"
      assert_equal 1, fall_faults([read.with(lowest: read.lowest - 1)], step, start_ticks).size, "#{ends} ends"
    end
  end

  ### The guard's own figures

  # The longest the sound processor goes on with UNSAFE up once BLOCK is set, in its own cycles:
  # from a look that found BLOCK clear to UNSAFE cleared, BLOCK set just after it, with the ticks
  # that fall in that time, one of them the second timer's.
  private def longest_unsafe_cycles_counted(glides:)
    z80 = VBlank::IR::Backends::Genesis::Runtime::Recordings.driver(glides: glides)
    walk = Z80LongestPath.new(z80)
    look = z80.address_of(:give_way)
    calls = (0...(z80.code.size - 2)).select { |at| z80.code[at, 3] == [0xCD, look & 0xFF, look >> 8] }
    looks = [[z80.address_of(:unsafe_raised), []], *calls.map { |at| [look, [at + 3]] }]
    path = looks.map do |at, stack|
      walk.longest(from: at + 3, ends: ->(*) { false }, reads: :set, ends_at_unsafe: true, stack: stack, a_block: :clear)
    end.max
    tick = walk.chunk_tick(second_timer: false)
    first = path + walk.chunk_tick(second_timer: true) - tick
    a_tick = ControllerRead::TICK_CYCLES / Z80_CYCLE_CLOCKS
    ticks = (first.fdiv(a_tick - tick)).ceil
    (first + (ticks * tick)) * Z80_CYCLE_CLOCKS
  end

  # One cycle of the sound processor's, in the master clock's.
  Z80_CYCLE_CLOCKS = 15

  def test_the_longest_the_sound_processor_stays_on_the_cartridge_is_counted_from_its_program
    assert_equal ControllerRead::LONGEST_UNSAFE_CYCLES,
                 [false, true].map { |glides| longest_unsafe_cycles_counted(glides: glides) }.max
  end

  # One way the controllers' read can be made: how many the game takes, whether it reads X (and so
  # reads six buttons), and which pads are six-button ones, in the first port and in the Team
  # Player in the second.
  ReadSetup = Data.define(:players, :button, :first_six, :tap_six)

  READ_SETUPS = [2, 4, 5].product(%i[b x], [false, true], [false, true])
                         .map { |players, button, first_six, tap_six| ReadSetup.new(players, button, first_six, tap_six) }
                         .reject { |setup| setup.players == 2 && setup.tap_six } # no Team Player to fill
                         .freeze

  # What every controller holds down in turn: nothing, everything, each button alone and all but
  # each one. Each stays down for FRAMES_PER_HOLD frames, so a read finds it newly pressed and
  # then held.
  FRAMES_PER_HOLD = 3

  private def held_in_turn
    buttons = RubyGenesisEmulator::Core::BUTTONS.keys
    [[], buttons, *buttons.map { |button| [button] }, *buttons.map { |button| buttons - [button] }]
  end

  # The longest read of the controllers of +setup+ over everything held in turn, and what was held.
  private def longest_read(game, setup)
    longest = [0, nil]
    with_core(game, players: 2) do |core, code|
      core.plug_in_team_player(six_buttons: setup.tap_six) if setup.players > 2
      core.plug_in_pad(six_buttons: setup.first_six)
      read, back = code.fetch_values("rt_pads_asked_read", "rt_pads_let_back")
      core.watch_arrivals([read, back])
      from = nil
      held_in_turn.each do |held|
        (0..4).each { |port| core.set_buttons(held, port: port) }
        FRAMES_PER_HOLD.times do
          core.run_frame
          core.take_arrivals.last.each do |address, clock|
            next from = clock if address == read

            longest = [clock - from, held.size] if from && clock - from > longest.first
            from = nil
          end
        end
      end
    end
    longest
  end

  # The controllers' read at its longest, of all that can be plugged in and held down.
  def test_the_longest_controllers_read_is_the_one_the_guard_counts
    games = READ_SETUPS.map { |setup| [setup.players, setup.button] }.uniq
                       .to_h { |players, button| [[players, button], counting_game(players: players, button: button)] }
    reads = READ_SETUPS.to_h { |setup| [setup, longest_read(games.fetch([setup.players, setup.button]), setup)] }
    longest, held = reads.values.max_by(&:first)

    assert_equal ControllerRead::LONGEST_READ_CYCLES, longest
    assert_equal RubyGenesisEmulator::Core::BUTTONS.size, held, "buttons held on each controller at the longest"
    assert_equal [[5, :x, true]], reads.select { |_, read| read.first == longest }.keys.map { |s| [s.players, s.button, s.tap_six] }.uniq
  end

  # A painted screen's copy stops the sound processor, so the longest time between two writes of
  # the DAC in such a game is a copy and the ticks either side of it.
  def test_the_longest_stop_of_a_painted_copy_is_within_a_blanks_tiles
    longest = 0
    with_core(heavy_painted_game(pcm: RAMP), players: 4) do |core, _code|
      30.times { core.run_frame }
      core.list_dac_writes
      core.take_sound_writes(timed: true)
      before = nil
      120.times do
        core.run_frame
        core.take_sound_writes(timed: true).last.each do |chip, register, _, clock|
          next unless chip == :fm && register == VBlank::IR::Backends::Genesis::ChipWrites::DAC_SAMPLE

          longest = [longest, clock - before].max if before
          before = clock
        end
      end
    end

    assert_operator longest, :>, ControllerRead::LONGEST_COPY_CYCLES / 2, "a whole blank's copy was made"
    assert_operator longest, :<=, ControllerRead::LONGEST_COPY_CYCLES + (2 * ControllerRead::TICK_CYCLES)
    assert_operator ControllerRead::LONGEST_UNSAFE_CYCLES + ControllerRead::LONGEST_COPY_CYCLES, :<=,
                    ControllerRead::LONGEST_BLOCK_CYCLES
  end

  Audio = VBlank::Audio

  private def fm_instrument(number)
    operators = Array.new(4) do |i|
      { multiple: 1 + number + i, detune: number % 4, total_level: 20 + (number * 7) + i, attack: 31 - number,
        rate_scaling: number % 4, decay: 3 + number + i, sustain_rate: 2 + number, sustain_level: 1 + number,
        release: 5 + number }
    end
    Audio::FMInstrument.new(algorithm: number, feedback: number, operators: operators)
  end

  # Five parts, each changing its instrument every +apart+ ticks: enough FM writes a frame to fill
  # the sound processor's queue while it takes none.
  private def busy_tune(apart)
    keys = %i[C4 E4 G4 A4 D4 F4]
    parts = (0...5).map do |part|
      notes = (0...8).map do |i|
        Audio::Score::Note.new(at: i * apart, key: keys[(part + i) % 6], length: apart - 1,
                               instrument: fm_instrument(1 + ((i + part) % 6)))
      end
      Audio::Score::Part.new(plays: fm_instrument(1), length: apart * 8, notes: notes)
    end
    Audio::Score.new(tempo: 150, ticks_per_beat: 24, parts: parts)
  end

  # A game on its sound driver's timer with a recording of +loop_samples+ looping, the busy tune,
  # and passes that take `work` turns of a loop, or repaint the screen when +paint+.
  private def queue_filling_game(loop_samples:, work: 0, apart: 4, paint: false)
    clip = Array.new(loop_samples) { |i| ((i * 37) % 120) - 60 }
    tune = busy_tune(apart)
    VBlank.game("PADS QUEUE", consoles: %i[genesis]) do
      enable_sound
      sound_driver
      tunes = songs :music, [tune]
      horn = sample :horn, pcm: clip, rate: 13_317
      n = var :n, 0
      sum = var :sum, 0
      game_loop do
        horn.play(loop: true) if n == 3
        tunes.play 0 if n == 5
        n += 1
        clear_screen(n % 2 == 0 ? :red : :blue) if paint
        work.times { |turn| sum = (sum + turn) & 0xFFFF } if work > 0
      end
    end
  end

  # How many blanks were served and how many passes ended in the last two hundred of the frames. A
  # game whose 68000 and sound processor wait for each other does neither.
  private def blanks_and_passes_at_the_end(game, frames:)
    with_core(game) do |core, code|
      blank, pass = code.fetch_values("rt_vblank_interrupt", "rt_wait_vblank")
      (frames - 200).times { core.run_frame }
      core.watch_arrivals([blank, pass])
      seen = []
      200.times do
        core.run_frame
        seen.concat(core.take_arrivals.last.map(&:first))
      end
      [seen.count(blank), seen.count(pass)]
    end
  end

  private def assert_game_goes_on(game, frames:)
    blanks, passes = blanks_and_passes_at_the_end(game, frames: frames)

    assert_operator blanks, :>, 0, "blanks served in the last frames"
    assert_operator passes, :>, 0, "passes ended in the last frames"
  end

  # Before the queue's wait let BLOCK go, each froze within a few hundred frames.
  private def long_pass_queue_game = queue_filling_game(loop_samples: 30, work: 4500, apart: 2)

  def test_a_full_queue_with_a_read_pending_does_not_freeze_a_game_of_long_passes
    assert_game_goes_on(long_pass_queue_game, frames: 800)
  end

  def test_a_full_queue_with_a_read_pending_does_not_freeze_a_repainting_game
    assert_game_goes_on(queue_filling_game(loop_samples: 1001, paint: true), frames: 800)
  end

  # Two guards keep the queue's wait from freezing a game, and the freeze takes both of them out.
  #
  # * A pending read is made before anything is put in the queue (Recordings#emit_read_before_write).
  # * The wait for a place clears BLOCK before it waits (ControllerRead#emit_wait_for_z80).
  #
  # The second is the second line of defence: nothing reaches it with a read pending today. Every
  # way into the queue is rt_z80_queued, which makes the read first: a write of the FM chip from a
  # wake, a song's start, an effect, the game's own code, the setup, a scene's load and a game that
  # stops (rt_fm_write), and a recording's stop, play and glide (rt_recordings_free, _send and
  # _glide). Each of the four holds interrupts off from before the call until after the wait, and
  # only the blank's interrupt and the read's own loops set BLOCK, so no read is asked for between
  # the read made and the place found. So there is no case where the second guard alone, taken out,
  # freezes a game.
  def test_the_queue_with_both_guards_taken_out_freezes_the_game
    ControllerRead.with_writes_over_pending_read do
      ControllerRead.with_wait_that_keeps_block do
        assert_equal [0, 0], blanks_and_passes_at_the_end(long_pass_queue_game, frames: 800)
      end
    end
  end

  def test_the_read_made_before_a_write_alone_keeps_the_game_going
    ControllerRead.with_wait_that_keeps_block do
      assert_game_goes_on(long_pass_queue_game, frames: 800)
    end
  end

  def test_the_wait_that_lets_block_go_alone_keeps_the_game_going
    ControllerRead.with_writes_over_pending_read do
      assert_game_goes_on(long_pass_queue_game, frames: 800)
    end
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
  MOST_HOLD_CYCLES = ControllerRead::LONGEST_BLOCK_CYCLES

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
  # ### A wake's writes and a pending read
  #
  # Every write the 68000 makes for the sound processor goes into its queue
  # (Recordings#emit_queued), and a pending read is made before the first one, so the processor is
  # never kept off the cartridge while the writes are made.

  # An instrument that differs from its neighbour in every register, so a change of instrument
  # writes all of them.
  private def far_instrument(number)
    odd = number % 2
    operators = Array.new(4) do |i|
      { multiple: 1 + (odd * 4) + i, detune: (odd * 2) + 1, total_level: 20 + (odd * 30) + i, attack: 31 - (odd * 9) - i,
        rate_scaling: 1 + odd, decay: 3 + (odd * 7) + i, sustain_rate: 2 + (odd * 5), sustain_level: 1 + (odd * 6),
        release: 5 + (odd * 4) }
    end
    Audio::FMInstrument.new(algorithm: 2 + odd, feedback: 3 + odd, operators: operators)
  end

  # Five parts, each changing every register of its voice each +apart+ ticks.
  private def changing_tune(apart)
    keys = %i[C4 E4 G4 A4 D4 F4]
    parts = (0...5).map do |part|
      notes = (0...8).map do |i|
        Audio::Score::Note.new(at: i * apart, key: keys[i % 6], length: apart, instrument: far_instrument(part + i))
      end
      Audio::Score::Part.new(plays: far_instrument(part), length: apart * 8, notes: notes)
    end
    Audio::Score.new(tempo: 150, ticks_per_beat: 24, parts: parts)
  end

  # A painted screen redrawn each pass, a recording looping and the changing tune. +height+ is
  # how many lines of the screen each pass repaints, the whole of it where none is given.
  private def changing_game(apart, height: nil)
    tune = changing_tune(apart)
    VBlank.game("PADS CHANGE", consoles: %i[genesis]) do
      enable_sound
      sound_driver
      tunes = songs :music, [tune]
      horn = sample :horn, pcm: CLIP, rate: 25_500
      n = var :n, 0
      horn.play(loop: true)
      tunes.play 0
      game_loop do
        n += 1
        color = n % 2 == 0 ? :red : :blue
        height ? fill_rect(0, 0, 320, height, color) : clear_screen(color)
      end
    end
  end

  # Games whose wakes and passes fill the queue while a read can be pending.
  private def flood_games
    { "long passes" => long_pass_queue_game,
      "repainting" => queue_filling_game(loop_samples: 1001, paint: true),
      "every register, every 8 ticks" => changing_game(8),
      "half the screen, every register, every 4 ticks" => changing_game(4, height: 112) }
  end

  # What `frames` of +game+ did with its reads of the controllers: the writes queued while a read
  # was pending, the writes queued in all, and the longest a read was pending, in cycles.
  Reads = Data.define(:writes_while_pending, :writes, :longest)

  private def reads_among_writes(game, frames: 300)
    under = 0
    writes = 0
    longest = 0
    with_core(game) do |core, code|
      asked, back, queued = code.fetch_values("rt_pads_asked", "rt_pads_let_back", "rt_z80_queued_room")
      30.times { core.run_frame }
      core.watch_arrivals([asked, back, queued])
      asked_at = nil
      frames.times do
        core.run_frame
        core.take_arrivals.last.each do |address, clock|
          case address
          when asked then asked_at ||= clock
          when back
            longest = [longest, clock - asked_at].max if asked_at
            asked_at = nil
          when queued
            writes += 1
            under += 1 if asked_at
          end
        end
      end
    end
    Reads.new(writes_while_pending: under, writes: writes, longest: longest)
  end

  def test_no_write_is_queued_while_a_read_of_the_controllers_is_pending
    flood_games.each do |name, game|
      reads = reads_among_writes(game)

      assert_operator reads.writes, :>, 500, name
      assert_equal 0, reads.writes_while_pending, "writes queued with a read pending: #{name}"
    end
  end

  # A read is pending for no longer than any BLOCK may be up (MOST_HOLD_CYCLES), which the code
  # works out: in a pass, the longest part of a picture a read waits on (LONGEST_STAGE_CYCLES, 768
  # bytes at 18 a line of 3,420 cycles, 145,920) and what the Z80 takes to leave the cartridge
  # (LONGEST_UNSAFE_CYCLES, 32,250), 178,170 cycles in all. In an interrupt nothing that grows with
  # the game comes between the asking and the read, since a song's tick and each write of the queue
  # make the read first, so the wait there is for the Z80 alone.
  def test_a_read_among_a_flood_of_writes_is_pending_no_longer_than_any_other
    flood_games.each do |name, game|
      assert_operator reads_among_writes(game).longest, :<=, MOST_HOLD_CYCLES, "cycles a read was pending: #{name}"
    end
  end

  # A button down for one frame is heard if that frame's blank reads the controllers at once: a
  # read put off behind a wake's writes comes after the button is up. A is pressed for one frame in
  # three, so presses fall at every place against the writes, and a press is lost where a blank was
  # served in its frame and no read came within the time a read may be pending. The frame's end can
  # fall between a blank and its read, so the read is looked for in the frames after too.
  private def one_frame_presses(game, frames: 300)
    seen = []
    with_core(game) do |core, code|
      blank, read = code.fetch_values("rt_vblank_interrupt", "rt_pad_read")
      30.times { core.run_frame }
      core.watch_arrivals([blank, read])
      frames.times do |frame|
        pressed = (frame % 3).zero?
        core.set_buttons(pressed ? [:a] : [])
        core.run_frame
        core.take_arrivals.last.each { |address, clock| seen << [address == blank, clock, pressed] }
      end
    end
    presses = seen.each_index.select { |i| seen[i][0] && seen[i][2] }
    lost = presses.count do |i|
      read = seen[(i + 1)..].find { |blank_served, _, _| !blank_served }
      read && read[1] - seen[i][1] > MOST_HOLD_CYCLES
    end
    [presses.size, lost]
  end

  def test_a_press_of_one_frame_among_a_flood_of_writes_is_read_in_time
    flood_games.each do |name, game|
      served, lost = one_frame_presses(game)

      assert_operator served, :>, 20, name
      assert_equal 0, lost, "presses read too late: #{name}"
    end
  end

  # The nearest wrong: the writes made with the read left pending, as they were.
  def test_writes_that_leave_a_read_pending_are_caught
    ControllerRead.with_writes_over_pending_read do
      reads = reads_among_writes(changing_game(4, height: 112))

      assert_operator reads.writes_while_pending, :>, 0
      assert_operator reads.longest, :>, MOST_HOLD_CYCLES
      _served, lost = one_frame_presses(changing_game(4, height: 112))
      assert_operator lost, :>, 0
    end
  end
end
