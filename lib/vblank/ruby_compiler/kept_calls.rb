# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The answers a build worked out in Ruby for calls it kept (Methods#kept_answer), one table
    # for each build, never on the game's objects for longer than the build.
    #
    # An answer is read back through an instance variable of the receiver, since that is how the
    # walk reads any value setup made. The variable is named from the entry's number in this
    # build's table, and every one is removed when the build ends (#remove_fields), so a build
    # never sees what another kept. A game that holds its object in a constant is built again in
    # the same process, and Ruby gives the second build the object as it is then, not as the
    # first build's call saw it.
    class KeptCalls
      # A call asked of a receiver: the method's name with its `?` or `!`, and its arguments. A
      # plain value (a number, a Symbol, true, false, nil, a frozen String) is the same where it
      # is equal; any other object is the same only where it is the very object.
      Entry = Data.define(:method_name, :arguments)

      def initialize
        @fields = {}.compare_by_identity
        @count = 0
      end

      # An answer kept by this table, where the receiver is a class or module another Ractor made:
      # Ruby allows no instance variable to be set on one, so the answer is read from here.
      Held = Data.define(:value)

      # The name of the variable of +receiver+ that holds the answer of +method_name+ given
      # +arguments+, or a Held where +receiver+ cannot take one. The block works the answer out the
      # first time the call is asked; where it gives NOT_KEPT, this gives nil. The answer is set on
      # +receiver+ by this method.
      def field_for(receiver, method_name, arguments)
        entry = Entry.new(method_name, arguments.map { |given| key_of(given) })
        table = (@fields[receiver] ||= {})
        return table[entry] if table.key?(entry)

        answer = yield
        return nil if answer.equal?(NOT_KEPT)

        name = next_name(receiver)
        begin
          Kernel.instance_method(:instance_variable_set).bind_call(receiver, name, answer)
          table[entry] = name
        rescue Ractor::IsolationError
          table[entry] = Held.new(answer)
        end
      end

      # The answer +hidden+ (what #field_for gave) holds for +receiver+.
      def answer_at(receiver, hidden)
        return hidden.value if hidden.is_a?(Held)

        Kernel.instance_method(:instance_variable_get).bind_call(receiver, hidden)
      end

      # Takes every variable this table set off the objects that hold them.
      def remove_fields
        @fields.each do |receiver, table|
          table.each_value { |name| remove_field(receiver, name) if name.is_a?(Symbol) }
        end
        @fields.clear
      end

      NOT_KEPT = Methods::NOT_KEPT

      private

      def remove_field(receiver, name)
        return unless defined_on?(receiver, name)

        Kernel.instance_method(:remove_instance_variable).bind_call(receiver, name)
      end

      # A number is the next one of this build, and one not already a variable of the receiver,
      # which another build running inside this one (a data pack's unpacking) may have set.
      def next_name(receiver)
        loop do
          @count += 1
          name = :"@__kept_#{@count}"
          return name unless defined_on?(receiver, name)
        end
      end

      # Ruby's own methods, since a part's class may answer `instance_variable_set` and the rest its
      # own way, which Ruby never asks while the game runs.
      def defined_on?(receiver, name)
        Kernel.instance_method(:instance_variable_defined?).bind_call(receiver, name)
      end

      def key_of(given) = by_value?(given) ? [:value, given] : [:object, given.__id__]

      def by_value?(given)
        given.is_a?(Integer) || given.is_a?(Float) || given.is_a?(Symbol) || given.nil? ||
          given == true || given == false || (given.is_a?(String) && given.frozen?)
      end
    end
  end
end
