# frozen_string_literal: true

require "test_helper"
require "digest"
require "tmpdir"
require "pack_pose_bank_color_games"

class TestPackPoseBankColors < Minitest::Test
  include PackPoseBankColorGames

  # A game showing :first as a sprite at (40, 40) and :second as one at (80, 40), and whatever the
  # block, handed the two sprites, says.
  private def two_sprites_game(folder, &more)
    test = self
    game_of(folder) do |pack|
      test.declare_poses_for(self, pack)
      first = sprite :first, at: [40, 40]
      second = sprite :second, at: [80, 40]
      instance_exec(first, second, &more) if more
    end
  end
end

class TestPackPoseBankColors < Minitest::Test
  include PackPoseBankColorGames

  def test_each_frame_is_drawn_in_the_colors_of_the_bank_its_pieces_name
    Dir.mktmpdir do |folder|
      screen = game_player.run(two_sprites_game(folder), frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the frame of bank 1, left piece")
      assert_tile_drawn_in(BANKS[1], screen, 1, 48, 40, "the frame of bank 1, right piece")
      assert_tile_drawn_in(BANKS[2], screen, 0, 80, 40, "the frame of bank 2, left piece")
      assert_tile_drawn_in(BANKS[2], screen, 1, 88, 40, "the frame of bank 2, right piece")
    end
  end

  # A frame of one bank is a picture of that bank's list, so `colors_name_of` names the list and a
  # sprite told to draw with it shows what the game sets the list to hold.
  def test_a_sprite_drawn_with_its_frames_list_follows_recolor_of_that_list
    other = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      program = two_sprites_game(folder) do |first, _second|
        colors :other, other
        first.draw_with colors_name_of(:first)
        recolor :palette_1, :other
      end
      screen = game_player.run(program, frames: 5).screen

      assert_tile_drawn_in(OTHER, screen, 0, 40, 40, "the frame of bank 1, whose list holds :other")
      assert_tile_drawn_in(BANKS[2], screen, 1, 88, 40, "the frame of bank 2, whose list was not changed")
    end
  end

  def test_a_frames_list_takes_draw_with_as_any_sprite_does
    other = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      program = two_sprites_game(folder) do |_first, second|
        colors :other, other
        second.draw_with :other
      end
      screen = game_player.run(program, frames: 5).screen

      assert_tile_drawn_in(OTHER, screen, 0, 80, 40, "the frame of bank 2, drawn with :other")
      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the frame of bank 1, as drawn")
    end
  end

  # One sprite is drawn from one list where the console's build keeps one for a whole sprite
  # (Guardrails::Checks::PosesWithDifferentColors), as the Advance's does. So a sprite whose poses
  # are frames of different banks is refused there, naming each pose's list, which the game did not
  # write down, and the way round it: a sprite for each list. No run's player plays a refused game,
  # so it is the interpreter by name, the program built for the Advance.
  def test_a_sprite_whose_poses_are_frames_of_different_banks_is_refused_naming_their_lists
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        test.declare_poses_for(self, pack)
        sprite :both, at: [40, 40], frames: %i[first second], rate: 8
      end
      program = program.copy.tap { |copy| copy.console = :gba }
      error = assert_raises(Reference::ProgramError) { Reference.new.run(program, frames: 2) }

      assert_includes error.message, "sprite :both"
      assert_includes error.message, ":first is drawn from :palette_1"
      assert_includes error.message, ":second is drawn from :palette_2"
      assert_includes error.message, "for the pictures of each list"
    end
  end

  # The way round it: a sprite for the poses of each bank, the game showing the one in use.
  def test_a_sprite_for_each_bank_shows_the_poses_of_different_banks_in_turn
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        test.declare_poses_for(self, pack)
        sprite :first, at: [40, 40]
        second = sprite :second, at: [40, 40]
        second.hide
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the pose of bank 1, the pose of bank 2 hidden")
    end
  end

  # The bank's list is the one a game made from the same bank itself, or a background from the slot.
  def test_a_bank_the_game_declared_itself_is_the_same_list
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        colors :palette_1, pack[:palette].bank(1)
        test.declare_poses_for(self, pack)
        sprite :first, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the frame of bank 1")
    end
  end

  def test_a_game_list_named_as_a_bank_with_other_colors_is_refused
    test = self
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          colors :palette_1, %i[transparent red green blue]
          test.declare_poses_for(self, pack)
        end
      end

      assert_includes error.message, ":palette_1"
    end
  end

  def test_a_frame_with_pieces_in_two_banks_is_refused_naming_the_banks
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN, colors: pack[:palette]
        end
      end

      assert_includes error.message, "image :mixed"
      assert_includes error.message, "banks 1 and 3"
      assert_includes error.message, "banks: [1, 3]"
    end
  end

  # A pose told the banks its frame uses (`banks:`) keeps each piece in its own bank's colours, as a
  # console's sprite entry names its piece's bank, and one sprite shows and moves the whole frame.
  def test_a_pose_told_its_banks_draws_each_piece_in_its_own_banks_colors
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [3, 1]
        sprite :mixed, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the piece of bank 1")
      assert_tile_drawn_in(BANKS[3], screen, 1, 48, 40, "the piece of bank 3")
    end
  end

  # A piece's bank counted from the thing's (RELATIVE_BANK_PIECE): the original's rule is the port's
  # reader, the thing's bank comes in by `with:`, and `banks:` draws each piece in the bank that
  # comes out: 4 + 0, 4 + 14 wrapped to 2, and a piece that keeps its own bank 2.
  def test_a_pose_whose_pieces_add_their_bank_to_the_things_draws_each_in_the_bank_that_comes_out
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        test.declare_relative_bank_pose_for(self, pack)
        sprite :sword, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_relative_bank_pieces_drawn(screen)
    end
  end

  # The pose's banks: must hold every bank its pieces come out in, here bank 2 left out.
  def test_a_pose_missing_a_bank_its_pieces_come_out_in_is_refused
    test = self
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          test.declare_relative_bank_pose_for(self, pack, banks: [4])
        end
      end

      assert_includes error.message, "image :sword"
      assert_includes error.message, "bank 2"
    end
  end

  def test_one_sprite_moves_a_pose_of_two_banks_whole
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
        mixed = sprite :mixed, at: [40, 40]
        mixed.move_to(96, 64)
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 96, 64, "the piece of bank 1, moved")
      assert_tile_drawn_in(BANKS[3], screen, 1, 104, 64, "the piece of bank 3, moved")
    end
  end

  # A sprite at (40, 40) of the OVERLAPPING frame as a pose of banks 1 and 3: the piece of bank 1
  # covers x 40 to 47, the piece of bank 3 behind it x 44 to 51.
  private def overlapping_game(folder, **how)
    game_of(folder, **how) do |pack|
      image :overlapping, tiles: pack[:video], frame: pack[:frames].frame(OVERLAPPING, layout: FRAME), origin: ORIGIN,
                          colors: pack[:palette], banks: [1, 3]
      sprite :overlapping, at: [40, 40]
    end
  end

  def test_the_front_piece_covers_the_piece_of_another_bank_behind_it
    Dir.mktmpdir do |folder|
      screen = game_player.run(overlapping_game(folder), frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the piece of bank 1, in front")
      8.times do |row|
        (4..7).each do |column|
          place = TILES[1].fetch((row * 8) + column)
          assert_equal BANKS[3].fetch(place), screen.pixel(44 + column, 40 + row), "the piece of bank 3 past the front one, row #{row}"
        end
      end
    end
  end

  def test_a_see_through_pixel_of_the_front_piece_shows_the_piece_of_another_bank_behind
    Dir.mktmpdir do |folder|
      screen = game_player.run(overlapping_game(folder, tiles: HALF_SEE_THROUGH), frames: 4).screen

      8.times do |row|
        front = HALF_SEE_THROUGH[0].fetch(row * 8)
        assert_equal BANKS[1].fetch(front), screen.pixel(40, 40 + row), "the front piece, row #{row}"
        4.times do |column|
          behind = HALF_SEE_THROUGH[1].fetch((row * 8) + column)
          assert_equal BANKS[3].fetch(behind), screen.pixel(44 + column, 40 + row), "the piece behind, shown through, row #{row}"
        end
      end
    end
  end

  # Turned round, each piece keeps its bank: mirrored, the piece of bank 3 is on the left; upside
  # down, its rows run the other way.
  def test_a_mirrored_and_an_upside_down_pose_of_two_banks_keep_each_pieces_bank
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
        sprite mirror(:mixed), at: [40, 40]
        sprite upside_down(:mixed), at: [40, 80]
      end
      screen = game_player.run(program, frames: 4).screen

      8.times do |row|
        8.times do |column|
          back = (row * 8) + (7 - column)
          assert_equal BANKS[3].fetch(TILES[1].fetch(back)), screen.pixel(40 + column, 40 + row), "mirrored, bank 3 on the left"
          assert_equal BANKS[1].fetch(TILES[0].fetch(back)), screen.pixel(48 + column, 40 + row), "mirrored, bank 1 on the right"
          up = ((7 - row) * 8) + column
          assert_equal BANKS[1].fetch(TILES[0].fetch(up)), screen.pixel(40 + column, 80 + row), "upside down, bank 1"
          assert_equal BANKS[3].fetch(TILES[1].fetch(up)), screen.pixel(48 + column, 80 + row), "upside down, bank 3"
        end
      end
    end
  end

  # Banks of four colours fit one list together, so a sprite told `draw_with` another list takes
  # the colour at each place of that whole list: bank 1's places are its first four, bank 3's the
  # next four.
  def test_a_pose_of_small_banks_drawn_with_another_list_swaps_each_bank_by_its_own_places
    Dir.mktmpdir do |folder|
      program = game_of(folder, tile_colors: 4, platform: :gbc) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:shifted], banks: [1, 3]
        colors :two_tone, %i[transparent red red red transparent blue blue blue]
        mixed = sprite :mixed, at: [40, 40]
        mixed.draw_with :two_tone
      end
      screen = game_player.run(program, frames: 4).screen

      assert_equal [VBlank::Graphics::Color.resolve(:red)], colors_in(screen, 40, 40) - [0], "bank 1, places 1 to 3"
      assert_equal [VBlank::Graphics::Color.resolve(:blue)], colors_in(screen, 48, 40) - [0], "bank 3, places 5 to 7"
    end
  end

  # The banks of a frame of one bank: the pose is drawn in that bank's colours.
  def test_a_pose_told_banks_whose_frame_uses_one_of_them_is_drawn_in_that_bank
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :plain, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_2, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 2]
        sprite :plain, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[2], screen, 0, 40, 40, "the left piece of bank 2")
      assert_tile_drawn_in(BANKS[2], screen, 1, 48, 40, "the right piece of bank 2")
    end
  end

  def test_a_frame_with_a_piece_of_a_bank_not_in_banks_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 2]
        end
      end

      assert_includes error.message, "image :mixed"
      assert_includes error.message, "bank 3"
    end
  end

  def test_banks_given_with_bank_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 3], bank: 1
        end
      end

      assert_includes error.message, "banks:"
      assert_includes error.message, "bank:"
    end
  end

  # One bank named is a pose of that bank's list, as `bank:` makes one, so every console draws it as
  # any pose of one list, and `colors_name_of` names the list.
  def test_a_pose_told_one_bank_is_drawn_in_that_banks_list_on_every_console
    Dir.mktmpdir do |folder|
      list = nil
      program = game_of(folder) do |pack|
        image :plain, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_2, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [2]
        sprite :plain, at: [40, 40]
        list = colors_name_of(:plain)
      end
      screen = game_player.run(program, frames: 4).screen

      assert_equal :palette_2, list
      assert_tile_drawn_in(BANKS[2], screen, 0, 40, 40, "the left piece of bank 2")
      assert_tile_drawn_in(BANKS[2], screen, 1, 48, 40, "the right piece of bank 2")
    end
  end

  def test_a_pose_told_one_bank_of_a_frame_of_two_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1]
        end
      end

      assert_includes error.message, "bank 3"
    end
  end

  # A pose keeps a byte for each pixel's place, so its banks' colours are 256 at most: sixteen banks
  # of sixteen-colour tiles.
  def test_more_banks_than_a_pose_can_hold_are_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: (0..16).to_a
        end
      end

      assert_includes error.message, "17 banks"
      assert_includes error.message, "16 banks at most"
    end
  end

  def test_draw_with_on_a_sprite_of_a_pose_of_several_banks_is_refused
    other = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          colors :other, other
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 3]
          sprite(:mixed, at: [40, 40]).draw_with :other
        end
      end

      assert_includes error.message, "several banks"
      assert_includes error.message, "bank:"
      refute_includes error.message, "colors or more"
    end
  end

  # One sprite draws all its poses from one list on the Advance, so a pose of banks 1 and 3 beside a
  # pose of bank 1 alone is refused there, naming the banks as what differs, not the `colors:` slot
  # both share. No run's player plays a refused game, so it is the interpreter by name.
  def test_a_sprite_of_poses_naming_different_banks_is_refused_naming_banks
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
        image :plain, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1]
        sprite :both, at: [40, 40], frames: %i[mixed plain], rate: 8
      end
      program = program.copy.tap { |copy| copy.console = :gba }
      error = assert_raises(Reference::ProgramError) { Reference.new.run(program, frames: 2) }

      assert_includes error.message, "different banks"
      assert_includes error.message, "the same banks:"
    end
  end

  def test_banks_past_the_slot_of_colors_are_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:two_banks], banks: [1, 3]
        end
      end

      assert_includes error.message, "banks:"
      assert_includes error.message, "0 to 1"
    end
  end

  # `bank:` makes a pose of one bank's pieces, so a frame of two banks is two poses, a sprite each.
  def test_a_frame_of_two_banks_is_two_poses_of_one_bank_each
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        frame = pack[:frames].frame(IN_TWO_BANKS, layout: FRAME)
        image :near, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:palette], bank: 1
        image :far, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:palette], bank: 3
        sprite :near, at: [40, 40]
        sprite :far, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the piece of bank 1")
      assert_tile_drawn_in(BANKS[3], screen, 1, 48, 40, "the piece of bank 3")
    end
  end

  def test_a_bank_no_piece_of_the_frame_names_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :none, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1, layout: FRAME), origin: ORIGIN,
                       colors: pack[:palette], bank: 2
        end
      end

      assert_includes error.message, "bank 2"
    end
  end

  def test_a_bank_past_the_slot_of_colors_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :first, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_2, layout: FRAME), origin: ORIGIN,
                        colors: pack[:two_banks]
        end
      end

      assert_includes error.message, "bank 2"
      assert_includes error.message, "2 banks"
    end
  end

  # A layout that names a bank still takes one list for the whole pose, the bank not read.
  def test_a_pose_given_one_list_is_drawn_in_it_whatever_bank_its_pieces_name
    test = self
    listed = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        colors :mine, listed
        test.declare_poses_for(self, pack, colors: :mine)
        sprite :second, at: [80, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(OTHER, screen, 0, 80, 40, "the frame of bank 2, given :mine")
    end
  end

  def test_bank_given_to_a_pose_of_one_list_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          colors :mine, %i[transparent red green blue]
          image :first, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1, layout: FRAME), origin: ORIGIN, colors: :mine, bank: 1
        end
      end

      assert_includes error.message, "bank:"
    end
  end

  def test_colors_name_of_a_picture_given_no_list_by_name_is_refused
    b = Builder.new
    error = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :tiled
        image :dot, width: 8, height: 8, places: [1] * 64, colors: %i[transparent red]
        colors_name_of(:dot)
      end
    end

    assert_includes error.message, "image :dot"
  end

  def test_a_layout_with_a_bank_bit_and_no_width_is_refused
    error = assert_raises(ArgumentError) { FRAME.with(bank_bits: nil) }

    assert_includes error.message, "bank_bits:"
  end

  def test_a_layout_whose_bank_ends_past_its_flags_is_refused
    error = assert_raises(ArgumentError) { FRAME.with(bank_bit: 15, bank_bits: 2) }

    assert_includes error.message, "bank_bit:"
  end

  # The bank is in the player's copy, which a build that reads its pack as the game starts does not
  # hold. Such a build draws the pose in that bank's colours all the same, and a sprite told to draw
  # with its list follows the list the file picks: PackGames::PosesInBankColors (test/pack_games.rb)
  # holds those games to this build, and PackPoseBankColorsAtStartTests
  # (test/pack_pose_bank_colors_at_start_tests.rb) plays the rest.
end
