# frozen_string_literal: true

require "test_helper"

class TestPlaceDrawing < Minitest::Test
  BACKENDS = VBlank.root.join("lib/vblank/ir/backends")

  # A lowering that names a routine of a turned shape's sums works it its own way, so it is in
  # IR::PlaceDrawing::OWN_WAYS with why; and nothing is listed that no lowering names.
  def test_every_sum_of_a_turned_shape_a_lowering_works_its_own_way_is_listed_with_its_reason
    lowerings = { "GBA" => "gba", "GBC" => "gbc", "SNES" => "snes", "Genesis" => "genesis", "PS1" => "ps1",
                  "Computer" => "computer", "JS" => "js", "Native" => "native", "Ruby" => "ruby", "DOS" => "dos" }
    sums = %i[stance light_sides]

    lowerings.each do |name, folder|
      source = BACKENDS.glob("#{folder}{.rb,/**/*.rb}").map(&:read).join
      own = sums.select { |sum| source.include?("PlaceDrawing.#{sum}_routine_of(") }
      listed = sums.select { |sum| VBlank::IR::PlaceDrawing::OWN_WAYS.fetch(sum, {}).key?(name) }

      assert_equal listed, own, "#{name}'s own ways of a turned shape, against IR::PlaceDrawing::OWN_WAYS"
    end
    VBlank::IR::PlaceDrawing::OWN_WAYS.each_value { |by| by.each_value { |why| refute_empty why } }
  end
end
