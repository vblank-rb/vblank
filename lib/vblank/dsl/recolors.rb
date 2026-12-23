# frozen_string_literal: true

module VBlank
  module DSL
    # The other colours one sprite can be drawn with, and the writes that pick between them.
    #
    # A sprite and a pool both have this, and they differ only in where the choice is kept:
    # a variable of the sprite's own, or a slot per instance, read by one object each. So
    # the owner hands in the place to write and this works out what to write there.
    #
    # The objects count the lists from 0 in the order they were first named here, and any
    # other number means the sprite's own colours. A set of lists named together — the four
    # steps of a pulse — is kept side by side, so picking one of them by a number the game
    # works out is that number plus where the set starts, rather than a test per list.
    #
    # A list of colours that is told to hold other colours (see Builder::ColorLists#recolor)
    # has one of these too, and it is the same thing one step along: the list is the owner,
    # the sets it can hold are its other colours, and its own are the ones it was declared
    # with.
    class Recolors # :nodoc:
      # What `draw_with` is told for a sprite's own colours.
      OWN = :own

      # How the owner's word reads in an error: the word itself, what the owner was told to do
      # as a sentence says it ("was told to draw_with 3 lists", "was told to hold 3 lists"),
      # and how an example call starts.
      Words = Data.define(:verb, :told, :call)
      DRAW_WITH = Words.new(verb: "draw_with", told: "draw_with", call: "draw_with ")

      # +colors_for+ turns names into the colours they stand for, checked against what is being
      # drawn. Left out it is a sprite's: each name one list, matched by place to the list its
      # pictures were drawn from. A background drawn from several lists hands in its own, where
      # a name is one version of every list at once (see Background#draw_with).
      #
      # +choice_var+ is the variable a single sprite keeps its choice in, nil for a pool, whose
      # choice is a slot per instance.
      def initialize(builder, subject:, poses:, colors_for: nil, words: DRAW_WITH, choice_var: nil)
        @builder = builder
        @choice_var = choice_var
        @told_own = false
        @subject = subject # what the sprite is called in an error
        @poses = poses
        # A sprite's lists are the ones a changing list can stand among, so the build keeps
        # track of who draws with what (see Builder::ColorLists).
        @builder.remember_sprite_recolors(self) if colors_for.nil?
        @sprite = colors_for.nil?
        @across_lists = [] # lists told to stand for every list the poses are drawn from, by a hash
        @colors_for = colors_for || ->(names) { sprite_colors_for(names) }
        @words = words
        @names = []
        @lists = []   # the colours of each of those, checked against the sprite as it was named
        @objects = []
      end

      attr_reader :subject, :poses

      # An object that is drawn with these lists from now on.
      def attach_object(node)
        @objects << node
        node.recolors = @lists
        self
      end

      # Record the write that makes +choice+ (a variable, or a pool's field) name what +which+
      # names: one list, one of a set picked by +showing+, or the sprite's own colours.
      def draw_with(choice, which, showing)
        write_choice(choice, requested_lists!(which, showing), showing)
      end

      # The number the objects count the list +which+ by, checked as #draw_with checks it, with no
      # write of a choice: for a sprite drawn with the list from power-on, whose choice starts there
      # (HardwareSprite#draw_with_from_power_on).
      def number_of_list(which) = list_offset_for(requested_lists!(which, nil))

      # The same, for names already checked: nil for the own colours, or the names in order.
      # +choice+ is the game's own variable.
      def write_choice(choice, names, showing)
        if names.nil?
          @told_own = true
          choice.write_value IR::Build::NO_RECOLOR
        else
          start = list_offset_for(names)
          if showing.nil?
            choice.write_value start
          else
            write_picked_list(choice, count: names.length, start: start, showing: showing)
          end
        end
      end

      # Which lists a call named, checked before anything is written. nil is the own colours.
      def requested_lists!(which, showing)
        if which == OWN
          return nil if showing.nil?

          raise ArgumentError,
                "#{@subject} was told to #{@words.told} :#{OWN} and showing:. showing: picks one of several lists, " \
                "and :#{OWN} is not a list. Leave out showing:."
        end
        return [which] if which.is_a?(Symbol) && showing.nil?

        return [list_for_every_pose_list!(which, showing)] if @sprite && which.is_a?(Hash)

        if which.is_a?(Symbol)
          raise ArgumentError,
                "#{@subject} was told to #{@words.told} :#{which} and showing:, but that names one list. " \
                "showing: picks between several, so give it a list: #{@words.call}[:#{which}, :other], showing: ..."
        end
        unless which.is_a?(Array) && !which.empty? && which.all?(Symbol)
          raise ArgumentError,
                "#{@subject} was told to #{@words.told} #{which.inspect}. #{@words.verb} needs the name of a list of " \
                "colors, a list of those names, or :#{OWN}."
        end
        return which unless showing.nil?

        raise ArgumentError,
              "#{@subject} was told to #{@words.told} #{which.length} lists of colors and nothing to pick " \
              "between them. Say which one with showing:, like #{@words.call}[:#{which.first}, ...], showing: step."
      end

      # Counts the lists +names+ in this order, with no write of a choice: for a background that
      # is written with another's number (Background#follow_shared_colors!).
      def register_steps(names) = list_offset_for(names)

      # Is this drawn with the list of colours called +name+?
      def draws_with?(name) = @names.include?(name)

      # Every list named here so far, each once.
      def names = @names.uniq

      # Every list named here, in the order the objects count them from 0: a list named in two
      # sets is there twice, as it is counted.
      def names_by_number = @names.dup

      # The scenes the objects drawn with these lists belong to, nil standing for none.
      def scenes = @objects.map(&:scene).uniq

      # Drawn with the changing list +name+ for good, when that is what the game wrote: a single
      # sprite only ever told `draw_with name`, never `:own` or another list, and its pictures
      # drawn in +name+'s own colours (+drawn_in_list+ asks that of a picture). Its colours are
      # then the list's whatever the game sets when, so it is told so from power-on (its choice
      # set at boot), and each object names which list it follows: a target whose sprites and
      # backgrounds share one table of colours keeps no place in it for the sprite's own
      # colours, which are the list's. Anything else drawn with the list is left as it was.
      #
      # Hands back the statement that sets the choice at boot, nil for a sprite left as it was.
      def follow_changing_list_for_good(name, drawn_in_list)
        return unless @choice_var && !@told_own && @names == [name] && @poses.all?(&drawn_in_list)

        @objects.each { |node| node.follows = name }
        IR::Build.set(@choice_var, IR::Build.int(0))
      end

      # From now on the objects hold a name where they held the colours of a list in +held+,
      # which maps a list's name to the changing list it is drawn through: itself, for a list
      # told to `recolor`, or the shared list it takes turns in (see
      # Builder::ColorLists#colors_in_use). What such a list holds is settled as the game runs,
      # so the colours it was declared with are not what the object is drawn in. Called once
      # the whole program is declared, when it is known which lists change.
      def name_changing_lists!(held)
        @lists = @lists.each_with_index.map { |list, at| held.fetch(@names[at], list) }
        @objects.each { |node| node.recolors = @lists }
      end

      private

      # A hash naming one list for every list the poses are drawn from (`{ warm: :white, cold: :white }`),
      # checked by the builder (Builder::Images#list_for_every_pose_list!): that list, which is then
      # checked against each pose's own list rather than one list all the poses share.
      def list_for_every_pose_list!(lists, showing)
        name = @builder.list_for_every_pose_list!(lists, poses: @poses, showing: showing, subject: @subject)
        @across_lists << name
        name
      end

      # The colours of the lists +names+, checked against the poses as a sprite's other lists are.
      def sprite_colors_for(names)
        if names.all? { |name| @across_lists.include?(name) }
          @builder.colors_to_draw_across_lists(names, poses: @poses, subject: @subject)
        else
          @builder.colors_to_draw_with(names, poses: @poses, subject: @subject)
        end
      end

      # Where +names+ sit side by side among the lists, adding them at the end when they do not.
      def list_offset_for(names)
        found = (0..(@names.length - names.length)).find { |at| @names[at, names.length] == names }
        return found if found

        at = @names.length
        @lists += @colors_for.call(names)
        @names.concat(names)
        @objects.each { |node| node.recolors = @lists }
        at
      end

      # One of a set of +count+ lists starting at +start+, picked by +showing+. A number
      # outside the set is the sprite's own colours, which is what a value that has run off
      # the end should look like.
      def write_picked_list(choice, count:, start:, showing:)
        @builder.write_picked_choice(choice, count: count, start: start, showing: showing,
                                             outside: IR::Build::NO_RECOLOR, subject: @subject,
                                             verb: "#{@words.told} a list")
      end
    end
  end
end
