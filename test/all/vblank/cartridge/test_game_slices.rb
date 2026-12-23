# frozen_string_literal: true

require "test_helper"

# A slice is a name for a smaller build of a game: `slices: { hero_room: { features: %i[hero],
# settings: { room: 2 }, starts: { hero_x: 40 } } }` where the game is named, and
# `game.slice(:hero_room)` is the game built as
# `with_features(:hero).with_settings(room: 2).starting_with(hero_x: 40)` builds it.
# These hold that, and the friendly errors a slice that cannot be built gives.
class TestGameSlices < Minitest::Test
  SLICES = {
    hero_room: { features: %i[hero], settings: { room: 2 }, starts: { hero_x: 40 } },
    bat_only: { features: %i[bat] },
    far_room: { settings: { room: 5 } },
    hero_late: { features: %i[hero], starts: { hero_x: 90 } },
    room_three: { settings: { room: 3 } },
    far_room_too: { features: %i[bat], settings: { room: 5 } },
    hero_same_start: { features: %i[hero], starts: { hero_x: 40 } }
  }.freeze

  # A game whose hero, bat and room can each be left out or chosen, played for a few passes.
  def self.game(slices: SLICES)
    VBlank.game("SLICES", consoles: %i[gba gbc snes genesis ps1 dos], features: { hero: %i[lamp], lamp: [], bat: [] },
                          slices: slices) do
      screen :bitmap
      room = setting(:room, 1)
      hero_x = 20 if feature?(:hero)
      lamp = 7 if feature?(:lamp)
      bat_x = 0 if feature?(:bat)
      game_loop do
        room += 1 if pressed(:a) # writes, so that the tests can read both by name
        lamp += 1 if feature?(:lamp) && pressed(:a)
        hero_x += 1 if feature?(:hero)
        bat_x += 2 if feature?(:bat)
      end
    end
  end

  private def game(**) = self.class.game(**)

  private def source_of(handle) = VBlank::IR::Dump.source(handle.program(console: game_console))

  private def played(handle, frames = 2) = game_player.run(handle.program(console: game_console), frames: frames)

  def test_a_slice_builds_the_program_of_the_chain_it_names
    chain = game.with_features(:hero).with_settings(room: 2).starting_with(hero_x: 40)

    assert_equal source_of(chain), source_of(game.slice(:hero_room))
  end

  def test_a_slice_plays_what_its_chain_plays
    player = played(game.slice(:hero_room))

    assert_equal 2, player[:room]
    assert_equal 42, player[:hero_x]
    assert_equal 7, player[:lamp], "the hero brings his lamp"
  end

  def test_a_slice_with_features_leaves_out_the_other_parts
    player = played(game.slice(:bat_only))

    assert_equal 4, player[:bat_x]
    assert_raises(StandardError) { player[:hero_x] }
  end

  def test_a_slice_with_only_settings_keeps_every_feature
    player = played(game.slice(:far_room))

    assert_equal 5, player[:room]
    assert_equal 22, player[:hero_x]
    assert_equal 4, player[:bat_x]
  end

  def test_slices_together_join_features_and_merge_settings_and_starts
    chain = game.with_features(:hero, :bat).with_settings(room: 2).starting_with(hero_x: 40)

    assert_equal source_of(chain), source_of(game.slice(:hero_room, :bat_only))
  end

  def test_a_slice_with_no_features_takes_no_position_on_them
    chain = game.with_features(:bat).with_settings(room: 5)

    assert_equal source_of(chain), source_of(game.slice(:far_room, :bat_only))
  end

  def test_a_setting_two_slices_give_with_one_value_is_given_once
    chain = game.with_features(:bat).with_settings(room: 5)

    assert_equal source_of(chain), source_of(game.slice(:far_room, :far_room_too))
  end

  def test_a_start_two_slices_give_with_one_value_is_given_once
    chain = game.with_features(:hero).with_settings(room: 2).starting_with(hero_x: 40)

    assert_equal source_of(chain), source_of(game.slice(:hero_room, :hero_same_start))
  end

  def test_a_setting_the_handle_has_with_the_slice_s_value_is_given_once
    assert_equal source_of(game.with_settings(room: 5)), source_of(game.with_settings(room: 5).slice(:far_room))
  end

  def test_a_slice_given_twice_is_the_slice_once
    assert_equal source_of(game.slice(:hero_room)), source_of(game.slice(:hero_room, :hero_room))
  end

  def test_slices_that_give_one_setting_two_values_are_refused
    error = assert_raises(ArgumentError) { game.slice(:far_room, :room_three) }

    assert_match(/far_room/, error.message)
    assert_match(/room_three/, error.message)
    assert_match(/:room/, error.message)
  end

  def test_slices_that_start_one_variable_two_ways_are_refused
    error = assert_raises(ArgumentError) { game.slice(:hero_room, :hero_late) }

    assert_match(/:hero_x/, error.message)
  end

  def test_a_slice_taken_from_a_slice_joins_with_it
    chain = game.with_features(:hero, :bat).with_settings(room: 2).starting_with(hero_x: 40)

    assert_equal source_of(chain), source_of(game.slice(:hero_room).slice(:bat_only))
  end

  def test_a_slice_the_game_does_not_declare_is_refused_naming_the_ones_it_does
    error = assert_raises(ArgumentError) { game.slice(:dungeon) }

    assert_match(/:dungeon/, error.message)
    assert_match(/hero_room/, error.message)
  end

  def test_a_game_with_no_slices_says_so
    error = assert_raises(ArgumentError) { game(slices: {}).slice(:hero_room) }

    assert_match(/declares no slices/, error.message)
  end

  def test_a_slice_asked_for_nothing_is_the_whole_game
    assert_equal source_of(game), source_of(game.slice)
  end

  def test_a_slice_is_checked_when_the_game_is_declared
    assert_raises(ArgumentError) { game(slices: { oops: { features: %i[dragon] } }) }
    assert_raises(ArgumentError) { game(slices: { oops: { sound: false } }) }
    assert_raises(ArgumentError) { game(slices: { oops: :hero }) }
    assert_raises(ArgumentError) { game(slices: { oops: { settings: [1] } }) }
    assert_raises(ArgumentError) { game(slices: [:oops]) }
  end

  def test_the_unknown_feature_is_named
    error = assert_raises(ArgumentError) { game(slices: { oops: { features: %i[dragon] } }) }

    assert_match(/:oops/, error.message)
    assert_match(/:dragon/, error.message)
  end

  def test_the_unknown_key_is_named_with_the_three_that_work
    error = assert_raises(ArgumentError) { game(slices: { oops: { sound: false } }) }

    assert_match(/:sound/, error.message)
    assert_match(/features:/, error.message)
    assert_match(/settings:/, error.message)
    assert_match(/starts:/, error.message)
  end

  def test_the_name_silent_is_VBlanks_own
    error = assert_raises(ArgumentError) { game(slices: { silent: { settings: { room: 1 } } }) }

    assert_match(/silent/, error.message)
  end

  def test_a_slice_that_a_handle_already_cut_cannot_clash_with
    error = assert_raises(ArgumentError) { game.with_settings(room: 9).slice(:far_room) }

    assert_match(/:room/, error.message)
    assert_match(/far_room/, error.message)
    assert_match(/with_settings/, error.message)
  end

  def test_a_handle_cut_by_hand_is_a_cut_and_the_game_as_declared_is_not
    refute_predicate game, :cut?
    assert_predicate game.with_features(:hero), :cut?
    assert_predicate game.with_settings(room: 2), :cut?
    assert_predicate game.starting_with(hero_x: 3), :cut?
    assert_predicate game.slice(:hero_room), :cut?
  end

  def test_handles_that_cut_the_same_build_the_same_game
    assert game.builds_as?(game)
    assert game.builds_as?(game.with_features(:hero, :bat)), "every feature named is every feature"
    assert game.slice(:hero_room).builds_as?(game.with_features(:hero).with_settings(room: 2).starting_with(hero_x: 40))
    refute game.builds_as?(game.with_features(:bat))
    refute game.builds_as?(game.with_settings(room: 2))
    refute game.builds_as?(game.starting_with(hero_x: 3))
    refute game.builds_as?(game.slice(:silent))
  end

  def test_a_handle_is_the_whole_game_only_where_it_is_marked
    refute_predicate game, :marked_whole?
    assert_predicate game.as_whole_game, :marked_whole?
    refute_predicate game.as_whole_game.slice(:bat_only), :marked_whole?, "a build made from it is not the whole game"
    assert game.as_whole_game.builds_as?(game)
  end

  def test_the_declared_slices_are_listed_in_the_order_written
    assert_equal SLICES.keys, game.slices.keys
    assert_equal %i[hero], game.slices.fetch(:hero_room).features
    assert_equal({ room: 2 }, game.slices.fetch(:hero_room).settings)
  end
end
