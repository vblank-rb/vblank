# frozen_string_literal: true

module VBlank
  module Playthroughs
    # Why a value cannot be read by name, in words for the test that asked.
    class Unreadable < ArgumentError; end

    # A copy of an object of a running game, read by the names its author gave its fields, as the
    # game's own code reads them: `game[:play].pointer.square`. It is made by KeptReader. It is a
    # BasicObject so that a field named as a method of Object is (`display`, `method`) still reads.
    #
    # ### Which reads are equal
    #
    # Two reads of one moment of one play are equal when they are of one object of the game, as
    # Ruby's `==` of an object asks. No other two reads are compared: a copy cannot tell whether
    # two moments hold one object, so `==` is refused. A class with an `==` of its own is not
    # compared either, since a test cannot run the game's method on a copy.
    class KeptState < BasicObject
      # The fields named +names+, whose values +fields+ holds once the read is done. +klass+ is the
      # object's class, or nil where it has none that can be found. The names of +trail+ lead to
      # it, and +identity+ tells it from every other object of the +moment+ it was read at.
      def initialize(fields, names, klass, trail, moment, identity)
        @fields = fields
        @names = names
        @klass = klass
        @trail = trail
        @moment = moment
        @identity = identity
      end

      # The value of the field +name+: as written, or the instance variable of that name. A `?`
      # name answers as the call of that name does.
      def [](name) = name.to_s.end_with?("?") ? method_missing(name.to_sym) : read_field(name)

      def []=(name, _value)
        refuse_write!(name)
      end

      # A field read as the game's own code reads it, `play.state`: the names are the author's, so
      # no method can be written for them ahead. A method of the class that does more than read its
      # field is refused.
      def method_missing(name, *arguments, &block)
        refuse_write!(name.to_s.chomp("=")) if name.to_s.match?(/\A[a-z_]\w*=\z/i)
        return super unless name.to_s.match?(/\A[a-z_]\w*\??\z/i)

        field = field_asked(name)
        # A failed `assert_same` shows each object's number, which is no field of the game's.
        return __id__ if name == :object_id && !field

        refuse_method!(name) if GameMethod.computes?(@klass, name)
        refuse_arguments!(name) if field && (!arguments.empty? || block)
        read_field(field || name)
      end

      def respond_to_missing?(name, include_private = false) = respond_to?(name, include_private) || super

      def respond_to?(name, _include_private = false)
        !GameMethod.computes?(@klass, name.to_sym) && !field_asked(name.to_sym).nil?
      end

      # It stands for an object, so it is not nil: an assertion that asks says so.
      def nil? = false

      def class = field_read_by?(:class) ? self[:class] : @klass || KeptState

      def is_a?(kind) = !!((@klass || KeptState) <= kind)
      alias kind_of? is_a?

      def instance_of?(kind) = (@klass || KeptState).equal?(kind)

      def ==(other)
        return true if equal?(other)
        return false unless KeptState === other

        refuse_own_equality!(:==)
        refuse_other_moment! unless @moment == other.kept_moment
        @identity == other.kept_identity
      end
      alias eql? ==

      # What `uniq` and a Hash's keys ask first. It is the same for every read of one class, so
      # they go on to ask +eql?+, which refuses two reads of different moments.
      def hash
        return self[:hash] if field_read_by?(:hash)

        refuse_own_equality!(:hash)
        kept_class_name.hash
      end

      def inspect
        return self[:inspect] if field_read_by?(:inspect)

        shown = @names.map { |name| "#{name.to_s.delete_prefix('@')}=#{Playthroughs.brief(@fields[name])}" }
        "#<#{kept_class_name}#{shown.map { |each| " #{each}" }.join}>"
      end

      def to_s = field_read_by?(:to_s) ? self[:to_s] : inspect

      # ### Asked by a comparison of two reads

      def kept_moment = @moment
      def kept_identity = @identity
      def kept_class = @klass
      def kept_fields = @fields
      def kept_class_name = @klass&.name || "object"

      # A class's own +name+, `==` or `hash`, is game code, which a copy cannot run.
      def refuse_own_equality!(name)
        return unless GameMethod.computes?(@klass, name)

        ::Kernel.raise Unreadable, "#{@klass} has its own `#{name}`, which a test cannot run. Compare the fields you mean."
      end

      private

      def read_field(name)
        found = Playthroughs.field_named(@names, name) or Playthroughs.refuse_unkept!(@trail, name, @names)
        held = @fields.fetch(found)
        ::Kernel.raise held if Unreadable === held

        held
      end

      def refuse_write!(name)
        ::Kernel.raise Unreadable, "`#{Playthroughs.written_path([@trail, name.to_s.to_sym])}` cannot be set. What a " \
                                   "test reads is a copy of the game, so a change to it would not reach the game."
      end

      def refuse_other_moment!
        ::Kernel.raise Unreadable, "These are two readings of an object at different moments. Compare a field " \
                                   "instead, such as game[:a].hp."
      end

      # The field that a call of +name+ reads, or nil: the one of that name, and for a `?` name
      # whose method only reads its field, `open?` of `@open`, the one of the name without the `?`.
      def field_asked(name)
        name = name.to_s.chomp("?").to_sym if name.end_with?("?") && GameMethod.reads_field?(@klass, name)
        Playthroughs.field_named(@names, name)
      end

      # Has the object a field named +name+ that its class reads by a method of that name?
      def field_read_by?(name) = !Playthroughs.field_named(@names, name).nil? && GameMethod.reads_field?(@klass, name)

      def refuse_method!(name)
        fields = @names.map { |each| each.to_s.delete_prefix("@") }.sort.join(", ")
        ::Kernel.raise Unreadable, "`#{Playthroughs.written_path([@trail, name])}` is a method of #{@klass}, and a test " \
                                   "cannot run it. The fields it can read are #{fields}."
      end

      def refuse_arguments!(name)
        ::Kernel.raise Unreadable, "`#{Playthroughs.written_path([@trail, name])}` is read by its name alone. " \
                                   "Do not give it arguments or a block."
      end
    end

    # The name in +names+ that +name+ asks for: as written, or the instance variable of that name,
    # or nil.
    def self.field_named(names, name)
      return name if names.include?(name)
      return nil unless (name.is_a?(::Symbol) || name.is_a?(::String)) && !name.start_with?("@")

      [name.to_sym, :"@#{name}"].find { |spelling| names.include?(spelling) }
    end

    # The names that lead to a value as a test writes them: `play.pointer.square`, `drops[0].x`.
    # +trail+ is the trail that leads there, each link the one before and a step, or nil for none.
    def self.written_path(trail)
      steps = []
      while trail
        trail, step = trail
        steps.unshift(step)
      end
      steps.each_with_object(+"") do |step, written|
        next written << "[#{step.inspect}]" unless step.is_a?(::Symbol)

        written << "." unless written.empty?
        written << step.to_s.delete_prefix("@")
      end
    end

    def self.refuse_unkept!(trail, name, names)
      kept = names.map { |each| each.to_s.delete_prefix("@") }.uniq.sort
      listed = kept.empty? ? "No names are kept here." : "The names kept here are: #{kept.join(', ')}."
      ::Kernel.raise Unreadable,
                     "The game keeps no value named `#{written_path([trail, name.to_s.to_sym])}`. #{listed} " \
                     "A value that never changes as the game plays is not kept: test it in plain Ruby. " \
                     "A local made inside the loop is not kept either. " \
                     "A value the game makes as it plays, with `||=` or `once`, may not be kept yet."
    end

    # +value+ as a message shows it: an object held by another by its class alone, and an Array
    # a few deep.
    def self.brief(value, depth = 2)
      case value
      when KeptState then "#<#{value.kept_class_name} ...>"
      when ::Array then depth.zero? ? "[...]" : "[#{value.map { |each| brief(each, depth - 1) }.join(', ')}]"
      when ::Hash then depth.zero? ? "{...}" : "{#{value.map { |key, each| "#{key.inspect} => #{brief(each, depth - 1)}" }.join(', ')}}"
      when ::Struct then "#<struct #{value.class} ...>"
      when Unreadable then "?"
      else value.inspect
      end
    end
  end
end
