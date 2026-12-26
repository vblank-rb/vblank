# frozen_string_literal: true

require "test_helper"

# Which runtime a game gets, read with nothing assembled. A runtime nobody needs is left out, so a
# game that does not use a feature builds the same bytes.
class TestSNESRuntimeCarries < Minitest::Test
  SNES = VBlank::IR::Backends::SNES

  private def carries(&game)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval(&game)
    b.finalize_program
    SNES::Runtime::Carries.of(b.program, board: VBlank::Cartridge::SNESROM::PLAIN, screen_colors: false, sprite_colors: false,
                                         sprite_tiles: false, background_tiles: false)
  end

  def test_a_game_that_reads_one_controller_carries_no_second
    assert_equal 1, carries { game_loop { halt if held(:left) } }.controllers
  end

  def test_a_game_that_names_the_second_player_carries_the_second_controller
    assert_equal 2, carries { game_loop { halt if held(:left, player: 2) } }.controllers
  end

  # The third and fourth players are read through a Super Multitap, which only a game that names
  # one of them carries the reading of.
  def test_a_game_that_names_the_third_player_carries_the_multitap
    assert_equal 4, carries { game_loop { halt if held(:left, player: 3) } }.controllers
  end

  # A game that seats two asks how many of the two are connected.
  def test_a_game_that_counts_the_players_carries_the_count_and_the_second_controller
    counting = carries { game_loop { halt if players_connected > 1 } }

    assert counting.counts_players
    assert_equal 2, counting.controllers
    refute carries { game_loop { halt if held(:left, player: 2) } }.counts_players
  end

  def test_a_game_that_asks_about_x_carries_the_extra_buttons
    assert carries { game_loop { halt if pressed(:x) } }.extra_buttons
    refute carries { game_loop { halt if pressed(:a) } }.extra_buttons
  end

  def test_a_game_with_no_sound_carries_no_sound
    silent = carries { game_loop { nil } }

    refute silent.sound
    refute silent.songs
  end

  # What keeps the sprites is sized by how many a pass can place.
  def test_a_game_carries_places_for_the_sprites_it_can_show
    two = carries do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      sprite :one, image: :dot, at: [0, 0]
      sprite :other, image: :dot, at: [8, 0]
      game_loop {}
    end

    assert_equal 0, carries { game_loop { nil } }.sprites
    assert_equal 2, two.sprites
  end

  def test_every_fact_has_to_be_said
    assert_raises(ArgumentError) { SNES::Runtime::Carries.new(board: VBlank::Cartridge::SNESROM::PLAIN) }
  end
end
