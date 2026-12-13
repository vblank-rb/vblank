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
        test/all/vblank/dsl/test_value_coercion.rb
        test/all/vblank/dsl/test_row_bend.rb
        test/all/vblank/dsl/test_value_number_questions.rb
        test/all/vblank/dsl/test_bit_operations.rb
        test/all/vblank/dsl/test_whole_number_guardrails.rb
        test/all/vblank/dsl/test_walking_background_draws_with.rb
        test/all/vblank/dsl/test_value_small_numbers.rb
        test/all/vblank/dsl/test_tiled_collision.rb
        test/all/vblank/dsl/test_struct_array.rb
        test/all/vblank/dsl/test_status_bar.rb
        test/all/vblank/dsl/test_status_bar_draws_with.rb
        test/all/vblank/dsl/test_sprite_screen_edges.rb
        test/all/vblank/dsl/test_sprite_mover.rb
        test/all/vblank/dsl/test_sprite_layer_choice.rb
        test/all/vblank/dsl/test_sprite_facing.rb
        test/all/vblank/dsl/test_sprite_draws_with.rb
        test/all/vblank/dsl/test_sprite_borrowed_colors.rb
        test/all/vblank/dsl/test_spotlight_shape.rb
        test/all/vblank/dsl/test_sound_effect_keeps_voices.rb
        test/all/vblank/dsl/test_sort_order.rb
        test/all/vblank/dsl/test_snake_core.rb
        test/all/vblank/dsl/test_set_tile.rb
        test/all/vblank/dsl/test_sample_loop.rb
        test/all/vblank/dsl/test_pool_walk_order.rb
        test/all/vblank/dsl/test_pool_sprites.rb
        test/all/vblank/dsl/test_pool_routines.rb
        test/all/vblank/dsl/test_pool_poses.rb
        test/all/vblank/dsl/test_pool_layer_choice.rb
        test/all/vblank/dsl/test_pool_field_mutation.rb
        test/all/vblank/dsl/test_pool_drawing_order.rb
        test/all/vblank/dsl/test_plain_file_structs.rb
        test/all/vblank/dsl/test_pixel_perfect_collision.rb
        test/all/vblank/dsl/test_pitched_voices.rb
        test/all/vblank/dsl/test_picture_groups_show.rb
        test/all/vblank/dsl/test_pack_slot_views.rb
        test/all/vblank/dsl/test_pack_map.rb
        test/all/vblank/dsl/test_overlaps.rb
        test/all/vblank/dsl/test_list_ring.rb
        test/all/vblank/dsl/test_list_ring_writes.rb
        test/all/vblank/dsl/test_list_fill_word.rb
        test/all/vblank/dsl/test_list_copy_from.rb
        test/all/vblank/dsl/test_list_answers.rb
        test/all/vblank/dsl/test_instrument.rb
        test/all/vblank/dsl/test_hitbox.rb
        test/all/vblank/dsl/test_held_tiles.rb
        test/all/vblank/dsl/test_hardware_sprites_multi.rb
        test/all/vblank/dsl/test_hardware_sprite.rb
        test/all/vblank/dsl/test_hardware_sprite_scale.rb
        test/all/vblank/dsl/test_hardware_sprite_rotation.rb
        test/all/vblank/dsl/test_hardware_sprite_facing.rb
        test/all/vblank/dsl/test_handle_doc_comments.rb
        test/all/vblank/dsl/test_grid.rb
        test/all/vblank/dsl/test_fraction_math.rb
        test/all/vblank/dsl/test_fraction_collections.rb
        test/all/vblank/dsl/test_face_showing.rb
        test/all/vblank/dsl/test_directional_animation.rb
        test/all/vblank/dsl/test_direct_sound.rb
        test/all/vblank/dsl/test_big_map_refusals.rb
        test/all/vblank/dsl/test_background_switch_refusals.rb
        test/all/vblank/dsl/test_background_scroll.rb
        test/all/vblank/dsl/test_background_picked_tiles.rb
        test/all/vblank/dsl/test_background_draws_with.rb
        test/all/vblank/dsl/test_background_box_refusals.rb
        test/all/vblank/dsl/test_approach.rb
        test/all/vblank/dsl/test_affine_background.rb
        test/all/vblank/dsl/test_adlib_log.rb
        test/shell_screen_tests.rb
        test/all/vblank/builder/test_shell_screens.rb
        test/all/vblank/builder/test_tiled_text.rb
        test/all/vblank/builder/test_scene_class_form.rb
        test/all/vblank/builder/test_text_missing_character.rb
        test/all/vblank/builder/test_variables.rb
        test/all/vblank/builder/test_values_worked_out_once.rb
        test/all/vblank/builder/test_uses.rb
        test/all/vblank/builder/test_unsigned_half_lists.rb
        test/all/vblank/builder/test_tint.rb
        test/all/vblank/builder/test_tint_across_screens.rb
        test/all/vblank/builder/test_tiled_color_lists.rb
        test/all/vblank/builder/test_tiled_black.rb
        test/all/vblank/builder/test_tile_runs.rb
        test/all/vblank/builder/test_tile_pictures.rb
        test/all/vblank/builder/test_tile_pictures_cost.rb
        test/all/vblank/builder/test_text_under_paintings.rb
        test/all/vblank/builder/test_table_groups.rb
        test/all/vblank/builder/test_subroutines.rb
        test/all/vblank/builder/test_still_frames.rb
        test/all/vblank/builder/test_sprite_upside_down.rb
        test/all/vblank/builder/test_sprite_tiles.rb
        test/all/vblank/builder/test_sprite_off_screen.rb
        test/all/vblank/builder/test_sprite_cleared_field.rb
        test/all/vblank/builder/test_spotlight.rb
        test/all/vblank/builder/test_sound.rb
        test/all/vblank/builder/test_sound_effect_on_timer.rb
        test/all/vblank/builder/test_sound_effect_cuts_own_notes.rb
        test/all/vblank/builder/test_sound_driver.rb
        test/all/vblank/builder/test_snes_envelope_recordings.rb
        test/all/vblank/builder/test_sheet_import.rb
        test/all/vblank/builder/test_session.rb
        test/all/vblank/builder/test_screen_size.rb
        test/all/vblank/builder/test_screen_shown_rows.rb
        test/all/vblank/builder/test_screen_pixel_size.rb
        test/all/vblank/builder/test_screen_late.rb
        test/all/vblank/builder/test_screen_default.rb
        test/all/vblank/builder/test_screen_backdrop.rb
        test/all/vblank/builder/test_screen_backdrop_list.rb
        test/all/vblank/builder/test_scene_sprite_pictures.rb
        test/all/vblank/builder/test_scene_screen_size.rb
        test/all/vblank/builder/test_scene_parts_verbs.rb
        test/all/vblank/builder/test_scene_owned_sprites.rb
        test/all/vblank/builder/test_saves_keep_everything.rb
        test/all/vblank/builder/test_save.rb
        test/all/vblank/builder/test_save_var_record.rb
        test/all/vblank/builder/test_save_places.rb
        test/all/vblank/builder/test_save_memory.rb
        test/all/vblank/builder/test_save_data_plain_numbers.rb
        test/all/vblank/builder/test_sampled_audio.rb
        test/all/vblank/builder/test_rumble.rb
        test/all/vblank/builder/test_room_walls.rb
        test/all/vblank/builder/test_repeat_stop_when.rb
        test/all/vblank/builder/test_recolor.rb
        test/all/vblank/builder/test_recolor_several_lists.rb
        test/all/vblank/builder/test_pulled.rb
        test/all/vblank/builder/test_pool.rb
        test/all/vblank/builder/test_pool_recycle.rb
        test/all/vblank/builder/test_pool_field_names.rb
        test/all/vblank/builder/test_pool_drawn_by_scene.rb
        test/all/vblank/builder/test_player_option.rb
        test/all/vblank/builder/test_play_this_frame.rb
        test/all/vblank/builder/test_pixelate.rb
        test/all/vblank/builder/test_pixel_drawing.rb
        test/all/vblank/builder/test_pictures_taking_turns.rb
        test/all/vblank/builder/test_picture_places.rb
        test/all/vblank/builder/test_picture_groups.rb
        test/all/vblank/builder/test_parts.rb
        test/all/vblank/builder/test_music.rb
        test/all/vblank/builder/test_music_volume.rb
        test/all/vblank/builder/test_music_playing.rb
        test/all/vblank/builder/test_max_players.rb
        test/all/vblank/builder/test_local_view.rb
        test/all/vblank/builder/test_layers.rb
        test/all/vblank/builder/test_layer_transparency.rb
        test/all/vblank/builder/test_layer_stacking.rb
        test/all/vblank/builder/test_image.rb
        test/all/vblank/builder/test_image_pieces.rb
        test/all/vblank/builder/test_hold_music.rb
        test/all/vblank/builder/test_hold_frame.rb
        test/all/vblank/builder/test_game_loop.rb
        test/all/vblank/builder/test_func_on_chip.rb
        test/all/vblank/builder/test_frames_since_power_on.rb
        test/all/vblank/builder/test_frame_sync.rb
        test/all/vblank/builder/test_fixed_sprite.rb
        test/all/vblank/builder/test_features.rb
        test/all/vblank/builder/test_fade.rb
        test/all/vblank/builder/test_fade_held_to_area.rb
        test/all/vblank/builder/test_each_pass.rb
        test/all/vblank/builder/test_draw_text_from_a_list.rb
        test/all/vblank/builder/test_draw_rect_at_far_off.rb
        test/all/vblank/builder/test_draw_number.rb
        test/all/vblank/builder/test_csv_tilemap.rb
        test/all/vblank/builder/test_color_walk.rb
        test/all/vblank/builder/test_color_list_length.rb
        test/all/vblank/builder/test_canvas.rb
        test/all/vblank/builder/test_camera_shake.rb
        test/all/vblank/builder/test_call_one_of.rb
        test/all/vblank/builder/test_built_for.rb
        test/all/vblank/builder/test_built_for_computer.rb
        test/all/vblank/builder/test_buffered_blit.rb
        test/all/vblank/builder/test_brr_recordings.rb
        test/all/vblank/builder/test_border.rb
        test/all/vblank/builder/test_blit_one_of.rb
        test/all/vblank/builder/test_background_tile_sets.rb
        test/all/vblank/builder/test_author_frame_cost.rb
        test/all/vblank/builder/test_above_row_option.rb
        variables.rb
        values_worked_out_once
        uses
        unsigned_half_lists
        tint
        tint_across_screens
        tiled_color_lists
        tiled_black
        tile_runs
        tile_pictures
        tile_pictures_cost
        text_under_paintings
        table_groups
        subroutines
        still_frames
        sprite_upside_down
        sprite_tiles
        sprite_off_screen
        sprite_cleared_field
        spotlight
        sound
        sound_effect_on_timer
        sound_effect_cuts_own_notes
        sound_driver
        snes_envelope_recordings
        shell_screens
        sheet_import
        session
        screen_size
        screen_shown_rows
        screen_pixel_size
        screen_late
        screen_default
        screen_backdrop
        screen_backdrop_list
        scene_sprite_pictures
        scene_screen_size
        scene_parts_verbs
        scene_owned_sprites
        saves_keep_everything
        saves_keep_everything_reopened_class
        save
        save_var_record
        save_places
        save_memory
        save_data_plain_numbers
        sampled_audio
        rumble
        room_walls
        repeat_stop_when
        recolor
        recolor_several_lists
        pulled
        pool
        pool_recycle
        pool_field_names
        pool_drawn_by_scene
        player_option
        play_this_frame
        pixelate
        pixel_drawing
        pictures_taking_turns
        picture_places
        picture_groups
        parts
        music
        music_volume
        music_playing
        max_players
        local_view
        layers
        layer_transparency
        layer_stacking
        image
        image_pieces
        hold_music
        hold_frame
        game_loop
        func_on_chip
        frames_since_power_on
        frame_sync
        fixed_sprite
        features
        fade
        fade_held_to_area
        each_pass
        draw_text_from_a_list
        draw_rect_at_far_off
        draw_number
        csv_tilemap
        color_walk
        color_list_length
        canvas
        camera_shake
        call_one_of
        built_for
        built_for_computer
        buffered_blit
        brr_recordings
        border
        blit_one_of
        background_tile_sets
        author_frame_cost
        test/all/vblank/builder/test_above_row_option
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
        test/all/vblank/ir/guardrails/test_ir_guardrail_routine_never_called.rb
        test/all/vblank/ir/guardrails/test_black_shows_backdrop.rb
        test/all/vblank/ir/guardrails/test_console_answers.rb
        test/all/vblank/ir/guardrails/test_glides_refused.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_background_layers.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_bigger_pixels_not_made_yet.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_bitmap_draw_on_tiled.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_border_not_made_yet.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_boxed_background_cannot_share.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_call_inside_area.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_channel_conflict.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_clock_never_asked.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_effect_on_timer_this_frame.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_effect_timer_too_fast.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_effect_tune_tempo_unknown.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_effects_take_voices_not_made_yet.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_empty_tiled.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_exact_loop_not_made_yet.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_falling_note_not_made_yet.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_frame_from_cartridge.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_handed_name_written.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_held_fade_cannot_share.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_hide_sprites_on_bitmap.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_interrupt_from_cartridge.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_iwram_budget.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_light_cannot_share.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_list_filled_by_loop.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_list_in_loop.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_loop_never_waits.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_note_never_plays.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_object_room_guessed.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_off_screen_draw.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_once_made_as_played.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_painted_picture_with_other_poses.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_part_loop_not_made_yet.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_played_text_large.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_poses_with_different_colors.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_press_kept_from_setting_up.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_redraw_everything.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_row_past_frame.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_screen_inside_scene.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_seed_in_loop.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_slide_off_first_square.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_song_instrument_unknown.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_song_loops_into_silence.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_song_needs_frames.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_song_too_many_parts.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_sound_driver_not_made_yet.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_sprite.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_sprite_in_blocks_kept_from_fade.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_sprite_over_picture_beside_tiles.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_square_note_too_low.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_status_bar_cannot_share.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_stop_from_power_on.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_termination.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_too_many_status_bars.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_vblank_sync.rb
        test/all/vblank/ir/guardrails/test_ir_guardrail_web_portability.rb
        test/all/vblank/ir/guardrails/test_layer_guardrails.rb
        test/all/vblank/ir/guardrails/test_orphaned_expression.rb
        test/all/vblank/dsl/test_value_arithmetic.rb
        test/all/vblank/dsl/test_save_data_keep_part.rb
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
        # A block handed arguments is not settled: it would be built with nil for them.
        return super unless given.empty? && test_block?(block)

        super(&settled(block))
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
          !RubyCompiler.compiling?(self) && !unpacking_builder?
      end
    end
  end
end

VBlank::Builder.prepend(VBlank::Testing::CompiledBlocks)
