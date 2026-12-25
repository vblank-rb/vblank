# frozen_string_literal: true

module VBlank
  module IR
    # The lines of words a console draws in sprites wider than a letter
    # (Builder::Text#draw_text_in_wide_sprites), and a way back to a sprite for each letter for a
    # build with no room for the lines' pictures.
    module TextLines
      # One line still drawn in wide sprites: its number, its sprites (the first holds the letters)
      # and the scene it is declared in, or nil.
      Line = Data.define(:number, :sprites) do
        def scene = sprites.first.scene

        # How many letters it has.
        def length = sprites.first.words.fetch(1).length
      end

      # Every line of +program+ still drawn in wide sprites, in the order declared.
      def self.joined(program)
        by_number = program.walk.select { |node| node.kind == :object && node.words&.first }.group_by { |node| node.words.first }
        by_number.map { |number, sprites| Line.new(number: number, sprites: sprites) }
      end

      # A copy of +program+ that draws each line whose number is in +numbers+ a letter at a time.
      #
      # Its wide sprites are taken out and a sprite for each letter put where the first was, in
      # every list of what a frame draws too. What a build of the copy draws is what the
      # interpreter plays the copy with, so the checked run of that build sees the same sprites.
      def self.split(program, numbers)
        copy = program.copy
        drawn = {} # a wide sprite's name => the names drawn in its place
        joined(copy).select { |line| numbers.include?(line.number) }.each do |line|
          first = line.sprites.first
          letters = letters_of(first)
          parent = first.parent
          at = parent.children.index { |child| child.equal?(first) }
          parent.children.delete_if { |child| line.sprites.any? { |sprite| sprite.equal?(child) } }
          letters.each_with_index { |letter, offset| parent.insert_child(at + offset, letter) }
          line.sprites.each { |sprite| drawn[sprite.name] = [] }
          drawn[first.name] = letters.map(&:name)
        end
        copy.walk.select { |node| node.kind == :present_objects }.each do |node|
          node.names = node.names.flat_map { |name| drawn.fetch(name, [name]) }
        end
        program.written? ? copy.mark_written! : copy
      end

      # A sprite for each letter of the line whose first wide sprite is +first+, shown when it is.
      def self.letters_of(first)
        first.words.fetch(1).each_with_index.map do |(x, poses), at|
          letter = Build.object(:"#{first.name}_#{at}", poses: poses, pose: first.pose.copy, x: x, y: first.y.copy,
                                                        active: first.active.copy, scene: first.scene, layer: first.layer,
                                                        words: [nil])
          letter.source = first.source
          letter
        end
      end
      private_class_method :letters_of
    end
  end
end
