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
    module Calls
      # The modules whose methods are the builder's verbs: Builder itself and the concern modules
      # written inside it that it includes, and the builder of a game on the compiler.
      VERB_MODULES = [Builder, PerFrameVerbs,
                      *Builder.constants(false).filter_map do |name|
                        found = Builder.const_get(name, false)
                        found if found.instance_of?(Module) && Builder.include?(found)
                      end].freeze

      # The classes and modules of the handles the DSL hands a game. Today's front end, which a
      # handle is not, is left out.
      HANDLE_MODULES = DSL.constants(false).filter_map do |name|
        found = DSL.const_get(name, false)
        found if found.is_a?(Module) && !found.equal?(DSL::PlainRuby)
      end.freeze

      # The compiler's own methods on a builder, which no game calls.
      COMPILER_METHODS = %i[start_compiling compiled_places state_number made_once once_played? played_once_notes undo_mark undo_to
                            recorded_after record_stop stop_here! compiler_settings changing_site? note_routine_call
                            refuse_recursive_calls! room_class? object_room_for object_room_holding object_rooms
                            room_pass_number record_at_boot guessed_object_rooms
                            refuse_parts_with_rooms! note_part_reset parameter_copy_variable
                            keeping_array_settings compiled_array_settings compiled_array_name compiled_array_rooms made_arrays array_pools most_rounds boot_statements guessed_array_rooms compiled_list? refuse_unchanged_array_reads!
                            choices nil_answers nil_answer_site? compared_nil_answers_found? nil_unknown_yet? nil_answers_found? counting_below place_below
                            variable_site in_call_at or_nil? note_or_nil held_kind note_held_kind nil_state_number object_room_named object_room_known? room_fields_learnt present_notes note_present
                            forget_present_since asking_open asking_open? noting_verb_error verb_error? kept_error keeping_walk_error note_game_folder game_folder var_copies running_setup error_for_lines_left_out? record_scene_dispatch scene_named? record_scene_by_name refuse_funcs_called_as_scenes! state_names note_scene_case_fault].freeze

      module_function

      # +receiver+'s method +name+, given +arguments+ and +keywords+.
      def apply(receiver, name, arguments, keywords, &)
        # The game's own call, named by the game: this is Ruby applying it.
        receiver.public_send(name, *arguments, **keywords, &)
      end

      # Is +name+ on +receiver+ a verb, or a method of a handle the DSL hands a game?
      def verb?(receiver, name)
        return false unless receiver.respond_to?(name)

        owner = receiver.method(name).owner
        modules = receiver.is_a?(Builder) ? VERB_MODULES : HANDLE_MODULES
        return false if COMPILER_METHODS.include?(name)

        modules.include?(owner) && (receiver.is_a?(Builder) || HANDLE_MODULES.any? { |kind| receiver.is_a?(kind) })
      end
    end
  end
end
