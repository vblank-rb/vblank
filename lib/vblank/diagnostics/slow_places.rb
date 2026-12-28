# frozen_string_literal: true

module VBlank
  module Diagnostics
    # The `draw_place` lines a console's faster way of drawing places does not take, each with
    # why, for somebody looking at where a frame's time goes. A program that draws every place
    # the faster way, and a cartridge of a console with one way only, tells nothing.
    module SlowPlaces
      WORDS = Ractor.make_shareable({
        pack: "Its place is read from a data pack with `faces_used:`.",
        points: "Its place has too many points.",
        point_lights: "The game adds items to its point lights, or takes items from them. Set " \
                      "them by point (`point_lights[point] = value`) to draw it the faster way.",
        in_run: "Its faces are sorted with the faces of other shapes, which the faster way does " \
                "not do yet. Give it `sorted: false` to draw it the faster way.",
        numbers: "A face names a point or a picture that the place does not have. Check the " \
                 "data that the pack unpacks.",
        size: "Its place is too big. A point can be 128 from the middle of the place. " \
              "Declare it as two or more places to draw it the faster way."
      })

      module_function

      def render(rom, printer)
        lines = lines_of(rom)
        return if lines.empty?

        noun = lines.length == 1 ? "line" : "lines"
        printer.puts("places drawn the slower way: #{lines.length} #{noun}")
        lines.each do |line|
          where = HiddenVariables.place(line.source)
          printer.puts("  #{where}  #{HiddenVariables.line_text(line.source)}")
          line.reasons.each { |reason| printer.puts("    #{WORDS.fetch(reason)}") }
        end
        printer.puts("")
      end

      # The same list as data, for `rom.profile(format: :json)`; nothing for a cartridge with no
      # faster way.
      def as_json(rom)
        return {} unless rom.respond_to?(:slow_place_lines)

        lines = lines_of(rom).map do |line|
          { at: HiddenVariables.place(line.source), line: HiddenVariables.line_text(line.source),
            why: line.reasons.map(&:to_s) }
        end
        { slow_places: lines }
      end

      def lines_of(rom) = rom.respond_to?(:slow_place_lines) ? rom.slow_place_lines : []
    end
  end
end
