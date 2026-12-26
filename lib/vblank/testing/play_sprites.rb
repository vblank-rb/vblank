# frozen_string_literal: true

module VBlank
  module Testing
    # `assert_shown` and `refute_shown` for a play (Testing::Play): a sprite by the name the game
    # gave it, where it is and which picture it shows.
    #
    # A sprite is shown where the game draws it now and a pixel of its picture that is not
    # see-through lands on the screen. It is still shown behind a background, under a fade and
    # under another sprite. It is not shown where a shut iris or all the dark of a light leaves
    # nothing to see, nor under a layer that hides sprites: a status bar with `covers_sprites`,
    # or a background with `alone: :without_sprites`. Its place is where the top left of its
    # picture is on the screen, which with `camera` is not its `x` and `y`.
    module PlaySprites
      # The places or the sprites a failure lists before it says how many are left.
      SPRITES_LISTED = 8

      # A sprite the game calls +name+ is on the screen, at +at+ ([x, y]) and showing +picture+
      # where those are given.
      def assert_shown(name, msg = nil, at: nil, picture: nil)
        rows = sprites_to_look_for(:assert_shown, name, at: at, picture: picture)
        return pass if rows.any? { |row| row.seen && sprite_matches?(row, at, picture) }

        flunk(message(msg, "") { why_sprite_not_shown(name, rows, at, picture) })
      end

      # No sprite the game calls +name+ is on the screen, or none at +at+ showing +picture+ where
      # those are given.
      def refute_shown(name, msg = nil, at: nil, picture: nil)
        rows = sprites_to_look_for(:refute_shown, name, at: at, picture: picture)
        found = rows.find { |row| row.seen && sprite_matches?(row, at, picture) }
        return pass unless found

        flunk(message(msg, "") do
          "The sprite #{name.inspect} is shown at (#{found.x}, #{found.y}) with the picture " \
            "#{found.picture.inspect}, and it must not be."
        end)
      end

      private

      # The sprites called +name+ that the game draws now. An ask that could never be answered is
      # refused, so that `refute_shown` of a wrong name does not pass.
      def sprites_to_look_for(step, name, at:, picture:)
        running_play(step)
        unless name.is_a?(Symbol)
          raise ArgumentError, "`#{step}` takes a sprite's name, a Symbol, such as `#{step} :hero`. " \
                               "It was given #{name.inspect}."
        end
        unless at.nil? || (at.is_a?(Array) && at.size == 2 && at.all?(Integer))
          raise ArgumentError, "`at:` is a place on the screen, such as `at: [120, 80]`. It was given #{at.inspect}."
        end

        pictures = sprite_pictures
        refuse_unknown_sprite!(name, pictures)
        refuse_painted_sprite!(name, pictures)
        refuse_unknown_picture!(name, picture, pictures.fetch(name)) unless picture.nil?
        placed_by_declared_name.select { |row| row.name == name }
      end

      # The sprites placed now, each under the name its author declared it by.
      def placed_by_declared_name
        names = declared_names_by_object
        game.placed_sprites.map { |row| row.with(name: names.fetch(row.object, row.name)) }
      end

      # The object's name in the program => the name of the sprite its author declared. An object
      # of none, such as one thing of an Array drawn as sprites, keeps the program's name for it.
      def declared_names_by_object
        @running_play.sprite_objects.flat_map { |name, objects| objects.map { |object| [object, name] } }.to_h
      end

      # The name of each sprite of the game played => the pictures it can show, nil for a sprite
      # that is painted into the picture and not drawn as a sprite. Made once for each game.
      def sprite_pictures
        program = @running_play.program
        @sprite_pictures ||= {}.compare_by_identity
        @sprite_pictures[program] ||= begin
          names = declared_names_by_object
          drawn = program.walk.select { |node| node.kind == :object && node.declared }
                         .group_by { |node| names.fetch(node.name, node.declared) }
          pictures = @running_play.sprite_objects.keys.to_h { |name| [name, nil] }
          pictures.merge(drawn.transform_values { |objects| objects.flat_map(&:poses).uniq })
        end
      end

      def refuse_unknown_sprite!(name, pictures)
        return if pictures.key?(name)

        if pictures.empty?
          raise ArgumentError, "This game has no sprite #{name.inspect}, and no sprite of any other name. A picture " \
                               "drawn with `blit` is not a sprite. To check it, use `game.screenshot`."
        end

        close = DidYouMean::SpellChecker.new(dictionary: pictures.keys.map(&:to_s)).correct(name.to_s)
        hint = close.empty? ? "" : " The closest name is :#{close.first}."
        raise ArgumentError, "This game has no sprite #{name.inspect}.#{hint} " \
                             "Its sprites are #{listed_names(pictures.keys)}."
      end

      def refuse_painted_sprite!(name, pictures)
        return if pictures.fetch(name)

        raise ArgumentError, "The sprite #{name.inspect} is painted into the picture of a `screen :bitmap`, so a test " \
                             "cannot tell where it is or if it shows. To check it, read the game's state with " \
                             "`game[...]`, or use `game.screenshot`."
      end

      def refuse_unknown_picture!(name, picture, pictures)
        return if pictures.include?(picture)

        # A picture cut from a file has a name the framework made, which the author never wrote.
        if pictures.any? { |each| each.to_s.start_with?("__") }
          raise ArgumentError, "The pictures of #{name.inspect} come from a file and have no names, so `picture:` " \
                               "cannot name one. To check which one shows, read the game's state with `game[...]`."
        end

        raise ArgumentError, "The sprite #{name.inspect} has no picture #{picture.inspect}. " \
                             "Its pictures are #{listed_names(pictures)}."
      end

      def sprite_matches?(row, at, picture)
        (at.nil? || at == [row.x, row.y]) && (picture.nil? || picture == row.picture)
      end

      def why_sprite_not_shown(name, rows, at, picture)
        seen = rows.select(&:seen)
        return sprite_not_seen_message(name, rows) if seen.empty?

        if picture && seen.none? { |row| row.picture == picture }
          return "The sprite #{name.inspect} shows the picture #{seen.first.picture.inspect}, not " \
                 "#{picture.inspect}. It is at #{listed_places(seen)}."
        end

        showing = " with the picture #{picture.inspect}" if picture
        with_picture = picture ? seen.select { |row| row.picture == picture } : seen
        "The sprite #{name.inspect}#{showing} is not at (#{at[0]}, #{at[1]}). It is at #{listed_places(with_picture)}."
      end

      def sprite_not_seen_message(name, rows)
        lines = if rows.empty?
                  ["The sprite #{name.inspect} is not drawn now: it is hidden, or this screen does not have it."]
                else
                  ["The sprite #{name.inspect} is drawn at #{listed_places(rows)}, and no pixel of it can be seen " \
                   "on the screen, which is #{game.screen_width} by #{game.screen_height}."]
                end
        lines << "A painted screen is up, which shows no sprites." if game.sprite_layer_off?
        if rows.any?(&:covered)
          lines << "Something hides it: a shut iris or the dark of a light, a status bar with " \
                   "`covers_sprites`, or a background with `alone: :without_sprites`."
        end

        on_screen = placed_by_declared_name.select(&:seen).filter_map(&:name).uniq
        lines << if on_screen.empty?
                   "No sprite is on the screen now."
                 else
                   "The sprites on the screen now: #{listed_names(on_screen)}."
                 end
        lines.join("\n")
      end

      def listed_names(names) = listed(names.map(&:inspect), ", ")

      def listed_places(rows) = listed(rows.sort_by { |row| [row.y, row.x] }.map { |row| "(#{row.x}, #{row.y})" }, " and ")

      def listed(words, joint)
        more = words.size - SPRITES_LISTED
        return words.join(joint) unless more.positive?

        "#{words.first(SPRITES_LISTED).join(', ')} and #{more} more"
      end
    end
  end
end
