# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# What a DOS program sounds, read back from DOSBox by the one reader's probe
# (Diagnostics::DOSProbe), so a film of a DOS game carries its sound.
class TestDOSProbeSound < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  private def beeping
    VBlank.game("DOSBEEP", consoles: %i[dos]) do
      screen :bitmap
      enable_sound
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep 440, volume: 15, decay: :none if pass == 3
      end
    end.program(console: :dos)
  end

  private def loudness_of(frame_samples) = frame_samples.unpack("s<*").map(&:abs).max.to_i

  def test_each_frame_played_gives_its_samples_and_a_beep_is_heard_in_them
    exe = DOS.new.build(beeping)
    Dir.mktmpdir("dos-probe-sound") do |dir|
      path = File.join(dir, "GAME.EXE")
      exe.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path)
      probe.step(30)
      frames = probe.audio_by_frame

      assert_equal 30, frames.size
      assert_operator frames.map(&:bytesize).min, :>, 0, "every frame has samples, two bytes each, left and right"
      assert_equal 0, frames.first.bytesize % 4
      assert_operator frames.map { |samples| loudness_of(samples) }.max, :>, 1000, "the beep is in them"
      assert_operator loudness_of(frames.first), :<, 50, "and nothing sounds before it is struck"
    ensure
      probe&.close
    end
  end
end
