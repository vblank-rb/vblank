# frozen_string_literal: true

require "set"

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error for a `blit` of a name that is no picture of the game:
        #
        # > `blit` names no picture of the game: :shp. Did you mean :ship?
        #
        # To fix this, give the game an `image` of that name, or write the name of one it has.
        #
        #--
        # Asked of the finished program, not at the verb: a picture can be made below the line that
        # draws it, so only the whole tree says which names there are. The other verbs that take
        # a picture's name look it up at their own line.
        #++
        class PictureUnknown
          NAME = :picture_unknown
          PLAIN_NAME = "a picture that is not there"
          TOPIC = :sprites

          def detect(program)
            pictures = picture_names(program)
            program.each.filter_map do |node|
              next unless node.kind == :blit && !pictures.include?(node.name)

              Finding.new(check: NAME, severity: :error, message: message(node.name, pictures), node: node)
            end
          end

          private

          # The names a `blit` can draw: the images, the pictures painted from a list, and the
          # poses drawn from sprite tiles.
          def picture_names(program)
            program.each.with_object(Set.new) do |node, names|
              case node.kind
              when :bitmap, :tile_pose then names << node.name
              when :tile_run then names.merge(node.picture ? [node.picture] : node.tiles)
              end
            end
          end

          def message(name, pictures)
            known = pictures.map(&:to_s).reject { |each| each.start_with?("_") }.sort
            meant = DidYouMean::SpellChecker.new(dictionary: known).correct(name.to_s).first
            "`blit` names no picture of the game: #{name.inspect}.#{" Did you mean :#{meant}?" if meant} To fix this, " \
              "give the game an `image` of that name, or write the name of one it has."
          end
        end
      end
    end
  end
end
