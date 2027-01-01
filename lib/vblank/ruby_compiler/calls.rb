# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A method call per-frame code makes, run for real while building: a verb or a handle's method
    # (Builder, `DSL::Value`, a sprite), which is how IR is made, or a pure core method on known
    # inputs (CoreEffects). The method is the one the game wrote, so it is named by the Symbol the
    # tree holds, the way Ruby applies it.
    #
    # Only a method that the builder's own modules or a DSL handle's own class defines is a verb.
    # What every object has from Object and Kernel (reflection, `extend`, `tap`, `freeze`) is none,
    # so it never runs while building.
    #
    # Method: partial evaluation (Jones, Gomard and Sestoft): Ruby itself runs a pure call on known
    # values, and runs a verb on any values, known in play or before, which writes its code.
    module Calls
      # The modules whose methods are the builder's verbs: Builder itself and the concern modules
      # written inside it that it includes, the effect packs VBlank ships (Effects::VERBS, written
      # in public verbs and read as library files, so run while building as any verb is), the probe
      # verbs a game extends its builder with (Builder::Debug), and the builder of a game on the
      # compiler.
      VERB_MODULES = [*BlockTakers::VERB_MODULES, Effects::VERBS, PerFrameVerbs, Builder::Debug].freeze

      # The classes and modules of the handles the DSL hands a game, and those the effect packs hand it
      # (`redraw_on_change`'s, `menu`'s and the rows its block is given). The scene class a game inherits from is left out: its verbs are the game's.
      # A DSL module that nothing includes holds no handle's methods, so it never matches.
      HANDLE_MODULES = DSL.constants(false).filter_map do |name|
        found = DSL.const_get(name, false)
        found if found.is_a?(Module) && !found.equal?(DSL::Scene)
      end.push(Effects::Packs::RedrawOnChange::Shown, Effects::Packs::Menus::Menu, Effects::Packs::Menus::Items).freeze

      # The compiler's own methods on a builder, which no game calls.
      COMPILER_METHODS = %i[scene_gates_now recorded_loop_gates refuse_loop_gates_unmet! setup_nil_source note_array_made_each_pass note_test_thrown_away note_state_unfollowed note_zero_filled_list refuse_unknown_picture! declaring_unread_start note_game_test colours_fields_cannot_draw names_verbs_cannot_take numbers_set_in_setup numbers_set_in_setup_own? values_set_in_setup frame_read? changed_after_wait? note_routine_use note_item_access note_whole_read stop_tracing_changes refuse_changes_after_wait! setup_end_mark start_compiling walk_unpacking_routine walk_format_routine refuse_changes_by_answer_block! kept_error_count kept_error_after outside_frame? walking_library_method? walk_library_verbs_called_in_setup walk_library_verb_in_setup compiled_places state_number declaring_state_variable declaring_state_variable? starts_checked_by_compiler? refuse_starts_not_declared! names_held_by number_of_name made_once once_played? played_once_note played_once_notes undo_mark undo_to rehearsed_handle line_starts_of unmade_handles hidden_nil_flag add_rehearsed_declarations add_unplaced_declarations pool_room_named note_pool_room
                            kept_calls recorded_after calls_unwalked_routine_since? walk_made_hash_changes note_walk_made_hash_change record_stop record_nil_stop record_past_end_nil record_flag_stop mark_checked_stops mark_past_end_stops mark_flag_stops_unreached on_way_here recording_into? stop_here! compiler_settings shortcuts changing_site? note_routine_call note_drawn_move refuse_drawn_moves_in_walks!
                            note_drawn_class class_named note_array_made note_thing_made array_sprite_place declaring_where_made finalize_present_lists finalize_scene_sprite_handover
                            room_class? object_room_for object_room_holding object_rooms routine_call_edges routine_reaches? scenes_by_name routines_of_name_call
                            room_pass_number record_at_boot guessed_object_rooms
                            refuse_unplaceable_parts! refuse_unplaced_parts! note_part_reset with_part_owners setup_part_owners setup_made_part_owners setup_item_part_owners setup_container_part_owners note_objects_read_at_place setup_object_older? setup_binding game_block_key note_unplaced_part note_list_start_pushes parameter_copy_variable making_variables_for
                            call_routine_at_boot keeping_array_settings compiled_array_settings compiled_array_name compiled_array_rooms made_arrays made_object_copies array_pools most_rounds boot_statements guessed_array_rooms large_played_texts compiled_list? refuse_unchanged_array_reads!
                            choices nil_answers nil_answer_site? nil_unknown_yet? nil_answers_found? counting_below place_below place_inside?
                            variable_site in_call_at or_nil? note_or_nil held_kind note_held_kind declared_pool_named nil_state_number object_room_named object_room_known? room_fields_learnt present_notes note_present
                            forget_present_since asking_open asking_open? recording_only_copies copy_of_variable? noting_verb_error verb_error? kept_error kept_error_messages keeping_walk_error walking_whole lines_left_out? hash_items note_game_folder game_folder note_game_file note_game_block refuse_scene_changes_outside! refuse_constant_arguments_now_played! refuse_fixed_turn_numbers! var_copies running_setup error_for_lines_left_out? record_scene_dispatch scene_named? record_scene_by_name record_made_name signal_loop_write_out keeping_declared_names recording_in_repeat? refuse_funcs_called_as_scenes! state_names note_scene_case_fault scene_object_name scene_objects scene_object_owners scene_object_given scene_object_made setup_initialized part_owners_in_force emit_scene_object_run emit_scene_ran_check emit_scene_object_pick emit_scene_cases_of random_source note_random_source start_random_numbers_at draw_place_below note_written_draw record_picked_name_call picked_names all_state_names record_picked_line picked_numbers line_number while_counter counting_while].freeze

      # The library's own way to change a number, on a handle or the builder. The library writes it
      # where it is walked as game code, and a packed format's routine writes the variables it asks
      # its `block` for (`block.variable`), which have no other way to change across methods; a game
      # assigns (`hp = 5`, `hp += 1`, `hp -= 1`), so a game's line that calls one meets the ordinary
      # refusal of a method the console does not have.
      WRITE_PATH = %i[write_value write_increase write_decrease].freeze

      module_function

      # +receiver+'s method +name+, given +arguments+ and +keywords+.
      def apply(receiver, name, arguments, keywords, &)
        # The game's own call, named by the game: this is Ruby applying it. A private method of the
        # builder is one Ruby lets a call with no receiver reach, which is how the game wrote it.
        reachable = receiver.respond_to?(name) || answers_by_method_missing?(receiver, name)
        return receiver.public_send(name, *arguments, **keywords, &) if reachable

        receiver.__send__(name, *arguments, **keywords, &) # rubocop:disable VBlank/ReachAround -- no receiver written
      end

      # Is +name+, a private method of +receiver+, answered by its `method_missing` instead? Ruby
      # sends a call of a private method written with a receiver there, and `respond_to_missing?`
      # says which names it answers (a thing of a pool has a field called `field`, which its
      # private `field` hides).
      #--
      # respond_to_missing? is asked first: it answers for few names, and `private_methods` makes a
      # list of hundreds.
      #++
      def answers_by_method_missing?(receiver, name)
        receiver.__send__(:respond_to_missing?, name, false) && # rubocop:disable VBlank/ReachAround -- respond_to_missing? is private
          receiver.private_methods.include?(name)
      end

      # Is +method+ written in a library file the compiler reads as written? Such a verb is walked
      # where a game calls it, as a pack's of the game's is, and never run while building.
      def walked_library_method?(method) = RubyCompiler.library_game_method?(behind_setup_walker(method))

      # +method+ as the verb it stands in front of, where it is one a builder was given to walk
      # above the game's loop (PerFrameVerbs#walk_library_verbs_called_in_setup).
      def behind_setup_walker(method)
        method = method.super_method while method.owner.is_a?(PerFrameVerbs::SetupVerbs)
        method
      end

      # Stops a method Ruby runs from calling `super` into a method of a file the walk reads.
      # Ruby's `a && b && c` answers its last test alone, so the build would be wrong with no error
      # (a handle's `overlaps?` over a walked `Bounds#overlaps?`). The file with the first has to be
      # walked with the second (RubyCompiler::LIBRARY_GAME_FILES).
      def refuse_run_over_walked_method!(receiver, name)
        refuse_method_over_walked!(behind_setup_walker(receiver.method(name))) if receiver.respond_to?(name, true)
      end

      # The same, for +method+ itself.
      def refuse_method_over_walked!(method)
        return if walked_library_method?(method)

        walked = super_methods(method).find { |above| walked_library_method?(above) }
        return if walked.nil?

        raise RubyCompiler::WalkedMethodRunAsRuby,
              "#{walked.owner}##{method.name} is walked as written, and #{method.owner}##{method.name} " \
              "runs it as Ruby. Add the file of #{method.owner} to RubyCompiler::LIBRARY_GAME_FILES too."
      end

      # The methods +method+ stands over, nearest first.
      def super_methods(method) = Enumerator.produce(method.super_method, &:super_method).take_while { |above| above }

      # Is +name+ on +builder+ a verb of the library written as game code, which a game's walk walks
      # and a scene's `initialize` hands to the game as Ruby?
      def walked_library_verb?(builder, name)
        builder.respond_to?(name) && walked_library_method?(builder.method(name))
      end

      # Is +receiver+ a handle whose methods are written as game code, so a game's walk walks them
      # where it calls them (a picture of `redraw_on_change`)? A menu's handles are run as Ruby.
      def walked_handle?(receiver)
        receiver.is_a?(Effects::Packs::RedrawOnChange::Shown) || receiver.is_a?(DSL::Bounds) || receiver.is_a?(DSL::PassJob) ||
          receiver.is_a?(DSL::StatusBar)
      end

      # The class or module that holds +receiver+'s method +name+, and whether it is walked as
      # written (#walked_library_method?). Ruby makes a Method each time it is asked for one, so a
      # build asks once for each receiver and name.
      def method_owner_and_walked(receiver, name)
        Source.remembered_by_name(:method_owner_and_walked, receiver, name) do
          method = receiver.method(name)
          [method.owner, walked_library_method?(method)].freeze
        end
      end

      # Is +name+ on +receiver+ a method of a handle other than a number's, written as game code and
      # walked as the game's is (`sprite.move`)?
      def walked_handle_method?(receiver, name)
        return false if receiver.is_a?(Builder) || receiver.is_a?(DSL::Value) || receiver.is_a?(DSL::Condition) || !receiver.respond_to?(name)

        method = behind_setup_walker(receiver.method(name))
        walked_library_method?(method) && HANDLE_MODULES.include?(method.owner)
      end

      # Is +name+ on +receiver+ a verb, or a method of a handle the DSL hands a game?
      def verb?(receiver, name)
        return UnpackingHandles.game_method?(receiver, name) if UnpackingHandles.handle?(receiver)
        return false unless receiver.respond_to?(name, receiver.is_a?(Builder))

        owner, walked = method_owner_and_walked(receiver, name)
        modules = receiver.is_a?(Builder) ? VERB_MODULES : HANDLE_MODULES
        return false if COMPILER_METHODS.include?(name)
        return false if walked && (receiver.is_a?(Builder) || walked_handle?(receiver))

        modules.include?(owner) && (receiver.is_a?(Builder) || HANDLE_MODULES.any? { |kind| receiver.is_a?(kind) })
      end
    end
  end
end
