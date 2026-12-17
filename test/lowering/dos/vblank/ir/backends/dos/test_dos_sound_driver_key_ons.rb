# frozen_string_literal: true

require "test_helper"
require "ractor_workers"
require "delegate"

# When a DOS game on its sound driver's timer keys each voice, in DOSBox, against the interpreter's
# wake moments. The program is built with a few instructions put in that note, as a wake writes a
# voice's key bit to the AdLib, the frames the runtime has counted and the timer interrupts since
# the last retrace, and keep them in memory the game does not use.
#
# The clock is the runtime's own: a time of `frames + ticks / 8`, where the timer chip interrupts
# Runtime::TICKS_A_FRAME times a frame (Runtime#emit_timer) and the interpreter's moments are cycles
# of the display's clock from the start of pass 0, a frame being Console::Description#cycles_a_frame
# of them.
class TestDOSSoundDriverKeyOns < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands methods of the runtime in for others while it builds

  DOS = VBlank::IR::Backends::DOS
  Runtime = DOS::Runtime
  Score = VBlank::Audio::Score

  # What the instructions keep: how many key-ons, and for each two double words, the frames counted
  # when it was written and the timer interrupts since the last retrace.
  LOG = "rt test key log"
  COUNT = "rt test key count"
  INSIDE = "rt test inside a wake"
  ENTRIES = 600
  ENTRY_BYTES = 8

  # How many wakes a second the driver has. The tune ticks 50 times a second with a note on every
  # tick, so a note is keyed on every third wake.
  WAKES = 150

  # An assembler that notes where a wake is.
  class WatchingWake < SimpleDelegator
    def initialize(asm, at)
      super(asm)
      @at = at
    end

    def label(name)
      __getobj__.label(name)
      __getobj__.mov(@at.call(INSIDE), 1) if name == "rt_music_frame"
    end

    def ret
      __getobj__.mov(@at.call(INSIDE), 0)
      __getobj__.ret
    end
  end

  # An assembler that notes the clock as a voice's key bit is set inside a wake.
  class WatchingKeys < SimpleDelegator
    def initialize(asm, memory)
      super(asm)
      @memory = memory
    end

    def label(name)
      __getobj__.label(name)
      TestDOSSoundDriverKeyOns.emit_key_noted(__getobj__, @memory) if name == "rt_opl_write"
    end
  end

  # AL = the register and BL = the value, as rt_opl_write takes them. A register from 0B0h to 0B8h
  # holds a voice's key bit (bit 5) with its pitch.
  def self.emit_key_noted(asm, memory)
    at = ->(name) { X86.mem(nil, memory[name], size: 32) }
    skip = "key_noted_#{asm.here}"
    asm.pushf
    asm.cmp(at.call(INSIDE), 0)
    asm.je(skip)
    asm.cmp(:al, 0xB0)
    asm.jb(skip)
    asm.cmp(:al, 0xB8)
    asm.ja(skip)
    asm.test(:bl, 0x20)
    asm.je(skip)
    asm.push(:eax)
    asm.push(:ebx)
    asm.push(:ecx)
    asm.mov(:ecx, at.call(COUNT))
    asm.cmp(:ecx, ENTRIES)
    asm.jae("#{skip}_full")
    asm.mov(:ebx, :ecx)
    asm.shl(:ebx, 3)
    asm.mov(:eax, at.call(Runtime::Frame::FRAMES))
    asm.mov(X86.mem(:bx, memory[LOG], size: 32), :eax)
    asm.mov(:eax, at.call(Runtime::Frame::TIMER_TICKS))
    asm.sub(:eax, at.call(Runtime::Frame::TICKS_MARK))
    asm.mov(X86.mem(:bx, memory[LOG] + 4, size: 32), :eax)
    asm.inc(at.call(COUNT))
    asm.label("#{skip}_full")
    asm.pop(:ecx)
    asm.pop(:ebx)
    asm.pop(:eax)
    asm.label(skip)
    asm.popf
  end

  X86 = DOS::X86

  # A run that keeps what the instructions noted as each pass is read.
  class WatchingRun < DOS::HeadlessRun
    attr_reader :keys, :passes_each_frame

    private def record_moment(frame, variables, lists, picture, sounds)
      @keys ||= []
      count = read32(runtime_place(COUNT))
      (@keys.size...count).each do |number|
        at = runtime_place(LOG) + (number * ENTRY_BYTES)
        @keys << (read32(at) + (Rational(read32(at + 4), Runtime::TICKS_A_FRAME)))
      end
      super
    end
  end

  # The tune alternates its pitch, so that each note is a key-on the player writes: it writes a
  # pitch only where it changes.
  private def alternating_tune
    notes = (0...8).map { |at| Score::Note.new(at: at, key: at.even? ? :C4 : :E4, length: 1) }
    Score.new(tempo: 125, ticks_per_beat: 24, length: 8, parts: [Score::Part.new(notes: notes)])
  end

  # A song from the second pass, asked for again now and then; with +busy_turns+ the pass numbered
  # +busy_pass+ goes round a busy loop that long.
  private def moments_game(busy_turns: nil, busy_pass: 100)
    tune = alternating_tune
    proc do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: TestDOSSoundDriverKeyOns::WAKES
      music = songs :music, [tune]
      count = var(:count, 0)
      work = var(:work, 0)
      game_loop do
        music.play 0 if count == 1
        music.play 0 if count == 150
        repeat(busy_turns) { work += 3 } if busy_turns && count == busy_pass
        count = count + 1
      end
    end
  end

  private def program_of(game) = VBlank.game("KEYONS", consoles: %i[dos], &game).program(console: :dos)

  private def console = VBlank::Console.described(:dos)

  # The game played for +frames+ frames with the instructions in: the times the voices were keyed,
  # in frames from the start of pass 0, and the run.
  private def played_watching(game, frames)
    reserving = lambda do |memory, **options|
      __real_reserve(memory, **options)
      memory.reserve(TestDOSSoundDriverKeyOns::COUNT, 4)
      memory.reserve(TestDOSSoundDriverKeyOns::INSIDE, 4)
      memory.reserve(TestDOSSoundDriverKeyOns::LOG, TestDOSSoundDriverKeyOns::ENTRIES * TestDOSSoundDriverKeyOns::ENTRY_BYTES)
    end
    placing = lambda do |memory, **options|
      __real_places(memory, **options).merge(
        TestDOSSoundDriverKeyOns::LOG => memory[TestDOSSoundDriverKeyOns::LOG],
        TestDOSSoundDriverKeyOns::COUNT => memory[TestDOSSoundDriverKeyOns::COUNT]
      )
    end
    watching_wakes = lambda do |asm, at, effects, timer, changes = DOS::Runtime::Music::NO_CHANGES, level = false|
      __real_emit_frame(TestDOSSoundDriverKeyOns::WatchingWake.new(asm, at), at, effects, timer, changes, level)
    end
    watching_keys = lambda do |asm, memory|
      __real_emit(TestDOSSoundDriverKeyOns::WatchingKeys.new(asm, memory), memory)
    end
    run = WatchingRun.new
    while_swapped(Runtime, :reserve, reserving) do
      while_swapped(Runtime, :places, placing) do
        while_swapped(Runtime::Music, :emit_frame, watching_wakes) do
          while_swapped(Runtime::Sound, :emit, watching_keys) do
            run.run(program_of(game), frames: frames)
          end
        end
      end
    end
    run
  end

  # The interpreter's moments that key a voice, in frames from the start of pass 0.
  private def keys_expected(game, frames)
    timed = VBlank::IR::Backends::Reference.new.run(program_of(game), frames: frames).timed_audio
    keyed = timed.select { |sound| sound.entry[0] == :voice && sound.entry[3].positive? }
    keyed.map { |sound| Rational(sound.moment) / console.cycles_a_frame }.uniq
  end

  FRAMES_PLAYED = 300

  # One timer interrupt, in frames: a wake is served by the first interrupt past its moment.
  TICK = Rational(1, Runtime::TICKS_A_FRAME)

  # The most a voice is keyed after its wake's moment, in frames. Measured: the most is just under
  # one interrupt (the wake waits for the interrupt after its moment, and its work is a small part
  # of one), and none is early. Half an interrupt more is allowed for the work; a wake that waited
  # for a second interrupt is two late and fails.
  LATENCY = TICK * 3 / 2

  def test_every_voice_is_keyed_after_the_interpreters_wake_and_within_the_measured_latency
    game = moments_game
    keyed = played_watching(game, FRAMES_PLAYED).keys.select { |at| at < FRAMES_PLAYED - 4 }
    expected = keys_expected(game, FRAMES_PLAYED).select { |moment| moment < FRAMES_PLAYED - 4 }
    late = expected.zip(keyed).map { |moment, at| at - moment }

    assert_operator expected.size, :>=, 100
    assert_equal expected.size, keyed.size, "a voice keyed too often or not at all"
    assert_operator late.min, :>=, 0, "a voice was keyed before its wake: #{late.min.to_f.round(3)} frames"
    assert_operator late.max, :<=, LATENCY, "a voice keyed long after its wake: #{late.max.to_f.round(3)} frames"
  end
  # How many turns of the busy loop take one frame, measured in DOSBox as the test runs: a pass of
  # +turns+ turns takes some whole number of frames (Frame::STEPS), so a pass of enough turns to
  # take ten gives a turn count for one to within a tenth.
  private def turns_a_frame
    turns = 20_000
    6.times do
      game = proc do
        screen :bitmap
        work = var(:work, 0)
        game_loop { repeat(turns) { work += 3 } }
      end
      frames = DOS::HeadlessRun.new.then { |run| run.run(program_of(game), frames: 30) && (5..12).map { |pass| run.frames_took(pass) }.min }
      return turns / (frames - 0.5) if frames >= 10

      turns = frames <= 1 ? turns * 8 : turns * 12 / (frames - 1)
    end
    raise "no number of turns made a pass of ten frames"
  end

  BUSY_FRAMES = 30

  # A pass that takes thirty frames of work, in the middle of the run: the song goes on through it,
  # a voice keyed each time its note comes, never more than a note's length and an interrupt apart.
  def test_the_song_plays_on_through_a_pass_of_thirty_frames
    game = moments_game(busy_turns: (turns_a_frame * BUSY_FRAMES).round, busy_pass: 100)
    played = played_watching(game, FRAMES_PLAYED + 60)
    keyed = played.keys

    gaps = keyed.each_cons(2).map { |before, after| after - before }
    note = Rational(console.cycles_a_second, 50) / console.cycles_a_frame # a tick of the tune, 50 a second

    assert_operator (95..140).map { |pass| played.frames_took(pass) }.max, :>=, BUSY_FRAMES - 3, "the busy pass takes about thirty frames"
    assert_operator gaps.max, :<=, note + LATENCY, "the most frames between two voices keyed: #{gaps.max.to_f.round(3)}, a note is #{note.to_f.round(3)}"
  end
end
