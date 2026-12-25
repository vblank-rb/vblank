# frozen_string_literal: true

module VBlank
  module IR
    # The variables a line can read after it has run.
    #
    # A declaration reads for as long as it stands: a sprite, a letter or a number on a tiled
    # screen reads its place, its picture and whether it shows at all as the screen is drawn, after
    # the pass has ended. A light reads its numbers again before every frame. Such a variable is
    # read after its last line, so no part of a build gives its place to another number.
    #
    # Method: our own. It is liveness with the sprites a program declares as uses that never end.
    module LaterReads
      module_function

      # Does +node+ read its numbers after it has run?
      def reader?(node) = node.kind == :shade_outside || (node.kind != :func && node.class.role == :declaration)

      # Every name +reader+, a node #reader? answers for, names: its variables among them.
      def names_in(reader) = reader.walk.flat_map { |node| UnneededCopies.names_in(node) }

      # The names every such line of +program+ reads.
      def of(program) = program.walk.select { |node| reader?(node) }.flat_map { |node| names_in(node) }.to_set
    end
  end
end
