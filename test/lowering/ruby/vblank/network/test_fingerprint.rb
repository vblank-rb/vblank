# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/wanderers").to_s)

# The fingerprint of a GAME tells two machines whether they run the same program for the same
# console, which a match must know before it plays a pass.
class TestFingerprint < Minitest::Test
  Fingerprint = VBlank::Network::Fingerprint

  # A game with verbs written in other verbs, whose lines the program keeps for its messages.
  IRIS_GAME = <<~'GAME'
    VBlank.game("IRIS", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [40, 40]
      best = save_var(:best, 0)
      game_loop do
        iris_in if pressed(:a)
        best += 1
      end
    end
  GAME
  VBlank::Testing::InRactors.share_constants(self)

  private def of(console) = Fingerprint.of(Wanderers::GAME.checked_program(err: nil, console: console), title: "WANDERERS")

  # The fingerprint of +source+, a game file written to a folder of its own.
  private def of_file(source)
    Dir.mktmpdir do |folder|
      file = File.join(folder, "iris.rb")
      File.write(file, source)
      game = Module.new.module_eval(source, file, 1)
      Fingerprint.of(game.checked_program(err: nil, console: :gba, for_computer: true), title: "IRIS")
    end
  end

  # Two players each hold the game in a folder of their own, and a comment changes nothing of it.
  def test_where_a_game_file_is_and_what_line_a_verb_is_on_are_not_part_of_the_game
    theirs = of_file(IRIS_GAME)

    assert_equal theirs.digest, of_file(IRIS_GAME).digest, "the same file in two folders"
    assert_equal theirs.digest, of_file("# A comment.\n#{IRIS_GAME}").digest, "with a comment line above"
  end

  def test_one_game_built_twice_has_one_fingerprint
    assert of(:gba).same_as?(of(:gba))
    assert_equal of(:gba).digest, of(:gba).digest
  end

  def test_the_same_game_for_another_console_is_another_fingerprint
    refute of(:gba).same_as?(of(:gbc))
    assert_equal "gbc", of(:gbc).console
  end

  def test_another_game_is_another_fingerprint
    other = VBlank.game("OTHER", consoles: %i[gba], players: 4) { game_loop { pixel 2, 2, :red } }
    theirs = Fingerprint.of(other.checked_program(err: nil, console: :gba), title: "OTHER")

    refute of(:gba).same_as?(theirs)
  end

  def test_the_title_is_for_people_and_is_not_compared
    named = Fingerprint.of(Wanderers::GAME.checked_program(err: nil, console: :gba), title: "ANOTHER NAME")

    assert of(:gba).same_as?(named)
  end

  def test_the_short_form_is_eight_digits_and_the_checksum_is_the_same_digits_as_a_number
    assert_match(/\A\h{8}\z/, of(:gba).short)
    assert_equal of(:gba).short.to_i(16), of(:gba).checksum
  end
end
