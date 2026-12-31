# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # The parts of a verb that a console can answer on its own (Limit), by the name a table
      # writes it with and in the words a reader sees. A part is one use of the verb, not a
      # capacity that many uses together fill up (sprites on a row, lists at once): those stay
      # in a verb's words. Every question that asks for one use of a verb names its part here
      # (Questions::Question), so that one refusal can be lifted and proved on its own.
      PARTS = Ractor.make_shareable({
        many_colors: "A sprite's picture of sixteen or more colors",
        many_colors_background: "A background tile of sixteen or more colors",
        long_list: "A list of more than four places",
        solid_first_color: "`first_color_solid: true`",
        painted_array: "A picture the game paints (`from:` an Array)",
        pose_banks: "A pose with pieces of several banks of colors (`frame:` of a data pack)",
        turning: "Turning or resizing (`scale`, `face_angle`, `turn`)",
        in_front: "In front of a background's cells (`in_front: true`)",
        pose_lists: "Poses drawn from different lists of colors",
        followed_lists: "Following the list of each pose (`draw_with({ hero: :hero })`)",
        changing_background_lists: "A background with more than one list the game changes",
        walking_background_lists: "A background that walks between areas, with such lists",
        painted_changing_list: "A list that changes on a painted screen",
        missing_button: "A button the console does not have",
        more_controllers: "A second player, or more (`player:`, `players:`)",
        main_volume: "`sound: { main_volume: }`",
        written_now: "A cell written on the frame being drawn (`now: true`)",
        channel_steps: "Fading each of red, green and blue by steps (`by:`, `back_by:`, `by_channel:`)",
        part_of_screen: "A fade of part of the screen (`under:`, `inside:`, `outside:`)",
        changing_amount: "A see-through amount that changes as the game runs",
        see_through: "One layer seen through another (`transparency:`)",
        subtract: "A layer that takes away what is behind it (`subtract: true`)",
        hide_and_show: "Switching a background off and on (`hide`, `show`)",
        show_only_inside: "A background shown only inside a box (`show_only_inside`)",
        fm_part: "A song part that plays an FM instrument",
        glides: "A recorded note that glides (`glides: true`)",
        turning_background: "A background that turns or resizes",
        turning_screen: "A turning screen (`screen :rotozoom`)",
        bigger_pixels: "Bigger pixels (`pixel_size:`)",
        given_up_rows: "Rows given up (`shown_rows:`)",
        above_row: "A background held above a row (`above_row:`)",
        cells_in_front: "Cells in front of the sprites (`cells_in_front: true`)",
        sprites_in_blocks: "Sprites in blocks too (`pixelate` with no `sprites: false`)",
        fog_over_pictures: "A face with a picture that fades into fog",
        see_through_faces: "A face of a place that is see-through (`transparency:`, `shows:`)",
        solid_first_color_behind_sprite: "A sprite behind a background that shows its first colour",
        solid_first_color_recolored: "Changing the colours of a background that shows its first colour",
        solid_first_color_in_front: "Cells in front on a background that shows its first colour",
        solid_first_color_turning_tiles: "Tiles that take turns on a background that shows its first colour",
        sprite_behind: "A sprite behind a background",
        painted_draw_with: "A picture the game paints, drawn with other colours (`draw_with`)",
        shaped_recording: "A recording with a shape (`envelope:`)",
        cell_block: "A block of cells set at once (`fill_tiles`, `fill_cells`, `restore_cells`)",
        partly_dark_light: "A light that is partly dark (`dark:` between 0 and 100)",
        clock_beside_recording: "A sound driver clock that changes in a game with recorded sound (`play_sample`)"
      })

      # The verbs that do nothing without another verb, each to that verb. A console that refuses
      # the second shows nothing of the first, so the first's answer case names it (`needs:`), and
      # a case can name no other pair.
      VERB_NEEDS = Ractor.make_shareable({ sunlight: :draw_place, fog: :draw_place, save_list: :save_data })

      # The parts that use other parts, each [verb, part] to the [verb, part]s it needs: a game
      # that uses the first uses the others too, so a console that refuses one of those refuses
      # the part, with no limit of its own. A table writes only what a console cannot do of the
      # part itself, and #part_answer works out the rest. Where two needs are refused, the first
      # is the one a reader is told.
      PART_NEEDS = Ractor.make_shareable({
        %i[sprite in_front] => [%i[background cells_in_front]],
        %i[sprite followed_lists] => [%i[sprite pose_lists]],
        %i[sprite painted_draw_with] => [%i[image painted_array]],
        %i[background walking_background_lists] => [%i[background changing_background_lists]],
        %i[background solid_first_color_behind_sprite] => [%i[background solid_first_color], %i[background sprite_behind]],
        %i[background solid_first_color_recolored] => [%i[background solid_first_color]],
        %i[background solid_first_color_in_front] => [%i[background cells_in_front], %i[background solid_first_color]],
        %i[background solid_first_color_turning_tiles] => [%i[background solid_first_color]]
      })
    end
  end
end
