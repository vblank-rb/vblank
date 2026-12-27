# frozen_string_literal: true

require "test_helper"
require "place_games"
require "stringio"

# The interrupt runs on whatever the processor was doing, and what it calls (the pads, and the sound
# program with its song, effects, recordings and timer) keeps registers on a stack. While a face is
# filled the program's stack is a small one in the scratchpad, sized for the face routines alone, so
# the handler moves to a stack of its own in main RAM. A push past a stack's end writes below the
# scratchpad, where there is no memory, and the console locks up.
class TestPS1InterruptStack < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  Score = VBlank::Audio::Score

  # A song with a part on every voice, coming round every eight ticks.
  TUNE = Score.new(tempo: 125, ticks_per_beat: 24, length: 8,
                   parts: [[:C4, nil], [:E4, nil], [:G4, :wave], [:A5, :noise]].map do |key, voice|
                     notes = (0...8).map { |at| Score::Note.new(at: at, key: key, length: 1) }
                     Score::Part.new(plays: voice, notes: notes)
                   end)

  # An effect on the noise voice.
  CHIME = Score.new(tempo: 125, length: 3, plays_once: true,
                    parts: [Score::Part.new(plays: :noise, notes: [0, 2].map do |at|
                      Score::Note.new(at: at, key: :A5, length: 1)
                    end)])

  # A floor near the viewer, filled twice a pass in perspective, where every face is cut into cells,
  # while the sound driver's timer wakes several times a frame.
  def self.game
    level = PlaceGames.big_floor_data
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      sound_driver interrupts_per_second: 300
      define_sound :ping, frequency: 1500, duty: :half, decay: :none, volume: 15
      tunes = songs :music, [TUNE]
      effects = sound_effects :sfx, { chime: CHIME }
      place :floor, **level
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      passes = 0
      game_loop do
        passes += 1
        tunes.play 0 if passes == 1
        every(3) { effects.play :chime }
        every(5) { beep :ping }
        clear_screen :black
        2.times { draw_place :floor, seen_by: eye, perspective: :every_pixel }
      end
    end
    builder.finalize_program
    builder.program
  end

  def test_a_place_drawn_while_the_sound_plays_is_the_interpreters
    PS1::CheckedRun.new.run(self.class.game, frames: 40)
  end

  # The most the handler's calls push, as the console's memory shows it: the stack's memory is
  # cleared as the console starts, and the lowest word of it written since is the deepest push.
  # A handler grown deeper than half the room fails here, long before it can run past the end.
  def test_the_handlers_calls_stay_well_inside_their_stack
    rom = PS1.new.build(self.class.game)
    used = deepest_push(rom)

    assert_operator used, :>, 32, "the sound program pushes more than this, so this read nothing"
    assert_operator used, :<=, PS1::Runtime::Frame::INTERRUPT_STACK_BYTES / 2
  end

  private def deepest_push(rom)
    bytes = PS1::Runtime::Frame::INTERRUPT_STACK_BYTES
    stack = rom.built.runtime.fetch(PS1::Runtime::Frame::INTERRUPT_STACK)
    VBlank::Diagnostics::Emulator.load_ps1!
    file = VBlank::Diagnostics::PS1Profiler::FILE_NAME
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: file) do |core|
      120.times { core.run_frame }
      words = (0...(bytes / 4)).map { |i| core.ram_read32(stack + (i * 4)) }
      lowest = words.index { |word| !word.zero? } or flunk "nothing was pushed"
      bytes - (lowest * 4)
    end
  end
end
