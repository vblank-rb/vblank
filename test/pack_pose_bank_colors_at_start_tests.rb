# frozen_string_literal: true

require "tmpdir"
require "all/vblank/builder/test_pack_pose_bank_colors"

# A pose in the bank its frame names, its pack left out: what the games of PackPoseBankColorGames
# (test/all/vblank/builder/test_pack_pose_bank_colors.rb) do built with `pack_at_start: true` beyond
# what the registry holds alike (PackGames::PosesInBankColors, test/pack_games.rb): a frame whose
# pieces name two banks, which the build that holds the pack refuses, and one sprite facing frames of
# two banks that follows each one's list, which that build plays only on a console that follows such
# lists, and the build with the pack left out plays on every console.
#
# Only a build for a computer leaves its pack out, so these are played by the interpreter and the
# game as C, JavaScript and Ruby, and are not in test/all/ (PackAtStartTests says more).
module PackPoseBankColorsAtStartTests
  include PackPoseBankColorGames

  LEFT_OUT = VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: true)

  # What plays a game of a console a test names. The native, JavaScript and Ruby runs' classes give
  # NamedConsoleRuns, since their run's player refuses a game built for another console.
  private def named_console_run = game_player

  # The file is the player's, so a frame whose pieces name two banks does not stop the game: the
  # pose is drawn whole in the bank its front piece names, here bank 1.
  def test_a_frame_of_two_banks_is_drawn_in_its_front_pieces_bank_with_the_pack_left_out
    Dir.mktmpdir do |folder|
      # The pack file of a game naming the same frame, which the build that holds the pack takes
      # as a pose of each bank's pieces.
      _, file = game_and_file_of(folder) do |pack|
        frame = pack[:frames].frame(IN_TWO_BANKS, layout: FRAME)
        image :near, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:palette], bank: 1
        image :far, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:palette], bank: 3
      end
      program, = game_and_file_of(folder, options: LEFT_OUT) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], size: [16, 8]
        sprite :mixed, at: [40, 40]
      end
      screen = game_player.hand_file(file).run(program, frames: 4).screen

      [[0, 40], [1, 48]].each do |tile, at_x|
        TILES.fetch(tile).each_with_index do |place, at|
          assert_equal BANKS[1].fetch(place), screen.pixel(at_x + (at % 8), 40 + (at / 8)), "tile #{tile}, pixel #{at}"
        end
      end
    end
  end

  # A pose told its banks (`banks:`) keeps each piece in its own bank's colours with the pack left
  # out, and a piece of a bank it was not told, which the build that holds the pack refuses, is not
  # painted: here the frame's piece of bank 3, beside the piece of bank 1.
  def test_a_pose_told_its_banks_paints_the_pieces_of_those_banks_alone_with_the_pack_left_out
    Dir.mktmpdir do |folder|
      _, file = game_and_file_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
      end
      program, = game_and_file_of(folder, options: LEFT_OUT) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 2], size: [16, 8]
        sprite :mixed, at: [40, 40]
      end
      screen = game_player.hand_file(file).run(program, frames: 4).screen

      TILES.fetch(0).each_with_index do |place, at|
        assert_equal BANKS[1].fetch(place), screen.pixel(40 + (at % 8), 40 + (at / 8)), "the piece of bank 1, pixel #{at}"
      end
      backdrop = screen.pixel(0, 0)
      64.times { |at| assert_equal backdrop, screen.pixel(48 + (at % 8), 40 + (at / 8)), "the piece of bank 3, pixel #{at}" }
    end
  end

  # A piece's bank counted from the thing's, read by the game's reader as the pack is unpacked: the
  # record the unpacking writes holds the bank that comes out, and the pose paints each piece in it.
  def test_a_pose_whose_pieces_add_their_bank_to_the_things_paints_each_in_that_bank_with_the_pack_left_out
    test = self
    Dir.mktmpdir do |folder|
      _, file = game_and_file_of(folder) { |pack| test.declare_relative_bank_pose_for(self, pack) }
      program, = game_and_file_of(folder, options: LEFT_OUT) do |pack|
        test.declare_relative_bank_pose_for(self, pack, size: [24, 8])
        sprite :sword, at: [40, 40]
      end
      screen = game_player.hand_file(file).run(program, frames: 4).screen

      assert_relative_bank_pieces_drawn(screen)
    end
  end

  # One sprite that can face the frame of bank 1 or of bank 2, following the list of each, as the
  # Genesis's own games change a sprite's line of colours with its frame. The list of bank 2 is
  # told to hold other colours, and the sprite, facing that frame, shows them.
  def test_a_sprite_facing_frames_of_two_banks_follows_the_list_its_frame_picks_with_the_pack_left_out
    test = self
    other = OTHER.each_with_index.map { |color, at| at.zero? ? :transparent : color }
    Dir.mktmpdir do |folder|
      programs = [VBlank::Cartridge::Options.new, LEFT_OUT].map do |options|
        program, file = game_and_file_of(folder, options: options) do |pack|
          test.declare_poses_for(self, pack, size: [16, 8])
          colors :other, other
          facing = { first: :first, second: :second }
          turned = sprite :turned, at: [80, 40], facing: facing
          lists = facing.values.map { |pose| colors_name_of(pose) }.uniq.to_h { |list| [list, list] }
          turned.draw_with lists
          turned.face :second
          recolor :palette_2, :other
        end
        [program.copy.tap { |copy| copy.console = :genesis }, file]
      end
      (whole, file), (left_out, _) = programs
      wanted = named_console_run.run(whole, frames: 6).screen
      shown = named_console_run.hand_file(file).run(left_out, frames: 6).screen

      assert_equal wanted.to_a, shown.to_a
      TILES.fetch(0).each_with_index do |place, at|
        assert_equal OTHER.fetch(place), shown.pixel(80 + (at % 8), 40 + (at / 8)), "the frame of bank 2, pixel #{at}"
      end
    end
  end

  # A pool told the list its pose's frame picks follows it for every instance (Pool
  # #follow_lists_chosen_at_start), so it cannot also draw an instance with another list.
  def test_a_pool_following_its_frames_list_and_told_another_list_is_refused_with_the_pack_left_out
    test = self
    other = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      guards = nil
      walk = proc do
        guards.each do |guard|
          guard.draw_with colors_name_of(:second)
          guard.draw_with :other
        end
      end
      error = assert_raises(ArgumentError) do
        game_of(folder, options: LEFT_OUT, each_pass: walk) do |pack|
          test.declare_poses_for(self, pack, size: [16, 8])
          colors :other, other
          guards = pool :guard, x: 0, y: 0, capacity: 2, image: :second
          guards.spawn x: 40, y: 40
        end
      end

      assert_includes error.message, "pool :guard"
      assert_includes error.message, "all-in-one"
    end
  end

  # The same sprite as the Color and the Super Nintendo, whose cartridges keep a list for each pose
  # and do not follow them, so the build that holds the pack refuses it. Which bank each frame names
  # is in the player's file, and nothing in that file stops the game: with the pack left out the
  # sprite follows each pose's list, as on the Genesis.
  def test_a_sprite_facing_frames_of_two_banks_follows_each_list_as_a_console_that_keeps_a_list_a_pose
    test = self
    other = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      # The pack file is the one the build that holds the pack writes; it refuses only once it is
      # told a console that does not follow such lists.
      (_, file), (program, _) = [VBlank::Cartridge::Options.new, LEFT_OUT].map do |options|
        game_and_file_of(folder, options: options) do |pack|
          test.declare_poses_for(self, pack, size: [16, 8])
          colors :other, other
          facing = { first: :first, second: :second }
          turned = sprite :turned, at: [80, 40], facing: facing
          turned.draw_with(facing.values.map { |pose| colors_name_of(pose) }.uniq.to_h { |list| [list, list] })
          turned.face :second
          recolor :palette_2, :other
        end
      end
      %i[gbc snes].each do |console|
        shown = named_console_run.hand_file(file).run(program.copy.tap { |copy| copy.console = console }, frames: 6).screen

        TILES.fetch(0).each_with_index do |place, at|
          assert_equal OTHER.fetch(place), shown.pixel(80 + (at % 8), 40 + (at / 8)), "#{console}: the frame of bank 2, pixel #{at}"
        end
      end
    end
  end
end
