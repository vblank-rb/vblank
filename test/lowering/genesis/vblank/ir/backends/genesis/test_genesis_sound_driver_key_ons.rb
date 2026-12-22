# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ractor_workers"
require "slow_pass_games"
require "delegate"
require "tmpdir"
require "stringio"

# When a Genesis game on its sound driver's timer starts each wake and keys each voice in Genesis
# Plus GX, against the interpreter's wake moments, and what the wakes cost. The program is built
# with a few instructions put in that read the video chip's beam as each wake starts and ends and as
# it writes a voice's pitch, and keep what they see in work RAM the game does not use.
#
# The beam's line is the clock: a line of the picture is 3420 cycles of the console's master clock
# (Console::Description#cycles_a_line), and the interpreter's moments are cycles from the start of
# pass 0.
class TestGenesisSoundDriverKeyOns < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands methods of the runtime in for others while it builds

  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Wakes = Runtime::Wakes
  Hardware = VBlank::Console::GenesisHardware
  Game = SoundMomentsGame
  Score = VBlank::Audio::Score

  # What the instructions keep: how many entries, and for each four words: the frames counted when
  # it was made, the beam's vertical counter, the status register (whose interrupt level says which
  # interrupt it was made in), and what it is.
  LOG = "rt test key log"
  COUNT = "rt test key count"
  INSIDE = "rt test inside a wake"
  ENTRIES = 1200
  WAKE_STARTS = 0
  PITCH_KEYS = 1
  WAKE_ENDS = 2

  # An assembler that notes where the beam is as a wake starts and ends.
  class WatchingWake < SimpleDelegator
    def initialize(asm, at)
      super(asm)
      @at = at
    end

    def label(name)
      __getobj__.label(name)
      TestGenesisSoundDriverKeyOns.emit_wake_started(__getobj__, @at) if name == "rt_music_wake"
    end

    def rts
      TestGenesisSoundDriverKeyOns.emit_wake_ended(__getobj__, @at)
      __getobj__.rts
    end
  end

  # An assembler that notes the beam as a voice's pitch is written inside a wake.
  class WatchingVoices < SimpleDelegator
    def initialize(asm, at)
      super(asm)
      @at = at
    end

    def label(name)
      __getobj__.label(name)
      TestGenesisSoundDriverKeyOns.emit_pitch_keyed(__getobj__, @at) if name == "rt_psg_write"
    end
  end

  def self.emit_entry(asm, at, kind)
    skip = "key_log_full_#{asm.here}"
    asm.move(:w, at.call(COUNT), asm.d(0))
    asm.cmp(:w, asm.imm(ENTRIES), asm.d(0))
    asm.branch(:cc, skip)
    asm.lsl(:w, 3, asm.d(0))
    asm.lea(at.call(LOG), asm.a(0))
    asm.lea(asm.idx(0, 0, 0, :w), asm.a(0))
    asm.move(:w, at.call(Runtime::Frame::FRAMES, 2), asm.post(0))
    asm.moveq(0, asm.d(1))
    asm.move(:b, asm.abs_l(Hardware::VDP_COUNTER), asm.d(1))
    asm.move(:w, asm.d(1), asm.post(0))
    asm.move_from_sr(asm.post(0))
    asm.move(:w, asm.imm(kind), asm.post(0))
    asm.addq(:w, 1, at.call(COUNT))
    asm.label(skip)
  end

  def self.emit_wake_started(asm, at)
    asm.movem_push(:l, :d0, :d1, :a0)
    emit_entry(asm, at, WAKE_STARTS)
    asm.move(:w, asm.imm(1), at.call(INSIDE))
    asm.movem_pop(:l, :d0, :d1, :a0)
  end

  def self.emit_wake_ended(asm, at)
    asm.movem_push(:l, :d0, :d1, :a0)
    emit_entry(asm, at, WAKE_ENDS)
    asm.clr(:w, at.call(INSIDE))
    asm.movem_pop(:l, :d0, :d1, :a0)
  end

  # A PSG command byte 1 cc t dddd with t 0 sets a voice's pitch (or the noise voice's kind), where
  # a loudness is t 1. The player writes a pitch only where it changes, so a note is keyed by it.
  def self.emit_pitch_keyed(asm, at)
    skip = "pitch_keyed_#{asm.here}"
    asm.tst(:w, at.call(INSIDE))
    asm.branch(:eq, skip)
    asm.movem_push(:l, :d0, :d1, :a0)
    asm.move(:w, asm.d(0), asm.d(1))
    asm.and(:w, asm.imm(0x90), asm.d(1))
    asm.cmp(:w, asm.imm(0x80), asm.d(1))
    asm.branch(:ne, "#{skip}_pop")
    emit_entry(asm, at, PITCH_KEYS)
    asm.label("#{skip}_pop")
    asm.movem_pop(:l, :d0, :d1, :a0)
    asm.label(skip)
  end

  # How many frames are played.
  FRAMES_PLAYED = 300

  # How many lines after its moment a wake starts, at most, by where its moment falls in the frame
  # (counted from the blank's first line). A wake's interrupt is the first line interrupt at or
  # after its moment, one every Wakes::STRIDE lines of the picture and none in the blank:
  #
  # - in the picture, within a stride of its moment, and the line the interrupt takes to start;
  # - in the blank, within a stride of the picture's first line;
  # - where the line interrupt that would serve it is in the picture's last Wakes::BLANK_MARGIN_LINES,
  #   and the pass waiting for its blank has the copy of its picture to make first (Wakes): after that
  #   blank's work, which ends within a stride of the next picture's first line.
  private def most_lines_late(moment)
    line = moment % Wakes::LINES_A_FRAME
    return Wakes::BLANK_LINES - line + Wakes::STRIDE if line < Wakes::BLANK_LINES

    served_on = (((line - Wakes::BLANK_LINES - FIRST_INTERRUPT_LINE) / Wakes::STRIDE).ceil * Wakes::STRIDE) + FIRST_INTERRUPT_LINE
    return Wakes::LINES_A_FRAME - line + Wakes::BLANK_LINES + Wakes::STRIDE if served_on >= Wakes::DRAWN_LINES - Wakes::BLANK_MARGIN_LINES

    Wakes::STRIDE + 1
  end

  # The picture's line the first line interrupt comes on (register $0A is a stride less one).
  FIRST_INTERRUPT_LINE = Wakes::STRIDE - 1

  # How many lines a wake's work takes before it writes a voice's pitch, at most. Measured on this
  # game: a wake that starts the effect and the song's note writes its last pitch 21 lines in.
  WORK_LINES = 22

  # SoundMomentsGame's tune, 50 ticks a second with a note on every tick, but the notes alternate
  # pitch: the player writes a pitch to the sound chip only where it changes, so a note on the pitch
  # before it writes none.
  private def alternating_tune
    notes = (0...8).map { |at| Score::Note.new(at: at, key: at.even? ? :C4 : :E4, length: 1) }
    Score.new(tempo: 125, ticks_per_beat: 24, length: 8, parts: [Score::Part.new(notes: notes)])
  end

  # A song from the second pass, the chime and the bell now and then, and the song asked for again;
  # with +busy_turns+ the pass numbered +busy_pass+ goes round a busy loop that long.
  private def moments_game(busy_turns: nil, busy_pass: 100)
    tune = alternating_tune
    chime = Game.chime
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime, bell: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      work = var(:work, 0)
      game_loop do
        music.play 0 if count == 1
        sfx.play :chime if count == 40
        sfx.play :bell if count == 75
        sfx.play :chime if count == 110
        music.play 0 if count == 150
        repeat(busy_turns) { work += 3 } if busy_turns && count == busy_pass
        stop_music if count == 130
        count = count + 1
        wait_vblank
      end
    end
  end

  private def console = VBlank::Console.described(:genesis)

  Played = Data.define(:entries, :passes_each_frame)

  # The cartridge played for +frames+ frames with the instructions in: what they kept, as [line,
  # interrupt level, kind] with the line counted from the blank that began frame 0 (#lines_of), and
  # the passes the game had counted at the end of each frame.
  private def played_watching(game, frames)
    reserving = lambda do |memory, plan, effects:, level:|
      __real_reserve(memory, plan, effects: effects, level: level)
      memory.reserve(TestGenesisSoundDriverKeyOns::COUNT, 2)
      memory.reserve(TestGenesisSoundDriverKeyOns::INSIDE, 2)
      memory.reserve(TestGenesisSoundDriverKeyOns::LOG, TestGenesisSoundDriverKeyOns::ENTRIES * 8)
    end
    watching_wakes = lambda do |asm, at, memory, plan, effects:, level:, falls:|
      __real_emit_wake(TestGenesisSoundDriverKeyOns::WatchingWake.new(asm, at), at, memory, plan, effects: effects, level: level, falls: falls)
    end
    watching_voices = lambda do |asm, at, samples|
      __real_emit_chip_writes(TestGenesisSoundDriverKeyOns::WatchingVoices.new(asm, at), at, samples)
    end
    played = nil
    while_swapped(Wakes, :reserve, reserving) do
      while_swapped(Wakes, :emit_wake, watching_wakes) do
        while_swapped(Runtime::Sound, :emit_chip_writes, watching_voices) do
          rom = VBlank.build("KEYONS", console: :genesis, out: StringIO.new, err: StringIO.new, &game)
          played = play(rom, frames)
        end
      end
    end
    played
  end

  private def play(rom, frames)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.bin")
      rom.write(path)
      core = VBlank::Console.for(:genesis).open_core(path, save_dir: dir)
      begin
        at = rom.built.runtime
        passes = Array.new(frames) do
          core.run_frame
          core.wram_read32(at.fetch(Runtime::Frame::PASSES))
        end
        count = core.wram_read16(at.fetch(COUNT))
        entries = Array.new(count) do |n|
          frame, counter, status, kind = Array.new(4) { |word| core.wram_read16(at.fetch(LOG) + (n * 8) + (word * 2)) }
          [frame, counter, (status >> 8) & 7, kind]
        end
        Played.new(entries: lines_of(entries), passes_each_frame: passes)
      ensure
        core.destroy
      end
    end
  end

  # Where each entry fell, in lines from the blank that began frame 0: the blank's interrupt (level
  # 6) reads the counter in the blank, from $E0; the line interrupt's wakes (held at level 7) read
  # it in the picture, after the 38 lines of the blank.
  # An entry as the cartridge keeps it, at +line+ of the frame the count gives as +frame+.
  private def kept(frame, line, kind = WAKE_STARTS)
    counter = line < Wakes::BLANK_LINES ? Wakes::BLANK_COUNTER + line : line - Wakes::BLANK_LINES
    [frame, counter, 7, kind]
  end

  private def lines_read(*entries) = lines_of(entries).map(&:first)

  private def line_of(frame, line) = (frame * Wakes::LINES_A_FRAME) + line

  def test_a_wake_that_starts_as_the_blank_does_before_the_frame_is_counted_is_read_in_its_own_frame
    assert_equal [line_of(105, 78), line_of(106, 0), line_of(106, 190)],
                 lines_read(kept(105, 78), kept(105, 0), kept(106, 190))
  end

  def test_wakes_a_frame_early_or_far_apart_are_read_where_they_were_kept
    late = line_of(105, 78) + 452
    assert_equal [line_of(105, 78), late], lines_read(kept(105, 78), kept(107, late - line_of(107, 0)))
    assert_equal [line_of(104, 0), line_of(104, 188), line_of(105, 114)], lines_read(kept(104, 0), kept(104, 188), kept(105, 114))
    assert_equal [line_of(105, 200), line_of(105, 90)], lines_read(kept(105, 200), kept(105, 90)), "in the picture the count is right"
  end

  private def lines_of(entries)
    started = 0
    entries.map do |frame, counter, level, kind|
      line = counter >= Wakes::BLANK_COUNTER ? counter - Wakes::BLANK_COUNTER : Wakes::BLANK_LINES + counter
      at = (frame * Wakes::LINES_A_FRAME) + line
      # A wake that runs past the picture's end holds the blank's interrupt off, so the frame count
      # it reads is still the old one when the beam is in the blank: what it does then is a frame on
      # from where the count says. The next wake can start there too, with the old count still, and
      # is then read as starting before the wake before it, which no wake does. Such a start is
      # moved on only where it is read in the blank, the one place the count can be old.
      stale = at < started && (kind != WAKE_STARTS || line < Wakes::BLANK_LINES)
      at += Wakes::LINES_A_FRAME if stale
      started = at if kind == WAKE_STARTS
      [at, level, kind]
    end
  end

  private def program_of(game)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  # The interpreter's wakes, in lines from the same blank.
  private def wake_lines(game, count)
    timeline = VBlank::IR::SoundTimeline.of(program_of(game))
    (1..count).map { |number| Rational(timeline.timer_wake(number)) / console.cycles_a_line }
  end

  # The moments of the interpreter's wakes that start a voice or the noise, in lines.
  private def wakes_that_key(game, frames)
    timed = Reference.new.run(program_of(game), frames: frames).timed_audio
    keyed = timed.select { |sound| (sound.entry[0] == :voice && sound.entry[3].positive?) || (sound.entry[0] == :noise && sound.entry[1]) }
    keyed.map { |sound| sound.moment / console.cycles_a_line }.uniq
  end

  # The lines the cartridge has had time to serve in a run of +frames+ frames: all but the last
  # three frames' (a wake in the blank waits for the picture's first line interrupt).
  private def served_by(frames) = (frames - 3) * Wakes::LINES_A_FRAME

  def test_every_wake_starts_within_the_blank_and_a_stride_of_its_moment
    game = moments_game
    started = played_watching(game, FRAMES_PLAYED).entries.select { |_, _, kind| kind == WAKE_STARTS }.map(&:first)
    moments = wake_lines(game, started.size)
    late = moments.zip(started).map { |moment, line| line - moment }

    assert_operator started.size, :>=, 400
    assert_operator late.min, :>=, 0, "a wake started before its moment"
    over = moments.zip(late).select { |moment, lines| lines > most_lines_late(moment) }
    assert_empty over.map { |moment, lines| [(moment % Wakes::LINES_A_FRAME).to_f.round(1), lines.to_f.round(1)] },
                 "wakes late by more than their moment allows: [line in the frame, lines late]"
    in_picture = moments.zip(late).select { |moment, _| most_lines_late(moment) == Wakes::STRIDE + 1 }
    assert_operator in_picture.size, :>=, 150, "wakes whose moment is in the picture, not near its end"
  end

  def test_every_voice_is_keyed_after_the_interpreters_wake_and_within_the_measured_latency
    game = moments_game
    keys = played_watching(game, FRAMES_PLAYED).entries.select { |_, _, kind| kind == PITCH_KEYS }.map(&:first)
    wakes = wakes_that_key(game, FRAMES_PLAYED).select { |line| line < served_by(FRAMES_PLAYED) }
    after = keys.map do |line|
      wake = wakes.reverse.find { |moment| moment <= line }
      [wake, wake && (line - wake)]
    end

    assert_operator wakes.size, :>=, 100
    refute(after.any? { |wake, _| wake.nil? }, "a voice was keyed before the first wake that keys one")
    keyed = after.map(&:first).uniq.select { |wake| wake < served_by(FRAMES_PLAYED) }
    assert_empty (wakes - keyed).map { |wake| wake.to_f.round(1) }, "wakes that start a voice and key nothing"
    assert_empty (keyed - wakes).map { |wake| wake.to_f.round(1) }, "a key-on after a wake that starts no voice"
    long = after.select { |wake, past| past > most_lines_late(wake) + WORK_LINES }
    assert_empty long.map { |wake, past| [wake.to_f.round(1), past.to_f.round(1)] }, "a voice keyed long after its wake: [wake, lines after]"
  end

  # A pass that takes thirty frames of work, measured in the emulator: the song goes on through it,
  # each wake at most its period and the blank and a stride after the one before.
  LONG_PASS_FRAMES = 30

  def test_the_song_plays_on_through_a_pass_of_thirty_frames
    turns = SlowPassGames.pass_turns(:genesis, LONG_PASS_FRAMES).round
    game = moments_game(busy_turns: turns)
    played = played_watching(game, FRAMES_PLAYED)
    started = played.entries.select { |_, _, kind| kind == WAKE_STARTS }.map(&:first)

    still = played.passes_each_frame.chunk_while { |a, b| a == b }.map(&:size).max
    assert_operator still, :>=, LONG_PASS_FRAMES - 3, "the busy pass takes about thirty frames"
    period = VBlank::IR::SoundTimeline.of(program_of(game)).wake_period / console.cycles_a_line
    gaps = started.each_cons(2).map { |a, b| b - a }
    assert_operator gaps.max, :<=, period + Wakes::BLANK_LINES + Wakes::STRIDE + Wakes::BLANK_MARGIN_LINES,
                    "the most lines between two wakes: #{gaps.max}, a wake's period is #{period.to_f.round(1)}"
  end

  # What a wake costs, from the lines the beam counts between its start and its end, on the game
  # above, which keys the square voices and the noise voice. The budget is the longest measured with
  # room over it: a bound for a change that adds nothing to the cost. There is no retail 68000
  # driver measured beside it yet.
  MOST_LINES_A_WAKE = 24

  def test_a_wake_takes_a_few_lines_of_the_picture
    played = played_watching(moments_game, FRAMES_PLAYED)
    started = nil
    lines = played.entries.filter_map do |at, _, kind|
      started = at if kind == WAKE_STARTS
      (at - started).tap { started = nil } if kind == WAKE_ENDS && started
    end

    assert_operator lines.size, :>=, 300
    assert_operator lines.max, :<=, MOST_LINES_A_WAKE, "lines a wake took: #{lines.tally.sort.to_h}"
  end

  # A song on all four voices (the second square, the wave voice on the FM chip and the noise voice
  # among them) and an effect asked every four passes: the heaviest wakes of the games here.
  private def every_voice_game
    notes = lambda do |keys|
      (0...60).map { |n| Score::Note.new(at: n * 4, key: keys[n % keys.size], length: 1) }
    end
    song = Score.new(tempo: Game::WAKES * 60, ticks_per_beat: 1, length: 240,
                     parts: [Score::Part.new(notes: notes.call(%i[C4 E4 G4])), Score::Part.new(notes: notes.call(%i[C3 E3 G3])),
                             Score::Part.new(plays: :wave, notes: notes.call(%i[C5 E5 G5])),
                             Score::Part.new(plays: :noise, notes: notes.call(%i[C4 C4 C4]))])
    blip = Score.new(tempo: Game::WAKES * 60, ticks_per_beat: 1, length: 2, plays_once: true,
                     parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :B3, length: 1),
                                                     Score::Note.new(at: 1, key: :B4, length: 1)])])
    proc do
      enable_sound
      sound_driver interrupts_per_second: Game::WAKES
      music = songs :music, [song]
      list = sound_effects :sfx, { blip: blip }
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        list.play :blip if (count % 4).zero? && count.positive?
        count += 1
        wait_vblank
      end
    end
  end

  # The longest measured is 67 lines, the wave voice's instrument and notes written to the FM chip a
  # register at a time, each write waiting for the chip. The bound is that with a little room.
  MOST_LINES_A_HEAVY_WAKE = 72

  def test_the_longest_wake_of_a_game_on_every_voice
    played = played_watching(every_voice_game, 200)
    started = nil
    lines = played.entries.filter_map do |at, _, kind|
      started = at if kind == WAKE_STARTS
      (at - started).tap { started = nil } if kind == WAKE_ENDS && started
    end

    assert_operator lines.size, :>=, 200
    assert_operator lines.max, :<=, MOST_LINES_A_HEAVY_WAKE, "lines a wake took: #{lines.tally.sort.to_h}"
  end
end
