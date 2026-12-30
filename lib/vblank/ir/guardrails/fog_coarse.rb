# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about `fog` in a game for the Game Boy Advance that has few colors left for it.
        # Where the screen has no room for the colors between each color and the fog's:
        #
        # > On the Game Boy Advance, the fog will look coarse: things change color in a few big
        # > jumps as they go into it. Fog needs colors between each color and the fog's color, and
        # > smooth fog needs <k> more. The screen shows at most 256 colors, and this game already
        # > uses <n> of them<, and <m> of those only for the light on shapes>. To make the fog
        # > smooth, use fewer colors in pictures<, or give shapes `lit: false`>.
        #
        # Where the game gave the screen its colors and the list lacks the fog's:
        #
        # > On the Game Boy Advance, the fog will not be its color: the screen's `colors:` do not
        # > hold it. So far things fade into the nearest color in the list. To fix this, add the
        # > fog's color to `colors:`.
        #
        # The game builds either way: fog never stops a game that builds without it.
        #
        #--
        # The Advance's screen shows at most 256 colors at once, and its fog is made of colors in
        # that list (IR::Palette::FogFit), so a game that uses most of them leaves it few shades.
        #++
        class FogCoarse
          NAME = :fog_coarse
          PLAIN_NAME = "fog with too few colors to fade smoothly"
          TOPIC = :effects

          def detect(program)
            return [] unless program.described_console.fogs_with_listed_colors

            fogged = program.walk.find { |node| node.kind == :draw_place && node.fog } or return []
            fit = fit_of(program) or return []
            message = fit.missing ? missing_message : coarse_message(fit)
            message ? [Finding.new(check: NAME, severity: :warning, node: fogged, message: message)] : []
          end

          private

          # How the shades came out, or nil where the screen's colors cannot be made at all, which
          # the build refuses in its own words.
          def fit_of(program)
            Palette.build(program, scopes: Modes.resolve(program).buffered_scopes).fog_fit
          rescue Palette::Overflow, Palette::Missing, Palette::Conflict, Modes::Conflict
            nil
          end

          def missing_message
            "On the Game Boy Advance, the fog will not be its color: the screen's `colors:` do not hold it. " \
              "So far things fade into the nearest color in the list. To fix this, add the fog's color to " \
              "`colors:`."
          end

          # Nil where the fog is smooth: the list the game gave is its own choice.
          def coarse_message(fit)
            return if fit.given || (fit.fits && fit.shades >= Palette::FEWEST_SMOOTH_FOG_SHADES)

            lit = fit.light_colors.positive?
            "On the Game Boy Advance, the fog will look coarse: things change color in a few big jumps as " \
              "they go into it. Fog needs colors between each color and the fog's color, and smooth fog " \
              "needs #{fit.smooth_colors} more. The screen shows at most 256 colors, and this game already " \
              "uses #{fit.screen_colors} of them" \
              "#{", and #{fit.light_colors} of those only for the light on shapes" if lit}. To make the fog " \
              "smooth, use fewer colors in pictures#{', or give shapes `lit: false`' if lit}."
          end
        end
      end
    end
  end
end
