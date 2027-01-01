# frozen_string_literal: true

require "test_helper"

# What the checked run reads of a pass when a frame ends at an awkward moment in it
# (DOS::HeadlessRun). The reader looks once a frame, so a pass's last work, or its wait for the
# retrace, can be under way as it looks. The games of the first tests give their passes a little
# more work each time, across the length of a frame, so that some pass ends at each such moment
# whatever the speed of the runtime.
class TestDOSPassReading < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # The work of a pass, in turns of an empty loop: +base+ and +step+ more for each pass of forty,
  # from well under a frame to well over one.
  SWEEP_BASE = 12_000
  SWEEP_STEP = 400
  SWEEP_FRAMES = 90

  # A checked run whose cartridge is built from another program than the one it is run with.
  class BuiltFromAnother < DOS::CheckedRun
    def initialize(other)
      super()
      @other = other
    end

    private

    def build(program)
      super(@other)
      @built_for = program
      @rom
    end
  end

  # The music's step is made after the program is marked as waiting, and logs its notes as it goes.
  def test_the_sounds_of_a_pass_are_all_counted_when_a_frame_ends_part_way_through_the_music_step
    program = sound_program
    songs = {}
    run = DOS::CheckedRun.new
    run.each_vblank { |frame| songs[frame] = run.music_playing }
    run.run(program, frames: SWEEP_FRAMES)

    assert_equal songs_by_frame(program, run, SWEEP_FRAMES), songs
  end

  # The same game with one beep left out of the cartridge.
  def test_a_cartridge_that_really_logs_one_sound_too_few_still_fails
    left_out = BuiltFromAnother.new(sound_program(beep_on: 900))

    error = assert_raises(DOS::CheckedRun::Disagreement) { left_out.run(sound_program, frames: SWEEP_FRAMES) }

    assert_match(/the sound log holds \d+ entries in the cartridge and \d+ in Reference/, error.message)
  end

  # Amounts of work for a pass, each as the screen's variant, the turns of the first pass and the
  # turns each pass of forty adds: in 16-bit code and in 32-bit.
  WORK_SWEEPS = [
    [{ dos: :sixteen_bit }, 12_000, 400],
    [{ dos: :sixteen_bit }, 14_000, 200],
    [{}, SWEEP_BASE, 1_200]
  ].freeze

  # A pass found while its music step still runs has not had its retrace, so the keys down then are
  # the ones that retrace gives the next pass.
  def test_each_pass_gets_its_own_buttons_when_passes_are_found_during_the_music_step
    WORK_SWEEPS.each do |variants, base, step|
      run = DOS::CheckedRun.new.input_each_pass(every_other_pass(SWEEP_FRAMES))
      run.run(sound_program(variants: variants, base: base, step: step), frames: SWEEP_FRAMES)

      assert_nil run.pass_with_other_buttons(SWEEP_FRAMES + 1), "#{variants} #{base} #{step}"
    end
  end

  # A run that never sees one pass's picture go to the card.
  class PictureNeverSent < DOS::CheckedRun
    LOST_PASS = 20

    private

    def read_arrivals
      super
      @card_palettes.delete(LOST_PASS)
    end
  end

  def test_a_pass_whose_picture_never_went_to_the_card_is_said_so
    run = PictureNeverSent.new

    error = assert_raises(DOS::CheckedRun::CardNotSent) { run.run(scrolling_program, frames: 30) }

    assert_match(/pass #{PictureNeverSent::LOST_PASS}/, error.message)
  end

  # Where a pass ends a scrolling picture's last work can run past a frame's end, and its retrace be
  # gone by when the reader finds it: the buttons the program holds by then are the next pass's.
  def test_a_pass_found_after_its_retrace_is_held_to_its_own_buttons
    presses = every_other_pass(SWEEP_FRAMES + 30)
    run = DOS::CheckedRun.new.input_each_pass(presses)
    run.run(scrolling_program, frames: SWEEP_FRAMES + 30)

    assert_nil run.pass_with_other_buttons(SWEEP_FRAMES + 31)
  end

  # A run that gives one pass the buttons of the pass before it: a press a pass late.
  class OnePassLate < DOS::CheckedRun
    LATE_PASS = 30

    private

    def give_buttons_by_pass
      pass = pass_to_give
      set_buttons(buttons_of_pass(pass == LATE_PASS ? pass - 1 : pass))
    end
  end

  def test_a_button_that_really_comes_a_pass_late_is_still_found
    run = OnePassLate.new.input_each_pass(every_other_pass(SWEEP_FRAMES))
    error = assert_raises(DOS::CheckedRun::Disagreement) { run.run(scrolling_program, frames: SWEEP_FRAMES) }

    assert_match(/ups: cartridge has/, error.message)
    assert_equal OnePassLate::LATE_PASS, run.pass_with_other_buttons(SWEEP_FRAMES + 1)&.first
  end

  # Once a pass has been read after its retrace, each short pass after it is let go just before the
  # next one, and shows its picture before the reader looks again: its keys must still reach it, and
  # its picture keep its own colours.
  def test_short_passes_read_after_their_retraces_get_their_own_buttons_and_colours
    run = DOS::CheckedRun.new.input_each_pass(every_other_pass(40))
    run.run(tinted_program, frames: 40)

    assert_nil run.pass_with_other_buttons(41)
  end

  def test_short_passes_read_after_their_retraces_keep_their_colours_with_no_buttons
    DOS::CheckedRun.new.run(tinted_program, frames: 40)
  end

  # The same game with each tint a pass late in the cartridge.
  def test_a_cartridge_that_really_tints_a_pass_late_still_fails
    late = BuiltFromAnother.new(tinted_program(tint_behind: 1))

    error = assert_raises(DOS::CheckedRun::Disagreement) { late.run(tinted_program, frames: 40) }

    assert_match(/the picture differs/, error.message)
  end

  private

  def program_of(**options, &game) = VBlank.game("DOSGAME", consoles: %i[dos], **options, &game).program(console: :dos)

  def every_other_pass(count) = Array.new(count) { |i| i.odd? ? [:up] : [] }

  # The song on at each pass's end, as the interpreter has it when its passes take the frames
  # +run+'s did.
  def songs_by_frame(program, run, frames)
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.frames_each_pass { |pass| run.frames_took(pass) }
    interpreter.frames_setting_up(run.setting_up_counted)
    songs = {}
    interpreter.each_vblank { |frame| songs[frame] = interpreter.music_playing }.run(program, frames: frames)
    songs
  end

  # A song changed every pass, so that every pass's step is a long one, and a beep on one pass.
  def sound_program(beep_on: 20, variants: {}, base: SWEEP_BASE, step: SWEEP_STEP)
    program_of(variants: variants) do
      screen :bitmap
      song :first do
        tempo 300
        voice(:lead) { |v| 8.times { v.note :C5, :sixteenth } }
        voice(:bass) { |v| 8.times { v.note :C3, :sixteenth } }
      end
      song :second do
        tempo 300
        voice(:lead) { |v| 8.times { v.note :E5, :sixteenth } }
        voice(:bass) { |v| 8.times { v.note :G3, :sixteenth } }
      end
      pass = 0
      work = 0
      x = 0
      ups = 0
      game_loop do
        pass += 1
        ups += 1 if held(:up)
        if (pass & 1) == 1 then play_song :first else play_song :second end
        beep :blip if pass == beep_on
        work = base + ((pass % 40) * step)
        repeat(work) { x += 1 }
      end
    end
  end

  # A view that moves every pass, which the program makes ready as the pass ends.
  def scrolling_program
    base = SWEEP_BASE
    program_of do
      screen :bitmap
      clear_screen :blue
      fill_rect 20, 20, 100, 100, :green
      pass = 0
      work = 0
      x = 0
      ups = 0
      across = 0
      game_loop do
        pass += 1
        ups += 1 if held(:up)
        across = (across + 3) % 64
        camera across, 0
        work = base + ((pass % 40) * 300)
        repeat(work) { x += 1 }
      end
    end
  end

  # Two backgrounds and two sprites under a tint that changes every pass, in 16-bit colour, the
  # view moving every other pass. A pass that moves the view is long and one that does not is short:
  # short enough that, once a pass is read late, the next shows its picture before the reader looks.
  def tinted_program(tint_behind: 0)
    program_of(variants: { dos: :sixteen_bit }) do
      screen :tiled, backdrop: :blue
      image(:bricks, "#" => :red, "." => :green) { (["####...."] * 8).join("\n") }
      image(:rails, "#" => :orange, "." => :transparent) { (["##......"] * 8).join("\n") }
      image(:ship, "#" => :white, "." => :yellow, "x" => :transparent) { (["xx######........"] * 16).join("\n") }
      tiles :far, "#" => :bricks
      tiles :near, "o" => :rails
      background :sky, tiles: :far, map: ["#" * 64] * 32
      background :ground, tiles: :near, map: ["o  o" * 16] * 32
      sprite :ship, at: [100, 100]
      sprite :ship, at: [40, 40]
      pass = 0
      ups = 0
      game_loop do
        pass += 1
        ups += 1 if held(:up)
        tint :red, ((pass - tint_behind) * 7) % 100
        camera((pass / 2) % 20, 0)
      end
    end
  end
end
