# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # The settings of the game line (VBlank.game) that a console answers as it does a verb: each
      # has a row of its own in every table, under its keyword.
      GAME_LINE_SETTINGS = Ractor.make_shareable(%i[sound:])

      # Every verb with an answer, by the reference page that tells it (.claude/dsl/), the pages
      # in the map's order and a page's verbs in its "On this page" list's. A test holds the two
      # together. The verbs plain Ruby builds into (`var`, `list`, `pool`) are under the page
      # that tells what a game writes for them.
      GROUPS = Ractor.make_shareable({
        "variables" => %i[var save_var save_data saves_keep_everything save_list part start_over],
        "control-flow" => %i[game_loop repeat every after once_a_frame each_pass timer
                             frames_since_power_on hold_frame],
        "scenes" => %i[func call dump_func scene],
        "input" => %i[held pressed pulled max_players drawing_for_local_player mark players_connected
                      rumble computer_keys computer_gamepad],
        "randomness" => %i[seed randomize roll rand chance random_numbers],
        "effects" => %i[uses],
        "screen" => %i[screen screen_width screen_height border setting console built_for_computer?
                       built_for? feature? wait_vblank halt debug_halt],
        "drawing" => %i[pixel fill_rect draw_rect_at clear_screen draw_column_at inside camera
                        camera_follows fade tint fade_out fade_in flash_screen fade_level pixelate
                        pixelate_out pixelate_in pixelate_size spotlight iris_out iris_in iris_shut?
                        pulse shake_screen redraw_on_change grid],
        "sprites" => %i[image sprite blit mirror upside_down colors recolor colors_in_use
                        colors_name_of color_walk picture_groups sprite_tiles hide_sprites rgb rgb8
                        color],
        "backgrounds" => %i[tiles canvas tile_pictures background status_bar],
        "layers" => %i[layers layer draw_in_order],
        "places" => %i[place viewer draw_place screen_spot change_picture shading],
        "collision" => %i[box],
        "text" => %i[draw_text draw_number text_width text_height font],
        "menus" => %i[menu],
        "lists" => %i[list],
        "tables" => %i[data_pack table_groups shell_screen],
        "pools" => %i[pool],
        "sound" => %i[sound: define_sound beep noise wave stop_wave song play_song stop_music
                      hold_music release_music music_volume fade_music_out fade_music_in sample
                      songs sound_effects instrument adlib_song adlib_effect sound_driver
                      legacy_sound sound_driver_clock],
        "clock" => %i[clock],
        "escape-hatch" => %i[entry]
      })

      # The verbs with no case yet in test/all/vblank/console/answers/, so their answers are not
      # proved. A group's verbs leave this list when its cases are written. A test fails if the
      # list grows, or names a verb that has a case.
      VERBS_WITHOUT_CASE = Ractor.make_shareable(%i[
        var save_var save_data saves_keep_everything save_list part start_over game_loop repeat
        every after once_a_frame each_pass timer frames_since_power_on hold_frame func call
        dump_func scene held pressed pulled max_players drawing_for_local_player mark
        players_connected rumble computer_keys computer_gamepad seed randomize roll rand chance
        random_numbers uses screen screen_width screen_height border setting console
        built_for_computer? built_for? feature? wait_vblank halt debug_halt pixel fill_rect
        draw_rect_at clear_screen draw_column_at inside camera camera_follows fade tint fade_out
        fade_in flash_screen fade_level pixelate pixelate_out pixelate_in pixelate_size spotlight
        iris_out iris_in iris_shut? pulse shake_screen redraw_on_change grid colors_in_use tiles canvas
        tile_pictures background status_bar layers layer draw_in_order place viewer draw_place
        screen_spot change_picture shading box draw_text draw_number text_width text_height font
        menu list data_pack table_groups shell_screen pool sound: define_sound beep noise
        wave stop_wave song play_song stop_music hold_music release_music music_volume
        fade_music_out fade_music_in sample songs sound_effects instrument adlib_song
        adlib_effect sound_driver legacy_sound sound_driver_clock clock entry
      ])
    end
  end
end
