# frozen_string_literal: true

require VBlank.root.join("lib/vblank/ir/stacking").to_s
require VBlank.root.join("lib/vblank/ir/movement").to_s
require VBlank.root.join("lib/vblank/ir/shown_together").to_s
require VBlank.root.join("lib/vblank/ir/sprite_rows").to_s
require VBlank.root.join("lib/vblank/ir/modes").to_s
require VBlank.root.join("lib/vblank/console/hardware").to_s

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error for a game with more sprites than its console can keep places for:
        #
        # > This game has <number> sprites. A game can keep places for <number> sprites.
        #
        # In a game with scenes, each scene is counted with the sprites every scene shows, since
        # the sprites of two scenes that are not on the screen together use the same places:
        #
        # > The :<scene> scene has <number> sprites. This count includes the sprites that every
        # > scene shows.
        #
        # The message then says how the places were spent: the sprites of text (on a tiled screen
        # each character of `draw_text` is a sprite, or a Sega Genesis draws the words in wider
        # ones), the places of each Array of Structs drawn as
        # sprites, and the sprites the game declared. To fix this, use fewer sprites. For text,
        # use shorter words, or draw the text on a `screen :bitmap`, where text takes no sprites.
        # Such an Array takes one place for each thing it can hold, so give it a smaller
        # `capacity:`.
        #
        # On every console but the Game Boy Advance, what has to fit is what one pass of the game
        # can show at once, and the message says that number:
        #
        # > The :<scene> scene can show <number> sprites at once.
        #
        # The arms of one `if` or `case` count as the largest arm, since one pass runs one of them.
        # Tests of one variable against different values, such as `if message == :lost` and
        # `if message == :won`, count as the largest value's, when no line between them changes the
        # variable. Everything else adds. The Advance keeps a place for every sprite of a scene,
        # shown or not.
        #
        # A game where each scene fits can still run out when a sprite every scene shows is drawn
        # in front of one scene's sprites and behind another's:
        #
        # > This game needs <number> places for sprites. A game can keep places for <number>
        # > sprites. Each scene fits.
        #
        # To fix that, put the shared sprite in a layer behind the sprites of every scene, or in a
        # layer in front of all of them.
        #
        #--
        # More sprites than a game can keep places for.
        #
        # The console composes its sprites from one table of 128 rows, and every sprite a
        # game declares is given a row while the cartridge is built. Sprites of two scenes
        # that are never up together take turns at the same rows (see IR::SpriteRows), so
        # what has to fit is the busiest screen: one scene's sprites with the ones every
        # scene shows.
        #
        # A game can keep more rows than its console draws on one frame: a pool keeps a row for
        # every thing it can hold, and a room shows a handful of them, so what has to fit the
        # console's table is one frame's sprites, and how a backend keeps the rest is its own
        # business. How many places a game can keep is the console's to set
        # (Console::Description#sprite_places); a game over that has a sprite with nowhere to go.
        #
        # This used to be a number an author counted, until tiled text: the console draws
        # the words of a tiled `draw_text` as sprites, a letter each on most consoles, so
        # a game crosses the line by rewording a label. The count
        # alone is no help then. The tree records what every sprite is — a letter's is named
        # by the framework, a pool's comes from its pool, and the rest from the picture
        # the game named — so the refusal says how the places were spent.
        #
        # Like the background layers, the rule lives here so the build, the interpreter
        # and the cartridge lowering refuse the same programs in the same words. A picture
        # too big for one sprite spends several, and that is counted by the lowering,
        # which is the only part that cuts pictures up.
        #++
        class TooManySprites
          NAME = :too_many_sprites
          PLAIN_NAME = "more sprites than a game can keep places for"
          TOPIC = :sprites

          #
          # Whether a sprite keeps its rows on every screen is the console's: one whose build settles each
          # sprite's rows as the game is built keeps a sprite drawn in an order the game works out in rows
          # of its own (SpriteRows.plan), and one whose runtime hands rows out on every pass gives them to
          # the sprites that show, so two scenes never up together share the places whatever their order
          # (SpriteRows.plan_shown_together; Console::Description#sprite_rows_settled).
          # +arrays+ is Builder#collections_from_arrays (#told_of), so a message names the Array.
          def initialize(arrays: {})
            @arrays = arrays
          end

          def told_of(facts) = TooManySprites.new(arrays: facts.collections_from_arrays)

          def detect(program)
            console = program.described_console
            most = console.sprite_places
            plan = console.sprite_rows_settled ? SpriteRows.plan(program) { 1 } : SpriteRows.plan_shown_together(program) { 1 }
            return [] if plan.count <= most

            sprites = Stacking.objects_in_draw_order(program)
            settled = console.sprite_rows_settled
            message = plan.busiest.count > most ? busiest_message(plan, sprites, console, settled) : between_message(plan, sprites, most)
            [Finding.new(check: NAME, severity: :error, node: last_counted(plan, sprites), message: message)]
          end

          # Why the sprites are refused, or nil when they fit.
          def refusal_message(program)
            detect(program).first&.message
          end

          private

          # The sprite the finding points at: the one given the last row, or where no row is any
          # sprite's own, the last sprite of the busiest screen.
          def last_counted(plan, sprites)
            return sprites.max_by { |node| plan.rows.fetch(node.name) } unless plan.rows.empty?

            sprites.reverse.find { |node| plan.busiest.names.include?(node.name) }
          end

          # The busiest screen is over by itself: say how its places were spent.
          def busiest_message(plan, sprites, console, settled)
            most = console.sprite_places
            on_screen = sprites.select { |node| plan.busiest.names.include?(node.name) }
            letters, rest = on_screen.partition { |node| node.declared.nil? }
            pooled, declared = rest.partition { |node| SpriteWords.pool?(node) }
            shares = [letters_sentence(letters, console), *pool_sentences(pooled), declared_sentence(declared)].compact
            "#{count_sentence(plan, most, settled)} #{shares.join(' ')}#{between_sentence(plan, sprites)} " \
              "To fix this, use fewer sprites.#{letters_hint(letters, settled)}#{pool_hint(pooled)}"
          end

          # Every screen fits, and the sprites standing between two scenes' are what put the
          # game over: the fix is where they are drawn, not how many there are.
          def between_message(plan, sprites, most)
            names = between_names(plan, sprites)
            "This game needs #{plan.count} places for sprites. A game can keep places for #{most} sprites. " \
              "Each scene fits.#{between_sentence(plan, sprites)} To fix this, put #{names} in a layer " \
              "behind the sprites of every scene, or in a layer in front of all of them."
          end

          # A console that settles rows as the game is built counts every sprite a screen declares
          # (+settled+); any other counts what one pass can show.
          def count_sentence(plan, most, settled)
            scenes = plan.busiest.scenes
            count = plan.busiest.count
            has = settled ? "has #{count} sprites" : "can show #{count} sprites at once"
            return "This game #{has}. A game can keep places for #{most} sprites." if scenes.empty?

            named = scenes.map { |scene| ":#{Modes.strip_scene_prefix(scene)}" }
            opening = if named.one?
                        "The #{named.first} scene #{has}."
                      else
                        together = settled ? "they have #{count} sprites" : "they can show #{count} sprites at once"
                        "The #{named.join(' and ')} scenes are on the screen at the same time. Together #{together}."
                      end
            "#{opening} This count includes the sprites that every scene shows. A game can keep places " \
              "for #{most}. The sprites of two scenes that are not on the screen at the same time use " \
              "the same places, so each scene must fit."
          end

          def between_sentence(plan, sprites)
            return "" unless plan.rows_lost_between.positive?

            " But #{between_names(plan, sprites)} keeps the same places in every scene, and it is drawn " \
              "in front of the sprites of one scene and behind the sprites of another. So those two " \
              "scenes cannot use the same places, and #{plan.rows_lost_between} more places are necessary."
          end

          # The sprites standing between two scenes', by the pictures the game named.
          def between_names(plan, sprites)
            pictures = sprites.select { |node| plan.between.include?(node.name) }
                              .map { |node| node.declared ? ":#{node.declared}" : "letters of text" }.uniq
            pictures.join(", ")
          end

          def letters_sentence(letters, console)
            return nil if letters.empty?

            if console.text_sprite_width
              return "#{letters.size} are text: on a tiled screen, a #{console.title} draws words in sprites of up to " \
                     "#{console.text_sprite_width} pixels and each digit of a number as a sprite."
            end

            "#{letters.size} are letters of text: on a tiled screen, the console draws each " \
              "character as a sprite."
          end

          def pool_sentences(pooled)
            pooled.group_by(&:declared).map do |pool, slots|
              "#{slots.size} are the places of #{Messages::MadeNames.array_words(pool, @arrays) || "pool :#{pool}"}."
            end
          end

          def declared_sentence(declared)
            return nil if declared.empty?

            pictures = declared.map(&:declared).uniq.map { |name| ":#{name}" }
            "#{declared.size} are sprites the game declared (#{pictures.join(', ')})."
          end

          def letters_hint(letters, settled)
            return "" if letters.empty?

            arms = " If two texts never show at the same time, write them as two branches of one `if` or `case`. " \
                   "Then only the longer one counts."
            " For the text, use shorter words. Or draw the text on a `screen :bitmap`, where " \
              "text takes no sprites.#{arms unless settled}"
          end

          def pool_hint(pooled)
            return "" if pooled.empty?

            many = pooled.all? { |node| SpriteWords.array_local(node, @arrays) } ? "an Array" : "a pool"
            " #{many.capitalize} takes one place for each thing it can hold. For #{many}, give it a " \
              "smaller `capacity:`."
          end
        end
      end
    end
  end
end
