# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The handles a data pack's unpacking routine is handed
    # (`slots.fill_from_copy do |copy, pack| ... end`), and the methods of each that the routine's
    # code may call. A routine on the compiler is walked from its tree, as any per-frame code is,
    # and these methods run for real while it is built: each records the reads and writes of the
    # copy and the pack the routine makes as it runs, as a verb records what it does. The handles'
    # files are VBlank's own game code, so what they build is built as game code.
    #
    # The list is closed. A method of a handle that is on no list is refused in the compiler's words, and a test holds
    # each list to its class's public methods, so a method added to a handle is put on one list or the other.
    module UnpackingHandles
      # The methods a routine calls, by the handle's class: the copy (and one file of it), the pack, a slot of the pack
      # (and one piece of a slot in pieces), and what a format's routine is handed (Original::Packing::BlockKit).
      GAME_METHODS = {
        "VBlank::Original::CopyReader" => %i[bytes_done byte half word copy_bytes count_written file place_after unpack],
        "VBlank::Original::FileReader" => %i[size byte half word copy_bytes unpack],
        "VBlank::Original::UnpackingSlots" => %i[[]],
        "VBlank::Original::SlotBytes" => %i[[] []= write_cell write_color byte_size],
        "VBlank::Original::PiecedSlotBytes" => %i[piece],
        "VBlank::Original::PieceBytes" => %i[],
        "VBlank::Original::Packing::BlockKit" => %i[from setting variable value_of list repeat byte expect_size write
                                                    written_byte written rewrite room finished finish!
                                                    emit_wrong_format_fault]
      }.transform_values(&:freeze).freeze

      # GAME_METHODS as sets, to ask whether a name is on one.
      GAME_METHOD_SETS = GAME_METHODS.transform_values { |names| names.to_set.freeze }.freeze

      # The public methods of the handles that are the library's own: what one handle asks of another, or what the
      # build asks of them. A routine never calls them.
      LIBRARY_METHODS = {
        "VBlank::Original::CopyReader" => %i[join_half join_word hold_place file_byte copy_bytes_within format_words
                                             unpack_within method_missing fold_constant_steps!
                                             refuse_positional_arguments!],
        "VBlank::Original::FileReader" => %i[file start number method_missing],
        "VBlank::Original::UnpackingSlots" => %i[record_uses_in],
        "VBlank::Original::SlotBytes" => %i[slot number uses= record_read record_write place],
        "VBlank::Original::PiecedSlotBytes" => %i[record_read record_write record_piece_read record_piece_write],
        "VBlank::Original::PieceBytes" => %i[record_read record_write],
        "VBlank::Original::Packing::BlockKit" => %i[]
      }.transform_values(&:freeze).freeze

      # The handles whose `unpack_<format>` is answered by `method_missing`, one for each format the copy offers.
      UNPACKING_BY_NAME = %w[VBlank::Original::CopyReader VBlank::Original::FileReader].freeze

      # The methods whose block runs where the method is written, by the handle's class: a format's `block.repeat`
      # runs it at each round, as the builder's `repeat` does (Loops#block_verb?).
      BLOCK_METHODS = { "VBlank::Original::Packing::BlockKit" => %i[repeat] }.transform_values(&:freeze).freeze

      # The settings that take a test the routine works out, by the method: `repeat`'s `stop_when:` is the loop's own.
      TESTS_TAKEN = { repeat: %i[stop_when] }.transform_values(&:freeze).freeze

      # What a format module (Original::Packing::Format) answers a routine: its name and settings, plain Ruby.
      FORMAT_METHODS = %i[format_name format_settings format_words].freeze

      module_function

      # Is +given+ a variable of a format routine's own (`block.variable(:at)`)? A local that names one names the
      # variable itself, as a local names a handle, so a write through it changes the variable the
      # routine goes on to read.
      # A number the routine reads (`block.from`, `block.setting(:limit)`) is copied into a local as any number is.
      def routine_variable?(given) = given.is_a?(DSL::Value) && given.handle? && Original::Packing::BlockKitInternals.format_variable?(given.name)

      # Is +receiver+ a handle of an unpacking routine?
      def handle?(receiver) = listed_class?(receiver) || format?(receiver)

      # Is +name+ a method of +receiver+, a handle, that a routine may call?
      def game_method?(receiver, name)
        return FORMAT_METHODS.include?(name) if format?(receiver)

        return false unless listed_class?(receiver)
        return true if ancestors_of(receiver.class).any? { |kind| kind.is_a?(Class) && GAME_METHOD_SETS[kind.name]&.include?(name) }

        # A format the copy does not offer is called all the same: the copy refuses it,
        # naming the formats it has.
        name.start_with?("unpack_") && unpacks_by_name?(receiver)
      end

      # Refuses +arguments+ and +keywords+ handed to +name+ at +place+ that the handle would read as Ruby: a test the
      # routine works out, which Ruby takes as true, and a fraction. A whole number, a slot, a name and true or false
      # written out pass on; the method refuses in errors of its own what else it does not take.
      def refuse_unread_arguments!(place, name, arguments, keywords)
        given = [*arguments, *keywords.except(*TESTS_TAKEN.fetch(name, [])).values]
        if given.any? { |each| Kinds.of(each) == :flag && ![true, false].include?(each) }
          raise Refused.not_built_yet(place, "A test the game works out, handed to `#{name}`,")
        end
        return unless given.any? { |each| Kinds.of(each) == :fraction }

        raise Refused.not_built_yet(place, "A fraction handed to `#{name}`")
      end

      # Is +name+ a method of +receiver+ whose block runs where the method is written?
      def block_method?(receiver, name)
        ancestors_of(receiver.class).any? { |kind| BLOCK_METHODS.fetch(kind.name, []).include?(name) } && game_method?(receiver, name)
      end

      # Is +receiver+ a packed format, a module that extends Original::Packing::Format?
      def format?(receiver) = receiver.is_a?(Module) && ancestors_of(receiver.singleton_class).any? { |kind| kind.name == "VBlank::Original::Packing::Format" }

      # Does +receiver+'s class, or a class above it, list methods (GAME_METHODS)? None is a handle.
      def listed_class?(receiver)
        ancestors_of(receiver.class).any? { |kind| kind.is_a?(Class) && GAME_METHOD_SETS.key?(kind.name) }
      end

      # The classes and modules of +kind+, nearest first. Ruby makes a new Array of them each time
      # it is asked, so a build asks once for each +kind+.
      def ancestors_of(kind) = Source.remembered(:ancestors, kind) { kind.ancestors }

      def unpacks_by_name?(receiver) = ancestors_of(receiver.class).any? { |kind| UNPACKING_BY_NAME.include?(kind.name) }
    end
  end
end
