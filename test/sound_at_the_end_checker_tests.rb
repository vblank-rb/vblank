# frozen_string_literal: true

# A checked run of a program that is over and plays on, held to refuse a cartridge whose last
# sound of its own never comes: the sound is still queued as the game halts, so only what the
# program makes after that says whether it was played. A test class that includes this names its
# console with #console, drops the queue with #cartridge_dropping_queue and tells a chip
# register wrongly with #cartridge_missing_writes.
module SoundAtTheEndChecker
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement
  Score = VBlank::Audio::Score

  TUNE = Ractor.make_shareable(Score.new(tempo: 125, length: 24, plays_once: true, parts: [
                                           Score::Part.new(notes: [Score::Note.new(at: 0, key: :A4, length: 4)])
                                         ]))

  # A song declared, so the program plays on once it is over, and a beep as its last line.
  private def beeping_at_the_end(driver:)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap
      sound_driver interrupts_per_second: 120 if driver
      define_sound :ping, frequency: 1500
      songs :music, [TUNE]
      beep :ping
    end
    b.finalize_program
    b.program
  end

  # A sound driver's wakes go on after the program is over, and the game's own sound of its last
  # line waits for the end of its pass: a right cartridge ends with both, and is accepted.
  def self.included(test)
    %i[halt_in_loop lone_beep lone_noise].product([false, true]).each do |game, driver|
      with = driver ? "_on_a_sound_driver" : ""
      test.define_method(:"test_a_sound_missing_from_a_#{game}#{with}_is_refused") { assert_missing_sound_refused(game, driver: driver) }
      test.define_method(:"test_a_chip_wrong_at_the_end_of_a_#{game}#{with}_is_refused") do
        assert_chip_read_wrong_at_the_end_refused(game, driver: driver)
      end
    end

    [[:effect, 1], [:song, 2]].product(%i[noise beep]).each do |(asks, waits), last|
      test.define_method(:"test_a_#{last}_after_#{waits}_waits_beside_#{asks == :song ? "a_song" : "an_effect"}_is_accepted") do
        run = game_player.run(own_sound_last(asks, waits, last), frames: 8)

        assert_equal last, run.audio.last.first, run.audio.inspect
      end
    end
  end

  # A game on a sound driver that asks for a song or an effect, waits for +waits+ frames, and
  # makes a sound of its own, +last+, as its last line.
  private def own_sound_last(asks, waits, last)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap
      sound_driver interrupts_per_second: 100
      define_sound :ping, frequency: 1500
      define_sound :hit, frequency: 700
      if asks == :song
        songs(:music, [TUNE]).play 0
      else
        sound_effects(:sfx, { hit: TUNE }).play :hit
      end
      waits.times { wait_vblank }
      last == :noise ? noise(:hit) : beep(:ping)
    end
    b.finalize_program
    b.program
  end

  private def for_console(program) = program.copy.tap { |copy| copy.console = console }

  private def assert_dropped_sound_refused(driver:)
    program = beeping_at_the_end(driver: driver)
    failure = assert_raises(Disagreement) { cartridge_dropping_queue.new.run(for_console(program), frames: 8) }

    assert_includes failure.message, "sound log"
  end

  # +game+ is one that halts in its loop, or one whose only sounds are a beep and a noise on its
  # last lines. It is built whole, or without its last sound for +without_last+.
  private def playing_on(game, driver:, without_last: false)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap
      sound_driver interrupts_per_second: 100 if driver
      define_sound :ping, frequency: 1500
      case game
      when :halt_in_loop
        tune = songs(:music, [TUNE])
        passes = 0
        game_loop do
          passes += 1
          tune.play 0 if passes == 1
          beep :ping if passes == 3 && !without_last
          halt if passes == 3
        end
      when :lone_beep
        noise :hit
        beep :ping unless without_last
      when :lone_noise
        beep :ping
        noise :hit unless without_last
      end
    end
    b.finalize_program
    b.program
  end

  private def assert_missing_sound_refused(game, driver:)
    cartridge = other_cartridge(for_console(playing_on(game, driver: driver, without_last: true)))
    failure = assert_raises(Disagreement, game.to_s) { cartridge.run(for_console(playing_on(game, driver: driver)), frames: 8) }

    assert_includes failure.message, "sound log"
  end

  private def assert_chip_read_wrong_at_the_end_refused(game, driver:)
    failure = assert_raises(Disagreement, game.to_s) do
      cartridge_misreading_at_the_end.new.run(for_console(playing_on(game, driver: driver)), frames: 8)
    end

    assert_includes failure.message, "the sound chip"
  end

  # A checked run that plays the cartridge of +other+ whatever program it is given.
  private def other_cartridge(other)
    Class.new(checked_run) do
      define_method(:build) do |program|
        super(other)
        @built_for = program
        @rom
      end
    end.new
  end

  private def assert_unwritten_register_refused(driver:)
    program = beeping_at_the_end(driver: driver)
    failure = assert_raises(Disagreement) { cartridge_missing_writes.new.run(for_console(program), frames: 8) }

    assert_includes failure.message, "the end of the run: the sound chip"
  end
end
