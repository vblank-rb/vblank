# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "tmpdir"

# A handful of the examples built twice, as today's front end reads them and as the compiler does, and played side by side in
# the emulator over one tape: the picture on every frame, and what comes out of the speakers. A pass or two cheaper or
# dearer in the compiler's build never shows here, since a frame's picture only differs where a pass ends on another frame;
# what does is a wrong answer, which shows as a picture or a sound that is not the old build's.
#
# The two cartridges are built in a child process each, since a game's files are read one way or the other as they are loaded
# (VBlank.require_game_file) and one process loads them once. The examples are the ones with sound, the one that grew most on
# the compiler, and a tiled one; the others are compared by hand when the compiler changes (`vblank compare`). Breakout is
# not here: its setup ends a frame sooner on the compiler, so its first frames and its title's drop differ for twenty
# frames, and it plays the same from frame 30 on.
#
# The sound is held to a share of the level and a frame at either end, not to a sample: the two builds do not write the
# sound registers on the same cycle of a frame, so the loudest sample of a frame is a few per cent apart where the sound is
# the same.
class TestExamplesComparedInTheEmulator < Minitest::Test
  RUBY = RbConfig.ruby.freeze
  VBLANK_COMMAND = VBlank.root.join("bin/vblank").to_s.freeze

  # About five hundred frames of every button, a few at a time, so a title, a start and some play are all seen.
  TAPE = <<~TAPE
    vblank tape 1
    recorded on: EXAMPLE 0x00000000
    starts from: power-on

    20 -
    3 start
    10 -
    3 a
    10 -
    30 right
    10 down
    20 right a
    10 -
    20 up
    20 left
    5 b
    20 down
    10 start
    10 -
    3 a
    30 right
    20 -
    20 left up
    20 down right
    3 a
    10 -
    20 up
    3 start
    30 -
    20 right
    20 down
    20 left
    20 up
    3 a
    3 b
    30 right a
    30 -
  TAPE

  FRONT_ENDS = %w[rewritten compiled].freeze
  EXAMPLES = %w[pong snake chip_band pacman].freeze

  EXAMPLES.each do |example|
    define_method(:"test_#{example}_plays_the_same_built_by_the_compiler") do
      Dir.mktmpdir("examples-compared") do |folder|
        old, built = FRONT_ENDS.map { |front_end| build_as(example, front_end, folder) }
        tape = VBlank::Playthroughs::Tape.parse(TAPE)
        drift = tape.compare(VBlank::Diagnostics::CartridgeFile.new(old), VBlank::Diagnostics::CartridgeFile.new(built)).drift
        assert_nil drift, "#{example}'s picture differs from frame #{drift&.frame}"

        heard = VBlank::Playthroughs::HeardComparison.play(tape, old, built, heard_above: 0, first_heard_frames_apart: 1,
                                                                             level_share_apart: 0.05, ending_frames_apart: 1)
        assert heard.alike?, "#{example}'s sound differs: #{heard.differences.map(&:what).join(', ')}"
      end
    end
  end

  # The cartridge of +example+ for the Advance, built in a Ruby of its own with +front_end+ reading the game.
  private def build_as(example, front_end, folder)
    path = File.join(folder, "#{example}_#{front_end}.gba")
    out, status = Open3.capture2e({ "VBLANK_PLAIN_RUBY" => front_end }, RUBY, VBLANK_COMMAND, "build",
                                  VBlank.root.join("examples", "#{example}.rb").to_s, "--console", "gba", "-o", path)
    assert status.success?, "#{example} did not build with #{front_end}: #{out.lines.last(5).join}"
    path
  end
end
