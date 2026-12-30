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

  # A game that asks for a song (+asks+ :song) or a sound effect and is over, by running off its end
  # or, with +halts+, by saying `halt`. It waits for one frame first, and `ticks` counts the frames
  # it lives through, to show whether it goes on.
  private def over_after_asking(asks, halts:)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      ticks = 0
      once_a_frame { ticks += 1 }
      wait_vblank
      if asks == :song
        songs(:music, [TUNE]).play 0
      else
        sound_effects(:sfx, { hit: TUNE }).play :hit
      end
      clear_screen :red
      halt if halts
    end
    b.finalize_program
    b.program
  end

  # A game that asks for a song, waits for +waits+ frames, and asks for it again and is over. With
  # +recorded+ the song's part plays a recording, and with +beeps+ the game's last line is a beep.
  private def over_after_a_song(waits, recorded: false, beeps: false)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      define_sound :ping, frequency: 1500 if beeps
      if recorded
        instrument :tone, pcm: (0...2000).map { |n| ((n % 23) * 9) - 100 }, rate: 8000, note: :C4
        song(:tune) { |s| s.voice(:keys, plays: :tone) { |v| v.note :C4, :whole } }
      else
        song(:tune) { |s| s.voice(:lead) { |v| v.note :C4, :whole } }
      end
      if waits.positive?
        play_song :tune
        waits.times { wait_vblank }
      end
      play_song :tune
      beep :ping if beeps
    end
    b.finalize_program
    b.program
  end

  # A game that asks for a song on its first pass (+asked+ :before) or on the third, and halts on
  # the third. `ticks` counts its passes.
  private def halting_in_its_loop(asked)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      tune = songs(:music, [TUNE])
      ticks = 0
      game_loop do
        ticks += 1
        fill_rect ticks * 16, 8, 8, 8, :red
        tune.play 0 if ticks == (asked == :before ? 1 : 3)
        halt if ticks == 3
      end
    end
    b.finalize_program
    b.program
  end

  private def ends_after(name, games = GAMES)
    driver, waits, asks, halts = games.fetch(name).values_at(:driver, :waits, :asks, :halts)
    waits ||= 0
    b = Builder.new
    b.instance_eval do
      screen :bitmap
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

  # A song or a sound effect goes on being played after the program that asked for it is over, but
  # the program does not: its last picture stays up and it counts no more frames. Each console's
  # own cartridge is listened to in test/lowering/<console>/ (SoundAtTheEnd).
  %i[song effect].product([false, true]).each do |asks, halts|
    define_method(:"test_a_program_that_asks_for_#{asks == :song ? "a_song" : "an_effect"}_and_#{halts ? "halts" : "ends"}_is_over") do
      i = game_player.run(over_after_asking(asks, halts: halts), frames: 8)

      assert_equal 1, i[:ticks]
      assert_equal Color.resolve(:red), i.screen.pixel(10, 10)
    end
  end

  # A game that halts in its loop is over too: it counts no more passes, and its song plays on.
  %i[as_it_halts before].each do |asked|
    define_method(:"test_a_game_that_halts_in_its_loop_with_a_song_asked_for_#{asked}_is_over") do
      i = game_player.run(halting_in_its_loop(asked), frames: 8)

      assert_equal 3, i[:ticks]
    end
  end

  # The run ends where the program does, before the song it asked for last has begun, so a checked
  # run holds a cartridge to what sounds there and not to what it goes on to play.
  [0, 1, 3].each do |waits|
    define_method(:"test_a_beep_beside_a_song_at_the_end_is_logged_after_#{waits}_waits") do
      i = game_player.run(over_after_a_song(waits, beeps: true), frames: 8)

      assert_equal :beep, i.audio.last.first, i.audio.inspect
    end

    define_method(:"test_a_recorded_song_sounds_at_the_end_only_if_begun_before_it_after_#{waits}_waits") do
      skip_on_gbc "a Game Boy Color plays no recorded part"
      i = game_player.run(over_after_a_song(waits, recorded: true), frames: 8)

      assert_equal waits.zero? ? [] : [:tone], i.active_samples
      assert_equal waits.zero? ? [] : [[:song, 0]], i.sound_owners
    end
  end
end
