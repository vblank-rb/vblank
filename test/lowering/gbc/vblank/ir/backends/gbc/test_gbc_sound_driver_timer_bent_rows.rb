# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game with rows bent by scroll_each_row, a tune on the sound driver's timer and a chime asked for
# every few dozen passes. Each bent row is scrolled by the display's interrupt as the line before it
# ends, so whatever the sound code does between two lines must not hold that interrupt off past
# the line's start. Every pass is held to the interpreter's picture (GBC::CheckedRun).
class TestGBCSoundDriverTimerBentRows < Minitest::Test
  Game = SoundMomentsGame

  # A chime asked for each 37 passes: the pass that asks ends at a line a little different from the
  # one before it, so over a few hundred passes it ends at every part of the screen.
  # +busy+ makes each pass's work before the chime a different length, so the game asks for it
  # while the screen's rows are being drawn and not in the blank alone.
  private def chiming_bent_game(every: 37, recording: false, busy: false, fade: false)
    tune = Game.tune
    chime = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("BENT CHIME", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      image(:green_art, "#" => :green) { solid }
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      enable_sound
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm if recording
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      spin = var(:spin, 0)
      game_loop do
        music.play 0 if count == 1
        music_volume((count & 1) * 50 + 50) if fade
        hum.play(loop: true) if recording && count == 3
        repeat(count % 40) { spin += 1 } if busy
        effects.play :chime if count % every == 5 % every
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # How many rows' interrupts were taken between the arrivals at the two places +span+ names in
  # the cartridge's own code, over +frames+.
  private def rows_taken_between(program, frames: 200, &span)
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(program)
    from, to = span.call(rom.built.code)
    row = VBlank::Console::GBCHardware::STAT_VECTOR
    inside = false
    taken = 0
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gbc") do |core|
      core.record_arrivals([from, to, row])
      frames.times do
        core.run_frame
        core.take_arrivals.each do |arrival|
          inside = arrival.first == from unless arrival.first == row
          taken += 1 if inside && arrival.first == row
        end
      end
    end
    taken
  end

  private def rows_taken_in_restamp(program)
    rows_taken_between(program) do |code|
      %w[rt_timer_restamp_each rt_timer_restamp_done].map { |name| code.fetch(name).address }
    end
  end

  # From rt_timer_send's first instruction to the return of a request it listed, which is the
  # instruction before the answer for a full list.
  private def rows_taken_while_listing(program)
    rows_taken_between(program) do |code|
      [code.fetch("rt_timer_send").address, code.fetch("rt_timer_send_full").address - 1]
    end
  end

  # The blank's wait can end with the screen's first lines being drawn, and the requests are
  # stamped again then: the rows' interrupts are taken while that walk goes on. A chime asked for
  # by every pass puts a request on the list each time.
  def test_a_rows_interrupt_is_taken_while_requests_are_restamped
    assert_operator rows_taken_in_restamp(chiming_bent_game(every: 1)), :>, 0
  end

  # ...and where a recording has the timer and the wakes come on the display's interrupt too.
  def test_a_rows_interrupt_is_taken_while_requests_are_restamped_beside_a_recording
    assert_operator rows_taken_in_restamp(chiming_bent_game(every: 1, recording: true)), :>, 0
  end

  # A game asks for a sound with everything held off: the rows' interrupts are let in while the
  # request is put on the list.
  def test_a_rows_interrupt_is_taken_while_a_request_is_listed
    assert_operator rows_taken_while_listing(chiming_bent_game(every: 1, busy: true)), :>, 0
  end

  # ...and where a recording has the timer and the wakes come on the display's interrupt too.
  def test_a_rows_interrupt_is_taken_while_a_request_is_listed_beside_a_recording
    assert_operator rows_taken_while_listing(chiming_bent_game(every: 1, recording: true, busy: true)), :>, 0
  end

  # A pass that changed the music's volume sends it as it publishes, and the rows' interrupts are
  # still let in while the published requests are walked.
  def test_a_rows_interrupt_is_taken_while_a_pass_that_changed_the_volume_publishes
    taken = rows_taken_between(chiming_bent_game(every: 1, fade: true)) do |code|
      %w[rt_timer_publish_each rt_timer_publish_done].map { |name| code.fetch(name).address }
    end

    assert_operator taken, :>, 0
  end

  # A game with a recording and a status bar that covers its sprites: the wakes come on the
  # display's interrupt, and the game asks for a chime again and again while the screen is drawn.
  private def chiming_covering_bar_game
    tune = Game.tune
    chime = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("BAR CHIME", consoles: %i[gbc]) do
      screen :tiled
      image(:red_art, "#" => :red) { solid }
      image(:green_art, "#" => :green) { solid }
      image(:ball, "#" => :white) { solid }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
      sprite :ball, at: [40, screen_height - 20]
      sound_driver
      enable_sound
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      count = var(:count, 0)
      spin = var(:spin, 0)
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if count == 3
        bar.covers_sprites = true if count == 2
        repeat(count % 40) { spin += 1 }
        12.times do
          effects.play :chime
          repeat(3) { spin += 1 }
        end
        repeat(250) { spin += 1 }
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # The cycles between one wake's step and the next, after the first few, over +frames+.
  private def cycles_between_wakes(program, frames: 600)
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(program)
    step = rom.built.code.fetch("rt_wake_step").address
    cycles = []
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gbc") do |core|
      core.record_arrivals([step])
      frames.times do
        core.run_frame
        cycles.concat(core.take_arrivals.map(&:last))
      end
    end
    cycles.each_cons(2).map { |before, after| after - before }.drop(10)
  end

  # A wake whose line falls while a request is listed is asked about once the listing is done, and
  # so is not left until the blank. Wakes come twice a frame, so no two are a frame apart.
  def test_a_wake_due_while_a_request_is_listed_is_played_in_that_frame
    frame = 2 * VBlank::Console.described(:gbc).cycles_a_frame

    assert_operator cycles_between_wakes(chiming_covering_bar_game).max, :<, frame * 3 / 4
  end

  def test_every_pass_of_a_bent_game_with_a_timer_tune_and_a_chime
    VBlank::IR::Backends::GBC::CheckedRun.new.run(chiming_bent_game, frames: 300) # raises where the two part
  end
end
