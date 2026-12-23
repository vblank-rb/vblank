# frozen_string_literal: true

require "test_helper"
require "dsl_verbs"
require "prism"

# The golden path sees what the examples show (test_every_example_plays.rb), so a verb no example
# calls is a verb a day's testing never builds. Each verb is held to a call in one.
#
# A call is what Ruby's own parser (Prism) reads as one, on any receiver: `fade :black, 50`,
# `build.fade`, `ball_dx.write_value(1)`. A word in a comment or a string, a symbol
# (`plays: :noise`), a keyword (`after: :eighth`) and a local variable of the same name (`|part|`)
# are not calls, so none of them counts.
class TestExamplesUseEveryVerb < Minitest::Test
  include DslVerbs

  # What a game has no reason to show: tools for finding a fault.
  # `entry` is raw ARM for the Advance's processor, refused by every other console's build; a game
  # reaches for it only for what the verbs cannot say, and an example is for what they can.
  # `built_for_computer?` is a Ruby true or false read while the game is built and makes nothing
  # of its own, so an example naming it would give the golden path nothing more to build.
  # data_pack reads the player's copy of a retail original, which no example can ship; its own
  # tests make an original up. shell_screen is the first screen of a shell, a port built with its
  # data pack left out, so it needs one too.
  # colors_name_of gives the name of the list a picture is drawn from, which a game needs only
  # for a pose that takes its colours from a data pack's frame; elsewhere the game wrote the name.
  # `pulled` reads a trigger pulled part of the way, which varies only on a computer's gamepad, and
  # L2 and R2 are on no console's pad but the PlayStation's, so an example built for several
  # consoles could call it only behind a branch for one console. .claude/dsl/input.md shows it.
  # `pool` is what an Array of Structs is built as, and the examples write that Array
  # (examples/sparks.rb, dive, shmup), which builds a pool on the golden path all the same.
  # `sound_driver_clock` changes the clock a driver wakes on, at a point a port names; no example
  # has an original's driver to change. test_sound_driver_clock.rb plays it on every run.
  # `table_groups` is for a game whose tables are more than a console holds at once, and every
  # example's tables fit, so a group there would only change how its cartridge keeps them.
  # test/all/vblank/builder/test_table_groups.rb plays it on every run.
  # `hold_frame` makes a pass take one more frame, which a port uses to be as late as the original was on a
  # pass; an example has no original to be late against. test/all/vblank/builder/test_hold_frame.rb plays it
  # on every run.
  # `adlib_song` and `adlib_effect` play a log of an AdLib card's register writes, which only a game ported from a DOS
  # original has; an example would need a log of its own to ship. test/all/vblank/dsl/test_adlib_log.rb plays them on every run.
  # `seed` starts the game's random numbers, which the examples do as plain Ruby with `Random.new(seed)` (sparks, pacman,
  # shmup, wanderers), and that builds the same. test/all/vblank/builder/test_random.rb plays the verb on every run.
  # `var` is no longer written in an example: they keep their numbers as plain Ruby, and the verb
  # is on its way out of game code.
  # `hide_sprites` is for the one frame where some sprites are not where they will be yet, and no
  # example has such a frame: the tower fades between its floors, and the other games keep their
  # sprites in place or in a scene of their own. test/all/vblank/builder/test_hide_sprites.rb plays
  # it on every run.
  # `legacy_sound` keeps a game's sound as it was before the sound timer, and is going away, so no
  # example asks for it. test/all/vblank/builder/test_legacy_sound.rb builds with it on every run.
  NOT_FOR_AN_EXAMPLE = %i[debug_halt dump_func entry data_pack shell_screen colors_name_of built_for_computer?
                          pulled sound_driver_clock table_groups hold_frame adlib_song adlib_effect seed
                          var hide_sprites legacy_sound].freeze

  def test_every_verb_is_called_in_an_example
    called = Dir[VBlank.root.join("examples/**/*.rb").to_s].each_with_object(Set.new) do |path, names|
      names.merge(called_names(File.read(path)))
    end
    missing = (published_verbs - NOT_FOR_AN_EXAMPLE).reject { |verb| called.include?(verb) }

    assert_empty missing, "No example calls these verbs, so the golden path never builds them. " \
                          "Call each in an example, or say why not in NOT_FOR_AN_EXAMPLE."
  end

  def test_what_is_left_out_is_still_a_verb
    assert_empty NOT_FOR_AN_EXAMPLE - dsl_verbs
  end

  def test_a_call_counts_on_any_receiver
    assert_includes called_names("fade :black, 50"), :fade
    assert_includes called_names("build.fade :black, 50"), :fade
    assert_includes called_names("ball_dx.write_value(1)"), :write_value
    assert_includes called_names("if lives <= 0\n  start_over :play\nend"), :start_over
  end

  def test_a_word_that_is_not_a_call_does_not_count
    source = <<~RUBY
      # tint the screen, then fade it
      draw_text "fade", 0, 0, :white
      voice :drums, plays: :noise
      v.vibrato after: :eighth
      parts.map { |part| part * 2 }
    RUBY
    names = called_names(source)

    %i[tint fade noise after part].each { |word| refute_includes names, word }
  end

  # Every method name the Ruby +source+ calls.
  private def called_names(source)
    names = Set.new
    pending = [Prism.parse(source).value]
    while (node = pending.pop)
      names << node.name if node.is_a?(Prism::CallNode)
      pending.concat(node.compact_child_nodes)
    end
    names
  end
end
