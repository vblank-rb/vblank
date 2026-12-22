# frozen_string_literal: true

require "test_helper"
require "mixed_sound"

# A vertical blank answered after the picture has started, so the first line's mix is waiting in
# the same interrupt as the blank. The shape step the blank left for after its wake
# (GBA#splits_blank_round_wake?) still has to run before that mix.
class TestGBABlankAnsweredLate < Minitest::Test
  include MixedSound

  runs_on_the_main_ractor! # the hold stands in for a method of the lowering while it builds

  GBA = VBlank::IR::Backends::GBA
  FRAMES = 60

  # Every blank's handler waits for the picture to start before it goes on, as a blank held off
  # past the end of the gap would leave things. Switched on per thread, so every other build in the
  # process is left as it is.
  module HeldBlank
    private def emit_frame_count
      super
      return unless Thread.current[:gba_held_blank]

      top = @emit.gensym
      @emit.place_label(top)
      @emit.emit(GBA::ASM.load_immediate(GBA::TMP, VBlank::Console::Hardware::REG_VCOUNT))
      @emit.emit(GBA::ASM.load_halfword(GBA::ACC, GBA::TMP))
      @emit.emit(GBA::ASM.cmp_imm(GBA::ACC, 160))
      @emit.emit_branch(:bcond, top, cond: :ge)
    end
  end
  GBA.prepend(HeldBlank)

  # A long shaped note, so the level changes every frame and a slice mixed before its step
  # differs. +own_timers+ timers of the game's own: one leaves the driver no timer, so its clock
  # is the line match.
  private def long_note(own_timers:)
    VBlank.game("LATEBLANK", consoles: %i[gba]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(16_777_216, 280_896) # one wake a frame, on its blank
      instrument :tone, pcm: (0...4000).map { |n| ((n % 23) * 9) - 100 }, rate: 8000, note: :C4
      song(:tune) do
        tempo 150
        voice(:keys, plays: :tone, envelope: { attack: 0.6, release: 0.6 }) { |v| 4.times { v.note :C4, :quarter } }
      end
      play_song :tune
      buzz = sample :buzz, pcm: Array.new(64) { 0 }, rate: 8192
      own_timers.times { |at| timer :"clock#{at}", per_second: 10 + at }
      pass = var :pass, 0
      game_loop do
        pass += 1
        buzz.play if pass == 9
      end
    end.program
  end

  private def assert_late_blanks_mix_alike(own_timers:)
    Thread.current[:gba_held_blank] = true
    assert_mixes_agree long_note(own_timers: own_timers), frames: FRAMES
  ensure
    Thread.current[:gba_held_blank] = nil
  end

  def test_a_late_blank_steps_shapes_before_the_first_lines_mix = assert_late_blanks_mix_alike(own_timers: 0)

  def test_a_late_blank_steps_shapes_before_the_mix_of_a_line_match_clock = assert_late_blanks_mix_alike(own_timers: 1)
end
