# frozen_string_literal: true

module VBlank
  module Testing
    # A test's game block is built on the plain Ruby compiler as a game's is, so a test can write
    # what it means in normal Ruby. A test starts its game on a Builder by hand, with
    # `instance_eval`, and a helper runs the rest a test hands it with `instance_exec`, so those two
    # are the places every such block passes. The library's own blocks, and blocks the compiler
    # made already, run as they are.
    #
    # Only the blocks of the test folders named in DIRECTORIES are built here. The others are still
    # rewritten (RewrittenBlocks), and each folder moves over once its tests pass on the compiler.
    module CompiledBlocks
      # The test folders and test files, from the repository's root, whose blocks are built on the
      # compiler. A folder entry names the folder itself, not the folders inside it.
      DIRECTORIES = %w[
        test/all
        test/all/tools
        test/all/vblank/builder/test_pack_cells_in_front.rb
        test/all/vblank/builder/test_pack_backgrounds.rb
        test/pack_background_tests.rb
        test/all/vblank/builder/test_big_maps.rb
        test/all/vblank/builder/test_scene_sprite.rb
        test/all/vblank/builder/test_sprite.rb
        test/pack_pose_read_by_the_game_games.rb
        test/all/vblank/builder/test_equal_recordings.rb
        test/all/vblank/builder/test_sprite_mirror.rb
        test/all/vblank/builder/test_pack_background_areas.rb
        test/all/vblank/builder/test_pack_poses_read_by_the_game.rb
        test/all/vblank/builder/test_colors_in_use.rb
        test/all/vblank/builder/test_facing_sheet.rb
        test/all/vblank/builder/test_scaled_and_scrolling_backgrounds.rb
        test/all/vblank/builder/test_draw_in_order.rb
        test/all/vblank/builder/test_repeat.rb
        test/all/vblank/builder/test_timer.rb
        test/all/vblank/builder/test_sprite_animation.rb
        test/all/vblank/builder/test_computer_controls.rb
        test/all/vblank/builder/test_hide_sprites.rb
        test/all/vblank/builder/test_computed_tilemap.rb
        test/all/vblank/builder/test_random.rb
        test/all/vblank/builder/test_runtime_rect_size.rb
        test/all/vblank/builder/test_screen_spot.rb
        test/all/vblank/builder/test_data_pack_vblank_layout.rb
        test/all/vblank/builder/test_tiled_background.rb
        test/all/vblank/builder/test_text_two_colors.rb
        test/all/vblank/builder/test_scene_backgrounds.rb
        test/all/vblank/builder/test_layer_two_amounts.rb
        test/all/vblank/builder/test_picture_font.rb
        test/sprite_over_picture_games.rb
        test/all/vblank/builder/test_text_with_numbers.rb
        test/all/vblank/builder/test_sprite_over_picture.rb
        test/all/vblank/builder/test_input.rb
        test/all/vblank/builder/test_painted_squares.rb
        test/all/vblank/builder/test_status_bar.rb
        test/status_bar_games.rb
        test/all/vblank/builder/test_text_placement.rb
        test/all/vblank/builder/test_save_data.rb
        test/all/vblank/builder/test_variable_widths.rb
        test/all/vblank/builder/test_timers.rb
        test/all/vblank/builder/test_draw_rect_at_clipping.rb
        test/all/vblank/builder/test_scenes.rb
        test/all/vblank/builder/test_name_variables.rb
        test/all/vblank/builder/test_blit_places_across.rb
        test/all/vblank/builder/test_draw_column_at.rb
        test/all/vblank/builder/test_inside.rb
        test/all/vblank/builder/test_places.rb
        test/all/vblank/console
        test/all/vblank/effects/packs
        test/all/vblank/ir/backends/reference
        test/all/vblank/live
        test/all/vblank/messages
        test/all/vblank/playthroughs
        test/all/vblank/testing
        test/console/gba/examples
        test/console/gba/vblank/cartridge
        test/console/gba/vblank/console
        test/console/gba/vblank/effects/packs
        test/console/gba/vblank/graphics
        test/console/gba/vblank/ir/backends
        test/console/gba/vblank/ir/backends/reference
        test/interpreter/examples
        test/interpreter/vblank/ir
        test/interpreter/vblank/ir/backends
        test/interpreter/vblank/original/packing
        test/interpreter/vblank/ruby_compiler
        test/lowering/gba/examples
        test/lowering/gba/vblank/cartridge
        test/all/examples
        test/all/vblank/graphics
        test/lowering/gba/vblank/effects/packs
        test/lowering/gba/vblank/ir/backends/reference
        test/lowering/gba/vblank/messages
        test/lowering/gba/vblank/playthroughs
        test/lowering/gba/vblank/testing
      ].freeze

      # Is the +block+ written in one of DIRECTORIES?
      def self.covers?(block)
        file = block&.source_location&.first
        return false unless file

        folder = File.dirname(File.expand_path(file))
        DIRECTORIES.any? do |each|
          path = VBlank.root.join(each).to_s
          path == folder || path == File.expand_path(file)
        end
      end

      def instance_eval(*given, &block)
        return super unless given.empty? && test_block?(block)

        super(&settled(block))
      end

      def instance_exec(*given, &block)
        return super unless test_block?(block)

        super(*given, &settled(block))
      end

      # +block+ as a game: built until the compiler knows each place it writes, as a game's is (a
      # builder given the block once would find a place written inside a scene only after its first
      # build), and handed back as the last round ran it.
      private def settled(block)
        game = VBlank.game_block(block, plain_ruby: :compiled)
        Cartridge::EvaluatedGame.new(game, options: @build_options).settled_block
      end

      # A block written in a covered test folder, on a builder that is not on the compiler yet.
      private def test_block?(block)
        block && CompiledBlocks.covers?(block) && !block.is_a?(RubyCompiler::GameBlock) &&
          !RubyCompiler.compiling?(self)
      end
    end
  end
end

VBlank::Builder.prepend(VBlank::Testing::CompiledBlocks)
