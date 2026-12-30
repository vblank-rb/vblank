# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # Save memory, lowered for a PlayStation: each save step a call into Runtime::Saving,
          # whose save memory is in main memory and copied to the game's file on a memory card, with
          # the places in it worked out by IR::SaveLayout, so it holds the bytes the interpreter's
          # save memory holds. Mixed into Lowering.
          module Saving
            STATEMENT_KINDS = %i[save_init save_store save_write save_erase save_load_list save_store_list].freeze
            VALUE_KINDS = %i[save_read save_sum].freeze

            # How many bytes of save memory a read or a write moves, by the width it names: the
            # interpreter's own table.
            SAVE_BYTES = Reference::SAVE_WIDTHS

            def emit_saving_statement(node)
              case node.kind
              when :save_init then emit_save_init(node)
              when :save_store then emit_save_store(node)
              when :save_write then emit_save_write(node)
              when :save_erase then emit_save_erase(node)
              when :save_load_list, :save_store_list then emit_save_list_move(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            def value_of_saving_kind(node)
              case node.kind
              when :save_read then runtime_call("rt_save_read", [node.at, save_width(node)])
              when :save_sum then runtime_call("rt_save_sum", [node.at, node.length])
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            private

            # A card's save memory is kept whole in main memory (Runtime::Saving), so it takes the
            # layouts that write any byte in place: a card's own, and a cartridge's battery-backed
            # one of no more than a card's file holds. Flash and an EEPROM are laid out for their
            # chips.
            def refuse_unsupported_save_memory!
              return unless SaveLayout.named_by?(@program)

              memory = SaveLayout.memory_of(@program)
              return if memory.battery? && memory.kilobytes <= SaveLayout::CARD_SIZES.max

              raise LoweringError, "This game saves in #{memory.kilobytes}K of #{memory.kind_words}. A PlayStation " \
                                   "game saves in a memory card's file of #{SaveLayout::CARD_SIZES.join(', ')}K. To fix " \
                                   "this, build the game for this console, and the build gives it a file."
            end

            # Reference#exec_save_init: every `save_var` takes its saved number when save memory
            #   carries
            # the game's marker, and the number it was declared with when it does not. Each is
            #   written
            # back, and the marker after them.
            def emit_save_init(node)
              saved = keep_local(:saved)
              marker_at = Build.int(SaveLayout::SAVE_VAR_MARKER_AT)
              marker = Int32.wrap(node.magic)
              emit_built(node, Build.set(saved, Build.binop(:==, Build.save_read(marker_at, width: :word), Build.int(marker))))
              node.vars.each do |kept|
                at = SaveLayout.save_var_at(kept.slot)
                emit_built(node,
                           Build.set(kept.name, Build.int(Int32.wrap(kept.default))),
                           Build.if_(Build.var_ref(saved), Build.set(kept.name, Build.save_read(Build.int(at), width: :word))),
                           Build.save_write(Build.int(at), Build.var_ref(kept.name), width: :word))
              end
              emit_built(node, Build.save_write(marker_at.copy, Build.int(marker), width: :word))
            end

            # Reference#exec_save_store: one `save_var`'s number into its place.
            def emit_save_store(node)
              at = Build.int(SaveLayout.save_var_at(node.slot))
              runtime_call("rt_save_write", [at, Build.var_ref(node.var), Build.int(SAVE_BYTES.fetch(:word))])
            end

            def emit_save_write(node) = runtime_call("rt_save_write", [node.at, node.value, save_width(node)])

            # Reference#exec_save_erase: only flash is wiped, but the place is worked out all the
            #   same, as
            # the interpreter works it out.
            def emit_save_erase(node) = emit_value(node.at)

            # A whole list moved to or from save memory as the loops it stands for (SaveListMoves).
            # A load whose most is more than the list holds is refused here, as the interpreter
            # stops it as it runs.
            def emit_save_list_move(node)
              if node.kind == :save_load_list
                capacity = @lists.fetch(node.name) { raise LoweringError, "the list #{node.name.inspect} is used and never declared" }.capacity
                refusal = SaveListMoves.past_capacity_message(node, capacity)
                raise LoweringError, refusal if refusal
              end
              SaveListMoves.loops_for(node).each { |step| emit_statement(step) }
            end

            # Statements the lowering writes for a step, placed in the program where the step is.
            def emit_built(node, *statements)
              statements.each do |statement|
                statement.parent = node.parent
                statement.default_source!(node.source)
                emit_statement(statement)
              end
            end

            def save_width(node) = Build.int(SAVE_BYTES.fetch(node.width))
          end
        end
      end
    end
  end
end
