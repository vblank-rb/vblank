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

  # Thirty wakes of the sound driver for every seven frames: over a few dozen frames they fall
  # on every line of the screen.
  CROWDED_WAKES = Rational(30, 7)

  # Ten sprites on the rows from line 40, over bent rows: their pictures take the most dots out of
  # a line, so the interrupt that bends the next row has the least of it left. +wakes+ is the
  # driver's wakes a frame. +spin+ is work done before the chime, which moves where the request
  # and the pass end.
  private def crowded_bent_game(spin: 0, wakes: CROWDED_WAKES)
    tune = Game.tune
    chime = Game.chime
    console = VBlank::Console.described(:gbc)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame) * wakes
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("CROWDED BENT", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      image(:dot, "#" => :blue) { solid }
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      10.times { |at| sprite :"dot#{at}", at: [4 + at * 15, 40], image: :dot }
      enable_sound
      sound_driver interrupts_per_second: rate
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        music.play 0 if count == 1
        if count & 1 == 1 && count > 4
          repeat(spin) { busy += 1 } if spin > 0
          effects.play :chime
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # A spin of 100 ends a pass with the blank among the last instructions before its wait, where the
  # blank that ends the pass is decided (TestGBCSoundDriverPassEnd), so it covers that too.
  def test_a_wake_leaves_a_bent_row_on_its_line_beside_ten_sprites
    [0, 100, 160, 200].each do |spin|
      VBlank::IR::Backends::GBC::CheckedRun.new.run(crowded_bent_game(spin: spin), frames: 40) # raises where the two part
    end
  end

  # What the processor took while the timer's interrupt ran, over a run of +program+: how often the
  # display's and the blank's interrupt came before the timer's had masked them, how often the
  # timer's interrupt was entered inside itself, how often it left a register or the stack other
  # than it found them, and the deepest the stack was as any of them was entered.
  Taken = Data.define(:rows_before_mask, :blanks_before_mask, :nested, :changed, :deepest_stack)

  private def taken_inside_the_timer_interrupt(program, frames: 400)
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(program)
    hardware = VBlank::Console::GBCHardware
    entry, masked, out = %w[rt_timer_alarm rt_timer_alarm_masked rt_timer_alarm_return].map { |name| rom.built.code.fetch(name).address }
    rows = blanks = nested = changed = 0
    deepest = 0xFFFF
    found = nil
    before_mask = false
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gbc") do |core|
      core.record_arrivals([entry, masked, out, hardware::STAT_VECTOR, hardware::VBLANK_VECTOR])
      frames.times do
        core.run_frame
        core.take_arrivals.each do |pc, af, bc, de, hl, sp, *|
          deepest = [deepest, sp].min
          case pc
          when entry
            nested += 1 if found
            found = [af, bc, de, hl, sp]
            before_mask = true
          when masked then before_mask = false
          when out
            changed += 1 unless found == [af, bc, de, hl, sp]
            found = nil
          when hardware::STAT_VECTOR then rows += 1 if before_mask
          when hardware::VBLANK_VECTOR then blanks += 1 if before_mask
          end
        end
      end
    end
    Taken.new(rows_before_mask: rows, blanks_before_mask: blanks, nested: nested, changed: changed, deepest_stack: deepest)
  end

  # The timer's interrupt lets the display's in from its first instruction, so a row's interrupt and
  # a blank can both come before it has masked any. An interrupt that lets them in only once it has
  # masked the rest draws every picture here alike, being a little later on a row that still has
  # time to spare, so what was taken before the mask is what tells the two apart, here and below. It
  # is never entered inside itself (the mask holds the timer off before it is set again), it hands
  # back the registers and the stack as it found them, and the stack stays in its own room.
  def test_the_timer_interrupt_takes_a_row_before_it_masks_any_and_never_enters_itself
    taken = taken_inside_the_timer_interrupt(crowded_bent_game, frames: 200)

    assert_operator taken.rows_before_mask, :>, 0
    assert_equal 0, taken.nested
    assert_equal 0, taken.changed
    assert_operator taken.deepest_stack, :>, VBlank::IR::Backends::GBC::Memory::LOW_END
  end

  # A wake just before a blank, the driver's wakes drifting a thousandth of a frame a frame across
  # the blank: the blank's interrupt is taken inside the timer's, before anything is read, and the
  # game goes on as the interpreter has it.
  def test_a_blank_taken_inside_the_timer_interrupt_changes_nothing
    program = crowded_bent_game(wakes: Rational(1001, 1000))

    assert_operator taken_inside_the_timer_interrupt(program).blanks_before_mask, :>, 0
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program, frames: 120) # raises where the two part
  end

  def test_every_pass_of_a_bent_game_with_a_timer_tune_and_a_chime
    VBlank::IR::Backends::GBC::CheckedRun.new.run(chiming_bent_game, frames: 300) # raises where the two part
  end
end
