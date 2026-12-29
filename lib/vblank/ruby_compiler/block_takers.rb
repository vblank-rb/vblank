# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What each verb and handle method that takes a block does with it in a game on the compiler. A block
    # setup hands a verb is plain Ruby until something compiles it, so one whose code the cartridge runs
    # would be run once, while building, with no word said. So the list is closed: a verb on none of it
    # refuses a block of the game's, and a test fails on a verb or a handle's method that is missing.
    module BlockTakers
      # The verbs whose block is setup: run while building, as Ruby, for what it declares or gives back. Code
      # the block draws with, where it is written outside every game verb's block, is drawn once, at
      # power-on, as it would be without the verb. The cartridge runs none of it again.
      SETUP = %i[image border song songs sound_effects sample instrument chip_song chip_effect font data_pack save_data place
                 part layer inside shell_screen entry].freeze

      # The verbs whose block is compiled (PerFrameVerbs): walked where the verb runs it, or, for `draw_in_order`, each time
      # the verb asks it for a thing's number (PerFrameVerbs#game_answer_block). `drawing_for_local_player`'s is walked where it
      # is written (Loops::BLOCK_VERBS), handed the player number read where it is used, never kept in a variable.
      GAME_CODE = %i[game_loop scene func once_a_frame every after repeat each_pass draw_in_order drawing_for_local_player].freeze

      # The verbs whose block is game code that the compiler does not build yet, or that take none.
      NOT_BUILT = %i[].freeze

      # The verbs that take no block, and raise their own plain-words error where they are given
      # one, as they do in setup (Builder#reject_block!). The compiler lets that error speak, in
      # setup and in game code alike.
      TAKING_NONE = %i[pressed pulled held].freeze

      # What the library itself hands a block of its own, and no game calls.
      LIBRARYS_OWN = %i[record_at register_statements_for_value once_for_part record_conditional record_else with_expressions_untracked
                        record_container drop_unneeded_item_copies recording_at_boot making_part keeping_in_part_made_every_pass
                        keeping_part recording_repeat_of_pieces record_light_shape record_row_bend record_timer_tick with_test declare_instance_routine
                        declare_routine_once repeat_in_save_routine repeat_counting_in glyph_rows_func write_picked_pose
                        tying_timer_builds writing_out_round].freeze

      # The methods of handles whose block is game code the compiler
      # builds. A pool's `each` is built where the method is written (Loops::HANDLE_BLOCK_METHODS),
      # and refused when handed in setup (RubyCompiler.refuse_game_block!).
      # A pool's `func` is walked as a routine of the pool (PerFrameVerbs#declare_instance_routine). A bend's and a light's
      # shape's are asked for each row's answer as the game plays (PerFrameVerbs#game_answer_block). A data pack's
      # `fill_from_copy` keeps its block, the unpacking's routine, which is walked as the unpacking is built
      # (PerFrameVerbs#walk_unpacking_routine).
      HANDLES_GAME_CODE = { "Background" => %i[scroll_each_row],
                            "Timer" => %i[on_tick], "Pool" => %i[each func], "PoolCounting" => %i[count],
                            "List" => %i[each each_with_index], "Items" => %i[item],
                            "Spotlight" => %i[shape],
                            "PackSlots" => %i[fill_from_copy] }.transform_values(&:freeze).freeze

      # The methods of handles whose block is game code that the compiler does not build: each refuses the game's
      # block where it is called (RubyCompiler.refuse_game_block!), in words that name the plain Array that does what it
      # asks. A `list`'s `sort!` and `sort_by!` read their block once, while building, to find which way to sort, and a
      # block that does anything else would run once; an Array's are built (ArrayReorders).
      HANDLES_NOT_BUILT = {
        "List" => %i[sort! sort_by!]
      }.transform_values(&:freeze).freeze

      # The methods of handles that run no block of a game's: they raise an error that says so,
      # belong to the library (a `Branch` comes only from `record_branch`, and its `else` refuses a
      # game's block).
      HANDLES_TAKING_NONE = {
        "Value" => %i[method_missing], "List" => %i[method_missing], "TextWithNumbers" => %i[method_missing], "SpriteHandle" => %i[method_missing], "Condition" => %i[record_branch then], "Branch" => %i[else],
        "Background" => %i[with_map_showing_in], "PassJob" => %i[with_step_being_built], "Pool" => %i[explain_kinds_with build_routine_body]
      }.transform_values(&:freeze).freeze

      # The methods of effect packs whose block is game code the compiler builds: `redraw_on_change` hands it to `func`,
      # and the walk runs `menu`'s where it is written (Loops::BLOCK_VERBS).
      EFFECTS_GAME_CODE = %i[redraw_on_change menu].freeze

      # The methods of effect packs whose block is game code that the compiler does not build yet.
      EFFECTS_NOT_BUILT = %i[].freeze

      # The modules whose methods are verbs: the builder and its concerns, and the sound verbs a
      # build with sound left out answers with (Builder::SilentSound), which the builder extends
      # itself with.
      VERB_MODULES = [Builder, *Builder.constants(false).map { |name| Builder.const_get(name, false) }
                                       .select { |each| each.instance_of?(Module) && Builder.include?(each) },
                      Builder::SilentSound].freeze

      # The verbs that refuse a block of the game's: each that takes one and is on no list of those that run it right.
      def self.refusing
        taking = VERB_MODULES.flat_map { |each| each.public_instance_methods(false).select { |name| takes_block?(each.instance_method(name)) } }
        # One that uses `yield` alone names no block, so those of NOT_BUILT are added.
        (taking | NOT_BUILT) - SETUP - GAME_CODE - LIBRARYS_OWN - TAKING_NONE
      end

      def self.takes_block?(method) = method.parameters.any? { |kind, _name| kind == :block }
    end
  end
end
