# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ractor_workers"
require "delegate"
require "tmpdir"

# When a PlayStation game on its sound driver's timer keys its voices in Beetle PSX, against the
# interpreter's wake moments, and how long the program has interrupts off to do it. The program is
# built with a few instructions put in that read the console's line timer and keep what they see
# in RAM the game does not use.
class TestPS1SoundDriverKeyOns < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands methods of the runtime in for others while it builds

  PS1 = VBlank::IR::Backends::PS1
  Runtime = PS1::Runtime
  Hardware = VBlank::Console::PS1Hardware
  Game = SoundMomentsGame

  # RAM above anything these games use and below the stack: a count of key-ons then, for each, its
  # line and its voices, and the longest stretches of lines.
  KEY_ONS = 0x801C_0000
  STRETCH_FROM = 0x801B_0000
  LONGEST_IN_HANDLER = 0x801B_0004
  LONGEST_IN_GAME = 0x801B_0008

  # An assembler that keeps a key-on's line and voices as rt_sound_keys starts.
  class KeepingKeyOns < SimpleDelegator
    def initialize(asm, memory)
      super(asm)
      @at = ->(name) { Runtime.at(memory, name) }
    end

    def label(name)
      __getobj__.label(name)
      emit_key_on_kept(__getobj__) if name == "rt_sound_keys"
    end

    private def emit_key_on_kept(asm)
      asm.lw(:t0, @at.call(Runtime::Sound::KEYS_ON), :gp)
      asm.lw(:t3, @at.call(Runtime::DriverTimer::ON), :gp)
      asm.beq(:t0, :zero, "key_on_kept")
      asm.beq(:t3, :zero, "key_on_kept")
      asm.lui(:t1, Hardware::IO >> 16)
      asm.lhu(:t2, Hardware::TIMER1_COUNT & 0xFFFF, :t1)
      asm.lw(:t3, @at.call(Runtime::DriverTimer::COUNT_READ), :gp)
      asm.lw(:t9, @at.call(Runtime::DriverTimer::NOW), :gp)
      asm.subu(:t2, :t2, :t3)
      asm.andi(:t2, :t2, 0xFFFF)
      asm.addu(:t9, :t9, :t2) # the lines since the clock's nought
      asm.li(:t8, KEY_ONS)
      asm.lw(:t2, 0, :t8)
      asm.nop
      asm.sll(:t3, :t2, 3)
      asm.addu(:t3, :t3, :t8)
      asm.sw(:t9, 4, :t3)
      asm.sw(:t0, 8, :t3)
      asm.addiu(:t2, :t2, 1)
      asm.sw(:t2, 0, :t8)
      asm.label("key_on_kept")
    end
  end

  # An assembler that keeps the most lines the interrupt's handler has taken.
  class TimingHandler < SimpleDelegator
    def label(name)
      asm = __getobj__
      asm.label(name)
      case name
      when "rt_interrupt_not_pad" then TestPS1SoundDriverKeyOns.emit_stretch_begins(asm, :t0, :t1)
      when "rt_interrupt_done" then TestPS1SoundDriverKeyOns.emit_stretch_ends(asm, LONGEST_IN_HANDLER)
      end
    end
  end

  def self.emit_stretch_begins(asm, port, count)
    asm.lui(port, Hardware::IO >> 16)
    asm.lhu(count, Hardware::TIMER1_COUNT & 0xFFFF, port)
    asm.li(port, STRETCH_FROM)
    asm.sw(count, 0, port)
  end

  def self.emit_stretch_ends(asm, longest)
    kept = "stretch_kept_#{longest}_#{asm.object_id}_#{Ractor.current[:stretches] = Ractor.current[:stretches].to_i + 1}"
    asm.lui(:t0, Hardware::IO >> 16)
    asm.lhu(:t1, Hardware::TIMER1_COUNT & 0xFFFF, :t0)
    asm.li(:t0, STRETCH_FROM)
    asm.lw(:t2, 0, :t0)
    asm.lw(:t3, longest - STRETCH_FROM, :t0)
    asm.subu(:t1, :t1, :t2)
    asm.andi(:t1, :t1, 0xFFFF)
    asm.slt(:t2, :t3, :t1)
    asm.beq(:t2, :zero, kept)
    asm.sw(:t1, longest - STRETCH_FROM, :t0)
    asm.label(kept)
  end

  # The pass that asks for the last thing, which stops the song: no voice starts after it, so a
  # game that has got past it has keyed all it ever will, and the two lists are compared whole.
  LAST_REQUEST = 190
  FRAMES_PLAYED = 300

  # A song from the second pass, the chime asked plainly and at a screen row, the bell at another.
  # The rows are well clear of the wakes.
  private def moments_game
    last_request = LAST_REQUEST
    tune = Game.tune
    chime = Game.chime
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime, bell: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 1
        sfx.play :chime if count == 40
        sfx.play :bell, sent_after_rows: 100 if count == 75
        sfx.play :chime, sent_after_rows: 30 if count == 110
        music.play 0, sent_after_rows: 200 if count == 150
        stop_music if count == last_request
        stop_music if count == 130
        count.store! count + 1
        wait_vblank
      end
    end
  end

  private def console = VBlank::Console.described(:ps1)

  # The moments of the interpreter's wakes that start a voice, in screen lines from the blank that
  # ends the first pass, which is where the program's clock has its nought.
  private def wakes_that_key_on(frames)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval(&moments_game)
    builder.finalize_program
    timed = Reference.new.run(builder.program, frames: frames).timed_audio
    keyed = timed.select { |sound| (sound.entry[0] == :voice && sound.entry[3].positive?) || (sound.entry[0] == :noise && sound.entry[1]) }
    keyed.map { |sound| (sound.moment - console.cycles_a_frame) / console.cycles_a_line }.uniq
  end

  private def play(frames)
    cartridge = VBlank.build("KEYONS", console: :ps1, out: nil, err: nil, &moments_game)
    path = File.join(Dir.mktmpdir("ps1-key-ons"), "game.exe")
    cartridge.write(path)
    VBlank::Console.for(:ps1).load_emulator!
    core = RubyPS1Emulator::Core.new(path)
    frames.times { core.run_frame }
    yield core
  ensure
    core&.destroy
  end

  # How many lines after its wake's moment a voice is keyed, at most. A wake's interrupt comes on
  # the first whole line at or after its moment, and the wake's work before it keys is about a
  # line more: this game's voices are keyed one to two lines after their wakes, with one three
  # lines after. A line is about 64 microseconds, or three of the chip's samples.
  MOST_LINES_AFTER_WAKE = 3

  def test_every_voice_is_keyed_on_the_interpreters_wake
    keeping = lambda do |asm, at|
      __real_emit_keys(KeepingKeyOns.new(asm, Ractor.current[:ps1_key_on_memory]), at)
    end
    reserving = lambda do |memory|
      Ractor.current[:ps1_key_on_memory] = memory
      __real_reserve(memory)
    end
    keyed = passes = nil
    while_swapped(Runtime::Sound, :reserve, reserving) do
      while_swapped(Runtime::Sound, :emit_keys, keeping) do
        play(FRAMES_PLAYED) do |core|
          passes = core.ram_read32(Ractor.current[:ps1_key_on_memory][Runtime::Frame::PASSES])
          keyed = Array.new(core.ram_read32(KEY_ONS)) { |i| core.ram_read32(KEY_ONS + 4 + (i * 8)) }.uniq
        end
      end
    end

    assert_operator passes, :>, LAST_REQUEST + 5, "the game got past its last request"
    wakes = wakes_that_key_on(FRAMES_PLAYED)
    after = keyed.map do |line|
      wake = wakes.reverse.find { |moment| moment <= line }
      [wake, wake && (line - wake)]
    end

    assert_operator wakes.length, :>=, 100
    refute after.any? { |wake, _| wake.nil? }, "a voice was keyed before the first wake that keys one"
    assert_equal wakes, after.map(&:first), "a key-on for each wake that starts a voice, and none between"
    lines = after.map { |_, past| past.to_f.round(1) }
    assert_operator lines.max, :<=, MOST_LINES_AFTER_WAKE, "a voice was keyed long after its wake: #{lines.tally.sort.to_h}"
  end

  # The longest the program may have interrupts off, in screen lines: the handler with a wake in
  # it takes two for this game, and the game's own code as it serves a pass's end one. The line
  # timer counts whole lines, so the bound has one line over the longer. For scale, a driver that
  # wakes 480 times a second wakes every 33 lines, and a stretch of a frame would lose a blank.
  MOST_LINES_OFF = 3

  def test_interrupts_are_off_for_a_small_part_of_the_time_between_two_wakes
    timing = lambda do |asm, at, counting: false, timer: false, sound: false|
      __real_emit_interrupt(TimingHandler.new(asm), at, counting: counting, timer: timer, sound: sound)
    end
    off = lambda do |asm|
      __real_emit_interrupts_off(asm)
      TestPS1SoundDriverKeyOns.emit_stretch_begins(asm, :k0, :k1)
      asm.move(:k1, :zero)
    end
    on = lambda do |asm|
      TestPS1SoundDriverKeyOns.emit_stretch_ends(asm, LONGEST_IN_GAME)
      __real_emit_interrupts_on(asm)
    end
    handler = game = nil
    while_swapped(Runtime::Frame, :emit_interrupt, timing) do
      while_swapped(Runtime::DriverTimer, :emit_interrupts_off, off) do
        while_swapped(Runtime::DriverTimer, :emit_interrupts_on, on) do
          play(260) do |core|
            handler = core.ram_read32(LONGEST_IN_HANDLER)
            game = core.ram_read32(LONGEST_IN_GAME)
          end
        end
      end
    end

    assert_operator handler, :>, 0, "the handler was timed"
    assert_operator game, :>, 0, "the pass's end was timed"
    assert_operator handler, :<=, MOST_LINES_OFF, "the interrupt's handler"
    assert_operator game, :<=, MOST_LINES_OFF, "the game's own code"
  end
end
