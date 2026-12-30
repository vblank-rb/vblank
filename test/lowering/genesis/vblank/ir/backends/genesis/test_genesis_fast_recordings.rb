# frozen_string_literal: true

require "test_helper"
require "stringio"

# A recording read faster than its own rate: an instrument far above the note it was recorded at, or
# a recording made at a high rate. The sound processor reads each of its samples a step along the
# recording (Genesis::Runtime::Recordings#driver), and a step of several samples must sound as the
# interpreter mixes it: the waves of a square wave all one length, at the pitch the rate gives, and
# the whole heard as the game built as Ruby is heard (that build mixes as the interpreter does, and
# is held to it on every frame by its own run).
class TestGenesisFastRecordings < Minitest::Test
  # The emulator's sound runs at this many samples a second.
  SAMPLE_RATE = 44_100
  FRAMES = 90

  # How far the Ruby build is over the cartridge, in decibels. The level of a sample on each comes
  # from the mixing: the Ruby build mixes a recording's 8-bit sample at 128 a step (MIX_STEP in
  # native/runtime/rg_sound.c). The Genesis lowering stores the recording's samples unscaled
  # (genesis/lowering/sound.rb, sample + 128), so its DAC steps half as far a sample, and the
  # cartridge sits 6 dB under the Ruby build: the DAC's own level, not a fault. The emulator's
  # output filter moves it a little either way, so the gap is held to 6.02 dB within
  # DAC_GAIN_SLACK_DB. A cartridge at the same level as the Ruby build, or a decibel from this,
  # fails. The other consoles' cartridges sit at their own distances from that mix, so the mix is a
  # common scale and not a level a cartridge must match.
  DAC_GAIN_DB = 6.02
  DAC_GAIN_SLACK_DB = 0.5

  # The kinds of difference a cartridge's DAC moves in each 46 ms window: it holds each
  # sample where the Ruby build's mix smooths it, and writes it when the sound processor's loop
  # comes round, so one wave is longer than the next. A window's pitch and tone follow that, and how
  # far depends on where in the sound processor's ticks the recording's start falls, which any
  # change to what a game does before the play moves. So neither is held window by window. The
  # pitch is held over each stretch of the recording (SoundMatch's +recorded:+), and the waves byte
  # by byte and write by write below, with a test of each.
  DAC_STEPPED_DIFFERENCE_KINDS = %i[pitch tone].freeze

  Recordings = VBlank::IR::Backends::Genesis::Runtime::Recordings
  # The sound processor's cycle and the main processor's, in cycles of the console's master clock.
  Z80_CYCLE = 15
  M68000_CYCLE = 7
  # One tick of the sound processor's sample timer: the FM chip's first timer, which the driver
  # sounds a sample on.
  TICK = Recordings::TICKS_A_SAMPLE * Recordings::TIMER_TICK_CLOCKS * M68000_CYCLE

  ### How long one write of the DAC may follow another
  #
  # The bounds come from the longest path through the sound processor's loop for a play read
  # straight from the cartridge (Recordings#emit_direct_play), in its own cycles, and the one thing
  # that stops it in these games, the main processor's read of the controllers. A write follows the
  # one before by the longer of a tick and the loop, plus what the gap holds besides.
  #
  # A turn of the wait for the tick: LD A,(DE) 7, RRCA 4, JP NC 10.
  SPIN = 21
  # The step of the reader along the recording (:direct_moved_on) at its longest, when the recording
  # comes round: 40 to add the step, 14 to carry into the window's high byte, 22 to hold it to the
  # end, 5 for the RET not taken, 107 to find the loop and go back by it, 33 to hold it again.
  STEP_CYCLES = 221
  # From one write to the next, when the next tick has come already: DEC E 4, INC B 4, the call of
  # the step 17, the step, the NOP for the queue 4, JP 10, the next sample read 10 (7 and the
  # cartridge's wait), EX AF 4, the look that finds the tick 7 + 4 + 10 + 4 + 10, the timers written
  # 50, EX AF 4, INC E 4, the write 7.
  LOOP_CYCLES = 4 + 4 + 17 + STEP_CYCLES + 4 + 10 + 10 + 4 + 7 + 4 + 10 + 4 + 10 + 50 + 4 + 4 + 7
  # A tick is four of the timer's, 268.8 of the sound processor's cycles.
  PLAIN_GAP = [TICK + (SPIN * Z80_CYCLE), LOOP_CYCLES * Z80_CYCLE].max
  # The second timer comes round and the ticks a stop covered are passed over (:direct_missed). Past
  # the loop above there is one more step for each: its call 17, the step, DEC B 4, JP NZ 10. Around
  # them, XOR A 4, SUB B 4, LD B,0 7, JP Z 10, JP M 10 and LD B,A 4.
  STEP_OVER_CYCLES = 17 + STEP_CYCLES + 4 + 10
  ROUND_CYCLES = 4 + 4 + 7 + 10 + 10 + 4
  # The window shown another bank, over a plain step: LD H 7, PUSH 11, LD HL 16, INC HL 6, CALL 17,
  # :set_bank 360 (17 to call the writes, 183 for them, 10 and 150 to note the end), POP 10.
  BANK_CYCLES = 7 + 11 + 16 + 6 + 17 + 360 + 10
  # The stop for the controllers, in the main processor's cycles: from asking for the bus to letting
  # it go. The ask (MOVE.W 20), its grant (BTST 20, BNE 8), BLOCK set (MOVE.B 20), UNSAFE read
  # (MOVE.B 16), compared (CMP 8) and found stopped (BEQ 10), the read of one pad (JSR 20;
  # rt_pad_read 20 to call, 324 for the port and the eight buttons, 68 to note them, 16 to return),
  # BRA 10, the bus asked for again (48), BLOCK cleared (CLR.B 20) and the bus released (CLR.W 20).
  STOP_CYCLES = 20 + 20 + 8 + 20 + 16 + 8 + 10 + 20 + (20 + 324 + 68 + 16) + 10 + 48 + 20 + 20
  STOP = STOP_CYCLES * M68000_CYCLE
  # The samples passed over are made up as the second timer comes round, and the chip's divide in
  # front of that timer is not restarted as a play starts, so the first round can be up to fifteen
  # samples short; a stop can cover one tick as well. So the reader can be this many ticks behind
  # the sample clock when the run ends, and a write or two ahead of the emulator's record of the
  # timer, which it keeps to the FM chip's sample.
  TICKS_BEHIND = (-2..16)

  # Fifteen samples up and fifteen down, at 39000 a second: 1300 waves a second, read about three
  # samples a step, more than the sound processor can copy ahead of itself.
  def test_a_recording_read_three_samples_a_step_sounds_as_the_interpreter
    assert_plays_as_the_interpreter(half: 15, rate: 39_000)
  end

  # The highest step a play can have: Recordings.z80_step holds a step under 256 samples, which a
  # rate of 3,400,000 a second comes just under. Fifteen thousand samples up and fifteen thousand
  # down make a wave long enough to hear at that rate: 113 a second.
  def test_a_recording_read_at_the_highest_step_sounds_as_the_interpreter
    step = Recordings.z80_step(3_400_000 * 65_536 / 13_000r, 13_000)

    assert_operator step, :>, 0xFF00, "the play's step is near the highest"
    assert_operator step, :<, 0xFFFF, "and not held at it"
    assert_plays_as_the_interpreter(half: 15_000, rate: 3_400_000)
  end

  # The comparison with the Ruby build, shown to fail: that build playing the recording some 35
  # cents slow, and playing it a decibel quieter, which no window's loudness is far enough off to
  # say.
  def test_a_recording_at_another_pitch_or_level_than_the_ruby_builds_is_caught
    rom = fast_game(half: 15, rate: 39_000).build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)

    slow = assert_raises(Minitest::Assertion) { assert_heard_as_the_ruby_build(rom, fast_game(half: 15, rate: 38_200)) }
    quiet = assert_raises(Minitest::Assertion) { assert_heard_as_the_ruby_build(rom, fast_game(half: 15, rate: 39_000, level: 89)) }

    assert_match "cents", slow.message
    assert_match "the Ruby build over the cartridge", quiet.message
  end

  RATES = [[15, 39_000], [15_000, 3_400_000]].freeze

  # Every byte, not the sound of them: what the DAC is written is the recording's sample where the
  # reader has got to, a step for each sample sounded or passed over, and the reader keeps to the
  # sample clock.
  def test_every_byte_written_to_the_dac_is_the_recordings_at_its_step
    RATES.each do |half, rate|
      played = played(half: half, rate: rate)

      assert_operator played.writes.size, :>, 18_000, "#{rate}: the recording sounded for most of the run"
      assert_empty faults(played, half: half, rate: rate), "#{rate}"
    end
  end

  # One write for each step of the reader, except as the second timer comes round, and each within
  # the longest the code takes.
  def test_the_dac_is_written_on_each_sample_tick_but_for_the_stops_named
    RATES.each do |half, rate|
      played = played(half: half, rate: rate)
      gaps = gaps(played)

      assert_operator gaps.count { |gap| gap.causes.empty? }, :>, 17_000, "#{rate}: most writes have nothing in their way"
      assert_operator gaps.count { |gap| gap.causes.include?(:stop) }, :>, 80, "#{rate}: a read of the controllers a frame"
      assert_empty late_writes(gaps), "#{rate}: writes later than the code can make them"
      assert_operator played.stops.map { |from, to| to - from }.max, :<=, STOP, "#{rate}: a stop"
    end
  end

  # What each of these does to a run is caught, at each rate. The run itself is altered rather than
  # the cartridge, so each case is the one fault named.
  def test_a_wrong_step_is_caught = assert_caught(:bytes) { |played, half, rate| [played, { half: half, rate: rate - (rate / 20) }] }

  def test_a_wrong_rate_of_the_sample_clock_is_caught
    assert_caught(:rate) { |played, _, _| [played.with(ticks: played.ticks.map { |clock| clock * 21 / 20 }), {}] }
  end

  def test_a_sample_held_is_caught
    assert_caught(:steps) { |played, _, _| [played.with(moves: played.moves.reject.with_index { |_, at| at == 9_000 }), {}] }
  end

  def test_a_sample_dropped_is_caught
    assert_caught(:steps) { |played, _, _| [played.with(writes: played.writes.reject.with_index { |_, at| at == 9_000 }), {}] }
  end

  # A cartridge's DAC holds each sample: a mix that smooths between samples writes values the
  # recording does not have.
  def test_a_smoothed_write_is_caught
    smoothed = lambda do |writes|
      writes.each_cons(2).map { |one, other| one.with(byte: (one.byte + other.byte) / 2) }
    end

    assert_caught(:bytes) { |played, _, _| [played.with(writes: smoothed.call(played.writes)), {}] }
  end

  # The second timer's turn moves the reader once more for each sample a stop covered, so a gap
  # there can hold more than one step with nothing wrong. A write dropped there is still a step
  # with no write and none passed over.
  def test_a_write_dropped_as_the_second_timer_comes_round_is_caught
    RATES.each do |half, rate|
      played = played(half: half, rate: rate)
      rounds = played.marks.filter_map { |mark, clock| clock if mark == :round }.first(ROUNDS_TRIED)
      uncaught = rounds.reject do |round|
        at = played.writes.index { |write| write.clock > round }
        dropped = played.with(writes: played.writes.reject.with_index { |_, i| i == at })
        steps_wrong?(gaps(dropped))
      end

      assert_equal ROUNDS_TRIED, rounds.size, "#{rate}"
      assert_empty uncaught, "#{rate}: a write dropped at these rounds passes"
    end
  end

  ROUNDS_TRIED = 20

  def test_a_write_five_ticks_late_is_caught
    assert_caught(:late) { |played, _, _| [held_up(played, from: 9_000, by: 5 * TICK), {}] }
  end

  Score = VBlank::Audio::Score
  ROOT = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C4)
  # A note's tick at tempo 150 and four ticks a beat: a tenth of a second, six frames.
  TICK_FRAMES = 6
  # The glide's tick: ten seconds into the note.
  GLIDE_TICK = 100
  # A hundred samples of silence, which a note goes round past (holds_from: 100), then a square wave
  # of thirty-sample waves to the end, a whole number of them, at 4000 a second: more than a bank of
  # the sound processor's window, and long enough that the copy read ahead has gone round by the
  # glide and the reader has not. Found by trying lengths: 1334 to 1336 waves put the glide in that
  # gap, where a reader placed by the copy's place alone played up to 107 samples of the silence.
  LONG_CLIP = ([0] * 100) + ((([100] * 15) + ([-100] * 15)) * 1335)
  LONG_RATE = 4000

  # A note read at under a third of a sample a step, glided three octaves up, past two, just before
  # it goes round to its loop: the sound processor now reads it straight from the cartridge, from
  # where the reader was, which is near the recording's end in the bank after the loop's. Read from
  # the wrong place, it would play some of the silence before the loop point, a gap far longer than
  # a wave.
  def test_a_glide_past_two_samples_a_step_near_a_loop_in_another_bank_sounds_as_the_interpreter
    notes = [Score::Note.new(at: 0, hz: ROOT, length: GLIDE_TICK),
             Score::Note.new(at: GLIDE_TICK, hz: ROOT * 8, length: 20, glides: true)]
    clip = LONG_CLIP
    rate = LONG_RATE
    game = VBlank.game("GLIDE NEAR LOOP", consoles: %i[genesis]) do
      instrument :long, pcm: clip, rate: rate, note: :C4, holds_from: 100
      music = songs :music, [Score.new(parts: [Score::Part.new(plays: :long, notes: notes)], tempo: 150, ticks_per_beat: 4,
                                       plays_once: true)]
      pass = 0
      game_loop do
        pass += 1
        music.play 0 if pass == 1
      end
    end
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    wave = SAMPLE_RATE * 30 / (LONG_RATE * 8.0)
    glide = GLIDE_TICK * TICK_FRAMES
    gaps = wave_gaps(rom, frames: glide + 40, last: SAMPLE_RATE * 30 / 60)
    around = heard(rom, glide + 40).last(SAMPLE_RATE * 50 / 60)
    middle = (around.max + around.min) / 2.0
    quiet = (around.max - around.min) / 10.0
    longest_quiet = around.chunk_while { |a, b| (a - middle).abs < quiet && (b - middle).abs < quiet }.map(&:size).max

    assert_in_delta wave, gaps.sum / gaps.size, wave / 50, "waves #{gaps.minmax.map { |gap| gap.round(1) }}, one is #{wave.round(1)}"
    assert_operator gaps.max, :<, wave * 1.25, "the waves after the glide all one length"
    assert_operator longest_quiet, :<, wave / 2, "no silence from before the loop point heard round the glide"
  end

  private

  # A run of a cartridge: each byte written to the DAC with the clock of the write, the clocks of
  # the reader's steps along the recording and of the sample timer running out, the clocks between
  # which the main processor held the sound processor stopped, and the clocks of the other things
  # that hold a write back.
  Played = Data.define(:writes, :moves, :ticks, :stops, :marks)
  Write = Data.define(:byte, :clock)

  # A recording of +half+ samples up and +half+ down, looped from the game's start at +rate+.
  def fast_game(half:, rate:, level: 100)
    clip = ([level] * half) + ([-level] * half)
    VBlank.game("FAST #{rate}", consoles: %i[genesis]) do
      sample(:clip, pcm: clip, rate: rate).play(loop: true)
      game_loop { nil }
    end
  end

  def played(half:, rate:, frames: FRAMES)
    rom = fast_game(half: half, rate: rate).build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    driver = Recordings.driver(glides: false)
    places = { move: :direct_moved_on, bank: :set_bank, round: :direct_second_timer, passed: :direct_missed }
             .to_h { |mark, label| [driver.address_of(label), mark] }
    asked, back = rom.built.code.fetch_values("rt_pads_asked", "rt_pads_let_back")
    writes = []
    ticks = []
    reads = []
    reader = []
    on_core(rom) do |core|
      core.watch_arrivals([asked, back])
      core.watch_z80_arrivals(places.keys)
      core.list_dac_writes
      core.take_sound_writes(timed: true)
      core.take_timer_overflows
      frames.times do
        core.run_frame
        reads.concat(core.take_arrivals.last)
        reader.concat(core.take_z80_arrivals.last.map { |at, clock| [places.fetch(at), clock] })
        ticks.concat(core.take_timer_overflows.last.filter_map { |timer, clock| clock if timer == :a })
        core.take_sound_writes(timed: true).last.each do |chip, register, byte, clock|
          writes << Write.new(byte: byte, clock: clock) if chip == :fm && register == VBlank::IR::Backends::Genesis::ChipWrites::DAC_SAMPLE
        end
      end
    end
    moves, marks = reader.partition { |mark, _| mark == :move }
    # The DAC's middle is written as it is switched on, before the recording.
    Played.new(writes: writes.drop_while { |write| write.byte == 128 }, moves: moves.map(&:last).sort, ticks: ticks,
               stops: stops_between(reads, asked), marks: marks.sort_by(&:last))
  end

  # From each ask to the let back after it, and the two instructions that let the bus go.
  def stops_between(arrivals, asked)
    from = nil
    arrivals.filter_map do |address, clock|
      next (from ||= clock) && nil if address == asked
      next unless from

      stop = [from, clock + RELEASE_CYCLES]
      from = nil
      stop
    end
  end

  # The two instructions after the label the stop ends at: CLR.B and CLR.W.
  RELEASE_CYCLES = 40 * M68000_CYCLE

  # What is wrong with a run of a recording of +half+ samples up and down at +rate+: :bytes, :rate,
  # :steps, :late and :behind.
  def faults(played, half:, rate:)
    step = Recordings.z80_step(rate * 65_536 / 13_317r, 13_317)
    gaps = gaps(played)
    ticks = played.ticks
    behind = ticks.count { |clock| clock <= played.moves.last } - played.moves.size
    [
      (:bytes if wrong_bytes(played, ([228] * half) + ([28] * half), step).any?),
      (:rate unless ((ticks.last - ticks.first).fdiv(ticks.size - 1) - TICK).abs < TICK / 1000.0),
      (:steps if steps_wrong?(gaps)),
      (:late if late_writes(gaps).any?),
      (:behind unless TICKS_BEHIND.include?(behind))
    ].compact
  end

  # One step of the reader from each write to the next, and one more for each sample passed over.
  def steps_wrong?(gaps) = gaps.any? { |gap| gap.steps != 1 + gap.passed }

  # +played+ with everything from write +from+ on happening +by+ cycles later.
  def held_up(played, from:, by:)
    at = played.writes[from].clock
    late = ->(clock) { clock < at ? clock : clock + by }
    played.with(writes: played.writes.map { |write| write.with(clock: late.call(write.clock)) },
                moves: played.moves.map(&late), stops: played.stops.map { |span| span.map(&late) },
                marks: played.marks.map { |mark, clock| [mark, late.call(clock)] })
  end

  # +fault+ is found in each rate's run once the block has altered it; the block gives back the run
  # and what it is held to, where that differs.
  def assert_caught(fault)
    RATES.each do |half, rate|
      played, held = yield(played(half: half, rate: rate), half, rate)

      assert_includes faults(played, **{ half: half, rate: rate }.merge(held)), fault, "#{rate}"
    end
  end

  # The places among +played+'s writes whose byte is not +clip+'s at the sample the reader has got
  # to, a step of +step+ 256ths a time. A loop whose end is in another bank than its start goes back
  # to the loop point itself, leaving what the step ran past the end; the interpreter keeps it.
  def wrong_bytes(played, clip, step)
    other_bank = played.marks.count { |mark, _| mark == :bank } > 1
    position = 0
    moved = 0
    played.writes.each_with_index.filter_map do |write, at|
      while moved < played.moves.size && played.moves[moved] < write.clock
        position += step
        position = other_bank ? position & 255 : position - (clip.size * 256) while (position >> 8) >= clip.size
        moved += 1
      end
      at if clip[position >> 8] != write.byte
    end
  end

  # The time from one write to the next, the steps the reader took in it, how many of them passed
  # over a sample a stop covered, and what stood in the way: :stop, :round, and a :bank for each
  # the window was shown.
  Gap = Data.define(:cycles, :steps, :passed, :causes)

  def gaps(played)
    moved = 0
    marked = 0
    stopped = 0
    skips = played.marks.filter_map { |mark, clock| clock if mark == :passed }
    skipped = 0
    played.writes.each_cons(3).map do |before, from, to|
      moved += 1 while moved < played.moves.size && played.moves[moved] <= from.clock
      steps = 0
      steps += 1 while moved + steps < played.moves.size && played.moves[moved + steps] < to.clock
      marked += 1 while marked < played.marks.size && played.marks[marked].last <= before.clock
      causes = played.marks.drop(marked).take_while { |_, clock| clock < to.clock }.map(&:first)
      stopped += 1 while stopped < played.stops.size && played.stops[stopped].last <= from.clock
      causes += [:stop] if stopped < played.stops.size && played.stops[stopped].first < to.clock
      skipped += 1 while skipped < skips.size && skips[skipped] <= from.clock
      passed = 0
      passed += 1 while skipped + passed < skips.size && skips[skipped + passed] <= to.clock
      Gap.new(cycles: to.clock - from.clock, steps: steps, passed: passed, causes: causes)
    end
  end

  # The gaps longer than the code can make them: the loop, a step more for each sample passed over,
  # a bank shown, and a stop.
  def late_writes(gaps)
    gaps.reject do |gap|
      extra = [gap.steps - 1, 0].max * STEP_OVER_CYCLES
      extra += ROUND_CYCLES if gap.causes.include?(:round)
      extra += gap.causes.count(:bank) * BANK_CYCLES
      gap.cycles <= PLAIN_GAP + (extra * Z80_CYCLE) + (gap.causes.include?(:stop) ? STOP : 0)
    end
  end

  def assert_plays_as_the_interpreter(half:, rate:)
    game = fast_game(half: half, rate: rate)
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    wave = SAMPLE_RATE * 2 * half / rate.to_f
    gaps = wave_gaps(rom)

    refute_empty gaps, "the recording is heard"
    assert_in_delta wave, gaps.sum / gaps.size, wave / 100, "waves #{gaps.minmax.map { |gap| gap.round(1) }}, one is #{wave.round(1)}"
    assert_operator gaps.max, :<, wave * 1.25, "no wave is held long"
    assert_operator gaps.min, :>, wave * 0.75, "and none cut short"
    assert_heard_as_the_ruby_build(rom, game)
  end

  # The cartridge's sound held to the game built as Ruby, by the one comparison of two recordings,
  # and its level to DAC_GAIN_DB.
  private def assert_heard_as_the_ruby_build(rom, game)
    cartridge, ruby = heard_on(rom), heard_as_ruby(game)
    match = VBlank::Diagnostics::SoundMatch.compare(cartridge, ruby, gain_db: DAC_GAIN_DB, recorded: true)

    assert_operator match.judged, :>, 0, "the pitch of the recording is read"
    assert_empty match.differences.reject { |found| DAC_STEPPED_DIFFERENCE_KINDS.include?(found.kind) }, match.report
    seconds = [cartridge, ruby].map { |heard| heard.samples.size.fdiv(heard.rate) }.min
    levels = [ruby, cartridge].map { |heard| VBlank::Diagnostics::SoundMatch.loudness_db(heard, from: 0.0, to: seconds) }

    assert_in_delta DAC_GAIN_DB, levels[0] - levels[1], DAC_GAIN_SLACK_DB, "the Ruby build over the cartridge, in decibels"
  end

  # The cartridge's speakers heard as one, from SETTLING frames on.
  private def heard_on(rom)
    played = VBlank.playthrough("listen") { wait frames: FRAMES - SETTLING }
                     .play(rom, lead_in: VBlank.playthrough("settling") { wait frames: SETTLING })

    VBlank::Diagnostics::SoundRecording.heard_in(played.game, frames: played.frames)
  end

  # Genesis Plus GX's output is heard settling for a few frames after power-on, on any cartridge, so
  # both are heard from this many frames on.
  SETTLING = 10

  # The game built as Ruby, heard from SETTLING frames on.
  def heard_as_ruby(game)
    heard = VBlank::Diagnostics::SoundRecording.of(game.program(console: :genesis), on: :ruby, frames: FRAMES)
    settling = (SETTLING * heard.rate * heard.frame_seconds).floor
    VBlank::Diagnostics::SoundRecording.new(samples: heard.samples.drop(settling), rate: heard.rate,
                                            frame_seconds: heard.frame_seconds)
  end

  # The gaps between the cartridge's upward crossings of its sound's middle over its last +last+
  # samples of +frames+ frames, in the emulator's samples.
  def wave_gaps(rom, frames: FRAMES, last: SAMPLE_RATE)
    left = heard(rom, frames).last(last)
    middle = (left.max + left.min) / 2.0
    crossings = left.each_cons(2).with_index.filter_map do |(before, after), i|
      i + ((middle - before) / (after - before).to_f) if before < middle && after >= middle
    end
    crossings.each_cons(2).map { |before, after| after - before }
  end

  # The cartridge's left speaker over +frames+ frames, in the emulator's samples.
  def heard(rom, frames)
    on_core(rom) { |core| Array.new(frames) { core.run_frame.take_audio.each_slice(2).map(&:first) }.flatten }
  end

  def on_core(rom)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "fast.bin")
      rom.write(path)
      core = VBlank::Console.for(:genesis).open_core(path, save_dir: dir)
      yield core
    ensure
      core&.destroy
    end
  end
end
