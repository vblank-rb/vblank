# frozen_string_literal: true

require "test_helper"

# Programs with no loop, which run off their end, shared with the Advance cartridge's own test of
# them (test/lowering/gba/vblank/builder/test_sound_before_the_end_cartridge.rb). Each asks for a
# sound or a song as its last lines.
module SoundBeforeTheEndGames
  include SharedConstants

  Score = VBlank::Audio::Score

  TUNE = Ractor.make_shareable(Score.new(tempo: 125, length: 24, plays_once: true, parts: [
                                           Score::Part.new(notes: [Score::Note.new(at: 0, key: :A4, length: 4)])
                                         ]))

  # Each game's last lines: it waits +waits+ frames, asks +asks+, and runs off its end, or with
  # +halts+ says `halt` itself. +driver+ sets up a sound driver with a tune first, on which a game's
  # own sounds are held to the end of the pass.
  GAMES = Ractor.make_shareable({
    beep: { asks: :beep },
    beep_after_a_wait: { waits: 1, asks: :beep },
    noise_after_a_wait: { waits: 1, asks: :noise },
    wave_after_a_wait: { waits: 1, asks: :wave },
    beep_then_halt: { waits: 1, asks: :beep, halts: true }
  })

  # The same on a sound driver with a tune, where the console's driver takes the rate the game
  # leaves to it (test/console/gbc and ps1, and the Advance's cartridge; the Super Nintendo and the
  # Genesis ask for a rate of their own).
  DRIVER_GAMES = Ractor.make_shareable({
    driver_beep: { driver: true, waits: 1, asks: :beep },
    driver_noise: { driver: true, waits: 1, asks: :noise },
    driver_wave: { driver: true, waits: 1, asks: :wave },
    driver_beep_then_halt: { driver: true, waits: 1, asks: :beep, halts: true }
  })

  private def ends_after(name, games = GAMES)
    driver, waits, asks, halts = games.fetch(name).values_at(:driver, :waits, :asks, :halts)
    waits ||= 0
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      if driver
        sound_driver
        songs :music, [TUNE]
      end
      define_sound :ping, frequency: 1500
      define_sound :hit, frequency: 700
      waits.times { wait_vblank }
      case asks
      when :beep then beep :ping
      when :noise then noise :hit
      when :wave then wave :sine, 440
      end
      halt if halts
    end
    b.finalize_program
    b.program
  end
end

# Each game of +games+ is asked for its sound once, played by the run's player.
module SoundBeforeTheEndTests
  def self.define_in(test, games)
    games.each do |name, game|
      test.define_method(:"test_#{name}_is_asked_for_once") do
        i = game_player.run(ends_after(name, games), frames: 8)

        assert_equal 1, i.audio.count { |entry| entry.first == game[:asks] }, i.audio.inspect
      end
    end
  end
end

# A program that runs off its end is over, and it asked for its last sound once: a game that only
# says `beep` is heard to beep once.
class TestSoundBeforeTheEnd < Minitest::Test
  include SoundBeforeTheEndGames

  SoundBeforeTheEndTests.define_in(self, SoundBeforeTheEndGames::GAMES)
end
