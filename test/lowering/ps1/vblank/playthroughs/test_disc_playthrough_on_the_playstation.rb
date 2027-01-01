# frozen_string_literal: true

require "test_helper"

# A PlayStation game on a disc is started by the console's BIOS, which spends seconds reading the
# disc and shows screens of its own first. A playthrough and a film count frames from the program's
# start, as they do for a program loaded straight in, so one script does the same in both.
class TestDiscPlaythroughOnThePlayStation < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Counts the frames the right button is down. +on_disc+ keeps its tables in groups, which are
  # read from a disc, as a game on a disc does only once it says so: long after the script ends.
  private def counting_game(on_disc)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval do
      rubies = table :rubies, Array.new(40) { |at| at % 7 }
      pearls = table :pearls, Array.new(40) { |at| at % 5 }
      gems = table_groups :gems, 0 => [:rubies], 1 => [:pearls] if on_disc
      held_for = 0
      total = 0
      passes = 0
      game_loop do
        gems.load passes % 2 if on_disc && passes > 1000
        total += rubies[passes % 40] + pearls[passes % 40] if passes > 1000
        held_for += 1 if held(:right)
        passes += 1
        wait_vblank
      end
    end
    b.finalize_program
    PS1.new.build(b.program, title: "COUNT")
  end

  def test_a_script_does_the_same_to_a_game_on_a_disc_as_to_its_program
    loaded = counting_game(false)
    on_disc = counting_game(true)
    assert_nil loaded.disc
    assert on_disc.disc, "the game with its tables in groups is on a disc"
    script = VBlank.playthrough "hold right" do
      wait frames: 10
      hold :right, frames: 10
      wait frames: 10
    end

    played = [loaded, on_disc].map do |rom|
      script.play(rom).game.then { |game| [game.var(:held_for), game.var(:passes)] }
    end

    assert_equal 10, played[0][0]
    assert_equal played[0], played[1]
    film = VBlank::Diagnostics::FilmCartridge.open(on_disc)
    assert_equal [[320, 240]], Array.new(5) { film.step.screen_picture.then { |seen| [seen.width, seen.height] } }.uniq
  ensure
    film&.close
  end
end
