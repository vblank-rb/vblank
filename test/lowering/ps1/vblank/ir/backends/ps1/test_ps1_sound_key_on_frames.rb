# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ractor_workers"
require "delegate"
require "tmpdir"

# Which frame a PlayStation game keys each of its voices on, in Beetle PSX, for a game that names
# nothing finer than a frame: no sound driver, no screen row, no `this_frame:`. Such a game's sound
# is played from the blank's interrupt, and each voice starts on the frame the interpreter starts
# it, while every pass keeps up with the screen.
#
# The program is built with a few instructions that keep the count of blanks as it keys voices, in
# RAM the game does not use.
class TestPS1SoundKeyOnFrames < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands methods of the runtime in for others while it builds

  Runtime = VBlank::IR::Backends::PS1::Runtime

  # RAM above anything this game uses, below the stack: a count of key-ons, then each one's blank.
  KEY_ONS = 0x801C_0000

  # The pass that asks for the last thing, which stops the song: no voice starts after it, so a
  # game that has got past it has keyed all it ever will, and the two lists are compared whole.
  LAST_REQUEST = 190
  FRAMES_PLAYED = 300

  # An assembler that keeps the count of blanks as rt_sound_keys starts, when it has a voice to key.
  class KeepingBlanks < SimpleDelegator
    def initialize(asm, memory)
      super(asm)
      @at = ->(name) { Runtime.at(memory, name) }
    end

    def label(name)
      __getobj__.label(name)
      emit_blank_kept(__getobj__) if name == "rt_sound_keys"
    end

    private def emit_blank_kept(asm)
      asm.lw(:t0, @at.call(Runtime::Sound::KEYS_ON), :gp)
      asm.lw(:t9, @at.call(Runtime::Frame::FRAMES), :gp)
      asm.beq(:t0, :zero, "blank_kept")
      asm.li(:t8, KEY_ONS)
      asm.lw(:t2, 0, :t8)
      asm.nop
      asm.sll(:t3, :t2, 2)
      asm.addu(:t3, :t3, :t8)
      asm.sw(:t9, 4, :t3)
      asm.addiu(:t2, :t2, 1)
      asm.sw(:t2, 0, :t8)
      asm.label("blank_kept")
    end
  end

  private def game
    last_request = LAST_REQUEST
    tune = SoundMomentsGame.tune
    chime = SoundMomentsGame.chime
    proc do
      enable_sound
      sfx = sound_effects :sfx, { chime: chime, bell: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 1
        sfx.play :chime if count == 40
        sfx.play :bell if count == 75
        sfx.play :chime if count == 110
        stop_music if count == 130
        music.play 0 if count == 150
        stop_music if count == last_request
        count.store! count + 1
        wait_vblank
      end
    end
  end

  # The frames the interpreter starts a voice on.
  private def frames_that_key_on(frames)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval(&game)
    builder.finalize_program
    frame = VBlank::Console.described(:ps1).cycles_a_frame
    timed = Reference.new.run(builder.program, frames: frames).timed_audio
    keyed = timed.select { |sound| (sound.entry[0] == :voice && sound.entry[3].positive?) || (sound.entry[0] == :noise && sound.entry[1]) }
    keyed.map { |sound| (sound.moment / frame).floor }.uniq
  end

  # The blanks the game keyed voices on, and how many passes it had ended.
  private def blanks_keyed_on(frames)
    cartridge = VBlank.build("KEYONS", console: :ps1, out: nil, err: nil, &game)
    path = File.join(Dir.mktmpdir("ps1-key-on-frames"), "game.exe")
    cartridge.write(path)
    VBlank::Console.for(:ps1).load_emulator!
    core = RubyPS1Emulator::Core.new(path)
    frames.times { core.run_frame }
    passes = core.ram_read32(Ractor.current[:ps1_key_on_memory][Runtime::Frame::PASSES])
    [Array.new(core.ram_read32(KEY_ONS)) { |i| core.ram_read32(KEY_ONS + 4 + (i * 4)) }.uniq, passes]
  ensure
    core&.destroy
  end

  def test_each_voice_is_keyed_on_the_frame_the_interpreter_starts_it
    keeping = lambda do |asm, at|
      __real_emit_keys(KeepingBlanks.new(asm, Ractor.current[:ps1_key_on_memory]), at)
    end
    reserving = lambda do |memory|
      Ractor.current[:ps1_key_on_memory] = memory
      __real_reserve(memory)
    end
    keyed = passes = nil
    while_swapped(Runtime::Sound, :reserve, reserving) do
      while_swapped(Runtime::Sound, :emit_keys, keeping) { keyed, passes = blanks_keyed_on(FRAMES_PLAYED) }
    end
    started = frames_that_key_on(FRAMES_PLAYED)

    assert_operator passes, :>, LAST_REQUEST + 5, "the game got past its last request"
    assert_operator started.length, :>=, 40
    assert_equal started.map { |frame| frame - started.first }, keyed.map { |blank| blank - keyed.first }
  end
end
