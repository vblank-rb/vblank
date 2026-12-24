# frozen_string_literal: true

require "test_helper"
require "ractor_workers"
require "delegate"

# When a DOS game on its sound driver's timer keys each voice, in DOSBox, against the interpreter's
# wake moments. The program is built with a few instructions put in that note the time as a wake
# writes a voice's key bit to the AdLib, and as the runtime sees each retrace, and keep them in
# memory the game does not use.
#
# THE CLOCK IS THE TIMER CHIP'S OWN, not the runtime's count of its interrupts: the chip is not
# locked to the retrace, so an interrupt is counted at the same eighth of a frame whether it came at
# the start of that eighth or at its end. A time is the interrupts counted times the chip's count,
# plus how far its counter has gone down since (counter 0 counts down once a period, which
# Runtime#emit_timer_start arranges for a game on a timer). A key-on is placed in frames from the
# retrace before it, whose time is taken the same way, and the retrace's frame is the runtime's own
# count. The interpreter's moments are cycles of the display's clock from the start of pass 0, a
# frame being Console::Description#cycles_a_frame of them.
class TestDOSSoundDriverKeyOns < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands methods of the runtime in for others while it builds

  DOS = VBlank::IR::Backends::DOS
  Runtime = DOS::Runtime
  Score = VBlank::Audio::Score

  # What the instructions keep: how many key-ons, and for each two double words, the interrupts
  # counted when it was written and the timer's counter then. And the same for each retrace, with
  # the frames the runtime has counted at it first.
  LOG = "rt test key log"
  COUNT = "rt test key count"
  INSIDE = "rt test inside a wake"
  ENTRIES = 600
  ENTRY_BYTES = 8
  RETRACE_LOG = "rt test retrace log"
  RETRACE_COUNT = "rt test retrace count"
  RETRACE_ENTRIES = 600
  RETRACE_ENTRY_BYTES = 12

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
    asm.push(:edx)
    emit_time_noted(asm, at, Runtime.timer_count(memory.screen), X86.mem(:bx, memory[LOG], size: 32), X86.mem(:bx, memory[LOG] + 4, size: 32))
    asm.pop(:edx)
    asm.inc(at.call(COUNT))
    asm.label("#{skip}_full")
    asm.pop(:ecx)
    asm.pop(:ebx)
    asm.pop(:eax)
    asm.label(skip)
    asm.popf
  end

  X86 = DOS::X86

  # The interrupts counted and the timer's counter, put at +ticks_place+ and +counter_place+. The
  # counter is read as the data sheet says (latched, low byte then high), less a period where the
  # interrupt controller holds an interrupt raised and not served, which the interrupts counted do
  # not have yet. Interrupts must be off. Changes EAX, ECX, EDX. This is written out here and does
  # not call the runtime's own reading, so a fault in that does not hide itself.
  def self.emit_time_noted(asm, at, period, ticks_place, counter_place)
    h = VBlank::Console::DOSHardware
    asm.mov(:al, 0)
    asm.out_byte(h::PIT_COMMAND)
    asm.in_byte(h::PIT_COUNTER_0)
    asm.mov(:cl, :al)
    asm.in_byte(h::PIT_COUNTER_0)
    asm.mov(:ah, :al)
    asm.mov(:al, :cl)
    asm.movzx(:eax, :ax)
    asm.push(:eax)
    asm.mov(:al, h::PIC_READ_RAISED)
    asm.out_byte(h::INTERRUPT_CONTROLLER)
    asm.in_byte(h::INTERRUPT_CONTROLLER)
    asm.test(:al, 1)
    asm.pop(:eax)
    raised = "time_noted_#{asm.here}"
    asm.je(raised)
    asm.sub(:eax, period)
    asm.label(raised)
    asm.mov(:edx, at.call(Runtime::Frame::TIMER_TICKS))
    asm.mov(ticks_place, :edx)
    asm.mov(counter_place, :eax)
  end

  # An assembler that notes the time as the retrace is seen: where rt_music_pass_close begins, which
  # the runtime calls once the wait's retrace has begun.
  class WatchingRetrace < SimpleDelegator
    def initialize(asm, memory)
      super(asm)
      @memory = memory
    end

    def label(name)
      __getobj__.label(name)
      TestDOSSoundDriverKeyOns.emit_retrace_noted(__getobj__, @memory) if name == "rt_music_pass_close"
    end
  end

  def self.emit_retrace_noted(asm, memory)
    at = ->(name) { X86.mem(nil, memory[name], size: 32) }
    skip = "retrace_noted_#{asm.here}"
    asm.pushf
    asm.cli
    asm.push(:eax)
    asm.push(:ebx)
    asm.push(:ecx)
    asm.push(:edx)
    asm.mov(:ebx, at.call(RETRACE_COUNT))
    asm.cmp(:ebx, RETRACE_ENTRIES)
    asm.jae(skip)
    asm.mov(:eax, RETRACE_ENTRY_BYTES)
    asm.mul(:ebx)
    asm.mov(:ebx, :eax)
    asm.mov(:eax, at.call(Runtime::Frame::FRAMES))
    asm.add(:eax, at.call(Runtime::Frame::FRAMES_TAKEN))
    asm.mov(X86.mem(:bx, memory[RETRACE_LOG], size: 32), :eax)
    emit_time_noted(asm, at, Runtime.timer_count(memory.screen), X86.mem(:bx, memory[RETRACE_LOG] + 4, size: 32), X86.mem(:bx, memory[RETRACE_LOG] + 8, size: 32))
    asm.inc(at.call(RETRACE_COUNT))
    asm.label(skip)
    asm.pop(:edx)
    asm.pop(:ecx)
    asm.pop(:ebx)
    asm.pop(:eax)
    asm.popf
  end

  def self.signed(number) = [number].pack("V").unpack1("l<")

  # The chip's clocks at a time: whole periods counted, and the clocks since the last began.
  def self.clocks(ticks, counter, period) = (ticks * period) + (period - counter)

  # When each voice was keyed, in frames from the start of pass 0: placed from the retrace
  # before it,
  # by the chip's clocks since, as a fraction of a frame (eight periods). +keys+ is each
  # key-on's
  # [interrupts counted, counter] and +retraces+ each retrace's [frames counted, interrupts counted,
  # counter].
  def self.placed(keys, retraces, period)
    keys.filter_map do |ticks, counter|
      now = clocks(ticks, counter, period)
      retrace = retraces.reverse_each.find { |_, retraced_ticks, retraced_counter| clocks(retraced_ticks, retraced_counter, period) <= now }
      next unless retrace

      frame, retraced_ticks, retraced_counter = retrace
      frame + Rational(now - clocks(retraced_ticks, retraced_counter, period), period * Runtime::TICKS_A_FRAME)
    end
  end

  # A run that keeps what the instructions noted as each pass is read.
  class WatchingRun < DOS::HeadlessRun
    # When each voice was keyed, in frames from the start of pass 0, placed from the retrace before
    # it.
    def keys = TestDOSSoundDriverKeyOns.placed(@key_times, @retrace_times, Runtime.timer_count(DOS::Screen.of(@built_for)))

    private def record_moment(frame, variables, lists, picture, sounds)
      @key_times ||= []
      @retrace_times ||= []
      count = read32(runtime_place(COUNT))
      (@key_times.size...count).each do |number|
        at = runtime_place(LOG) + (number * ENTRY_BYTES)
        @key_times << [read32(at), TestDOSSoundDriverKeyOns.signed(read32(at + 4))]
      end
      retraces = read32(runtime_place(RETRACE_COUNT))
      (@retrace_times.size...retraces).each do |number|
        at = runtime_place(RETRACE_LOG) + (number * RETRACE_ENTRY_BYTES)
        @retrace_times << [read32(at), read32(at + 4), TestDOSSoundDriverKeyOns.signed(read32(at + 8))]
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
  private def moments_game(busy_turns: nil, busy_pass: nil)
    tune = alternating_tune
    proc do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: TestDOSSoundDriverKeyOns::WAKES
      music = songs :music, [tune]
      count = 0
      # `var`: only a game with a busy loop writes it, and a plain number nothing writes is left
      # out of the program.
      work = var(:work, 0)
      game_loop do
        music.play 0 if count == 1
        music.play 0 if count == 150
        repeat(busy_turns) { work += 3 } if busy_turns && (busy_pass.nil? || count == busy_pass)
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
      memory.reserve(TestDOSSoundDriverKeyOns::RETRACE_COUNT, 4)
      memory.reserve(TestDOSSoundDriverKeyOns::RETRACE_LOG, TestDOSSoundDriverKeyOns::RETRACE_ENTRIES * TestDOSSoundDriverKeyOns::RETRACE_ENTRY_BYTES)
    end
    placing = lambda do |memory, **options|
      __real_places(memory, **options).merge(
        TestDOSSoundDriverKeyOns::LOG => memory[TestDOSSoundDriverKeyOns::LOG],
        TestDOSSoundDriverKeyOns::COUNT => memory[TestDOSSoundDriverKeyOns::COUNT],
        TestDOSSoundDriverKeyOns::RETRACE_LOG => memory[TestDOSSoundDriverKeyOns::RETRACE_LOG],
        TestDOSSoundDriverKeyOns::RETRACE_COUNT => memory[TestDOSSoundDriverKeyOns::RETRACE_COUNT]
      )
    end
    watching_wakes = lambda do |asm, at, effects, timer, changes = DOS::Runtime::Music::NO_CHANGES, level = false|
      __real_emit_frame(TestDOSSoundDriverKeyOns::WatchingWake.new(asm, at), at, effects, timer, changes, level)
    end
    watching_keys = lambda do |asm, memory|
      __real_emit(TestDOSSoundDriverKeyOns::WatchingKeys.new(asm, memory), memory)
    end
    watching_retraces = lambda do |asm, memory, at, timer|
      __real_emit_pass_close(TestDOSSoundDriverKeyOns::WatchingRetrace.new(asm, memory), memory, at, timer)
    end
    @instructions = { reserving: reserving, placing: placing, watching_wakes: watching_wakes, watching_keys: watching_keys,
                      watching_retraces: watching_retraces }
    run = WatchingRun.new
    with_instructions_in { run.run(program_of(game), frames: frames) }
    run
  end

  # The block, with the runtime built with the instructions that note the clock (#played_watching
  # sets them up).
  private def with_instructions_in
    i = @instructions
    while_swapped(Runtime, :reserve, i[:reserving]) do
      while_swapped(Runtime, :places, i[:placing]) do
        while_swapped(Runtime::Music, :emit_frame, i[:watching_wakes]) do
          while_swapped(Runtime::Music, :emit_pass_close, i[:watching_retraces]) do
            while_swapped(Runtime::Sound, :emit, i[:watching_keys]) do
              yield
            end
          end
        end
      end
    end
  end

  # The game played free, as a person's machine plays it, for +frames+ frames in DOSBox through the
  # probe, which holds no pass for a reader: when each voice was keyed, as #played_watching has it,
  # and how many passes were played.
  private def played_free(game, frames)
    played_watching(game, 1) if @instructions.nil? # sets the instructions up
    exe = nil
    with_instructions_in { exe = DOS.new.build(program_of(game)) }
    Dir.mktmpdir("key-ons-free") do |dir|
      path = File.join(dir, "GAME.EXE")
      exe.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path)
      probe.step(frames)
      at = exe.built.runtime
      keys = Array.new(probe.read32(at.fetch(COUNT))) do |number|
        place = at.fetch(LOG) + (number * ENTRY_BYTES)
        [probe.read32(place), TestDOSSoundDriverKeyOns.signed(probe.read32(place + 4))]
      end
      retraces = Array.new(probe.read32(at.fetch(RETRACE_COUNT))) do |number|
        place = at.fetch(RETRACE_LOG) + (number * RETRACE_ENTRY_BYTES)
        [probe.read32(place), probe.read32(place + 4), TestDOSSoundDriverKeyOns.signed(probe.read32(place + 8))]
      end
      passes = probe.read32(at.fetch(Runtime::Frame::PASSES))
      probe.close
      [TestDOSSoundDriverKeyOns.placed(keys, retraces, Runtime.timer_count(DOS::Screen.of(program_of(game)))), passes]
    end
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

  # The most a voice is keyed after its wake's moment, in frames: one interrupt, since a wake waits
  # for the interrupt after its moment, and a quarter of one for the wake's own work before it keys.
  # Measured with the timer chip's clock: every voice is keyed between 0.02 and 0.15 of a frame
  # after its moment, one interrupt being 0.125. None is early. A wake served by the interrupt after
  # the right one is a whole interrupt later, and fails.
  LATENCY = TICK * 5 / 4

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
        work = 0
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
  # A pass that does its work in nearly all of a frame reaches its wait a little before the retrace,
  # and is one frame long. The timer's eighth interrupt of the frame comes a part of a tick before
  # the retrace, so counting the frames from the whole interrupts since the last retrace made a pass
  # that reached its wait after that interrupt two frames long, and the song played a whole extra
  # frame of wakes at once at the retrace: early. Here the game runs free (nothing holds a pass for
  # a reader), each pass doing 22000, 22500 or 23000 turns of work (about all that a frame holds
  # with the wakes, measured as the frames the run takes): each is a pass a frame, and no voice is
  # keyed before its wake.
  def test_a_pass_that_reaches_its_wait_just_before_the_retrace_takes_one_frame_and_plays_each_wake_on_time
    [22_000, 22_500, 23_000].each do |turns|
      game = moments_game(busy_turns: turns)
      keys, passes = played_free(game, 130)
      expected = keys_expected(game, 130).select { |moment| moment < 120 }
      keyed = keys.select { |at| at < 120 }

      assert_operator passes, :>=, 120, "passes in 130 frames, at #{turns} turns of work"
      assert_equal expected.size, keyed.size, "voices keyed, at #{turns} turns of work"
      late = expected.zip(keyed).map { |moment, at| at - moment }
      assert_operator late.min, :>=, 0, "a voice keyed before its wake, at #{turns} turns of work"
      assert_operator late.max, :<=, LATENCY, "a voice keyed long after its wake, at #{turns} turns of work"
    end
  end
end
