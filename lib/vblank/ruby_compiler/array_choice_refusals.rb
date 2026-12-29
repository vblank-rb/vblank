# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The refusals of a call on a written-out Array with an item that is one of several objects, or
    # nil on some passes, mixed into Walk. Each tells what the item can hold here, the lines of the
    # game that give it that (GivenLines), and a way to write the line that the compiler builds.
    module ArrayChoiceRefusals
      GIVING_LINES_NAMED = 3 # Lines a refusal names before it only counts the others

      private

      # Refuses `[name, 1].compact`, of +items+, where the one at +at+ is nil on some passes.
      def refuse_unsure_compact!(node, items, at)
        name = item_name(node.receiver, items, at)
        refuse_not_built_with_fix!(node, "`compact` of an Array with an item that is nil on some passes#{" (#{name})" if name}",
                                   why: ["The answer then has a different size from pass to pass.", *item_words(node.receiver, items, at, nil_only: true)].join(" "),
                                   fix: "To fix this, #{fix_without_compact(items, at, name)}")
      end

      # The way that builds in place of `compact`. An Array of objects is walked with its nil in it;
      # one of Strings or Symbols that holds nil is not built, so its item is tested by name.
      def fix_without_compact(items, at, name)
        return "do not use `compact`. Walk the Array, and use `if` to test each item for nil before you use it." if choice_of(item_value(items[at]))

        "test #{name || 'that item'} for nil first, and make the Array without `compact` in each case."
      end

      # Refuses the call of +name+ that +node+ makes on +receiver+ with +arguments+, where one of
      # them is an Array with such an item. A line that assigns as it calls (`list += [w]`) has no
      # nodes of its own for what it hands on.
      def refuse_arrays_with_choices!(node, name, receiver, arguments)
        written = node.is_a?(Prism::CallNode) ? [node.receiver, *node.arguments&.arguments] : []
        [receiver, *arguments].each_with_index do |given, index|
          items = given.is_a?(Walk::PlayedArray) ? given.items : given
          next unless items.instance_of?(Array) && items.any? { |item| choice_of(item_value(item)) }

          nil_at = items.index { |item| may_be_nil?(item_value(item)) } if name == :compact
          nil_at ? refuse_unsure_compact!(node, items, nil_at) : refuse_choices!(node, items, written: written[index], name: name)
        end
      end

      # Refuses the call +node+ makes on +items+, one of which is one of several objects. The node
      # +written+ gives the items, and +name+ is the method.
      def refuse_choices!(node, items, written: node.receiver, name: node.is_a?(Prism::CallNode) ? node.name : :[])
        what = "`#{name}` on an Array with one of several objects in it"
        at = items.index { |item| choice_of(item_value(item)) }
        held = item_words(written, items, at) if at
        refuse_not_built!(node, what) unless held
        refuse_not_built_with_fix!(node, what, why: held, fix: "To fix this, #{fix_without_choices(node, name)}")
      end

      def fix_without_choices(node, name)
        one_index = node.is_a?(Prism::CallNode) && node.arguments&.arguments&.one?
        return "write all the items in one Array, as in `[a, b]`, and do not use `+`." if name == :+
        return "test the number with `if` or `case`, and use one item by its own name in each case." if %i[[] at fetch].include?(name) && one_index

        "use each item by its own name, and do not use the Array."
      end

      def item_value(item) = item.is_a?(Order::Taken) ? item.value : item

      # What the item at +at+ of +items+, which the node +written+ gives, can hold, and the lines
      # that give it that, or nil where the build does not know what it holds.
      def item_words(written, items, at, nil_only: false)
        value = item_value(items[at])
        choice = choice_of(value)
        held = choice ? choice_words(choice) : words_beside_nil(value)
        return if held.empty?

        held = ["nil", *held] if may_be_nil?(value)
        held = [held[0..-2].join(", "), held.last].reject(&:empty?).join(" or ")
        ["#{item_name(written, items, at) || 'An item of the Array'} can hold #{held} here.", *(lines_words(value, choice, nil_only: nil_only) if choice)].join(" ")
      end

      # What +choice+ can be, each with its article: ["a sprite", "a Door"], or
      # ["one of 2 sprites"].
      def choice_words(choice)
        kinds = choice.members.map { |each| Kinds::Variable.kind_words(each.kind) }.uniq
        return kinds unless kinds.one? && choice.members.size > 1 && !choice.rooms?

        ["one of #{choice.members.size} #{plural(kinds.first)}"]
      end

      # +words+, a kind with its article, as several of it: "a sprite" gives "sprites", and a class
      # of the game keeps its name as it is written, "a Door" giving "Door objects".
      def plural(words)
        noun = words.sub(/\Aan? /, "")
        return "Hashes" if noun == "Hash"

        noun.match?(/\A[A-Z]/) ? "#{noun} objects" : noun.sub(/\A\w+/) { |word| "#{word}s" }
      end

      # What +value+, which may be nil and is no Choice, can be where it is not nil. Empty where the
      # build does not know.
      def words_beside_nil(value)
        return ["a String"] if words?(value)
        return ["values of more than one kind"] if mixed?(value)
        return [] unless or_nil?(value)

        case value.kind
        when :flag then %w[true false]
        when :number then ["a whole number"]
        when :object, :made then value.object_kinds.map { |kind| Kinds::Variable.kind_words(kind) }
        else [*Kinds::Variable::KIND_WORDS[value.kind]]
        end
      end

      def lines_words(value, choice, nil_only:)
        given = choice.source ? @builder.choices.given_lines.of(choice.source) : []
        lines = given.reject { |line| nil_only && !line.gives_nil }.map(&:line).uniq
        lines.unshift(setup_nil_line(choice.source)).compact! if or_nil?(value) && given.none?(&:gives_nil)
        return ("It holds nil until a line gives it an object." if nil_only) if lines.empty?

        more = lines.size - GIVING_LINES_NAMED
        lines = [*lines.first(GIVING_LINES_NAMED), "#{more} more"] if more.positive?
        "#{nil_only ? 'The nil comes' : 'These values come'} from #{[lines[0..-2].join(', '), lines.last].reject(&:empty?).join(' and ')}."
      end

      # The line above the game loop that starts the place at +site+ with nil, or the place whose
      # value it is given, or nil where there is none.
      def setup_nil_line(site)
        name = @builder.choices.given_lines.name_started_as_nil(site) or return
        line = @builder.setup_nil_source(name)
        File.basename(line) if line
      end

      # The item at +at+ of +items+, which the node +written+ gives, as the game wrote it, or the
      # name of the place it was read from, or nil where neither has one.
      def item_name(written, items, at)
        elements = written.elements if written.is_a?(Prism::ArrayNode) && written.elements.size == items.size
        return "`#{elements[at].slice}`" if elements && !elements[at].is_a?(Prism::SplatNode)

        value = item_value(items[at])
        name = GivenLines.place_name(choice_of(value)&.source)
        "`#{name}`" if name
      end
    end
  end
end
