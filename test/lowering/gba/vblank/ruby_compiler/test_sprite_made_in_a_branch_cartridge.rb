# frozen_string_literal: true

require "test_helper"
require "stringio"

# A sprite whose line is in a branch the game plays is not on the Advance's screen before that line
# runs, and never where the line does not run, as on the interpreter.
class TestSpriteMadeInABranchCartridge < Minitest::Test
  %i[bitmap tiled].each do |kind|
    define_method("test_a_#{kind}_sprite_waits_for_its_line_on_the_cartridge") do
      assert_equal [false] * 8, reds_over_passes(kind, 99)
      shown = reds_over_passes(kind, 4)

      assert_equal [false] * 4, shown.first(4)
      assert shown.last, "the sprite shows once its line has run"
    end
  end

  %i[bitmap tiled].each do |kind|
    define_method("test_a_#{kind}_sprite_made_in_setup_is_not_hidden_by_a_branch_handing_it_on") do
      # The first frame is blank for any sprite: the framework draws a sprite a frame late.
      assert_equal [false] + ([true] * 7), handed_on_reds(kind, hidden: false)
      assert_equal [false] * 8, handed_on_reds(kind, hidden: true)
    end
  end

  # As reds_over_passes, for a sprite made in setup that a branch hands to a name on pass 4.
  private def handed_on_reds(kind, hidden:)
    rom = VBlank.build("SPRH#{kind.to_s[0].upcase}#{hidden ? 1 : 0}", console: :gba, plain_ruby: :compiled,
                                                                       out: StringIO.new, err: StringIO.new) do
      screen kind
      image(:hero, "#" => :red) { (["#" * 8] * 8).join("\n") }
      other = sprite :hero, at: [16, 16]
      other.hide if hidden
      hero = nil
      m = 0
      func :play do
        hero = other if m == 4
      end
      game_loop { m += 1; call :play }
    end
    emulator = VBlank::Diagnostics::Verifier.new(rom, frames: 1)
    seen = [emulator.red?(19, 19)]
    7.times do
      emulator.step
      seen << emulator.red?(19, 19)
    end
    seen
  end

  # Whether pixel (19, 19), inside the sprite, is red after each of eight frames.
  private def reds_over_passes(kind, making_pass)
    rom = VBlank.build("SPRB#{kind.to_s[0].upcase}#{making_pass}", console: :gba, plain_ruby: :compiled,
                                                                    out: StringIO.new, err: StringIO.new) do
      screen kind
      image(:hero, "#" => :red) { (["#" * 8] * 8).join("\n") }
      hero = nil
      m = 0
      func :play do
        hero = sprite :hero, at: [16, 16] if m == making_pass
      end
      game_loop { m += 1; call :play }
    end
    emulator = VBlank::Diagnostics::Verifier.new(rom, frames: 1)
    seen = [emulator.red?(19, 19)]
    7.times do
      emulator.step
      seen << emulator.red?(19, 19)
    end
    seen
  end
end
