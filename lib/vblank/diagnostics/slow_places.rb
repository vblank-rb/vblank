# frozen_string_literal: true

module VBlank
  module Diagnostics
    # The `draw_place` lines a console's faster way of drawing places does not take, each with
    # why, for somebody looking at where a frame's time goes. A program that draws every place
    # the faster way, and a cartridge of a console with one way only, tells nothing.
    module SlowPlaces
      WORDS = Ractor.make_shareable({
        faces: "It draws a list of faces (`faces:`).",
        pack: "Its place is read from a data pack with `faces_used:`.",
        lit: "It is drawn lit. Give it `lit: false` to draw it the faster way.",
        perspective: "It is drawn in perspective. Give it `perspective: :none` to draw it the " \
                     "faster way.",
        points: "Its place has too many points.",
        numbers: "A face names a point or a picture that the place does not have. Check the " \
                 "data that the pack unpacks.",
        near: "Its `near:` is too near. A farther `near:` draws it the faster way."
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
          line.reasons.each { |reason| printer.puts("    #{words(reason, line)}") }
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

      def words(reason, line)
        return WORDS.fetch(reason) unless reason == :size

        "Its place is too big. At this `near:`, a point can be #{line.reach} from the middle " \
          "of the place. A farther `near:` takes a bigger place."
      end
    end
  end
end
