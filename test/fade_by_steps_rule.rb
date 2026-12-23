# frozen_string_literal: true

require "test_helper"

# The rule of `fade ..., by:` and `back_by:`, worked out from the colours, for every test that holds
# a picture to it. A file that includes it gives +console+, the console the picture is shown on.
module FadeByStepsRule
  include SharedConstants

  TOP = 31

  # The rule, for one channel +c+: `by:` walks c toward the far end, `back_by:` walks the far end
  # back toward c. Each stops where it was going.
  private def ruled(channel, kind, n)
    n = n.clamp(0, TOP)
    case kind
    when :white_by then [channel + n, TOP].min
    when :white_back then [TOP - n, channel].max
    when :black_by then [channel - n, 0].max
    when :black_back then [n, channel].min
    end
  end

  # +color+ as the console shows it: cut to the bits its description says it keeps.
  private def shown(color) = VBlank::Console.described(console).shown(color)

  private def color_of(rgb, kind, n)
    r, g, b = rgb.map { |c| kind ? ruled(c, kind, n) : c }
    shown(r | (g << 5) | (b << 10))
  end
end
