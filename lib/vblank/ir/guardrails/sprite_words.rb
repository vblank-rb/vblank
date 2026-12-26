# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      # How the sprite checks name what they found, so every one of them names it the same way.
      #
      # A sprite the game declared is known by the name it was declared under. A pool is a
      # sprite for every thing it can hold, each with a name of the framework's own, and the
      # author declared one pool — so each of those reads as its pool, or as the Array of
      # Structs that made it (+arrays+, Builder#collections_from_arrays).
      module SpriteWords
        module_function

        # "The sprite :ship", or for one of a pool's sprites "The pool :guard" or
        # "The Array `guards`".
        def owner_capitalized(node, arrays)
          return "The #{array_local(node, arrays) ? 'Array' : 'pool'} #{array_local(node, arrays) || ":#{node.declared}"}" if pool?(node)

          "The sprite :#{node.declared || node.name}"
        end

        # +node+'s words in the middle of a sentence, for what stands on a row of the screen:
        # ":ship", "the Array `guards`", "the pool :guard", or "the text" for a letter or a digit.
        def standing_words(node, arrays)
          return "the text" unless node.declared
          return ":#{node.declared}" unless pool?(node)

          local = array_local(node, arrays)
          local ? "the Array #{local}" : "the pool :#{node.declared}"
        end

        # What one of them is called: a pool's or an Array's is a thing, any other is a sprite.
        def member_word(node) = pool?(node) ? "thing" : "sprite"

        # The local that holds the Array of Structs +node+ is a sprite of, or nil.
        def array_local(node, arrays)
          local = pool?(node) && arrays[node.declared.to_s.to_sym] and "`#{local}`"
        end

        # A pool's sprites carry the pool's name as the one they were declared under, and a
        # name of the framework's own.
        def pool?(node)
          kind, parts = Messages::MadeNames.read(node.name)
          kind == :pool_part && parts[:pool] == node.declared.to_s
        end
      end
    end
  end
end
