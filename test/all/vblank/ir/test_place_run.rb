# frozen_string_literal: true

require "test_helper"

class TestPlaceRun < Minitest::Test
  BACKENDS = VBlank.root.join("lib/vblank/ir/backends")

  # A lowering that names a routine of the run draws that part its own way, so it is in
  # IR::PlaceRun::OWN_WAYS with why; and nothing is listed that no lowering names.
  def test_every_routine_of_a_run_a_lowering_draws_its_own_way_is_listed_with_its_reason
    lowerings = { "GBA" => "gba", "GBC" => "gbc", "SNES" => "snes", "Genesis" => "genesis", "PS1" => "ps1",
                  "Computer" => "computer", "JS" => "js", "Native" => "native", "Ruby" => "ruby", "DOS" => "dos" }
    routines = %i[order draw_thing keep_thing send_faces]

    lowerings.each do |name, folder|
      source = BACKENDS.glob("#{folder}{.rb,/**/*.rb}").map(&:read).join
      own = routines.select { |routine| source.include?("PlaceRun.#{routine}_routine ==") || source.include?("== PlaceRun.#{routine}_routine") }
      listed = routines.select { |routine| VBlank::IR::PlaceRun::OWN_WAYS.fetch(routine, {}).key?(name) }

      assert_equal listed, own, "#{name}'s own ways of a run, against IR::PlaceRun::OWN_WAYS"
    end
    VBlank::IR::PlaceRun::OWN_WAYS.each_value { |by| by.each_value { |why| refute_empty why } }
  end
end
