# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A pass is over at the first blank after its wait, and what the pass asked to hear is heard from
# that blank. The cartridge writes that blank's number on each request as the pass reaches its wait
# (rt_timer_publish), so the number and the blank the wait then ends on have to be the same one,
# wherever the blank falls among the instructions between the two. Where they are not, the pass ends
# a blank late and its sounds are heard a frame early, or the other way about.
#
# Each test makes many games whose pass runs a little longer than the one before, from well before
# the blank to well after it, so that the blank falls all the way along the end of the pass. The
# loop's turns that reach the blank are measured in the emulator as the test runs. Each game is held
# to the interpreter's sound and picture (GBC::CheckedRun), and each test checks that the blanks did
# fall close together all along the stretch.
class TestGBCSoundDriverPassEnd < Minitest::Test
  # One screen's frame as the emulator counts it at double speed.
  FRAME_CYCLES = 140_448
  # The stretch from rt_timer_publish on in which a blank has to be tried, and the most that two
  # tries in it may be apart: a few instructions.
  WINDOW = (0..1000)
  WIDEST_GAP = 80
  # The games aim the blank this far after the publish, and go this many turns of the loop either
  # side: each turn is a couple of hundred cycles.
  BLANK_AFTER_PUBLISHING = 500
  TURNS_EACH_SIDE = 9
  FRAMES = 24
  WAKE_CLOCKS = { thirty_wakes_in_seven_frames: Rational(30, 7), a_wake_a_frame: Rational(1), the_blank: nil }.freeze

  # +spin+ sets the pass's length in loop turns. +steps+ and +marks+ add shorter statements, so the
  # end of the pass moves by less than a turn of the loop. The chime is asked for every fourth pass,
  # which is the pass that is made long.
  private def pass_game(clock:, spin:, steps:, marks:, changes: {})
    tune = SoundMomentsGame.tune
    chime = SoundMomentsGame.chime
    console = VBlank::Console.described(:gbc)
    wakes = WAKE_CLOCKS.fetch(clock)
    rate = wakes && Rational(console.cycles_a_second, console.cycles_a_frame) * wakes
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("PASS END", consoles: %i[gbc]) do
      screen :tiled
      enable_sound
      sound_driver interrupts_per_second: rate if rate
      image(:dot, "#" => :white) { solid }
      dot = sprite :dot, at: [0, 60]
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      busy = var(:busy, 0)
      mark = var(:mark, 0)
      game_loop do
        music.play 0 if count == 1
        changes.each { |pass, to| sound_driver_clock(to) if count == pass }
        if count > 4 && count & 3 == 1
          effects.play :chime if changes.empty?
          repeat(spin) { busy += 1 }
          steps.times { busy += 1 }
          marks.times { mark = 3 }
        end
        count += 1
        dot.x = (count * 7) & 127
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # The turns of the loop that end a pass of +frames+ frames just short of its blank: guessed from
  # what two short passes measure, then put right by measuring the guess. The blanks inside a long
  # pass do work of their own, and a blank the loop runs into adds its work all at once, so the
  # guess is measured and corrected a few times.
  private def turns_to_the_blank(clock:, frames:, changes:)
    short, long = [200, 400].map { |spin| long_pass_blank(clock: clock, spin: spin, changes: changes) }
    turn = (short - long) / 200
    guess = 200 + ((short - BLANK_AFTER_PUBLISHING + ((frames - 1) * FRAME_CYCLES)) / turn)
    3.times do
      after = long_pass_blank(clock: clock, spin: guess, changes: changes)
      off = ((after - BLANK_AFTER_PUBLISHING + (FRAME_CYCLES / 2)) % FRAME_CYCLES) - (FRAME_CYCLES / 2)
      break if off.abs <= turn

      guess += off / turn
    end
    guess
  end

  # Where the blank falls after a long pass's publish: the commonest of those of a game whose loop
  # turns +spin+ times. Every fourth pass is the long one. A run holds four or five of them, one or
  # two of another length (a pass that changes the clock), so the middle one by size can be theirs.
  private def long_pass_blank(clock:, spin:, changes:)
    program = pass_game(clock: clock, spin: spin, steps: 0, marks: 0, changes: changes)
    long_ones = blanks_after_publishing(program).drop(4).each_slice(4).filter_map { |passes| passes[2] }
    long_ones.tally.max_by(&:last).first
  end

  # Where each blank fell after rt_timer_publish was entered as a pass ended, in cycles. A publish
  # made again for the blank after (rt_timer_publish_again) runs on into the same label, and is
  # left out.
  private def blanks_after_publishing(program)
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(program)
    publish, again = %w[rt_timer_publish rt_timer_publish_again].map { |name| rom.built.code.fetch(name).address }
    vector = VBlank::Console::GBCHardware::VBLANK_VECTOR
    blanks = []
    publishes = []
    publishing_again = false
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gbc") do |core|
      core.record_arrivals([publish, again, vector])
      FRAMES.times do
        core.run_frame
        core.take_arrivals.each do |pc, *, cycle|
          case pc
          when vector then blanks << cycle
          when again then publishing_again = true
          else
            publishes << cycle unless publishing_again
            publishing_again = false
          end
        end
      end
    end
    # A blank held off is taken late, so the frame's beat is read from the earliest one taken.
    beat = blanks.each_with_index.map { |cycle, frame| cycle - (frame * FRAME_CYCLES) }.min
    publishes.map { |cycle| (beat - cycle) % FRAME_CYCLES }
  end

  private def assert_every_pass_end_plays_alike(clock:, frames: 1, changes: {})
    middle = turns_to_the_blank(clock: clock, frames: frames, changes: changes)
    tried = ((middle - TURNS_EACH_SIDE)..(middle + TURNS_EACH_SIDE)).flat_map do |spin|
      8.times.flat_map do |marks|
        program = pass_game(clock: clock, spin: spin, steps: marks % 3, marks: marks, changes: changes)
        VBlank::IR::Backends::GBC::CheckedRun.new.run(program, frames: FRAMES) # raises where the two part
        blanks_after_publishing(program)
      end
    end
    near = tried.select { |after| WINDOW.cover?(after) }.sort
    gaps = [WINDOW.begin, *near, WINDOW.end].each_cons(2).map { |a, b| b - a }

    assert_operator gaps.max, :<=, WIDEST_GAP,
                    "the games' timing no longer tries the blank all along the end of a pass (#{clock}, #{frames} frames)"
  end

  def test_a_blank_anywhere_at_the_end_of_a_pass_with_thirty_wakes_in_seven_frames
    assert_every_pass_end_plays_alike(clock: :thirty_wakes_in_seven_frames)
  end

  def test_a_blank_anywhere_at_the_end_of_a_pass_with_a_wake_a_frame
    assert_every_pass_end_plays_alike(clock: :a_wake_a_frame)
  end

  def test_a_blank_anywhere_at_the_end_of_a_pass_on_the_blanks_clock
    assert_every_pass_end_plays_alike(clock: :the_blank)
  end

  def test_a_blank_at_the_end_of_a_pass_of_two_frames
    assert_every_pass_end_plays_alike(clock: :thirty_wakes_in_seven_frames, frames: 2)
    assert_every_pass_end_plays_alike(clock: :the_blank, frames: 2)
  end

  def test_a_blank_at_the_end_of_a_pass_of_three_frames
    assert_every_pass_end_plays_alike(clock: :thirty_wakes_in_seven_frames, frames: 3)
    assert_every_pass_end_plays_alike(clock: :the_blank, frames: 3)
  end

  # Bent rows are set in the blank that shows the pass. Here the sounds are stamped and then a
  # recording's samples and a long wake run over the whole of that blank, so the pass is shown on
  # the next one: its copies made where the display is drawing would leave the rows set from part
  # way down the screen.
  def test_bent_rows_are_set_whole_where_the_pass_end_runs_past_its_blank
    assert_rows_whole((0..300).step(25), wakes: :a_wake_a_frame, recording: true, sprites: false)
    assert_rows_whole((0..300).step(25), wakes: :a_wake_a_frame, recording: true)
  end

  # A row is bent as the line before it ends, so a sound asked for with everything held off makes
  # the row late where it is asked at the wrong point of a line. A wake on the blank's clock has the
  # asking go to a list, and the pass's length moves where in the line it falls.
  def test_bent_rows_are_set_in_time_beside_a_sound_asked_for_on_the_blanks_clock
    assert_rows_whole((232..320).step(8), wakes: :the_blank, recording: true)
  end

  def test_bent_rows_under_a_bar_covering_sprites_are_set_in_time_on_the_blanks_clock
    assert_rows_whole([0, 200, 450, 700], wakes: :the_blank, bar: true)
  end

  private def assert_rows_whole(spins, **shape)
    failed = spins.filter_map do |spin|
      program = bent_game(spin: spin, **shape)
      VBlank::IR::Backends::GBC::CheckedRun.new.run(program, frames: 40)
      nil
    rescue VBlank::IR::Backends::RunComparison::Disagreement => e
      "#{spin}: #{e.message}"
    end

    assert_empty failed
  end

  # Rows bent over a looping wave of columns, +sprites+ moving down them, a sound asked for every
  # other pass, and what +wakes+, +recording+ and +bar+ add to it. +spin+ moves the end of the pass
  # along the frame.
  private def bent_game(spin:, wakes:, recording: false, bar: false, sprites: true)
    chime = SoundMomentsGame.chime
    tune = SoundMomentsGame.tune
    pcm = ([80] * 16 + [-80] * 16) * 1500
    console = VBlank::Console.described(:gbc)
    a_frame = WAKE_CLOCKS.fetch(wakes)
    rate = a_frame && Rational(console.cycles_a_second, console.cycles_a_frame) * a_frame
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("BENT END", consoles: %i[gbc]) do
      screen :tiled
      image(:stripe, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      image(:other, "." => :transparent, "#" => :green) { (["...###.."] * 8).join("\n") }
      image(:dot, "#" => :blue) { solid }
      tiles :stripes, "#" => :stripe, "o" => :other
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 32 }
      covering = status_bar :bar, tiles: :stripes, map: ["#" * 20] * 2, top: 128 if bar
      dots = Array.new(sprites ? 8 : 0) { |i| sprite :"dot#{i}", at: [4 + (i * 15), 40], image: :dot }
      enable_sound
      sound_driver interrupts_per_second: rate if rate
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm if recording
      water.scroll_each_row { |row| row & 7 }
      covering.covers_sprites = true if bar
      count = var(:count, 0)
      busy = var(:busy, 0)
      height = var(:height, 40)
      game_loop do
        music.play 0 if count == 1
        hum.play if recording && count == 3
        height = (count * 5) % 100
        dots.each { |dot| dot.y = height }
        if count % 2 == 1 && count > 4
          effects.play :chime
          repeat(spin) { busy += 1 } if spin > 0
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # The same with the clock changed from the timer to the blank and back on the way, and no chime: a
  # chime asked for in a pass that changes the clock is stamped wrongly, another fault.
  def test_a_blank_at_the_end_of_a_pass_in_a_game_that_changes_clocks
    changes = { 10 => :timer, 14 => :frames, 22 => :timer }
    assert_every_pass_end_plays_alike(clock: :thirty_wakes_in_seven_frames, changes: changes)
  end
end
