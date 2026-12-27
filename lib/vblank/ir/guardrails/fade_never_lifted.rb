# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a screen faded all the way out and never brought back:
        #
        # > This game fades the screen fully to <color> and never fades back. <What still
        # > shows.> To fix this, use `fade :<color>, 0` when the fade is finished. For a fade
        # > over time, move a variable from 0 to 100 and give it to `fade`.
        #
        # What still shows is, for a fade over the whole screen:
        #
        # > A full fade covers everything, so the screen stays one flat color and the game is
        # > not visible behind it. Anything drawn after the fade is covered too.
        #
        # And for a fade kept under a layer (`under:`):
        #
        # > A full fade under :<layer> covers everything behind that layer, so the game is
        # > not visible. Only :<layer> and what is in front of it still show.
        #
        # The game still runs and draws everything, but nothing shows through a full fade, so
        # the screen is one flat color. The usual way in is to fade out for a change of scene
        # and forget to fade back in. Add `fade :<color>, 0` where the new scene starts. A fade
        # whose amount the game works out as it runs is not warned about.
        #
        # A written `by:` or `back_by:` is judged the same way, by how much of a channel's 31 steps
        # it leaves faded: `by: 31` and `back_by: 0` are a full fade, `by: 0` and `back_by: 31`
        # lift it.
        #
        #--
        # A screen faded all the way out and never brought back.
        #
        # A full fade blends every layer completely into one color, so nothing shows
        # through it — not the game, not a sprite, not text drawn afterwards. The
        # picture is all still there underneath, which is exactly what makes this hard
        # to spot: the program runs correctly and draws everything it meant to, and the
        # screen is a flat color. It is the classic silent black screen, and the usual
        # way in is to fade out for a scene change and forget the fade back in.
        #
        # Only a fade whose amount is a plain number is judged. A fade driven by a
        # variable is how a fade over time is written, and where it ends up is not
        # knowable here, so those programs are left alone.
        #++
        class FadeNeverLifted
          NAME = :fade_never_lifted
          PLAIN_NAME = "a fade never lifted"
          TOPIC = :effects

          # The amount at which nothing shows through at all. Below this something of
          # the picture survives, and a permanently dimmed screen is a style choice
          # rather than a bug.
          FULL = 100

          def detect(program)
            fades = program.each.select { |node| node.kind == :fade }
            return [] if fades.empty?

            amounts = fades.map { |node| amount_of(node) }
            return [] if amounts.any?(&:nil?)  # a fade the game computes — unknowable
            return [] if amounts.any?(&:zero?) # something does bring it back
            return [] unless amounts.max >= FULL

            [Finding.new(check: NAME, severity: :warning, message: message(fades.last),
                         node: fades.last)]
          end

          private

          def message(node)
            color = node.toward
            lift, most, given = fix_words(node)
            "This game fades the screen fully to #{color} and never fades back. " \
              "#{coverage_sentence(node)} To fix this, use `fade :#{color}, #{lift}` when the fade " \
              "is finished. For a fade over time, move a variable from 0 to #{most} and give " \
              "it to #{given}."
          end

          # What lifts +node+'s fade, the far end of a fade over time of its kind, and what that
          # variable is given to.
          def fix_words(node)
            case node.channel_direction
            when :by then ["by: 0", Graphics::Color::CHANNEL_STEPS, "`by:`"]
            when :back_by then ["back_by: 31", Graphics::Color::CHANNEL_STEPS, "`back_by:`"]
            else ["0", FULL, "`fade`"]
            end
          end

          # A fade placed in the stack is still this bug, and the screen it leaves is not
          # the same one — the kept layer is still there, floating over a game that is
          # gone. Say the one that happened, or the reader looks for a flat screen and
          # sees their HUD.
          def coverage_sentence(node)
            unless node.under
              return "A full fade covers everything, so the screen stays one flat color " \
                     "and the game is not visible behind it. Anything drawn after the " \
                     "fade is covered too."
            end

            "A full fade under :#{node.under} covers everything behind that layer, so the " \
              "game is not visible. Only :#{node.under} and what is in front of it still show."
          end

          # The fade's amount when it is a plain number, or nil when the game works it
          # out as it runs.
          def amount_of(node)
            value = node.amount
            return nil unless value.is_a?(Node) && value.kind == :int
            direction = node.channel_direction
            return percentage_of_channel_fade(direction, value.value) if direction

            # A fraction is still a percentage.
            node.fraction_bits ? value.value.fdiv(1 << node.fraction_bits) : value.value
          end

          # A written `by:` or `back_by:` as this check needs it, by how many of the 31 steps it
          # leaves faded: none lifts the fade and all of them is all the way.
          def percentage_of_channel_fade(direction, number)
            faded = direction == :back_by ? Graphics::Color::CHANNEL_STEPS - number : number
            return FULL if faded >= Graphics::Color::CHANNEL_STEPS

            faded <= 0 ? 0 : 1
          end
        end
      end
    end
  end
end
